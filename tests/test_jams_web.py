"""Play web video and native-cadence Watch Together fixtures in isolated players."""
from array import array
from contextlib import contextmanager
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import Request, urlopen

from test_jams import MPV, api, make_tone, player, wait_until
from tools.kairo_jam_relay import Handler, MAX_VIDEO_SEGMENT, Relay

FFMPEG = shutil.which("ffmpeg")


@contextmanager
def relay_server(handler=Handler):
    with Relay(("127.0.0.1", 0)) as relay:
        relay.RequestHandlerClass = handler
        worker = threading.Thread(target=relay.serve_forever, daemon=True)
        worker.start()
        try:
            yield relay, f"http://127.0.0.1:{relay.server_port}"
        finally:
            relay.shutdown()
            worker.join()


class MediaServer(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self, mounts, rules=None):
        self.mounts, self.rules = mounts, rules or {}
        self.requests = []
        self.fail_prefixes = set()
        super().__init__(("127.0.0.1", 0), MediaHandler)

    @property
    def base(self):
        return f"http://127.0.0.1:{self.server_port}"


class MediaHandler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_HEAD(self):
        self.serve(False)

    def do_GET(self):
        self.serve(True)

    def serve(self, send_body):
        path = urlsplit(self.path).path
        headers = {key.lower(): value for key, value in self.headers.items()}
        self.server.requests.append({"path": path, "headers": headers})
        rules = self.server.rules.get(path)
        if rules is None:
            rules = next((rule for prefix, rule in self.server.rules.items()
                          if prefix.endswith("/") and path.startswith(prefix)), None)
        if any(path.startswith(prefix) for prefix in self.server.fail_prefixes):
            self.send_error(403)
            return
        if rules and not any(all(headers.get(key.lower()) == value for key, value in rule.items()) for rule in rules):
            self.send_error(403)
            return
        target = None
        for prefix, mount in self.server.mounts.items():
            if path == prefix:
                target = mount
                break
            if prefix.endswith("/") and path.startswith(prefix):
                relative = Path(path[len(prefix):])
                if not relative.is_absolute() and ".." not in relative.parts:
                    target = mount / relative
                    break
        if target is None or not target.is_file():
            self.send_error(404)
            return
        data = target.read_bytes()
        start, end, status = 0, len(data) - 1, 200
        requested = self.headers.get("Range")
        if requested:
            match = re.fullmatch(r"bytes=(\d+)-(\d*)", requested)
            if not match:
                self.send_error(416)
                return
            start = int(match[1])
            if match[2]:
                end = min(end, int(match[2]))
            if start > end:
                self.send_error(416)
                return
            status = 206
        mime = {".mp4": "video/mp4", ".m4a": "audio/mp4", ".m3u8": "application/vnd.apple.mpegurl",
                ".ts": "video/mp2t", ".html": "text/html"}.get(target.suffix, "application/octet-stream")
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
        self.end_headers()
        if send_body:
            try:
                self.wfile.write(data[start:end + 1])
            except (BrokenPipeError, ConnectionResetError):
                pass


@contextmanager
def media_server(mounts, rules=None):
    with MediaServer(mounts, rules) as server:
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            yield server
        finally:
            server.shutdown()
            worker.join()


def make_video(path, dimensions="640x360", fps="24", seconds="90", noisy=False):
    source = f"testsrc2=size={dimensions}:rate={fps}"
    if noisy:
        source += ",noise=alls=6:allf=t+u"
    subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", source,
                    "-f", "lavfi", "-i", "sine=frequency=440", "-t", seconds,
                    "-threads", "4", "-c:v", "libx264", "-preset", "ultrafast", "-crf", "10",
                    "-g", str(round(float(fps.split('/')[0]) / float(fps.split('/')[1]) if '/' in fps else float(fps))),
                    "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", str(path)],
                   check=True, timeout=120)


def read_json(path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        # A Windows writer can briefly hold the probe open without sharing reads.
        # The caller's bounded wait still reports a persistent read failure.
        return None


def watch_source_position(state, decoded):
    clock = state.get("clock") or {}
    values = (decoded.get("time-pos"), decoded.get("demuxer-start-time"),
              clock.get("offset"), clock.get("source_start"))
    if not all(type(value) in (int, float) and math.isfinite(value) for value in values):
        return None
    position, start, offset, source = values
    return position + start - offset / 1000 + source / 1000


def wait_for_watch_playback(guest, url, label, timeout=25):
    """Require fresh decoded progress in the current shared presentation."""
    baseline = None

    def advancing():
        nonlocal baseline
        state = api(url + "/state")
        decoded = read_json(guest / "subtitle-state-1") or {}
        position = decoded.get("time-pos")
        epoch = state.get("epoch")
        current = decoded.get("path", "")
        if not decoded:
            return None
        if (state.get("status") != "playing" or decoded.get("pause") is not False
                or (state.get("clock") or {}).get("paused") is not False
                or not epoch or not current.endswith("/audio/" + str(epoch) + "/live.m3u8")
                or type(position) not in (int, float) or not math.isfinite(position)):
            baseline = None
            return None
        if baseline is None or baseline[:2] != (epoch, current):
            baseline = epoch, current, position
            return None
        return (state, decoded) if position > baseline[2] + .5 else None

    return wait_until(advancing, label, timeout)


def assert_watch_pause_resume(test, host, guest, url):
    state, decoded = wait_for_watch_playback(guest, url, "guest decoded playback is ready")
    epoch, stream = state["epoch"], decoded["path"]
    main_pid = (guest / "native-watch-player").read_text().strip()
    test.assertTrue(main_pid.isdigit() and int(main_pid) > 0, "The native main player was not identified")
    loads = len(list(guest.glob("video-info-1-*")))
    test.assertFalse(state["interactive"], "Watch playback must remain host-controlled")
    (host / "pause").touch()

    def paused_on_shared_frame():
        state = api(url + "/state")
        decoded = read_json(guest / "subtitle-state-1") or {}
        clock = state.get("clock") or {}
        source = watch_source_position(state, decoded)
        target = clock.get("presentation_position")
        return decoded if (state.get("status") == "paused" and state.get("epoch") == epoch
                           and decoded.get("pause") is True and clock.get("paused") is True
                           and decoded.get("path") == stream and source is not None
                           and type(target) in (int, float) and abs(source - target / 1000) < .15) else None

    paused = wait_until(paused_on_shared_frame, "guest paused on the shared source frame")
    time.sleep(.8)
    # The probe rewrites this file in place. Retry only an unreadable
    # snapshot. A decoded pause=False must fail on the first observation.
    held = wait_until(lambda: read_json(guest / "subtitle-state-1"),
                      "readable held-frame snapshot", 1)
    test.assertIs(held.get("pause"), True, "The native guest did not remain paused")
    test.assertIsNotNone(held.get("time-pos"), "The paused decoder position is unavailable")
    test.assertLess(abs(held["time-pos"] - paused["time-pos"]), .15, "Decoded video advanced while paused")
    test.assertEqual(api(url + "/state")["epoch"], epoch, "Pause replaced the buffered stream")
    (host / "resume").touch()
    state, resumed = wait_for_watch_playback(guest, url, "guest decoded video advances after resume")
    test.assertGreater(resumed["time-pos"], paused["time-pos"] + .5)
    test.assertEqual(state["epoch"], epoch, "Resume replaced the buffered stream")
    test.assertTrue(resumed["path"] == stream, "Resume loaded another stream")
    test.assertEqual(len(list(guest.glob("video-info-1-*"))), loads, "Pause/resume reloaded the native decoder")
    test.assertEqual((guest / "native-watch-player").read_text().strip(), main_pid)
    test.assertFalse(list(guest.glob("listener-*.log")), "Watch spawned a separate guest player")
    return epoch, main_pid


def host_snapshot(host, number):
    (host / f"capture-state-{number}").touch()
    return wait_until(lambda: read_json(host / f"host-state-{number}"), "host state capture")


def assert_private_state(test, state, values):
    rendered = json.dumps(state, ensure_ascii=False)
    for value in values:
        test.assertNotIn(value, rendered, "The room state exposed source credentials or addresses")


def verify_audio_tone(test, url, state, selected=440, unselected=880):
    # Slice decoded audio, independent of live HLS's nonzero packet timestamps.
    # FFmpeg 9 can otherwise reach -t before emitting any PCM samples.
    result = subprocess.run([FFMPEG, "-v", "warning", "-nostdin", "-i",
                             url + f"/audio/{state['epoch']}/live.m3u8",
                             "-af", "asetpts=PTS-STARTPTS", "-t", "0.5", "-vn",
                             "-ac", "1", "-ar", "8000", "-f", "s16le", "-"],
                            capture_output=True, timeout=20)
    diagnostic = result.stderr.decode(errors="replace")[-2000:]
    test.assertEqual(result.returncode, 0, diagnostic)
    samples = array("h", result.stdout)
    test.assertGreater(len(samples), 2000, diagnostic)
    def power(hz):
        real = sum(value * math.cos(2 * math.pi * hz * n / 8000) for n, value in enumerate(samples))
        imaginary = sum(value * math.sin(2 * math.pi * hz * n / 8000) for n, value in enumerate(samples))
        return real * real + imaginary * imaginary
    test.assertGreater(power(selected), power(unselected) * 5, "The guest heard an unselected audio rendition")


@unittest.skipUnless(MPV and FFMPEG and shutil.which("curl"), "mpv, FFmpeg and curl required")
class WebMusicJam(unittest.TestCase):
    def test_soundcloud_audio_is_shared_without_exposing_its_source(self):
        page = "https://api-v2.soundcloud.com/tracks/1234?secret_token=fixture-track-key"
        secret = "soundcloud-fixture-playback-token"
        with tempfile.TemporaryDirectory(prefix="kairo-soundcloud-jam-") as tmp:
            root = Path(tmp)
            tone, vod = root / "tone.wav", root / "audio"
            vod.mkdir()
            make_tone(tone, 440, 55)
            subprocess.run([FFMPEG, "-nostdin", "-v", "error", "-i", str(tone), "-c:a", "aac",
                            "-f", "hls", "-hls_time", "1", "-hls_list_size", "0", "-hls_playlist_type", "vod",
                            str(vod / "index.m3u8")], check=True, timeout=30)
            with media_server({"/audio/": vod}, {"/audio/": [{"X-Playback-Key": secret}]}) as server, \
                    relay_server() as (_, relay):
                media = server.base + "/audio/index.m3u8"
                setup = root / "source.json"
                setup.write_text(json.dumps({"url": page, "opened_url": media, "title": "Fixture track",
                    "headers": ["X-Playback-Key: " + secret], "metadata": {
                        "id": "fixture", "title": "Fixture track", "webpage_url": page, "url": media,
                        "protocol": "m3u8_native", "acodec": "aac", "vcodec": "none",
                        "http_headers": {"X-Playback-Key": secret}}}), encoding="utf-8")
                host, guest = root / "host", root / "guest"
                with player(host, "host", JAM_RELAY=relay, JAM_SOURCE_URL=page, JAM_SOURCE_SETUP=str(setup)):
                    wait_until((host / "invite").exists, "host streaming SoundCloud in a Music Jam", 25)
                    with player(guest, "guest", JAM_INVITE=(host / "invite").read_text()):
                        wait_until((guest / "decoded-1").exists, "guest decoding the SoundCloud track", 25)
                        wait_until((guest / "room-ui").exists, "guest Music player navigation")
                        room_url = (guest / "guest-url").read_text()
                        state = api(room_url + "/state")
                        self.assertEqual(state["status"], "playing")
                        self.assertEqual(state["track"]["title"], "Fixture track")
                        self.assertEqual(state["queue"][0]["place"], "current")
                        assert_private_state(self, state, [page, "fixture-track-key", server.base, secret])

    def test_music_jam_streams_only_audio_from_a_direct_web_video(self):
        with tempfile.TemporaryDirectory(prefix="kairo-web-audio-jam-") as tmp:
            root = Path(tmp)
            clip = root / "music.mp4"
            make_video(clip, dimensions="320x180", seconds="45")
            with media_server({"/music.mp4": clip}) as server, relay_server() as (_, relay):
                source = server.base + "/music.mp4"
                host, guest = root / "host", root / "guest"
                with player(host, "host", JAM_RELAY=relay, JAM_SOURCE_URL=source):
                    wait_until((host / "invite").exists, "host sharing audio from the web link", 25)
                    with player(guest, "guest", JAM_INVITE=(host / "invite").read_text()):
                        wait_until((guest / "decoded-1").exists, "guest decoding audio from the web link", 25)
                        wait_until((guest / "room-ui").exists, "guest Music player navigation")
                        state = api((guest / "guest-url").read_text() + "/state")
                        self.assertEqual(state["status"], "playing")
                        self.assertTrue(state["track"]["can_seek"])
                        self.assertFalse(state["track"]["live"])
                        encoder = read_json(host / "encoder-1")
                        self.assertIn("-vn", encoder)
                        self.assertEqual(encoder.count("-i"), 1)
                        assert_private_state(self, state, [source, server.base])


@unittest.skipUnless(MPV and FFMPEG and shutil.which("curl"), "mpv, FFmpeg and curl required")
class WebWatch(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixture = tempfile.TemporaryDirectory(prefix="kairo-web-media-")
        cls.media = Path(cls.fixture.name)
        cls.clip = cls.media / "source.mp4"
        make_video(cls.clip)
        cls.vod = cls.media / "vod"
        cls.vod.mkdir()
        subprocess.run([FFMPEG, "-v", "error", "-i", str(cls.clip), "-c", "copy", "-f", "hls",
                        "-hls_time", "1", "-hls_list_size", "0", "-hls_playlist_type", "vod",
                        str(cls.vod / "index.m3u8")], check=True, timeout=30)

    @classmethod
    def tearDownClass(cls):
        cls.fixture.cleanup()

    @contextmanager
    def sharing(self, root, source, setup=None, handler=Handler):
        host, guest = root / "host", root / "guest"
        params = {"JAM_WATCH": "1", "JAM_SOURCE_URL": source}
        if setup is not None:
            config = root / "source.json"
            config.write_text(json.dumps(setup), encoding="utf-8")
            params["JAM_SOURCE_SETUP"] = str(config)
        with relay_server(handler) as (relay, relay_url):
            with player(host, "host", JAM_RELAY=relay_url, **params):
                wait_until((host / "invite").exists, "host sharing web video", 35)
                with player(guest, "guest", JAM_INVITE=(host / "invite").read_text(), JAM_WATCH_PROBE="1"):
                    wait_until((guest / "video-1-1").exists, "guest decoded web video", 30)
                    wait_until((guest / "audio-1").exists, "guest decoded audio", 15)
                    wait_until((guest / "room-ui").exists, "guest room navigation checks")
                    url = (guest / "guest-url").read_text()
                    yield host, guest, url, relay

    def controls(self, host, guest, url, seek=True):
        epoch, main_pid = assert_watch_pause_resume(self, host, guest, url)
        if seek:
            loads = len(list(guest.glob("video-info-1-*")))
            duration = api(url + "/state")["track"]["duration"] / 1000
            (host / "seek-to").write_text(str(duration / 2))
            wait_until(lambda: api(url + "/state")["epoch"] != epoch
                       and len(list(guest.glob("video-info-1-*"))) > loads,
                       "seek loaded a new stream in the same guest player", 25)
            state, decoded = wait_for_watch_playback(guest, url, "guest decoded video advances after seeking")
            self.assertNotEqual(state["epoch"], epoch)
            source = watch_source_position(state, decoded)
            self.assertIsNotNone(source, "The decoded source position is unavailable")
            self.assertGreater(source, 30, "The guest did not decode the requested source position")
            self.assertGreater(state["track"]["position"], 30_000)
        self.assertEqual((guest / "native-watch-player").read_text().strip(), main_pid)
        self.assertFalse(list(guest.glob("listener-*.log")))

    def test_direct_http_video_uses_current_headers_and_private_query(self):
        secret = "fixture-playback-key-927416"
        query = "fixture-direct-query-832169"
        required = {"X-Playback-Key": secret, "Referer": "https://example.invalid/player"}
        with tempfile.TemporaryDirectory(prefix="kairo-http-watch-") as tmp, media_server(
                {"/extensionless": self.clip}, {"/extensionless": [required]}) as server:
            url = server.base + "/extensionless?token=" + query
            setup = {"url": url, "headers": ["X-Playback-Key: " + secret],
                     "referrer": required["Referer"], "user_agent": "Kairo direct fixture", "title": "Direct video fixture"}
            with self.sharing(Path(tmp), url, setup) as (host, guest, room_url, _):
                state = api(room_url + "/state")
                self.assertTrue(state["track"]["can_seek"])
                self.assertFalse(state["track"]["live"])
                self.assertEqual((guest / "video-1-1").read_text(), "640x360")
                assert_private_state(self, state, [server.base, query, secret, "X-Playback-Key", required["Referer"]])
                self.controls(host, guest, room_url)

    def test_local_video_shares_selected_tracks_and_follows_track_changes(self):
        with tempfile.TemporaryDirectory(prefix="kairo-local-tracks-") as tmp:
            root = Path(tmp)
            video = root / "multiple-tracks.mkv"
            subprocess.run([FFMPEG, "-nostdin", "-v", "error", "-i", str(self.clip),
                            "-f", "lavfi", "-i", "color=c=blue:size=320x240:rate=24",
                            "-f", "lavfi", "-i", "sine=frequency=880", "-t", "60",
                            "-map", "1:v", "-map", "2:a", "-map", "0:v", "-map", "0:a",
                            "-c:v:0", "libx264", "-preset", "ultrafast", "-threads", "2",
                            "-c:v:1", "copy", "-c:a", "aac", str(video)], check=True, timeout=40)
            setup = {"url": str(video), "vid": 2, "aid": 2}
            with self.sharing(root, str(video), setup) as (host, guest, url, _):
                selected = host_snapshot(host, 1)
                self.assertEqual((selected["vid"], selected["aid"]), ("2", "2"))
                self.assertEqual((guest / "video-1-1").read_text(), "640x360")
                verify_audio_tone(self, url, api(url + "/state"))
                (host / "select-tracks").write_text(json.dumps({"vid": 1, "aid": 1}))
                wait_until((guest / "video-1-2").exists, "guest followed local track selection", 20)
                self.assertEqual((guest / "video-1-2").read_text(), "320x240")
                verify_audio_tone(self, url, api(url + "/state"), selected=880, unselected=440)
                self.assertFalse((guest / "listener-2.log").exists())

    def test_vod_hls_keeps_pause_resume_and_seek(self):
        with tempfile.TemporaryDirectory(prefix="kairo-hls-watch-") as tmp, media_server({"/vod/": self.vod}) as server:
            url = server.base + "/vod/index.m3u8"
            with self.sharing(Path(tmp), url, {"url": url, "title": "HLS video fixture"}) as (host, guest, room_url, _):
                state = api(room_url + "/state")
                self.assertTrue(state["track"]["can_seek"])
                self.assertFalse(state["track"]["live"])
                self.controls(host, guest, room_url)

    def test_live_hls_rejects_seek_and_resumes_both_players_at_live_edge(self):
        with tempfile.TemporaryDirectory(prefix="kairo-live-watch-") as tmp:
            root = Path(tmp)
            live = root / "live"
            live.mkdir()
            with (root / "producer.log").open("w") as log:
                producer = subprocess.Popen([FFMPEG, "-v", "error", "-nostdin", "-re", "-stream_loop", "-1",
                    "-i", str(self.clip), "-c", "copy", "-f", "hls", "-hls_time", "1", "-hls_list_size", "4",
                    "-hls_flags", "temp_file+delete_segments+omit_endlist", str(live / "index.m3u8")],
                    stdout=subprocess.DEVNULL, stderr=log)
                try:
                    wait_until((live / "index.m3u8").exists, "live input manifest")
                    def sequence():
                        match = re.search(r"#EXT-X-MEDIA-SEQUENCE:(\d+)", (live / "index.m3u8").read_text())
                        return int(match[1])
                    with media_server({"/live/": live}) as server:
                        source = server.base + "/live/index.m3u8"
                        with self.sharing(root, source, {"url": source, "title": "Live fixture"}) as (host, guest, url, _):
                            state = api(url + "/state")
                            self.assertFalse(state["track"]["can_seek"])
                            self.assertTrue(state["track"]["live"])
                            before = host_snapshot(host, 1)
                            self.assertGreater(before["duration"], 0)
                            (guest / "reject-seek").touch()
                            wait_until((guest / "seek-rejected").exists, "live seek is absent")
                            current = api(url + "/state")
                            with self.assertRaises(HTTPError) as rejected:
                                api(url + "/queue", {"action": "seek", "revision": current["revision"],
                                                      "id": current["track"]["id"], "position": 1_000})
                            self.assertEqual(rejected.exception.code, 403)
                            (host / "pause").touch()
                            wait_until(lambda: api(url + "/state")["status"] == "paused", "live source paused")
                            paused_at = sequence()
                            wait_until(lambda: sequence() >= paused_at + 5, "live input moved beyond the cached window", 15)
                            (host / "resume").touch()
                            wait_until((host / "host-loaded-2").exists, "host reopened the source at the live edge", 20)
                            wait_until((guest / "video-1-2").exists, "guest resumed live output", 25)
                            after = host_snapshot(host, 2)
                            self.assertEqual(after["path"], before["path"])
                            self.assertEqual(after["playlist"], before["playlist"])
                            self.assertEqual(after["room"], before["room"])
                            self.assertEqual(after["mode"], "watch-together")
                            self.assertFalse(after["pause"])
                            self.assertGreater(after["loads"], before["loads"])
                            self.assertFalse((guest / "listener-2.log").exists())
                finally:
                    producer.terminate()
                    producer.wait(8)

    def test_resolved_page_uses_selected_video_audio_and_per_input_headers(self):
        video = self.media / "selected-video.mp4"
        audio = self.media / "selected-audio.m4a"
        alternate_video = self.media / "alternate-video.mp4"
        alternate_audio = self.media / "alternate-audio.m4a"
        subprocess.run([FFMPEG, "-v", "error", "-i", str(self.clip), "-an", "-c:v", "copy", str(video)], check=True, timeout=30)
        subprocess.run([FFMPEG, "-v", "error", "-i", str(self.clip), "-vn", "-c:a", "copy", str(audio)], check=True, timeout=30)
        subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "color=c=blue:size=320x240:rate=24",
                        "-t", "90", "-an", "-c:v", "libx264", "-preset", "ultrafast", "-threads", "2", str(alternate_video)], check=True, timeout=30)
        subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "sine=frequency=880",
                        "-t", "90", "-c:a", "aac", str(alternate_audio)], check=True, timeout=30)
        page = self.media / "watch.html"
        page.write_text("<!doctype html><title>Video fixture</title>")
        secret_v, secret_a = "fixture-video-header-762311", "fixture-audio-header-342197"
        common = {"X-Video-Key": secret_v, "X-Audio-Key": secret_a}
        video_headers = {"X-Video-Key": secret_v, "User-Agent": "Kairo selected video fixture"}
        audio_headers = {"X-Audio-Key": secret_a, "User-Agent": "Kairo selected audio fixture"}
        rules = {"/selected-video": [common, video_headers], "/selected-audio": [common, audio_headers]}
        mounts = {"/watch": page, "/selected-video": video, "/selected-audio": audio,
                  "/alternate-video": alternate_video, "/alternate-audio": alternate_audio}
        with media_server(mounts, rules) as server:
            urls = {key: server.base + "/" + key + "?private=fixture-query-" + key for key in
                    ("selected-video", "selected-audio", "alternate-video", "alternate-audio")}
            source = server.base + "/watch?id=fixture-page-463217"
            streams = []
            for name in ("alternate-video", "alternate-audio", "selected-video", "selected-audio"):
                video_stream = name.endswith("video")
                media = ("video,codec=h264,w=" + ("320,h=240" if name.startswith("alternate") else "640,h=360") + ",fps=24"
                         if video_stream else "audio,codec=aac,samplerate=44100")
                url = urls[name]
                streams.append("!new_stream;!no_clip;!no_chapters;!delay_open,media_type=" + media
                               + ";!track_meta,title=%" + str(len(name)) + "%" + name + ",flags=default;%"
                               + str(len(url)) + "%" + url + ",length=90")
            edl = "edl://" + ";".join(streams)
            # The extractor's selected formats are reversed when the player builds its EDL.
            formats = [
                {"url": urls["selected-audio"], "format_id": "a2", "format_note": "selected-audio", "vcodec": "none", "acodec": "aac", "http_headers": audio_headers},
                {"url": urls["selected-video"], "format_id": "v2", "format_note": "selected-video", "vcodec": "h264", "acodec": "none", "http_headers": video_headers},
                {"url": urls["alternate-audio"], "format_id": "a1", "format_note": "alternate-audio", "vcodec": "none", "acodec": "aac"},
                {"url": urls["alternate-video"], "format_id": "v1", "format_note": "alternate-video", "vcodec": "h264", "acodec": "none"},
            ]
            for key in ("requested_formats", "requested_downloads"):
                with self.subTest(metadata=key), tempfile.TemporaryDirectory(prefix="kairo-page-watch-") as tmp:
                    server.requests.clear()
                    setup = {"url": source, "opened_url": edl, "headers": [name + ": " + value for name, value in common.items()],
                             "title": "Selected website video", "vid": 2, "aid": 2,
                             "metadata": {"webpage_url": source, "original_url": source, "title": "Selected website video",
                                          "duration": 90, "is_live": False,
                                          key: formats if key == "requested_formats" else [{"requested_formats": formats}]}}
                    with self.sharing(Path(tmp), source, setup) as (host, guest, url, _):
                        state = api(url + "/state")
                        self.assertEqual((guest / "video-1-1").read_text(), "640x360")
                        assert_private_state(self, state, [server.base, "fixture-page-463217", secret_v, secret_a,
                            "X-Video-Key", "X-Audio-Key", *["fixture-query-" + name for name in urls]])
                        verify_audio_tone(self, url, state)
                        requests = server.requests
                        self.assertTrue(any(r["path"] == "/selected-video" and r["headers"].get("user-agent") == video_headers["User-Agent"] for r in requests))
                        self.assertTrue(any(r["path"] == "/selected-audio" and r["headers"].get("user-agent") == audio_headers["User-Agent"] for r in requests))

    def test_expired_web_source_refreshes_without_replacing_the_host_playlist(self):
        with tempfile.TemporaryDirectory(prefix="kairo-web-refresh-") as tmp:
            root = Path(tmp)
            page = root / "watch.html"
            page.write_text("<!doctype html><title>Refresh fixture</title>")
            previous_key, fresh_key = "fixture-expired-key-427951", "fixture-refreshed-key-462173"
            with media_server({"/watch": page, "/old/": self.vod, "/new/": self.vod},
                    {"/old/": [{"X-Playback-Key": previous_key}], "/new/": [{"X-Playback-Key": fresh_key}]}) as server:
                source = server.base + "/watch?id=fixture-refresh-page-643297"
                old = server.base + "/old/index.m3u8?token=fixture-expired-query-372944"
                fresh = server.base + "/new/index.m3u8?token=fixture-fresh-query-164378"
                def metadata(url, key):
                    return {"id": "fixture-refresh-video", "webpage_url": source, "original_url": source,
                            "url": url, "format_id": "muxed-hls", "title": "Refresh fixture", "duration": 90,
                            "vcodec": "h264", "acodec": "aac", "is_live": False,
                            "http_headers": {"X-Playback-Key": key}}
                (root / "fresh.json").write_text(json.dumps(metadata(fresh, fresh_key)), encoding="utf-8")
                resolver = root / "resolver.py"
                resolver.write_text("import json, sys\nfrom pathlib import Path\nroot=Path(__file__).parent\n"
                                    "(root/'resolved').write_text(json.dumps(sys.argv[1:]))\n"
                                    "sys.stdout.write((root/'fresh.json').read_text())\n", encoding="utf-8")
                setup = {"url": source, "opened_url": old, "title": "Refresh fixture",
                         "headers": ["X-Playback-Key: " + previous_key], "metadata": metadata(old, previous_key),
                         "resolver_executable": sys.executable, "resolver_script": str(resolver)}
                with self.sharing(root, source, setup) as (host, guest, url, _):
                    before = host_snapshot(host, 1)
                    epoch = api(url + "/state")["epoch"]
                    server.fail_prefixes.add("/old/")
                    arguments = wait_until(lambda: read_json(root / "resolved"), "expired source URL resolved", 30)
                    self.assertEqual(arguments[arguments.index("--format") + 1], "muxed-hls")
                    self.assertEqual(arguments[-1], source)
                    wait_until((guest / "video-1-2").exists, "refreshed video decoded in the same player", 30)
                    def refreshed_state():
                        state = api(url + "/state")
                        return state if state["epoch"] != epoch and state["status"] == "playing" else None
                    state = wait_until(refreshed_state, "refreshed room epoch")
                    after = host_snapshot(host, 2)
                    for key in ("path", "playlist", "room", "mode", "loads"):
                        self.assertEqual(after[key], before[key], key)
                    self.assertFalse(after["pause"])
                    self.assertFalse((guest / "listener-2.log").exists())
                    verify_audio_tone(self, url, state)
                    assert_private_state(self, state, [server.base, previous_key, fresh_key, "X-Playback-Key",
                        "fixture-expired-query-372944", "fixture-fresh-query-164378", "fixture-refresh-page-643297"])
                    self.assertTrue(any(request["path"].startswith("/new/")
                        and request["headers"].get("x-playback-key") == fresh_key for request in server.requests))


@unittest.skipUnless(MPV and FFMPEG and shutil.which("curl"), "mpv, FFmpeg and curl required")
class WatchQuality(unittest.TestCase):
    def test_high_quality_source_cadence_and_native_small_sources(self):
        cases = [
            ("1920x1080", "60", (1920, 1080), 60.0, True),
            ("1920x1080", "120", (1920, 1080), 120.0, True),
            ("640x360", "24000/1001", (640, 360), 24000 / 1001, False),
        ]
        for dimensions, rate, expected_size, expected_rate, noisy in cases:
            with self.subTest(dimensions=dimensions, fps=rate), tempfile.TemporaryDirectory(prefix="kairo-quality-") as tmp:
                root = Path(tmp)
                source = root / "source.mp4"
                make_video(source, dimensions, rate, "18", noisy)
                captured = []

                class CaptureSegments(Handler):
                    def audio(self, room, host, epoch, name, body, now):
                        result = super().audio(room, host, epoch, name, body, now)
                        if host and self.command == "PUT" and name.endswith(".ts"):
                            captured.append(len(body))
                        return result

                with relay_server(CaptureSegments) as (_, relay):
                    host, guest = root / "host", root / "guest"
                    with player(host, "host", JAM_WATCH="1", JAM_SOURCE_URL=str(source), JAM_RELAY=relay):
                        wait_until((host / "invite").exists, "host sharing video", 45)
                        with player(guest, "guest", JAM_INVITE=(host / "invite").read_text()):
                            info = wait_until(lambda: read_json(guest / "video-info-1-1"), "guest decoded video", 30)
                            wait_until((guest / "audio-1").exists, "guest decoded accompanying audio")
                            self.assertEqual((info["width"], info["height"]), expected_size)
                            self.assertAlmostEqual(info["fps"], expected_rate, delta=.03)
                            self.assertGreaterEqual(len(captured), 2, "Guest started before the initial buffer")
                            # High uses a 48 Mbit/s ceiling and a 12 Mbit VBV.
                            # A half-second segment plus that burst and muxing
                            # stays comfortably inside the relay's 8 MiB limit.
                            self.assertLessEqual(max(captured), 5 * 1024 * 1024, "High-quality video exceeded its bounded segment budget")
                            print(f"Watch video check: {dimensions} at {rate} fps -> {expected_size} at {info['fps']:.2f} fps, "
                                  f"largest segment {max(captured)} bytes", flush=True)


class WatchProtocol(unittest.TestCase):
    def make_room(self, base, live=False):
        room = api(base + "/api/jams/rooms", {})
        prefix = base + "/api/jams/" + room["room"] + "/"
        host, guest = prefix + room["host"], prefix + room["guest"]
        api(host + "/state", {"status": "playing", "epoch": "1", "revision": 1, "interactive": True,
            "playback_controls": True, "media_kind": "video", "queue": [{"id": 1, "title": "Fixture", "place": "current"}],
            "track": {"id": 1, "title": "Fixture", "position": 2_000, "duration": 12_000, "can_seek": not live, "live": live}})
        return host, guest

    def test_live_seek_rejected_with_positive_duration(self):
        with relay_server() as (_, base):
            _, guest = self.make_room(base, live=True)
            with self.assertRaises(HTTPError) as denied:
                api(guest + "/queue", {"action": "seek", "id": 1, "revision": 1, "position": 1_000})
            self.assertEqual(denied.exception.code, 400)

    def test_video_rooms_reject_music_queue_actions(self):
        with relay_server() as (_, base):
            _, guest = self.make_room(base)
            for action in ("previous", "next", "add", "up", "down"):
                with self.subTest(action=action), self.assertRaises(HTTPError) as denied:
                    api(guest + "/queue", {"action": action, "id": 1, "revision": 1})
                self.assertEqual(denied.exception.code, 400)

    def test_video_segments_cross_old_limit_and_keep_bounded_capacity(self):
        self.assertEqual(MAX_VIDEO_SEGMENT, 8 * 1024 * 1024)
        with relay_server() as (_, base):
            host, guest = self.make_room(base)
            for number, size in enumerate((600 * 1024, MAX_VIDEO_SEGMENT)):
                length = size // 188 * 188
                payload = (b"\x47" + bytes(187)) * (length // 188)
                name = f"s{number:08}.ts"
                with urlopen(Request(host + "/audio/1/" + name, data=payload, method="PUT"), timeout=10) as response:
                    self.assertEqual(response.status, 200)
                with urlopen(guest + "/audio/1/" + name, timeout=10) as response:
                    self.assertEqual(response.read(), payload)
            parsed = urlsplit(host)
            connection = HTTPConnection(parsed.hostname, parsed.port, timeout=10)
            try:
                connection.request("PUT", parsed.path + "/audio/1/s00000002.ts", headers={"Content-Length": str(MAX_VIDEO_SEGMENT + 188)})
                self.assertEqual(connection.getresponse().status, 413)
            finally:
                connection.close()
