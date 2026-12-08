# Screenshots

The Matrix, Media Library, Settings, Playback, Equalizer, Video Profiles, Online Media, Music System, and File Browser images are original KAIRO window captures supplied by the maintainer. The Media Library shows the Albums view, and Playback shows *Tsukihi Phoenix, Part 4*.

The [capture harness](capture/) reproduces the earlier demo set from an isolated KAIRO installation. [Historical capture metadata](capture.json) lists that set’s framebuffer sizes, settings, and hashes.

The historical demo used **Big Buck Bunny**, copyright 2008 Blender Foundation, licensed under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/). [Blender project credits](https://peach.blender.org/about/).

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
