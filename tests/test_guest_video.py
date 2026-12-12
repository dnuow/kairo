import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from kairo_jam_relay import Handler, Room, RequestError, checked_state


class GuestVideo(unittest.TestCase):
    def test_local_invites_only(self):
        handler = Handler.__new__(Handler)
        room = Room()
        packet = dict(status="waiting", epoch="", revision=1, interactive=False, queue=[], media_kind="video")
        req = dict(revision=1, action="local_video", video="KS1-" + "A" * 70)
        room.state = checked_state(packet)
        with self.assertRaises(RequestError):
            handler.queue_change(room, req)
        room.state = checked_state(dict(packet, guest_videos=True))
        for invalid in ("C:/movie.mp4", "https://example.org/", "KS1-abc", "KS1-" + "x"*97, None):
            with self.assertRaises(RequestError):
                handler.queue_change(room, dict(req, video=invalid))
        self.assertEqual(handler.queue_change(room, req)[0], 202)
        self.assertEqual(room.commands[0]["action"], "local_video")

    def test_permission_validation_and_revision(self):
        room = Room()
        handler = Handler.__new__(Handler)
        packet = dict(status="waiting", epoch="", revision=1, interactive=False, queue=[], media_kind="video")
        request = dict(revision=1, action="youtube", video="Abc_1234-Xy")
        room.state = checked_state(packet)
        with self.assertRaises(RequestError):
            handler.queue_change(room, request)
        room.state = checked_state(dict(packet, guest_videos=True))
        for invalid in ("https://invalid.example/", "Abc_1234-Xy&", "", 1, None):
            with self.assertRaises(RequestError):
                handler.queue_change(room, dict(request, video=invalid))
        with self.assertRaises(RequestError):
            handler.queue_change(room, dict(request, revision=0))
        self.assertEqual(handler.queue_change(room, request)[0], 202)
        self.assertEqual(room.commands[0]["video"], request["video"])
        with self.assertRaises(RequestError):
            handler.queue_change(room, request)
        self.assertEqual(len(room.commands), 1)
