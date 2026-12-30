//! MyoLift software rasterizer, Rust port of the former renderer.cpp.
//!
//! Same C ABI (`rasterize_rgba`), same drawing contract: triangles arrive
//! already depth-ordered with opaque faces first, translucent faces blend
//! back-to-front and are depth-tested against opaque geometry only.
//!
//! Optimizations over the C++ version:
//!   * 2D thread tiling with independent z-buffers for balanced load,
//!   * per-row exact edge seeds plus linear barycentric stepping across the
//!     row (three adds per pixel instead of three edge evaluations),
//!   * one reciprocal area per face instead of three divides per pixel,
//!   * zero-alpha pixels are skipped (faded grid lines and shadow rims stop
//!     consuming fill rate),
//!   * LTO single codegen unit release build.
use std::thread;

/// Raw pointer wrapper: tiles receive disjoint exclusive pixel regions, so the
/// pointer is safe to move into scoped threads (see the safety notes on `tile`).
#[derive(Clone, Copy)]
struct SendPtr(*mut u8);
unsafe impl Send for SendPtr {}

#[inline(always)]
fn edge(ax: f64, ay: f64, bx: f64, by: f64, x: f64, y: f64) -> f64 {
    (bx - ax) * (y - ay) - (by - ay) * (x - ax)
}

/// Top-left shared-edge ownership rule, identical to the C++ renderer.
#[inline(always)]
fn inclusive(ax: f64, ay: f64, bx: f64, by: f64) -> bool {
    by > ay || (by == ay && bx < ax)
}

#[allow(clippy::too_many_arguments)]
fn tile(
    xy: &[f64],
    depth: &[f64],
    rgba: &[f64],
    count: usize,
    opaque_count: usize,
    pixels: SendPtr,
    width: usize,
    height: usize,
    x0: usize,
    x1: usize,
    y0: usize,
    y1: usize,
    attrs_stride: usize,
    scale: f64,
) {
    let key = normalize3([-0.6, 0.8, 1.0]);
    let fill = normalize3([0.9, 0.3, -0.5]);
    let mut zbuffer = vec![-1e30f64; width * (y1 - y0)];
    for face in 0..count {
        let p = &xy[face * 6..face * 6 + 6];
        let z = &depth[face * 3..face * 3 + 3];
        let mut area = edge(p[0], p[1], p[2], p[3], p[4], p[5]);
        if area.abs() < 1e-9 {
            continue;
        }
        // Same winding fix as renderer.cpp: swap b and d on negative area.
        let (a, b, d) = if area < 0.0 { (0, 2, 1) } else { (0, 1, 2) };
        area = area.abs();
        let inv_area = 1.0 / area;
        let (ax, ay) = (p[a * 2], p[a * 2 + 1]);
        let (bx, by) = (p[b * 2], p[b * 2 + 1]);
        let (dx, dy) = (p[d * 2], p[d * 2 + 1]);
        // Bounding box in i64, clamped to the image and then to this tile; all
        // bounds stay signed until an emptiness check rules the face out, so a
        // face outside the tile can never turn into a wrap-around usize range.
        let left = (bx.min(dx).min(ax).floor() as i64).max(x0 as i64).max(0);
        let right = (bx.max(dx).max(ax).ceil() as i64)
            .min(x1 as i64 - 1)
            .min(width as i64 - 1);
        let first = (by.min(dy).min(ay).floor() as i64).max(y0 as i64).max(0);
        let last = (by.max(dy).max(ay).ceil() as i64).min(y1 as i64 - 1);
        if left > right || first > last {
            continue;
        }
        let (left, right) = (left as usize, right as usize);
        let (first, last) = (first as usize, last as usize);
        // Exact top-left shared-edge ownership, decided once per face.
        let e0 = inclusive(bx, by, dx, dy);
        let e1 = inclusive(dx, dy, ax, ay);
        let e2 = inclusive(ax, ay, bx, by);
        // Linear barycentric steps: across a row and down the rows.
        let step_x0 = by - dy;
        let step_x1 = dy - ay;
        let step_x2 = ay - by;
        let opaque = face < opaque_count;
        // Per-vertex attributes hoisted out of the pixel loop. The packed
        // layout is 12 color + 9 normal + 1 mode floats per face.
        let base = face * attrs_stride;
        let c = &rgba[base..base + 12];
        let phong = attrs_stride >= 22;
        let (na, nb, nd, mode) = if phong {
            (
                rgba[base+12..base+15].try_into().unwrap(),
                rgba[base+15..base+18].try_into().unwrap(),
                rgba[base+18..base+21].try_into().unwrap(),
                rgba[base+21],
            )
        } else {
            ([0.; 3], [0.; 3], [0.; 3], 0.)
        };
        let (car, cag, cab, caa) = (c[a * 4], c[a * 4 + 1], c[a * 4 + 2], c[a * 4 + 3]);
        let (cbr, cbg, cbb, cba) = (c[b * 4], c[b * 4 + 1], c[b * 4 + 2], c[b * 4 + 3]);
        let (cdr, cdg, cdb, cda) = (c[d * 4], c[d * 4 + 1], c[d * 4 + 2], c[d * 4 + 3]);
        let (za, zb, zd) = (z[a], z[b], z[d]);
        for y in first..=last {
            let py = y as f64 + 0.5;
            // Exact per-row seeds keep arithmetic identical to a fresh edge()
            // call at each row start, so shared edges stay owned by one face.
            let px = left as f64 + 0.5;
            let mut w0 = edge(bx, by, dx, dy, px, py);
            let mut w1 = edge(dx, dy, ax, ay, px, py);
            let mut w2 = edge(ax, ay, bx, by, px, py);
            for x in left..=right {
                // SAFETY: x is within 0..width and y within the tile's rows; the
                // zbuffer covers exactly the tile's rows across the full width;
                // pixel regions of concurrent tiles are disjoint by (x0,x1,y0,y1).
                let index = (y - y0) * width + x;
                let u = w0 * inv_area;
                let v = w1 * inv_area;
                let w = w2 * inv_area;
                let value_z = za * u + zb * v + zd * w;
                let visible = value_z > unsafe { *zbuffer.get_unchecked(index) }
                    && w0 >= 0.0
                    && (w0 > 0.0 || e0)
                    && w1 >= 0.0
                    && (w1 > 0.0 || e1)
                    && w2 >= 0.0
                    && (w2 > 0.0 || e2);
                if visible {
                    // SAFETY: same pixel, disjoint tile region, width*height*4 bytes.
                    let out = unsafe { pixels.0.add((y * width + x) * 4) };
                    if opaque {
                        unsafe {
                            if phong {
                                // Per-pixel Phong: interpolated normal plus the
                                // exact eye from the inverse projection. The
                                // reflected view vector is already unit length,
                                // so specular needs no extra normalization.
                                let mut n = [
                                    na[0]*u + nb[0]*v + nd[0]*w,
                                    na[1]*u + nb[1]*v + nd[1]*w,
                                    na[2]*u + nb[2]*v + nd[2]*w,
                                ];
                                normalize3_mut(&mut n);
                                let denom = 12. - value_z;
                                let ex = (x as f64 + 0.5 - width as f64/2.)*denom/scale;
                                let ey = (height as f64/2. - (y as f64 + 0.5))*denom/scale;
                                let eye = normalize3([-ex, -ey, denom]);
                                let facing = dot3(&n, &eye);
                                let diffuse = 0.30 + 0.60*dot3(&n, &key).max(0.)
                                    + 0.22*dot3(&n, &fill).max(0.);
                                let refl = [
                                    2.*facing*n[0] - eye[0],
                                    2.*facing*n[1] - eye[1],
                                    2.*facing*n[2] - eye[2],
                                ];
                                let spec = pow_squared(dot3(&n, &refl).max(0.),
                                                       mode.max(0.) as u32);
                                let cr = car*u + cbr*v + cdr*w;
                                let cg = cag*u + cbg*v + cdg*w;
                                let cb = cab*u + cbb*v + cdb*w;
                                *out = (cr*diffuse + spec*100.).round().clamp(0.0, 255.0) as u8;
                                *out.add(1) = (cg*diffuse + spec*100.).round().clamp(0.0, 255.0) as u8;
                                *out.add(2) = (cb*diffuse + spec*100.).round().clamp(0.0, 255.0) as u8;
                            } else {
                                *out = (car * u + cbr * v + cdr * w).round().clamp(0.0, 255.0) as u8;
                                *out.add(1) =
                                    (cag * u + cbg * v + cdg * w).round().clamp(0.0, 255.0) as u8;
                                *out.add(2) =
                                    (cab * u + cbb * v + cdb * w).round().clamp(0.0, 255.0) as u8;
                            }
                            *zbuffer.get_unchecked_mut(index) = value_z;
                        }
                    } else {
                        let (src_r, src_g, src_b, alpha) = if mode < 0. {
                            // Per-pixel glass: fresnel rim and studio strips.
                            let mut n = [
                                na[0]*u + nb[0]*v + nd[0]*w,
                                na[1]*u + nb[1]*v + nd[1]*w,
                                na[2]*u + nb[2]*v + nd[2]*w,
                            ];
                            normalize3_mut(&mut n);
                            let denom = 12. - value_z;
                            let ex = (x as f64 + 0.5 - width as f64/2.)*denom/scale;
                            let ey = (height as f64/2. - (y as f64 + 0.5))*denom/scale;
                            let eye = normalize3([-ex, -ey, denom]);
                            let facing = dot3(&n, &eye);
                            let fresnel = (1. - facing.abs()).powi(3);
                            let refl = [
                                2.*facing*n[0] - eye[0],
                                2.*facing*n[1] - eye[1],
                                2.*facing*n[2] - eye[2],
                            ];
                            let strip = (-(refl[0]+0.45)/0.075).powi(2);
                            let secondary = (-(refl[0]-0.72)/0.045).powi(2);
                            let strip = (-strip).exp()*refl[2].clamp(0., 1.);
                            let secondary = (-secondary).exp()*refl[2].clamp(0., 1.);
                            let boost = (strip+secondary)*45.;
                            let alpha = (0.025 + 0.30*fresnel + 0.22*strip
                                + 0.12*secondary).clamp(0., 0.48);
                            (
                                car*u + cbr*v + cdr*w + boost,
                                cag*u + cbg*v + cdg*w + boost,
                                cab*u + cbb*v + cdb*w + boost,
                                alpha,
                            )
                        } else {
                            (
                                car*u + cbr*v + cdr*w,
                                cag*u + cbg*v + cdg*w,
                                cab*u + cbb*v + cdb*w,
                                caa*u + cba*v + cda*w,
                            )
                        };
                        let alpha = alpha.clamp(0.0, 1.0);
                        if alpha > 0.0 {
                            let blend = |src: f64, dst: u8| -> u8 {
                                (src * alpha + dst as f64 * (1.0 - alpha))
                                    .round()
                                    .clamp(0.0, 255.0) as u8
                            };
                            unsafe {
                                *out = blend(src_r, *out);
                                *out.add(1) = blend(src_g, *out.add(1));
                                *out.add(2) = blend(src_b, *out.add(2));
                            }
                        }
                    }
                }
                w0 += step_x0;
                w1 += step_x1;
                w2 += step_x2;
            }
        }
    }
}

/// Effective CPU budget: cgroup limits (containers often expose the host core
/// count while throttling to a fraction of it) capped by available parallelism.
fn thread_budget() -> usize {
    static BUDGET: std::sync::OnceLock<usize> = std::sync::OnceLock::new();
    *BUDGET.get_or_init(thread_budget_uncached)
}

fn thread_budget_uncached() -> usize {
    let available = std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(1);
    let mut quota = physical_cores(available);
    if let Ok(text) = std::fs::read_to_string("/sys/fs/cgroup/cpu.max") {
        let mut parts = text.split_whitespace();
        let limit = parts.next().unwrap_or("max");
        let period = parts.next().and_then(|v| v.parse::<f64>().ok()).unwrap_or(1.0);
        if limit != "max" {
            if let Ok(value) = limit.parse::<f64>() {
                quota = quota.min((value / period).ceil().max(1.0) as usize);
            }
        }
    } else if let Ok(text) = std::fs::read_to_string("/sys/fs/cgroup/cpu/cpu.cfs_quota_us") {
        let period = std::fs::read_to_string("/sys/fs/cgroup/cpu/cpu.cfs_period_us")
            .ok()
            .and_then(|v| v.trim().parse::<f64>().ok())
            .unwrap_or(1.0);
        if let Ok(value) = text.trim().parse::<f64>() {
            if value > 0.0 {
                quota = quota.min((value / period).ceil().max(1.0) as usize);
            }
        }
    }
    quota.clamp(1, 8)
}

/// Hyper-threaded siblings share execution ports and memory bandwidth, which
/// throttles this memory-heavy rasterizer; count distinct (socket, core) pairs
/// from /proc/cpuinfo and ignore the SMT doubling.
fn physical_cores(available: usize) -> usize {
    let text = match std::fs::read_to_string("/proc/cpuinfo") {
        Ok(text) => text,
        Err(_) => return available,
    };
    let mut cores = std::collections::HashSet::new();
    let mut socket = None;
    let mut core = None;
    for line in text.lines() {
        if line.trim().is_empty() {
            match (socket, core) {
                (Some(s), Some(c)) => {
                    cores.insert((s, c));
                }
                _ => {}
            }
            socket = None;
            core = None;
            continue;
        }
        if let Some((key, value)) = line.split_once(':') {
            let value = value.trim();
            match key.trim() {
                "physical id" => socket = Some(value.to_owned()),
                "core id" => core = Some(value.to_owned()),
                _ => {}
            }
        }
    }
    if let Some((s, c)) = socket.zip(core) {
        cores.insert((s, c));
    }
    if cores.is_empty() {
        available
    } else {
        available.min(cores.len())
    }
}

/// C ABI compatible with the former renderer.cpp entry point.
///
/// # Safety
/// `xy`/`depth`/`rgba` must be valid for `count` triangles in per-vertex layout,
/// `pixels` for `width*height*4` bytes. The Python caller checks all shapes and
/// finiteness before this call and keeps the buffers alive for the duration.
#[no_mangle]
pub unsafe extern "C" fn rasterize_rgba(
    xy: *const f64,
    depth: *const f64,
    rgba: *const f64,
    count: i32,
    opaque_count: i32,
    pixels: *mut u8,
    width: i32,
    height: i32,
    attrs_stride: i32,
    scale: f64,
) {
    if width <= 0 || height <= 0 || count < 0 || opaque_count < 0
        || !(attrs_stride == 12 || attrs_stride >= 22) || !scale.is_finite()
    {
        return;
    }
    let (width, height) = (width as usize, height as usize);
    let count = count as usize;
    let opaque_count = (opaque_count as usize).min(count);
    let (xy, depth, rgba) = (
        std::slice::from_raw_parts(xy, count * 6),
        std::slice::from_raw_parts(depth, count * 3),
        std::slice::from_raw_parts(rgba, count * 12),
    );
    std::slice::from_raw_parts_mut(pixels, width * height * 4)
        .chunks_exact_mut(4)
        .for_each(|px| {
            px[0] = 36;
            px[1] = 36;
            px[2] = 36;
            px[3] = 255;
        });
    raster_pass(xy, depth, rgba, count, opaque_count, pixels, width, height,
                attrs_stride as usize, scale);
}

/// Spawn the 2D thread tiling and rasterize the face arrays into `pixels`.
///
/// # Safety
/// Same contract as `rasterize_rgba`; `xy`/`depth`/`rgba` are read-only for the
/// duration and `pixels` covers `width*height*4` bytes.
unsafe fn raster_pass(
    xy: &[f64],
    depth: &[f64],
    rgba: &[f64],
    count: usize,
    opaque_count: usize,
    pixels: *mut u8,
    width: usize,
    height: usize,
    attrs_stride: usize,
    scale: f64,
) {
    let threads = thread_budget();
    let ty = ((threads as f64).sqrt().round() as usize).clamp(1, height.max(1));
    let tx = threads.div_ceil(ty).clamp(1, width.max(1));
    thread::scope(|scope| {
        for ty_i in 0..ty {
            for tx_i in 0..tx {
                let y0 = height * ty_i / ty;
                let y1 = height * (ty_i + 1) / ty;
                let x0 = width * tx_i / tx;
                let x1 = width * (tx_i + 1) / tx;
                if y0 == y1 || x0 == x1 {
                    continue;
                }
                // SAFETY: pixel rectangles are disjoint across tiles; xy, depth
                // and rgba are read-only and outlive the scoped threads.
                let pixels = SendPtr(pixels);
                scope.spawn(move || {
                    tile(
                        xy,
                        depth,
                        rgba,
                        count,
                        opaque_count,
                        pixels,
                        width,
                        height,
                        x0,
                        x1,
                        y0,
                        y1,
                        attrs_stride,
                        scale,
                    )
                });
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn translucent_blends_over_opaque() {
        let xy = [1.,1., 7.,1., 1.,7.,  1.,1., 7.,1., 1.,7.];
        let depth = [0.,0.,0., 1.,1.,1.];
        let rgba = [200.,80.,40.,1., 200.,80.,40.,1., 200.,80.,40.,1.,
                    100.,200.,220.,0.25, 100.,200.,220.,0.25, 100.,200.,220.,0.25];
        let mut pixels = [0u8; 8*8*4];
        tile(&xy, &depth, &rgba, 2, 1, SendPtr(pixels.as_mut_ptr()), 8, 8, 0, 8, 0, 8, 12, 140.);
        let i = (2*8 + 2)*4;
        assert_eq!(&pixels[i..i+3], &[175, 110, 85], "blended pixel");
    }
}

// ---------------------------------------------------------------------------
// Scene pipeline: geometry lives in the library; each frame only feeds the
// camera, so Python's per-frame numpy work disappears entirely.
// ---------------------------------------------------------------------------

pub const MAT_METAL: u8 = 0;
pub const MAT_BALL: u8 = 1;
pub const MAT_GLASS: u8 = 2;
pub const MAT_GRID: u8 = 3;

/// Per-face render output: 3 projected vertices (x, y), 3 depths, 3 RGBA
/// colors, per-vertex camera-space normals [21..30] and a shader mode [30]
/// (55/80 lit, -1 per-pixel glass, 0 unlit). The raster pass packs this as
/// 12 color + 9 normal + 1 mode = 22 floats per face; with 12 it falls back
/// to the legacy pre-lit per-vertex layout.
#[derive(Clone, Copy)]
struct Face([f64; 31]);

struct Mesh {
    tris: Vec<f64>,    // faces * 9
    normals: Vec<f64>, // faces * 9
    colors: Vec<f64>,  // faces * 12 (rgba per vertex)
    material: u8,
    faces: usize,
}

pub struct Scene {
    meshes: Vec<Mesh>,
}

#[inline]
fn normalize3(v: [f64; 3]) -> [f64; 3] {
    let len = (v[0]*v[0] + v[1]*v[1] + v[2]*v[2]).sqrt().max(1e-12);
    [v[0]/len, v[1]/len, v[2]/len]
}

#[inline]
fn normalize3_mut(v: &mut [f64; 3]) {
    let len = (v[0]*v[0] + v[1]*v[1] + v[2]*v[2]).sqrt().max(1e-12);
    v[0] /= len;
    v[1] /= len;
    v[2] /= len;
}

#[inline]
fn dot3(a: &[f64; 3], b: &[f64; 3]) -> f64 {
    a[0]*b[0] + a[1]*b[1] + a[2]*b[2]
}

#[inline]
fn pow_squared(mut s: f64, exponent: u32) -> f64 {
    // s^exponent by binary exponentiation over already-computed squares.
    let mut result = 1.0;
    let mut base = s;
    let mut e = exponent;
    while e > 0 {
        if e & 1 == 1 { result *= base; }
        base *= base;
        e >>= 1;
    }
    result
}

/// Run `body(start, end)` over face ranges in parallel; the chunks are kept in
/// face order so mesh/face sequencing survives the parallel map.
fn parallel_map<R, F>(total: usize, body: F) -> Vec<R>
where
    R: Send,
    F: Fn(usize, usize) -> Vec<R> + Send + Sync,
{
    if total == 0 { return Vec::new(); }
    let threads = thread_budget();
    let chunk = total.div_ceil(threads);
    thread::scope(|scope| {
        let body = &body;
        let mut handles = Vec::new();
        let mut start = 0;
        while start < total {
            let end = (start + chunk).min(total);
            handles.push(scope.spawn(move || body(start, end)));
            start = end;
        }
        let mut out = Vec::new();
        for handle in handles { out.append(&mut handle.join().unwrap()); }
        out
    })
}

/// Same parallel map, but over a list of meshes with one spawn per thread for
/// the whole list: a few large spawns beat dozens of per-mesh ones per frame.
fn parallel_mesh_faces<R, F>(meshes: &[&Mesh], body: F) -> Vec<R>
where
    R: Send,
    F: Fn(&Mesh, usize, usize) -> Vec<R> + Send + Sync,
{
    let offsets = meshes
        .iter()
        .scan(0usize, |used, mesh| {
            let start = *used;
            *used += mesh.faces;
            Some((start, mesh.faces))
        })
        .collect::<Vec<_>>();
    let total: usize = offsets.iter().map(|(_, len)| *len).sum();
    if total == 0 { return Vec::new(); }
    let threads = thread_budget();
    let chunk = total.div_ceil(threads);
    let meshes_and_offsets: Vec<(&Mesh, usize, usize)> = meshes
        .iter()
        .copied()
        .zip(offsets.iter())
        .map(|(mesh, (start, len))| (mesh, *start, *len))
        .collect();
    thread::scope(|scope| {
        let body = &body;
        let meshes_and_offsets = &meshes_and_offsets;
        let mut handles = Vec::new();
        let mut start = 0;
        while start < total {
            let end = (start + chunk).min(total);
            handles.push(scope.spawn(move || {
                let mut out = Vec::new();
                for (mesh, offset, len) in meshes_and_offsets {
                    // Explicit overlap test first: naive max/min subtraction
                    // underflows for meshes that lie entirely outside the chunk.
                    let overlap_start = (*offset).max(start);
                    let overlap_end = (offset + len).min(end);
                    if overlap_start < overlap_end {
                        out.append(&mut body(mesh, overlap_start - offset, overlap_end - offset));
                    }
                }
                out
            }));
            start = end;
        }
        let mut out = Vec::new();
        for handle in handles { out.append(&mut handle.join().unwrap()); }
        out
    })
}

/// Face index range -> world vertices with the optional ball lift applied.
#[inline]
fn world_vertex(mesh: &Mesh, face: usize, vertex: usize, lift: f64) -> [f64; 3] {
    let base = (face * 3 + vertex) * 3;
    let mut w = [mesh.tris[base], mesh.tris[base+1], mesh.tris[base+2]];
    if mesh.material == MAT_BALL { w[1] += lift; }
    w
}

/// Transform, cull and light the metal/ball faces of one mesh chunk.
fn lit_faces(
    mesh: &Mesh, start: usize, end: usize,
    rot: [[f64; 3]; 3], cam: [f64; 3], scale: f64, width: usize, height: usize, lift: f64,
) -> Vec<Face> {
    // Lighting happens per pixel in the raster pass; here we only carry the
    // base color, camera-space normal, eye vector and specular exponent.
    let exponent = if mesh.material == MAT_BALL { 80. } else { 55. };
    let mut out = Vec::new();
    for face in start..end {
        // Backface culling against the world-space camera position.
        let mut any_facing = false;
        for v in 0..3 {
            let w = world_vertex(mesh, face, v, lift);
            let mut view = [0.; 3];
            for k in 0..3 { view[k] = cam[k] - w[k] - if k == 1 { 1.51 } else { 0. }; }
            let mut n = [0.; 3];
            for k in 0..3 { n[k] = mesh.normals[(face*3+v)*3+k]; }
            if dot3(&n, &view) > 0. { any_facing = true; break; }
        }
        if !any_facing { continue; }
        let mut face_out = Face([0.; 31]);
        for v in 0..3 {
            let w = world_vertex(mesh, face, v, lift);
            // transformed_j = dot(w - (0,1.51,0), rot row j), matching w @ rot.T.
            let mut t = [0.; 3];
            for j in 0..3 {
                t[j] = (w[0]-0.)*rot[j][0] + (w[1]-1.51)*rot[j][1] + (w[2]-0.)*rot[j][2];
            }
            let factor = scale*12./(12. - t[2]);
            face_out.0[v*2] = width as f64/2. + t[0]*factor;
            face_out.0[v*2+1] = height as f64*0.5 - t[1]*factor;
            face_out.0[6+v] = t[2];
            face_out.0[21+v*3] = dot3(&mesh.normals[(face*3+v)*3..(face*3+v)*3+3].try_into().unwrap(), &rot[0]);
            face_out.0[22+v*3] = dot3(&mesh.normals[(face*3+v)*3..(face*3+v)*3+3].try_into().unwrap(), &rot[1]);
            face_out.0[23+v*3] = dot3(&mesh.normals[(face*3+v)*3..(face*3+v)*3+3].try_into().unwrap(), &rot[2]);
            for ch in 0..3 {
                face_out.0[9+v*4+ch] = mesh.colors[(face*3+v)*4+ch] as f64;
            }
            face_out.0[9+v*4+3] = 1.;
        }
        face_out.0[30] = exponent;
        out.push(face_out);
    }
    out
}

/// Fresnel glass faces: thin alpha, grazing reflections and studio strips.
/// Fresnel glass faces: thin alpha, grazing reflections and studio strips.
/// The fresnel/strip shading itself runs per pixel in the raster pass (mode
/// -1); this builder only projects and stores base colors, normals and eyes.
fn glass_faces(
    mesh: &Mesh, start: usize, end: usize,
    rot: [[f64; 3]; 3], scale: f64, width: usize, height: usize,
) -> Vec<Face> {
    let mut out = Vec::new();
    for face in start..end {
        let mut face_out = Face([0.; 31]);
        for v in 0..3 {
            let w = world_vertex(mesh, face, v, 0.);
            let mut t = [0.; 3];
            for j in 0..3 {
                t[j] = w[0]*rot[j][0] + (w[1]-1.51)*rot[j][1] + w[2]*rot[j][2];
            }
            let factor = scale*12./(12. - t[2]);
            face_out.0[v*2] = width as f64/2. + t[0]*factor;
            face_out.0[v*2+1] = height as f64*0.5 - t[1]*factor;
            face_out.0[6+v] = t[2];
            face_out.0[21+v*3] = dot3(&mesh.normals[(face*3+v)*3..(face*3+v)*3+3].try_into().unwrap(), &rot[0]);
            face_out.0[22+v*3] = dot3(&mesh.normals[(face*3+v)*3..(face*3+v)*3+3].try_into().unwrap(), &rot[1]);
            face_out.0[23+v*3] = dot3(&mesh.normals[(face*3+v)*3..(face*3+v)*3+3].try_into().unwrap(), &rot[2]);
            for ch in 0..3 {
                face_out.0[9+v*4+ch] = mesh.colors[(face*3+v)*4+ch];
            }
            face_out.0[9+v*4+3] = 0.025;
        }
        face_out.0[30] = -1.;
        out.push(face_out);
    }
    out
}

/// Grid faces: baked colors with per-vertex alpha, faded by the grazing angle
/// and culled entirely when the camera dips below the ground plane.
fn grid_faces(
    mesh: &Mesh, start: usize, end: usize,
    rot: [[f64; 3]; 3], scale: f64, width: usize, height: usize,
) -> Vec<Face> {
    let mut out = Vec::new();
    let up = [rot[0][1], rot[1][1], rot[2][1]]; // camera-space (0,1,0)
    for face in start..end {
        let mut face_out = Face([0.; 31]);
        let mut visible = false;
        for v in 0..3 {
            let w = world_vertex(mesh, face, v, 0.);
            let mut t = [0.; 3];
            for j in 0..3 {
                t[j] = w[0]*rot[j][0] + (w[1]-1.51)*rot[j][1] + w[2]*rot[j][2];
            }
            let factor = scale*12./(12. - t[2]);
            face_out.0[v*2] = width as f64/2. + t[0]*factor;
            face_out.0[v*2+1] = height as f64*0.5 - t[1]*factor;
            face_out.0[6+v] = t[2];
            let eye = normalize3([0. - t[0], 0. - t[1], 12. - t[2]]);
            // Grid normals are all (0,1,0): the rotated normal is rot column 1.
            let facing = up[0]*eye[0] + up[1]*eye[1] + up[2]*eye[2];
            let fade = ((facing/0.16).clamp(0., 1.)).powf(1.35);
            for ch in 0..3 {
                face_out.0[9+v*4+ch] = mesh.colors[(face*3+v)*4+ch];
            }
            face_out.0[9+v*4+3] = mesh.colors[(face*3+v)*4+3]*fade;
            if face_out.0[9+v*4+3] >= 1./255. { visible = true; }
        }
        if visible { out.push(face_out); }
    }
    out
}

/// Planar ground shadows: lit faces projected onto the grid plane along a fixed
/// world light, softer for geometry higher above the plane.
fn shadow_faces(
    mesh: &Mesh, start: usize, end: usize,
    rot: [[f64; 3]; 3], scale: f64, width: usize, height: usize, lift: f64,
) -> Vec<(f64, Face)> {
    let tint = match mesh.material {
        MAT_GLASS => 0.18,
        _ => 1.0,
    };
    let plane = -0.1445;
    let light = normalize3([-0.32, -1., -0.42]);
    let up = [rot[0][1], rot[1][1], rot[2][1]];
    let mut out = Vec::new();
    for face in start..end {
        let mut lit = [false; 3];
        for v in 0..3 {
            let n = &mesh.normals[(face*3+v)*3..(face*3+v)*3+3];
            if n[0]*light[0] + n[1]*light[1] + n[2]*light[2] < 0. { lit[v] = true; }
        }
        if !lit.iter().any(|l| *l) { continue; }
        let mut face_out = Face([0.; 31]);
        let mut centroid = [0.; 3];
        for v in 0..3 {
            let w = world_vertex(mesh, face, v, lift);
            let drop = (plane - w[1])/light[1];
            let p = [w[0] + light[0]*drop, plane, w[2] + light[2]*drop];
            let mut c = [0.; 3];
            for j in 0..3 {
                c[j] = p[0]*rot[j][0] + (p[1]-1.51)*rot[j][1] + p[2]*rot[j][2];
            }
            for k in 0..3 { centroid[k] += c[k]/3.; }
            face_out.0[v*2] = width as f64/2. + c[0]*scale*12./(12. - c[2]);
            face_out.0[v*2+1] = height as f64*0.5 - c[1]*scale*12./(12. - c[2]);
            face_out.0[6+v] = c[2] - 0.03;
            let mut alpha = ((0.5 - 0.13*(w[1] - plane)).clamp(0.08, 0.5))
                * tint * (lit[v] as i32 as f64);
            if mesh.material == MAT_BALL { alpha *= 1.2; }
            face_out.0[9+v*4] = 8.;
            face_out.0[9+v*4+1] = 9.;
            face_out.0[9+v*4+2] = 11.;
            face_out.0[9+v*4+3] = alpha;
        }
        let eye = normalize3([0. - centroid[0], 0. - centroid[1], 12. - centroid[2]]);
        let fade = ((dot3(&up, &eye)/0.16).clamp(0., 1.)).powf(1.35);
        let mut max_alpha = 0f64;
        for v in 0..3 {
            let a = face_out.0[9+v*4+3]*fade;
            face_out.0[9+v*4+3] = a;
            max_alpha = max_alpha.max(a);
        }
        if max_alpha >= 1./255. {
            let mean = (face_out.0[6] + face_out.0[7] + face_out.0[8])/3.;
            out.push((mean, face_out));
        }
    }
    out
}

impl Scene {
    fn render(
        &self, yaw: f64, pitch: f64, zoom: f64, lift: f64,
        width: usize, height: usize, pixels: &mut [u8],
    ) {
        pixels.chunks_exact_mut(4).for_each(|px| {
            px[0] = 36; px[1] = 36; px[2] = 36; px[3] = 255;
        });
        let (cy, sy, cp, sp) = (yaw.cos(), yaw.sin(), pitch.cos(), pitch.sin());
        let rot = [[cy, 0., sy], [sp*sy, cp, -sp*cy], [-cp*sy, sp, cp*cy]];
        let scale = ((width as f64 - 56.)/3.8).min((height as f64 - 100.)/3.85)*zoom;
        let cam = [12.*rot[2][0], 12.*rot[2][1], 12.*rot[2][2]];
        let mut opaque: Vec<Face> = Vec::new();
        let mut trans: Vec<(f64, u32, Face)> = Vec::new();
        let solid: Vec<&Mesh> = self.meshes.iter()
            .filter(|m| matches!(m.material, MAT_METAL | MAT_BALL))
            .collect();
        opaque = parallel_mesh_faces(&solid, |m, a, b| {
            lit_faces(m, a, b, rot, cam, scale, width, height, lift)
        });
        let base: Vec<&Mesh> = self.meshes.iter()
            .filter(|m| matches!(m.material, MAT_GLASS | MAT_GRID))
            .collect();
        let base_faces = parallel_mesh_faces(&base, |m, a, b| match m.material {
            MAT_GLASS => glass_faces(m, a, b, rot, scale, width, height),
            _ => grid_faces(m, a, b, rot, scale, width, height),
        });
        trans.extend(base_faces.into_iter().enumerate()
            .map(|(i, f)| ((f.0[6]+f.0[7]+f.0[8])/3., i as u32, f)));
        // Ground shadows trail the grid in the painter order; the -0.03 depth
        // bias keeps them darkening the grid lines they fall on.
        let mut seq = trans.len() as u32;
        let shadowed: Vec<&Mesh> = self.meshes.iter()
            .filter(|m| matches!(m.material, MAT_METAL | MAT_BALL | MAT_GLASS))
            .collect();
        for (mean, face) in parallel_mesh_faces(&shadowed, |m, a, b| {
            shadow_faces(m, a, b, rot, scale, width, height, lift)
        }) {
            trans.push((mean, seq, face));
            seq += 1;
        }
        trans.sort_unstable_by(|a, b| {
            a.0.total_cmp(&b.0).then_with(|| a.1.cmp(&b.1))
        });
        let count = opaque.len() + trans.len();
        if count == 0 { return; }
        // 12 color + 9 normal + 1 mode floats per face.
        let attrs = 22usize;
        let mut xy = vec![0.; count*6];
        let mut depth = vec![0.; count*3];
        let mut rgba = vec![0.; count*attrs];
        for (i, face) in opaque.iter()
            .chain(trans.iter().map(|t| &t.2))
            .enumerate()
        {
            xy[i*6..i*6+6].copy_from_slice(&face.0[0..6]);
            depth[i*3..i*3+3].copy_from_slice(&face.0[6..9]);
            rgba[i*attrs..i*attrs+21].copy_from_slice(&face.0[9..30]);
            rgba[i*attrs+21] = face.0[30];
        }
        unsafe {
            raster_pass(&xy, &depth, &rgba, count, opaque.len(),
                        pixels.as_mut_ptr(), width, height, attrs, scale);
        }
    }
}

/// # Safety
/// Returns an owned handle; free it with `scene_free`.
#[no_mangle]
pub unsafe extern "C" fn scene_new() -> *mut Scene {
    Box::into_raw(Box::new(Scene { meshes: Vec::new() }))
}

/// # Safety
/// `handle` must come from `scene_new`; arrays cover `faces` faces (per-vertex
/// layout, colors include alpha). The data is copied into the scene.
#[no_mangle]
pub unsafe extern "C" fn scene_add_mesh(
    handle: *mut Scene,
    tris: *const f64, normals: *const f64, colors: *const f64,
    faces: i32, material: i32,
) {
    let scene = &mut *handle;
    let faces = faces.max(0) as usize;
    scene.meshes.push(Mesh {
        tris: std::slice::from_raw_parts(tris, faces*9).to_vec(),
        normals: std::slice::from_raw_parts(normals, faces*9).to_vec(),
        colors: std::slice::from_raw_parts(colors, faces*12).to_vec(),
        material: material.clamp(0, 3) as u8,
        faces,
    });
}

/// # Safety
/// `handle` must come from `scene_new`; `pixels` covers `width*height*4` bytes
/// and stays alive for the duration of the call.
#[no_mangle]
pub unsafe extern "C" fn scene_render(
    handle: *mut Scene,
    yaw: f64, pitch: f64, zoom: f64, lift: f64,
    width: i32, height: i32, pixels: *mut u8,
) {
    if width <= 0 || height <= 0 { return; }
    let (width, height) = (width as usize, height as usize);
    let pixels = std::slice::from_raw_parts_mut(pixels, width*height*4);
    (*handle).render(yaw, pitch, zoom, lift, width, height, pixels);
}

/// # Safety
/// `handle` must come from `scene_new` and not be freed twice.
#[no_mangle]
pub unsafe extern "C" fn scene_free(handle: *mut Scene) {
    if !handle.is_null() { drop(Box::from_raw(handle)); }
}


#[cfg(test)]
mod bench {
    use super::*;

    #[test]
    fn scene_frame_timing() {
        let faces = 24000usize;
        let mut tris = vec![0.0; faces*9];
        let mut normals = vec![0.0; faces*9];
        let mut colors = vec![0.0; faces*12];
        for f in 0..faces {
            let x = (f % 150) as f64*0.05 - 3.7;
            let y = (f / 150) as f64*0.05 - 3.7;
            let quad = [[x, 0.5, y], [x+0.04, 0.5, y], [x, 0.5, y+0.04]];
            for v in 0..3 {
                for k in 0..3 {
                    tris[f*9+v*3+k] = quad[v][k];
                    normals[f*9+v*3+k] = [0.0, 1.0, 0.0][k];
                    colors[f*12+v*4+k] = 200.0;
                }
                colors[f*12+v*4+3] = 1.0;
            }
        }
        let mut scene = Scene { meshes: vec![Mesh { tris, normals, colors, material: MAT_METAL, faces }] };
        let mut pixels = vec![0u8; 900*720*4];
        scene.render(0.3, 0.16, 1.0, 0.0, 900, 720, &mut pixels);
        let t = std::time::Instant::now();
        let n = 50;
        for _ in 0..n { scene.render(0.3, 0.16, 1.0, 0.0, 900, 720, &mut pixels); }
        println!("scene frame 900x720, 24k metal faces: {:?}", t.elapsed()/n);
        scene.meshes[0].material = MAT_GRID;
        scene.meshes[0].colors.iter_mut().skip(3).step_by(4).for_each(|a| *a = 0.5);
        let t = std::time::Instant::now();
        for _ in 0..n { scene.render(0.3, 0.16, 1.0, 0.0, 900, 720, &mut pixels); }
        println!("same 24k grid faces: {:?}", t.elapsed()/n);
    }
}

#[cfg(test)]
mod chunk_tests {
    use super::*;

    #[test]
    fn parallel_mesh_faces_ranges_respect_mesh_bounds() {
        let mk = |faces: usize| Mesh {
            tris: vec![0.0; faces*9], normals: vec![0.0; faces*9],
            colors: vec![0.0; faces*12], material: MAT_METAL, faces,
        };
        let a = mk(10_000);
        let b = mk(6_144);
        let meshes = vec![&a, &b];
        for call in 0..50 {
            let out = parallel_mesh_faces(&meshes, |mesh, start, end| {
                assert!(end <= mesh.faces, "call {call}: end {end} > faces {}", mesh.faces);
                vec![Face([0.0; 31]); end - start]
            });
            assert_eq!(out.len(), 16_144);
        }
    }
}

#[cfg(test)]
mod real_scene_chunk_test {
    use super::*;

    #[test]
    fn real_scene_shadow_chunks_stay_in_bounds() {
        // два меша разного размера, как static(10k) и ball(6144) в реальной сцене
        let mk = |faces: usize, mat: u8| Mesh {
            tris: vec![0.0; faces*9], normals: vec![0.0; faces*9],
            colors: vec![0.0; faces*12], material: mat, faces,
        };
        let a = mk(10_000, MAT_METAL);
        let b = mk(6_144, MAT_BALL);
        let meshes = vec![&a, &b];
        let processed = std::sync::atomic::AtomicUsize::new(0);
        let _ = parallel_mesh_faces(&meshes, |mesh, start, end| {
            assert!(end <= mesh.faces);
            processed.fetch_add(end - start, std::sync::atomic::Ordering::SeqCst);
            shadow_faces(mesh, start, end, [[1.,0.,0.],[0.,1.,0.],[0.,0.,1.]], 248., 650, 700, 0.3)
        });
        assert_eq!(processed.load(std::sync::atomic::Ordering::SeqCst), 16_144);
    }
}
