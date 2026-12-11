"""Watch synchronization must not turn delayed decoder events into replay loops."""
import json
import shutil
import tempfile
import time
from pathlib import Path
import unittest

from test_jams import MPV, api, player, wait_until
from test_jams_web import read_json, relay_server, wait_for_watch_playback, watch_source_position


@unittest.skipUnless(MPV and shutil.which("curl") and shutil.which("ffmpeg"), "mpv, curl and FFmpeg required")
class WatchRecovery(unittest.TestCase):
    def test_rejoining_a_paused_room_resumes_without_repeated_stream_loads(self):
        with tempfile.TemporaryDirectory(prefix="kairo-watch-rejoin-") as tmp:
            host, guest = Path(tmp) / "host", Path(tmp) / "guest"
            with relay_server() as (_, relay), player(host, "host", JAM_RELAY=relay,
                    JAM_WATCH="1", JAM_VIDEO_DURATION="60", JAM_HOST_TIMING="1"):
                wait_until((host / "invite").exists, "host sharing video", 30)
                with player(guest, "guest", JAM_INVITE=(host / "invite").read_text(),
                        JAM_WATCH_PROBE="1", JAM_WATCH_STATE_PROBE="1"):
                    wait_until((guest / "guest-url").exists, "guest joined")
                    url = (guest / "guest-url").read_text()
                    wait_for_watch_playback(guest, url, "first join is playing")
                    (host / "pause").touch()
                    wait_until(lambda: api(url + "/state")["status"] == "paused", "host paused")
                    wait_until(lambda: (read_json(guest / "subtitle-state-1") or {}).get("pause") is True,
                               "guest follows host pause")
                    before = len(list(guest.glob("video-info-1-*")))
                    (guest / "leave-room").touch()
                    wait_until((guest / "guest-ended").exists, "guest left room")
                    (guest / "rejoin-room").touch()
                    wait_until(lambda: len(list(guest.glob("video-info-1-*"))) > before,
                               "same player loads the rejoined stream", 20)
                    wait_until(lambda: (read_json(guest / "subtitle-state-1") or {}).get("pause") is True,
                               "rejoined guest remains on the held frame")
                    self.assertEqual(api(url + "/state")["status"], "paused")
                    (host / "resume").touch()
                    state, first = wait_for_watch_playback(guest, url, "rejoined guest follows resumed host")
                    position = watch_source_position(state, first)
                    loads = len(list(guest.glob("video-info-1-*")))
                    time.sleep(4)
                    after = read_json(guest / "subtitle-state-1") or {}
                    state = after.get("watch-observation", {}).get("state", {})
                    self.assertGreater(watch_source_position(state, after), position + 2.5,
                                       "Rejoining must keep advancing beyond the short repeated section")
                    self.assertEqual(len(list(guest.glob("video-info-1-*"))), loads,
                                     "A stable rejoined stream must not flash through repeated file loads")
                    self.assertLessEqual(after["decoder-seek-count"] - first["decoder-seek-count"], 1)

    def test_delayed_seek_notifications_do_not_rewind_playback_again(self):
        with tempfile.TemporaryDirectory(prefix="kairo-watch-late-seek-") as tmp:
            host, guest = Path(tmp) / "host", Path(tmp) / "guest"
            with relay_server() as (_, relay), player(host, "host", JAM_RELAY=relay,
                    JAM_WATCH="1", JAM_VIDEO_DURATION="60", JAM_HOST_TIMING="1"):
                wait_until((host / "invite").exists, "host sharing video", 30)
                with player(guest, "guest", JAM_INVITE=(host / "invite").read_text(),
                        JAM_WATCH_PROBE="1", JAM_WATCH_STATE_PROBE="1", JAM_DELAY_WATCH_EVENTS="0.9"):
                    wait_until((guest / "guest-url").exists, "guest joined")
                    url = (guest / "guest-url").read_text()
                    state, before = wait_for_watch_playback(guest, url, "initial shared frame is advancing", 25)
                    first = watch_source_position(state, before)
                    (guest / "child-command").write_text(json.dumps(["seek", "1", "relative", "exact"]))
                    wait_until(lambda: not (guest / "child-command").exists(), "guest seek consumed")
                    started = time.monotonic()
                    samples = []
                    while time.monotonic() - started < 7:
                        probe = read_json(guest / "subtitle-state-1")
                        if probe:
                            samples.append(probe)
                        time.sleep(.1)
                    after = samples[-1]
                    seek_events = [line for line in (guest / "player.log").read_text(
                        encoding="utf-8", errors="replace").splitlines()
                        if "Run command: seek," in line or "playback restart complete" in line]
                    self.assertLessEqual(after["decoder-seek-count"] - before["decoder-seek-count"], 2,
                                         "Late notifications for KAIRO's own seeks must not launch another seek\n"
                                         + "\n".join(seek_events))
                    observed = after.get("watch-observation", {}).get("state", {})
                    self.assertGreater(watch_source_position(observed, after), first + 5,
                                       "The guest must advance beyond the short repeated section")
                    timing = read_json(host / "host-timing") or {}
                    self.assertFalse(timing.get("held"), "The host must leave its guest-readiness hold")


if __name__ == "__main__":
    unittest.main()
