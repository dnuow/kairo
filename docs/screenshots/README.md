# Gallery captures

Capture the native KAIRO window with its installed fonts and icon banks. Use the client area for mpv captures and retain the established crop for each gallery image. Use a separate mpv configuration with copies of preferences, catalog, history and cache. Keep custom palette overrides in that copy. Disable automatic updates, Discord, Last.fm and tray actions there. Select the **interface language** for each shot.

| Image | Theme | Language | State | Window pixels |
| --- | --- | --- | --- | --- |
| Playback | Obsidian | English only | *Tsukihi Phoenix, Part 4*, around 16:40, both playback bars with Watch Together visible | 1920 × 1079 |
| Matrix | Indigo | EN / JP | Hanging panel over video, populated Recent Media | 1908 × 1060 |
| Library | Emerald | English only | Albums, Dense cards, real covers | 1920 × 1080 |
| Video profiles | Sakura | English only | Profile chooser | 1920 × 1079 |
| Equalizer | Glacier | Português | Warm preset | 1920 × 1080 |
| Settings | Olive | English only | Interface, App presentation and pause setting visible | 1920 × 1080 |
| Online media | Amethyst | English only | Client area with the established Recent Streams, Queue, Remove, Clear all, Media servers, Soulseek, and Watch Together buttons | 1920 × 1080 |
| Media servers | Emerald | English only | Saved example connections for all six server types, with Edit, Discover and Add server controls | 1920 × 1080 |
| Server library | Emerald | English only | Folder and media results from the local demonstration WebDAV server, with a video selected and Play / Add to queue visible | 1920 × 1080 |
| Music | Teal | JP / EN | advantage Lucy, メトロ, from ファンファーレ. Show cover, lyrics, queue and waveform | 1920 × 1080 |
| Jams | Emerald | English only | Host view with shared queue, a connected test guest, and Interactive on | 1920 × 1080 |
| Jams lobby | Emerald | English only | Music lobby with Start Jam and Join Jam cards | 1920 × 1080 |
| Watch Together | Emerald | English only | Video lobby with Start watching and Join room cards; a video loaded on the host | 1920 × 1080 |
| File browser | Amber | Japanese only | Music collection, folder listings | 1920 × 1080 |
| Search | Burgundy | English only | Client-area capture of live results for “preview”, over a paused solid-color clip | 1920 × 1080 |
| Album tracks | Copper | English only | Nujabes feat. Shing02, *Luv(sic) Hexalogy* | 1920 × 1080 |
| Full-window Matrix | Marine | EN / JP | Full window, Recent Media visible | 1920 × 1080 |

The media-server gallery uses saved example addresses. The server-library view shows a real response from a local WebDAV demonstration folder containing audio, video and subfolders.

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
