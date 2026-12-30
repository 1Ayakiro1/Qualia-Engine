import math
from pathlib import Path

import numpy as np
from PySide6 import QtCore, QtGui, QtWidgets as W

from .raster import Rasterizer
from .manipulation import CUBE_SIZE, CubeWorld
from .panda import PandaRig, joints_at


def box(center, size, color):
    vertices = np.array([(x, y, z) for x, y, z in
                         ((-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1),
                          (-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1))], float)
    vertices = vertices * np.array(size) / 2 + center
    faces = np.array(((0, 3, 2), (0, 2, 1), (4, 5, 6), (4, 6, 7), (0, 1, 5),
                      (0, 5, 4), (3, 7, 6), (3, 6, 2), (0, 4, 7), (0, 7, 3), (1, 2, 6), (1, 6, 5)))
    return vertices[faces], np.tile(color, (len(faces), 1))


def combine(parts):
    return np.concatenate([part[0] for part in parts]), np.concatenate([part[1] for part in parts])


class Scene(W.QWidget):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.yaw = .5
        self.pitch = .32
        self.zoom = 1.
        self.drag_start = None
        self.setFocusPolicy(QtCore.Qt.FocusPolicy.StrongFocus)
        self.setCursor(QtCore.Qt.CursorShape.OpenHandCursor)
        self.setMinimumSize(260, 290)
        self.setAccessibleDescription("3D-сцена. Мышь или стрелки: вращение. Home: исходный вид. Плюс и минус: масштаб.")
        self.triangles = np.empty((0, 3, 3))
        self.colors = np.empty((0, 3))
        self.center = np.zeros(3)
        self.scale = .15
        self.default_camera = (.5, .32)
        self.floor_grid = False
        self.vertex_shade = None
        self.centered = None
        self.rasterizer = Rasterizer()

    def project_transformed(self, transformed):
        flat = transformed.reshape(-1, 3)
        scale = min(self.width(), self.height()) * self.scale * self.zoom
        perspective = scale * 10 / np.maximum(6, 10 - flat[:, 2])
        xy = flat[:, :2] * perspective[:, None]
        xy[:, 0] += self.width() / 2
        xy[:, 1] = self.height() * .52 - xy[:, 1]
        return xy.reshape(-1, 3, 2)

    def project(self, points, rotation):
        transformed = (points - self.center) @ rotation.T
        perspective = 10 / np.maximum(6, 10 - transformed[..., 2])
        xy = transformed[..., :2] * perspective[..., None]
        xy *= min(self.width(), self.height()) * self.scale * self.zoom
        xy[..., 0] += self.width() / 2
        xy[..., 1] = self.height() * .52 - xy[..., 1]
        return xy

    def reset(self):
        self.yaw, self.pitch = self.default_camera
        self.zoom = 1.
        self.update()

    def rotate(self, amount):
        if self.drag_start is None and not self.hasFocus():
            self.yaw += amount
            self.update()

    def paintEvent(self, event):
        painter = QtGui.QPainter(self)
        painter.setRenderHint(QtGui.QPainter.RenderHint.Antialiasing)
        painter.fillRect(self.rect(), QtGui.QColor("#0d1113"))
        if len(self.triangles):
            cy, sy, cp, sp = math.cos(self.yaw), math.sin(self.yaw), math.cos(self.pitch), math.sin(self.pitch)
            rotation = np.array(((cy, 0, sy), (sp * sy, cp, -sp * cy), (-cp * sy, sp, cp * cy)))
            if self.floor_grid:
                for coordinate in np.arange(-5., 5.01, .5):
                    for line in (((coordinate, -.01, -4), (coordinate, -.01, 4)),
                                 ((-5, -.01, coordinate), (5, -.01, coordinate))):
                        xy = self.project(np.array(line), rotation)
                        painter.setPen(QtGui.QPen(QtGui.QColor("#45484b" if coordinate == 0 else "#24272a"), 1))
                        painter.drawLine(QtCore.QPointF(*xy[0]), QtCore.QPointF(*xy[1]))
            if self.centered is None:
                self.centered = self.triangles - self.center
            transformed = (self.centered.reshape(-1, 3) @ rotation.T).reshape(-1, 3, 3)
            light = np.array((-.35, .75, 1.))
            light /= np.linalg.norm(light)
            if self.vertex_shade is not None:
                vertex_light = (.30 + .70 * np.abs(
                    self.vertex_shade.reshape(-1, 3) @ (rotation.T @ light))).reshape(-1, 3)
            else:
                normals = np.cross(transformed[:, 1] - transformed[:, 0], transformed[:, 2] - transformed[:, 0])
                normals /= np.maximum(np.linalg.norm(normals, axis=1, keepdims=True), 1e-8)
                shade = .48 + .52 * np.abs(normals @ light)
                vertex_light = np.repeat(shade[:, None], 3, axis=1)
            xy = self.project_transformed(transformed)
            image = self.rasterizer.render_shaded(xy, transformed[:, :, 2], self.colors,
                                                  vertex_light, self.width(), self.height())
            painter.drawImage(0, 0, image)
        if self.hasFocus():
            painter.setBrush(QtCore.Qt.BrushStyle.NoBrush)
            painter.setPen(QtGui.QPen(QtGui.QColor("#99c1f1"), 2))
            painter.drawRect(self.rect().adjusted(2, 2, -2, -2))

    def mousePressEvent(self, event):
        if event.button() == QtCore.Qt.MouseButton.LeftButton:
            self.setFocus()
            self.drag_start = event.position()
            self.setCursor(QtCore.Qt.CursorShape.ClosedHandCursor)

    def mouseMoveEvent(self, event):
        if self.drag_start is not None:
            delta = event.position() - self.drag_start
            self.yaw += delta.x() * .008
            self.pitch = float(np.clip(self.pitch + delta.y() * .008, -1.3, 1.3))
            self.drag_start = event.position()
            self.update()

    def mouseReleaseEvent(self, event):
        self.drag_start = None
        self.setCursor(QtCore.Qt.CursorShape.OpenHandCursor)

    def wheelEvent(self, event):
        self.zoom = float(np.clip(self.zoom * 1.1 ** (event.angleDelta().y() / 120), .65, 1.7))
        self.update()
        event.accept()

    def keyPressEvent(self, event):
        key = event.key()
        if key == QtCore.Qt.Key.Key_Home:
            self.reset()
        elif key in (QtCore.Qt.Key.Key_Left, QtCore.Qt.Key.Key_Right):
            self.yaw += -.12 if key == QtCore.Qt.Key.Key_Left else .12
        elif key in (QtCore.Qt.Key.Key_Up, QtCore.Qt.Key.Key_Down):
            self.pitch = float(np.clip(self.pitch + (.12 if key == QtCore.Qt.Key.Key_Up else -.12), -1.3, 1.3))
        elif key in (QtCore.Qt.Key.Key_Plus, QtCore.Qt.Key.Key_Equal, QtCore.Qt.Key.Key_Minus):
            self.zoom = float(np.clip(self.zoom * (.9 if key == QtCore.Qt.Key.Key_Minus else 1.1), .65, 1.7))
        else:
            super().keyPressEvent(event)
            return
        self.update()


class BrainView(Scene):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.setAccessibleName("Мозг, 3D-поверхность по МРТ. Тёплая подсветка условной активности.")
        self.scale = .28
        self.default_camera = (-1.57, .08)
        self.reset()
        self.activation = None
        with np.load(Path(__file__).parent / "assets/brain.npz", allow_pickle=False) as mesh:
            vertices, faces = mesh["vertices"].astype(float), mesh["faces"]
        self.triangles = vertices[faces]
        self.centered = None
        face_normals = np.cross(self.triangles[:, 1] - self.triangles[:, 0], self.triangles[:, 2] - self.triangles[:, 0])
        vertex_normals = np.zeros_like(vertices)
        for corner in range(3):
            np.add.at(vertex_normals, faces[:, corner], face_normals)
        vertex_normals /= np.maximum(np.linalg.norm(vertex_normals, axis=1, keepdims=True), 1e-9)
        self.vertex_shade = vertex_normals[faces]
        centers = self.triangles.mean(axis=1)
        regions = np.array(((-.55, .20, .90), (.55, .20, .90), (-.70, .50, .35), (.70, .50, .35)))
        distances = np.linalg.norm(centers[:, None, :] - regions[None, :, :], axis=2)
        self.weights = np.exp(-distances ** 2 / .20)
        self._temp_buffer = np.empty(len(self.weights))
        self._value_buffer = np.empty(len(self.weights))
        self.colors = np.empty((len(self.triangles), 3))
        self._color_lut = np.empty((256, 3))
        for index in range(256):
            ratio = index / 255
            self._color_lut[index] = (115 + (245 - 115) * ratio,
                                      118 + (198 - 118) * ratio,
                                      121 + (156 - 121) * ratio)
        self.set_activation(np.zeros(4))

    def set_activation(self, activation):
        if len(self.colors) == len(self.triangles) and np.array_equal(self.activation, activation):
            return
        self.activation = np.asarray(activation, dtype=float)
        # Overlay locations are illustrative, not localized EEG sources.
        squared = self.activation * self.activation
        for index in range(4):
            np.multiply(self.weights[:, index], squared[index], out=self._temp_buffer)
            if index == 0:
                self._value_buffer[:] = self._temp_buffer
            else:
                np.maximum(self._value_buffer, self._temp_buffer, out=self._value_buffer)
        np.clip(self._value_buffer * 255., 0., 255., out=self._value_buffer)
        np.take(self._color_lut, self._value_buffer.astype(np.uint8), axis=0, out=self.colors)
        self.update()


class RobotView(Scene):
    def __init__(self, parent=None):
        super().__init__(parent)
        self.setAccessibleName("Franka Panda и три кубика, вращаемая 3D-сцена")
        self.default_camera = (-.65, .32)
        self.reset()
        self.center = np.array((0., 1.7, 1.3))
        self.scale = .16
        self.floor_grid = True
        self.stage = "Ожидание данных"
        self.progress = 0.
        self.rig = PandaRig()
        parts = []
        for x in (-1.05, 1.05):
            parts.append(box((x, .0625, 2.3), (.85, .125, 1.95), (68, 68, 68)))
            for dx, dz, size in ((-.425, 0, (.04, .08, 1.95)), (.425, 0, (.04, .08, 1.95)),
                                 (0, -.975, (.85, .08, .04)), (0, .975, (.85, .08, .04))):
                parts.append(box((x + dx, .10, 2.3 + dz), size, (110, 110, 110)))
        self.fixed = combine(parts)
        self.fixed_normals = self._face_normals(self.fixed[0])
        cube = box(np.zeros(3), (CUBE_SIZE * 5,) * 3, (139, 185, 197))
        self.cube_normals = self._face_normals(cube[0])
        self.robot_count = self.rig.count
        self.fixed_count = len(self.fixed[0])
        self.cube_count = 12 * 3
        total = self.robot_count + self.fixed_count + self.cube_count
        self._triangles = np.empty((total, 3, 3))
        self._colors = np.empty((total, 3))
        self._shade = np.empty((total, 3, 3))
        self._colors[:self.robot_count] = self.rig.colors_flat
        fixed_start = self.robot_count
        fixed_end = fixed_start + self.fixed_count
        self._triangles[fixed_start:fixed_end] = self.fixed[0]
        self._colors[fixed_start:fixed_end] = self.fixed[1]
        self._shade[fixed_start:fixed_end] = self.fixed_normals
        cube_start = fixed_end
        self._colors[cube_start:] = (166, 170, 174)
        self._shade[cube_start:] = np.tile(self.cube_normals, (3, 1, 1))
        self.triangles, self.colors, self.vertex_shade = self._triangles, self._colors, self._shade
        self.frame = None
        self.set_frame(CubeWorld().step(0., 0., .01))

    @staticmethod
    def _face_normals(triangles):
        normals = np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0])
        normals /= np.maximum(np.linalg.norm(normals, axis=1, keepdims=True), 1e-9)
        return np.repeat(normals[:, None], 3, axis=1)

    def set_frame(self, frame):
        if self.frame is not None and self.frame.progress == frame.progress and self.frame.opening == frame.opening and np.array_equal(self.frame.cubes, frame.cubes):
            return
        self.frame = frame
        self.progress, self.stage = frame.progress, frame.stage
        self.rig.mesh_into(self._triangles[:self.robot_count], self._shade[:self.robot_count],
                           joints_at(frame.progress), frame.opening)
        offset = self.robot_count + self.fixed_count
        for index, cube in enumerate(frame.cubes):
            vertices = box(cube[(1, 2, 0),] * 5, (CUBE_SIZE * 5,) * 3, (139, 185, 197))[0]
            self._triangles[offset + index * 12:offset + (index + 1) * 12] = vertices
        self.centered = None
        self.update()
