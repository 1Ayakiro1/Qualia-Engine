import json
import sys
import threading

from PySide6 import QtCore


class Protocol(QtCore.QObject):
    received = QtCore.Signal(object)

    def __init__(self):
        super().__init__()
        self.pending = 0
        self.lock = threading.Lock()

    def start(self):
        self.send({"type": "ready", "protocol": 1, "requires": ["port-schemas-v1"]})
        threading.Thread(target=self._read, daemon=True).start()

    def send(self, value):
        try:
            sys.stdout.buffer.write((json.dumps(value, ensure_ascii=False, allow_nan=False) + "\n").encode("utf-8"))
            sys.stdout.buffer.flush()
        except (BrokenPipeError, OSError):
            QtCore.QCoreApplication.exit(2)

    def acknowledge(self):
        with self.lock:
            self.pending = max(0, self.pending - 1)

    def _read(self):
        try:
            while True:
                line = sys.stdin.buffer.readline(1024 * 1024 + 2)
                if not line:
                    self.received.emit({"type": "stop"})
                    return
                if len(line.rstrip(b"\n")) > 1024 * 1024 or not line.endswith(b"\n"):
                    raise ValueError("Qualia frame exceeds 1 MiB")
                def reject_constant(value):
                    raise ValueError(f"Invalid JSON constant: {value}")
                message = json.loads(line, parse_constant=reject_constant)
                if not isinstance(message, dict):
                    raise ValueError("Expected a protocol object")
                if message.get("type") not in ("init", "event", "parameters", "input", "stop"):
                    continue
                with self.lock:
                    if self.pending >= 128:
                        raise ValueError("Qualia input queue exceeded")
                    self.pending += 1
                self.received.emit(message)
        except (ValueError, OSError) as error:
            print(f"NeuroSim protocol: {error}", file=sys.stderr, flush=True)
            self.received.emit({"type": "stop", "error": True})
