# Gallery captures

Capture the native KAIRO window with its installed fonts and the icon artwork from the source revision being captured. Capture the complete player view. Keep the Windows title bar and controls when capturing the full window; if a native client capture excludes the title bar, do not add imitation controls. Use a separate mpv configuration with copies of preferences, catalog, history and cache. Keep custom palette overrides in that copy. Disable automatic updates, Discord, Last.fm and tray actions there. Select the **interface language** for each shot.

| Image | Language | State | Capture pixels |
| --- | --- | --- | --- |
| Playback | English only | *Nisemonogatari*, “Tsukihi Phoenix, Part 4” at 16:36 with remaining time and both playback bars | 1544 × 899 |
| Matrix | EN / JP | Hanging panel over *Nisemonogatari*, “Karen Bee, Part 1” at 07:12 with three recent episodes | 1544 × 899 |
| Library | English only | *Nisemonogatari* in All media, sorted by episode with cached video previews | 1544 × 899 |
| Video profiles | English only | Profile chooser | 1544 × 899 |
| Equalizer | Português | Warm preset | 1544 × 899 |
| Settings | English only | Library settings with Default view selected | 1544 × 899 |
| Online media | English only | Bad Apple!! with its cached thumbnail, Best quality and the Media servers, Soulseek, Watch Together and Jams shortcuts (native client, no title bar) | 1920 × 1027 |
| Media servers | English only | Library sidebar with saved example connections, Edit, Discover and Add server | 1544 × 899 |
| Server library | English only | Eight *Nisemonogatari* episodes over WebDAV with Add to Library and landscape previews | 1544 × 899 |
| Music | JP / EN | Fishmans playing ナイトクルージング from 空中キャンプ with lyrics, album art and queue controls | 1544 × 899 |
| Jams | English only | Host panel streaming Fishmans’ ナイトクルージング, with one connected guest and Interactive on | 1528 × 860 |
| Media Sharing | English only | Send and receive cards with the destination controls | 1544 × 899 |
| Review original files | English only | Eight Fishmans FLAC files selected before sharing | 1544 × 899 |
| Jams lobby | English only | Start Jam and Join Jam cards | 1544 × 899 |
| Watch Together | English only | Start watching and Join room cards with a video loaded on the host | 1544 × 899 |
| Watch Together room | English only | Host paused on *Nisemonogatari*’s “Karen Bee, Part 1”, one guest ready, High quality and Guest videos off | 1528 × 860 |
| Watch Together guest | English only | *Nisemonogatari*’s “Karen Bee, Part 1” paused at 17:56 on Mayoi Hachikuji, in the guest player with host-controlled playback | 1528 × 860 |
| Music Jam guest | English only | Fishmans’ ナイトクルージング from 空中キャンプ, with album art and the eight-track shared queue | 1528 × 860 |
| Appearance preview | English only | Music icon, clock and palette in the live preview | 1544 × 899 |
| Queue URLs | English only | Six episodes with thumbnails and Add URL | 1544 × 899 |
| File browser | Japanese only | Music folders filtered to Fishmans | 1544 × 899 |
| Search | English only | Results for “preview” over paused video | 1544 × 899 |
| Album tracks | English only | Nujabes feat. Shing02, *Luv(sic) Hexalogy* | 1544 × 899 |
| Full-window Matrix | EN / JP | Recent Nisemonogatari episodes above the Media Sharing shortcut. Use titles and durations from the actual media | 1544 × 899 |

The 1544 × 899 images come from the installed Windows player in an isolated profile. The Library uses episode titles from the local files. The server view uses a loopback WebDAV server with video stills as sidecar previews. The saved server list uses example addresses.

The four 0.8.1 room screenshots are unmodified 1528 × 860 captures of the native Windows player client in an isolated profile, without Windows title bars. They show specific room states for the gallery, not the results of a network test. For future captures, keep room setup isolated and leave invite links, addresses and account details out of the frame.

Use a different palette for each gallery view. The original per-file presets are recorded in the Markdown source.

<!--
Historical capture presets by filename. Keep until replacements are recorded.
- playback.png: Obsidian
- home.png: Indigo
- library.png: Emerald
- profiles.png: Sakura
- equalizer.png: Glacier
- settings.png: Olive
- online-media.png: Amethyst
- media-servers.png: Silver
- server-library.png: Cobalt
- music.png: Teal
- jams.png: Aubergine
- sharing.png: Dusk
- share-review.png: Sea Glass
- jams-lobby.png: Sepia
- watch-together.png: Rosewood
- watch-room.png: Petrol
- watch-guest.png: Ochre
- music-jam-guest.png: Midnight Gold
- appearance-preview.png: Pearl
- queue-add-url.png: Graphite
- file-browser.png: Amber
- search.png: Burgundy
- album.png: Copper
- matrix-full.png: Marine
- keybinds.png: Pearl (legacy exception; matched Appearance preview)
-->

Check the entire frame for personal paths, account information and unrelated windows before replacing an image.

## Linux renderer smoke captures

The six-scene EGL harness exercises the renderer at 1280 × 720 with a sample library. Use the window recipes above for the README gallery.

On Linux with libmpv, Mesa EGL/OpenGL, FFmpeg, Python, and Pillow available:

```sh
python docs/screenshots/capture/capture_batch.py \
  --source /path/to/kairo-source \
  --assets /path/to/full-kairo-config \
  --media /path/to/sample-video.mp4 \
  --libmpv /path/to/libmpv.so.2 \
  --workdir /path/to/new-capture-directory
```

If the runtime libraries are outside the system library path, set `LD_LIBRARY_PATH` to their directory. The work directory must not already exist, so the harness cannot overwrite an existing player configuration. The capture uses KAIRO's bundled fonts through the isolated configuration. Native font rendering and thumbnail selection can vary with the host and the media path; inspect any new capture before replacing the published images.
