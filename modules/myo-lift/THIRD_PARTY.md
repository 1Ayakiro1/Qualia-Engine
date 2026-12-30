# Third-party components

- NumPy: BSD-3-Clause, https://numpy.org/doc/stable/license.html
- PySide6 / Shiboken / Qt: LGPLv3/GPLv3/commercial, module-dependent,
  https://doc.qt.io/qtforpython-6/licenses.html
- PyInstaller bootloader: GPL with distribution exception,
  https://pyinstaller.org/en/stable/license.html

Rasterization source originated from `modules/simulation/renderer.cpp` and is now rewritten in Rust (`raster-rs/`), keeping the same C ABI and drawing contract.
