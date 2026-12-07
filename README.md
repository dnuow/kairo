# KAIRO Media Player

A lightweight, keyboard and mouse-driven studio interface for **mpv** on Windows and Linux.

## Screenshots

| Matrix Launcher | Media Library |
| :---: | :---: |
| ![Matrix Launcher](docs/screenshots/home.png) | ![Media Library](docs/screenshots/library.png) |
| **Video Profiles** | **10-Band Equalizer** |
| ![Video Profiles](docs/screenshots/profiles.png) | ![10-Band Equalizer](docs/screenshots/equalizer.png) |
| **Settings** | |
| ![Settings](docs/screenshots/settings.png) | |

## Download & Install

### Windows
Download an installer from the [**Releases**](../../releases/latest) page and run it (no administrator rights required):

| Installer | Included |
| :--- | :--- |
| **`KAIRO-Setup.exe`** *(Full)* | KAIRO UI + 33 studio fonts + **mpv v0.42.0** + **FFmpeg** + **yt-dlp** + **Deno** |
| **`KAIRO-Setup-Lite.exe`** *(mpv only)* | KAIRO UI + 33 studio fonts + **mpv v0.42.0** (no FFmpeg, yt-dlp, or Deno) |
| **`KAIRO-Setup-UI-Only.exe`** *(UI only)* | KAIRO UI + shaders + icons + 33 studio fonts only (for existing `mpv` installs) |

- Automatically registers KAIRO for video & audio file associations (optional checkbox to open Windows Default Apps)
- Updating an existing installation preserves your library, watch history, favorites, bookmarks, cache, and custom `mpv.conf` / `input.conf`

### Linux
Download **`KAIRO-Linux.tar.gz`** from the [**Releases**](../../releases/latest) page, extract it, and run the installer:

```bash
tar -xzf KAIRO-Linux.tar.gz
cd KAIRO-Linux
./install.sh
```

- Installs KAIRO, icon banks, shaders, and all **33 studio typefaces** to `~/.config/mpv` and `~/.local/share/fonts/kairo`
- Registers a desktop launcher (`~/.local/share/applications/kairo.desktop`) with an option to set KAIRO as your default video player (`./install.sh --default-video` or interactive prompt)
- Supports safe in-place updates (preserves your library, history, preferences, and custom `mpv.conf` / `input.conf`)
- Requires system `mpv` (and optionally `ffmpeg`, `yt-dlp`, `zenity` or `kdialog` for file dialogs)

## Highlights

- **Matrix Launcher (`F2` / `Home`)** — 3×3 hardware tile menu with Recent Media deck and live progress bars
- **High-Scale Media Library (`Ctrl+L`)** — Pre-indexed for 10,000+ tracks/videos, album-first Music view (`Albums` / `Tracks` toggle), non-black multi-frame video previews, and inline `⋯` item action menus
- **Two-Pane File Browser** — Drives/mounts, user folders, pinned folders, clickable breadcrumbs, direct path entry, and sorting
- **Dedicated Music System (`Ctrl+M`)** — High-res album art, synchronized LRC / LRCLIB lyrics, interactive queue, and Spectrum / Waveform / Spectrogram visualizers
- **Responsive 10-Band Equalizer (`Ctrl+E`)** — Click-and-drag faders, mouse-wheel control, presets, and automatic anti-clipping headroom
- **Online Media (`Ctrl+U`)** — Stream URLs via `yt-dlp` + `Deno` with selectable quality caps
- **System Tray Integration (Windows)** — Optional minimize-to-tray / close-to-tray with zero UI rendering overhead while hidden
- **Automatic GitHub Updates** — Checks `dnuow/kairo` releases on startup with one-click in-app updating from `Settings → System`
- **Low Memory Footprint** — Position-independent ASS surface templates, native FFI integration, and automatic idle memory trimming

## Repository Structure

- `scripts/kairo.lua` — Main mpv script loader
- `kairo-modules/r6.5-system/` — Modular Lua UI, renderer, library indexer, media controls, and helper utilities
- `config/` — Default Windows (`mpv.conf`) and Linux (`mpv-linux.conf`) configs, `input.conf`, icons, and bundled GLSL shaders
- `installer/` — Windows Inno Setup script (`KairoSetup.iss`) and Linux installer/updater (`install-linux.sh`, `uninstall-linux.sh`)
