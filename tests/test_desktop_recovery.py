"""Regression checks for CD audio and relayed Jam transfers."""
import io
import tempfile
import unittest
import wave
from pathlib import Path

from tools.kairo_jam_relay import Relay, Room
from tools.kairo_jams_peer import cd_track_extent, run_server, write_cd_wave
from tools.kairo_transfers import BLOCK, ROOM_BLOCK, Library, Transfers, publish


class Disc(unittest.TestCase):
    def test_toc_offsets_data_track_and_leadout(self):
        toc = bytes([0, 26, 1, 2, 0, 16, 1, 0, 0, 0, 2, 32,
                     0, 16, 2, 0, 0, 1, 2, 32, 0, 16, 170, 0, 0, 2, 2, 32])
        self.assertEqual(cd_track_extent(toc, 1), (32, 4500))
        self.assertEqual(cd_track_extent(toc, 2), (4532, 4500))
        for invalid in (toc[:18], toc[:5]+bytes([20])+toc[6:], toc[:14]+bytes([3])+toc[15:]):
            with self.assertRaises(ValueError):
                cd_track_extent(invalid, 1)

    def test_short_read_keeps_sample_boundaries(self):
        def reader(first, count):
            if count > 8:
                return b""
            return b"".join(bytes([i])*2352 for i in range(first, first+count))
        buf = io.BytesIO()
        write_cd_wave(buf, 32, 21, reader)
        buf.seek(0)
        with wave.open(buf) as wav:
            self.assertEqual(wav.getparams()[:4], (2, 2, 44100, 21*588))
            self.assertEqual(wav.readframes(wav.getnframes()),
                             b"".join(bytes([i])*2352 for i in range(32, 53)))
        with self.assertRaises(OSError):
            write_cd_wave(io.BytesIO(), 0, 2, lambda *_: b"")


class RelayedJam(unittest.TestCase):
    def test_delayed_listener(self):
        room = Room()
        self.assertEqual(room.guest_count(0, "first-listener-000"), 1)
        self.assertEqual(room.guest_count(15), 1)
        self.assertEqual(room.guest_count(20), 0)

    def test_ranges_legacy_peers_and_revocation(self):
        with tempfile.TemporaryDirectory() as d, Relay(("127.0.0.1", 0)) as owner, \
                Relay(("127.0.0.1", 0), guest_of=owner) as server, run_server(server) as port:
            base = Path(d)
            output = base/"downloads"
            output.mkdir()
            source = base/"album.flac"
            source.write_bytes(b"fLaC"+bytes(range(256))*5061+b"end")
            lib = server.library = Library()
            lib.sources = publish([str(source)])
            ident, = lib.sources
            guest = Transfers(base/"guest.json", port, token=lib.key)
            try:
                guest.route = "Relayed"
                guest.refresh()
                self.assertTrue(guest.room_blocks)
                self.assertEqual(guest.get(ident, 0, BLOCK+32)[1][32:], source.read_bytes()[:BLOCK])
                guest.update({"jobs": {ident: {"folder": str(output)}}})
                job = guest.jobs[ident]
                job.thread.result(timeout=10)
                self.assertEqual(job.unit, ROOM_BLOCK)
                self.assertEqual((output/source.name).read_bytes(), source.read_bytes())
                guest.latency = 1900
                guest.playback_active = True
                self.assertEqual(job.relay_ceiling(8, 2), 1)
                guest.playback_active = False
                self.assertEqual(job.relay_ceiling(8, 2), 2)
                lib.sources = {}
                self.assertEqual(guest.get(ident, "r0", ROOM_BLOCK+32)[0], 404)
            finally:
                guest.close()
