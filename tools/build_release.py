#!/usr/bin/env python3
"""Build the KAIRO Sync patch.

Fonts, icon banks, media, preferences, and helper runtimes are deliberately not
read from an installed profile. Full installers require a separately staged,
licensed asset and runtime bundle.
"""

from __future__ import annotations

import argparse
import gzip
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import tarfile


ROOT = Path(__file__).resolve().parents[1]
MODULE_ROOT = "kairo-modules/system"
PROBE = f"{MODULE_ROOT}/assets/kairo-tag-deps/ffprobe.exe"
LEGACY_ROOT = "kairo-modules/r6.5-system"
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
    tags = json.loads(read_file(f"{MODULE_ROOT}/assets/kairo-tags.build.json"))
    expected = {"tools/build_tags.py", "tools/tags/ffprobe.exe.gz",
                f"{MODULE_ROOT}/assets/kairo-tags.exe"}
    expected.update(p.relative_to(ROOT).as_posix() for p in (ROOT / "tools/tags").glob("*.cs"))
    for folder in ("kairo-tag-deps", "kairo-matroska"):
        expected.update(p.relative_to(ROOT).as_posix() for p in (ROOT / MODULE_ROOT / "assets" / folder).iterdir())
    if set(tags) != expected or any(sha256(read_file(key)) != tags[key] for key in expected):
        raise ValueError("Tag editor dependencies or sources differ from build record")
    drag = f"{MODULE_ROOT}/assets/kairo-drag"
    record = json.loads(read_file(drag + ".build.json"))
    source = f"{MODULE_ROOT}/assets/drag.c"
    source_inputs = {source, "VERSION", "tools/build_drag.py", "tools/build_tray.py"}
    sha = record.get("source_sha256", {})
    if not isinstance(sha, dict) or set(sha) != source_inputs:
        raise ValueError("Incomplete file drag build record")
    for name in source_inputs:
        if sha256(read_file(name)) != sha[name]:
            raise ValueError(f"Rebuild file drag worker: {name} changed")
    data = read_file(drag + ".exe")
    version = read_file("VERSION").decode("ascii").strip()
    if (record.get("output") != drag + ".exe" or record.get("output_bytes") != len(data)
            or record.get("output_sha256") != sha256(data) or not data
            or record.get("compiler") != "Zig 0.13.0" or record.get("version") != version
            or record.get("target") != "x86_64-windows-gnu"
            or set(record.get("imports", [])) != {"KERNEL32.dll", "SHELL32.dll", "USER32.dll", "ole32.dll"}):
        raise ValueError("File drag worker differs from its versioned build record")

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
        f"{MODULE_ROOT}/assets/kairo-drag.exe",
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
    for name, size in (("control-icons-v6", 17268736), ("navigation-icons-v2", 13485664),
                       ("sharing-icons-v1", 4379648), ("utility-icons-v1", 6815744)):
        if (ROOT / MODULE_ROOT / "assets" / (name + ".bgra")).stat().st_size != size:
            raise ValueError(f"Invalid icon atlas: {name}")
    app = {"scripts/kairo.lua": read_file("scripts/kairo.lua")}
    for file in sorted((ROOT / MODULE_ROOT).rglob("*")):
        if "__pycache__" in file.relative_to(ROOT).parts or file.suffix == ".pyc":
            continue
        if file.is_file() or file.is_symlink():
            rel = file.relative_to(ROOT).as_posix()
            app[rel] = read_file(rel)
    probe = gzip.decompress(read_file("tools/tags/ffprobe.exe.gz"))
    if sha256(probe) != "df0199f606faa88e9ad192732a7c3987acfb647663534c297772e17730611a08":
        raise ValueError("Wrong tag editor probe")
    app[PROBE] = probe
    if any(".kairo-system-bridge" in name for name in app):
        raise ValueError("The transport marker must not be present in source")
    return version, app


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


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT.parent / "kairo-release-output")
    parser.add_argument("--allow-dirty", action="store_true", help="For local QA only; stage all new source files first")
    args = parser.parse_args()
    validate_helpers()
    version, app = validate()
    state = git("status", "--porcelain").decode("utf-8")
    if state and not args.allow_dirty:
        raise SystemExit("Commit the reviewed source first (or use --allow-dirty for QA only).")
    head = git("rev-parse", "HEAD").decode("ascii").strip()
    epoch = int(os.environ.get("SOURCE_DATE_EPOCH", git("show", "-s", "--format=%ct", "HEAD").decode().strip()))
    tracked = git("ls-files", "-z").decode("utf-8").split("\0")
    if not ((set(app) - {PROBE}) | {"tools/tags/ffprobe.exe.gz"}).issubset(tracked):
        raise ValueError("Application files must be tracked before packaging")
    app[BUILD_INFO] = build_info(version)
    artifacts = {"KAIRO-Patch.tar.gz": make_patch(app, version, epoch)}
    args.output.mkdir(parents=True, exist_ok=True)
    record = {"version": version, "source_revision": head,
              "payload": {name: sha256(data) for name, data in app.items()},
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
