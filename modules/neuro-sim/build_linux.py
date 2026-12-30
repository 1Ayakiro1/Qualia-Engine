"""Stage, test and publish the Linux qmod, AppImage and standalone bundle."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[2]
MODULE = Path(__file__).resolve().parent


def run(args, **kwargs):
    subprocess.run([str(arg) for arg in args], check=True, **kwargs)


def build(output):
    if sys.platform != "linux" or os.uname().machine != "x86_64":
        raise RuntimeError("This build targets Linux x86_64 only")
    manifest = json.loads((MODULE / "manifest.json").read_text())
    version = manifest["version"]
    tool = shutil.which("appimagetool") or str(ROOT / "tools/appimagetool-x86_64.AppImage")
    if not Path(tool).is_file():
        raise RuntimeError("Install appimagetool or build the engine first")
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists():
        raise RuntimeError(f"Output exists: {output}. Use a new --output directory.")
    run(["g++", "-O3", "-std=c++17", "-shared", "-fPIC", "-pthread", MODULE / "renderer.cpp",
         "-o", MODULE / "payload/neuro_sim/assets/libraster.so"])
    env = {**os.environ, "QT_QPA_PLATFORM": "offscreen", "PYTHONPATH": str(MODULE / "payload")}
    run([sys.executable, "-m", "unittest", "discover", "-s", MODULE / "tests", "-v"], env=env)
    with tempfile.TemporaryDirectory(prefix=".neuro-sim-build-", dir=output.parent) as temporary:
        work = Path(temporary)
        staged = work / "published"
        staged.mkdir()
        run([sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean", "--onedir",
             "--name", "NeuroSim", "--distpath", work / "frozen", "--workpath", work / "build",
             "--specpath", work, "--paths", MODULE / "payload",
             "--add-data", f"{MODULE / 'payload/neuro_sim/assets'}:neuro_sim/assets",
             "--exclude-module", "PySide6.QtWebEngineCore", "--exclude-module", "PySide6.QtWebEngineWidgets",
             MODULE / "payload/main.py"])
        bundle = staged / "NeuroSim"
        shutil.copytree(work / "frozen/NeuroSim", bundle, symlinks=False)
        for filename in ("README.md", "THIRD_PARTY.md", "DESIGN.md", "VERIFICATION.md"):
            shutil.copyfile(MODULE / filename, bundle / filename)
        shutil.copytree(MODULE / "licenses", bundle / "licenses")
        shutil.copytree(MODULE / "anti-slop", bundle / "anti-slop")
        smoke_env = {**os.environ, "QT_QPA_PLATFORM": "offscreen", "PYTHONHOME": "/nonexistent", "PYTHONPATH": "/nonexistent"}
        run([bundle / "NeuroSim", "--smoke"], env=smoke_env, timeout=30)
        with tarfile.open(staged / f"NeuroSim-{version}-linux-x64.tar.gz", "w:gz") as archive:
            archive.add(bundle, arcname="NeuroSim")
        package = work / "qmod-project"
        (package / "payload").mkdir(parents=True)
        shutil.copytree(bundle, package / "payload/bin")
        manifest["launch"] = {"executable": "bin/NeuroSim", "arguments": ["--qualia"]}
        (package / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
        run([sys.executable, ROOT / "app/assets/module_sdk/qmod.py", "pack", package])
        shutil.copyfile(package / "dist" / f"neuro-sim-{version}.qmod", staged / f"neuro-sim-{version}-linux-x64.qmod")
        appdir = work / "AppDir"
        shutil.copytree(bundle, appdir / "usr/bin")
        shutil.copyfile(ROOT / "app/assets/icons/bci_engine_256.png", appdir / "neuro-sim.png")
        (appdir / "neuro-sim.desktop").write_text(
            "[Desktop Entry]\nType=Application\nName=NeuroSim\nExec=NeuroSim\nIcon=neuro-sim\nCategories=Science;Education;\n")
        apprun = appdir / "AppRun"
        apprun.write_text('#!/bin/sh\nHERE="$(dirname "$(readlink -f "$0")")"\nexec "$HERE/usr/bin/NeuroSim" "$@"\n')
        apprun.chmod(0o755)
        image = staged / f"NeuroSim-{version}-x86_64.AppImage"
        run([tool, "--appimage-extract-and-run", appdir, image], env={**os.environ, "ARCH": "x86_64"})
        run([image, "--appimage-extract-and-run", "--smoke"], env=smoke_env, timeout=30)
        sums = []
        for path in sorted(staged.rglob("*")):
            if path.is_file():
                with path.open("rb") as stream:
                    digest = hashlib.file_digest(stream, "sha256").hexdigest()
                sums.append(f"{digest}  {path.relative_to(staged).as_posix()}\n")
        (staged / "SHA256SUMS").write_text("".join(sums))
        os.replace(staged, output)
    print(f"Published NeuroSim {version}: {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=MODULE / "dist")
    build(parser.parse_args().output.absolute())
