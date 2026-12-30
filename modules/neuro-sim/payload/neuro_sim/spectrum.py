from dataclasses import dataclass
import csv
import math
from pathlib import Path
import time
import zipfile

import numpy as np

MAX_BYTES = 64 * 1024 * 1024
MAX_CELLS = 4_000_000
BANDS = ((4, 8), (8, 13), (13, 30), (30, 45))


@dataclass
class Spectrum:
    db: np.ndarray
    frequencies: np.ndarray
    step: float
    name: str
    offset: float = 0.0
    synthetic: bool = False

    def __post_init__(self):
        self.db = np.asarray(self.db, dtype=np.float64)
        self.frequencies = np.asarray(self.frequencies, dtype=np.float64)
        self.step, self.offset = float(self.step), float(self.offset)
        if (self.db.ndim != 2 or min(self.db.shape) < 2 or self.db.size > MAX_CELLS
                or self.frequencies.shape != (self.db.shape[1],)):
            raise ValueError("Нужна матрица time × frequency, от 2 × 2 до 4 млн значений.")
        if not np.isfinite(self.db).all() or np.any(np.abs(self.db) > 1000):
            raise ValueError("Мощности должны быть конечными числами в диапазоне −1000…1000 dB.")
        if (not np.isfinite(self.frequencies).all() or self.frequencies[0] < 0
                or not np.all(np.diff(self.frequencies) > 0)):
            raise ValueError("Частоты должны быть неотрицательными и строго возрастать.")
        df = np.diff(self.frequencies)
        if not np.allclose(df, df[0], rtol=1e-4, atol=1e-8):
            raise ValueError("Нужна равномерная сетка частот.")
        if (not math.isfinite(self.step) or self.step <= 0 or not math.isfinite(self.offset)
                or self.offset < 0 or self.duration > 86400):
            raise ValueError("Проверьте time_step / offset: длительность должна быть до 24 часов.")
        if any(not np.any((self.frequencies >= lo) & (self.frequencies < hi))
               for lo, hi in BANDS[1:3]):
            raise ValueError("Нужны частотные отсчёты в обоих диапазонах 8–13 и 13–30 Гц.")

    @property
    def start(self):
        return max(0.0, self.offset - self.step / 2)

    @property
    def duration(self):
        return self.offset + (len(self.db) - .5) * self.step

    def index(self, position):
        return int(np.clip(math.floor((position - self.offset) / self.step + .5), 0, len(self.db) - 1))


def demo(noise=.9):
    step = .05
    t = np.arange(1201) * step
    f = np.arange(0, 61, dtype=float)
    pulse = np.zeros_like(t)
    for start in (2., 20., 38.):
        knots = np.array((-.8, 0, 1.3, 2.1, 3.6, 4.4, 5.8, 6.7, 8.2, 9., 10.5, 11.2, 12, 12.8))
        levels = (0, .98, .94, 1, .95, .99, .93, .98, .95, 1, .94, .99, .97, 0)
        pulse += np.interp(t - start, knots, levels, left=0, right=0)
    power = .002 + .012 * np.exp(-((f[None, :] - 10) / 1.8) ** 2)
    power += .008 * np.exp(-((f[None, :] - 21) / 3) ** 2)
    power += .01 * np.exp(-((f[None, :] - 6) / 1.3) ** 2)
    power += .003 * np.exp(-((f[None, :] - 36) / 4) ** 2)
    db = 10 * np.log10(power) + 18 * pulse[:, None]
    rng = np.random.default_rng(42)
    common = rng.normal(0, noise * 2.1, (len(t), 1))
    drift = noise * (.45 * np.sin(t * .73) + .2 * np.sin(t * .19))
    blink = sum(np.exp(-((t - center) / .18)**2) for center in (6.5, 24., 43.))
    muscle = np.exp(-((t - 28.) / .65)**2) + np.exp(-((t - 46.) / .65)**2)
    db += common + drift[:, None] + rng.normal(0, noise * .35, db.shape)
    db += noise * 3 * blink[:, None] * np.exp(-f[None, :] / 12)
    db += noise * muscle[:, None] * rng.normal(0, 1, db.shape) * (f[None, :] / 60)
    # Band-coherent fluctuations survive power averaging instead of cancelling across bins.
    for center, width in ((6., 3.), (10., 4.), (21., 9.), (36., 10.)):
        wandering = np.convolve(rng.normal(size=len(t) + 16), np.ones(17) / np.sqrt(17), mode="valid")
        irregular = rng.normal(size=len(t)) * rng.uniform(.35, 1.4, len(t))
        burst = np.zeros_like(t)
        for peak, duration, amplitude in zip(rng.uniform(0, 60, 18), rng.uniform(.08, .5, 18), rng.uniform(-3., 3., 18)):
            burst += amplitude * np.exp(-((t - peak) / duration) ** 2)
        fluctuation = noise * (.62 * wandering + .48 * irregular + .55 * burst)
        envelope = np.interp(t, np.linspace(0, 60, 49), rng.normal(0, 1.6, 49))
        fluctuation += noise * envelope
        db += fluctuation[:, None] * np.exp(-((f[None, :] - center) / width) ** 4)
    return Spectrum(db, f, step, "Синтетические команды · 60 с · шум и артефакты", synthetic=True)


def _npz(path):
    # Validate decoded sizes and NPY shapes before NumPy allocates archive arrays.
    with zipfile.ZipFile(path) as archive:
        infos = archive.infolist()
        allowed = {"power_db.npy", "frequencies.npy", "time_step.npy", "offset.npy"}
        names = [i.filename for i in infos]
        if (len(names) != len(set(names)) or not set(names) <= allowed
                or sum(i.file_size for i in infos) > MAX_BYTES):
            raise ValueError("NPZ: лишние/повторяющиеся поля или распакованный размер больше 64 МБ.")
        for info in infos:
            with archive.open(info) as stream:
                version = np.lib.format.read_magic(stream)
                if version not in ((1, 0), (2, 0)):
                    raise ValueError("NPZ: поддерживаются NPY 1.0 / 2.0.")
                reader = (np.lib.format.read_array_header_1_0 if version == (1, 0)
                          else np.lib.format.read_array_header_2_0)
                shape, _, dtype = reader(stream)
                if dtype.kind not in "fiu" or math.prod(shape) > MAX_CELLS or len(shape) > 2:
                    raise ValueError("NPZ: недопустимая форма или тип массива.")
                if math.prod(shape) * dtype.itemsize > info.file_size:
                    raise ValueError("NPZ: размер массива не соответствует файлу.")
    with np.load(path, allow_pickle=False) as archive:
        required = {"power_db", "frequencies", "time_step"}
        if not required <= set(archive.files):
            raise ValueError("NPZ требует power_db, frequencies и time_step.")
        return Spectrum(archive["power_db"], archive["frequencies"],
                        archive["time_step"].item(), path.name,
                        archive["offset"].item() if "offset" in archive else 0.)


def load(path):
    path = Path(path)
    if path.stat().st_size > MAX_BYTES:
        raise ValueError("Файл больше 64 МБ. Экспортируйте более короткий фрагмент.")
    if path.suffix.lower() == ".npz":
        return _npz(path)
    if path.suffix.lower() != ".csv":
        raise ValueError("Откройте числовую спектрограмму NPZ или CSV, не изображение.")
    with path.open(encoding="utf-8-sig", newline="") as stream:
        reader = csv.reader(stream)
        header = next(reader, [])
        if len(header) < 3 or len(header) > 2049 or header[0].strip() != "time_s":
            raise ValueError("CSV: первая строка time_s,0,1,2,… (частоты в Гц).")
        frequencies = np.array([float(v) for v in header[1:]])
        rows = []
        for row in reader:
            if len(row) != len(header) or (len(rows) + 1) * len(header) > MAX_CELLS:
                raise ValueError("CSV: разная длина строк или больше 4 млн ячеек.")
            rows.append([float(v) for v in row])
    data = np.asarray(rows)
    if data.ndim != 2 or len(data) < 2:
        raise ValueError("CSV: нужно хотя бы два временных отсчёта.")
    times = data[:, 0]
    dt = np.diff(times)
    if not np.isfinite(times).all() or dt[0] <= 0 or not np.allclose(dt, dt[0], rtol=1e-4, atol=1e-8):
        raise ValueError("CSV: время должно равномерно возрастать, единицы: секунды.")
    return Spectrum(data[:, 1:], frequencies, dt[0], path.name, times[0])


class Simulation:
    """Deterministic visual mapping, not an EEG source-localization or BCI decoder."""

    def __init__(self, spectrum):
        self.spectrum = spectrum
        bands = []
        for lo, hi in BANDS:
            selected = spectrum.db[:, (spectrum.frequencies >= lo) & (spectrum.frequencies < hi)]
            # Log-mean power avoids overflow and keeps the imported dB scale intact.
            if selected.shape[1]:
                peak = selected.max(axis=1)
                bands.append(peak + 10 * np.log10(np.mean(10 ** ((selected - peak[:, None]) / 10), axis=1)))
            else:
                bands.append(np.full(len(spectrum.db), -1000.))
        self.band_db = np.column_stack(bands)
        baseline = np.percentile(self.band_db, 15, axis=0)
        span = np.maximum(np.percentile(self.band_db, 95, axis=0) - baseline, 3.)
        self.activation = np.clip((self.band_db - baseline) / span, 0, 1)
        drive = np.maximum(self.activation[:, 1:3].mean(axis=1) - .22, 0) / .78
        self.drive = drive
        self.edges = np.maximum(0., spectrum.offset + (np.arange(len(drive) + 1) - .5) * spectrum.step)
        self.integral = np.r_[0., np.cumsum(drive * np.diff(self.edges))]

    def at(self, position):
        s = self.spectrum
        index = s.index(position)
        if position < s.start:
            return np.zeros(4), 0., "Ожидание данных"
        elapsed = np.clip(position - self.edges[index], 0, self.edges[index + 1] - self.edges[index])
        total = max(float(self.integral[-1]), 1e-9)
        progress = (self.integral[index] + self.drive[index] * elapsed) * 3. / total
        phase = progress % 1
        stage = ("Подготовка", "Подход к кубику", "Захват", "Подъём", "Перенос", "Опускание", "Разжим", "Возврат")
        bounds = (0, .12, .25, .34, .45, .66, .78, .85, 1.01)
        label = stage[next(i for i in range(8) if bounds[i] <= phase < bounds[i + 1])]
        if self.drive[index] <= .01:
            label = "Ожидание активации · " + label.lower()
        return self.activation[index], float(progress), label


class Timeline:
    def __init__(self, duration, clock=time.monotonic):
        self.duration = float(duration)
        self.clock = clock
        self.position = 0.
        self.playing = False
        self.loop = True
        self.speed = 1.
        self.last = clock()

    def tick(self):
        now = self.clock()
        if self.playing:
            self.position += max(0, now - self.last) * self.speed
            if self.position >= self.duration:
                if self.loop:
                    self.position %= self.duration
                else:
                    self.position = self.duration
                    self.playing = False
        self.last = now
        return self.position

    def seek(self, position):
        if not math.isfinite(position):
            raise ValueError("Invalid timeline position")
        self.position = min(max(0., position), self.duration)
        self.last = self.clock()

    def play(self, enabled):
        self.tick()
        if enabled and self.position >= self.duration:
            self.seek(0)
        self.playing = bool(enabled)

    def set_speed(self, value):
        self.tick()
        self.speed = float(value)

    def set_speed(self, value):
        if value not in (.25, .5, 1., 2.):
            raise ValueError("Invalid speed")
        self.tick()
        self.speed = value
