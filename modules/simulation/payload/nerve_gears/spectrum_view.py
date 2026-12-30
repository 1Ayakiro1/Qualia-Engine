import numpy as np
from PySide6 import QtCore, QtGui, QtWidgets as W
from .signal_style import activity_pen


class SpectrogramView(W.QWidget):
    seekRequested = QtCore.Signal(float)
    STREAM_OPACITIES = (1., .84, .68)

    def __init__(self):
        super().__init__()
        self.spectrum = None
        self.position = 0.
        self.setMinimumSize(260, 190)
        self.setAccessibleName("Три наложенные линии мощности: 8–30, 8–13 и 13–30 Гц с разной прозрачностью. Серый: слабее, красный: сильнее. Щелчок: перемотка; клавиатура: ползунок времени.")
        self.setCursor(QtCore.Qt.CursorShape.PointingHandCursor)

    def set_data(self, spectrum):
        self.spectrum = spectrum
        self.streams = []
        for lo, hi in ((8, 30), (8, 13), (13, 30)):
            selected = spectrum.db[:, (spectrum.frequencies >= lo) & (spectrum.frequencies < hi)]
            peak = selected.max(axis=1)
            values = peak + 10 * np.log10(np.mean(10 ** ((selected - peak[:, None]) / 10), axis=1))
            low, high = float(values.min()), float(values.max())
            margin = max((high - low) * .15, 1.)
            self.streams.append((f"{lo}–{hi}", values, (low - margin, high + margin)))
        _, self.values, self.levels = self.streams[0]
        self.levels = (min(row[2][0] for row in self.streams), max(row[2][1] for row in self.streams))
        self._paths = {}
        self.update()

    def plot_rect(self):
        return QtCore.QRectF(44, 28, max(1, self.width() - 60), max(1, self.height() - 54))

    def line_path(self, rect, stream=0):
        s = self.spectrum
        _, values, _ = self.streams[stream]
        low, high = self.levels
        key = (stream, rect.x(), rect.y(), rect.width(), rect.height())
        if key in self._paths:
            return self._paths[key]
        stride = max(1, int(np.ceil(len(values) / max(1, rect.width()))))
        indices = np.unique(np.r_[np.arange(0, len(values), stride), len(values) - 1])
        times = s.offset + indices * s.step
        xs = rect.left() + (times - s.start) / (s.duration - s.start) * rect.width()
        ys = rect.bottom() - (values[indices] - low) / (high - low) * rect.height()
        path = QtGui.QPainterPath()
        path.moveTo(rect.left(), float(ys[0]))
        for x, y in zip(xs, ys):
            if x > path.currentPosition().x():
                path.lineTo(float(x), float(y))
        path.lineTo(rect.right(), float(ys[-1]))
        if len(self._paths) >= 3:
            self._paths.clear()
        self._paths[key] = path
        return path

    def stream_rect(self, index):
        return self.plot_rect()

    def paintEvent(self, event):
        painter = QtGui.QPainter(self)
        painter.setRenderHint(QtGui.QPainter.RenderHint.Antialiasing)
        painter.fillRect(self.rect(), QtGui.QColor("#242424"))
        painter.setPen(QtGui.QColor("#deddda"))
        if self.spectrum is None:
            painter.drawText(self.rect().adjusted(16, 16, -16, -16),
                             QtCore.Qt.AlignmentFlag.AlignCenter | QtCore.Qt.TextFlag.TextWordWrap,
                             "Откройте NPZ / CSV или выберите демо в меню")
            return
        s, rect = self.spectrum, self.plot_rect()
        low, high = self.levels
        for ratio in (0., .5, 1.):
            y = rect.bottom() - ratio * rect.height()
            painter.setPen(QtGui.QColor("#494949"))
            painter.drawLine(QtCore.QPointF(rect.left(), y), QtCore.QPointF(rect.right(), y))
            painter.setPen(QtGui.QColor("#c0bfbc"))
            painter.drawText(QtCore.QPointF(2, y + 4), f"{low + ratio * (high - low):.0f}")
            x = rect.left() + ratio * rect.width()
            painter.drawText(QtCore.QPointF(x - 10, rect.bottom() + 22), f"{s.start + ratio * (s.duration - s.start):.0f} с")
        for index, (name, _, _) in enumerate(self.streams):
            x = rect.left() + index * rect.width() / 3
            painter.setOpacity(self.STREAM_OPACITIES[index])
            painter.setPen(activity_pen(QtCore.QRectF(x, 4, 16, 16)))
            painter.drawLine(QtCore.QPointF(x, 11), QtCore.QPointF(x + 14, 11))
            painter.setOpacity(1.)
            painter.setPen(QtGui.QColor("#deddda"))
            painter.drawText(QtCore.QPointF(x + 18, 16), name)
        painter.setClipRect(rect.adjusted(-1, -1, 1, 1))
        for index in (2, 1, 0):
            painter.setOpacity(self.STREAM_OPACITIES[index])
            painter.setPen(activity_pen(rect))
            painter.drawPath(self.line_path(rect, index))
        painter.setOpacity(1.)
        x = rect.left() + (self.position - s.start) / (s.duration - s.start) * rect.width()
        painter.setClipRect(rect)
        painter.setPen(QtGui.QPen(QtGui.QColor("#deddda"), 1, QtCore.Qt.PenStyle.DashLine))
        painter.drawLine(QtCore.QPointF(x, rect.top()), QtCore.QPointF(x, rect.bottom()))

    def mousePressEvent(self, event):
        if self.spectrum is not None and event.button() == QtCore.Qt.MouseButton.LeftButton:
            rect = self.plot_rect()
            ratio = float(np.clip((event.position().x() - rect.left()) / rect.width(), 0, 1))
            self.seekRequested.emit(self.spectrum.start + ratio * (self.spectrum.duration - self.spectrum.start))
