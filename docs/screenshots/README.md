# Gallery captures

Capture the native KAIRO window with its installed fonts and icon banks. For refreshed README images, capture the entire Windows window including its title bar and minimize, maximize, and close buttons. Use a separate mpv configuration with copies of preferences, catalog, history and cache. Keep custom palette overrides in that copy. Disable automatic updates, Discord, Last.fm and tray actions there. Select the **interface language** for each shot.

| Image | Theme | Language | State | Window pixels |
| --- | --- | --- | --- | --- |
| Playback | Obsidian | English only | *Tsukihi Phoenix, Part 4*, around 16:40, both playback bars with Watch Together visible | 1920 × 1079 |
| Matrix | Indigo | EN / JP | Hanging panel over video, populated Recent Media | 1908 × 1060 |
| Library | Emerald | English only | Soundtrack excerpts and video from *Sintel Trailer*, real cover frames, the Media servers sidebar entry, and Back; native Linux client area | 1202 × 752 |
| Video profiles | Sakura | English only | Profile chooser | 1920 × 1079 |
| Equalizer | Glacier | Português | Warm preset | 1920 × 1080 |
| Settings | Olive | English only | Interface, App presentation and pause setting visible | 1920 × 1080 |
| Online media | Amethyst | English only | Recent Streams and the Media servers, Soulseek and Watch Together shortcuts | 1202 × 752 |
| Media servers | Silver | English only | Library sidebar with saved example connections, Edit, Discover and Add server | 1586 × 893 |
| Server library | Cobalt | English only | WebDAV cover cards for real albums, tracks, and episodes. Show Cards, List, and density controls | 1586 × 893 |
| Music | Teal | JP / EN | Fishmans, ナイトクルージング, from 空中キャンプ. Show lyrics, the cover, queue, and Auto DJ | 1586 × 893 |
| Jams | Emerald | English only | Host view with shared queue, a connected test guest, and Interactive on | 1920 × 1080 |
| Jams lobby | Sepia | English only | Start Jam and Join Jam cards | 1586 × 893 |
| Watch Together | Rosewood | English only | Start watching and Join room cards with a video loaded on the host | 1586 × 893 |
| Watch Together room | Obsidian | English only | Connected guest, host playback status, applied source quality, and Return to video; native Linux client area | 1202 × 752 |
| Watch Together guest | Obsidian | English only | *Sintel Trailer* at 00:14, normal playback bar and source timeline in the main guest player; native Linux client area | 1202 × 752 |
| Music Jam guest | Emerald | English only | Full Music layout, shared queue, cover art, lyrics pane, per-track actions and transport; native Linux client area | 1202 × 752 |
| Appearance preview | Emerald | English only | Colored Play icon with Icon coloration set to Original; native Linux client area | 1202 × 752 |
| Queue URLs | Obsidian | English only | Empty queue with Add files and Add URL; native Linux client area | 1202 × 752 |
| File browser | Amber | Japanese only | Music folders filtered to Fishmans | 1586 × 893 |
| Search | Burgundy | English only | Client-area capture of live results for “preview”, over a paused solid-color clip | 1920 × 1080 |
| Album tracks | Copper | English only | Nujabes feat. Shing02, *Luv(sic) Hexalogy* | 1920 × 1080 |
| Full-window Matrix | Marine | EN / JP | Recent Nisemonogatari episodes and advantage Lucy tracks. Use titles and durations from the actual media | 1586 × 893 |

The media-server gallery uses saved example addresses. The server-library view browses real files from the collection over a local WebDAV connection. The Music capture uses a matching local LRC file.

The Watch Together, Music Jam guest, Library, Appearance preview, and Queue URL images are direct captures of the native Linux libmpv framebuffer with KAIRO's installed fonts and icon banks. A separate host actually streams the trailer or its soundtrack to the guest through the local room transport. The Music Jam capture has Interactive enabled; Add a track remains disabled because this capture transport does not accept guest file transfers. The lyrics lookup is disabled in the capture configuration. Initialize its cache directory before capturing Library so artwork can finish loading. These images contain no added window decorations or composited interface. The remaining gallery images retain their original Windows captures.

*Sintel Trailer*: © copyright Blender Foundation | [durian.blender.org](https://durian.blender.org/sharing/),
[CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).
The trailer is available from [W3C's media sample](https://media.w3.org/2010/05/sintel/trailer.mp4)
(SHA-256 `b670602fa00934ca27c4351bb0efe7ea7a07fae57284e44226025eeed7c51254`).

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
