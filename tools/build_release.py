#!/usr/bin/env python3
"""Build a code-only PC update, a legacy-compatible patch, and a GitHub handoff.

Fonts, icon banks, media, preferences, and helper runtimes are deliberately not
read from an installed profile. Full installers require a separately staged,
licensed asset/runtime bundle; see docs/RELEASING.md.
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
BASE = "a14c36de0d28055fe1d0705a040d41dcb1f45b71"


def git(*args: str) -> bytes:
    return subprocess.check_output(["git", "-C", str(ROOT), *args])


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def mode_for(name: str) -> int:
    return 0o755 if name.endswith((".sh", ".py")) else 0o644


def read_file(rel: str) -> bytes:
    file = ROOT / rel
    if file.is_symlink() or not file.is_file():
        raise ValueError(f"Not a regular release file: {rel}")
    return file.read_bytes()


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
        f"{MODULE_ROOT}/assets/apply-update.ps1",
        f"{MODULE_ROOT}/assets/apply-update.sh",
        "installer/Update-KAIRO.ps1",
        "installer/Update-KAIRO.cmd",
    ]
    for name in required:
        if not read_file(name):
            raise ValueError(f"Required release file is empty: {name}")
    app = {"scripts/kairo.lua": read_file("scripts/kairo.lua")}
    for file in sorted((ROOT / MODULE_ROOT).rglob("*")):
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


def pc_instructions(version: str) -> bytes:
    return f"""# Update your PC to KAIRO {version}

This is an application update for your existing KAIRO installation. It reuses
your installed mpv, fonts, icon banks, shaders, and optional media tools.

1. Extract this entire ZIP to a new folder. Do not run files inside the ZIP.
2. Close KAIRO/mpv, including its tray instance.
3. Double-click `Update-KAIRO.cmd`.
4. Check the success message and its backup-folder path, then reopen KAIRO.

The default target is `%APPDATA%\\mpv`. For a portable/custom configuration,
open PowerShell in the extracted folder and run:

```powershell
.\\Update-KAIRO.cmd -ConfigDir "D:\\mpv\\portable_config"
```

The updater validates and stages the application files before replacing them.
It backs up the loader and old module trees and restores them if applying the
update fails. It leaves mpv.conf, input.conf, preferences, library/history,
bookmarks, favorites, saved playlists, media, fonts, icon banks, and caches in
place. It does not install a new mpv or change Windows file associations.

The active module path becomes `kairo-modules/system`. The backup may still
contain `r6.5-system`; keep that backup until you have checked your installation.
Do not drag the new loader over an old installation by itself.

## Discord covers

In Settings > Integrations, Upload local music covers and Upload local video
thumbnails both default to Follow RPC. They use the existing Litterbox uploader
when RPC and the corresponding activity are on. Each has an Off choice.
RPC itself still defaults off. Discord artwork status shows the actual result.

Music uses the same cover KAIRO displays; video activity uses a video thumbnail.
Identical covers across tracks reuse the same uploaded URL within the current
player session. Different covers stay distinct even if the album name matches.
The small JPEG requests a 24-hour lifetime; the audio/video file is not sent.
Disabling uploads cancels pending work but cannot revoke an accepted upload.

## Timeline previews

The existing single background sheet and deletion when the video ends are
retained. Prepared frames still display immediately. This update fixes repeated
images and duplicate starts, and makes Off cancel the pass immediately.

Preview generation now uses the original unrestricted input scan and two decoder threads, with no artificial read-rate or media-time cap. Existing frame selection, cancellation, bounded output and cleanup fixes remain. Cached previews are immediate. The earlier local buffering may return; no native Windows performance test was performed.
There are no per-hover decoder processes and no increase to your playback
buffer settings. FFmpeg must be configured or on PATH for timeline sheets;
the Full installation includes it. See DETAILS.md for the exact tradeoffs.

## Restoring the previous application

If you want to undo a successful update, close mpv first and keep a copy of the
new application files. In the backup directory printed by the updater, restore
`kairo.lua` to the configuration's `scripts/kairo.lua`. Restore `r6.5-system`
and/or `system`, whichever that backup contains, to their original names under
`kairo-modules/`, moving the current `system` directory aside first. Restore the
backed-up `kairo-runtime.json` if one is present. Do not combine a new loader
with old modules. Your settings and media do not need to be moved.

See `CHANGES.md` for release notes and `DETAILS.md` for the full change list,
resource implications, and verification limits.
`APP-MANIFEST.sha256` records the included file hashes. No setup EXE or
administrator access is required by this update.
""".encode("utf-8")


def github_instructions(version: str, base: str, head: str) -> bytes:
    return f"""# KAIRO {version}: GitHub handoff

This ZIP contains the complete source snapshot in `source/`, a binary Git patch,
release assets in `release-assets/`, and release notes. Nothing was pushed or
published for you. The source patch is based on:

`{base}`

Prepared source revision: `{head}`.

## Apply to an existing clone

Keep the patch outside your clone. Commit or stash your own unfinished changes
first. From the clone, inspect `git status`, update from origin, and create a
release branch. These commands do not discard local work:

```powershell
git switch main
git pull --ff-only origin main
git switch -c release/{version}
git apply --check "C:\\path\\KAIRO-{version}-changes.patch"
git apply --index "C:\\path\\KAIRO-{version}-changes.patch"
git diff --cached --stat
git commit -m "Prepare KAIRO {version}"
git push -u origin release/{version}
```

Replace `C:\\path` with the extracted ZIP's actual directory. If the check
fails, stop and compare your current changes with `source/`; do not force the
patch or replace your whole clone. The patch includes deletion of the old
module directory, so a blind folder overlay is not equivalent.

Review and merge the branch into main using your usual workflow. Create a new
`v{version}` tag on the final merged source commit. Keep the published 0.6.9 tag
unchanged. See `source/docs/RELEASING.md` for exact build/tag steps.

## Release assets

`release-assets/KAIRO-Patch.tar.gz` is the application patch expected by the
in-app updater. Its marked legacy-named container is necessary for clients
still running 0.6.9; the new loader migrates it to `system`. Do not manually
rename the paths inside this archive.

`release-assets/KAIRO-{version}-PC-Update.zip` is the same PC updater delivered
separately. Both are code-only updates for existing installations. The complete
source snapshot includes the corrected Windows/Linux installer definitions;
full installation packages need their external fonts/icon banks and, on
Windows, runtime binaries and an Inno Setup build. Existing 0.6.9 installer
binaries must not be relabeled as {version}.

If you make further source edits, rebuild the assets with
`python tools/build_release.py --output ../release-output` from the source
checkout before creating the release. Upload assets from that final source.

`MANIFEST.sha256` covers all other entries in this handoff ZIP.
""".encode("utf-8")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=ROOT.parent / "kairo-release-output")
    parser.add_argument("--base", default=BASE, help="Base commit for the reviewable Git patch")
    parser.add_argument("--allow-dirty", action="store_true", help="For local QA only; stage all new source files first")
    args = parser.parse_args()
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
    diff = git("diff", "--binary", "--full-index", "--no-ext-diff", "--find-renames", base, "--", ".")
    patch = make_patch(app, version, epoch)
    pc = dict(app)
    pc.update({
        "Update-KAIRO.ps1": read_file("installer/Update-KAIRO.ps1"),
        "Update-KAIRO.cmd": read_file("installer/Update-KAIRO.cmd"),
        "VERSION": read_file("VERSION"),
        "LICENSE": read_file("LICENSE"),
        "README-PC.md": pc_instructions(version),
        "CHANGES.md": read_file(f"docs/releases/{version}.md"),
        "DETAILS.md": read_file(f"docs/MAINTENANCE-{version}.md"),
    })
    pc["APP-MANIFEST.sha256"] = manifest(pc)
    pc_data = make_zip(pc, epoch)
    pc_name = f"KAIRO-{version}-PC-Update.zip"
    gh = {"source/" + name: data for name, data in source.items()}
    gh.update({
        "START-HERE.md": github_instructions(version, base, head),
        f"KAIRO-{version}-changes.patch": diff,
        "release-assets/KAIRO-Patch.tar.gz": patch,
        "release-assets/" + pc_name: pc_data,
        "RELEASE-NOTES.md": read_file(f"docs/releases/{version}.md"),
    })
    gh["MANIFEST.sha256"] = manifest(gh)
    artifacts = {
        pc_name: pc_data,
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
