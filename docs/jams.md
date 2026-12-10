# KAIRO Jams (preview)

Open **Online media → Jams**. **Start Jam** uses the shared relay when the build includes one. The host and guests only need KAIRO. Start a local audio track, then **Copy invite**. Your guest opens **Join Jam** and pastes the full link. Keep the invite private. Anyone who has it can listen and use the queue permissions you enable.

Only the host controls playback. **Interactive queue** begins Off for every new room. When On, guests can select a shared queue row to replay that track at the end of the queue or move upcoming tracks. Guest edits affect the host's live queue. The Jam shares the titles and audio of tracks the host already queued. Starting a guest session pauses local playback, which stays paused when the guest leaves.

The player needs curl and mpv. Hosting also needs FFmpeg with its AAC encoder. The stream uses short audio segments, so there is a small delay. This preview streams local audio files at normal speed. Closing a room ends the invite, and a dropped host has 45 seconds to return before the room expires.

## Shared relay deployment

`tools/jams-worker` contains the public Worker and its in-memory room service. Install Wrangler, then run `npx wrangler deploy --config tools/jams-worker/wrangler.toml` from the checkout. Once the deployed HTTPS endpoint passes an audio test, include the URL in `kairo-modules/system/assets/jams-relay-url.txt` for builds that should use it. Never put the deployment claim link or Cloudflare credentials in that file.

The Worker limits active rooms and room creation requests. Audio segments are held briefly in memory and responses are marked non-cacheable.

## Self-hosting

Run one relay process with Python 3.10 or newer. Rooms and playback buffers live in memory, so restarting the relay ends active Jams.

```sh
python3 tools/kairo_jam_relay.py --bind 127.0.0.1 --port 8785
```

Expose it at the root of a dedicated HTTPS hostname through a reverse proxy or an outbound tunnel. Forward requests under `/api/jams/`, preserve the request method and body, honor `Cache-Control: no-store`, and disable access logging for these paths because room keys are in the URLs. If offering public hosting, apply rate limits to anonymous POSTs at `/api/jams/rooms`. The relay keeps up to 12 active rooms and a short audio buffer in memory.

On the hosting player, optionally set `relay=https://your-relay.example` in `script-opts/kairo_jams.conf`. Invitees only need the invite. Both players make outbound requests. No player needs an inbound listener or router port forwarding. For a loopback-only test enter `http://127.0.0.1:8785` instead. Development builds without a bundled relay can use the configured URL or ask the host for one.
