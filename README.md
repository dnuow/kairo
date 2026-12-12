# KAIRO Media Player

A keyboard and mouse interface for [mpv](https://mpv.io/) on Windows and Linux, with a media library, dedicated music player, video profiles, and five interface language modes.

Play local and web media, send original files with Media Sharing, share music with Jams and video with Watch Together, keep a listening history on Last.fm, and show what you're playing with Discord Rich Presence.

## [What's new in 0.6.19](https://github.com/dnuow/kairo/releases/tag/v0.6.19)

| Windows menus in Rosewood | Appearance and live preview |
| :---: | :---: |
| ![Rosewood home screen with accent-colored sliders on the Settings icon](docs/screenshots/rosewood-home.png) | ![Rosewood palette, Metallic surfaces and a live Music tile preview](docs/screenshots/rosewood-appearance.png) |

- **Windows rendering.** Turn on **Settings → Interface → Menu hardware acceleration** to draw menus, text, artwork and transitions on the GPU. Turn it off to return to software menus without restarting. Large album grids now load missing covers in the background on the accelerated path.
- **Colors.** Choose **Settings → Appearance → Color theme → Random** to generate a palette. The active colors appear in the preview. Open **Color presets** to save a combination you like. **Shuffle presets** picks an existing theme instead.
- **Shared rooms.** Move between a music Jam and Watch Together without sending another invite. Hosts can let guests add YouTube links and local videos to the queue.

[Download and install](#download-and-install) or open **Settings → System → Sync from GitHub** in KAIRO.

## Playback

![KAIRO playing Tsukihi Phoenix, Part 4, with Watch Together in the top playback bar](docs/screenshots/playback.png)

*Nisemonogatari*, Tsukihi Phoenix, Part 4. The Obsidian playback bar shows elapsed and remaining time.

## Explore the interface

| Matrix over video | Media library |
| :---: | :---: |
| ![Indigo Matrix over Karen Bee, Part 1 with English and Japanese controls and three recent episodes](docs/screenshots/home.png) | ![Nisemonogatari episodes in the Library, sorted by episode with video previews](docs/screenshots/library.png) |
| **Video profiles** | **10-band equalizer** |
| ![KAIRO video profiles](docs/screenshots/profiles.png) | ![KAIRO 10-band equalizer](docs/screenshots/equalizer.png) |
| **Settings** | **Online Media** |
| ![Library settings with the server layout and download folder](docs/screenshots/settings.png) | ![Bad Apple!! with its video thumbnail in Recent Streams](docs/screenshots/online-media.png) |
| **Media servers in Library** | **Browsing a server** |
| ![Multiple saved media servers in the Library sidebar](docs/screenshots/media-servers.png) | ![Nisemonogatari on a WebDAV server with Add server to Library](docs/screenshots/server-library.png) |
| **Music System** | **File browser** |
| ![Fishmans’ ナイトクルージング in the bilingual Teal Music System, with lyrics, cover art, and queue](docs/screenshots/music.png) | ![KAIRO file browser](docs/screenshots/file-browser.png) |
| **Music Jams** | **Watch Together** |
| ![Start or join a music Jam](docs/screenshots/jams-lobby.png) | ![Start watching the current video or join a Watch Together room](docs/screenshots/watch-together.png) |
| **Appearance preview** | **Queue URLs** |
| ![Appearance settings with the Pearl theme and Music icon preview](docs/screenshots/appearance-preview.png) | ![Add files and Add URL actions in Queue](docs/screenshots/queue-add-url.png) |
| **Global Search** | **Album tracks** |
| ![Live search results for preview settings](docs/screenshots/search.png) | ![Luv(sic) Hexalogy with album art, disc heading and numbered tracks](docs/screenshots/album.png) |

### Matrix and menu behavior

Under **Settings → Interface → App presentation**, choose **Hanging panel** to see the video around menus or **Full window** to fill the player window. The setting applies wherever you open a menu. Dialogs stay centered, and Music and the playback controls use their own layouts.

![Full-window Matrix in Marine with bilingual tiles and recent media](docs/screenshots/matrix-full.png)

**Pause video in menus** starts off. Turn it on to pause a playing video while browsing. When you leave the last menu, the video resumes if you have kept it paused and stayed on the same file. Music keeps playing. **Exit to desktop** saves the playback position and quits the player.

## Download and install

Choose a package from [Releases](https://github.com/dnuow/kairo/releases). GitHub's automatically generated source archives contain the application source; a complete installation also needs the fonts and icon banks supplied in the release packages.

KAIRO installs verified updates automatically when playback is idle, the queue is empty, and no Jam session is active. Change this under **Settings → System → Install updates when idle**.

### Windows

Run the installer for the components you need. Installation is per user and does not require administrator rights.

| Package | Included |
| :--- | :--- |
| [`KAIRO-Setup.exe`](https://github.com/dnuow/kairo/releases/latest/download/KAIRO-Setup.exe) | KAIRO, mpv, FFmpeg, yt-dlp, Deno, shaders, icon banks, and fonts |
| [`KAIRO-Setup-Lite.exe`](https://github.com/dnuow/kairo/releases/latest/download/KAIRO-Setup-Lite.exe) | KAIRO, mpv, shaders, icon banks, and fonts |
| [`KAIRO-Setup-UI-Only.exe`](https://github.com/dnuow/kairo/releases/latest/download/KAIRO-Setup-UI-Only.exe) | KAIRO, shaders, icon banks, and fonts for an existing mpv installation |

The font bundle contains 33 font files across four families: M PLUS 1p, Zen Kaku Gothic New, D-DIN, and IBM Plex Sans. The full installer includes the tools used by online playback and media-processing features; Lite and UI Only users can supply those tools separately.

Existing `mpv.conf` and `input.conf` files are preserved by default. Keep the configuration-preservation option selected when updating. The installer can register KAIRO with Windows and open Default Apps so you can choose your file associations.

### Linux

The bundled helper targets glibc-based Linux on x86-64. Install mpv with your distribution's package manager, download [`KAIRO-Linux.tar.gz`](https://github.com/dnuow/kairo/releases/latest/download/KAIRO-Linux.tar.gz), and run:

```bash
tar -xzf KAIRO-Linux.tar.gz
cd KAIRO-Linux
./install.sh
```

The installer uses `${XDG_CONFIG_HOME:-~/.config}/mpv` for KAIRO and `${XDG_DATA_HOME:-~/.local/share}/fonts/kairo` for its font bundle. It adds a desktop launcher and preserves existing playback configuration, preferences, library records, and history. To register default media associations, use `./install.sh --default-video`, `--default-audio`, or `--default-media`.

FFmpeg and ffprobe support media inspection, previews, and processing. Online playback uses yt-dlp, with Deno required by sites that need a JavaScript runtime. File dialogs use zenity or kdialog. Availability of these optional tools determines which integrations can run.

## Update an existing installation

On **0.6.10 or later**, open **Settings → System** and select **Sync from GitHub** (shown as **Sync now**). If playback or a queue is active, choose **Sync and restart**. KAIRO downloads the latest published application patch and restarts. Choose **Restore queue** afterward to recover the saved order, current item, and position. If you were a Watch Together guest, this restores your queue from before joining, paused; the room itself is not resumed. **KAIRO version** in the same menu shows the package version and source revision. Sync keeps your installed player and external tools. On **0.6.9**, use the update check in the same menu. The update migrates the application modules to the system directory on the next start.

To update with KAIRO closed, run the Windows installer with **Keep existing mpv.conf and input.conf** selected, or rerun the Linux installer. Both retain your library and personal data.

## Features

| Area | Controls and behavior |
| :--- | :--- |
| Matrix launcher | `Home` opens Matrix. `F2` toggles Matrix during playback and opens item actions in Library. |
| Media library | `Ctrl+L`; indexed browsing, albums and tracks, favorites, folders, previews, and search |
| Global search | `Ctrl+K`; search media, bookmarks, favorites, history, the queue, and settings |
| Music player | `Ctrl+M`; album art, lyrics, queue controls, and audio visualizers |
| Jams | Share music using a short invite. Temporary track copies help guests play through connection hiccups. The host can give guests playback and queue controls. |
| Watch Together | Share a local video or supported web video already playing in the host's player. Start and join video rooms from a dedicated lobby. |
| Last.fm | Scrobble music and queue eligible listens while offline. |
| Discord on Windows | Show music and video activity with customizable details and artwork. |
| Queue and playlists | `Ctrl+P` opens the queue. **Add files** and **Add URL** append media without replacing the current track. Use `Tab` and `Shift+Tab` to reach actions in Queue, Saved Playlists, and Bookmarks. Saved playlists support portable M3U8 export. |
| Auto DJ | Turn it on in the Music queue or **Settings → Music** to keep playing from the current media server or your local Library when the queue runs out. |
| Equalizer | `Ctrl+E`; ten bands, draggable faders, presets, and automatic headroom |
| Video profiles | `Ctrl+Shift+P`; processing profiles and comparison with the original image using `Ctrl+B` |
| Web audio and video | `Ctrl+U`; play or queue URLs, choose a quality limit, and revisit recent streams. |
| Media servers | Save multiple servers in the Library. Browse Subsonic/OpenSubsonic, Jellyfin, Emby, WebDAV, UPnP/DLNA, and HTTP playlists. |
| Subtitles and audio | `Ctrl+J` / `Ctrl+A`; select tracks and configure playback |
| Settings and help | `Ctrl+,`; searchable settings, localized explanations, and shortcut help |
| Windows tray | Optional minimize-to-tray and close-to-tray, with localized restore, playback, and exit actions |

### Languages

Choose **English only**, **Japanese only**, **EN / JP**, **JP / EN**, or **Português** in the interface-language setting. Bilingual labels follow the selected order. Interface language does not translate media filenames, metadata, subtitles, or external service responses.

The Windows tray menu follows the player’s language setting.

### Media Sharing

Open **Media Sharing** in the main menu. Choose **Send media** or **Send folder**, review the files and select **Start sharing**. Send the invite privately. Anyone with it can preview and save the selected files while the share is open.

| Send or receive · Dusk | Review original files · Sea Glass |
| :---: | :---: |
| ![Media Sharing with Send media, Receive media and folder controls](docs/screenshots/sharing.png) | ![Eight original Fishmans FLAC tracks with covers and individual selection controls](docs/screenshots/share-review.png) |

Choose **Receive media**, paste the invite and check **Save to** before downloading. Save individual files or accept the whole selection. In **Settings**, you can change the folder, limit bandwidth and add completed downloads to the Library automatically.

**Transfers** lets you pause and resume while connected. Keep both players open until the transfer finishes. Active standalone downloads retry for up to 90 seconds after losing contact. After a longer interruption, rejoin and choose **Resume** in the same folder. KAIRO checks saved blocks against the sender before continuing. Room transfers and temporary playback remain session-only. Only accept files from people you trust.

### Jams and Watch Together

Open **Music player → Jams → Start Jam**, then share the invite privately. Friends choose **Join Jam** in the music lobby. Turn on **Interactive** to let guests control playback, share tracks and move or remove any available song, including the current one. **Add track** opens the regular Library. Select a local song to play it for everyone after transfer, or choose **Add to queue** to keep listening to the current track. **Back to Jam** returns to Music. Guests use the full Music layout with shared artwork, track details, queue, lyrics pane, and transport bar. With Interactive off, playback and queue changes are disabled while personal volume remains available. Lyrics use the guest’s enabled lyrics lookup.

For video, choose **Watch Together** in the top playback bar, then **Start watching** in its own lobby. Friends choose **Online media → Watch Together → Join room**. Guests watch in the main KAIRO window with the normal playback bar, source timeline, fullscreen, keyboard controls, and audio/subtitle menus. **Room** opens invitations, connection status, and quality.

Hosts can choose **Watch Together** in a Jam or **Switch to Jam** in a video room. In Watch Together, turn on **Guest videos** to let friends contribute YouTube links or share local videos. Keep the sender connected while sharing a local file. Everyone should update to 0.6.19 before switching modes.

Play/pause, seeking, speed, previous/next, audio, and both subtitle tracks follow the room. The host controls playback for the room. Volume, mute, fullscreen, and processing stay personal. A brief readiness wait and bounded clock correction help keep seekable video aligned. Leaving restores the guest's previous local queue and position paused.

Watch Together can render the primary embedded ASS subtitle with the host’s fonts on local MKV streams. Enable **Render embedded ASS on host** if you need matching sign typography. Guests cannot hide that layer. Guest rendering remains the default.

**Auto** quality starts with up to 1080p at the source frame rate, CRF 18, a 48 Mbps video ceiling, and 192 kbps AAC. It adapts to sustained encoding or delivery trouble and recovers gradually. Fixed High, Balanced, Low, and Economy options are also available. Live rooms return to the live edge when resumed.

Hosts can allow downloads separately from interactive playback. Choose **Share originals** in a Jam to offer a track or album. In Watch Together, open **Playback source** to share a local video. Guests can keep streaming, start original-quality playback as the file downloads, or download it first.

| Hosting a Jam | Hosting Watch Together |
| :---: | :---: |
| ![Fishmans playing in a Jam with one connected guest and Interactive enabled](docs/screenshots/jams.png) | ![Watch Together host with Playback source and High streaming quality](docs/screenshots/watch-room.png) |

| Listening as a guest | Watching as a guest |
| :---: | :---: |
| ![Fishmans in a Music Jam with synchronized lyrics and controls to reorder or remove tracks](docs/screenshots/music-jam-guest.png) | ![Karen Bee, Part 1 in the Watch Together guest player at 03:31](docs/screenshots/watch-guest.png) |

Jams uses Iroh for direct connections and can use its shared public relays when needed. The relays are rate-limited and availability can vary. Hosting requires FFmpeg. [Read the Jams guide](docs/jams.md).

### Last.fm

Open **Settings → Integrations → Last.fm account** and approve the connection in your browser. KAIRO reports what you're listening to and scrobbles eligible tracks. It keeps a local queue when it can't reach Last.fm and retries later. Use **Last.fm status** to check the connection and pending submissions.

### Discord Rich Presence

Enable **Settings → Integrations → Discord Rich Presence** on Windows to show music or video activity in Discord. You can customize the displayed details and choose which artwork to share.

On Windows, **Settings > Integrations** has separate controls for **Upload local music covers**, **Upload local video thumbnails**, and **Discord public artwork** (online image lookups). Both local-upload settings default to **Follow RPC**: they work when Discord RPC and the corresponding music or video activity are enabled. Each has an **Off** choice for keeping text activity without that type of local upload. RPC itself still defaults off.

**Discord fallback uploads to tmpfiles.org** is off by default. If enabled and Litterbox fails, KAIRO can send a resized JPEG to a second public service for up to 24 hours. Existing music and video upload controls still apply.

Music uses the cover KAIRO displays, including media server artwork and shared Jam covers for guests. Music Jams can share a resized server cover. Last.fm can use the server’s artist, title and duration when stream tags are incomplete. Videos use a video thumbnail. These are encoded as small JPEG images and uploaded through the existing Litterbox service with a requested 24-hour lifetime. The media file itself is not uploaded. Identical artwork across tracks reuses its uploaded URL within the current player session, without confusing different covers that share an album name. While a local image is being prepared, KAIRO keeps its neutral icon instead of briefly substituting a different catalog cover.

**Discord artwork status** reports preparation, encoding, upload, readiness, or failure. Disabling RPC or local uploads cancels pending work; it does not revoke an image already hosted by Litterbox. FFmpeg must be available through KAIRO's runtime configuration or PATH. The visible music and video policies supersede the older boolean preferences; explicit **Off** choices persist and are retained when importing preferences.

### Timeline previews

KAIRO uses FFmpeg to prepare video frames in the background. The preview interval sets their spacing. Hover over the timeline to see a preview. If the background pass has not reached that point yet, KAIRO seeks directly to it. Supported seekable web videos generate previews only when you hover. Authenticated server previews reuse the current playback proxy. Protected web previews use a temporary session with scoped headers and cookies, which ends when the preview or media closes. Temporary frames are removed when playback ends. Full includes FFmpeg. For Lite and UI Only, configure FFmpeg in the runtime file or add it to PATH.

### Web audio and video

Open **Online Media** and paste a direct stream URL or a link from a supported service such as YouTube, Twitch, SoundCloud, or Bandcamp. Play it right away or add it to the queue next to your local media. Recent Streams gives you a quick way back, and supported streams can show titles and artwork in Favorites and Bookmarks.

### Media servers

Open **Library → Media servers → Add server**. Each saved server appears in the Library's Media servers section. Open a server to browse cover cards, or choose **List** for rows. Use the item menu to queue a title or add it to your regular Library. Added items play from the server. The shortcut in Online Media opens the same Library section.

Choose **Add server to Library** at the server root or **Add folder to Library** inside a folder to index playable links and metadata. The server still hosts the files. For a local copy, open a track or video's **⋯** menu and choose **Download**. Set the destination in **Settings → Library → Server download location**.

Choose a protocol, add the server address, and use **Sign in** for credentials or an API key. **Advanced** supports custom request headers and a media URL override for tunneled UPnP servers. **Discover** finds UPnP/DLNA media servers on the local network.

Subsonic/OpenSubsonic covers Navidrome, Airsonic, Gonic, and compatible music servers. Jellyfin and Emby expose music and video libraries. WebDAV covers network folders from services such as Nextcloud, ownCloud, rclone, and NAS servers. UPnP/DLNA covers foobar2000's media-server component and other ContentDirectory servers. Direct HTTP/HTTPS media, HLS, and M3U/PLS playlists are also supported.

Browse or search, then play an item or add it to the regular queue. Returning to Library restores the server folder, query, selection, and scroll position. Failed requests keep the browsed items available for Retry. Server media keeps its original quality. Connections and browsing are on demand, with no new resident service or whole-library scan. Saved playlists and history retain a stable item reference instead of connection credentials. [Read the media-server guide](docs/media-servers.md).

### Soulseek

Open **Matrix → Online Media → Soulseek → Sign in** and enter your username and password inside KAIRO. If you are new to Soulseek, choose a username and password. KAIRO downloads and verifies slskd on first use and reconnects when you reopen Soulseek. Windows protects your sign-in with your Windows account. Linux uses the desktop keyring when available and offers private, user-only storage otherwise. Linux needs Python 3.9+, curl, and the distribution’s ICU runtime. Folder pickers and the Linux storage confirmation use Zenity or KDialog.

When a Library music search has no matches, choose **Find on Soulseek** to reuse the query. **Back** returns to the same Library search.

**Connection** shows the signed-in account. Choose **Sign out** to remove a login saved by KAIRO. Sign out after active transfers finish. Your downloads, download location, and shared folders are kept.

Use **Search** to look up an artist or album and filter by format or free upload slot. Open a result to browse the peer’s folder and download individual tracks or the whole folder’s audio. Open a batch in **Downloads** for per-track progress and choose **Add ready tracks** to index completed files in place, even while others are still transferring. Transfers can continue after the player closes. Use **Pause batch** or **Resume batch** from the album footer, **Actions** for an individual track, and **Manage transfers** for batch cancellation, retry, and opening the album folder. Resuming requeues the track with its peer and reuses the partial file when slskd is set to resume partial downloads.

For a connection set up by KAIRO, use **Connection → Change folder…** to choose where future downloads go once current downloads finish. New album folders go directly inside that location. Use **Choose share…** to offer a folder and its subfolders to Soulseek peers. **Rescan** picks up changes, and **Stop sharing** removes the KAIRO-managed share while keeping its files on disk.

To use an existing [slskd 0.26.2 or newer](https://github.com/slskd/slskd/releases), [create an API key](https://github.com/slskd/slskd/blob/master/docs/config.md#api-keys) with permission to search and queue downloads. In your KAIRO mpv configuration directory, create `kairo-soulseek.json` with the local slskd HTTP port and its completed-download directory. Use forward slashes in Windows paths.

```json
{
  "port": 5030,
  "download_dir": "D:/Soulseek/downloads"
}
```

Create `kairo-soulseek-key.txt` beside it as plain UTF-8 text containing a single line, `X-API-Key: YOUR_KEY`. Reopen the Soulseek page to load the configuration. The integration connects only to local slskd. Keep the key file private.

### Library and music

Choose **Dense** or **Extra Dense** in the Library size picker for more covers or rows. The picker shows the capacity at the current window size. **Close** returns directly to Matrix. Use the breadcrumb or right-click to go back one level.

Open an album to browse its tracks by disc and track number. Use a track’s action menu to mark it for reload. The selection bar lets you reload tags and artwork or clear the selection. To find new files, use **Manage library → Folders and indexing → Rescan all roots**.

A music-tag warning does not remove indexed files or previously saved tags. Tracks without readable tags use their filenames and folder names, so they may appear under a different album or **Unknown artist**. Rescan or reload the affected tracks to retry reading their metadata.

**Manage library → Artwork → Cache album covers** prepares thumbnails up to the cache limit. In portrait mode, use the Queue and Lyrics tabs to switch panes during playback. The visualizer defaults to Off.

### Activity log

Open **Settings → System → Activity log** to see playback errors, Soulseek connections, Jams events, and Sync results from this session. **Copy log** makes it easy to share the diagnostics in a bug report.

## Source and release packaging

| Path | Purpose |
| :--- | :--- |
| `scripts/kairo.lua` | mpv entry point and compatibility migration |
| `kairo-modules/system/` | Lua interface, renderer, library, media controls, and native helpers |
| `config/` | Default configurations, application icons, and GLSL shaders |
| `installer/` | Windows setup, Linux installation, and manual application-update helpers |
| `tools/` | Reproducible helper build and release-packaging tools |
| `tests/` | Focused locale, tray, and update regression checks |
| `docs/screenshots/` | Application screenshots |
| `VERSION` | Release version |

See the [latest release notes](https://github.com/dnuow/kairo/releases/latest).

## License

KAIRO is distributed under the [repository license](LICENSE). Bundled fonts, shaders, helper runtimes, and screenshot media retain their respective licenses and credits.
