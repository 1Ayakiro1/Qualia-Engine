import argparse
import json
import sys
import threading

import numpy as np
from PySide6 import QtCore, QtWidgets as W

from myo_lift.scene import Scene


class Window(W.QMainWindow):
    def __init__(self, managed):
        super().__init__()
        self.managed = managed
        self.strength = 0.
        self.setWindowTitle("MyoLift · миосигнал")
        self.resize(1000, 800)
        self.setMinimumSize(360, 420)
        root = W.QWidget()
        layout = W.QVBoxLayout(root)
        layout.setContentsMargins(16, 12, 16, 12)
        layout.setSpacing(8)
        self.scene = Scene()
        self.state = W.QLabel("Ожидание входного сигнала силы 0–1")
        self.state.setWordWrap(True)
        layout.addWidget(self.scene, 1)
        layout.addWidget(self.state)
        self.setCentralWidget(root)
        self.protocol = None
        if managed:
            self.protocol = Protocol(self)
            self.protocol.start()

    def accept_strength(self, value):
        try:
            number = float(value)
            if not np.isfinite(number):
                raise ValueError
        except (TypeError, ValueError):
            self.state.setText("Отклонён некорректный вход: требуется число 0–1")
            return
        self.strength = float(np.clip(number, 0., 1.))
        self.scene.set_strength(self.strength)
        self.state.setText(f"Входная сила: {self.strength:.2f} · подъём шарика пропорционален сигналу")
        if self.protocol:
            self.protocol.send({"type":"state", "values":{"strength":self.strength, "status":self.state.text()}})

    def closeEvent(self, event):
        if self.managed:
            self.hide()
            event.ignore()
        else:
            event.accept()


class Protocol(QtCore.QObject):
    received = QtCore.Signal(object)

    def __init__(self, window):
        super().__init__()
        self.window = window
        self.lock = threading.Lock()
        self.received.connect(self.handle)

    def send(self, message):
        with self.lock:
            sys.stdout.buffer.write((json.dumps(message, ensure_ascii=False, allow_nan=False)+"\n").encode())
            sys.stdout.buffer.flush()

    def start(self):
        self.send({"type":"ready", "protocol":1, "requires":["port-schemas-v1"]})
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        for line in sys.stdin.buffer:
            try:
                message = json.loads(line)
                self.received.emit(message)
                if message.get("type") == "stop":
                    return
            except (ValueError, TypeError, AttributeError) as error:
                print(f"MyoLift: invalid frame: {error}", file=sys.stderr, flush=True)

    @QtCore.Slot(object)
    def handle(self, message):
        if message.get("type") == "init":
            if message.get("protocol") != 1:
                W.QApplication.exit(2)
                return
            self.send({"type":"state", "values":{"strength":self.window.strength,
                                                       "status":"Ожидание входного сигнала"}})
        elif message.get("type") == "input" and message.get("port") == "strength":
            self.window.accept_strength(message.get("value"))
        elif message.get("type") == "event" and message.get("id") == "show_window":
            self.window.show()
            self.window.raise_()
            self.window.activateWindow()
        elif message.get("type") == "stop":
            W.QApplication.quit()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--qualia", action="store_true")
    parser.add_argument("--smoke", action="store_true")
    args = parser.parse_args()
    if args.smoke:
        def fail_smoke(kind, value, traceback):
            sys.__excepthook__(kind, value, traceback)
            W.QApplication.exit(1)
        sys.excepthook = fail_smoke
    app = W.QApplication(sys.argv)
    app.setApplicationName("MyoLift")
    app.setStyle("Fusion")
    app.setStyleSheet("QWidget { background:#242424; color:#f6f5f4; font:14px 'Cantarell','Sans Serif'; } QMainWindow { background:#242424; }")
    window = Window(args.qualia)
    window.show()
    if args.smoke:
        QtCore.QTimer.singleShot(150, lambda: (window.accept_strength(.65), window.grab(), app.quit()))
    return app.exec()


if __name__ == "__main__":
    raise SystemExit(main())
