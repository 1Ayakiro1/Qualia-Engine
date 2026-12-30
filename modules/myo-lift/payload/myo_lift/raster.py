import ctypes
from pathlib import Path

import numpy as np
from PySide6 import QtGui


MATERIAL_METAL, MATERIAL_BALL, MATERIAL_GLASS, MATERIAL_GRID = 0, 1, 2, 3


class SceneRenderer:
    """Full native frame pipeline: geometry is uploaded once, then every frame
    is just a camera. The library does rotation, culling, lighting, shadows,
    sorting and rasterization; Python work per frame is a single call."""

    def __init__(self):
        self.library = ctypes.CDLL(str(Path(__file__).parent / "assets/libraster.so"))
        doubles = np.ctypeslib.ndpointer(dtype=np.float64, flags="C_CONTIGUOUS")
        bytes_ = np.ctypeslib.ndpointer(dtype=np.uint8, flags="C_CONTIGUOUS")
        self.library.scene_new.restype = ctypes.c_void_p
        self.library.scene_add_mesh.argtypes = [ctypes.c_void_p, doubles, doubles, doubles,
                                                ctypes.c_int, ctypes.c_int]
        self.library.scene_render.argtypes = [ctypes.c_void_p, ctypes.c_double, ctypes.c_double,
                                              ctypes.c_double, ctypes.c_double,
                                              ctypes.c_int, ctypes.c_int, bytes_]
        self.library.scene_free.argtypes = [ctypes.c_void_p]
        self.handle = None
        self.pixels = None

    def set_meshes(self, meshes):
        """meshes: iterable of (triangles n*3*3, normals n*3*3, colors n*3*4,
        material). Shapes and finiteness are validated once, at upload."""
        if self.handle is not None:
            self.library.scene_free(self.handle)
            self.handle = None
        prepared = []
        for triangles, normals, colors, material in meshes:
            faces = len(triangles)
            if triangles.shape != (faces, 3, 3) or normals.shape != (faces, 3, 3) \
                    or colors.shape != (faces, 3, 4) or faces == 0:
                raise ValueError("Expected per-vertex triangles, normals and RGBA colors")
            if not all(np.isfinite(array).all() for array in (triangles, normals, colors)):
                raise ValueError("Non-finite scene geometry")
            if material not in (MATERIAL_METAL, MATERIAL_BALL, MATERIAL_GLASS, MATERIAL_GRID):
                raise ValueError("Unknown material")
            prepared.append((np.ascontiguousarray(triangles, np.float64),
                             np.ascontiguousarray(normals, np.float64),
                             np.ascontiguousarray(colors, np.float64), faces, material))
        self.handle = self.library.scene_new()
        for triangles, normals, colors, faces, material in prepared:
            self.library.scene_add_mesh(self.handle, triangles, normals, colors, faces, material)

    def render(self, yaw, pitch, zoom, lift, width, height):
        if self.handle is None or width <= 0 or height <= 0:
            raise ValueError("Scene renderer needs meshes and a positive viewport")
        shape = (height, width, 4)
        if self.pixels is None or self.pixels.shape != shape:
            self.pixels = np.empty(shape, dtype=np.uint8)
        self.library.scene_render(self.handle, float(yaw), float(pitch), float(zoom),
                                  float(lift), width, height, self.pixels)
        return QtGui.QImage(self.pixels.data, width, height, self.pixels.strides[0],
                            QtGui.QImage.Format.Format_RGBA8888)

    def __del__(self):
        if self.handle is not None and getattr(self, "library", None) is not None:
            self.library.scene_free(self.handle)
            self.handle = None


class Rasterizer:
    def __init__(self):
        self.library = ctypes.CDLL(str(Path(__file__).parent / "assets/libraster.so"))
        doubles = np.ctypeslib.ndpointer(dtype=np.float64, flags="C_CONTIGUOUS")
        bytes_ = np.ctypeslib.ndpointer(dtype=np.uint8, flags="C_CONTIGUOUS")
        self.library.rasterize_rgba.argtypes = [doubles, doubles, doubles, ctypes.c_int,
                                              ctypes.c_int, bytes_, ctypes.c_int, ctypes.c_int,
                                              ctypes.c_int, ctypes.c_double]
        self.library.rasterize_rgba.restype = None
        self.pixels = None

    def render(self, xy, depth, rgba, width, height, opaque_count=None):
        xy = np.ascontiguousarray(xy, dtype=np.float64)
        depth = np.ascontiguousarray(depth, dtype=np.float64)
        rgba = np.ascontiguousarray(rgba, dtype=np.float64)
        count = len(xy)
        if xy.shape != (count, 3, 2) or depth.shape != (count, 3) or rgba.shape != (count, 3, 4):
            raise ValueError("Expected triangle coordinates, depths and per-vertex RGBA")
        if not all(np.isfinite(array).all() for array in (xy, depth, rgba)):
            raise ValueError("Non-finite raster attributes")
        opaque_count = count if opaque_count is None else opaque_count
        if width <= 0 or height <= 0 or not 0 <= opaque_count <= count:
            raise ValueError("Invalid viewport or opaque face count")
        shape = (height, width, 4)
        if self.pixels is None or self.pixels.shape != shape:
            self.pixels = np.empty(shape, dtype=np.uint8)
        # 12 floats per face (pre-lit colors); the native scene renderer uses
        # the extended 22-float per-pixel-shading layout itself.
        self.library.rasterize_rgba(xy, depth, rgba, count, opaque_count,
                                    self.pixels, width, height, 12, 1.0)
        return QtGui.QImage(self.pixels.data, width, height, self.pixels.strides[0],
                            QtGui.QImage.Format.Format_RGBA8888)
