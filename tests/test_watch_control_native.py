"""Check shared controls through real host and guest players."""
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
    def test_host_and_guest_window_share_speed_audio_and_pause(self):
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

                    # Native property changes may come from the video window's OSC.
                    (guest / "child-command").write_text(json.dumps(["set", "speed", "1.5"]))
                    wait_until(lambda: not (guest / "child-command").exists(), "host-only guest command consumed")
                    wait_until(lambda: child().get("speed") == 1, "host-only guest speed restored")
                    self.assertEqual(snapshot()["watch"]["speed"], 1000)

                    (host / "interactive").touch()
                    wait_until(lambda: snapshot()["interactive"], "guest controls enabled")
                    wait_until(lambda: (read_json(guest / "watch-state") or {}).get("can_control") is True,
                               "guest received control state")
                    (guest / "control-settings").write_text(json.dumps({"speed": 1500, "aid": 2}))
                    wait_until(lambda: snapshot()["watch"]["speed"] == 1500 and snapshot()["watch"]["aid"] == 2,
                               "guest selected host speed and audio")
                    wait_until(lambda: child().get("speed") == 1.5, "guest decoder follows shared speed")
                    wait_until((guest / "video-1-2").exists, "speed and audio change kept guest window", 25)
                    verify_audio_tone(self, url, snapshot(), selected=880, unselected=440)

                    (guest / "child-command").write_text(json.dumps(["set", "speed", "0.75"]))
                    wait_until(lambda: snapshot()["watch"]["speed"] == 750, "native guest speed reached host")
                    wait_until(lambda: child().get("speed") == .75, "shared native speed returned to guest")
                    wait_until(playing_current, "new guest stream is playing", 25)
                    (guest / "child-command").write_text(json.dumps(["cycle", "pause"]))
                    wait_until(lambda: snapshot()["status"] == "paused", "native guest pause reached host")
                    wait_until(lambda: child().get("pause") is True, "shared pause returned to guest")
                    (guest / "child-command").write_text(json.dumps(["keypress", "SPACE"]))
                    wait_until(lambda: snapshot()["status"] == "playing", "guest keyboard resumed host", 20)
                    wait_until(lambda: child().get("pause") is False, "guest resumed in its original window")

                    (host / "select-tracks").write_text(json.dumps({"speed": 1.25, "aid": 1}))
                    wait_until(lambda: snapshot()["watch"]["speed"] == 1250 and snapshot()["watch"]["aid"] == 1,
                               "host controls published")
                    wait_until(lambda: child().get("speed") == 1.25, "host speed reached guest")
                    wait_until(playing_current, "host audio switch reached the guest", 25)
                    (guest / "child-command").write_text(json.dumps(["set", "aid", "no"]))
                    wait_until(lambda: snapshot()["watch"]["aid"] == 0, "guest native audio-off reached host")
                    wait_until(playing_current, "guest video continues with audio disabled", 25)
                    (guest / "child-command").write_text(json.dumps(["keypress", "SHARP"]))
                    wait_until(lambda: snapshot()["watch"]["aid"] == 1, "guest audio key selected host audio")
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
                    wait_until(lambda: (read_json(guest/"subtitle-state-1") or {}).get("save-position-on-quit") is False,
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
