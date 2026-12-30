"""A bounded visual model of a synthetic EEG cap, not a physiological display."""
import numpy as np
from PySide6 import QtCore, QtGui, QtWidgets as W
from .signal_style import ACTIVE, QUIET, SELECTED


# Top-view 10-20 placement, nose up. The values are normalised to the head
# outline; they are illustrative cap positions, not source localisation.
ELECTRODES = (
    ("Fp1", -.30, -.80), ("Fp2", .30, -.80),
    ("F3", -.48, -.42), ("Fz", 0., -.46), ("F4", .48, -.42),
    ("C3", -.62, .00), ("Cz", 0., .00), ("C4", .62, .00),
    ("P3", -.48, .42), ("Pz", 0., .46), ("P4", .48, .42),
    ("O1", -.36, .80), ("Oz", 0., .86), ("O2", .36, .80),
    ("T3", -.84, -.20), ("T4", .84, -.20),
)


def electrode_drive(index, activation):
    """Map four illustrative band activations to cap locations."""
    weights = (.80, .92, .80, .98, .80, .70, .78, .70,
               .48, .56, .48, .28, .32, .28, .35, .35)
    value = .06 + weights[index] * float(activation[2])
    return float(np.clip(value, 0., 1.))


class ElectrodeButton(W.QPushButton):
    def hitButton(self, position):
        delta = QtCore.QPointF(position) - QtCore.QPointF(self.rect().center())
        return delta.x() ** 2 + delta.y() ** 2 <= (self.width() / 2) ** 2

    def keyPressEvent(self, event):
        if event.key() in (QtCore.Qt.Key.Key_Return, QtCore.Qt.Key.Key_Enter):
            self.click()
            event.accept()
        else:
            super().keyPressEvent(event)


class ElectrodeView(W.QWidget):
    channelSelected = QtCore.Signal(int)

    def __init__(self, parent=None):
        super().__init__(parent)
        self.position = 0.
        self.activation = np.zeros(4)
        self.values = np.zeros(len(ELECTRODES))
        self.selected = 0
        self.setMinimumSize(300, 380)
        self.setAccessibleName("Схема головы сверху с шестнадцатью синтетическими электродами по схеме 10–20")
        self.buttons = []
        self.group = W.QButtonGroup(self)
        self.group.setExclusive(True)
        for index, (name, _, _) in enumerate(ELECTRODES):
            button = ElectrodeButton(name, self)
            button.setCheckable(True)
            button.setAutoDefault(False)
            button.setCursor(QtCore.Qt.CursorShape.PointingHandCursor)
            button.setAccessibleName(f"Электрод {name}")
            self.group.addButton(button, index)
            self.buttons.append(button)
        self.group.idClicked.connect(self.select_channel)
        self.buttons[self.selected].setChecked(True)
        self._button_states = [None] * len(self.buttons)
        self._phase = np.arange(len(ELECTRODES), dtype=float)
        self.update_buttons()

    def select_channel(self, index):
        self.selected = index
        self._last_channel = None
        self.update_buttons()
        self.channelSelected.emit(index)
        self.update()

    def update_buttons(self):
        for index, button in enumerate(self.buttons):
            state = "selected" if index == self.selected else "active" if self.values[index] >= .34 else "quiet"
            if self._button_states[index] == state:
                continue
            self._button_states[index] = state
            color = SELECTED if state == "selected" else ACTIVE if state == "active" else QUIET
            background = "#33465a" if state == "selected" else "#482b29" if state == "active" else "#303030"
            button.setChecked(index == self.selected)
            button.setStyleSheet(
                f"QPushButton {{ background: {background}; color: #f6f5f4; border: 2px dashed {color}; "
                "border-radius: 22px; padding: 0; min-height: 0; font-weight: 600; }"
                "QPushButton:hover { background: #383838; }"
                "QPushButton:pressed { background: #404040; }"
                "QPushButton:focus { border: 3px solid #f6f5f4; }")
            description = {"selected": "Выбран", "active": "Повышенная активность", "quiet": "Покой"}[state]
            button.setAccessibleDescription(f"{description}. Виртуальный канал.")
            button.setToolTip(f"{button.text()}: {description.lower()}")

    def head_rect(self):
        top_margin, side_margin, bottom_margin = 34., 24., 18.
        head_h = min(self.height() - top_margin - bottom_margin,
                     (self.width() - 2 * side_margin) / .78)
        head_h = max(160., head_h)
        head_w = head_h * .78
        return QtCore.QRectF((self.width() - head_w) / 2, top_margin, head_w, head_h)

    def resizeEvent(self, event):
        super().resizeEvent(event)
        rect = self.head_rect()
        center = rect.center()
        for index, button in enumerate(self.buttons):
            _, x, y = ELECTRODES[index]
            point = QtCore.QPointF(center.x() + x * rect.width() / 2,
                                   center.y() + y * rect.height() / 2)
            button.setGeometry(round(point.x() - 22), round(point.y() - 22), 44, 44)

    def set_state(self, position, activation):
        if (getattr(self, "_initialized", False) and self.position == position
                and np.array_equal(self.activation, activation)
                and self._last_channel == self.selected):
            return
        self._initialized = True
        self._last_channel = self.selected
        self.position = float(position)
        self.activation = np.asarray(activation, dtype=float)
        base = np.array([electrode_drive(i, self.activation) for i in range(len(ELECTRODES))])
        self.values = np.clip(base + .06 * np.sin(self.position * .8 + self._phase), 0., 1.)
        self.update_buttons()
        active = int(np.count_nonzero(self.values >= .34))
        self.setAccessibleDescription(
            f"Канал {ELECTRODES[self.selected][0]}. "
            f"Условная активность повышена у {active} из 16 электродов. Все каналы виртуальные.")
        self.update()

    def paintEvent(self, event):
        painter = QtGui.QPainter(self)
        painter.setRenderHint(QtGui.QPainter.RenderHint.Antialiasing)
        painter.fillRect(self.rect(), QtGui.QColor("#242424"))
        rect = self.head_rect()
        cx, cy = rect.center().x(), rect.center().y()
        left, right = rect.left(), rect.right()
        top, bottom = rect.top(), rect.bottom()
        width, height = rect.width(), rect.height()

        # Ears sit behind the skull; only the outer half remains visible.
        painter.setPen(QtGui.QPen(QtGui.QColor("#5a5a5a"), 1.4))
        painter.setBrush(QtGui.QColor("#2b2b2b"))
        ear_w, ear_h = width * .075, height * .18
        painter.drawEllipse(QtCore.QRectF(left - ear_w / 2, cy - ear_h / 2 + height * .02, ear_w, ear_h))
        painter.drawEllipse(QtCore.QRectF(right - ear_w / 2, cy - ear_h / 2 + height * .02, ear_w, ear_h))

        head = QtGui.QPainterPath()
        head.moveTo(cx, top)
        head.cubicTo(cx + width * .30, top, right, cy - height * .28, right, cy + height * .02)
        head.cubicTo(right, cy + height * .30, cx + width * .30, bottom, cx, bottom)
        head.cubicTo(cx - width * .30, bottom, left, cy + height * .30, left, cy + height * .02)
        head.cubicTo(left, cy - height * .28, cx - width * .30, top, cx, top)
        painter.setPen(QtGui.QPen(QtGui.QColor("#6a6a6a"), 1.6))
        painter.setBrush(QtGui.QColor("#2c2c2c"))
        painter.drawPath(head)

        nose = QtGui.QPainterPath()
        nose.moveTo(cx - width * .055, top + 3)
        nose.lineTo(cx + width * .055, top + 3)
        nose.lineTo(cx, top - height * .055)
        nose.closeSubpath()
        painter.setPen(QtGui.QPen(QtGui.QColor("#6a6a6a"), 1.4))
        painter.setBrush(QtGui.QColor("#2c2c2c"))
        painter.drawPath(nose)

        painter.setPen(QtGui.QPen(QtGui.QColor("#484848"), 1.))
        painter.drawLine(QtCore.QPointF(cx, top + height * .09), QtCore.QPointF(cx, bottom - height * .09))
        painter.drawLine(QtCore.QPointF(left + width * .08, cy + height * .02),
                         QtCore.QPointF(right - width * .08, cy + height * .02))


class ElectrodePanel(W.QDialog):
    hidden = QtCore.Signal()

    def __init__(self, parent=None):
        super().__init__(parent)
        self.setWindowTitle("NerveGears · электроды")
        self.setWindowFlag(QtCore.Qt.WindowType.Tool, True)
        self.setMinimumSize(320, 400)
        self.resize(440, 620)
        layout = W.QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)
        self.view = ElectrodeView()
        layout.addWidget(self.view)

    def set_state(self, position, activation):
        self.view.set_state(position, activation)

    def closeEvent(self, event):
        event.ignore()
        self.dismiss()

    def reject(self):
        self.dismiss()

    def dismiss(self):
        self.hide()
        self.hidden.emit()
