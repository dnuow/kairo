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
        self.check_paused_rejoin(0)

    def test_rejoin_survives_an_unchanged_manifest_while_paused(self):
        # Keep the playlist stationary past several HLS refresh cycles.
        self.check_paused_rejoin(6)

    def check_paused_rejoin(self, hold_seconds):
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
                    if hold_seconds:
                        time.sleep(hold_seconds)
                        # Windows can briefly remove the old snapshot before
                        # renaming the next one into place. Wait only for a read.
                        def held_snapshot():
                            sample = read_json(guest / "subtitle-state-1")
                            return (sample,) if sample is not None else None

                        held, = wait_until(held_snapshot, "readable held-frame after rejoin", 1)
                        self.assertIs(held.get("pause"), True, "Rejoined guest did not remain paused")
                        self.assertEqual(len(list(guest.glob("video-info-1-*"))), before + 1)
                    (host / "resume").touch()
                    state, first = wait_for_watch_playback(guest, url, "rejoined guest follows resumed host")
                    position = watch_source_position(state, first)
                    loads = len(list(guest.glob("video-info-1-*")))
                    time.sleep(4)
                    # The probe rewrites its JSON while playback advances.
                    # Retry only a missing clock, never a valid but stalled one.
                    after = {}
                    def sample():
                        nonlocal after
                        after = read_json(guest / "subtitle-state-1") or {}
                        state = after.get("watch-observation", {}).get("state", {})
                        return watch_source_position(state, after)

                    observed = sample()
                    if observed is None:
                        deadline = time.monotonic() + .5
                        while observed is None and time.monotonic() < deadline:
                            time.sleep(.025)
                            observed = sample()
                    self.assertIsNotNone(observed, "No decoder clock after room rejoin")
                    self.assertGreater(observed, position + 2.5,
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
                    wait_for_watch_playback(guest, url, "initial shared frame is advancing", 25)
                    (guest / "child-command").write_text(json.dumps(["seek", "1", "relative", "exact"]))
                    wait_until(lambda: not (guest / "child-command").exists(), "guest seek consumed")
                    steady = None
                    last_position = None

                    def recovered():
                        nonlocal steady, last_position
                        probe = read_json(guest / "subtitle-state-1")
                        if not probe:
                            return None
                        observation = probe.get("watch-observation", {})
                        state = observation.get("state", {})
                        position = watch_source_position(state, probe)
                        if (position is None or state.get("status") != "playing"
                                or state.get("clock", {}).get("paused") is not False
                                or probe.get("pause") is not False or probe.get("seeking") is True
                                or probe.get("paused-for-cache") is True
                                or observation.get("receipt_age_seconds", 99) > 2):
                            steady = last_position = None
                            return None
                        key = (probe.get("path"), state.get("epoch"), probe["decoder-seek-count"])
                        now = time.monotonic()
                        backwards = last_position is not None and position < last_position - .08
                        last_position = position
                        if steady is None or steady[0] != key or backwards:
                            steady = (key, position, now)
                        if now - steady[2] >= 3 and position > steady[1] + 2.5:
                            return state, probe
                        return None

                    # Initial refill and the host's readiness hold can need more
                    # than one correction. A replay loop never reaches steady,
                    # advancing playback with an unchanged seek count.
                    state, stable = wait_until(recovered, "guest recovered without recurring seeks", 15)
                    first = watch_source_position(state, stable)
                    time.sleep(3)
                    after = wait_until(lambda: read_json(guest / "subtitle-state-1"),
                                       "guest snapshot after recovery", 3)
                    seek_events = [line for line in (guest / "player.log").read_text(
                        encoding="utf-8", errors="replace").splitlines()
                        if "Run command: seek," in line or "playback restart complete" in line]
                    self.assertEqual(after["decoder-seek-count"], stable["decoder-seek-count"],
                                     "Delayed notifications must not restart corrections after recovery\n"
                                     + "\n".join(seek_events))
                    observed = after.get("watch-observation", {}).get("state", {})
                    position = watch_source_position(observed, after)
                    self.assertIsNotNone(position, "The recovered guest must retain its shared presentation")
                    self.assertGreater(position, first + 2,
                                       "The guest must keep advancing beyond the short repeated section")
                    self.assertIs(after.get("pause"), False, "Recovered playback must stay running")
                    timing = read_json(host / "host-timing") or {}
                    self.assertFalse(timing.get("held"), "The host must leave its guest-readiness hold")


if __name__ == "__main__":
    unittest.main()
