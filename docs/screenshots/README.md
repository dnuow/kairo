# Gallery captures

Capture the native KAIRO window with its installed fonts and the icon artwork from the source revision being captured. For refreshed README images, capture the entire Windows window including its title bar and minimize, maximize, and close buttons. Use a separate mpv configuration with copies of preferences, catalog, history and cache. Keep custom palette overrides in that copy. Disable automatic updates, Discord, Last.fm and tray actions there. Select the **interface language** for each shot.

| Image | Theme | Language | State | Window pixels |
| --- | --- | --- | --- | --- |
| Playback | Obsidian | English only | *Nisemonogatari*, “Tsukihi Phoenix, Part 4” at 16:37 with remaining time and both playback bars | 1542 × 898 |
| Matrix | Indigo | EN / JP | Hanging panel over *Nisemonogatari*, “Karen Bee, Part 1” at 07:12 with three recent episodes | 1542 × 898 |
| Library | Emerald | English only | *Nisemonogatari* in All media, sorted by episode with cached video previews | 1542 × 898 |
| Video profiles | Sakura | English only | Profile chooser | 1920 × 1079 |
| Equalizer | Glacier | Português | Warm preset | 1920 × 1080 |
| Settings | Olive | English only | Library settings with Server download location selected | 1542 × 898 |
| Online media | Amethyst | English only | Bad Apple!! with its cached thumbnail and the Media servers, Soulseek, Watch Together and Jams shortcuts | 1542 × 898 |
| Media servers | Silver | English only | Library sidebar with saved example connections, Edit, Discover and Add server | 1542 × 898 |
| Server library | Cobalt | English only | Eight *Nisemonogatari* episodes over WebDAV with Add server to Library and landscape previews | 1542 × 898 |
| Music | Teal | JP / EN | Fishmans playing ナイトクルージング from 空中キャンプ with lyrics, album art and queue controls | 1542 × 898 |
| Jams | Aubergine | English only | Hanging host panel with one guest listening to Fishmans and Interactive on | 1542 × 898 |
| Media Sharing | Dusk | English only | Send and receive cards with the destination controls | 1542 × 898 |
| Review original files | Sea Glass | English only | Eight Fishmans FLAC files selected before sharing | 1542 × 898 |
| Jams lobby | Sepia | English only | Start Jam and Join Jam cards | 1542 × 898 |
| Watch Together | Rosewood | English only | Start watching and Join room cards with a video loaded on the host | 1542 × 898 |
| Watch Together room | Petrol | English only | One guest connected, “Karen Bee, Part 1” paused by the host at High quality | 1542 × 898 |
| Watch Together guest | Ochre | English only | “Karen Bee, Part 1” at 03:31 in the guest player with host-controlled playback | 1542 × 898 |
| Music Jam guest | Midnight Gold | English only | Fishmans with timed lyrics, a shared queue and controls on past, current and upcoming tracks | 1542 × 898 |
| Appearance preview | Pearl | English only | Music icon, clock and palette in the live preview | 1542 × 898 |
| Queue URLs | Graphite | English only | Empty queue with Playlists, Add files and Add URL | 1542 × 898 |
| File browser | Amber | Japanese only | Music folders filtered to Fishmans | 1586 × 893 |
| Search | Burgundy | English only | Client-area capture of live results for “preview”, over a paused solid-color clip | 1920 × 1080 |
| Album tracks | Copper | English only | Nujabes feat. Shing02, *Luv(sic) Hexalogy* | 1920 × 1080 |
| Full-window Matrix | Marine | EN / JP | Recent Nisemonogatari episodes above the Media Sharing shortcut. Use titles and durations from the actual media | 1542 × 898 |

The 1542 × 898 images come from the installed Windows player in an isolated profile. The Library uses episode titles from the local files. The server view uses a loopback WebDAV server with video stills as sidecar previews. The saved server list uses example addresses.

For Jams and Watch Together, connect two local players through Iroh. Use the same host and guest session for each pair of screenshots. The music session uses Fishmans’ ナイトクルージング. Pause “Karen Bee, Part 1” on the host at 03:31 for the video session.

Dusk, Sea Glass, Aubergine, Petrol, Ochre and Midnight Gold are available under **Settings → Appearance → Color theme**. The gallery uses a different palette for each view.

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
