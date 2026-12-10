"""Keep the user's recoverable queue when Sync is requested during native Watch."""
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

import test_jams
from test_jams import MPV, make_tone, player, wait_until
from test_jams_web import read_json, relay_server, wait_for_watch_playback


CAPTURE = """
if role=='guest' then
    local function capture(marker)
        local saved=X.save_sync_queue()
        mark(marker,util.format_json({saved=saved,watch=X.watch_native_guest(),restoring=X.watch_restoring()}))
    end
    mp.register_script_message('test-save-sync-queue',function() capture('sync-queue-saved') end)
    local stop=X.watch_playback_stop
    X.watch_playback_stop=function(room,restore)
        stop(room,restore)
        if X.watch_restoring() then capture('restoring-queue-saved') end
    end
end
"""


@unittest.skipUnless(MPV and shutil.which("curl") and shutil.which("ffmpeg"), "mpv, curl and FFmpeg required")
class WatchSyncQueue(unittest.TestCase):
    def test_sync_captures_the_pre_room_queue_during_watch_and_restoration(self):
        with tempfile.TemporaryDirectory(prefix="kairo-watch-sync-") as temporary, \
                patch.object(test_jams, "DRIVER", test_jams.DRIVER + CAPTURE):
            root = Path(temporary)
            first, second = root / "prior-first.wav", root / "prior-second.wav"
            make_tone(first, 440, 30)
            make_tone(second, 660, 30)
            host, guest = root / "host", root / "guest"
            with relay_server() as (_, relay), player(host, "host", JAM_RELAY=relay, JAM_WATCH="1"):
                wait_until((host / "invite").exists, "host sharing video", 30)
                with player(guest, "guest", JAM_INVITE=(host / "invite").read_text(), JAM_WATCH_PROBE="1",
                            JAM_PRELOAD_FILES=json.dumps([str(first), str(second)])):
                    wait_until((guest / "video-1-1").exists, "guest decoded Watch video", 30)
                    url = (guest / "guest-url").read_text()
                    _, decoded = wait_for_watch_playback(guest, url, "guest Watch presentation is playing")
                    self.assertIn("/audio/", decoded["path"])
                    previous = read_json(guest / "prior-watch-session")
                    self.assertEqual(previous["index"], 1)
                    self.assertGreater(previous["position"], 1)
                    (guest / "child-command").write_text(json.dumps(["script-message", "test-save-sync-queue"]))
                    captured = wait_until(lambda: read_json(guest / "sync-queue-saved"), "active Watch queue captured")
                    self.assertEqual(captured, {"saved": True, "watch": True, "restoring": False})

                    journal = guest / "config" / "kairo-sync-queue.json"
                    expected_files = [str(first), str(second)]
                    active = json.loads(journal.read_text())
                    self.assertEqual(active["files"], expected_files)
                    self.assertEqual(active["index"], previous["index"] + 1)
                    self.assertAlmostEqual(active["position"], previous["position"], delta=.001)
                    self.assertIs(active["paused"], True)
                    self.assertNotIn("/api/jams/", journal.read_text())

                    # Capture again before the asynchronous local reload settles.
                    # The recovery journal must not use the transient decoder clock.
                    (guest / "leave-room").touch()
                    restoring = wait_until(lambda: read_json(guest / "restoring-queue-saved"),
                                           "queue captured at the restoration boundary")
                    self.assertEqual(restoring, {"saved": True, "watch": False, "restoring": True})
                    self.assertEqual(json.loads(journal.read_text()), active)
                    restored = wait_until(lambda: read_json(guest / "restored-session"), "prior queue restored paused", 15)
                    self.assertEqual([entry["filename"] for entry in restored["playlist"]], expected_files)
                    self.assertEqual(restored["index"], previous["index"])
                    self.assertAlmostEqual(restored["position"], previous["position"], delta=.1)
                    self.assertIs(restored["pause"], True)


if __name__ == "__main__":
    unittest.main()
