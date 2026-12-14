"""Check host-only controls through real host and guest players."""
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from test_jams import MPV, api, make_tone, player, wait_until
from test_jams_web import read_json, relay_server, verify_audio_tone


@unittest.skipUnless(MPV and shutil.which("curl") and shutil.which("ffmpeg"), "mpv, curl and FFmpeg required")
class WatchControls(unittest.TestCase):
    def test_joining_from_music_releases_the_local_visualizer(self):
        with tempfile.TemporaryDirectory(prefix="kairo-watch-visualizer-") as tmp:
            root = Path(tmp)
            tracks = [root / "previous.wav", root / "playing.wav"]
            for track in tracks:
                make_tone(track, 440, 30)
            host, guest = root / "host", root / "guest"
            with relay_server() as (_, relay_url), player(host, "host", JAM_RELAY=relay_url,
                    JAM_WATCH="1", JAM_VIDEO_DURATION="60"):
                wait_until((host / "invite").exists, "host is sharing video", 30)
                with player(guest, "guest", JAM_INVITE=(host / "invite").read_text(),
                        JAM_WATCH_PROBE="1", JAM_PRELOAD_FILES=json.dumps([str(p) for p in tracks]),
                        JAM_PRELOAD_VISUALIZER="Spectrum"):
                    wait_until((guest / "prior-visualizer").exists, "local visualizer started")
                    self.assertIn("showfreqs", (guest / "prior-visualizer").read_text())
                    wait_until((guest / "video-1-1").exists, "guest decoded the shared video", 25)
                    wait_until(lambda: (read_json(guest / "subtitle-state-1") or {}).get("time-pos", 0) > .2,
                               "guest frame advanced", 10)
                    probe = read_json(guest / "subtitle-state-1")
                    self.assertEqual(probe.get("lavfi-complex"), "",
                                     "The music visualizer must release the main video output before joining Watch")
                    self.assertEqual((guest / "video-1-1").read_text(), "960x540")

    def test_guest_follows_host_speed_audio_and_pause(self):
        with tempfile.TemporaryDirectory(prefix="kairo-shared-controls-") as tmp:
            root = Path(tmp)
            video = root / "two-audio-tracks.mkv"
            subprocess.run([shutil.which("ffmpeg"), "-nostdin", "-v", "error",
                "-f", "lavfi", "-i", "color=c=blue:size=320x240:rate=24",
                "-f", "lavfi", "-i", "sine=frequency=440",
                "-f", "lavfi", "-i", "sine=frequency=880", "-t", "100",
                "-map", "0:v", "-map", "1:a", "-map", "2:a", "-c:v", "libx264",
                "-preset", "ultrafast", "-threads", "2", "-c:a", "aac", str(video)],
                check=True, timeout=30)
            host, guest = root / "host", root / "guest"
            with relay_server() as (_, relay_url), player(host, "host", JAM_RELAY=relay_url,
                    JAM_WATCH="1", JAM_SOURCE_URL=str(video), JAM_WATCH_PROBE="1"):
                wait_until((host / "invite").exists, "host control room", 30)
                with player(guest, "guest", JAM_INVITE=(host / "invite").read_text(), JAM_WATCH_PROBE="1"):
                    wait_until((guest / "video-1-1").exists, "guest video", 30)
                    wait_until((guest / "subtitle-state-1").exists, "guest control probe")
                    url = (guest / "guest-url").read_text()
                    snapshot = lambda: api(url + "/state")
                    child = lambda: read_json(guest / "subtitle-state-1") or {}
                    def playing_current():
                        room, decoded = snapshot(), child()
                        return (room["status"] == "playing" and decoded.get("pause") is False
                                and decoded.get("path", "").endswith("/audio/" + room["epoch"] + "/live.m3u8")
                                and decoded.get("time-pos", 0) > 1)

                    # The host rate is authoritative. The native decoder can
                    # apply exactly one of the two bounded sync corrections.
                    def follows_rate(rate):
                        actual = child().get("speed")
                        return isinstance(actual, (float, int)) and any(
                            abs(actual - rate * factor) < 1e-5 for factor in (1, .975, 1.025)
                        )

                    # Native property changes may come from the video window's OSC.
                    (guest / "child-command").write_text(json.dumps(["set", "speed", "1.5"]))
                    wait_until(lambda: not (guest / "child-command").exists(), "host-only guest command consumed")
                    wait_until(lambda: follows_rate(1), "host-only guest speed restored")
                    self.assertEqual(snapshot()["watch"]["speed"], 1000)

                    self.assertFalse(snapshot()["interactive"])
                    (host / "select-tracks").write_text(json.dumps({"speed": 1.5, "aid": 2}))
                    wait_until(lambda: snapshot()["watch"]["speed"] == 1500 and snapshot()["watch"]["aid"] == 2,
                               "host selected room speed and audio")
                    wait_until(lambda: follows_rate(1.5), "guest decoder follows host speed")
                    wait_until(playing_current, "guest decoded host-selected audio in its original window", 25)
                    verify_audio_tone(self, url, snapshot(), selected=880, unselected=440)

                    (guest / "child-command").write_text(json.dumps(["cycle", "pause"]))
                    wait_until(lambda: not (guest / "child-command").exists(), "guest pause attempt consumed")
                    wait_until(lambda: child().get("pause") is False, "guest pause restored to host state")
                    self.assertEqual(snapshot()["status"], "playing")

                    (host / "pause").touch()
                    wait_until(lambda: snapshot()["status"] == "paused", "host paused room")
                    wait_until(lambda: child().get("pause") is True, "guest follows host pause")
                    (guest / "child-command").write_text(json.dumps(["keypress", "SPACE"]))
                    wait_until(lambda: not (guest / "child-command").exists(), "guest keyboard attempt consumed")
                    self.assertEqual(snapshot()["status"], "paused")
                    (host / "resume").touch()
                    wait_until(playing_current, "guest resumed in its original window")
                    self.assertFalse((guest / "listener-2.log").exists(), "Control changes restarted the guest process")

    def test_leaving_restores_the_prior_queue_position_and_preferences_paused(self):
        with tempfile.TemporaryDirectory(prefix="kairo-watch-restore-") as tmp:
            root=Path(tmp)
            first, second=root/"prior-first.wav", root/"prior-second.wav"
            make_tone(first,440,30);make_tone(second,660,30)
            host, guest=root/"host", root/"guest"
            with relay_server() as (_,relay_url), player(host,"host",JAM_RELAY=relay_url,JAM_WATCH="1"):
                wait_until((host/"invite").exists,"host room",30)
                with player(guest,"guest",JAM_INVITE=(host/"invite").read_text(),JAM_WATCH_PROBE="1",
                            JAM_PRELOAD_FILES=json.dumps([str(first),str(second)])):
                    wait_until((guest/"video-1-1").exists,"main player decoded room video",30)
                    self.assertEqual((guest/"video-1-1-save-position").read_text(), "false",
                                     "temporary room URL is excluded from native watch-later state")
                    previous=read_json(guest/"prior-watch-session")
                    self.assertEqual(previous["index"],1)
                    (guest/"leave-room").touch()
                    restored=wait_until(lambda: read_json(guest/"restored-session"),"prior session restored paused",15)
                    self.assertEqual([entry["filename"] for entry in restored["playlist"]],[str(first),str(second)])
                    self.assertEqual(restored["index"],1)
                    self.assertEqual(restored["path"],str(second))
                    self.assertTrue(restored["pause"])
                    self.assertFalse(restored["seeking"])
                    self.assertTrue(restored["playback_restarted"])
                    self.assertAlmostEqual(restored["position"],previous["position"],delta=.1)
                    self.assertEqual(restored["speed"],1.25)
                    history=(guest/"config"/"kairo-history.json").read_text()
                    self.assertNotIn("/api/jams/",history)
                    self.assertFalse((guest/"listener-1.log").exists())
