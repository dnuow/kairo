# KAIRO Media Player

A keyboard and mouse interface for [mpv](https://mpv.io/) on Windows and Linux, with a media library, dedicated music player, video profiles, and five interface language modes.

## Playback

![KAIRO playing Tsukihi Phoenix, Part 4, with both playback bars visible](docs/screenshots/playback.png)

KAIRO’s title bar, timeline, and transport controls during video playback. [Screenshot credits](docs/screenshots/README.md).

## Explore the interface

| Matrix launcher | Media library |
| :---: | :---: |
| ![KAIRO Matrix launcher](docs/screenshots/home.png) | ![KAIRO media library](docs/screenshots/library.png) |
| **Video profiles** | **10-band equalizer** |
| ![KAIRO video profiles](docs/screenshots/profiles.png) | ![KAIRO 10-band equalizer](docs/screenshots/equalizer.png) |
| **Settings** | **Online Media** |
| ![KAIRO settings](docs/screenshots/settings.png) | ![KAIRO Online Media](docs/screenshots/online-media.png) |
| **Music System** | **File browser** |
| ![KAIRO Music System with album artwork, queue, lyrics, and waveform](docs/screenshots/music.png) | ![KAIRO file browser](docs/screenshots/file-browser.png) |

## Download and install

Choose a package from [Releases](https://github.com/dnuow/kairo/releases). GitHub's automatically generated source archives contain the application source; a complete installation also needs the fonts and icon banks supplied in the release packages.

### Windows

Run the installer for the components you need. Installation is per user and does not require administrator rights.

| Package | Included |
| :--- | :--- |
| `KAIRO-Setup.exe` | KAIRO, mpv, FFmpeg, yt-dlp, Deno, shaders, icon banks, and fonts |
| `KAIRO-Setup-Lite.exe` | KAIRO, mpv, shaders, icon banks, and fonts |
| `KAIRO-Setup-UI-Only.exe` | KAIRO, shaders, icon banks, and fonts for an existing mpv installation |

The font bundle contains 33 font files across four families: M PLUS 1p, Zen Kaku Gothic New, D-DIN, and IBM Plex Sans. The full installer includes the tools used by online playback and media-processing features; Lite and UI Only users can supply those tools separately.

Existing `mpv.conf` and `input.conf` files are preserved by default. Keep the configuration-preservation option selected when updating. The installer can register KAIRO with Windows and open Default Apps so you can choose your file associations.

### Linux

Install mpv with your distribution's package manager, download `KAIRO-Linux.tar.gz`, and run:

```bash
tar -xzf KAIRO-Linux.tar.gz
cd KAIRO-Linux
./install.sh
```

The installer uses `${XDG_CONFIG_HOME:-~/.config}/mpv` for KAIRO and `${XDG_DATA_HOME:-~/.local/share}/fonts/kairo` for its font bundle. It adds a desktop launcher and preserves existing playback configuration, preferences, library records, and history. To register default media associations, use `./install.sh --default-video`, `--default-audio`, or `--default-media`.

FFmpeg and ffprobe support media inspection, previews, and processing. Online playback uses yt-dlp, with Deno required by sites that need a JavaScript runtime. File dialogs use zenity or kdialog. Availability of these optional tools determines which integrations can run.

## Updating from 0.6.9

Version 0.6.10 moves the application modules from `kairo-modules/r6.5-system/` to `kairo-modules/system/`. The loader, lazy help data, native helpers, installers, and update paths use the new directory. Fonts, icon banks, media files, and user data keep their existing locations.

For an installed copy, use the in-app update controls in **Settings > System**, or the **PC update ZIP** and its included instructions. The PC updater changes the KAIRO application files, keeps a backup of the replaced code, and leaves your configuration and media data in place. Close mpv before applying the manual update.

The release patch includes a marked compatibility container for 0.6.9's updater. On first start, the new loader validates and moves that container to `system`. The old directory name in that transport package is intentional; the installed application uses `system`. A manually copied source tree does not migrate an old installation by itself.

## Features

| Area | Controls and behavior |
| :--- | :--- |
| Matrix launcher | `F2` / `Home`; launch library, music, settings, and other screens from a tile menu |
| Media library | `Ctrl+L`; indexed browsing, albums and tracks, favorites, folders, previews, and search |
| Global search | `Ctrl+K`; search media, bookmarks, favorites, history, the queue, and settings |
| Music player | `Ctrl+M`; album art, lyrics, queue controls, and audio visualizers |
| Queue and playlists | `Ctrl+P`; current queue, saved playlists, and portable M3U8 export |
| Equalizer | `Ctrl+E`; ten bands, draggable faders, presets, and automatic headroom |
| Video profiles | `Ctrl+Shift+P`; processing profiles and comparison with the original image using `Ctrl+B` |
| Online media | `Ctrl+U`; open URLs with yt-dlp and choose a quality limit |
| Subtitles and audio | `Ctrl+J` / `Ctrl+A`; select tracks and configure playback |
| Settings and help | `Ctrl+,`; searchable settings, localized explanations, and shortcut help |
| Windows tray | Optional minimize-to-tray and close-to-tray, with localized restore, playback, and exit actions |

### Languages

Choose **English only**, **Japanese only**, **EN / JP**, **JP / EN**, or **Português** in the interface-language setting. Bilingual labels follow the selected order. Interface language does not translate media filenames, metadata, subtitles, or external service responses.

The 0.6.9 translation fixes are retained, including action-based Japanese shortcut help, Portuguese help text, saved-playlist labels, and Windows path handling for portable playlists. Version 0.6.10 extends language selection to the native Windows tray menu.

### Discord artwork

On Windows, **Settings > Integrations** has separate controls for **Upload local music covers**, **Upload local video thumbnails**, and **Discord public artwork** (online image lookups). Both local-upload settings default to **Follow RPC**: they work when Discord RPC and the corresponding music or video activity are enabled. Each has an **Off** choice for keeping text activity without that type of local upload. RPC itself still defaults off.

Music uses the same album-cover image KAIRO displays; videos use a video thumbnail. These are encoded as small JPEG images and uploaded through the existing Litterbox service with a requested 24-hour lifetime. The media file itself is not uploaded. Identical artwork across tracks reuses its uploaded URL within the current player session, without confusing different covers that share an album name. While a local image is being prepared, KAIRO keeps its neutral icon instead of briefly substituting a different catalog cover.

**Discord artwork status** reports preparation, encoding, upload, readiness, or failure. Disabling RPC or local uploads cancels pending work; it does not revoke an image already hosted by Litterbox. FFmpeg must be available through KAIRO's runtime configuration or PATH. The visible music and video policies supersede the older boolean preferences; explicit **Off** choices persist and are retained when importing preferences.

### Timeline previews

Local-video previews retain the existing single background, keyframe-only FFmpeg pass and temporary sheet. Hovering reads prepared frames directly, and the sheet is deleted when the video ends. Full includes FFmpeg; Lite and UI Only need it configured in KAIRO's runtime file or available on PATH for this feature. Music and library thumbnails retain their separate bundled-mpv fallback.

This update preserves the final keyframe at EOF, prevents duplicate starts, and stops substituting an unrelated image when a frame is unavailable. Turning Timeline previews or Thumbnails off now cancels the pass immediately. Prepared frames display immediately; unprepared positions show Loading, and missing or failed output shows No preview.

Preview generation now uses the original unrestricted input scan and two decoder threads, with no artificial read-rate or media-time cap. Existing frame selection, cancellation, bounded output and cleanup fixes remain. Cached previews are immediate. The earlier local buffering may return; no native Windows performance test was performed. The preview interval controls sample spacing.

### Performance

KAIRO uses mpv's ASS/OSD rendering and bounded text-measurement caches. This maintenance release retains the rendering and dropdown-cache behavior of the balanced 0.6.9 build. The folder migration runs once; tray labels are prepared when a tray session starts. There are no new recurring timers or background services in this update.

Playback cost depends on the file, mpv configuration, hardware decoding, shaders, previews, and visualizers you enable. Timeline-sheet generation still reads through the video, so its unrestricted background scan can compete with playback; this update does not enlarge the user's playback buffers. With Discord artwork uploads enabled, a new thumbnail can require extraction and a small JPEG encode. Image identity is checked during that same encode; matching artwork reuses its URL and avoids another upload. Repository screenshots are documentation assets and are not loaded by the player.

## Source and release packaging

| Path | Purpose |
| :--- | :--- |
| `scripts/kairo.lua` | mpv entry point and compatibility migration |
| `kairo-modules/system/` | Lua interface, renderer, library, media controls, and native helpers |
| `config/` | Default configurations, application icons, and GLSL shaders |
| `installer/` | Windows setup, Linux installation, and manual application-update helpers |
| `tools/` | Reproducible helper build and release-packaging tools |
| `tests/` | Focused locale, tray, and update regression checks |
| `docs/screenshots/` | Genuine application captures and their attribution |
| `VERSION` | Release version |

See [release notes](docs/releases/0.6.10.md) and [release packaging](docs/RELEASING.md) for source, patch, installer, and tag instructions. Release assets and their version tag should be built from the same commit.

## License

KAIRO is distributed under the [repository license](LICENSE). Bundled fonts, shaders, helper runtimes, and screenshot media retain their respective licenses and credits.
