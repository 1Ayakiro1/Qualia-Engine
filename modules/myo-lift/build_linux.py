"""Test, stage and publish MyoLift for Linux x86_64."""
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


def build_rasterizer():
    """Compile the Rust rasterizer into payload/myo_lift/assets/libraster.so."""
    cargo = shutil.which("cargo") or str(MODULE / ".rust/cargo/bin/cargo")
    env = {**os.environ}
    if not shutil.which("cargo"):
        env["RUSTUP_HOME"] = str(MODULE / ".rust/rustup")
        env["CARGO_HOME"] = str(MODULE / ".rust/cargo")
        env["PATH"] = f"{MODULE / '.rust/cargo/bin'}:{env.get('PATH', '')}"
    run([cargo, "build", "--release", "--quiet"], cwd=MODULE / "raster-rs", env=env)
    library = MODULE / "raster-rs/target/release/libraster.so"
    subprocess.run(["strip", str(library)], check=False)
    shutil.copyfile(library, MODULE / "payload/myo_lift/assets/libraster.so")


def build(output):
    if sys.platform != "linux" or os.uname().machine != "x86_64":
        raise RuntimeError("This build script targets Linux x86_64 only")
    manifest = json.loads((MODULE / "manifest.json").read_text())
    version = manifest["version"]
    appimagetool = shutil.which("appimagetool") or str(ROOT / "tools/appimagetool-x86_64.AppImage")
    if not Path(appimagetool).is_file() and not shutil.which(appimagetool):
        raise RuntimeError("Install appimagetool or build the engine once first")
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists():
        raise RuntimeError(f"Output exists: {output}")
    (MODULE / "payload/myo_lift/assets").mkdir(parents=True, exist_ok=True)
    build_rasterizer()
    with tempfile.TemporaryDirectory(prefix=".myo-lift-build-", dir=output.parent) as temporary:
        work = Path(temporary)
        staged = work / "published"
        staged.mkdir()
        run([sys.executable, "-m", "unittest", "discover", "-s", MODULE / "tests", "-v"],
            env={**os.environ, "QT_QPA_PLATFORM": "offscreen", "PYTHONPATH": str(MODULE / "payload")})
        run([sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean", "--onedir",
             "--name", "MyoLift", "--distpath", work / "frozen", "--workpath", work / "build",
             "--specpath", work, "--paths", MODULE / "payload",
             "--add-data", f"{MODULE / 'payload/myo_lift/assets'}:myo_lift/assets",
             "--exclude-module", "PySide6.QtWebEngineCore", "--exclude-module", "PySide6.QtWebEngineWidgets",
             MODULE / "payload/main.py"])
        bundle = staged / "MyoLift"
        shutil.copytree(work / "frozen/MyoLift", bundle, symlinks=False)
        for filename in ("README.md", "DESIGN.md", "THIRD_PARTY.md", "VERIFICATION.md"):
            shutil.copyfile(MODULE / filename, bundle / filename)
        env = {**os.environ, "QT_QPA_PLATFORM": "offscreen", "PYTHONHOME": "/nonexistent", "PYTHONPATH": "/nonexistent"}
        run([bundle / "MyoLift", "--smoke"], env=env, timeout=30)
        with tarfile.open(staged / f"MyoLift-{version}-linux-x64.tar.gz", "w:gz") as archive:
            archive.add(bundle, arcname="MyoLift")
        package = work / "qmod-project"
        (package / "payload").mkdir(parents=True)
        shutil.copytree(bundle, package / "payload/bin")
        package_manifest = {**manifest, "launch": {"executable": "bin/MyoLift", "arguments": ["--qualia"]}}
        (package / "manifest.json").write_text(json.dumps(package_manifest, ensure_ascii=False, indent=2)+"\n")
        run([sys.executable, ROOT / "app/assets/module_sdk/qmod.py", "pack", package])
        shutil.copyfile(package / "dist" / f"myo-lift-{version}.qmod", staged / f"myo-lift-{version}-linux-x64.qmod")
        appdir = work / "AppDir"
        shutil.copytree(bundle, appdir / "usr/bin")
        shutil.copyfile(ROOT / "app/assets/icons/bci_engine_256.png", appdir / "myo-lift.png")
        (appdir / "myo-lift.desktop").write_text("[Desktop Entry]\nType=Application\nName=MyoLift\nExec=MyoLift\nIcon=myo-lift\nCategories=Science;\n")
        apprun = appdir / "AppRun"
        apprun.write_text('#!/bin/sh\nHERE="$(dirname "$(readlink -f "$0")")"\nexec "$HERE/usr/bin/MyoLift" "$@"\n')
        apprun.chmod(0o755)
        image = staged / f"MyoLift-{version}-x86_64.AppImage"
        run([appimagetool, "--appimage-extract-and-run", appdir, image], env={**os.environ, "ARCH": "x86_64"})
        run([image, "--appimage-extract-and-run", "--smoke"], env=env, timeout=30)
        lines = []
        for path in sorted(staged.rglob("*")):
            if path.is_file():
                lines.append(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.relative_to(staged).as_posix()}\n")
        (staged / "SHA256SUMS").write_text("".join(lines))
        os.replace(staged, output)
    print(f"Published MyoLift {version}: {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=MODULE / "dist")
    build(parser.parse_args().output.absolute())
