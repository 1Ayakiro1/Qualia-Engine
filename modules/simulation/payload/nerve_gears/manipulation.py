"""Small deterministic pick-and-place world, metres, kilograms, seconds and newtons."""
from dataclasses import dataclass
import copy
import math

import numpy as np

CUBE_SIZE = .045
MASS = .08
GRAVITY = 9.81
FRICTION = .65
TRAY_TOP = .025
REST_HEIGHT = TRAY_TOP + CUBE_SIZE / 2
HOME = np.array((.44, 0., .44))
SOURCES = np.array([(.34 + .12 * i, .21, REST_HEIGHT) for i in range(3)])
TARGETS = SOURCES * (1, -1, 1)
BOUNDS = (0, .12, .25, .34, .45, .66, .78, .85, 1.)
STAGES = ("Подготовка", "Подход", "Сжатие", "Подъём", "Перенос", "Опускание", "Разжим", "Возврат")


def smooth(value):
    value = float(np.clip(value, 0, 1))
    return value * value * (3 - 2 * value)


def command_pose(progress):
    if progress >= 3:
        return HOME.copy(), .04, -1, 7
    cube = min(2, max(0, int(progress)))
    phase = max(0., progress) - cube
    source, target = SOURCES[cube], TARGETS[cube]
    raised_source, raised_target = source + (0, 0, .24), target + (0, 0, .24)
    release = target + (0, 0, .035)
    points = (HOME, raised_source, source, source, raised_source, raised_target, release, release, HOME)
    stage = min(7, int(np.searchsorted(BOUNDS, phase, side="right")) - 1)
    weight = smooth((phase - BOUNDS[stage]) / (BOUNDS[stage + 1] - BOUNDS[stage]))
    hand = points[stage] * (1 - weight) + points[stage + 1] * weight
    half_width = CUBE_SIZE / 2
    if stage == 2:
        opening = .04 * (1 - weight) + half_width * weight
    elif stage == 6:
        opening = half_width * (1 - weight) + .04 * weight
    else:
        opening = half_width if 3 <= stage <= 5 else .04
    return hand, opening, cube, stage


@dataclass
class WorldFrame:
    hand: np.ndarray
    opening: float
    cubes: np.ndarray
    held: int
    grip_force: float
    delivered: int
    progress: float
    stage: str


class CubeWorld:
    def __init__(self):
        self.positions = SOURCES.copy()
        self.velocities = np.zeros((3, 3))
        self.held = -1
        self.last_hand = HOME.copy()
        self.last_velocity = np.zeros(3)
        self.grip_force = 0.
        self.slipped = False

    @staticmethod
    def support(position):
        in_tray = .265 <= position[0] <= .655 and abs(abs(position[1]) - .21) <= .085
        return REST_HEIGHT if in_tray else CUBE_SIZE / 2

    def step(self, progress, drive, dt):
        hand, opening, selected, stage = command_pose(progress)
        hx, hy, hz = float(hand[0]), float(hand[1]), float(hand[2])
        lx, ly, lz = float(self.last_hand[0]), float(self.last_hand[1]), float(self.last_hand[2])
        vx, vy, vz = (hx - lx) / dt, (hy - ly) / dt, (hz - lz) / dt
        ax = (vx - float(self.last_velocity[0])) / dt
        ay = (vy - float(self.last_velocity[1])) / dt
        az = (vz - float(self.last_velocity[2])) / dt
        # Normal force is per finger; two Coulomb contacts support weight and acceleration.
        self.grip_force = 2.4 * min(1., max(0., float(drive))) if stage in (2, 3, 4, 5) and selected >= 0 else 0.
        capacity = 2 * FRICTION * self.grip_force
        required = MASS * math.sqrt(ax * ax + ay * ay + (az + GRAVITY) ** 2)
        if self.held >= 0 and (opening > CUBE_SIZE / 2 + .001 or capacity < required):
            self.velocities[self.held] = (vx, vy, vz)
            self.held = -1
            self.slipped = stage in (3, 4, 5)
        if (self.held < 0 and selected >= 0 and stage in (2, 3)
                and opening <= CUBE_SIZE / 2 + .0005 and capacity >= required):
            px, py, pz = self.positions[selected]
            if (px - hx) ** 2 + (py - hy) ** 2 + (pz - hz) ** 2 < .008 ** 2:
                self.held = selected
                self.slipped = False
        for index in range(3):
            if index == self.held:
                self.positions[index] = (hx, hy, hz)
                self.velocities[index] = (vx, vy, vz)
                continue
            px, py, pz = self.positions[index]
            ux, uy, uz = self.velocities[index]
            uz -= GRAVITY * dt
            px += ux * dt
            py += uy * dt
            pz += uz * dt
            floor = self.support((px, py, pz))
            if pz < floor:
                pz = floor
                uz = -uz * .12 if uz < -.12 else 0.
                speed = math.hypot(ux, uy)
                if speed:
                    scale = max(0., 1 - .5 * GRAVITY * dt / speed)
                    ux *= scale
                    uy *= scale
            self.positions[index] = (px, py, pz)
            self.velocities[index] = (ux, uy, uz)
        # Axis-aligned cube contacts. No angular rigid-body or robot contact solver is claimed.
        for a in range(3):
            for b in range(a + 1, 3):
                ax_, ay_, az_ = self.positions[a]
                bx_, by_, bz_ = self.positions[b]
                dx, dy, dz = bx_ - ax_, by_ - ay_, bz_ - az_
                ox, oy, oz = CUBE_SIZE - abs(dx), CUBE_SIZE - abs(dy), CUBE_SIZE - abs(dz)
                if ox > 0 and oy > 0 and oz > 0:
                    if ox <= oy and ox <= oz:
                        axis, overlap = 0, ox
                    elif oy <= oz:
                        axis, overlap = 1, oy
                    else:
                        axis, overlap = 2, oz
                    normal = 1 if (dx, dy, dz)[axis] >= 0 else -1
                    if a == self.held:
                        self.positions[b, axis] += normal * overlap
                        self.velocities[b, axis] = 0
                    elif b == self.held:
                        self.positions[a, axis] -= normal * overlap
                        self.velocities[a, axis] = 0
                    else:
                        self.positions[a, axis] -= normal * overlap / 2
                        self.positions[b, axis] += normal * overlap / 2
                        self.velocities[a, axis] = 0
                        self.velocities[b, axis] = 0
        self.last_hand, self.last_velocity = (hx, hy, hz), (vx, vy, vz)
        delivered = 0
        for p, t, u in zip(self.positions, TARGETS, self.velocities):
            dx, dy, dz = p[0] - t[0], p[1] - t[1], p[2] - t[2]
            if dx * dx + dy * dy + dz * dz < .015 ** 2 and u[0] * u[0] + u[1] * u[1] + u[2] * u[2] < .05 ** 2:
                delivered += 1
        status = "Готово" if progress >= 3 else STAGES[stage]
        if self.slipped and stage in (3, 4, 5):
            status = "Проскальзывание"
        return WorldFrame(hand.copy(), opening, self.positions.copy(), self.held, self.grip_force,
                          int(delivered), progress, f"{status} · {delivered}/3")


class Manipulation:
    """Fixed-step replay keeps seeking independent of GUI frame rate and playback speed."""
    DT = .01

    def __init__(self, simulation):
        self.simulation = simulation
        self.world = CubeWorld()
        self.step_index = 0
        self.frame = self.world.step(0., 0., self.DT)
        self.checkpoints = {0: (copy.deepcopy(self.world), copy.deepcopy(self.frame))}

    def at(self, position):
        target = max(0, math.floor(position / self.DT + 1e-8))
        if target < self.step_index:
            checkpoint = max(index for index in self.checkpoints if index <= target)
            self.world, self.frame = copy.deepcopy(self.checkpoints[checkpoint])
            self.step_index = checkpoint
        if target == 0:
            self.world = CubeWorld()
            self.frame = self.world.step(0., 0., self.DT)
        while self.step_index < target:
            if (self.frame.progress >= 3 and self.world.held < 0
                    and np.max(np.abs(self.world.velocities)) < 1e-8):
                self.step_index = target
                break
            s = self.simulation.spectrum
            if self.step_index * self.DT < s.start - self.DT:
                self.step_index = min(target, math.floor(s.start / self.DT))
                continue
            if self.simulation.integral[-1] == 0:
                self.step_index = target
                break
            self.step_index += 1
            t = self.step_index * self.DT
            _, progress, _ = self.simulation.at(t)
            drive = self.simulation.drive[s.index(t)] if t >= s.start else 0.
            self.frame = self.world.step(min(progress, 3.), drive, self.DT)
            if self.step_index % 100 == 0:
                self.checkpoints[self.step_index] = copy.deepcopy((self.world, self.frame))
        return self.frame
