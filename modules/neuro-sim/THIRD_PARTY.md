# Dependencies

- Python 3.14: PSF License, https://docs.python.org/3/license.html
- NumPy 2.5.5: BSD-3-Clause and bundled numerical-library licenses, https://numpy.org/doc/stable/license.html
- PySide6 / Shiboken / Qt 6.12.0: LGPLv3/GPLv3/commercial, module-dependent, https://doc.qt.io/qtforpython-6/licenses.html
- PyInstaller 6.22.3 bootloader: GPL with distribution exception, https://pyinstaller.org/en/stable/license.html

This module uses Qt Core, Gui and Widgets, not Qt WebEngine, Qt3D or PyOpenGL.
The existing Qualia icon is reused for packaging.
Reused scene, kinematics, physics and rasterizer sources come from the local
`modules/simulation` NerveGears project. The NeuroSim copy changes the palette,
camera and a threaded rasterizer pixel-offset bug without modifying that project.

`licenses/` includes Python's license and the LGPLv3/GPLv3 texts for Qt/PySide.
NumPy's upstream license tree is retained in `_internal/numpy-2.5.5.dist-info`.
The build helper and exact pinned requirements are provided in the source project;
Qt remains dynamically linked and replaceable. Public redistribution still needs
review of the full transitive native-library notices and source-offer obligations.

## Anatomical brain asset

Brain for Blender, Anderson Winkler:
https://brainder.org/research/brain-for-blender/

MRI-derived pial surfaces, cerebellar cortex and brain stem, licensed under
Creative Commons Attribution-ShareAlike 3.0 Unported (CC BY-SA 3.0):
https://creativecommons.org/licenses/by-sa/3.0/

The adapted `brain.npz` is also CC BY-SA 3.0. Changes: quadric simplification
to 70,000 triangles, axis permutation, centering, uniform scaling and conversion
from OBJ to numeric NPZ. Red activations are an illustrative runtime overlay,
not MRI measurements or an endorsement by the model's author.

`neuro_sim/assets/brain-source.json` records the original archive URLs, hashes,
surface names, before/after triangle counts and adapted asset hash. The full
license is bundled as `neuro_sim/assets/CC-BY-SA-3.0.txt`. Frozen packages keep
these files under `_internal/neuro_sim/assets/`.

## Robot asset

Franka Emika Panda visual meshes and MJCF hierarchy, Franka Emika and
MuJoCo Menagerie contributors, Apache License 2.0:
https://github.com/google-deepmind/mujoco_menagerie/tree/eea4c7431b63da8278b0ff31638e0b0e941cec0e/franka_emika_panda

Derived from the publicly available franka_ros robot description, as documented
in the bundled upstream `PANDA-UPSTREAM.md`. Adaptations: weld duplicate OBJ
vertices, simplify to 21,374 triangles, reduce materials to RGB, convert to NPZ.
The source joint hierarchy is retained. Runtime uses custom approximate inverse
kinematics and cube physics, not MuJoCo or manufacturer control software.
Neither the original authors nor the manufacturer endorse this demonstration.

`panda-source.json` records the pinned revision, original file hashes,
per-mesh changes, adapted asset hash and hierarchy. `PANDA-LICENSE.txt` contains
the complete upstream Apache-2.0 license; `panda-original.xml` preserves the
original robot description. These files are kept alongside `panda.npz` under
`neuro_sim/assets/`, or `_internal/neuro_sim/assets/` in frozen packages.

Development-only conversion dependency: fast-simplification 0.1.13, MIT,
https://github.com/pyvista/fast-simplification. It is not needed at runtime.

Qt libraries are dynamically linked, separately replaceable files in `_internal/`.
Keep all bundled license files with redistributions. Review upstream source and
license obligations before public redistribution. This is not a legal audit.
