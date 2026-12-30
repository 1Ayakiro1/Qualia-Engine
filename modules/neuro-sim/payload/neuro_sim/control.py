"""Transport-independent control values. Arrival times use the local monotonic clock."""
from collections import deque
from dataclasses import dataclass
import math
from pathlib import Path
import time

import numpy as np

from .manipulation import CubeWorld
from .spectrum import Simulation, load

DEMO_SPECTRUM = load(Path(__file__).parent / "assets/three-cubes-demo.npz")
DEMO_SIMULATION = Simulation(DEMO_SPECTRUM)


def unit(value):
    if type(value) not in (int, float) or not math.isfinite(value) or not 0 <= value <= 1:
        raise ValueError("Ожидается конечное число от 0 до 1")
    return float(value)


@dataclass(frozen=True)
class ControlSample:
    drive: float
    activation: tuple
    sequence: int | None = None

    @classmethod
    def decode(cls, port, value):
        if port == "drive":
            drive = unit(value)
            return cls(drive, (drive,) * 4)
        if port != "control":
            raise ValueError("Неизвестный входной порт")
        if (not isinstance(value, dict) or not {"version", "sequence", "drive"} <= value.keys()
                or value.keys() - {"version", "sequence", "drive", "activation"}):
            raise ValueError("control: нужны version, sequence, drive; activation необязателен")
        if type(value["version"]) is not int or value["version"] != 1:
            raise ValueError("control: поддерживается только version=1")
        sequence = value["sequence"]
        if type(sequence) is not int or not 0 <= sequence <= 2**53 - 1:
            raise ValueError("control: sequence должен быть целым от 0 до 2^53−1")
        drive = unit(value["drive"])
        activation = value.get("activation", [drive] * 4)
        if not isinstance(activation, list) or len(activation) != 4:
            raise ValueError("control: activation должен содержать четыре значения 0…1")
        return cls(drive, tuple(unit(item) for item in activation), sequence)


class ControlSession:
    TIMEOUT = 1.0
    DT = .01

    def __init__(self, clock=time.monotonic):
        self.clock = clock
        self.mode = "demo"
        self.running = False
        self.elapsed = 0.
        self.reset()

    def reset(self):
        self.world = CubeWorld()
        self.progress = 0.
        self.frame = self.world.step(0., 0., self.DT)
        self.sample = None
        self.received_at = None
        self.sequence = -1
        self.error = ""
        self.history = deque(maxlen=160)
        self.accumulator = 0.
        self.elapsed = 0.
        self.spectrum = DEMO_SPECTRUM
        self.simulation = DEMO_SIMULATION
        self.spectrum_position = 0.
        self._spectrum_loops = 0
        self._previous_cycle = 0
        self.activation = np.zeros(4)
        self.drive = 0.

    def receive(self, port, value):
        try:
            sample = ControlSample.decode(port, value)
            if sample.sequence is not None and sample.sequence <= self.sequence:
                raise ValueError("control: повторный или устаревший sequence")
        except ValueError as error:
            self.error = str(error)
            self.sample = None
            self.activation = np.zeros(4)
            self.drive = 0.
            return False
        if sample.sequence is not None:
            self.sequence = sample.sequence
        self.sample, self.received_at = sample, self.clock()
        self.error = ""
        self.history.append(sample.drive)
        return True

    @property
    def status(self):
        if self.mode == "demo":
            return "Демо · синтетический сигнал" if self.running else "Демо · пауза"
        if self.error:
            return f"Ошибка входа: {self.error}"
        if self.received_at is None:
            return "Ожидание данных · подключите вход drive или control"
        if self.clock() - self.received_at > self.TIMEOUT:
            return "Поток прерван · движение остановлено"
        return "Вход подключён" if self.running else "Вход подключён · пауза"

    def tick(self, dt):
        dt = min(max(dt, 0.), .1)
        if self.mode == "demo":
            previous_position = self.spectrum_position
            if self.running:
                self.spectrum_position = (self.spectrum_position + dt) % self.spectrum.duration
                if self.spectrum_position < previous_position:
                    self._spectrum_loops += 1
                    self.world = CubeWorld()
                    self._previous_cycle = 0
            activation, local_progress, _ = self.simulation.at(self.spectrum_position)
            self.progress = self._spectrum_loops * 3. + local_progress
            drive = float(self.simulation.drive[self.spectrum.index(self.spectrum_position)])
            if self.running:
                self.history.append(drive)
        elif self.sample and self.clock() - self.received_at <= self.TIMEOUT:
            drive, activation = self.sample.drive, np.array(self.sample.activation)
            self.progress += drive * dt * 3. / max(float(self.simulation.integral[-1]), 1e-9)
        else:
            drive, activation = 0., np.zeros(4)
        self.drive, self.activation = drive, activation
        if not self.running:
            return
        self.accumulator += dt
        while self.accumulator >= self.DT:
            cycle = int(self.progress // 3.)
            if cycle > self._previous_cycle:
                self.world = CubeWorld()
                self._previous_cycle = cycle
            progress = self.progress % 3.
            self.frame = self.world.step(progress, drive, self.DT)
            self.accumulator -= self.DT
