"""Download and simplify the Apache-2.0 Panda visual model at a pinned revision."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import io
import json
from pathlib import Path
import urllib.request
import xml.etree.ElementTree as ET

import fast_simplification
import numpy as np

REVISION = "eea4c7431b63da8278b0ff31638e0b0e941cec0e"
BASE = f"https://raw.githubusercontent.com/google-deepmind/mujoco_menagerie/{REVISION}/franka_emika_panda/"
OUTPUT = Path(__file__).resolve().parent / "payload/nerve_gears/assets"


def read_obj(data):
    vertices, faces = [], []
    for raw in io.BytesIO(data):
        row = raw.decode().split()
        if row and row[0] == "v":
            vertices.append([float(x) for x in row[1:4]])
        elif row and row[0] == "f":
            indices = [int(x.split("/")[0]) - 1 for x in row[1:]]
            faces.extend((indices[0], indices[i], indices[i + 1]) for i in range(1, len(indices) - 1))
    vertices, inverse = np.unique(np.array(vertices, dtype=float), axis=0, return_inverse=True)
    return vertices, inverse[np.array(faces, dtype=np.int32)].astype(np.int32)


def prepare(cache):
    cache.mkdir(parents=True, exist_ok=True)
    def download(name):
        path = cache / name
        path.parent.mkdir(parents=True, exist_ok=True)
        if not path.exists():
            path.write_bytes(urllib.request.urlopen(BASE + name, timeout=60).read())
        return path.read_bytes()
    xml = download("panda.xml")
    root = ET.fromstring(xml)
    meshes = {node.get("name", Path(node.get("file")).stem): node.get("file")
              for node in root.findall("asset/mesh")}
    materials = {node.get("name"): [float(x) * 210 for x in node.get("rgba").split()[:3]]
                 for node in root.findall("asset/material")}
    names = sorted({"assets/" + meshes[g.get("mesh")] for g in root.findall(".//worldbody//geom")
                    if g.get("class") == "visual"})
    with ThreadPoolExecutor(max_workers=6) as pool:
        data = dict(zip(names, pool.map(download, names)))
    arrays, bodies, records = {}, [], []
    def body(node, parent=-1):
        index = len(bodies)
        joint = node.find("joint")
        bodies.append({"name": node.get("name"), "parent": parent,
                       "pos": [float(x) for x in node.get("pos", "0 0 0").split()],
                       "quat": [float(x) for x in node.get("quat", "1 0 0 0").split()],
                       "joint": joint.get("name") if joint is not None else None,
                       "slide": joint is not None and joint.get("class") == "finger",
                       "range": [float(x) for x in joint.get("range", "-2.8973 2.8973").split()]
                       if joint is not None else None})
        triangles, colors = [], []
        for geom in node.findall("geom"):
            if geom.get("class") != "visual":
                continue
            name = "assets/" + meshes[geom.get("mesh")]
            vertices, faces = read_obj(data[name])
            original = len(faces)
            target = max(20, min(1100, original // 3))
            if original > target:
                vertices, faces = fast_simplification.simplify(vertices, faces, target_count=target)
            triangles.append(vertices[faces])
            colors.append(np.tile(materials[geom.get("material")], (len(faces), 1)))
            records.append({"file": name, "originalFaces": original, "displayFaces": len(faces)})
        arrays[f"triangles_{index}"] = np.concatenate(triangles).astype(np.float32)
        arrays[f"colors_{index}"] = np.concatenate(colors).astype(np.float32)
        for child in node.findall("body"):
            body(child, index)
    body(root.find("worldbody/body"))
    OUTPUT.mkdir(exist_ok=True)
    np.savez_compressed(OUTPUT / "panda.npz", **arrays)
    metadata = {"title": "Franka Emika Panda", "source": BASE, "revision": REVISION,
                "authors": "Franka Emika; MuJoCo Menagerie contributors", "license": "Apache-2.0",
                "modifications": "Duplicate OBJ vertices welded; visual meshes simplified and converted to numeric NPZ. Materials reduced to RGB. Joint hierarchy retained; custom approximate IK and cube physics, not manufacturer control software.",
                "bodies": bodies, "surfaces": records,
                "sourceHashes": {name: hashlib.sha256(value).hexdigest() for name, value in data.items()},
                "assetSha256": hashlib.sha256((OUTPUT / "panda.npz").read_bytes()).hexdigest()}
    (OUTPUT / "panda-source.json").write_text(json.dumps(metadata, indent=2) + "\n")
    for name, destination in (("LICENSE", "PANDA-LICENSE.txt"), ("README.md", "PANDA-UPSTREAM.md"), ("panda.xml", "panda-original.xml")):
        (OUTPUT / destination).write_bytes(download(name))
    print(f"Panda: {sum(len(v) for k, v in arrays.items() if k.startswith('triangles'))} triangles; {len(bodies)} bodies")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cache", type=Path, required=True)
    prepare(parser.parse_args().cache)
