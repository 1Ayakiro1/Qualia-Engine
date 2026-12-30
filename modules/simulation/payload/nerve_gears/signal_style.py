from PySide6 import QtGui


QUIET = "#c0bfbc"
ACTIVE = "#f6655f"
SELECTED = "#99c1f1"


def activity_pen(rect, bipolar=False, width=1.6):
    gradient = QtGui.QLinearGradient(rect.left(), rect.bottom(), rect.left(), rect.top())
    gradient.setColorAt(0., QtGui.QColor(ACTIVE if bipolar else QUIET))
    if bipolar:
        gradient.setColorAt(.5, QtGui.QColor(QUIET))
    gradient.setColorAt(1., QtGui.QColor(ACTIVE))
    return QtGui.QPen(QtGui.QBrush(gradient), width)
