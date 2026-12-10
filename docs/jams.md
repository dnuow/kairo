# KAIRO Jams

Open **Online media → Jams → Start Jam**, then **Copy invite**. Your friend opens **Join Jam** and pastes the invite. Keep it private. People with the invite can hear the Jam and use the queue permissions you enable.

Jams uses Iroh to connect directly where possible and automatically uses a public relay when the network prevents a direct connection. The preview includes the transport. Neither player needs an account, a relay URL, or router setup. The included Dumbpipe build has Iroh port mapping disabled at compile time. [Iroh public hosting](https://www.iroh.computer/services/hosting)

The host controls playback. **Interactive queue** starts Off. Turn it on to let guests add another copy of a shared track or move upcoming tracks. Guests see the shared titles and hear the current local audio. They can reconnect with the same invite while the Jam is open. Local playback is paused while listening to another Jam.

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
