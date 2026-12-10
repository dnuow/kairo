# Jams and Watch Together

Music **Jams** and **Watch Together** have separate lobbies. To share music, open **Music player → Jams → Start Jam**, then **Copy invite**. Your friend chooses **Join Jam** in the music lobby and pastes the invite. Watch Together uses **Start watching** and **Join room** instead. Keep invites private. People with an invite can join its room and use the permissions you enable. Current builds use short `KJ2-` invite codes and also accept the original invite format.

Jams uses Iroh to connect directly where possible and automatically uses a public relay when the network prevents a direct connection. The Windows and Linux x86-64 packages include the transport. Neither player needs an account, a relay URL, or port forwarding. [Iroh public hosting](https://www.iroh.computer/services/hosting)

## Music Jams

The host controls playback by default. With **Interactive** on, guests can also pause, resume, seek, and change tracks from Music. They can repeat a shared track, move upcoming tracks or use **Add a track** to share a local audio file. KAIRO sends a temporary AAC copy directly to the host's Jam. It joins the shared queue once the transfer completes and can then play even if the guest leaves. Copies stay outside the Library and are removed when the Jam ends or the active track finishes.

The room display shows how many guests are connected, including when audio is paused. Guests see the host's track, artist, album, artwork and playback position in Music. Audio can trail the host's clock briefly while it buffers. Guests can adjust their own listening volume in the room or in Music. Local playback is paused while listening to another Jam.

## Watch Together

Start playback of a local video or a supported web video in the host's player. Choose **Watch Together** in the top playback bar, then **Start watching** and **Copy invite**. Guests choose **Online media → Watch Together → Join room** and paste the invite. They watch in a separate KAIRO playback window. Video rooms have their own playback status, timeline, guest controls and room actions; the shared music queue and **Add a track** belong to Jams. Update both players to 0.6.14 for web-video rooms.

Web sources must already play in the host's mpv session. KAIRO uses the resolved media source, including separate video/audio inputs and request headers when needed, to create the room's stream. Source URLs and request headers stay on the host. Guests receive the shared video stream through the room. Website playback may require a working yt-dlp installation and access on the host; protected content and sites that mpv cannot play are not supported.

The host shares up to 1080p with audio and preserves the source frame rate, including 60 fps and higher. Smaller sources are not upscaled, and frames are not duplicated to inflate the rate. H.264 quality encoding uses CRF 18 with a 48 Mbps video bitrate ceiling; audio uses AAC at 192 kbps. Real-time sharing depends on the host's encoding capacity and upload bandwidth, especially at high frame rates. Guests remain a few seconds behind the host while the stream buffers.

With **Guest controls** on, guests can pause, resume, and seek seekable videos. Live rooms disable seeking. When a live room resumes, the host and guests return to the live edge. Separate subtitle tracks are not shared.

## Connections

The public relays are shared, rate-limited, and intended for development and testing. They have no uptime guarantee. A dropped guest stops playback while reconnecting and times out after 90 seconds if it cannot return.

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
