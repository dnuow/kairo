#!/usr/bin/env python3
"""Bundle the Jam peer and pinned Iroh transport for the current platform."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tarfile
import tempfile
from urllib.request import urlopen
import zipfile

ROOT = Path(__file__).resolve().parent
REPO = "https://github.com/n0-computer/dumbpipe"
TAG = "v0.40.3"
RELEASE = f"{REPO}/releases/download/{TAG}"
ASSETS = {
    "Windows": ("windows-x86_64.zip", "9dfb34cd7f5a453e6e13c33b03965de47eaaf31329347010dea8b14db0b02627"),
    "Linux": ("linux-x86_64.tar.gz", "c6677ab6fc621daa2e6f72a5c35673719455673a06e2c9fe6501c66dfdb5d445"),
}


def fetch(url, output):
    with urlopen(url, timeout=30) as source, output.open("wb") as target:
        shutil.copyfileobj(source, target)


def extract_binary(archive, path):
    if archive.suffix == ".zip":
        with zipfile.ZipFile(archive) as bundle:
            member, = [name for name in bundle.namelist() if Path(name).name == path.name]
            path.write_bytes(bundle.read(member))
    else:
        with tarfile.open(archive) as bundle:
            member, = [file for file in bundle if file.isfile() and Path(file.name).name == path.name]
            with bundle.extractfile(member) as stream:
                path.write_bytes(stream.read())
    path.chmod(0o755)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--archive", type=Path, help="Use a previously downloaded official release archive")
    args = parser.parse_args()
    system = platform.system()
    if system not in ASSETS or platform.machine().lower() not in ("amd64", "x86_64"):
        parser.error("This build supports Windows and Linux x86-64")
    filename, digest = ASSETS[system]
    out = args.output.resolve()
    scratch = out / "build"
    scratch.mkdir(parents=True, exist_ok=True)
    name = f"dumbpipe-{TAG}-{filename}"
    archive = args.archive or scratch / name
    if not archive.exists() and not args.archive:
        fetch(f"{RELEASE}/{name}", archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
        raise RuntimeError("The Iroh transport archive did not match its pinned SHA-256")
    tool = scratch / ("dumbpipe.exe" if system == "Windows" else "dumbpipe")
    extract_binary(archive, tool)
    notices = out / "jams-licenses"
    notices.mkdir(exist_ok=True)
    for label in ("LICENSE-APACHE", "LICENSE-MIT"):
        fetch(f"https://raw.githubusercontent.com/n0-computer/dumbpipe/{TAG}/{label}",
              notices / f"dumbpipe-{label}.txt")
    (notices / "SOURCE.txt").write_text(f"Dumbpipe {TAG}\n{REPO}/tree/{TAG}\n", encoding="utf-8")
    subprocess.run([sys.executable, "-m", "PyInstaller", "--noconfirm", "--clean", "--onefile",
                    "--name", "kairo-jams-peer", "--distpath", str(out), "--workpath", str(scratch / "work"),
                    "--specpath", str(scratch), "--add-binary", f"{tool}:.",
                    str(ROOT / "kairo_jams_peer.py")], check=True)
    exe = out / ("kairo-jams-peer.exe" if system == "Windows" else "kairo-jams-peer")
    subprocess.run([str(exe), "--help"], check=True)
    with tempfile.TemporaryDirectory(prefix="kairo-media-check-") as config:
        request = json.dumps({"action": "list", "config_dir": config})
        env = os.environ.copy()
        env.pop("KAIRO_MEDIA_REQUEST", None)
        for use_env in (False, True):
            if use_env:
                env["KAIRO_MEDIA_REQUEST"] = request
            result = subprocess.run([str(exe), "--media-request"], env=env,
                                    input=None if use_env else request.encode("utf-8"),
                                    capture_output=True, check=True, timeout=30)
            data = json.loads(result.stdout)
            if data.get("ok") is not True or data.get("sources") != []:
                raise RuntimeError("The bundled media server client did not pass its startup check")


if __name__ == "__main__":
    main()
