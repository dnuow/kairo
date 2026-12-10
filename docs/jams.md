# Jams and Watch Together

Music **Jams** and **Watch Together** have separate lobbies. To share music, open **Music player → Jams → Start Jam**, then **Copy invite**. Your friend chooses **Join Jam** in the music lobby and pastes the invite. Watch Together uses **Start watching** and **Join room** instead. Keep invites private. People with an invite can join its room and use the permissions you enable. Current builds use short `KJ2-` invite codes and also accept the original invite format.

Jams uses Iroh to connect directly where possible and automatically uses a public relay when the network prevents a direct connection. The Windows and Linux x86-64 packages include the transport. Neither player needs an account, a relay URL, or port forwarding. [Iroh public hosting](https://www.iroh.computer/services/hosting)

## Music Jams

The host controls playback by default. With **Interactive** on, guests can also pause, resume, seek, and change tracks from Music. They can repeat a shared track, move upcoming tracks or use **Add a track** to share a local audio file. KAIRO sends a temporary AAC copy directly to the host's Jam. It joins the shared queue once the transfer completes and can then play even if the guest leaves. Copies stay outside the Library and are removed when the Jam ends or the active track finishes.

The room display shows how many guests are connected, including when audio is paused. Guests see the host's track, artist, album, artwork and playback position in Music. Audio can trail the host's clock briefly while it buffers. Guests can adjust their own listening volume in the room or in Music. Local playback is paused while listening to another Jam.

KAIRO prepares temporary copies of eligible local songs and can fetch the next song while you listen. A ready copy plays from disk with synchronized controls. KAIRO keeps at most two copies of up to 12 MiB each and removes them when they leave the current and next queue slots or when you leave the room. Guests can listen to the buffered stream while a copy downloads.

In Music, use **Room** to return to the Jam. When Interactive is on, the shared
queue includes per-track actions and **Add a track**.

## Watch Together

Start playback of a local video or a supported web video in the host's player. Choose **Watch Together** in the top playback bar, then **Start watching** and **Copy invite**. Guests choose **Online media → Watch Together → Join room** and paste the invite. The video opens in a dedicated guest window, which stays open across pause, resume, seeks, and track changes. The room window provides playback status, a full source timeline, **Playback controls**, and room actions. Music Jams has its own shared queue and **Add a track**. Update both players to get the improved stream buffer.

Web sources must already play in the host's mpv session. KAIRO uses the resolved media source, including separate video/audio inputs and request headers when needed, to create the room's stream. Source URLs and request headers stay on the host. Guests receive the shared video stream through the room. Website playback may require a working yt-dlp installation and access on the host; protected content and sites that mpv cannot play are not supported.

The host streams up to 720p at 30 fps. Smaller sources and slower frame rates keep their original size and cadence. H.264 video is capped at 2.4 Mbps and AAC audio runs at 128 kbps. A short guest buffer smooths out uneven delivery and puts guests a few seconds behind the host.

The room follows the host's play/pause state, position, playback speed, selected audio track, and both subtitle selections. **Playback controls** exposes speeds from 0.25× to 4×, the host's available audio/subtitle tracks, and independent subtitle visibility, delay, and position. With **Guest controls** on, guest changes update the host and the other guests. With it off, playback remains under host control. Volume, mute, and fullscreen are local to each guest.

Primary and secondary text subtitles can appear together, including embedded tracks and external text subtitles already loaded by the host. Each track has its own selection, timing, visibility, and position. Guests receive a small rolling text buffer through the room; the source subtitle file and server credentials stay on the host. Text from formats such as SRT, WebVTT, and ASS is shared as plain text. ASS styling, animation, positioning inside the subtitle document, and bitmap subtitles are not reproduced.

The guest video window supports Space/P for play/pause, Left/Right for five-second seeks, Up/Down for minute seeks, `[`/`]` for playback speed, and Backspace for normal speed. `#` cycles audio; J cycles primary subtitles and Shift+J cycles secondary subtitles. V and Shift+V toggle primary and secondary visibility. Z/X adjust primary timing by 0.1 seconds; Ctrl+Z/Ctrl+X adjust secondary timing. The room's controls show the complete available track list. The video window's native subtitle selector can switch or disable the two currently shared text tracks.

Live rooms disable seeking. When a live room resumes, the host and guests return to the live edge. A speed or audio-track change restarts the shared encoder at the host's current source position; the guest window stays open while the new stream buffers.

Guests can use **Video window** in the room to bring the open video window back
into view. Local volume stays in the room footer.

## Connections

The public relays are shared, rate-limited, and intended for development and testing. They have no uptime guarantee. A short delivery gap can play through the current buffer. If the connection stays down, the guest reconnects and returns to the stream. The room times out after 90 seconds.

## Bundling the transport

Build on each target platform with Python 3.10+ and PyInstaller. The builder verifies a pinned Dumbpipe archive and includes it in the executable. No separate Python or Iroh installation is needed on a packaged player's machine. Hosting requires FFmpeg with AAC audio and H.264 video encoding, shipped with Windows Full or available on the player's PATH. Website playback uses mpv's normal URL support, including yt-dlp where required.

```sh
python -m pip install pyinstaller==6.22.3
python tools/build_jams_peer.py --output /path/to/output
```

The **Build Jams peers** workflow builds on Ubuntu 22.04 and Windows with Python 3.12. Run it manually or push a `build/jams-peer-*` branch. Each platform artifact contains its executable, `jams-licenses`, a source/build record and checksums. Verify the recorded source revision and file hashes before placing a rebuilt helper in the application. Restore the Linux executable permission if the artifact download does not retain it.

Include `kairo-jams-peer.exe` on Windows or `kairo-jams-peer` on Linux under `kairo-modules/system/assets/`. Include the generated `jams-licenses/` directory with the distribution. With `KAIRO_JAMS_TEST_PEER` set to the packaged helper, the Jams regression test also exercises normal Start and Join through Iroh. The original loopback room protocol test can run independently.

```sh
python -m unittest discover -s tests -p test_jams.py -v
```

`tools/kairo_jam_relay.py` also supports standalone loopback tests. Developers can set `KAIRO_JAMS_RELAY` to that test origin to run the original HTTP transport.
