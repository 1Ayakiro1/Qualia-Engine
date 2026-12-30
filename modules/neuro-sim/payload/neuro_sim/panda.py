import json
from functools import lru_cache
from pathlib import Path

import numpy as np

from .manipulation import command_pose

ASSETS = Path(__file__).parent / "assets"
HOME_JOINTS = np.array((0., -.5, 0., -2.2, 0., 1.8, .7854))


def quaternion(values):
    w, x, y, z = np.array(values) / np.linalg.norm(values)
    return np.array(((1 - 2*y*y - 2*z*z, 2*x*y - 2*z*w, 2*x*z + 2*y*w),
                     (2*x*y + 2*z*w, 1 - 2*x*x - 2*z*z, 2*y*z - 2*x*w),
                     (2*x*z - 2*y*w, 2*y*z + 2*x*w, 1 - 2*x*x - 2*y*y)))


class PandaRig:
    def __init__(self):
        self.metadata = json.loads((ASSETS / "panda-source.json").read_text())
        self.bodies = self.metadata["bodies"]
        with np.load(ASSETS / "panda.npz", allow_pickle=False) as arrays:
            self.meshes = [(arrays[f"triangles_{i}"].astype(float), arrays[f"colors_{i}"].astype(float))
                           for i in range(len(self.bodies))]
        self.local_rotations = [quaternion(body["quat"]) for body in self.bodies]
        self.limits = np.array([body["range"] for body in self.bodies if body["joint"] and not body["slide"]])
        self.normals = []
        for triangles, _ in self.meshes:
            points, indices = np.unique(triangles.reshape(-1, 3), axis=0, return_inverse=True)
            faces = indices.reshape(-1, 3)
            normals = np.cross(triangles[:, 1] - triangles[:, 0], triangles[:, 2] - triangles[:, 0])
            summed = np.zeros_like(points)
            for corner in range(3):
                np.add.at(summed, faces[:, corner], normals)
            summed /= np.maximum(np.linalg.norm(summed, axis=1, keepdims=True), 1e-9)
            self.normals.append(summed[faces])
        # Panda z-up metres become the scene's y-up display units. Precompute
        # the permutation once and keep per-frame transforms in display space.
        self.permutation_t = np.array(((0., 1., 0.), (0., 0., 1.), (1., 0., 0.)))
        self.mesh5 = [mesh * 5 for mesh, _ in self.meshes]
        self.colors_flat = np.concatenate([color for _, color in self.meshes])
        self.offsets = np.r_[0, np.cumsum([len(mesh) for mesh in self.mesh5])].astype(int)
        self.count = int(self.offsets[-1])
        self._triangles = np.empty((self.count, 3, 3))
        self._normals = np.empty((self.count, 3, 3))

    def mesh_into(self, triangles, normals, joints, opening=.04, offset=0):
        transforms = self.forward(joints, opening)[0]
        for index, (mesh, normal, (rotation, position)) in enumerate(zip(self.mesh5, self.normals, transforms)):
            start = offset + int(self.offsets[index])
            end = offset + int(self.offsets[index + 1])
            display_rotation = self.permutation_t @ rotation
            display_position = 5 * (self.permutation_t @ position)
            np.matmul(mesh.reshape(-1, 3), display_rotation.T,
                      out=triangles[start:end].reshape(-1, 3))
            triangles[start:end] += display_position
            np.matmul(normal.reshape(-1, 3), display_rotation.T,
                      out=normals[start:end].reshape(-1, 3))

    def mesh(self, joints, opening=.04):
        self.mesh_into(self._triangles, self._normals, joints, opening)
        return self._triangles, self.colors_flat, self._normals

    def forward(self, joints, opening=.04):
        transforms, axes, origins = [], [], []
        index = 0
        for body, local in zip(self.bodies, self.local_rotations):
            if body["parent"] < 0:
                parent_r, parent_p = np.eye(3), np.zeros(3)
            else:
                parent_r, parent_p = transforms[body["parent"]]
            position = parent_p + parent_r @ body["pos"]
            rotation = parent_r @ local
            if body["joint"]:
                if body["slide"]:
                    position += rotation[:, 1] * opening
                else:
                    axes.append(rotation[:, 2].copy())
                    origins.append(position.copy())
                    c, s = np.cos(joints[index]), np.sin(joints[index])
                    rotation = rotation @ np.array(((c, -s, 0), (s, c, 0), (0, 0, 1)))
                    index += 1
            transforms.append((rotation, position))
        hand_rotation, hand_position = transforms[8]
        tool = hand_position + hand_rotation @ (0, 0, .1034)
        return transforms, tool, hand_rotation, np.array(axes), np.array(origins)

    def solve(self, target, initial):
        joints = initial.copy()
        desired = np.diag((1., -1., -1.))
        for _ in range(75):
            _, tool, rotation, axes, origins = self.forward(joints)
            error = np.r_[target - tool, .5 * np.cross(rotation.T, desired.T).sum(axis=0)]
            if np.linalg.norm(error) < .0002:
                break
            jacobian = np.vstack((np.cross(axes, tool - origins).T, axes.T))
            delta = jacobian.T @ np.linalg.solve(jacobian @ jacobian.T + .002**2 * np.eye(6), error)
            joints = np.clip(joints + delta * min(1., .15 / max(np.max(np.abs(delta)), 1e-9)),
                             self.limits[:, 0] + .001, self.limits[:, 1] - .001)
        return joints


@lru_cache(maxsize=1)
def motion_table():
    rig = PandaRig()
    joints = HOME_JOINTS.copy()
    table, errors = [], []
    for progress in np.linspace(0, 3, 601):
        target = command_pose(progress)[0]
        joints = rig.solve(target, joints)
        errors.append(np.linalg.norm(rig.forward(joints)[1] - target))
        table.append(joints.copy())
    if max(errors) > .006:
        raise ValueError(f"Panda path outside reachable workspace: {max(errors):.4f} m")
    return np.array(table)


def joints_at(progress):
    table = motion_table()
    value = float(np.clip(progress * 200, 0, len(table) - 1))
    index = min(len(table) - 2, int(value))
    return table[index] * (1 - (value - index)) + table[index + 1] * (value - index)
