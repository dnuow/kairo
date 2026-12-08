# Preparing a KAIRO release

Build the application archives, full installers, and version tag from the same
reviewed source commit. Version 0.6.10 follows the shipped, balanced 0.6.9 source
at `a14c36de0d28055fe1d0705a040d41dcb1f45b71`; it does not replace the existing
0.6.9 tag.

## Application update archives

Use Python 3.12 or newer and Git. From a clean, committed checkout:

```bash
python tools/build_release.py --output ../release-output
python tools/verify_release.py ../release-output
```

The builder validates `VERSION`, the bootstrap version, the loader inventory,
lazy help tables, native helpers, and updater entry points. It produces:

| File | Use |
| --- | --- |
| `KAIRO-0.6.10-PC-Update.zip` | Manual update of an existing Windows installation |
| `KAIRO-Patch.tar.gz` | In-app application update for 0.6.9 and newer clients |
| `KAIRO-0.6.10-GitHub-Update.zip` | Source snapshot, reviewable binary Git patch, release notes, and the two update assets |
| `SHA256SUMS` | SHA-256 hashes of the archives |
| `build-record.json` | Source revision, base revision, sizes, and hashes |

The source revision supplies the archive timestamp. Set `SOURCE_DATE_EPOCH`
explicitly if a release process needs a fixed timestamp. `--allow-dirty` is for
local QA packages; final release assets should come from a clean commit.

### Compatibility with 0.6.9

The canonical source and installed directory is `kairo-modules/system`.
However, the 0.6.9 updater validates and moves only
`kairo-modules/r6.5-system`. Its staging cleanup would discard a sibling
`system` directory.

The patch builder therefore writes the new module tree into one legacy-named
transport container and adds `.kairo-system-bridge`, containing the new version.
The new loader recognizes that explicit marker, validates the module inventory,
and migrates the container to `system` before loading KAIRO. New updater helpers
can install the marked container directly at the canonical path.

Do not remove the marker or rename the transport path by hand. Do not copy
the loader alone into an old installation. An unmarked old module tree is not
treated as a valid new payload. The first download still runs the old 0.6.9
updater's code; the new helper's staging and rollback behavior cannot protect
steps performed by that older updater before the new loader starts.

The verification command checks every manifest, matches the PC and in-app
payloads to the source snapshot, and applies the binary Git patch to an isolated
copy of its base revision. It confirms the result matches the source snapshot
and that the old module directory has been removed.

## Complete installation packages

The two update ZIPs and in-app patch update application code. They do not
contain mpv, FFmpeg, yt-dlp, Deno, fonts, or the large icon banks. Keep these
external release inputs separate from personal mpv configuration and media.

Prepare a clean staging directory containing only the redistributable files
used by the chosen installer. Reuse the licensed asset bundle from the previous
release if it has not changed. Never package a live user's preferences, history,
saved credentials, library database, media files, or transient caches.

### Windows

`installer/KairoSetup.cs` and `installer/UninstallKairo.cs` are historical
installer sources retained for reference. They are not the supported build
path for this release.

`installer/KairoSetup.iss` accepts `StageDir` and `Variant` (`full`, `lite`, or
`ui`). The stage has this layout:

| Stage path | Contents |
| --- | --- |
| `VERSION` | Release version from the source root; read by Inno Setup |
| `bin/` | Runtime executables and their dependencies; omitted for UI Only |
| `config/scripts/kairo.lua` | Loader from this source commit |
| `config/kairo-modules/system/` | Application modules from this source commit |
| `config/kairo-modules/` | Unchanged icon and sound asset banks at their existing paths |
| `config/kairo-shaders/` | Shaders and their licenses from `config/kairo-shaders/` |
| `config/fonts/` | The font bundle and its licenses |
| `config/mpv.conf`, `config/input.conf` | Distributed defaults from `config/` |
| `config/kairo.ico`, `kairo.png`, `kairo.svg` | Application icons from `config/` |

Build on Windows with Inno Setup, using the full path to its `ISCC.exe` if it
is not on PATH:

```powershell
ISCC.exe /DStageDir="C:\KAIRO-stage-full" /DVariant=full /O"C:\KAIRO-release" installer\KairoSetup.iss
ISCC.exe /DStageDir="C:\KAIRO-stage-lite" /DVariant=lite /O"C:\KAIRO-release" installer\KairoSetup.iss
ISCC.exe /DStageDir="C:\KAIRO-stage-ui" /DVariant=ui /O"C:\KAIRO-release" installer\KairoSetup.iss
```

Use separate stages for the three runtime selections. Do not relabel a previous
release's EXE: it must be rebuilt with the current application files and version.
Check a fresh install and an update with existing custom configuration on a
Windows PC. Verify local media, tray labels, restart after update, and the
Discord artwork controls there before treating those native paths as verified.

### Linux

Build `KAIRO-Linux.tar.gz` with a single top-level `KAIRO-Linux/` directory.
Copy `installer/install-linux.sh` there as `install.sh` and
`installer/uninstall-linux.sh` as `uninstall.sh`. Include `VERSION`, `LICENSE`,
`scripts/`, the canonical `kairo-modules/system/` tree and unchanged asset banks,
`config/`, and the font bundle in `fonts/`. Preserve executable permissions for
the shell entry points. A standard Linux package uses the system mpv rather
than bundling a Windows runtime. The application-update helper requires Bash 4
or newer, GNU tar/coreutils, and find; its optional closed-player check uses
pgrep. It does not add a Python dependency to the installed player.

Test in an isolated XDG configuration and data directory, both fresh and with
existing KAIRO data. Confirm that `kairo-runtime.json` reports 0.6.10, the loader
uses `system`, and existing `mpv.conf` and `input.conf` content is preserved.

## Focused verification

Run the portable Lua suites from the repository root:

```bash
lua tests/test_locales.lua
lua tests/test_playlists.lua
lua tests/test_tray.lua
lua tests/test_updater.lua
lua tests/test_discord_artwork.lua
lua tests/test_settings_footer.lua
lua tests/test_timeline_preview.lua
```

The migration suite runs real temporary-directory installs, old-client bridge
transitions, and injected move failures. On Linux, point `LUA` at Lua 5.4 and
`PWSH` at an available PowerShell executable to include its tests:

```bash
LUA=lua5.4 PWSH=pwsh python tests/test_migration.py -v
```

Read the skipped-test output when a runtime is unavailable. The PowerShell
source targets Windows PowerShell 5.1; exercising it under PowerShell on Linux
does not replace checking Windows filesystem behavior or the native tray.
Likewise, mocked Discord upload callbacks verify the code contract, not
reachability of Litterbox or rendering inside an actual Discord session.

## Version tag and publication

After the reviewed branch is merged, fetch the final source and verify it:

```bash
git switch main
git pull --ff-only origin main
git status --short
cat VERSION
git log -1 --oneline
```

Build release assets from that commit. When satisfied, create the new tag:

```bash
git tag -a v0.6.10 -m "KAIRO 0.6.10"
git push origin main
git push origin v0.6.10
```

Create the release for `v0.6.10`, use `docs/releases/0.6.10.md` as the notes, and
attach the newly built assets and their checksums. Keep `KAIRO-Patch.tar.gz`
under that exact filename for the in-app updater. If publishing only the
maintenance patch and PC update, state that they require an existing KAIRO
installation and direct fresh installations to the most recent complete
installer release. Never present an older installer as a new build.

After publishing, compare the tag's source revision with `build-record.json`
and download the public patch once to verify its SHA-256 against the local
release artifact.
