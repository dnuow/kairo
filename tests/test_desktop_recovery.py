"""Regression checks for CD audio and relayed Jam transfers."""
import io
import hashlib
import tempfile
import unittest
from unittest.mock import patch
import wave
from pathlib import Path

from tools.kairo_jam_relay import Relay, Room
from tools.kairo_jams_peer import cd_info, cd_text, cd_track_extent, run_server, write_cd_wave
from tools.kairo_transfers import BLOCK, ROOM_BLOCK, BlockStream, Library, Transfers, publish


class Disc(unittest.TestCase):
    def test_musicbrainz_disc_id_and_cd_text(self):
        offsets = [150, 22767, 41887, 58317, 72102, 91375, 104652, 115380, 132165, 143932, 159870, 174597]
        toc = "010C" + "".join(f"{p:08X}" for p in [267257, *offsets]).ljust(800, "0")
        self.assertEqual(cd_info("", toc)["id"], "I5l9cCSFccLKFEKS.7wqSZAorPU-")
        def pack(kind, seq, text):
            return bytes((kind, 0, seq, 0)) + text.ljust(12, b"\0") + bytes(2)
        packs = (pack(128, 0, b"Album\0Track ") + pack(128, 1, b"1\0Track 2\0")
                 + pack(129, 2, b"Singer\0\t\0\t\0"))
        data = (len(packs)+2).to_bytes(2, "big")+bytes(2)+packs
        self.assertEqual(cd_text(data), {"titles": ["Album", "Track 1", "Track 2"],
                                         "artists": ["Singer", "Singer", "Singer"]})
        self.assertEqual(cd_text(data[:-1]), {})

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

    def test_burst_bounds_and_midstream_revocation(self):
        with tempfile.TemporaryDirectory() as d:
            file = Path(d)/"test.flac"
            file.write_bytes(b"fLaC"+bytes(3*ROOM_BLOCK))
            lib = Library()
            lib.sources = publish([str(file)])
            route = [lib.key, "a"*24, next(iter(lib.sources))]
            for invalid in ("br0-2", "br1-257", "br3-2", "br1-0"):
                self.assertEqual(lib.serve(route+[invalid])[0], 416)
            self.assertEqual(lib.serve(["no"]+route[1:]+["br1-2"])[0], 404)
            blocks = iter(lib.serve(route+["br1-3"])[1])
            first = next(blocks)
            self.assertEqual(first[:32], hashlib.sha256(first[32:]).digest())
            lib.end_share()
            self.assertEqual(list(blocks), [])

    def test_interrupted_run_resumes_from_verified_boundary(self):
        with tempfile.TemporaryDirectory() as d, Relay(("127.0.0.1", 0)) as owner, \
                Relay(("127.0.0.1", 0), guest_of=owner) as server, run_server(server) as port:
            base = Path(d)
            output = base/"dest"
            output.mkdir()
            source = base/"test.flac"
            source.write_bytes(b"fLaC"+bytes(range(256))*16384)
            lib = server.library = Library()
            lib.standalone = True
            lib.sources = publish([str(source)])
            ident, = lib.sources
            guest = Transfers(base/"guest.json", port, token=lib.key)
            guest.standalone = True
            guest.route = "Relayed"
            calls = []
            original = BlockStream.__iter__
            def cut(run):
                calls.append(run.start)
                yield next(original(run))
            try:
                guest.refresh()
                with patch.object(BlockStream, "__iter__", cut):
                    guest.update(dict(standalone=True, jobs={ident: {"folder": str(output)}}))
                    job = guest.jobs[ident]
                    job.thread.result(timeout=10)
                self.assertEqual(calls, [1])
                self.assertEqual(lib.sent, source.stat().st_size)
                self.assertEqual((output/source.name).read_bytes(), source.read_bytes())
            finally:
                guest.close()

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
