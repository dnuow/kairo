# KAIRO Media Player (`R6.5 Studio`)

A lightweight, keyboard- and mouse-driven studio interface for **mpv** on Windows, inspired by early-2000s Japanese AV and mobile hardware.

## Download & Install (Windows)

Download **`KAIRO-Setup.exe`** from the [**Releases**](../../releases/latest) page and run it.

- **All-in-one installer & in-place updater** (no administrator rights required)
- Bundles **mpv v0.42.0**, **yt-dlp**, **Deno**, and all **33 KAIRO studio typefaces** (`Zen Kaku Gothic New`, `M PLUS 1p`, `D-DIN`, `IBM Plex Sans`)
- Automatically adds `mpv`, `yt-dlp`, and `Deno` to your User `PATH`
- Updating an existing installation preserves your library, watch history, favorites, bookmarks, cache, and custom `mpv.conf` / `input.conf`

## Highlights

- **Matrix Launcher (`F2` / `Home`)** — 3×3 hardware tile menu with Recent Media deck and live progress bars
- **High-Scale Media Library (`Ctrl+L`)** — Pre-indexed for 10,000+ tracks/videos, album-first Music view (`Albums` / `Tracks` toggle), non-black multi-frame video previews, and inline `⋯` item action menus
- **Two-Pane File Browser** — Drives, Windows user folders, pinned folders, clickable breadcrumbs, direct path entry, and sorting
- **Dedicated Music System (`Ctrl+M`)** — High-res album art, synchronized LRC / LRCLIB lyrics, interactive queue, and Spectrum / Waveform / Spectrogram visualizers
- **Responsive 10-Band Equalizer (`Ctrl+E`)** — Click-and-drag faders, mouse-wheel control, presets, and automatic anti-clipping headroom
- **Online Media (`Ctrl+U`)** — Stream URLs via bundled `yt-dlp` + `Deno` with selectable quality caps
- **System Tray Integration** — Optional minimize-to-tray / close-to-tray with zero UI rendering overhead while hidden
- **Low Memory Footprint** — Position-independent ASS surface templates, Win32 FFI font/sound/IPC/drive integration, D3D11 `gpu-next` backend, and automatic idle memory trimming (~140–220 MiB active)

## Repository Structure

- `scripts/kairo.lua` — Main mpv script loader
- `kairo-modules/r6.5-system/` — Modular Lua UI, renderer, library indexer, media controls, and native Windows tray/sound helpers (`assets/tray.c`, `assets/sound.c`)
- `config/` — Default `mpv.conf`, `input.conf`, icons, and bundled GLSL shaders
- `installer/` — Inno Setup installer & updater script (`KairoSetup.iss`)