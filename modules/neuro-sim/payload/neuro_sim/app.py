import argparse
from pathlib import Path
import sys
import time

from PySide6 import QtCore, QtGui, QtWidgets as W
import numpy as np

from .control import ControlSession
from .protocol import Protocol
from .scenes import BrainView, RobotView

STYLE = """
QWidget { background: #0b0d0f; color: #e8e6e3; font: 14px 'Sans Serif'; }
QLabel { background: transparent; }
QFrame#header { background: #111416; border-bottom: 1px solid #303437; }
QPushButton { background: #1b1f21; border: 1px solid #464c4f; padding: 8px 16px;
 min-height: 28px; border-radius: 14px; color: #e8e6e3; }
QPushButton:hover { background: #272c2f; border-color: #777e82; }
QPushButton:pressed { background: #343a3d; }
QPushButton:focus, QComboBox:focus { border: 2px solid #e7c7a8; }
QPushButton:disabled { color: #969c9f; background: #151819; border-color: #353a3d; }
QPushButton[primary="true"] { background: #d6b99c; color: #171513; border-color: #d6b99c; font-weight: 600; }
QPushButton[primary="true"]:hover { background: #e4c9ad; border-color: #e4c9ad; }
QPushButton[nav="true"] { background: transparent; border: 1px solid transparent;
 border-radius: 12px; padding: 0 18px; color: #b9bec1; }
QPushButton[nav="true"]:hover { background: #202527; color: #f2f0ed; }
QPushButton[nav="true"]:checked { background: #1a1e20; border-color: #3a4043; color: #f5f2ee; }
QPushButton[nav="true"]:focus { border: 1px dotted #e7c7a8; }
QLabel#muted { color: #c0c5c7; }
QLabel#sectionTitle { color: #f0eeeb; font-size: 16px; font-weight: 600; }
QLabel#status { background: #141819; border: 1px solid #42494c; border-radius: 14px;
 color: #e1dfdc; padding: 12px 16px; font: 12px 'Monospace'; }
QComboBox { background: #1a1e20; border: 1px solid #51585b; border-radius: 12px; padding: 10px 12px; min-height: 26px; }
QComboBox:hover { border-color: #9aa1a4; }
QComboBox QAbstractItemView { background: #1a1e20; color: #f0eeeb; selection-background-color: #41484b; }
QScrollArea { border: 0; }
QGroupBox { border: 1px solid #3a4144; border-radius: 16px; margin-top: 14px; padding: 18px 14px 14px;
 background: #111517; color: #d4d1cd; font-weight: 600; }
QGroupBox::title { subcontrol-origin: margin; left: 16px; padding: 0 6px; color: #d6b99c; }
QFrame#panel { border: 1px solid #41484b; border-radius: 18px; background: #111517; }
QFrame#gameArea { border: 1px solid #858b8e; border-radius: 18px; background: #454b4e; }
QSplitter::handle { background: transparent; }
"""


class Button(W.QPushButton):
    def __init__(self, text, action, parent=None):
        super().__init__(text, parent)
        self.setCursor(QtCore.Qt.CursorShape.PointingHandCursor)
        self.setMinimumHeight(44)
        self.clicked.connect(action)

    def keyPressEvent(self, event):
        if event.key() in (QtCore.Qt.Key.Key_Return, QtCore.Qt.Key.Key_Enter):
            self.click()
        else:
            super().keyPressEvent(event)


class RoundedPanel(W.QFrame):
    RADIUS = 18

    def __init__(self, name="panel"):
        super().__init__()
        self.setObjectName(name)

    def resizeEvent(self, event):
        # Stylesheet radii do not clip child widgets such as the 3D viewport.
        path = QtGui.QPainterPath()
        path.addRoundedRect(QtCore.QRectF(self.rect()), self.RADIUS, self.RADIUS)
        self.setMask(QtGui.QRegion(path.toFillPolygon().toPolygon()))
        super().resizeEvent(event)


def label(text, name=None):
    item = W.QLabel(text)
    item.setWordWrap(True)
    if name:
        item.setObjectName(name)
    return item


def nav_icon(kind):
    pixmap = QtGui.QPixmap(24, 24)
    pixmap.fill(QtCore.Qt.GlobalColor.transparent)
    painter = QtGui.QPainter(pixmap)
    painter.setRenderHint(QtGui.QPainter.RenderHint.Antialiasing)
    painter.setPen(QtGui.QPen(QtGui.QColor("#a4a7aa"), 1.7))
    painter.setBrush(QtGui.QColor("#777b7e"))
    if kind == "game":
        path = QtGui.QPainterPath()
        path.moveTo(7, 6)
        path.cubicTo(2, 6, 0, 20, 5, 19)
        path.lineTo(9, 15)
        path.lineTo(15, 15)
        path.cubicTo(22, 24, 24, 13, 18, 6)
        path.closeSubpath()
        painter.drawPath(path)
        painter.setPen(QtGui.QPen(QtGui.QColor("#131516"), 1.7))
        painter.drawLine(5, 10, 10, 10)
        painter.drawLine(7, 8, 7, 13)
        painter.drawEllipse(QtCore.QPointF(16, 10), 1, 1)
    elif kind == "simulation":
        polygon = QtGui.QPolygonF([QtCore.QPointF(*p) for p in ((12, 2), (21, 7), (21, 17), (12, 22), (3, 17), (3, 7))])
        painter.drawPolygon(polygon)
        painter.setPen(QtGui.QPen(QtGui.QColor("#131516"), 1.2))
        for a, b in (((3, 7), (12, 12)), ((21, 7), (12, 12)), ((12, 12), (12, 22))):
            painter.drawLine(QtCore.QPointF(*a), QtCore.QPointF(*b))
    else:
        painter.save()
        painter.translate(12, 12)
        for _ in range(8):
            painter.drawRect(QtCore.QRectF(-2, -10, 4, 5))
            painter.rotate(45)
        painter.drawEllipse(QtCore.QPointF(0, 0), 7, 7)
        painter.setBrush(QtGui.QColor("#131516"))
        painter.drawEllipse(QtCore.QPointF(0, 0), 3, 3)
        painter.restore()
    painter.end()
    return QtGui.QIcon(pixmap)


class SignalScope(W.QWidget):
    def __init__(self, session, parent=None):
        super().__init__(parent)
        self.session = session
        self.setFixedHeight(172)
        self.setMinimumWidth(200)
        self.setAccessibleName("ЭЭГ спектрограмма, три спектральные полосы и положение воспроизведения")
        self.setAttribute(QtCore.Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self.setAttribute(QtCore.Qt.WidgetAttribute.WA_TranslucentBackground)
        self.setStyleSheet("background: transparent;")
        self._paths = None
        self._levels = None
        self._path_size = None
        self._graph_layer = None
        self._graph_size = None
        self._graph_position = None

    def _build_paths(self, rect):
        simulation = self.session.simulation
        spectrum = simulation.spectrum
        streams = []
        for lo, hi in ((8, 30), (8, 13), (13, 30)):
            selected = spectrum.db[:, (spectrum.frequencies >= lo) & (spectrum.frequencies < hi)]
            peak = selected.max(axis=1)
            values = peak + 10 * np.log10(np.mean(10 ** ((selected - peak[:, None]) / 10), axis=1))
            streams.append(values)
        low = min(float(values.min()) for values in streams)
        high = max(float(values.max()) for values in streams)
        margin = max((high - low) * .08, 1.)
        low, high = low - margin, high + margin
        paths = []
        for values in streams:
            stride = max(1, int(np.ceil(len(values) / max(1, rect.width()))))
            indices = np.unique(np.r_[np.arange(0, len(values), stride), len(values) - 1])
            path = QtGui.QPainterPath()
            first = indices[0]
            path.moveTo(rect.left(), rect.bottom() - (values[first] - low) / (high - low) * rect.height())
            for index in indices:
                x = rect.left() + index / (len(values) - 1) * rect.width()
                y = rect.bottom() - (values[index] - low) / (high - low) * rect.height()
                path.lineTo(float(x), float(y))
            paths.append(path)
        self._paths, self._levels = paths, (low, high)
        self._path_size = rect.size().toSize()

    def paintEvent(self, event):
        if self._graph_layer is None or self._graph_size != self.size():
            self._build_graph_layer()
        p = QtGui.QPainter(self)
        p.drawPixmap(0, 0, self._graph_layer)
        plot = QtCore.QRectF(self.rect()).adjusted(2, 2, -2, -2)
        position = self.session.spectrum_position / self.session.spectrum.duration
        x = plot.left() + position * plot.width()
        p.setPen(QtGui.QPen(QtGui.QColor(243, 208, 176, 210), 1.25))
        p.drawLine(QtCore.QPointF(x, plot.top()), QtCore.QPointF(x, plot.bottom()))

    def _build_graph_layer(self):
        self._graph_layer = QtGui.QPixmap(self.size())
        self._graph_layer.fill(QtCore.Qt.GlobalColor.transparent)
        p = QtGui.QPainter(self._graph_layer)
        p.setRenderHint(QtGui.QPainter.RenderHint.Antialiasing)
        plot = QtCore.QRectF(self.rect()).adjusted(2, 2, -2, -2)
        self._build_paths(plot)
        for index in (2, 1, 0):
            gradient = QtGui.QLinearGradient(plot.left(), plot.bottom(), plot.left(), plot.top())
            gradient.setColorAt(0., QtGui.QColor(210, 205, 197, (150, 175, 200)[index]))
            gradient.setColorAt(1., QtGui.QColor(245, 133, 119, (165, 190, 215)[index]))
            p.setPen(QtGui.QPen(QtGui.QBrush(gradient), (1.1, 1.35, 1.6)[index]))
            p.drawPath(self._paths[index])
        p.end()
        self._graph_size = self.size()

    def resizeEvent(self, event):
        self._graph_layer = None
        self._graph_size = None
        super().resizeEvent(event)


class BrainViewport(W.QWidget):
    def __init__(self, session, parent=None):
        super().__init__(parent)
        self.brain = BrainView(self)
        self.brain.setMinimumSize(250, 280)
        self.scope = SignalScope(session, self)
        self._scope_position = None
        self.scope.raise_()

    def resizeEvent(self, event):
        self.brain.setGeometry(self.rect())
        if self.width() < 600:
            width, height = min(196, self.width() - 28), 86
            self.scope.setMinimumWidth(0)
            self.scope.setFixedSize(width, height)
            self.scope.move(14, self.height() - height - 14)
        else:
            width, height = min(280, self.width() - 48), 100
            self.scope.setMinimumWidth(0)
            self.scope.setFixedSize(width, height)
            self.scope.move(20, self.height() - height - 20)
        self.scope._graph_layer = None
        self.scope._graph_size = None
        self.scope.raise_()
        super().resizeEvent(event)


class SimulationPage(W.QWidget):
    def __init__(self, session):
        super().__init__()
        layout = W.QVBoxLayout(self)
        layout.setContentsMargins(24, 24, 24, 24)
        layout.setSpacing(0)
        self.split = W.QSplitter()
        self.split.setHandleWidth(18)
        self.split.setChildrenCollapsible(False)
        brain_panel = RoundedPanel()
        brain_layout = W.QVBoxLayout(brain_panel)
        brain_layout.setContentsMargins(2, 2, 2, 2)
        brain_layout.setSpacing(0)
        viewport = BrainViewport(session, brain_panel)
        self.brain_view = viewport
        self.brain = viewport.brain
        self.scope = viewport.scope
        brain_layout.addWidget(viewport, 1)
        self.split.addWidget(brain_panel)
        panel = RoundedPanel()
        panel_layout = W.QVBoxLayout(panel)
        panel_layout.setContentsMargins(2, 2, 2, 2)
        panel_layout.setSpacing(0)
        self.robot = RobotView()
        self.robot.setMinimumSize(250, 280)
        panel_layout.addWidget(self.robot, 1)
        self.split.addWidget(panel)
        self.split.setSizes([672, 672])
        layout.addWidget(self.split, 1)

    def resizeEvent(self, event):
        narrow = event.size().width() < 760
        self.split.setOrientation(QtCore.Qt.Orientation.Vertical if narrow else QtCore.Qt.Orientation.Horizontal)
        self.split.setMinimumHeight(800 if narrow else 420)
        super().resizeEvent(event)


class NeuroSimWindow(W.QMainWindow):
    def __init__(self, managed=False):
        super().__init__()
        self.managed = managed
        self.initialized = not managed
        self.protocol = Protocol() if managed else None
        if self.protocol:
            self.protocol.received.connect(self.message)
            self.protocol.start()
        self.last_status = None
        self.session = ControlSession()
        self.last_tick = time.monotonic()
        if managed:
            self.session.mode = "external"
        self.setWindowTitle("NeuroSim · Qualia Engine")
        self.resize(1344, 756)
        self.setMinimumSize(360, 400)
        root = W.QWidget()
        outer = W.QVBoxLayout(root)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)
        self.header = W.QFrame()
        self.header.setObjectName("header")
        self.header.setFixedHeight(68)
        nav = W.QHBoxLayout(self.header)
        nav.setContentsMargins(12, 0, 12, 0)
        nav.setSpacing(10)
        nav.addStretch()
        self.tabs = []
        self.group = W.QButtonGroup(self)
        for i, (text, kind) in enumerate((("Игра", "game"), ("Симуляция", "simulation"), ("Настройки", "settings"))):
            button = Button(text, lambda checked=False, index=i: self.set_tab(index))
            button.setProperty("nav", True)
            button.setCheckable(True)
            button.setIcon(nav_icon(kind))
            button.setIconSize(QtCore.QSize(20, 20))
            button.setMinimumHeight(48)
            self.group.addButton(button, i)
            self.tabs.append(button)
            nav.addWidget(button)
        nav.addStretch()
        self.nav_layout = nav
        outer.addWidget(self.header)
        self.stack = W.QStackedWidget()
        self.game = W.QWidget()
        game_layout = W.QVBoxLayout(self.game)
        game_layout.setContentsMargins(28, 28, 28, 28)
        game_area = RoundedPanel("gameArea")
        self.game_area = game_area
        game_area.setAccessibleName("Серая область будущей игры, заглушка")
        game_box = W.QVBoxLayout(game_area)
        game_box.setSpacing(8)
        game_caption = label("Область игры")
        game_caption.setAlignment(QtCore.Qt.AlignmentFlag.AlignCenter)
        game_caption.setStyleSheet("background: transparent; border: 0; color: #f1efec; font-size: 22px; font-weight: 600;")
        game_state = label("Игра пока не подключена")
        game_state.setAlignment(QtCore.Qt.AlignmentFlag.AlignCenter)
        game_state.setStyleSheet("background: transparent; border: 0; color: #e0e2e2; font-size: 14px;")
        game_box.addWidget(game_caption)
        game_box.addWidget(game_state)
        game_layout.addWidget(game_area)
        self.stack.addWidget(self.game)
        self.simulation = SimulationPage(self.session)
        self.stack.addWidget(self._scroll(self.simulation))
        self.stack.addWidget(self._settings())
        outer.addWidget(self.stack, 1)
        self.setCentralWidget(root)
        self.set_tab(1)
        self.timer = QtCore.QTimer(self)
        self.timer.setInterval(33)
        self.timer.timeout.connect(self.tick)
        self.timer.start()

    @staticmethod
    def _scroll(body):
        scroll = W.QScrollArea()
        scroll.setWidgetResizable(True)
        scroll.setWidget(body)
        return scroll

    def _settings(self):
        body = W.QWidget()
        layout = W.QVBoxLayout(body)
        layout.setContentsMargins(18, 24, 18, 26)
        layout.setSpacing(12)
        self.settings_layout = layout
        title = label("Настройки симуляции")
        title.setStyleSheet("font-size: 25px; font-weight: 600; color: #f0eeeb;")
        layout.addWidget(title)

        playback = W.QGroupBox("Источник и воспроизведение")
        playback_layout = W.QGridLayout(playback)
        playback_layout.setContentsMargins(12, 22, 12, 14)
        playback_layout.setHorizontalSpacing(10)
        playback_layout.setVerticalSpacing(10)
        source_label = label("Источник управления")
        source_label.setObjectName("muted")
        self.source = W.QComboBox()
        self.source.addItems(["Вход Qualia · ожидание данных", "Демо · спектрограмма 60 с"])
        self.source.setAccessibleName("Источник управления")
        self.source.setCursor(QtCore.Qt.CursorShape.PointingHandCursor)
        source_label.setBuddy(self.source)
        self.source.currentIndexChanged.connect(self.change_source)
        playback_layout.addWidget(source_label, 0, 0)
        playback_layout.addWidget(self.source, 0, 1, 1, 3)
        self.play = Button("Запустить", self.toggle_play)
        self.play.setProperty("primary", True)
        self.reset = Button("Сбросить симуляцию", self.reset_session)
        self.fullscreen = Button("Полный экран", self.toggle_fullscreen)
        playback_layout.addWidget(self.play, 1, 0, 1, 2)
        playback_layout.addWidget(self.reset, 1, 2)
        playback_layout.addWidget(self.fullscreen, 1, 3)
        self.playback_layout = playback_layout
        self.source_label = source_label
        layout.addWidget(playback)

        views = W.QGroupBox("Вид сцен")
        views_layout = W.QGridLayout(views)
        views_layout.setContentsMargins(12, 22, 12, 14)
        views_layout.setHorizontalSpacing(10)
        views_layout.setVerticalSpacing(10)
        self.brain_reset = Button("Сбросить вид мозга", self.simulation.brain.reset)
        self.robot_reset = Button("Сбросить вид роборуки", self.simulation.robot.reset)
        views_layout.addWidget(self.brain_reset, 0, 0)
        views_layout.addWidget(self.robot_reset, 0, 1)
        self.views_layout = views_layout
        layout.addWidget(views)
        if not self.managed:
            self.source.setCurrentIndex(1)

        information = W.QGroupBox("Диагностика и управление")
        information_layout = W.QVBoxLayout(information)
        information_layout.setContentsMargins(12, 22, 12, 12)
        information_layout.setSpacing(8)
        for text in (
            "Входы drive и control принимают нормированный управляющий сигнал. Если обновления не приходят более секунды, привод обнуляется.",
            "Внешний адаптер для другого движка не подключён. Его данные должны поступать через вход выбранного экземпляра Qualia.",
            "Активация мозга условная, это не локализация ЭЭГ. Демо воспроизводит упрощённый перенос кубиков, не управление реальным роботом.",
            "Мышь или стрелки: вращение. Колесо или +/−: масштаб. Home: сброс вида. Пробел: пауза. Escape: выход из полного экрана.",
        ):
            information_layout.addWidget(label(text, "muted"))
        self.settings_status = label(self.session.status, "status")
        self.information = information
        information_layout.addWidget(self.settings_status)
        layout.addWidget(information)
        layout.addStretch()
        return self._scroll(body)

    def set_tab(self, index):
        self.stack.setCurrentIndex(index)
        self.tabs[index].setChecked(True)

    def change_source(self, index):
        self.session.running = False
        self.session.mode = "demo" if index else "external"
        self.session.reset()
        if hasattr(self, "play"):
            self.play.setText("Запустить")
        if hasattr(self, "settings_status"):
            self.tick()

    def toggle_play(self):
        self.session.running = not self.session.running
        self.play.setText("Пауза" if self.session.running else "Запустить")
        self.last_tick = time.monotonic()
        self.tick()

    def reset_session(self):
        self.session.running = False
        self.session.reset()
        self.play.setText("Запустить")
        self.tick()

    def toggle_fullscreen(self):
        if self.isFullScreen():
            self.showNormal()
            self.fullscreen.setText("Полный экран")
        else:
            self.showFullScreen()
            self.fullscreen.setText("Оконный режим")

    def tick(self):
        now = time.monotonic()
        self.session.tick(now - self.last_tick)
        self.last_tick = now
        self.simulation.brain.set_activation(self.session.activation)
        self.simulation.robot.set_frame(self.session.frame)
        position = self.session.spectrum_position
        if position != self.simulation.brain_view._scope_position:
            self.simulation.brain_view._scope_position = position
            self.simulation.scope.update()
        status = self.session.status
        self.settings_status.setText(
            f"{status}\n{self.session.frame.stage}\nПривод: {self.session.drive:.2f}")
        if self.protocol and self.initialized and status != self.last_status:
            self.protocol.send({"type": "state", "values": {"status": status}})
            self.last_status = status

    def message(self, message):
        self.protocol.acknowledge()
        kind = message.get("type")
        if kind == "init":
            if type(message.get("protocol")) is not int or message["protocol"] != 1:
                W.QApplication.exit(2)
                return
            self.initialized = True
            self.tick()
        elif kind == "input" and self.initialized and self.session.mode == "external":
            self.session.receive(message.get("port"), message.get("value"))
            self.tick()
        elif kind == "event" and self.initialized and message.get("id") == "show_window":
            self.show()
            self.raise_()
            self.activateWindow()
        elif kind == "stop":
            W.QApplication.exit(2 if message.get("error") else 0)

    def keyPressEvent(self, event):
        if event.key() == QtCore.Qt.Key.Key_Escape and self.isFullScreen():
            self.toggle_fullscreen()
        elif event.key() == QtCore.Qt.Key.Key_Space:
            self.toggle_play()
        else:
            super().keyPressEvent(event)

    def resizeEvent(self, event):
        narrow = event.size().width() < 600
        self.nav_layout.setSpacing(0 if narrow else 18)
        for tab in self.tabs:
            tab.setIconSize(QtCore.QSize(16 if narrow else 20, 16 if narrow else 20))
            tab.setStyleSheet("padding: 0 5px; font-size: 12px;" if narrow else "")
        if hasattr(self, "playback_layout"):
            self.settings_layout.setContentsMargins(8 if event.size().width() < 380 else 20,
                                                    18, 8 if event.size().width() < 380 else 20, 20)
            self.playback_layout.removeWidget(self.source_label)
            self.playback_layout.removeWidget(self.source)
            controls = (self.play, self.reset, self.fullscreen)
            for control in controls:
                self.playback_layout.removeWidget(control)
            if narrow:
                for column in range(4):
                    self.playback_layout.setColumnMinimumWidth(column, 0)
                    self.playback_layout.setColumnStretch(column, 0)
                self.playback_layout.setColumnStretch(0, 1)
                self.playback_layout.addWidget(self.source_label, 0, 0)
                self.playback_layout.addWidget(self.source, 1, 0)
                for row, control in enumerate(controls, 2):
                    self.playback_layout.addWidget(control, row, 0)
                self.views_layout.removeWidget(self.robot_reset)
                self.views_layout.removeWidget(self.brain_reset)
                self.views_layout.setColumnMinimumWidth(0, 0)
                self.views_layout.setColumnMinimumWidth(1, 0)
                self.views_layout.setColumnStretch(0, 1)
                self.views_layout.setColumnStretch(1, 0)
                self.views_layout.addWidget(self.brain_reset, 0, 0)
                self.views_layout.addWidget(self.robot_reset, 1, 0)
            else:
                for column in range(4):
                    self.playback_layout.setColumnMinimumWidth(column, 0)
                    self.playback_layout.setColumnStretch(column, 0)
                self.playback_layout.setColumnStretch(1, 1)
                self.playback_layout.setColumnStretch(2, 1)
                self.playback_layout.setColumnStretch(3, 1)
                self.playback_layout.addWidget(self.source_label, 0, 0)
                self.playback_layout.addWidget(self.source, 0, 1, 1, 3)
                self.playback_layout.addWidget(self.play, 1, 0, 1, 2)
                self.playback_layout.addWidget(self.reset, 1, 2)
                self.playback_layout.addWidget(self.fullscreen, 1, 3)
                self.views_layout.removeWidget(self.robot_reset)
                self.views_layout.removeWidget(self.brain_reset)
                self.views_layout.addWidget(self.brain_reset, 0, 0)
                self.views_layout.addWidget(self.robot_reset, 0, 1)
                self.views_layout.setColumnMinimumWidth(0, 0)
                self.views_layout.setColumnMinimumWidth(1, 0)
                self.views_layout.setColumnStretch(0, 1)
                self.views_layout.setColumnStretch(1, 1)
        super().resizeEvent(event)

    def closeEvent(self, event):
        if self.managed:
            self.session.running = False
            self.play.setText("Запустить")
            self.hide()
            event.ignore()
        else:
            event.accept()


def main():
    parser = argparse.ArgumentParser(description="NeuroSim for Qualia Engine")
    parser.add_argument("--qualia", action="store_true")
    parser.add_argument("--smoke", action="store_true")
    parser.add_argument("--screenshot", type=Path)
    args = parser.parse_args()
    app = W.QApplication([sys.argv[0]])
    app.setApplicationName("NeuroSim")
    app.setOrganizationName("Qualia")
    app.setStyle("Fusion")
    app.setStyleSheet(STYLE)
    window = NeuroSimWindow(args.qualia)
    window.show()
    if args.smoke or args.screenshot:
        def finish():
            window.grab().save(str(args.screenshot)) if args.screenshot else window.grab()
            app.quit()
        QtCore.QTimer.singleShot(700, finish)
    return app.exec()
