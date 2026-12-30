import ctypes
from pathlib import Path

import numpy as np
from PySide6 import QtGui


class Rasterizer:
    def __init__(self):
        self.library = ctypes.CDLL(str(Path(__file__).parent / "assets/libraster.so"))
        doubles = np.ctypeslib.ndpointer(dtype=np.float64, flags="C_CONTIGUOUS")
        bytes_ = np.ctypeslib.ndpointer(dtype=np.uint8, flags="C_CONTIGUOUS")
        self.library.rasterize.argtypes = [doubles, doubles, doubles, ctypes.c_int, bytes_, ctypes.c_int, ctypes.c_int]
        self.library.rasterize.restype = None
        self.library.rasterize_shaded.argtypes = [doubles, doubles, doubles, doubles, ctypes.c_int,
                                                  bytes_, ctypes.c_int, ctypes.c_int]
        self.library.rasterize_shaded.restype = None
        self._pixels = None
        self._shape = None

    def _buffer(self, width, height):
        shape = (height, width, 4)
        if self._shape != shape:
            self._pixels = np.empty(shape, dtype=np.uint8)
            self._shape = shape
        # The QImage aliases the reusable buffer. Callers draw it synchronously
        # before the next render, so no full-frame copy is needed.
        return QtGui.QImage(self._pixels.data, width, height, self._pixels.strides[0],
                            QtGui.QImage.Format.Format_RGBA8888)

    def render(self, xy, depth, colors, width, height):
        image = self._buffer(width, height)
        self.library.rasterize(np.ascontiguousarray(xy), np.ascontiguousarray(depth),
                               np.ascontiguousarray(colors), len(xy), self._pixels,
                               width, height)
        return image

    def render_shaded(self, xy, depth, face_colors, vertex_light, width, height):
        image = self._buffer(width, height)
        self.library.rasterize_shaded(np.ascontiguousarray(xy), np.ascontiguousarray(depth),
                                      np.ascontiguousarray(face_colors),
                                      np.ascontiguousarray(vertex_light), len(xy),
                                      self._pixels, width, height)
        return image
