"""Playback feedback expires independently of the room heartbeat."""
import unittest

from tools.kairo_jam_relay import Room

STATE = dict(media_kind='video', epoch='1', track={'id': 1})
FEEDBACK = dict(epoch='1', track_id=1, sequence=1, ready=True, buffer_ms=1200, position=1100, starved=False)


class WatchPresence(unittest.TestCase):
    def test_polling_renews_presence_without_preserving_original_playback(self):
        room = Room(state=STATE.copy(), touched=1)
        listener = 'listener-00000001'
        room.receive_feedback(dict(FEEDBACK, original=True), listener, 2)
        self.assertEqual(room.guest_count(5.9, listener), 1)
        self.assertTrue(room.feedback[listener]['original'])
        self.assertEqual(room.guest_count(6, listener), 1)
        self.assertNotIn(listener, room.feedback)
        room.receive_feedback(FEEDBACK, listener, 7)
        self.assertEqual(room.watch_feedback(7)['ready'], 1)
        self.assertEqual(room.guest_count(25), 0)
