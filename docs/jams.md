# KAIRO Jams

Open **Music player → Jams → Start Jam**, then **Copy invite**. Your friend opens **Join Jam** and pastes the invite. Keep it private. People with the invite can hear the Jam and use the queue permissions you enable. Both players need an updated build for the shorter `KJ2-` invite codes. Current builds also accept the original invite format.

Jams uses Iroh to connect directly where possible and automatically uses a public relay when the network prevents a direct connection. The Windows and Linux x86-64 packages include the transport. Neither player needs an account, a relay URL, or port forwarding. [Iroh public hosting](https://www.iroh.computer/services/hosting)

The host controls playback by default. With **Interactive** on, guests can also pause, resume, seek, and change tracks from Music. They can repeat a shared track, move upcoming tracks or use **Add a track** to share a local audio file. Both KAIRO copies need the playback controls update. KAIRO sends a temporary AAC copy directly to the host's Jam. It joins the shared queue once the transfer completes and can then play even if the guest leaves. Copies stay outside the Library and are cleaned up when the Jam ends or the active track finishes.

To watch together, open a local video and select **Watch Together** in the top playback bar. Jams opens with **Watch Together** selected. Activate it, then copy the invite. Guests join with the same invite flow and watch in a separate KAIRO playback window. The host shares up to 480p at 24 fps with the first audio track. When **Interactive** is on, guests can use the room's Play/Pause button and timeline. Guests stay a few seconds behind live playback as the stream buffers. Web video and separate subtitle tracks are outside the first version. Both copies need the Watch Together update.

The room display shows how many guests are connected, including when audio is paused. Guests see the host's track, artist, album, artwork and playback position in Music. Audio can trail the host's clock briefly while it buffers. Guests can adjust their own listening volume in the room or in Music. Local playback is paused while listening to another Jam.

The public relays are shared, rate-limited, and intended for development and testing. They have no uptime guarantee. A dropped guest stops playback while reconnecting and times out after 90 seconds if it cannot return.

## Bundling the transport

Build on each target platform with Python 3.10+ and PyInstaller. The builder verifies a pinned Dumbpipe archive and includes it in the executable. No separate Python or Iroh installation is needed on a packaged player's machine. Hosting uses the FFmpeg AAC encoder shipped with KAIRO or available on the player's PATH.

```sh
python -m pip install pyinstaller==6.22.3
python tools/build_jams_peer.py --output /path/to/output
```

Include `kairo-jams-peer.exe` on Windows or `kairo-jams-peer` on Linux under `kairo-modules/system/assets/`. Include the generated `jams-licenses/` directory with the distribution. With `KAIRO_JAMS_TEST_PEER` set to the packaged helper, the Jams regression test also exercises normal Start and Join through Iroh. The original loopback room protocol test can run independently.

```sh
python -m unittest discover -s tests -p test_jams.py -v
```

`tools/kairo_jam_relay.py` also supports standalone loopback tests. Developers can set `KAIRO_JAMS_RELAY` to that test origin to run the original HTTP transport.
