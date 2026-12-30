"""Convert Brainder MRI-derived surfaces to a bounded offline display mesh.

Development only: pip install fast-simplification==0.1.13
Downloaded files stay in the explicitly provided cache directory.
"""
import argparse
import hashlib
import json
from pathlib import Path
import tarfile
import urllib.request

import fast_simplification
import numpy as np

BASE = "https://s3.us-east-2.amazonaws.com/brainder/software/brain4blender/smallfiles/"
MODULE = Path(__file__).resolve().parent


def obj(stream):
    vertices, faces = [], []
    for raw in stream:
        line = raw.decode("ascii").split()
        if line and line[0] == "v":
            vertices.append([float(value) for value in line[1:4]])
        elif line and line[0] == "f":
            if len(line) != 4:
                raise ValueError("Expected triangular OBJ faces")
            faces.append([int(value.split("/")[0]) - 1 for value in line[1:]])
    return np.array(vertices, dtype=np.float64), np.array(faces, dtype=np.int32)


def prepare(cache):
    cache.mkdir(parents=True, exist_ok=True)
    output = MODULE / "payload/nerve_gears/assets"
    output.mkdir(exist_ok=True)
    vertices, faces, records = [], [], []
    count = 0
    sources = {}
    for filename, wanted in (
        ("pial_Full_obj.tar.bz2", {"lh.pial.obj": 30000, "rh.pial.obj": 30000}),
        ("subcortical_obj.tar.bz2", {"Left-Cerebellum-Cortex.obj": 4000,
                                   "Right-Cerebellum-Cortex.obj": 4000, "Brain-Stem.obj": 2000}),
    ):
        path = cache / filename
        if not path.exists():
            urllib.request.urlretrieve(BASE + filename, path)
        sources[filename] = hashlib.sha256(path.read_bytes()).hexdigest()
        with tarfile.open(path) as archive:
            for member in archive.getmembers():
                name = Path(member.name).name
                if name not in wanted or not member.isfile():
                    continue
                with archive.extractfile(member) as stream:
                    points, triangles = obj(stream)
                original = len(triangles)
                points, triangles = fast_simplification.simplify(points, triangles, target_count=wanted[name])
                records.append({"name": name, "originalFaces": original, "displayFaces": len(triangles)})
                vertices.append(points)
                faces.append(triangles + count)
                count += len(points)
    points, triangles = np.concatenate(vertices), np.concatenate(faces)
    # FreeSurfer RAS becomes x=right, y=superior, z=anterior for the display camera.
    points = points[:, (0, 2, 1)]
    points -= (points.min(axis=0) + points.max(axis=0)) / 2
    points /= np.max(np.ptp(points, axis=0)) / 2.6
    np.savez_compressed(output / "brain.npz", vertices=points.astype(np.float32), faces=triangles.astype(np.int32))
    metadata = {
        "title": "Brain for Blender", "author": "Anderson Winkler",
        "source": "https://brainder.org/research/brain-for-blender/",
        "license": "CC-BY-SA-3.0", "licenseUrl": "https://creativecommons.org/licenses/by-sa/3.0/",
        "modifications": "Quadric mesh simplification; RAS axis permutation, centering and uniform scaling; numeric NPZ conversion. Illustrative activation overlay applied at runtime, not part of MRI.",
        "archives": sources, "surfaces": records,
        "archiveUrls": {name: BASE + name for name in sources},
        "assetSha256": hashlib.sha256((output / "brain.npz").read_bytes()).hexdigest(),
    }
    (output / "brain-source.json").write_text(json.dumps(metadata, indent=2) + "\n")
    print(json.dumps(metadata, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, required=True)
    prepare(parser.parse_args().cache)
