"""Stage, test and publish the Linux module, AppImage and standalone tarball."""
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
        raise RuntimeError("This build script targets Linux x86_64 only")
    manifest = json.loads((MODULE / "manifest.json").read_text())
    version = manifest["version"]
    tool = ROOT / "tools/appimagetool-x86_64.AppImage"
    appimagetool = shutil.which("appimagetool") or (str(tool) if tool.is_file() else None)
    if not appimagetool:
        raise RuntimeError("Install appimagetool or build the engine once first")
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists():
        raise RuntimeError(f"Output exists: {output}. Move the previous module build before publishing a new one.")
    with tempfile.TemporaryDirectory(prefix=".nerve-gears-build-", dir=output.parent) as temporary:
        work = Path(temporary)
        staged = work / "published"
        staged.mkdir()
        sys.path.insert(0, str(MODULE / "payload"))
        from nerve_gears.model import demo
        import numpy as np
        spectrum = demo()
        np.savez_compressed(staged / "three-cubes-demo.npz", power_db=spectrum.db,
                            frequencies=spectrum.frequencies, time_step=spectrum.step, offset=spectrum.offset)
        run(["g++", "-O3", "-std=c++17", "-shared", "-fPIC", "-pthread", MODULE / "renderer.cpp",
             "-o", MODULE / "payload/nerve_gears/assets/libraster.so"])
        run([sys.executable, "-m", "unittest", "discover", "-s", MODULE / "tests", "-v"],
            env={**os.environ, "QT_QPA_PLATFORM": "offscreen", "PYTHONPATH": str(MODULE / "payload")})
        run([sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean", "--onedir",
             "--name", "NerveGears", "--distpath", work / "frozen", "--workpath", work / "build",
             "--specpath", work, "--add-data", f"{MODULE / 'payload/nerve_gears/assets'}:nerve_gears/assets",
             "--exclude-module", "PySide6.QtWebEngineCore",
             "--exclude-module", "PySide6.QtWebEngineWidgets", MODULE / "payload/main.py"])
        bundle = staged / "NerveGears"
        # Installed qmod packages forbid symlinks, including frozen-library aliases.
        shutil.copytree(work / "frozen/NerveGears", bundle, symlinks=False)
        for filename in ("README.md", "THIRD_PARTY.md", "DESIGN.md", "VERIFICATION.md"):
            shutil.copyfile(MODULE / filename, bundle / filename)
        env = {**os.environ, "QT_QPA_PLATFORM": "offscreen", "PYTHONHOME": "/nonexistent", "PYTHONPATH": "/nonexistent"}
        run([bundle / "NerveGears", "--smoke"], env=env, timeout=30)
        tar = staged / f"NerveGears-{version}-linux-x64.tar.gz"
        with tarfile.open(tar, "w:gz") as archive:
            archive.add(bundle, arcname="NerveGears")
        package = work / "qmod-project"
        payload = package / "payload"
        payload.mkdir(parents=True)
        shutil.copytree(bundle, payload / "bin")
        manifest["platform"] = "linux-x64"
        manifest["launch"] = {"executable": "bin/NerveGears", "arguments": ["--qualia"]}
        (package / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
        run([sys.executable, ROOT / "app/assets/module_sdk/qmod.py", "pack", package])
        shutil.copyfile(package / "dist" / f"nerve-gears-{version}.qmod", staged / f"nerve-gears-{version}-linux-x64.qmod")
        appdir = work / "AppDir"
        shutil.copytree(bundle, appdir / "usr/bin")
        # Reuse the engine's existing icon rather than inventing a new product mark.
        shutil.copyfile(ROOT / "app/assets/icons/bci_engine_256.png", appdir / "nerve-gears.png")
        (appdir / "nerve-gears.desktop").write_text(
            "[Desktop Entry]\nType=Application\nName=NerveGears\n"
            "Exec=NerveGears\nIcon=nerve-gears\nCategories=Science;Education;\n")
        apprun = appdir / "AppRun"
        apprun.write_text('#!/bin/sh\nHERE="$(dirname "$(readlink -f "$0")")"\nexec "$HERE/usr/bin/NerveGears" "$@"\n')
        apprun.chmod(0o755)
        image = staged / f"NerveGears-{version}-x86_64.AppImage"
        run([appimagetool, "--appimage-extract-and-run", appdir, image], env={**os.environ, "ARCH": "x86_64"})
        run([image, "--appimage-extract-and-run", "--smoke"], env=env, timeout=30)
        sums = []
        for path in sorted(staged.rglob("*")):
            if path.is_file():
                with path.open("rb") as stream:
                    digest = hashlib.file_digest(stream, "sha256").hexdigest()
                sums.append(f"{digest}  {path.relative_to(staged).as_posix()}\n")
        (staged / "SHA256SUMS").write_text("".join(sums))
        os.replace(staged, output)
    print(f"Published NerveGears {version}: {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=MODULE / "dist")
    build(parser.parse_args().output.absolute())
