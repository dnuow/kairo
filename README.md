# KAIRO Media Player

KAIRO is a Windows and Linux media player built around [mpv](https://mpv.io/). Follow an episode with two subtitle tracks, listen to a record with timed lyrics, or bring a friend into a private room.

[Download KAIRO](https://github.com/dnuow/kairo/releases/latest) · [Installation](#download-and-install) · [Update an existing installation](#update-an-existing-installation)

## Recent releases

0.8.1 adds a File Browser folder filter, keeps keyboard focus inside Favorites and Saved Tracks, and makes Windows tray controls respect Music Jam permissions. See the [0.8.1 release notes](docs/releases/0.8.1.md).

In 0.8.0, the Music queue shows artist and album on separate lines when there is room, large queues are easier to search, and saved playlists show track details when tags are available. Online Media refreshes its Quality control and Recent Streams list, and Soulseek gives its managed folders shorter labels. See the [0.8.0 release notes](docs/releases/0.8.0.md).

## Playback

![Nisemonogatari playing in KAIRO](docs/screenshots/playback.png)

Press `F2` to open the main menu over what’s playing. Pick up a recent episode, change a video profile or queue an album. Press `F2` again to return to playback.

## Explore the interface

The gallery shows KAIRO on Windows.

### Browse and listen

| Main menu | Library |
| :---: | :---: |
| ![English and Japanese menu with recent episodes](docs/screenshots/home.png) | ![Nisemonogatari episode previews](docs/screenshots/library.png) |
| **Music System** | **Album tracks** |
| ![Fishmans playing ナイトクルージング with lyrics and queue](docs/screenshots/music.png) | ![Luv(sic) Hexalogy by Nujabes feat. Shing02](docs/screenshots/album.png) |
| **File browser** | **Play queue** |
| ![Fishmans albums in the Japanese file browser](docs/screenshots/file-browser.png) | ![Six queued episodes with thumbnails](docs/screenshots/queue-add-url.png) |
| **Video profiles** | **10-band equalizer** |
| ![Video profile comparison controls](docs/screenshots/profiles.png) | ![Warm EQ preset and gain controls in Portuguese](docs/screenshots/equalizer.png) |

### Find media and share playback

| Online Media | Global Search |
| :---: | :---: |
| ![Bad Apple!! in recent streams](docs/screenshots/online-media.png) | ![Searching for preview settings](docs/screenshots/search.png) |
| **Media servers** | **Server library** |
| ![Saved server connections](docs/screenshots/media-servers.png) | ![Browsing episodes over WebDAV](docs/screenshots/server-library.png) |
| **Music Jams** | **Watch Together** |
| ![Start or join a Jam](docs/screenshots/jams-lobby.png) | ![Start or join a video room](docs/screenshots/watch-together.png) |
| **Library settings** | **Appearance preview** |
| ![Library views and sorting](docs/screenshots/settings.png) | ![Live preview showing interface colors](docs/screenshots/appearance-preview.png) |

### How much of the video do you want to see?

Choose **Hanging panel** to keep an eye on the video while you browse. For a large library, **Full window** gives the covers more room. You’ll find both under **Settings → Interface → App presentation**.

![Full-window Matrix showing recent media and shortcuts](docs/screenshots/matrix-full.png)

Video keeps playing behind the menus by default. Turn on **Pause video in menus** if you’d rather pick up where you left off. KAIRO resumes when you close the last menu, provided you’ve left the same video paused. Music keeps playing either way.

## Download and install

Start with a package from [Releases](https://github.com/dnuow/kairo/releases). The source archives include the icon artwork. Use a release package for the bundled fonts, sounds and runtime files.

### Windows

**Full** is the easiest way to get started. Choose **Portable** for a self-contained folder or **UI Only** to use an existing player. All three include the same interface, shaders, icons and fonts.

| Windows download | What you get |
| :--- | :--- |
| [Full installer](https://github.com/dnuow/kairo/releases/latest/download/KAIRO-Setup.exe) | Installs KAIRO for your Windows account with mpv, FFmpeg, yt-dlp and Deno. You can add shortcuts and register the player in Default Apps. |
| [Portable ZIP](https://github.com/dnuow/kairo/releases/latest/download/KAIRO-Portable.zip) | The same player and tools in a movable folder. Extract the whole ZIP to a writable location and open **mpv.exe**. |
| [UI Only installer](https://github.com/dnuow/kairo/releases/latest/download/KAIRO-Setup-UI-Only.exe) | Select your own **mpv.exe** and optionally **ffmpeg.exe**. Setup checks common locations and PATH. Use Browse for a custom location. For online video sites, supply yt-dlp and Deno separately. |

**Portable** keeps its library, history, settings and cache under `portable_config`. Move that folder together with the executables. Use **Settings → System → Sync from GitHub** for app updates. To refresh bundled tools, close the player and replace the files beside `portable_config`. Keep your existing profile. Paths to media outside the folder still need to exist on the new computer.

**Full and UI Only** use `%APPDATA%\mpv`. Keep the configuration-preservation option selected to retain existing `mpv.conf` and `input.conf` files. UI Only shortcuts explicitly select this profile, even when the chosen mpv has a separate portable profile. If you already have Lite, you can keep using Sync for app updates. To add the bundled tools to that installation, run Full.

### Linux

The bundled helper targets glibc-based Linux on x86-64. Use mpv 0.41 or newer for scaled artwork and Watch Together subtitles. Older builds such as Ubuntu 24.04's mpv 0.37 lack the overlay sizing controls KAIRO uses. Install a recent mpv build, download [`KAIRO-Linux.tar.gz`](https://github.com/dnuow/kairo/releases/latest/download/KAIRO-Linux.tar.gz), and run:

```bash
tar -xzf KAIRO-Linux.tar.gz
cd KAIRO-Linux
./install.sh
```

The installer uses `${XDG_CONFIG_HOME:-~/.config}/mpv` for KAIRO and `${XDG_DATA_HOME:-~/.local/share}/fonts/kairo` for its font bundle. It adds a desktop launcher and preserves existing playback configuration, preferences, library records, and history. To register default media associations, use `./install.sh --default-video`, `--default-audio`, or `--default-media`.

FFmpeg and ffprobe support media inspection, previews, and processing. Online playback uses yt-dlp, with Deno required by sites that need a JavaScript runtime. File dialogs use zenity or kdialog. Availability of these optional tools determines which integrations can run.

## Update an existing installation

Open **Settings → System → Sync from GitHub**. On 0.6.10 and later, **Sync now** updates KAIRO and keeps your copy of mpv and its external tools. On 0.6.9, use the update check in the same menu. You can check the installed revision under **KAIRO version**. When both builds include timestamps, Sync leaves a newer installation in place if the published patch is older and carries the same version number.

If you have a queue open, choose **Sync and restart**, then **Restore queue**. You’ll get your place back, including the order of the remaining tracks. If you were a Watch Together guest, you’ll return to your own queue, paused. Rejoin the room with the invite.

KAIRO checks for updates at startup. You can turn off **Auto-check updates** independently of **Install updates when idle**. Automatic installation waits for playback to stop, the queue to empty and your room to close. A refresh of the same version asks first.

If an old client gets stuck applying a patch, quit KAIRO completely, including the tray icon. Run the Windows installer with **Keep existing mpv.conf and input.conf** selected, or rerun the Linux installer. Both keep your library and preferences.

## Browse your music and files

Press **Ctrl+L** and choose **Music → Albums**. Open a record to see its cover and track list together. **Play album** starts at the beginning. **Queue** adds the album after what’s already lined up. To pick just one song, hover over its row and use the queue icon.

To browse by artwork, choose **Cover flow** in the Music layout menu. Other sections keep their regular layouts.

The grid button shows how many covers fit in the window. Open it to change the spacing, or use the button beside it to sort by title, progress or when you last played something.

For a folder you only need once, open **File browser**. Choose **Path…** to paste its location, click a folder in the path to go back to it, or use **Pin folder** to keep it in the sidebar. Pinning a folder leaves it out of the Library index.

## Customize the interface

![Keyboard shortcuts](docs/screenshots/keybinds.png)

In **Settings → Appearance**, choose a color theme, then try **Surface material**. Metallic gives buttons a defined bevel, Matte softens the highlights, and Glass adds a curved reflection. All three work with custom palettes and **Sync to wallpaper**. Use **Bevel intensity** to adjust the edges.

Open **Settings → Typography → Typography presets** to preview font combinations. In **Settings → Keybinds**, select an action to edit its shortcuts. A plus sign joins keys you press together, and separate groups show alternative shortcuts.

## Find subtitles while you watch

Open **Subtitles → Find subtitles** and KAIRO uses the filename to suggest a title and episode. If a release group or a season number throws off the search, choose **Search** and edit the title. The source button cycles through the Japanese, English, Chinese and Korean catalogs on Kitsunekko.

Choose an ASS, SSA, SRT or VTT file, or open a ZIP and pick the episode you want. KAIRO loads the track for this session and leaves the video untouched. To keep your current subtitles visible, start from **Secondary subtitles → Find subtitles**. ZIP support uses PowerShell on Windows and Python 3 on Linux. For optional Jimaku searches, set the environment variable `JIMAKU_API_KEY` before starting KAIRO. Choosing Jimaku sends your search terms to that service.

To choose which subtitle tracks KAIRO tries first, open **Settings → Subtitles → Language preference**. Use the arrows to reorder languages or the trash icon to remove one. New installations use **All files** for external subtitle autoload. Choose **Exact match** if you keep several episodes and their subtitles in one folder.

## Features

| Area | Controls and behavior |
| :--- | :--- |
| Matrix launcher | `Home` opens Matrix. `F2` toggles Matrix during playback and opens item actions in Library. |
| Media library | `Ctrl+L` opens the Library for indexed browsing, albums and tracks, favorites, folders, previews, and search |
| Global search | `Ctrl+K` opens search across media, bookmarks, favorites, history, the queue, and settings |
| Color presets | Open **Settings → Appearance → Color presets** to compare miniature previews. Pick a palette to edit its colors, or choose **New color preset** to start with a copy of your current one. |
| Recent Media | Want a shorter list on the home screen? Turn on **Settings → History → Remove finished items from Recent Media**. Completed items stay in History. |
| Scrollbars | In **Settings → Appearance**, choose **Auto-hide**, **Always** or **Hidden**. Auto-hide reveals the scrollbar for the pane you’re using. |
| Wallpaper colors on Windows | Choose **Settings → Appearance → Color theme → Sync to wallpaper** to follow your desktop colors. If you like a combination, save it under **Color presets → New color preset**. This option uses FFmpeg, which comes with Full. |
| Windows startup | Enable **Settings → System → Start with Windows in tray** to keep KAIRO in the notification area after you sign in. Open it from the tray when you’re ready. |
| Music player | `Ctrl+M` opens the Music player with album art, lyrics, queue controls, and audio visualizers |
| Jams | Share music using a short invite. Temporary track copies help guests play through connection hiccups. The host can give guests playback and queue controls. |
| Watch Together | Share a local video or supported web video already playing in the host's player. When the host opens a local song or an audio track from a media server, the room switches to a music Jam. Everyone keeps the same invite. |
| Shared links | **Settings → Sharing → Watch Together site access** lets you choose when to approve a link. Common YouTube, Vimeo and Twitch video links open by default. Choose **Ask for new sites** for more control. With **Trust all sites**, the host can direct your player to supported HTTPS sites, which can see your IP address. |
| Last.fm | Scrobble music and queue eligible listens while offline. |
| Discord on Windows | Show music and video activity with customizable details and artwork. |
| Queue and playlists | `Ctrl+P` opens the queue. **Add files** and **Add URL** append media without replacing the current track. Use `Tab` and `Shift+Tab` to reach actions in Queue, Saved Playlists, and Bookmarks. Saved playlists support portable M3U8 export. |
| Auto DJ | Turn it on in the Music queue or **Settings → Music** to keep playing from the current media server or your local Library when the queue runs out. |
| Equalizer | `Ctrl+E` opens the equalizer with ten bands, draggable faders, presets, and automatic headroom |
| Online subtitles | Open **Subtitles → Find subtitles** while a video plays. Use **Secondary subtitles** for a second language alongside your existing track. |
| Video profiles | `Ctrl+Shift+P` opens General and Anime presets. Press `Ctrl+B` to compare the picture with the original |
| Web audio and video | `Ctrl+U` opens Online media to play or queue URLs, choose a quality limit, and revisit recent streams. |
| Media servers | Save multiple servers in the Library. Browse Subsonic/OpenSubsonic, Jellyfin, Emby, WebDAV, UPnP/DLNA, and HTTP playlists. |
| Subtitles and audio | `Ctrl+J` / `Ctrl+A` open the subtitle and audio controls |
| Settings and help | `Ctrl+,` opens searchable settings, localized explanations, and shortcut help |
| Windows tray | Optional minimize-to-tray and close-to-tray, with localized restore, playback, and exit actions |

### Languages

Choose **English only**, **Japanese only**, **EN / JP**, **JP / EN**, or **Português** in the interface-language setting. EN / JP places English first. JP / EN places Japanese first. On narrow controls, the first language takes priority. Interface language does not translate media filenames, metadata, subtitles, or external service responses.

The Windows tray menu follows the player’s language setting.

### Media Sharing

To send a friend a few tracks, open **Media Sharing → Send media**. For an album, try **Send folder**. Check the list before you select **Start sharing**. Anyone with the invite can preview and save those files while the share is open, so send it privately.

| Send or receive | Review original files |
| :---: | :---: |
| ![Sharing](docs/screenshots/sharing.png) | ![Share review](docs/screenshots/share-review.png) |

Choose **Receive media**, paste the invite and check **Save to** before downloading. Save individual files or accept the whole selection. In **Settings**, you can change the folder, limit bandwidth and add completed downloads to the Library automatically.

See [Media Sharing](docs/media-sharing.md) for interruption recovery, block verification and download settings. Accept files only from people you trust.

### Jams and Watch Together

Open **Music player → Jams → Start Jam** and send the invite privately. Your friend can paste it into **Join Jam**. You’ll see the same artwork and queue, with separate volume controls. Each person’s lyrics come from their own lookup settings.

When you join a Jam, the music plays in your main KAIRO window through the audio device you already use. You can keep your EQ and visualizer on. Leave the room and your own queue comes back, paused where you left it.

If the song timer moves but you hear nothing, check your volume and output device, then choose **Reconnect audio** in Jams. You’ll stay in the room. If it happens again, open **Activity log** to see whether KAIRO opened the audio track, found an output and started playing.

Turn on **Interactive** if you want friends to take turns picking songs. Anyone in the room can then control playback and rearrange or remove tracks. **Add track** opens the Library. Pick a song to play it after the transfer, or choose **Add to queue** to let the current song finish.

For video, choose **Watch Together** in the top playback bar, then **Start watching** in its own lobby. Friends choose **Online media → Watch Together → Join room**. Guests watch in the main KAIRO window with the normal playback bar, source timeline, fullscreen, keyboard controls, and audio/subtitle menus. **Room** opens invitations, connection status, and quality.

If you decide to watch something halfway through a Jam, choose **Watch Together**. Everyone stays in the room. Turn on **Guest videos** to let friends add YouTube links or local videos. Whoever shared a local file needs to stay connected. Choose **Switch to Jam** to go back to music.

Play/pause, seeking, speed, previous/next, audio, and both subtitle tracks follow the room. The host controls playback for the room. Volume, mute, fullscreen, and processing stay personal. A brief readiness wait and bounded clock correction help keep seekable video aligned. Leaving restores the guest's previous local queue and position paused.

Watch Together can render the primary embedded ASS subtitle with the host’s fonts on local MKV streams. Enable **Render embedded ASS on host** if you need matching sign typography. Guests cannot hide that layer. Guest rendering remains the default.

When you host a video that needs encoding, KAIRO tries NVIDIA NVENC, Intel Quick Sync and AMD AMF in order. It tests a few frames once per room and uses the first encoder that works. If none are available or the hardware fails during playback, KAIRO switches to CPU encoding. You can check **Activity log → Encoder started** on the host. Guests can use a different GPU.

**Auto** starts at up to 1080p at the source frame rate, with a 48 Mbps video ceiling and 192 kbps AAC audio. It lowers quality if the host or connection struggles and gradually raises it again when playback stabilizes. To choose a fixed limit, open **Settings → Integrations → Watch Together quality** and select High, Balanced, Low or Economy. Live rooms return to the live edge when resumed.

Letting someone pick the next song and letting them save the file are separate choices. **Share originals** offers a track or album. A guest can turn on **Share songs I add** so others in the Jam, including the host, can keep a copy. If you change your mind halfway through an album, choose **Track only** to keep sharing the current song or **Revoke** to stop sharing the album. **Sharing settings** remembers separate permissions for tracks and videos.

For video, open **Playback source**. Guests can stay on the stream, play the original as it downloads or wait for the download to finish.

| Hosting a Jam | Hosting Watch Together |
| :---: | :---: |
| ![Hosting a Music Jam with Fishmans and one guest](docs/screenshots/jams.png) | ![Watch Together host paused on Karen Bee, Part 1](docs/screenshots/watch-room.png) |

| Listening as a guest | Watching as a guest |
| :---: | :---: |
| ![Fishmans album art and an eight-track shared queue in a Music Jam](docs/screenshots/music-jam-guest.png) | ![Mayoi Hachikuji on screen in a paused Watch Together guest player](docs/screenshots/watch-guest.png) |

Jams uses Iroh to connect the players directly when possible. If a download stops moving, open **Activity log** to check the route and see when the transfer stalled or resumed. A relayed connection goes through a shared server with a rate limit. Even on a direct route, the sender’s upload speed matters. Hosting requires FFmpeg. [Read the Jams guide](docs/jams.md).

### Last.fm

Open **Settings → Integrations → Last.fm account** and approve the connection in your browser. KAIRO reports what you're listening to and scrobbles eligible tracks. It keeps a local queue when it can't reach Last.fm and retries later. Use **Last.fm status** to check the connection and pending submissions.

### Discord Rich Presence

Enable **Settings → Integrations → Discord Rich Presence** on Windows to show music or video activity in Discord. You can customize the displayed details and choose which artwork to share.

On Windows, **Settings > Integrations** has separate controls for **Upload local music covers**, **Upload local video thumbnails**, and **Discord public artwork** (online image lookups). Both local-upload settings default to **Follow RPC**: they work when Discord RPC and the corresponding music or video activity are enabled. Each has an **Off** choice for keeping text activity without that type of local upload. RPC itself still defaults off.

If Rich Presence and the corresponding cover or thumbnail upload are enabled, KAIRO can send a resized JPEG to tmpfiles.org when Litterbox fails. The fallback defaults to on when no choice is saved; existing settings are kept. Anyone with the link can view the image for up to 24 hours. To turn the fallback off, go to **Settings → Integrations → Discord fallback uploads to tmpfiles.org**.

Music uses the cover KAIRO displays, including media server artwork and shared Jam covers for guests. Music Jams can share a resized server cover. Last.fm can use the server’s artist, title and duration when stream tags are incomplete. Videos use a video thumbnail. These are encoded as small JPEG images and uploaded through the existing Litterbox service with a requested 24-hour lifetime. The media file itself is not uploaded. Identical artwork across tracks reuses its uploaded URL within the current player session, without confusing different covers that share an album name. While a local image is being prepared, KAIRO keeps its neutral icon instead of briefly substituting a different catalog cover.

**Discord artwork status** reports preparation, encoding, upload, readiness, or failure. Disabling RPC or local uploads cancels pending work; it does not revoke an image already hosted by Litterbox. FFmpeg must be available through KAIRO's runtime configuration or PATH. The visible music and video policies supersede the older boolean preferences; explicit **Off** choices persist and are retained when importing preferences.

### When a video starts stuttering

Try **Video profiles → Original** to see how the clip plays without extra processing. If you prefer to leave a profile selected, **Settings → Video → Shader performance protection** is on by default. When playback keeps falling behind, KAIRO pauses its shaders for that video and leaves your other mpv shaders alone. Press **Ctrl+B** to try again. Your chosen shaders return on the next video.

### Timeline previews

Choose **Settings → Playback → Preview generation**. **Adaptive** starts preparing frames in the background, even on a camera card. If playback struggles, it keeps the frames you already have and resumes from the next missing one when playback settles. Choose **Background** to keep scanning through slowdowns or **On-demand** to read only the spots you hover over.

The preview interval sets the spacing between frames. Hover over the timeline to see a preview. If the background pass has not reached that point yet, KAIRO seeks directly to it. Supported seekable web videos generate previews only when you hover. Authenticated server previews reuse the current playback proxy. Protected web previews use a temporary session with scoped headers and cookies, which ends when the preview or media closes. Temporary frames are removed when playback ends. Full and Portable include FFmpeg. With UI Only, select FFmpeg in Setup or add it to PATH.

### Web audio and video

Open **Online Media** and paste a direct stream URL or a link from a supported service such as YouTube, Twitch, SoundCloud, or Bandcamp. Open the quality menu to pick a resolution limit or **Audio only**. Then play the link or add it to the queue alongside your local files. Recent Streams gives you a quick way back, and supported streams can show titles and artwork in Favorites and Bookmarks.

### Media servers

Open **Library → Media servers → Add server**. If you run Jellyfin on the same computer as KAIRO, you can paste the address from your browser. On another computer, use the server’s network address. The **Media servers** shortcut in Online Media takes you to the same place.

You can play a track straight from the server or use its **⋯** menu to add it to your Library. KAIRO saves the link, tags and available cover art. The server still supplies the audio or video. To keep a local copy, choose **Download**. You can set the destination under **Settings → Library → Server download location**.

**WebDAV music.** Leave KAIRO open while it works through the folders. You can switch tabs or go back to playback. For FLAC files, KAIRO reads the beginning of each track for album, artist, disc and track information. If you imported before this change, add the same folder again to update its links in place.

To undo a partial import, open **Manage library → Folders and indexing**, select the server and confirm **Remove from library**. This stops the import and scheduled sync for that server. Your login, local downloads and files on the server stay put.

**Want just a few albums?** Open a folder and choose **Add to Library → Add folder to Library** for a one-time import. To follow changes, choose **Keep in sync hourly** instead. Open another folder and choose **Library sync → Sync this folder too** to include it. Start at the server root if you want the whole collection.

Under **Library sync**, you can check for changes every 1, 6 or 24 hours while KAIRO is open, pause checks or run one immediately. Sync starts only when you enable it. If a scan fails or returns an incomplete or empty result, your last successful import stays in the Library.

Choose a protocol, add the server address, and use **Sign in** for credentials or an API key. **Advanced** supports custom request headers and a media URL override for tunneled UPnP servers. **Discover** finds UPnP/DLNA media servers on the local network.

Subsonic/OpenSubsonic covers Navidrome, Airsonic, Gonic, and compatible music servers. Jellyfin and Emby expose music and video libraries. WebDAV covers network folders from services such as Nextcloud, ownCloud, rclone, and NAS servers. UPnP/DLNA covers foobar2000's media-server component and other ContentDirectory servers. Direct HTTP/HTTPS media, HLS, and M3U/PLS playlists are also supported.

When you return to a server, KAIRO remembers the folder, search, selection and scroll position. Use the Library filter to switch between **Local files** and **Media servers**. Streamed songs also appear under **Music** in **Recent Media**. [Read the media server guide](docs/media-servers.md).

### Soulseek

Open **Matrix → Online Media → Soulseek → Sign in** and enter your username and password inside KAIRO. If you are new to Soulseek, choose a username and password. KAIRO downloads and verifies slskd on first use and reconnects when you reopen Soulseek. Windows protects your sign-in with your Windows account. Linux uses the desktop keyring when available and offers private, user-only storage otherwise. Linux needs Python 3.9+, curl, and the distribution’s ICU runtime. Folder pickers and the Linux storage confirmation use Zenity or KDialog.

When a Library music search has no matches, choose **Find on Soulseek** to reuse the query. **Back** returns to the same Library search.

Use **Include** to require every word and **Exclude** to hide results with any of the listed words. Separate words with spaces or commas. These filters check each track’s folder path and filename locally, alongside the format and free-slot filters. Clear a field with **×** or press **Esc** to undo your current edit.

**Connection** shows the signed-in account. Choose **Sign out** to remove a login saved by KAIRO. Sign out after active transfers finish. Your downloads, download location, and shared folders are kept.

A search result tells you which tracks matched. Open the folder to see what else the peer has in that directory. If the peer doesn’t send a complete listing, KAIRO marks the result as partial. Try **Refresh** before downloading a whole album. **View** cycles through List, Details and Compact.

Comparing two copies of an album? Use **Previous** and **Next** inside a folder to move between results. Adjust **Rows** with **+** and **−** or choose **Auto**. KAIRO remembers separate row counts for search results and folder contents.

Filter by format or free upload slot, then download individual songs or the folder’s audio. In **Downloads**, open a batch to follow each track. **Add ready tracks** puts finished songs in the Library while the rest are coming in.

Use the album footer to pause or resume a batch, **Actions** for a single track and **Manage transfers** to retry, cancel or open the album folder. Closing KAIRO can leave slskd downloading in the background. Resuming puts you back in the peer’s queue and reuses the partial file if slskd allows it.

For a connection set up by KAIRO, use **Connection → Change folder…** to choose where future downloads go once current downloads finish. New album folders go directly inside that location. Use **Choose share…** to offer a folder and its subfolders to Soulseek peers. You can also open a local folder’s **Media Actions** menu and choose **Share on Soulseek**. Check the path before you confirm. The new folder replaces your existing KAIRO share and includes all subfolders. **Rescan** picks up changes, and **Stop sharing** removes the KAIRO-managed share while keeping its files on disk.

To use an existing [slskd 0.26.2 or newer](https://github.com/slskd/slskd/releases), [create an API key](https://github.com/slskd/slskd/blob/master/docs/config.md#api-keys) with permission to search and queue downloads. In your KAIRO mpv configuration directory, create `kairo-soulseek.json` with the local slskd HTTP port and its completed-download directory. Use forward slashes in Windows paths.

```json
{
  "port": 5030,
  "download_dir": "D:/Soulseek/downloads"
}
```

Create `kairo-soulseek-key.txt` beside it as plain UTF-8 text containing a single line, `X-API-Key: YOUR_KEY`. Reopen the Soulseek page to load the configuration. The integration connects only to local slskd. Keep the key file private.

### Library and music

Try typing `ringo` in the Library. If you have music tagged 椎名林檎, it’ll show up alongside artists who spell Ringo in Latin letters. Search also accepts Japanese text directly. The reading dictionary works offline. Some names have several pronunciations, so try the original spelling if a result is missing.

Choose **Dense** or **Extra Dense** to fit more covers on screen. The size picker shows how many fit in your window. Right-click or use the breadcrumb to go up one level. **Close** takes you straight back to Matrix.

Open an album to browse its tracks by disc and track number. Use a track’s action menu to mark it for reload. The selection bar lets you reload tags and artwork or clear the selection. To find new files, use **Manage library → Folders and indexing → Rescan all roots**.

A music-tag warning does not remove indexed files or previously saved tags. Tracks without readable tags use their filenames and folder names, so they may appear under a different album or **Unknown artist**. Rescan or reload the affected tracks to retry reading their metadata.

**Manage library → Artwork → Cache album covers** prepares thumbnails up to the cache limit. In portrait mode, use the Queue and Lyrics tabs to switch panes during playback. The visualizer defaults to Off.

### Activity log

If a room disconnects or a download stalls, open **Settings → System → Activity log** before you quit. Search for the event and use **Copy log** to share the filtered report. It covers the current session, including playback errors, Soulseek connections and update results.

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

KAIRO uses the [MIT license](LICENSE). The [Japanese reading data](kairo-modules/system/assets/readings-license.txt) comes from Mozc. Bundled fonts, shaders, helper runtimes, and screenshot media retain their respective licenses and credits.
