from dataclasses import dataclass

import numpy as np


@dataclass
class Mesh:
    triangles: np.ndarray
    normals: np.ndarray
    colors: np.ndarray
    material: str = "metal"


def normalized(vectors):
    # einsum + reciprocal: noticeably cheaper per frame than linalg.norm
    # (which wraps reductions through several Python layers) at equal results.
    length = np.sqrt(np.einsum("...i,...i->...", vectors, vectors))
    return vectors * (1/np.maximum(length, 1e-12))[..., None]


def lathe(profile, color, center=(0, 0, 0), segments=96, material="metal", smooth=False):
    """Revolve a (radius, height) profile; preserve machined edges unless smooth."""
    profile = np.asarray(profile, float)
    angles = np.arange(segments+1) * (2*np.pi/segments)
    radial = np.column_stack((np.cos(angles), np.zeros_like(angles), np.sin(angles)))
    vertices = profile[:, 0, None, None]*radial[None, :, :]
    vertices[:, :, 1] = profile[:, 1, None]
    vertices += center
    tangents = np.diff(profile, axis=0)
    side_normals = normalized(np.column_stack((tangents[:, 1], -tangents[:, 0])))
    if smooth:
        point_normals = normalized(np.vstack((side_normals[0], side_normals[:-1]+side_normals[1:], side_normals[-1])))
    triangles, normals = [], []
    for i in range(len(profile)-1):
        for j in range(segments):
            indices = ((i, j), (i, j+1), (i+1, j+1), (i+1, j))
            quad = np.array([vertices[r, s] for r, s in indices])
            ns = []
            for r, s in indices:
                nr, ny = point_normals[r] if smooth else side_normals[i]
                ns.append(radial[s]*nr + (0, ny, 0))
            for face in ((0, 1, 2), (0, 2, 3)):
                triangles.append(quad[list(face)])
                normals.append(np.array(ns)[list(face)])
    triangles = np.asarray(triangles)
    return Mesh(triangles, np.asarray(normals), np.broadcast_to(color, triangles.shape).copy(), material)


def rounded_box(center, size, color, bevel=.035):
    half = np.array(size)/2
    corners = np.array(((-1,-1,-1), (1,-1,-1), (1,1,-1), (-1,1,-1),
                        (-1,-1,1), (1,-1,1), (1,1,1), (-1,1,1)))
    faces = ((0,3,2,1), (4,5,6,7), (0,1,5,4), (3,7,6,2), (0,4,7,3), (1,2,6,5))
    triangles, normals = [], []
    # A subdivided rounded cube gives a true beveled silhouette at any camera
    # angle. Shading is per pixel now, so the sample grid must resolve the
    # bevel band itself: uniform sampling leaves it between rows on wide faces
    # and the curved normals alias into ribs. Samples hug each edge inside the
    # bevel fraction and fill the flat interior evenly.
    def axis_samples(frac):
        frac = min(frac, .45)
        edge = np.array((0., .5, 1.))*frac
        # One interior sample: flat faces have constant normals, so extra
        # samples only cost per-frame face processing.
        inner = np.array((.5,))
        return np.unique(np.round(np.concatenate((edge, inner, 1.-edge[::-1])), 9))
    for face in faces:
        quad = corners[list(face)]
        axis_u = int(np.argmax(np.abs(quad[3]-quad[0])))
        axis_v = int(np.argmax(np.abs(quad[1]-quad[0])))
        us = axis_samples(bevel/(2*half[axis_u]))
        vs = axis_samples(bevel/(2*half[axis_v]))
        grid = []
        for u in us:
            row = []
            for v in vs:
                point = ((1-u)*((1-v)*quad[0]+v*quad[1])+u*((1-v)*quad[3]+v*quad[2]))*half
                core = np.clip(point, -half+bevel, half-bevel)
                normal = normalized(point-core)
                row.append((core+normal*bevel+center, normal))
            grid.append(row)
        for i in range(len(us)-1):
            for j in range(len(vs)-1):
                for face in (((i,j), (i,j+1), (i+1,j+1)), ((i,j), (i+1,j+1), (i+1,j))):
                    triangles.append([grid[r][s][0] for r, s in face])
                    normals.append([grid[r][s][1] for r, s in face])
    triangles = np.asarray(triangles)
    return Mesh(triangles, np.asarray(normals), np.broadcast_to(color, triangles.shape).copy())


def sphere(center, radius, color):
    angles = np.linspace(np.pi, 0, 21)
    mesh = lathe(np.column_stack((radius*np.sin(angles), radius*np.cos(angles))),
                 color, center, smooth=True, material="ball", segments=64)
    mesh.normals = normalized(mesh.triangles-center)
    return mesh


def floor_grid():
    """Blender-style ground grid: thin translucent lines, no dark platform fill."""
    extent, step, y = 3.8, .25, -.145
    triangles, colors = [], []
    for c in np.arange(-15, 16)*step:
        if c == 0:
            rgba, width = (100, 140, 168, .8), .024
        elif c % 1 == 0:
            rgba, width = (86, 92, 100, .6), .018
        else:
            rgba, width = (58, 62, 68, .45), .013
        half = width/2
        # Short segments keep the back-to-front painter sort locally exact,
        # so a line in front of the glass never blends behind it.
        ends = np.linspace(-extent, extent, 17)
        for along_z in (True, False):
            for a, b in zip(ends[:-1], ends[1:]):
                if along_z:
                    corners = ((c-half, y, a), (c+half, y, a),
                               (c+half, y, b), (c-half, y, b))
                else:
                    corners = ((a, y, c-half), (a, y, c+half),
                               (b, y, c+half), (b, y, c-half))
                quad = np.asarray(corners)
                for face in ((0, 1, 2), (0, 2, 3)):
                    triangles.append(quad[list(face)])
                    colors.append(np.tile(rgba, (3, 1)))
    mesh = Mesh(np.asarray(triangles), np.zeros((len(triangles), 3, 3)),
                np.asarray(colors, float), "grid")
    radius = np.linalg.norm(mesh.triangles[:, :, (0, 2)], axis=-1)
    fade = np.clip(1-(radius-2.55)/(extent-2.55), 0., 1.)
    mesh.colors[..., 3] *= fade*fade*(3-2*fade)
    mesh.normals[..., 1] = 1.
    return mesh


def installation():
    metal, dark, rubber = (165, 174, 182), (64, 72, 80), (31, 34, 38)
    parts = [rounded_box((0, 0, 0), (2.55, .22, 1.55), dark, .065),
             rounded_box((0, .13, 0), (2.38, .07, 1.38), metal, .025)]
    for x in (-1.02, 1.02):
        parts.extend((rounded_box((x, 1.66, 0), (.16, 3.0, .20), metal, .025),
                      rounded_box((x, .24, 0), (.36, .15, .40), dark, .035)))
        for z in (-.52, .52):
            parts.append(lathe(((0, -.14), (.14, -.14), (.14, -.10), (0, -.10)), rubber, (x, 0, z), segments=24))
    parts.append(rounded_box((0, 3.11, 0), (2.28, .18, .28), dark, .045))
    for y in (.36, 2.78):
        # Radial rail stubs from each pillar into the annular mount, centred on
        # the tube axis: nothing passes through the glass wall or the ball's
        # travel volume, and the frame reads as symmetric around the cylinder.
        for x in (-.80, .80):
            parts.append(rounded_box((x, y, 0), (.28, .10, .16), metal, .025))
        # Closed annular profile, including the bevel and a real central aperture.
        profile = ((.56,y-.065), (.65,y-.065), (.68,y-.035), (.68,y+.035),
                   (.65,y+.065), (.56,y+.065), (.55,y+.045), (.55,y-.045), (.56,y-.065))
        parts.append(lathe(profile, metal, segments=64))
        for x in (-.9, .9):
            parts.append(lathe(((0,y+.05), (.043,y+.05), (.043,y+.075), (0,y+.075)), dark, (x,0,0), segments=6))
    parts.append(lathe(((0,.265), (.55,.265), (.55,.30), (0,.30)), dark))
    parts.append(lathe(((.52,.30), (.55,.30), (.55,.32), (.52,.32), (.52,.30)), rubber))
    # One exterior wall plus annular lips: avoids overlapping coincident glass layers.
    glass = lathe(((.55,.40), (.55,2.74)), (173, 210, 221), material="glass")
    lips = [lathe(((.525,y), (.55,y)), (180,215,225), material="glass") for y in (.40, 2.74)]
    ball = sphere((0, .59, 0), .255, (215, 147, 79))
    return parts, [glass, *lips], ball, [floor_grid()]
