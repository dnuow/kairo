#!/usr/bin/env python3
"""Build the KAIRO Sync patch and GitHub source archive.

Fonts, icon banks, media, preferences, and helper runtimes are deliberately not
read from an installed profile. Full installers require a separately staged,
licensed asset and runtime bundle.
"""

from __future__ import annotations

import argparse
import datetime as dt
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import tarfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]
MODULE_ROOT = "kairo-modules/system"
LEGACY_ROOT = "kairo-modules/r6.5-system"
BASE = "8ba7489aa105671770790cb1093a8103cc1579da"
BUILD_INFO = f"{MODULE_ROOT}/build-info.json"


def git(*args: str) -> bytes:
    return subprocess.check_output(["git", "-C", str(ROOT), *args])


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def mode_for(name: str) -> int:
    return 0o755 if name.endswith((".sh", ".py", "/kairo-jams-peer")) else 0o644


def read_file(rel: str) -> bytes:
    file = ROOT / rel
    if file.is_symlink() or not file.is_file():
        raise ValueError(f"Not a regular release file: {rel}")
    return file.read_bytes()


def build_info(version: str) -> bytes:
    """Identify a delivered build without storing a self-referential Git hash."""
    record = {
        "schema": 1,
        "version": version,
        "revision": git("rev-parse", "HEAD").decode("ascii").strip(),
        "source_epoch": int(git("show", "-s", "--format=%ct", "HEAD")),
        "source_tree": git("rev-parse", "HEAD^{tree}").decode("ascii").strip(),
        "modified": bool(git("status", "--porcelain").strip()),
    }
    return (json.dumps(record, indent=2, sort_keys=True) + "\n").encode("utf-8")


def validate_helpers() -> None:
    """Refuse to package native helpers from a different set of source inputs."""
    inputs = {".github/workflows/build-jams-peer.yml", "tools/build_jams_peer.py",
              "tools/kairo_jams_peer.py", "tools/kairo_jam_relay.py", "tools/kairo_transfers.py",
              "tools/kairo_media_servers.py", "tools/kairo_media_proxy.py",
              "tools/jams-worker/relay.mjs"}
    for binary in ("kairo-jams-peer", "kairo-jams-peer.exe"):
        relative = f"{MODULE_ROOT}/assets/{binary}"
        record = json.loads(read_file(relative + ".build.json"))
        if not re.fullmatch(r"[0-9a-f]{40}", record.get("source_revision", "")):
            raise ValueError(f"Invalid native helper build record: {binary}")
        if set(record.get("source_files", {})) != inputs:
            raise ValueError(f"Incomplete native helper source inventory: {binary}")
        for name, digest in record["source_files"].items():
            if sha256(read_file(name)) != digest:
                raise ValueError(f"Rebuild {binary}: its source input changed: {name}")
        expected = record.get("files", {}).get(binary, {})
        data = read_file(relative)
        if len(data) != expected.get("bytes") or sha256(data) != expected.get("sha256"):
            raise ValueError(f"Native helper differs from its build record: {binary}")


def validate() -> tuple[str, dict[str, bytes]]:
    version = read_file("VERSION").decode("ascii").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("VERSION must contain one semantic release version")
    loader = read_file("scripts/kairo.lua").decode("utf-8")
    bootstrap = read_file(f"{MODULE_ROOT}/core/bootstrap.lua").decode("utf-8")
    if f"KAIRO_VERSION = '{version}'" not in bootstrap:
        raise ValueError("VERSION and bootstrap disagree")
    if "~~/kairo-modules/system/" not in loader:
        raise ValueError("Loader does not select the canonical system directory")
    match = re.search(r"local modules\s*=\s*\{(.*?)\n\}", loader, re.S)
    if not match:
        raise ValueError("Could not identify the loader module inventory")
    modules = re.findall(r"['\"]([a-z_]+/[a-z_]+)['\"]", match[1])
    if not modules:
        raise ValueError("Empty loader inventory")
    required = [f"{MODULE_ROOT}/{name}.lua" for name in modules]
    required += [
        f"{MODULE_ROOT}/settings/descriptions_data.lua",
        f"{MODULE_ROOT}/locales/pt_help.lua",
        f"{MODULE_ROOT}/assets/kairo-tray.exe",
        f"{MODULE_ROOT}/assets/kairo-sound.exe",
        f"{MODULE_ROOT}/assets/kairo-cover-reader.lua",
        f"{MODULE_ROOT}/assets/apply-update.ps1",
        f"{MODULE_ROOT}/assets/apply-update.sh",
        f"{MODULE_ROOT}/assets/soulseek-windows.ps1",
        f"{MODULE_ROOT}/assets/soulseek-linux.py",
        f"{MODULE_ROOT}/assets/kairo-jams-peer.exe",
        f"{MODULE_ROOT}/assets/kairo-jams-peer",
        f"{MODULE_ROOT}/assets/jams-licenses/SOURCE.txt",
    ]
    for name in required:
        if not read_file(name):
            raise ValueError(f"Required release file is empty: {name}")
    for name, size in (("control-icons-v6", 103612416), ("navigation-icons-v2", 80913984),
                       ("sharing-icons-v1", 26277888), ("utility-icons-v1", 40894464)):
        if (ROOT / MODULE_ROOT / "assets" / (name + ".bgra")).stat().st_size != size:
            raise ValueError(f"Invalid icon atlas: {name}")
    app = {"scripts/kairo.lua": read_file("scripts/kairo.lua")}
    for file in sorted((ROOT / MODULE_ROOT).rglob("*")):
        if "__pycache__" in file.relative_to(ROOT).parts or file.suffix == ".pyc":
            continue
        if file.is_file() or file.is_symlink():
            rel = file.relative_to(ROOT).as_posix()
            app[rel] = read_file(rel)
    if any(".kairo-system-bridge" in name for name in app):
        raise ValueError("The transport marker must not be present in source")
    return version, app


def make_zip(entries: dict[str, bytes], epoch: int) -> bytes:
    out = io.BytesIO()
    stamp = dt.datetime.fromtimestamp(max(epoch, 315532800), dt.timezone.utc)
    date = (stamp.year, stamp.month, stamp.day, stamp.hour, stamp.minute, stamp.second)
    with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for name, data in sorted(entries.items()):
            info = zipfile.ZipInfo(name, date)
            info.create_system = 3
            info.external_attr = (0o100000 | mode_for(name)) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            z.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED, compresslevel=9)
    return out.getvalue()


def make_patch(app: dict[str, bytes], version: str, epoch: int) -> bytes:
    entries = {}
    for name, data in app.items():
        arcname = name.replace(MODULE_ROOT + "/", LEGACY_ROOT + "/", 1)
        entries[arcname] = data
    entries[f"{LEGACY_ROOT}/.kairo-system-bridge"] = (version + "\n").encode("ascii")
    raw = io.BytesIO()
    with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=epoch, compresslevel=9) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.PAX_FORMAT) as archive:
            for name, data in sorted(entries.items()):
                info = tarfile.TarInfo(name)
                info.size = len(data)
                info.mode = mode_for(name)
                info.mtime = epoch
                info.uid = info.gid = 0
                info.uname = info.gname = ""
                archive.addfile(info, io.BytesIO(data))
    return raw.getvalue()


def manifest(entries: dict[str, bytes]) -> bytes:
    return ("".join(f"{sha256(data)}  {name}\n" for name, data in sorted(entries.items()))).encode("utf-8")


def github_instructions(version: str, base: str, head: str) -> bytes:
    return f"""# KAIRO {version} source and updates

The source snapshot in `source/` is commit `{head}`. The Git patch applies to
commit `{base}`.

```sh
git apply --check KAIRO-{version}-changes.patch
git apply --index KAIRO-{version}-changes.patch
```

## Release assets

`release-assets/KAIRO-Patch.tar.gz` is the application patch expected by the
in-app updater. Its marked legacy-named container is necessary for clients
still running 0.6.9; the new loader migrates it to `system`. Do not manually
rename the paths inside this archive.

The complete source snapshot includes the Windows and Linux installer
definitions. Full installation packages need their external fonts and sound
files, plus the Windows runtime binaries and Inno Setup for Windows builds.
Use the platform installers for a new installation.

`MANIFEST.sha256` covers every other file in this archive.
""".encode("utf-8")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT.parent / "kairo-release-output")
    parser.add_argument("--base", default=BASE, help="Base commit for the reviewable Git patch")
    parser.add_argument("--allow-dirty", action="store_true", help="For local QA only; stage all new source files first")
    args = parser.parse_args()
    validate_helpers()
    version, app = validate()
    state = git("status", "--porcelain").decode("utf-8")
    if state and not args.allow_dirty:
        raise SystemExit("Commit the reviewed source first (or use --allow-dirty for QA only).")
    head = git("rev-parse", "HEAD").decode("ascii").strip()
    base = git("rev-parse", args.base + "^{commit}").decode("ascii").strip()
    epoch = int(os.environ.get("SOURCE_DATE_EPOCH", git("show", "-s", "--format=%ct", "HEAD").decode().strip()))
    tracked = git("ls-files", "-z").decode("utf-8").split("\0")
    source = {name: read_file(name) for name in tracked if name}
    if not set(app).issubset(source):
        raise ValueError("Application files must be tracked before packaging")
    app[BUILD_INFO] = build_info(version)
    diff = git("diff", "--binary", "--full-index", "--no-ext-diff", "--find-renames", base, "--", ".")
    patch = make_patch(app, version, epoch)
    gh = {"source/" + name: data for name, data in source.items()}
    gh.update({
        "START-HERE.md": github_instructions(version, base, head),
        f"KAIRO-{version}-changes.patch": diff,
        "release-assets/KAIRO-Patch.tar.gz": patch,
        "release-assets/build-info.json": app[BUILD_INFO],
    })
    gh["MANIFEST.sha256"] = manifest(gh)
    artifacts = {
        f"KAIRO-{version}-GitHub-Update.zip": make_zip(gh, epoch),
        "KAIRO-Patch.tar.gz": patch,
    }
    args.output.mkdir(parents=True, exist_ok=True)
    record = {"version": version, "source_revision": head, "base_revision": base,
              "dirty_qa_build": bool(state), "source_date_epoch": epoch,
              "application_files": len(app), "application_bytes": sum(map(len, app.values())),
              "artifacts": {}}
    for name, data in artifacts.items():
        (args.output / name).write_bytes(data)
        record["artifacts"][name] = {"bytes": len(data), "sha256": sha256(data)}
    (args.output / "SHA256SUMS").write_bytes(manifest(artifacts))
    (args.output / "build-record.json").write_text(json.dumps(record, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(record, indent=2))


if __name__ == "__main__":
    main()
