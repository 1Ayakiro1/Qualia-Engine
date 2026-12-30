import argparse
import os
import sys
import time

from PySide6 import QtCore, QtGui, QtWidgets as W

from . import __version__
from .model import Simulation, Timeline, demo, load
from .manipulation import Manipulation
from .protocol import Protocol
from .scenes import BrainView, RobotView
from .spectrum_view import SpectrogramView
from .electrodes import ElectrodePanel

STYLE = """
QWidget { background: #242424; color: #f6f5f4; font: 14px 'Cantarell', 'Sans Serif'; }
QFrame#header, QFrame#header QLabel { background: #303030; }
QLabel#title { font-weight: 700; }
QLabel#section { color: #deddda; font-weight: 600; }
QLabel#subtle { color: #c0bfbc; }
QPushButton, QComboBox { background: #404040; border: 2px solid transparent;
 border-radius: 8px; padding: 4px 12px; min-height: 32px; }
QPushButton:hover, QComboBox:hover { background: #505050; }
QPushButton:pressed, QPushButton:checked { background: #626262; }
QPushButton:disabled, QComboBox:disabled { color: #999999; background: #303030; }
QPushButton:focus, QComboBox:focus, QSlider:focus, QCheckBox:focus { border: 2px solid #99c1f1; }
QCheckBox { spacing: 10px; min-height: 44px; border: 2px solid transparent; }
QCheckBox::indicator { width: 20px; height: 20px; }
QSlider { min-height: 44px; border: 2px solid transparent; }
QSlider::groove:horizontal { height: 5px; background: #777777; border-radius: 2px; }
QSlider::sub-page:horizontal { background: #99c1f1; border-radius: 2px; }
QSlider::handle:horizontal { width: 18px; margin: -7px 0; background: #f6f5f4; border-radius: 9px; }
QSplitter::handle { background: #383838; }
QScrollArea { border: 0; }
"""


class JobSignals(QtCore.QObject):
    done = QtCore.Signal(object, object)


class LoadJob(QtCore.QRunnable):
    def __init__(self, path):
        super().__init__()
        self.path = path
        self.signals = JobSignals()

    def run(self):
        try:
            spectrum = load(self.path)
            simulation = Simulation(spectrum)
            self.signals.done.emit((spectrum, simulation), None)
        except Exception as error:
            self.signals.done.emit(None, str(error))


def label(text, name=None):
    item = W.QLabel(text)
    item.setWordWrap(True)
    if name:
        item.setObjectName(name)
    return item


class Button(W.QPushButton):
    def keyPressEvent(self, event):
        if event.key() in (QtCore.Qt.Key.Key_Return, QtCore.Qt.Key.Key_Enter):
            self.click()
            event.accept()
        else:
            super().keyPressEvent(event)


class NerveGearsWindow(W.QMainWindow):
    def __init__(self, managed=False):
        super().__init__()
        self.managed = managed
        self.protocol = None
        self.timeline = None
        self.busy = False
        self.last_tick = time.monotonic()
        self.last_heat = 0.
        self.pool = QtCore.QThreadPool(self)
        self.pool.setMaxThreadCount(1)
        self.setWindowTitle("NerveGears · симуляция")
        self.resize(1500, 920)
        self.setMinimumSize(360, 400)
        self._build()
        self.install(demo())
        self.timer = QtCore.QTimer(self)
        self.timer.setInterval(16)
        self.timer.timeout.connect(self.tick)
        self.timer.start()
        if managed:
            self.protocol = Protocol()
            self.protocol.received.connect(self._message)
            self.protocol.start()

    def button(self, text, callback):
        button = Button(text)
        button.setCursor(QtCore.Qt.CursorShape.PointingHandCursor)
        button.clicked.connect(callback)
        return button

    def _build(self):
        scroll = W.QScrollArea()
        scroll.setWidgetResizable(True)
        self.content = W.QWidget()
        self.outer = W.QVBoxLayout(self.content)
        self.outer.setContentsMargins(0, 0, 0, 0)
        self.outer.setSpacing(0)
        header = W.QFrame()
        header.setObjectName("header")
        self.header_layout = W.QGridLayout(header)
        self.header_layout.setContentsMargins(12, 8, 12, 8)
        self.open_button = self.button("Открыть…", self.open_file)
        self.settings_button = self.button("Параметры", self.show_settings)
        self.header_layout.addWidget(self.open_button, 0, 0)
        self.header_layout.addWidget(self.settings_button, 0, 2)
        self.header_layout.setColumnStretch(1, 1)
        self.outer.addWidget(header)

        self.split = W.QSplitter()
        self.split.setHandleWidth(1)
        self.split.setChildrenCollapsible(False)
        left = W.QWidget()
        left_layout = W.QVBoxLayout(left)
        left_layout.setContentsMargins(16, 12, 16, 0)
        left_layout.setSpacing(4)
        left_layout.addWidget(label("Мощность, dB · слабее: серый, сильнее: красный", "section"))
        self.heat = SpectrogramView()
        self.heat.seekRequested.connect(self.seek)
        self.heat.setMaximumHeight(190)
        left_layout.addWidget(self.heat)
        left_layout.addWidget(label("Мозг · условная лобная активация", "section"))
        self.brain = BrainView()
        self.brain.setToolTip("МРТ-модель: Anderson Winkler, CC BY-SA 3.0. Лобные зоны подсвечены условно, не EEG-локализация. Мышь: вращение; колесо: масштаб; Home: исходный вид.")
        left_layout.addWidget(self.brain, 1)
        right = W.QWidget()
        right_layout = W.QVBoxLayout(right)
        right_layout.setContentsMargins(16, 12, 16, 0)
        right_layout.setSpacing(4)
        right_layout.addWidget(label("Манипулятор", "section"))
        self.robot = RobotView()
        self.robot.setToolTip("Мышь: вращение; колесо: масштаб; стрелки / Home: управление видом с клавиатуры.")
        right_layout.addWidget(self.robot, 1)
        self.stage_label = label("Подготовка", "subtle")
        self.stage_label.setAlignment(QtCore.Qt.AlignmentFlag.AlignCenter)
        right_layout.addWidget(self.stage_label)
        self.electrodes_button = self.button("Электроды шлема", self.toggle_electrodes)
        self.electrodes_button.setCheckable(True)
        right_layout.addWidget(self.electrodes_button, 0, QtCore.Qt.AlignmentFlag.AlignRight)
        self.electrodes = ElectrodePanel(self)
        self.electrodes.hidden.connect(lambda: self.electrodes_button.setChecked(False))
        self.split.addWidget(left)
        self.split.addWidget(right)
        self.split.setSizes([740, 740])
        self.outer.addWidget(self.split, 1)

        self.transport = W.QGridLayout()
        self.transport.setContentsMargins(16, 8, 16, 8)
        self.transport.setHorizontalSpacing(10)
        self.play_button = self.button("Воспроизвести", self.toggle_play)
        self.restart_button = self.button("В начало", lambda: self.seek(0))
        self.position = W.QSlider(QtCore.Qt.Orientation.Horizontal)
        self.position.setRange(0, 10000)
        self.position.setAccessibleName("Время воспроизведения")
        self.position.setCursor(QtCore.Qt.CursorShape.PointingHandCursor)
        self.position.valueChanged.connect(self.slider_seek)
        self.time_label = label("")
        self.time_label.setAlignment(QtCore.Qt.AlignmentFlag.AlignRight | QtCore.Qt.AlignmentFlag.AlignVCenter)
        self.transport.addWidget(self.play_button, 0, 0)
        self.transport.addWidget(self.restart_button, 0, 1)
        self.transport.addWidget(self.position, 0, 2)
        self.transport.addWidget(self.time_label, 0, 3)
        self.transport.setColumnStretch(2, 1)
        self.outer.addLayout(self.transport)
        self.status = label("")
        self.status.setContentsMargins(16, 4, 16, 10)
        self.status.hide()
        self.outer.addWidget(self.status)
        scroll.setWidget(self.content)
        self.setCentralWidget(scroll)
        self._settings()
        self.controls = (self.play_button, self.restart_button, self.stop_button, self.loop, self.speed, self.position)
        escape = QtGui.QAction(self)
        escape.setShortcut("Escape")
        escape.triggered.connect(self.escape)
        self.addAction(escape)

    def _settings(self):
        self.settings = W.QDialog(self)
        self.settings.setWindowTitle("Параметры показа")
        self.settings.resize(400, 680)
        shell = W.QVBoxLayout(self.settings)
        shell.setContentsMargins(0, 0, 0, 0)
        scroll = W.QScrollArea()
        scroll.setWidgetResizable(True)
        body = W.QWidget()
        layout = W.QVBoxLayout(body)
        layout.setSizeConstraint(W.QLayout.SizeConstraint.SetMinimumSize)
        layout.setContentsMargins(18, 18, 18, 18)
        layout.setSpacing(8)
        self.loop = W.QCheckBox("Повторять по кругу")
        self.loop.setChecked(True)
        self.loop.toggled.connect(lambda checked: setattr(self.timeline, "loop", checked) if self.timeline else None)
        self.auto_rotate = W.QCheckBox("Вращать сцены при воспроизведении")
        self.auto_rotate.setChecked(os.environ.get("NERVEGEARS_REDUCED_MOTION") != "1")
        for control in (self.loop, self.auto_rotate):
            control.setCursor(QtCore.Qt.CursorShape.PointingHandCursor)
            layout.addWidget(control)
        layout.addWidget(label("Скорость воспроизведения"))
        self.speed = W.QComboBox()
        self.speed.addItems(["0.25×", "0.5×", "1×", "2×"])
        self.speed.setCurrentIndex(2)
        self.speed.setAccessibleName("Скорость воспроизведения")
        self.speed.setCursor(QtCore.Qt.CursorShape.PointingHandCursor)
        self.speed.currentIndexChanged.connect(self.speed_changed)
        layout.addWidget(self.speed)
        self.brain_reset = self.button("Сбросить вид мозга", self.brain.reset)
        self.robot_reset = self.button("Сбросить вид манипулятора", self.robot.reset)
        self.fullscreen = self.button("Полный экран", self.toggle_fullscreen)
        self.stop_button = self.button("Остановить и вернуть в начало", self.stop)
        self.demo_button = self.button("Загрузить синтетический пример", self.install_demo)
        for control in (self.brain_reset, self.robot_reset, self.fullscreen, self.stop_button, self.demo_button):
            layout.addWidget(control)
        for text in ("Мышь / стрелки: вращение. Колесо / + / −: масштаб. Home: исходный вид.",
                     "Синтетический спектр с наклонными фронтами, шумом, дрейфом и условными артефактами моргания/мышц. График: мощность 8–30 Гц, не ЭЭГ. Лобная активация условная, не доказательство работы префронтальной коры.",
                     "Рука: Franka Emika Panda, MuJoCo Menagerie, Apache 2.0. Кубики: 80 г, 45 мм; g=9.81 м/с², трение 0.65, до 2.4 Н на палец. Упрощённая физика, не параметры настоящего устройства.",
                     "МРТ-модель: Brain for Blender, Anderson Winkler. CC BY-SA 3.0. Упрощена для показа; обе корковые поверхности, мозжечок и ствол. brainder.org/research/brain-for-blender/"):
            note = label(text, "subtle")
            note.setMinimumHeight(note.heightForWidth(300))
            layout.addWidget(note)
        scroll.setWidget(body)
        shell.addWidget(scroll)
        self.settings_close = self.button("Готово", self.settings.accept)
        shell.addWidget(self.settings_close)

    def show_settings(self):
        self.settings.show()
        self.settings.raise_()
        self.settings.activateWindow()

    def toggle_electrodes(self):
        if self.electrodes.isVisible():
            self.electrodes.dismiss()
            return
        area = self.screen().availableGeometry()
        self.electrodes.resize(min(460, self.width(), area.width()), min(820, area.height() - 40))
        corner = self.mapToGlobal(self.rect().bottomRight())
        self.electrodes.move(max(area.left(), min(corner.x() - self.electrodes.width(), area.right() - self.electrodes.width())),
                             max(area.top(), min(corner.y() - self.electrodes.height(), area.bottom() - self.electrodes.height())))
        self.electrodes.set_state(self.timeline.position, self.simulation.at(self.timeline.position)[0])
        self.electrodes.show()
        self.electrodes.raise_()
        self.electrodes_button.setChecked(True)

    def escape(self):
        if self.electrodes.isVisible():
            self.electrodes.dismiss()
        elif self.isFullScreen():
            self.toggle_fullscreen()

    def install_demo(self):
        if not self.busy:
            self.install(demo())
            self.settings.accept()

    def keyPressEvent(self, event):
        if event.key() == QtCore.Qt.Key.Key_Escape and self.isFullScreen():
            self.toggle_fullscreen()
            event.accept()
        elif event.key() == QtCore.Qt.Key.Key_Space:
            self.toggle_play()
            event.accept()
        else:
            super().keyPressEvent(event)

    def resizeEvent(self, event):
        super().resizeEvent(event)
        width = event.size().width()
        narrow = width < 780
        self.split.setOrientation(QtCore.Qt.Orientation.Vertical if narrow else QtCore.Qt.Orientation.Horizontal)
        self.split.setMinimumHeight(920 if narrow else 420)
        self.brain.setMinimumHeight(340 if narrow else 220)
        for widget in (self.open_button, self.settings_button):
            self.header_layout.removeWidget(widget)
        self.header_layout.addWidget(self.open_button, 0, 0)
        self.header_layout.addWidget(self.settings_button, 0, 2)
        for widget in (self.play_button, self.restart_button, self.position, self.time_label):
            self.transport.removeWidget(widget)
        self.transport.addWidget(self.play_button, 0, 0)
        self.transport.addWidget(self.restart_button, 0, 1)
        if width < 650:
            self.transport.addWidget(self.time_label, 0, 2, 1, 2)
            self.transport.addWidget(self.position, 1, 0, 1, 4)
        else:
            self.transport.addWidget(self.position, 0, 2)
            self.transport.addWidget(self.time_label, 0, 3)

    def install(self, spectrum, simulation=None):
        self.spectrum = spectrum
        self.simulation = simulation or Simulation(spectrum)
        self.manipulation = Manipulation(self.simulation)
        self.timeline = Timeline(spectrum.duration)
        self.timeline.loop = self.loop.isChecked()
        self.timeline.set_speed((.25, .5, 1., 2.)[self.speed.currentIndex()])
        self.heat.set_data(spectrum)
        self.open_button.setToolTip(spectrum.name)
        self.status.hide()
        self.tick()

    def open_file(self):
        path, _ = W.QFileDialog.getOpenFileName(self, "Открыть спектрограмму", "", "Спектрограммы (*.npz *.csv)")
        if path:
            self.open_path(path)

    def open_path(self, path):
        if self.busy:
            return
        self.timeline.play(False)
        self.busy = True
        for control in (*self.controls, self.open_button, self.demo_button):
            control.setEnabled(False)
        self.status.setText("Загрузка спектрограммы…")
        self.status.show()
        self.job = LoadJob(path)
        self.job.signals.done.connect(self.loaded)
        self.pool.start(self.job)

    def loaded(self, result, error):
        self.busy = False
        for control in (*self.controls, self.open_button, self.demo_button):
            control.setEnabled(True)
        if error:
            self.status.setText(f"Не удалось открыть файл: {error} Предыдущие данные сохранены. Выберите другой NPZ / CSV.")
            self.status.show()
        else:
            self.install(*result)

    def slider_seek(self, value):
        if self.timeline:
            self.seek(self.timeline.duration * value / 10000)

    def seek(self, position):
        if self.timeline and not self.busy:
            self.timeline.seek(position)
            self.tick()

    def speed_changed(self, index):
        if self.timeline:
            self.timeline.set_speed((.25, .5, 1., 2.)[index])

    def toggle_play(self):
        if self.timeline and not self.busy:
            self.timeline.play(not self.timeline.playing)
            self.tick()

    def stop(self):
        if self.timeline:
            self.timeline.play(False)
            self.seek(0)

    def toggle_fullscreen(self):
        if self.isFullScreen():
            self.showNormal()
            self.fullscreen.setText("Полный экран")
        else:
            self.showFullScreen()
            self.fullscreen.setText("Оконный режим")
        self.settings.accept()

    def tick(self):
        now = time.monotonic()
        dt, self.last_tick = min(now - self.last_tick, .1), now
        if not self.timeline:
            return
        position = self.timeline.tick()
        activation, _, _ = self.simulation.at(position)
        frame = self.manipulation.at(position)
        if self.heat.position != position:
            self.heat.position = position
            if not self.timeline.playing or now - self.last_heat >= 1 / 30:
                self.last_heat = now
                self.heat.update()
        self.brain.set_activation(activation)
        if self.electrodes.isVisible():
            self.electrodes.set_state(position, activation)
        self.robot.set_frame(frame)
        if self.stage_label.text() != frame.stage:
            self.stage_label.setText(frame.stage)
        play_text = "Пауза" if self.timeline.playing else "Воспроизвести"
        if self.play_button.text() != play_text:
            self.play_button.setText(play_text)
        if self.timeline.playing and self.auto_rotate.isChecked():
            self.brain.rotate(dt * .10)
            self.robot.rotate(dt * .04)
        if not self.position.isSliderDown():
            blocker = QtCore.QSignalBlocker(self.position)
            self.position.setValue(round(position / self.timeline.duration * 10000))
            del blocker
        def clock(value):
            minutes, seconds = divmod(int(value), 60)
            return f"{minutes:02d}:{seconds:02d}"
        clock_text = f"{clock(position)} / {clock(self.timeline.duration)}"
        if self.time_label.text() != clock_text:
            self.time_label.setText(clock_text)

    def _message(self, message):
        with self.protocol.lock:
            self.protocol.pending = max(0, self.protocol.pending - 1)
        kind = message.get("type")
        if kind == "init":
            if message.get("protocol") != 1:
                W.QApplication.exit(2)
                return
            self.protocol.send({"type": "state", "values": {"status": "NerveGears ready · dedicated window · симуляция"}})
        elif kind == "event" and message.get("id") == "show_window":
            self.show()
            self.raise_()
            self.activateWindow()
        elif kind == "stop":
            self.pool.waitForDone()
            W.QApplication.exit(2 if message.get("error") else 0)

    def closeEvent(self, event):
        self.settings.hide()
        self.electrodes.dismiss()
        if self.managed:
            self.hide()
            self.timeline.play(False)
            event.ignore()
        else:
            self.pool.waitForDone()
            event.accept()


def main():
    parser = argparse.ArgumentParser(description="NerveGears spectrum simulation")
    parser.add_argument("--qualia", action="store_true")
    parser.add_argument("--smoke", action="store_true")
    parser.add_argument("path", nargs="?")
    args = parser.parse_args()
    app = W.QApplication([sys.argv[0]])
    app.setApplicationName("NerveGears")
    app.setOrganizationName("Qualia")
    app.setStyle("Fusion")
    app.setStyleSheet(STYLE)
    window = NerveGearsWindow(args.qualia)
    window.show()
    if args.path:
        window.open_path(args.path)
    if args.smoke:
        def finish():
            window.seek(12)
            window.toggle_electrodes()
            window.electrodes.grab()
            window.electrodes.dismiss()
            window.grab()
            app.quit()
        QtCore.QTimer.singleShot(700, finish)
    return app.exec()
