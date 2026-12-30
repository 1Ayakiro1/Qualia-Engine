# MyoLift: направление интерфейса 0.1.1

Reading this as: desktop science demonstration for researchers and non-technical
audiences, using the existing GNOME-like Qualia dark-scene language, dial
ENERGY 1 / RHYTHM 1 / MOTION 1.

- Reuse NerveGears' #242424 background and #f6f5f4 text so the fork remains part
  of the same engine family; use the existing muted cyan for glass and focus.
- Keep one central 3D scene: the support, transparent cylinder and ball are the
  complete content, so no dashboard panels compete with the physical setup.
- Map normalized input strength directly to ball height, making the cause and
  effect legible without suggesting muscle decoding beyond the input contract.
- Camera orbit, zoom and reset support inspection of the cylinder and supports.
- The scene is static when no signal arrives; there is no fabricated sample stream.
- Neutral satin metal, beveled edges and actual annular mounts make the support
  read as a laboratory assembly rather than a set of overlapping primitives.
- The glass wall uses depth-tested alpha blending, grazing-angle reflections and
  narrow studio highlights so its volume stays visible without hiding the ball.
- A warm copper ball is the only saturated object, distinguishing the signal's
  effect from the passive glass and support without adding UI decoration.
- The camera fits the entire apparatus with breathing room; its shallow elevated
  three-quarter view exposes the open tube and base without foreshortening travel.
- The base stands on a Blender-style ground grid of thin translucent lines that
  dissolve toward the rim; no dark platform fill competes with the apparatus.
- The grid is depth-tested translucent geometry that fades at grazing angles and
  vanishes below the ground plane, so looking up from underneath never hides the
  scene behind it.
- Ground shadows are planar projections of the lit faces along one fixed world
  light; alpha fades with height above the plane, so contact is dark and the
  travelling ball casts a long, lighter shadow that sells the signal's effect.
- Shadows are depth-tested translucent faces drawn after the grid, so they
  darken the grid lines they fall on without ever covering the apparatus.
- The scene is a slow turntable by default; any mouse, wheel or keyboard gesture
  takes over immediately and the spin resumes 2.5 s after the last gesture.
  Space switches the turntable off until it is pressed again.
- The whole frame pipeline (rotation, backface culling, lighting, ground
  shadows, painter sorting, rasterization) runs in the native Rust scene, so
  Python only feeds the camera and spinning reaches display refresh rates.
- Frames render at interactive resolution while spinning or dragging and settle
  into one sharp high-supersampling repaint when idle, so motion stays smooth.
- Shading is per pixel (Phong) inside the native raster pass: interpolated
  camera-space normals plus the exact eye direction from an inverse
  projection give crisp specular highlights and Blender-style smooth surfaces,
  while unlit grid and shadow faces keep per-vertex alpha. Rounded boxes carry
  adaptive bevel sampling so the curved normal field never aliases into ribs.
- Heavier supersampling preserves glass edges, metal highlights and soft
  shadow penumbrae at both compact and presentation window sizes.
- Cantarell and 8/12/16 px spacing remain inherited from NerveGears for readable
  Russian labels and consistency with the existing module family.
