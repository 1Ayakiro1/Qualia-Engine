import time

import numpy as np
from PySide6 import QtCore, QtGui, QtWidgets as W

from .geometry import Mesh, installation, normalized
from .raster import Rasterizer, SceneRenderer, MATERIAL_METAL, MATERIAL_BALL, MATERIAL_GLASS, MATERIAL_GRID


DEFAULT_CAMERA = (.30, .16, 1.)
BALL_TRAVEL = 1.84
SPIN_SPEED = .004          # rad per tick: a full showcase turn in ~26 s
SPIN_TICK_MS = 20
INTERACTION_LAG = .4       # seconds of low resolution after a user gesture
AUTO_RESUME = 2.5          # seconds of stillness before the turntable restarts


class Scene(W.QWidget):
    def __init__(self):
        super().__init__()
        self.setMinimumSize(300, 340)
        self.setFocusPolicy(QtCore.Qt.FocusPolicy.StrongFocus)
        self.setCursor(QtCore.Qt.CursorShape.OpenHandCursor)
        self.setAccessibleName("Трёхмерная установка MyoLift")
        self.setAccessibleDescription("Сцена медленно вращается сама. Мышь или стрелки: вращение — прокрутка приостанавливается и возобновляется через 2,5 с покоя. Пробел: включить или выключить автопрокрутку. Колесо или плюс и минус: масштаб. Home: исходный вид.")
        self.yaw, self.pitch, self.zoom = DEFAULT_CAMERA
        self.drag = None
        self.strength = 0.
        self.auto_enabled = True
        self.last_interaction = time.monotonic()
        self._spinning = False
        self._was_busy = False
        self._spin_timer = QtCore.QTimer(self)
        self._spin_timer.setInterval(SPIN_TICK_MS)
        self._spin_timer.timeout.connect(self._auto_tick)
        self._spin_timer.start()
        self.raster = SceneRenderer()
        self.parts, self.glass, self.ball, self.floor = installation()
        self.static_triangles = np.concatenate(
            [mesh.triangles for mesh in (*self.parts, *self.floor)])
        # One merged mesh per material, uploaded to the native scene once:
        # per-frame Python work is then a single scene_render call.
        merge = lambda meshes: Mesh(
            np.concatenate([m.triangles for m in meshes]),
            np.concatenate([m.normals for m in meshes]),
            np.concatenate([m.colors for m in meshes]),
            meshes[0].material)
        self.static = merge(self.parts)
        self.glass_mesh = merge(self.glass)
        def rgba(mesh, alpha):
            return np.concatenate(
                (mesh.colors, np.full((*mesh.colors.shape[:2], 1), alpha)), axis=-1)
        self.raster.set_meshes([
            (self.static.triangles, self.static.normals, rgba(self.static, 1.), MATERIAL_METAL),
            (self.ball.triangles, self.ball.normals, rgba(self.ball, 1.), MATERIAL_BALL),
            (self.glass_mesh.triangles, self.glass_mesh.normals, rgba(self.glass_mesh, 0.), MATERIAL_GLASS),
            (self.floor[0].triangles, self.floor[0].normals, self.floor[0].colors, MATERIAL_GRID),
        ])

    def set_strength(self, value):
        value = float(np.clip(value, 0., 1.))
        if value != self.strength:
            self.strength = value
            self.update()

    def _mark_interaction(self):
        self.last_interaction = time.monotonic()

    def _auto_tick(self):
        # Turntable rotates while the user is away; any gesture takes over and
        # the spin quietly resumes AUTO_RESUME seconds after the last gesture.
        if (self.auto_enabled and self.drag is None
                and time.monotonic()-self.last_interaction >= AUTO_RESUME):
            self.yaw += SPIN_SPEED
            self._spinning = True
            self.update()
        elif self._spinning:
            self._spinning = False
            self.update()  # one sharp repaint once the spin settles

    def rotation(self):
        cy, sy = np.cos(self.yaw), np.sin(self.yaw)
        cp, sp = np.cos(self.pitch), np.sin(self.pitch)
        return np.array(((cy, 0, sy), (sp*sy, cp, -sp*cy), (-cp*sy, sp, cp*cy)))

    def project(self, points, width, height):
        scale = min((width-56)/3.8, (height-100)/3.85)*self.zoom
        factor = scale*12/(12-points[..., 2])
        return np.stack((width/2+points[..., 0]*factor,
                         height*.50-points[..., 1]*factor), axis=-1)

    def attributes(self, mesh, transformed, rotation):
        if mesh.material == "unlit":
            return np.concatenate((mesh.colors, np.ones((*mesh.colors.shape[:2], 1))), axis=-1)
        if mesh.material == "grid":
            normals = mesh.normals @ rotation.T
            eye = normalized(np.array((0,0,12))-transformed)
            facing = np.sum(normals*eye, axis=-1)
            # The grid dissolves at grazing angles and vanishes below the ground
            # plane, so looking up from underneath never hides the scene behind it.
            fade = np.clip(facing/.16, 0., 1.)**1.35
            return np.concatenate((mesh.colors[..., :3], mesh.colors[..., 3:4]*fade[..., None]), axis=-1)
        normals = mesh.normals @ rotation.T
        eye = normalized(np.array((0,0,12))-transformed)
        facing = np.sum(normals*eye, axis=-1)
        if mesh.material == "glass":
            fresnel = (1-np.abs(facing))**3
            # Studio strip reflections on the cylindrical surface, not opaque blue paint.
            reflection = 2*facing[..., None]*normals-eye
            strip = np.exp(-((reflection[..., 0]+.45)/.075)**2)*np.clip(reflection[..., 2], 0, 1)
            secondary = np.exp(-((reflection[..., 0]-.72)/.045)**2)*np.clip(reflection[..., 2], 0, 1)
            alpha = np.clip(.025+.30*fresnel+.22*strip+.12*secondary, 0, .48)
            colors = mesh.colors + (strip+secondary)[..., None]*45
        else:
            key = normalized(np.array((-.6, .8, 1.0)))
            fill = normalized(np.array((.9, .3, -.5)))
            diffuse = .30+.60*np.maximum(0, normals @ key)+.22*np.maximum(0, normals @ fill)
            halfway = normalized(eye+key)
            # Integer exponents via repeated squaring: a few cheap multiplies
            # instead of a libm pow() call per vertex. 80 = 64+16, 55 = 32+16+4+2+1.
            s = np.maximum(0, np.sum(normals*halfway, axis=-1))
            s2 = s*s
            s4 = s2*s2
            s8 = s4*s4
            s16 = s8*s8
            s32 = s16*s16
            s64 = s32*s32
            specular = s64*s16 if mesh.material == "ball" else s32*s16*s4*s2*s
            colors = mesh.colors*diffuse[..., None] + specular[..., None]*100
            alpha = np.ones(facing.shape)
        return np.concatenate((np.clip(colors, 0, 255), alpha[..., None]), axis=-1)

    def shadows(self, rotation, width, height):
        """Planar ground shadows: lit faces of the scene projected onto the grid
        plane along a fixed world light, softer for parts higher above it."""
        plane, light = -.1445, normalized(np.array((-.32, -1., -.42)))
        up = np.array((0, 1., 0)) @ rotation.T
        coordinates, depths, colors = [], [], []
        for meshes, tint in (((self.static, self.ball), 1.), ((self.glass_mesh,), .18)):
            for mesh in meshes:
                offset = np.array((0, self.strength*BALL_TRAVEL if mesh is self.ball else 0, 0))
                world, normals = mesh.triangles+offset, mesh.normals
                lit = np.sum(normals*light, axis=-1) < 0
                keep = lit.any(axis=1)
                if not keep.any():
                    continue
                world, normals, lit = world[keep], normals[keep], lit[keep]
                projected = world + light*((plane-world[..., 1:2])/light[1])
                camera = (projected-(0, 1.51, 0)) @ rotation.T
                eye = normalized(np.array((0, 0, 12))-camera)
                fade = np.clip(np.sum(eye*up, axis=-1)/.16, 0., 1.)**1.35
                alpha = np.clip(.5-.13*(world[..., 1]-plane), .08, .5)*tint*fade*lit
                if mesh is self.ball:
                    alpha *= 1.2  # the lifted ball's travelling shadow sells the signal
                visible = alpha.max(axis=1) >= 1/255
                if not visible.all():
                    # Every appended shadow array must shrink together, or the
                    # coordinate/color lengths drift apart and the render falls
                    # over exactly when the camera dips below the ground plane.
                    camera, alpha = camera[visible], alpha[visible]
                    world, lit = world[visible], lit[visible]
                coordinates.append(self.project(camera, width, height))
                depths.append(camera[..., 2]-.03)
                colors.append(np.concatenate(
                    (np.broadcast_to((8, 9, 11), world.shape), alpha[..., None]), axis=-1))
        if not coordinates:
            return np.zeros((0, 3, 2)), np.zeros((0, 3)), np.zeros((0, 3, 4))
        return (np.concatenate(coordinates), np.concatenate(depths), np.concatenate(colors))

    def render_image(self, width, height):
        # The whole frame pipeline lives in the native scene: rotation, culling,
        # lighting, ground shadows, painter sorting and rasterization. Python
        # only feeds the camera state.
        return self.raster.render(self.yaw, self.pitch, self.zoom,
                                  self.strength*BALL_TRAVEL, width, height)

    def paintEvent(self, event):
        # Supersampling keeps glass rims, machined edges and soft shadow penumbrae
        # legible without jagged silhouettes. Interactions and the turntable spin
        # render at interactive quality; settling down triggers one sharp repaint.
        now = time.monotonic()
        busy = (self.drag is not None or now-self.last_interaction < INTERACTION_LAG
                or self._spinning)
        width, height = self.width(), self.height()
        factor = min(1. if busy else 2.5, 2400/max(width, height))
        image = self.render_image(max(1, int(width*factor)), max(1, int(height*factor)))
        painter = QtGui.QPainter(self)
        painter.setRenderHint(QtGui.QPainter.RenderHint.SmoothPixmapTransform)
        painter.drawImage(self.rect(), image)
        painter.setPen(QtGui.QColor("#f6f5f4"))
        painter.drawText(14, 26, f"Сила входа: {self.strength:.2f}")
        if self.hasFocus():
            painter.setPen(QtGui.QPen(QtGui.QColor("#99c1f1"), 2))
            painter.drawRoundedRect(self.rect().adjusted(2, 2, -2, -2), 8, 8)
        if busy != self._was_busy:
            self._was_busy = busy
            if not busy:
                QtCore.QTimer.singleShot(0, self.update)

    def mousePressEvent(self, event):
        if event.button() == QtCore.Qt.MouseButton.LeftButton:
            self.setFocus()
            self._mark_interaction()
            self.drag = event.position()
            self.setCursor(QtCore.Qt.CursorShape.ClosedHandCursor)

    def mouseMoveEvent(self, event):
        if self.drag is not None:
            self._mark_interaction()
            delta = event.position()-self.drag
            self.yaw += delta.x()*.008
            self.pitch = float(np.clip(self.pitch+delta.y()*.008, -.65, .85))
            self.drag = event.position()
            self.update()

    def mouseReleaseEvent(self, event):
        self._mark_interaction()
        self.drag = None
        self.setCursor(QtCore.Qt.CursorShape.OpenHandCursor)

    def wheelEvent(self, event):
        self._mark_interaction()
        self.zoom = float(np.clip(self.zoom*1.1**(event.angleDelta().y()/120), .65, 1.65))
        self.update()

    def keyPressEvent(self, event):
        self._mark_interaction()
        key = event.key()
        if key == QtCore.Qt.Key.Key_Space:
            self.auto_enabled = not self.auto_enabled
        elif key in (QtCore.Qt.Key.Key_Left, QtCore.Qt.Key.Key_Right):
            self.yaw += -.12 if key == QtCore.Qt.Key.Key_Left else .12
        elif key in (QtCore.Qt.Key.Key_Up, QtCore.Qt.Key.Key_Down):
            self.pitch = float(np.clip(self.pitch+(.12 if key == QtCore.Qt.Key.Key_Up else -.12), -.65, .85))
        elif key in (QtCore.Qt.Key.Key_Plus, QtCore.Qt.Key.Key_Equal, QtCore.Qt.Key.Key_Minus):
            self.zoom = float(np.clip(self.zoom*(1/1.1 if key == QtCore.Qt.Key.Key_Minus else 1.1), .65, 1.65))
        elif key == QtCore.Qt.Key.Key_Home:
            self.yaw, self.pitch, self.zoom = DEFAULT_CAMERA
        else:
            super().keyPressEvent(event)
            return
        self.update()

    def focusInEvent(self, event):
        super().focusInEvent(event)
        self.update()

    def focusOutEvent(self, event):
        super().focusOutEvent(event)
        self.update()
