# Screenshot provenance

These six images show the actual KAIRO 0.6.10 interface at 1280 × 720. They were captured on 8 December 2026 from the release worktree using the canonical `kairo-modules/system` directory. The interface uses English, the Olive theme, Compact density, and 100% interface and text scales. No captions, controls, statistics, or other graphics were added to the captured pixels.

| Image | Actual application state |
| --- | --- |
| `playback.png` | Big Buck Bunny paused at 01:30.000, with KAIRO's top bar and playback dock in Overlay mode at 80% opacity. |
| `home.png` | The main menu and one real recent-media entry, created by loading and stopping that film. |
| `library.png` | A library containing the same film; KAIRO generated its thumbnail with FFmpeg. |
| `profiles.png` | Anime SD selected in the inspector; Original remains the active profile. |
| `equalizer.png` | The Warm preset enabled, with automatic headroom. |
| `settings.png` | Appearance settings and KAIRO's live preview. |

The media title comes from the film's own metadata. Its long title is constrained to the normal library-card bounds. The settings preview timer is KAIRO's built-in sample, not a playback or performance measurement. Discord and the other online integrations were disabled in the isolated capture configuration.

## Film credit and license

The playback frame and media thumbnails are from **Big Buck Bunny**, by the Blender Foundation, using the Sunflower version credited to **Janus Bager Kristensen, 2013**. The film is licensed under [Creative Commons Attribution 3.0](https://creativecommons.org/licenses/by/3.0/). See the [Blender project's original licensing page](https://peach.blender.org/about/).

Required credit: **(c) copyright 2008, Blender Foundation / www.bigbuckbunny.org**.

The source was the [official Blender download of the 1080p, 30 fps Sunflower MP4](https://download.blender.org/demo/movies/BBB/bbb_sunflower_1080p_30fps_normal.mp4.zip). The downloaded ZIP and extracted MP4 were preserved without modification. The movie itself is not included in this repository.

| Source file | SHA-256 |
| --- | --- |
| `bbb_sunflower_1080p_30fps_normal.mp4.zip` | `e320fef389ec749117d0c1583945039266a40f25483881c2ff0d33207e62b362` |
| `bbb_sunflower_1080p_30fps_normal.mp4` | `ae51005850b0ff757fe60c3dd7a12d754d3cd2397d87d939b55235e457f97658` |

## Capture method

The capture ran the unmodified application in libmpv 0.40.0, using its native OpenGL render API and a texture-backed RGBA8 framebuffer. A surfaceless EGL 1.5 context and Mesa llvmpipe provided rendering without a window or display server. The native framebuffer was read back and encoded directly as PNG; there was no subsequent image editing or compositing.

The capture-only options `gpu-sw=yes`, `gpu-dumb-mode=yes`, `gpu-shader-cache=no`, and `hwdec=no` accommodate this headless environment. They are **not shipped KAIRO settings**. In particular, `gpu-dumb-mode=yes` avoided a black video plane in this environment's multipass renderer. These paused screenshots demonstrate the interface, not GPU acceleration, shader performance, or a hardware benchmark.

[Capture metadata and image hashes](capture.json) identify the six final files. The small [capture harness](capture/) uses the real application and ordinary scene/settings controls. It creates a new isolated configuration, links the genuine fonts and icon banks from a full KAIRO installation, and indexes only the supplied demonstration film.

On Linux with libmpv, Mesa EGL/OpenGL, FFmpeg, Python, and Pillow available:

```sh
python docs/screenshots/capture/capture_batch.py \
  --source /path/to/kairo-source \
  --assets /path/to/full-kairo-config \
  --media /path/to/bbb_sunflower_1080p_30fps_normal.mp4 \
  --libmpv /path/to/libmpv.so.2 \
  --workdir /path/to/new-capture-directory
```

If the runtime libraries are outside the system library path, set `LD_LIBRARY_PATH` to their directory. The work directory must not already exist, so the harness cannot overwrite an existing player configuration. The capture uses KAIRO's bundled fonts through the isolated configuration. Native font rendering and thumbnail selection can vary with the host and the media path; inspect any new capture before replacing the published images.
