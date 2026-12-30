#include <algorithm>
#include <cmath>
#include <cstdint>
#include <thread>
#include <vector>

// Coordinates and colors are host-owned contiguous float64 arrays, not an external module API.
namespace {

inline double edge(double ax, double ay, double bx, double by, double px, double py) {
    return (bx - ax) * (py - ay) - (by - ay) * (px - ax);
}

void raster_tile(const double* xy, const double* depth, const double* colors,
                 const double* face_colors, const double* vertex_light, bool shaded,
                 int count, std::uint8_t* pixels, int width, int height,
                 int tile_top, int tile_bottom) {
    const int rows = tile_bottom - tile_top + 1;
    std::vector<double> zbuffer(static_cast<std::size_t>(width) * rows, -1e30);
    for (int face = 0; face < count; ++face) {
        const double* p = xy + face * 6;
        const double* z = depth + face * 3;
        double x0 = p[0], y0 = p[1], x1 = p[2], y1 = p[3], x2 = p[4], y2 = p[5];
        double z0 = z[0], z1 = z[1], z2 = z[2];
        double area = (x1 - x0) * (y2 - y0) - (y1 - y0) * (x2 - x0);
        if (std::abs(area) < 1e-8) continue;
        const bool swapped = area < 0;
        if (swapped) {
            std::swap(x1, x2);
            std::swap(y1, y2);
            std::swap(z1, z2);
            area = -area;
        }
        const double inv_area = 1.0 / area;
        const int left = std::max(0, static_cast<int>(std::floor(std::min({x0, x1, x2}))));
        const int right = std::min(width - 1, static_cast<int>(std::ceil(std::max({x0, x1, x2}))));
        const int top = std::max(tile_top, static_cast<int>(std::floor(std::min({y0, y1, y2}))));
        const int bottom = std::min(tile_bottom, static_cast<int>(std::ceil(std::max({y0, y1, y2}))));
        if (left > right || top > bottom) continue;

        double r0, g0, b0, r1, g1, b1, r2, g2, b2;
        if (shaded) {
            const double* fc = face_colors + face * 3;
            const double* vl = vertex_light + face * 3;
            r0 = fc[0] * vl[0];
            g0 = fc[1] * vl[0];
            b0 = fc[2] * vl[0];
            r1 = fc[0] * vl[1];
            g1 = fc[1] * vl[1];
            b1 = fc[2] * vl[1];
            r2 = fc[0] * vl[2];
            g2 = fc[1] * vl[2];
            b2 = fc[2] * vl[2];
        } else {
            const double* c = colors + face * 9;
            r0 = c[0];
            g0 = c[1];
            b0 = c[2];
            r1 = c[3];
            g1 = c[4];
            b1 = c[5];
            r2 = c[6];
            g2 = c[7];
            b2 = c[8];
        }
        if (swapped) {
            std::swap(r1, r2);
            std::swap(g1, g2);
            std::swap(b1, b2);
        }

        // Edge functions are linear in screen space; walk them instead of
        // recomputing a full barycentric solve for every covered pixel.
        const double px = left + .5, py = top + .5;
        double w0 = edge(x1, y1, x2, y2, px, py);
        double w1 = edge(x2, y2, x0, y0, px, py);
        double w2 = area - w0 - w1;
        const double dw0_dx = -(y2 - y1), dw0_dy = x2 - x1;
        const double dw1_dx = -(y0 - y2), dw1_dy = x0 - x2;
        const double dw2_dx = -(dw0_dx + dw1_dx), dw2_dy = -(dw0_dy + dw1_dy);

        // Attribute = A0 + (A1 - A0) * b + (A2 - A0) * d,
        // b = w1 / area, d = w2 / area. Depth and colors are planes too.
        const double b = w1 * inv_area;
        const double d = w2 * inv_area;
        const double db_dx = dw1_dx * inv_area, db_dy = dw1_dy * inv_area;
        const double dd_dx = dw2_dx * inv_area, dd_dy = dw2_dy * inv_area;
        double value_z = z0 + (z1 - z0) * b + (z2 - z0) * d;
        double value_r = r0 + (r1 - r0) * b + (r2 - r0) * d;
        double value_g = g0 + (g1 - g0) * b + (g2 - g0) * d;
        double value_b = b0 + (b1 - b0) * b + (b2 - b0) * d;
        const double dz_dx = (z1 - z0) * db_dx + (z2 - z0) * dd_dx;
        const double dz_dy = (z1 - z0) * db_dy + (z2 - z0) * dd_dy;
        const double dr_dx = (r1 - r0) * db_dx + (r2 - r0) * dd_dx;
        const double dr_dy = (r1 - r0) * db_dy + (r2 - r0) * dd_dy;
        const double dg_dx = (g1 - g0) * db_dx + (g2 - g0) * dd_dx;
        const double dg_dy = (g1 - g0) * db_dy + (g2 - g0) * dd_dy;
        const double db_dx_color = (b1 - b0) * db_dx + (b2 - b0) * dd_dx;
        const double db_dy_color = (b1 - b0) * db_dy + (b2 - b0) * dd_dy;

        for (int y = top; y <= bottom; ++y) {
            double row_w0 = w0, row_w1 = w1, row_w2 = w2;
            double row_z = value_z, row_r = value_r, row_g = value_g, row_b = value_b;
            const std::size_t row_index = static_cast<std::size_t>(y - tile_top) * width;
            for (int x = left; x <= right; ++x) {
                if (row_w0 >= -1e-7 && row_w1 >= -1e-7 && row_w2 >= -1e-7) {
                    const std::size_t index = row_index + x;
                    if (row_z > zbuffer[index]) {
                        zbuffer[index] = row_z;
                        std::uint8_t* out = pixels + (static_cast<std::size_t>(y) * width + x) * 4;
                        out[0] = static_cast<std::uint8_t>(std::clamp(row_r, 0., 255.));
                        out[1] = static_cast<std::uint8_t>(std::clamp(row_g, 0., 255.));
                        out[2] = static_cast<std::uint8_t>(std::clamp(row_b, 0., 255.));
                        out[3] = 255;
                    }
                }
                row_w0 += dw0_dx;
                row_w1 += dw1_dx;
                row_w2 += dw2_dx;
                row_z += dz_dx;
                row_r += dr_dx;
                row_g += dg_dx;
                row_b += db_dx_color;
            }
            w0 += dw0_dy;
            w1 += dw1_dy;
            w2 += dw2_dy;
            value_z += dz_dy;
            value_r += dr_dy;
            value_g += dg_dy;
            value_b += db_dy_color;
        }
    }
}

void rasterize_impl(const double* xy, const double* depth, const double* colors,
                    const double* face_colors, const double* vertex_light, bool shaded,
                    int count, std::uint8_t* pixels, int width, int height) {
    std::fill(pixels, pixels + static_cast<std::size_t>(width) * height * 4, 0);
    if (count <= 0 || width <= 0 || height <= 0) return;
    const unsigned hardware = std::thread::hardware_concurrency();
    int tiles = static_cast<int>(std::min(hardware ? hardware : 1u, 16u));
    // Small scenes do not repay thread setup; large scenes split into horizontal
    // bands with independent z-buffers, so no atomics or locks are needed.
    if (count < 4000 || static_cast<long long>(width) * height < 120000) tiles = 1;
    tiles = std::min(tiles, height);
    const int tile_height = (height + tiles - 1) / tiles;
    std::vector<std::thread> workers;
    workers.reserve(tiles);
    for (int tile = 0; tile < tiles; ++tile) {
        const int top = tile * tile_height;
        const int bottom = std::min(height, top + tile_height) - 1;
        if (top > bottom) break;
        workers.emplace_back(raster_tile, xy, depth, colors, face_colors, vertex_light, shaded,
                             count, pixels, width, height, top, bottom);
    }
    for (std::thread& worker : workers) worker.join();
}

}  // namespace

extern "C" void rasterize(const double* xy, const double* depth, const double* colors,
                          int count, std::uint8_t* pixels, int width, int height) {
    rasterize_impl(xy, depth, colors, nullptr, nullptr, false, count, pixels, width, height);
}

extern "C" void rasterize_shaded(const double* xy, const double* depth,
                                 const double* face_colors, const double* vertex_light,
                                 int count, std::uint8_t* pixels, int width, int height) {
    rasterize_impl(xy, depth, nullptr, face_colors, vertex_light, true, count, pixels, width, height);
}
