# Jams and Watch Together

Music **Jams** and **Watch Together** have separate lobbies. To share music, open **Music player → Jams → Start Jam**, then **Copy invite**. Your friend chooses **Join Jam** in the music lobby and pastes the invite. Watch Together uses **Start watching** and **Join room** instead. Keep invites private. People with an invite can join its room and, in a Music Jam, use the permissions you enable. KAIRO uses `KJ2-` Iroh invites and accepts the original invite format.

Jams uses Iroh. Iroh tries a direct connection first and uses its relay when needed. Windows users can set `KAIRO_JAMS_DIRECT=0` before starting KAIRO to use the outbound relay without opening UDP listeners on the local network. The Windows and Linux x86-64 packages include the transport. Neither player needs an account, a relay URL, or port forwarding. [Iroh public hosting](https://www.iroh.computer/services/hosting)

## Invite someone in a browser

In **Music Jams** or **Watch Together**, choose **Host on web**, then **Copy invite**. Your friend opens the link and presses **Join**. They can also paste it into [Jams & Watch Together](https://relay.wound.jp.net/) or KAIRO. A regular `KJ2-` invite needs the desktop player.

Already hosting an Iroh room? Choose **Switch to web** in the room, confirm, then **Copy invite**. Your local playback and queue continue. Guests must rejoin with the new link. Canceling before the switch keeps the Iroh room open.

Web rooms send playback, room details, shared queue titles and artwork through the hosted relay. Everyone with the link has guest access. Send it privately and end the room when you finish. The browser follows the host's playback and has its own volume control. Use the desktop player for interactive queue controls. Choose the regular **Start Jam** option for original track sharing and lossless playback.

## Music Jams

The host controls playback by default. With **Interactive** on, guests can also pause, resume, seek, and change tracks from Music. They can select a track to play, drag or remove tracks in the shared queue, and open the Library with **Add track**. Select a local track to play it for everyone after upload. **Add to queue** keeps the current song playing. **Back to Jam** returns to Music. Moving the current track preserves playback. Removing it advances to the next track when one is available. When a guest queues a local track, KAIRO sends the source audio to the host without re-encoding it. It joins the shared queue once the transfer completes and can then play even if the guest leaves. Copies stay outside the Library and are removed when the Jam ends or the active track finishes.

Music Jams use the original audio when a local track copy is ready. Updated desktop peers can also stream decoded samples directly, including Audio CDs. Look for **Lossless PCM** in guest audio diagnostics. A CD uses 16-bit stereo at 44.1 kHz, about 1.41 Mbps per guest. Mono and stereo PCM streaming supports 8–96 kHz with 16-bit, 32-bit or single-precision float samples. This preserves the decoded signal. Lossy recordings retain their original limitations, and volume, effects and the output device can change what you hear.

If the PCM stream stalls, KAIRO retries with 320 kbps stereo AAC at 48 kHz. Older peers, unsupported live formats and hosted relay streams also use AAC. **Reconnect audio** retries the best available source.

On Windows, Audio CD artwork comes from the Cover Art Archive. If a cover is missing or MusicBrainz is unavailable, KAIRO can send the artist and album title to the iTunes catalog for a matching cover. It caches the image for the disc and shares it with Jam guests. Turning off thumbnails disables these artwork requests.

The room display shows how many guests are connected, including when audio is paused. Joining a Music Jam opens the regular Music player with the host's track, artwork, shared queue and playback position. Guests can adjust their own listening volume. Audio can trail the host's clock briefly while it buffers. KAIRO plays the guest stream in the main player. When you leave, it restores your previous queue and position with playback paused.

If the clock moves but you hear nothing, check mute, volume and your selected output first. **Reconnect audio** in the Jam reopens the current song without leaving the room. The Activity log shows whether the decoder opened, the output became available and the playback clock advanced. To compare with the older helper player, set `native_music=no` in `script-opts/kairo_jams.conf` and restart KAIRO.

To share a music link, play it in **Online media**, then open **Jams**. KAIRO automatically syncs seekable public tracks from supported yt-dlp sites such as SoundCloud and Bandcamp. Other supported sources use a stream from the host. Live streams do not support seeking.

KAIRO prepares temporary copies of eligible local songs and can fetch the next song while you listen. A cached copy plays from disk with synchronized controls. If the current copy is ready on the host, guests can also start it over HTTP while bytes are still arriving and seek in the same player. KAIRO keeps at most two copies of up to 64 MiB each and removes them when they leave the current and next queue slots or when you leave the room. Guests can listen to the buffered stream while a copy downloads.

In Music, use **Room** for the invitation and connection status. With LRCLIB enabled, each guest can see lyrics matched to the shared track when lyrics are available.

## Watch Together

Start playback of a local video or a supported web video in the host's player. Choose **Watch Together** in the top playback bar, then **Start watching** and **Copy invite**. Guests choose **Online media → Watch Together → Join room** and paste the invite. Update both players to the current release.

The video plays in the main KAIRO window. Use the regular playback bar, timeline, keyboard shortcuts, fullscreen, and audio/subtitle menus. **Room** opens invitations, connection status and quality. **Return to video** closes that panel. Music Jams retains its own lobby and shared Music queue.

KAIRO automatically syncs eligible public videos recognized by yt-dlp. Each guest's
player opens the original page at its own quality and follows the host's position,
pause, and speed. On first use KAIRO asks the guest to approve the site. The
approval is saved in the guest's KAIRO profile for both Watch Together and Music
Jams, including future rooms. Guests need access to the same media and a current
KAIRO build. Local files and sources that are ineligible for URL sync use a stream
from the host.

If a video link fails twice, the guest can choose **Retry link** in Room. The host can also choose **Room → Stream video** to send the current video to everyone from the host player. The next eligible video returns to direct playback.

### Shared playback

The room follows play/pause, source position, playback speed, previous/next video, audio selection, and both subtitle selections. The host controls these settings. Guests see the room’s current playback and track selections. Volume, mute, output device, fullscreen, and video processing remain personal.

A guest reports its buffer position and readiness. A seekable host can briefly hold its frame after initial loading, a large seek, or starvation so the guest can catch up. The wait is bounded; a guest that remains unavailable does not hold the host indefinitely. Small clock differences use temporary speed correction, while large differences seek to the shared source position. The timeline shows source time, including an immediate preview of the position being dragged.

Pause/resume keeps the guest's current player and frame. A seek or a change that needs a different encoded stream loads it in the same window. Reconnecting also uses that window. Leaving a room restores the guest's prior local queue, current item, and position **paused**. Temporary room addresses are excluded from History, Favorites, and Bookmarks.

### Quality

When a host needs to send video, KAIRO tests NVIDIA NVENC, Intel Quick Sync and AMD AMF in that order. It uses the first encoder that can encode a few test frames. The check runs once per Watch Together room and uses synthetic frames. If no encoder works or the selected hardware fails, the host switches to CPU encoding (libx264). A switch during playback can briefly interrupt the stream.

Open **Activity log** on the host and look for **Encoder started**. The encoder name is `h264_nvenc`, `h264_qsv`, `h264_amf` or `libx264`. Menu acceleration and video decoding are separate settings. Guests do not need a matching GPU.

**Settings → Integrations → Watch Together quality** defaults to **Auto**. Auto starts at High, steps down after sustained network, encoding, or buffering pressure, and waits for a sustained recovery before stepping up. A brief stall does not immediately change quality. The room reports the applied tier.

When guests repeatedly run out of video, Auto also reduces the video bitrate ceiling using the recently encoded stream. This lets it adapt below a tier's nominal limit while retaining that tier's picture size and frame rate. After stable playback, it raises a reduced ceiling in small steps. Choosing a fixed tier keeps that preset's limits; Auto is the appropriate choice when the connection cannot sustain them.

| Tier | Maximum picture size | Frame rate | CPU CRF / video ceiling | AAC audio |
| --- | --- | --- | --- | --- |
| High | 1920 × 1080 | Source | 18 / 48 Mbps | 192 kbps |
| Balanced | 1920 × 1080 | Source | 20 / 20 Mbps | 192 kbps |
| Low | 1280 × 720 | Source | 22 / 8 Mbps | 160 kbps |
| Economy | 854 × 480 | Up to 30 fps | 24 / 3 Mbps | 128 kbps |

The table gives each preset's maximum bitrate; actual usage depends on the source. Smaller sources keep their original size. The first three tiers preserve source cadence, including 60 fps and higher; they do not synthesize extra frames. A fixed tier disables automatic tier and bitrate-limit changes. The stream uses short segments and a bounded rolling window; sustained quality still depends on the host's encoding speed and the route to each guest.

### Web and server sources

Web sources must already play in the host's mpv session. KAIRO uses the resolved media source, including separate video/audio inputs and request headers when needed, to create the room's stream. Source URLs and request headers stay on the host. Guests receive the shared video stream through the room. Website playback may require yt-dlp and access on the host; protected content and sites that mpv cannot play are not supported.

Live rooms disable seeking and do not wait on the seekable-room readiness barrier. When a live room resumes, it returns to the live edge.

### Both subtitle tracks

Primary and secondary text subtitles can appear together, including embedded tracks and external text subtitles already loaded by the host. Each track has its own selection, timing, visibility, and position. Open the regular **Subtitles** menu for the host's available tracks and the second-track controls. For local video, updated hosts send the selected ASS or SSA track's dialogue and layout to the room, including lines beyond the current scene. Guests render the text locally so signs can follow the picture. Fonts are not transferred, so spacing can vary. Switch off a track before hosting if you do not want to share it.

The room falls back to rolling text cues for older clients, unsupported tracks or layouts over 2 MiB. SRT and WebVTT use the same text path. Bitmap subtitles are unsupported.

Normal KAIRO playback shortcuts work in the room. Space/P controls play/pause; Left/Right seeks; `[`/`]` changes speed; Backspace restores normal speed. `#` cycles audio, J cycles primary subtitles, and Shift+J cycles secondary subtitles. V and Shift+V toggle visibility. Z/X adjusts primary timing by 0.1 seconds; Ctrl+Z/Ctrl+X adjusts secondary timing. Track menus show the full shared catalog. Volume and fullscreen shortcuts remain local.

## Connections

For a seekable stream the host normally waits for 600 ms of buffered video. Each distinct underrun adds 300 ms of recovery margin up to 1.5 seconds. Stable playback removes one step every 20 seconds. After four seconds of waiting, the extra margin is released. The existing eight-second ceiling and live playback behavior are unchanged. The room shows how many guests are ready and the minimum buffer. Guests can see their buffer, state-request round trip and signed position error relative to the expected room clock. A positive value means the guest is ahead.

Music Jams can stage the next local item first when joining late in a track. During a pause, a guest with an announced next copy can start preparing it before the current listener is ready. Only the current and next copies are retained.

The public relays are shared, rate-limited, and intended for development and testing. They have no uptime guarantee. A short delivery gap can play through the current buffer. If the connection stays down, the guest reconnects and returns to the stream. The room times out after 90 seconds.

On Windows the bundled Iroh transport runs from a stable path under `%LOCALAPPDATA%\KAIRO\transports`.

### Windows startup problems

Hosting and joining both use `kairo-jams-peer.exe`, which starts the Iroh transport (`dumbpipe.exe`). KAIRO retries once if the helper reports a temporary Windows file lock before the room opens.

If a component is missing or security software blocked startup, check your antivirus history at the time of the failure. For Microsoft Defender, open **Windows Security → Virus & threat protection → Protection history**. A missing file alone does not establish that antivirus removed it.

For a suspected false positive, report the antivirus product, detection name, affected filename and KAIRO version. Omit invite codes, personal paths and unrelated history. Keep protection enabled during review.

## Bundling the transport

Build on each target platform with Python 3.10+ and PyInstaller. The builder verifies a pinned Dumbpipe archive and includes it in the executable. No separate Python or Iroh installation is needed on a packaged player's machine. Hosting requires FFmpeg with AAC audio and H.264 video encoding, shipped with Windows Full or available on the player's PATH. Website playback uses mpv's normal URL support, including yt-dlp where required.

```sh
python -m pip install pyinstaller==6.22.3 "truststore==0.10.5; sys_platform == 'win32'"
python tools/build_jams_peer.py --output /path/to/output
```

The **Build media helpers** workflow builds on Ubuntu 22.04 and Windows with Python 3.12. Run it manually or push a `build/jams-peer-*` branch. Each platform artifact contains its executable, `jams-licenses`, a source/build record and checksums. Verify the recorded source revision and file hashes before placing a rebuilt helper in the application. Restore the Linux executable permission if the artifact download does not retain it.

Include `kairo-jams-peer.exe` on Windows or `kairo-jams-peer` on Linux under `kairo-modules/system/assets/`, with its matching `.build.json` record. Release packaging verifies the recorded source inputs and executable hash. Include the generated `jams-licenses/` directory with the distribution. With `KAIRO_JAMS_TEST_PEER` set to the packaged helper, the Jams regression test also exercises normal Start and Join through Iroh. The original loopback room protocol test can run independently.

```sh
python -m unittest discover -s tests -p test_jams.py -v
```

`tools/kairo_jam_relay.py` also supports standalone loopback tests. Developers can set `KAIRO_JAMS_RELAY` to that test origin to run the original HTTP transport.

## Windows build signing

Windows builds can use Authenticode when the build account has a trusted code signing certificate with a private key in its personal certificate store and Windows SDK SignTool installed. Set KAIRO_SIGN_THUMBPRINT to its 40-digit certificate thumbprint and KAIRO_TIMESTAMP_URL to the HTTPS RFC 3161 timestamp endpoint on the signing machine. Keep the private key outside the repository. The helper builder signs before recording hashes. The release workflow signs compiled Windows installers before staging checksums. Both operations run SignTool verification and stop on errors if a thumbprint is configured.

Unprovisioned machines still build unsigned packages. The standard GitHub runners currently have no publisher certificate configured. The third-party Iroh transport is verified against the pinned archive digest and retains its upstream signature status.
