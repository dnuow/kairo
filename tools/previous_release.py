"""Rebuild a cross-version Sync fixture without relying on retired downloads."""
import argparse
import json
import subprocess
import tarfile
from pathlib import Path

from build_release import BUILD_INFO, MODULE_ROOT, ROOT, git, make_patch

REVISION = "841c41191a6848b86c0b2a8adcb3492f785a7173"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    if subprocess.run(["git", "cat-file", "-e", REVISION], cwd=ROOT).returncode:
        git("fetch", "--depth=1", "--no-tags", "origin", REVISION)
    app = {}
    with subprocess.Popen(["git", "archive", "--format=tar", REVISION, "VERSION",
                           "scripts/kairo.lua", MODULE_ROOT], cwd=ROOT, stdout=subprocess.PIPE) as proc:
        with tarfile.open(fileobj=proc.stdout, mode="r|") as archive:
            for entry in archive:
                if entry.isdir():
                    continue
                if not entry.isfile():
                    raise ValueError(entry.name)
                app[entry.name] = archive.extractfile(entry).read()
        if proc.wait():
            raise RuntimeError("Cannot read historical application")
    version = app.pop("VERSION").decode("ascii").strip()
    if version != "0.6.19" or "scripts/kairo.lua" not in app:
        raise ValueError("Unexpected historical application")
    epoch = int(git("show", "-s", "--format=%ct", REVISION))
    info = {"schema": 1, "version": version, "revision": REVISION, "modified": False,
            "source_epoch": epoch, "source_tree": git("rev-parse", REVISION + "^{tree}").decode().strip()}
    app[BUILD_INFO] = (json.dumps(info, sort_keys=True, indent=2) + "\n").encode()
    args.directory.mkdir(exist_ok=True, parents=True)
    (args.directory / "KAIRO-Patch.tar.gz").write_bytes(make_patch(app, version, epoch))


if __name__ == "__main__":
    main()
