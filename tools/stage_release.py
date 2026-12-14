#!/usr/bin/env python3
"""Stage release packages from reviewed source and pinned public resource bundles.

Never use an installed personal profile as a release input. The Windows profile
accepted here must have just been created by the pinned installer on a disposable
GitHub-hosted runner. Only the named resource banks and fonts are copied from it.
"""

from __future__ import annotations

import argparse
import gzip
import json
import zipfile
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import tarfile
import time
from urllib.request import Request, urlopen

from build_release import BUILD_INFO, build_info, validate, validate_helpers


ROOT = Path(__file__).resolve().parents[1]
PREVIOUS_TAG = "v0.6.17"
PREVIOUS_SUMS = "53a1415393e8df9f92ef967ad8afcccb5e3d6e11f659260482a83e0473fb35e2"
PREVIOUS_URL = f"https://github.com/dnuow/kairo/releases/download/{PREVIOUS_TAG}/"
BANKS = ("r5.9-navigation", "r6.2.3-universal-metal", "r5.8.6-resize")
WINDOWS_ASSETS = {
    "full": "KAIRO-Setup.exe",
    "ui": "KAIRO-Setup-UI-Only.exe",
}


def digest(file: Path) -> str:
    with file.open("rb") as stream:
        sha = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            sha.update(chunk)
        return sha.hexdigest()


def parse_manifest(data: bytes) -> dict[str, str]:
    entries: dict[str, str] = {}
    for line in data.decode("ascii").splitlines():
        if not line:
            continue
        match = re.fullmatch(r"([0-9a-f]{64})  ([A-Za-z0-9][A-Za-z0-9._-]*)", line)
        if not match or match[2] in entries:
            raise ValueError("Invalid or duplicate checksum manifest entry")
        entries[match[2]] = match[1]
    if not entries:
        raise ValueError("Empty checksum manifest")
    return entries


def download(url: str, target: Path, expected: str) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists():
        if digest(target) != expected:
            raise ValueError(f"Existing download has unexpected bytes: {target.name}")
        return
    part = target.with_name(target.name + ".download")
    for attempt in range(3):
        try:
            request = Request(url, headers={"User-Agent": "KAIRO-release-builder"})
            with urlopen(request, timeout=60) as source, part.open("wb") as output:
                shutil.copyfileobj(source, output, length=1024 * 1024)
            if digest(part) != expected:
                raise ValueError(f"Downloaded checksum mismatch: {target.name}")
            part.replace(target)
            print(f"Verified {target.name}: {expected}", flush=True)
            return
        except OSError:
            part.unlink(missing_ok=True)
            if attempt == 2:
                raise
            time.sleep(2 ** attempt)


def obtain_previous(asset: str, directory: Path) -> Path:
    manifest = directory / "SHA256SUMS.txt"
    download(PREVIOUS_URL + manifest.name, manifest, PREVIOUS_SUMS)
    entries = parse_manifest(manifest.read_bytes())
    if asset not in entries:
        raise ValueError(f"The pinned release does not contain {asset}")
    target = directory / asset
    download(PREVIOUS_URL + asset, target, entries[asset])
    return target


def copy_regular_tree(source: Path, target: Path) -> None:
    if source.is_symlink() or not source.is_dir():
        raise ValueError(f"Missing or linked resource directory: {source}")
    target.mkdir(parents=True, exist_ok=True)
    for item in sorted(source.rglob("*")):
        relative = item.relative_to(source)
        if item.is_symlink() or not (item.is_dir() or item.is_file()):
            raise ValueError(f"Non-regular resource: {item}")
        output = target / relative
        if item.is_dir():
            output.mkdir(parents=True, exist_ok=True)
        else:
            output.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(item, output)


def fresh_directory(directory: Path) -> None:
    if directory.exists():
        raise ValueError(f"Refusing to replace an existing staging directory: {directory}")
    directory.mkdir(parents=True)


def write_app(destination: Path) -> str:
    validate_helpers()
    version, app = validate()
    app[BUILD_INFO] = build_info(version)
    for relative, data in app.items():
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        if relative.endswith((".sh", ".py", "/kairo-jams-peer")):
            target.chmod(0o755)
    return version


def copy_defaults(destination: Path, *, linux: bool) -> None:
    destination.mkdir(parents=True, exist_ok=True)
    names = ["mpv.conf", "input.conf", "kairo.ico", "kairo.png", "kairo.svg"]
    if linux:
        names.append("mpv-linux.conf")
    for name in names:
        shutil.copyfile(ROOT / "config" / name, destination / name)
    copy_regular_tree(ROOT / "config/kairo-shaders", destination / "kairo-shaders")


def stage_windows(args: argparse.Namespace) -> None:
    if os.name != "nt" or os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
        raise RuntimeError("Windows resource recovery requires a disposable GitHub-hosted runner")
    profile = args.profile.resolve()
    runtime = args.runtime.resolve()
    expected_profile = Path(os.environ["APPDATA"]) / "mpv"
    if profile != expected_profile.resolve():
        raise ValueError("Unexpected Windows recovery profile")
    marker = profile / "kairo-runtime.json"
    if not marker.is_file():
        raise ValueError("The pinned installer has not created its recovery profile")
    import json
    metadata = json.loads(marker.read_text(encoding="utf-8-sig"))
    if metadata.get("version") != PREVIOUS_TAG[1:] or metadata.get("variant") != args.variant:
        raise ValueError("Recovery profile does not match the pinned installer variant")
    if args.variant != "ui" and Path(metadata.get("mpv", "")).resolve() != runtime / "bin/mpv.exe":
        raise ValueError("Recovery runtime is outside the isolated installation directory")
    fresh_directory(args.output)
    config = args.output / "config"
    copy_regular_tree(profile / "fonts", config / "fonts")
    for bank in BANKS:
        copy_regular_tree(profile / "kairo-modules" / bank, config / "kairo-modules" / bank)
    copy_defaults(config, linux=False)
    version = write_app(config)
    (args.output / "VERSION").write_text(version + "\n", encoding="ascii")
    if args.variant != "ui":
        copy_regular_tree(runtime / "bin", args.output / "bin")
        for name in ("mpv.exe", "vulkan-1.dll", "VulkanRT-License.txt", "VulkanRT-Source.txt"):
            if not (args.output / "bin" / name).is_file():
                raise ValueError(f"Required recovered runtime is missing: {name}")
    print(f"Staged {args.variant} {version}: reviewed application and public resources only")


def extract_previous(archive: Path, directory: Path) -> Path:
    fresh_directory(directory)
    with tarfile.open(archive, "r:gz") as bundle:
        seen: set[str] = set()
        for member in bundle.getmembers():
            parts = PurePosixPath(member.name).parts
            if (not parts or parts[0] != "KAIRO-Linux" or ".." in parts
                    or member.name in seen or not (member.isdir() or member.isfile())):
                raise ValueError(f"Unexpected previous Linux archive member: {member.name}")
            seen.add(member.name)
        bundle.extractall(directory, filter="data")
    return directory / "KAIRO-Linux"


def pack_linux(source: Path, target: Path) -> None:
    epoch = int(subprocess.check_output(["git", "-C", str(ROOT), "show", "-s", "--format=%ct", "HEAD"]))
    with target.open("wb") as output:
        with gzip.GzipFile(filename="", mode="wb", fileobj=output, mtime=epoch, compresslevel=9) as compressed:
            with tarfile.open(fileobj=compressed, mode="w", format=tarfile.PAX_FORMAT) as bundle:
                for file in [source, *sorted(source.rglob("*"))]:
                    name = PurePosixPath("KAIRO-Linux") / file.relative_to(source).as_posix()
                    info = tarfile.TarInfo(str(name))
                    info.mtime = epoch
                    info.uid = info.gid = 0
                    info.uname = info.gname = ""
                    if file.is_dir():
                        info.type = tarfile.DIRTYPE
                        info.mode = 0o755
                        bundle.addfile(info)
                    else:
                        if file.is_symlink() or not file.is_file():
                            raise ValueError(f"Non-regular staged file: {file}")
                        info.mode = 0o755 if file.suffix in (".sh", ".py") or file.name == "kairo-jams-peer" else 0o644
                        info.size = file.stat().st_size
                        with file.open("rb") as stream:
                            bundle.addfile(info, stream)


def stage_linux(args: argparse.Namespace) -> None:
    archive = obtain_previous("KAIRO-Linux.tar.gz", args.downloads)
    previous = extract_previous(archive, args.work / "previous")
    destination = args.work / "KAIRO-Linux"
    fresh_directory(destination)
    fonts = previous / "fonts"
    if not fonts.is_dir():
        fonts = previous / "config/fonts"
    copy_regular_tree(fonts, destination / "fonts")
    for bank in BANKS:
        copy_regular_tree(previous / "kairo-modules" / bank, destination / "kairo-modules" / bank)
    copy_defaults(destination / "config", linux=True)
    version = write_app(destination)
    (destination / "VERSION").write_text(version + "\n", encoding="ascii")
    for source, target in (("installer/install-linux.sh", "install.sh"),
                           ("installer/uninstall-linux.sh", "uninstall.sh"),
                           ("README.md", "README.md"), ("LICENSE", "LICENSE")):
        shutil.copyfile(ROOT / source, destination / target)
    args.output.mkdir(parents=True, exist_ok=True)
    pack_linux(destination, args.output / "KAIRO-Linux.tar.gz")
    print(f"Staged Linux {version}: reviewed application and public resources only")


def pack_portable(stage: Path, output: Path) -> None:
    """Use only a clean Full staging tree, never an installed profile."""
    version = (stage / "VERSION").read_text(encoding="ascii").strip()
    config = stage / "config"
    for name in ("mpv.exe", "vulkan-1.dll", "ffmpeg.exe", "yt-dlp.exe", "deno.exe"):
        if not (stage / "bin" / name).is_file():
            raise ValueError(f"Missing portable dependency {name}")
    for name in ("mpv.conf", "input.conf", "scripts/kairo.lua", BUILD_INFO):
        if not (config / name).is_file():
            raise ValueError(f"Missing portable file {name}")
    if any(config.glob("*.json")) or (config / "kairo-cache").exists():
        raise ValueError("Expected a clean staging profile")
    root = "KAIRO-Portable/"
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED, compresslevel=5) as archive:
        for source, prefix in ((stage / "bin", ""), (config, "portable_config/")):
            for file in sorted(source.rglob("*")):
                if file.is_file():
                    archive.write(file, root + prefix + file.relative_to(source).as_posix())
        archive.writestr(root + "portable_config/kairo-runtime.json",
                         json.dumps({"version": version, "variant": "portable"}))
        archive.writestr(root + "START HERE.txt",
                         "Extract the entire folder to a writable location and open mpv.exe.\r\n"
                         "Move the whole folder together. Your library, history, preferences and cache live in portable_config.\r\n"
                         "Use Settings > System > Sync from GitHub for app updates.\r\n"
                         "To update bundled tools, close KAIRO and replace the files beside portable_config. Keep your profile.\r\n")


def release_assets(version: str) -> list[str]:
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise ValueError("Invalid release version")
    return sorted([f"KAIRO-{version}-GitHub-Update.zip", "KAIRO-Patch.tar.gz", "KAIRO-Linux.tar.gz",
                   "KAIRO-Portable.zip", *WINDOWS_ASSETS.values()])


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    fetch = commands.add_parser("download")
    fetch.add_argument("asset", choices=[*WINDOWS_ASSETS.values(), "KAIRO-Linux.tar.gz", "KAIRO-Patch.tar.gz"])
    fetch.add_argument("--output", type=Path, required=True)
    windows = commands.add_parser("windows")
    windows.add_argument("--variant", choices=list(WINDOWS_ASSETS), required=True)
    windows.add_argument("--profile", type=Path, required=True)
    windows.add_argument("--runtime", type=Path, required=True)
    windows.add_argument("--output", type=Path, required=True)
    linux = commands.add_parser("linux")
    linux.add_argument("--downloads", type=Path, required=True)
    linux.add_argument("--work", type=Path, required=True)
    linux.add_argument("--output", type=Path, required=True)
    manifest = commands.add_parser("manifest")
    manifest.add_argument("directory", type=Path)
    portable = commands.add_parser("portable")
    portable.add_argument("stage", type=Path)
    portable.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.command == "portable":
        pack_portable(args.stage, args.output)
    elif args.command == "download":
        obtain_previous(args.asset, args.output)
    elif args.command == "windows":
        stage_windows(args)
    elif args.command == "linux":
        stage_linux(args)
    else:
        version = (ROOT / "VERSION").read_text(encoding="ascii").strip()
        lines = [f"{digest(args.directory / name)}  {name}\n" for name in release_assets(version)]
        manifest = args.directory / "SHA256SUMS.txt"
        manifest.write_text("".join(lines), encoding="ascii", newline="\n")
        print(f"SHA256SUMS.txt {digest(manifest)}")


if __name__ == "__main__":
    main()
