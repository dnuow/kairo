"""Exercise original media transfer with temporary synthetic files."""
import hashlib
import http.client
import json
import os
from pathlib import Path
import secrets
import tempfile
import time
import unittest
from unittest.mock import patch

from tools.kairo_jam_relay import Relay
from tools.kairo_jams_peer import TransportEvents, run_server
from tools.kairo_transfers import BLOCK, Library, Transfers, checkpoint, publish, safe_name, manifest, preview_selection, media_header


def wait_until(predicate, timeout=12):
    start = time.monotonic()
    while time.monotonic()-start < timeout:
        result = predicate()
        if result:
            return result
        time.sleep(.05)
    raise AssertionError("Transfer timed out")


class RecoveryTest(unittest.TestCase):
    def test_relay_pipeline_and_room_diagnostics(self):
        from tools.kairo_transfers import Download
        with tempfile.TemporaryDirectory() as d:
            peer = Transfers(Path(d)/"guest.json", 0)
            try:
                peer.route = "Relayed"
                wait_until(lambda: peer.route_file.exists() and peer.route_file.read_text() == "Relayed")
                job = Download.__new__(Download)
                job.service, job.fast = peer, True
                peer.latency, peer.window = 160, 12
                job.result = {"speed": 4*BLOCK}
                self.assertEqual(job.relay_ceiling(8, .2), 4)
                self.assertEqual(job.relay_ceiling(8, 6), 1)
                self.assertEqual(job.relay_ceiling(8, 1), 2)
                peer.latency = 3000
                self.assertEqual(job.relay_ceiling(8, .2), 1)
                peer.latency = 160
                job.result["speed"] = 50*BLOCK
                self.assertEqual(job.relay_ceiling(8, .2), 12)
                job.result["retries"] = 1
                self.assertEqual(job.relay_ceiling(8, .2), 8)
                job.clean_blocks = 12
                self.assertEqual(job.relay_ceiling(8, .2), 12)
                self.assertEqual(job.relay_ceiling(8, 3), 1)
            finally:
                peer.close()
            self.assertFalse(peer.route_file.exists())

    def test_selected_route(self):
        events = TransportEvents()
        events.observe("iroh::_events::path::open: network_path=Ip(test)")
        self.assertIsNone(events.route)
        events.observe("iroh::_events::path::selected: network_path=Relay(test)")
        self.assertEqual(events.route, "Relayed")
        events.observe("iroh::_events::path::selected: network_path=Ip(test) prev_network_path=Relay(test)")
        self.assertEqual(events.route, "Direct")

    def test_existing_media_requires_full_hash_match(self):
        with tempfile.TemporaryDirectory() as d, patch.dict(os.environ, LOCALAPPDATA=d):
            original = b"fLaC" + bytes(BLOCK)
            path = Path(d)/"file.flac"
            for same in (True, False):
                path.write_bytes(original if same else original[:-1]+b"x")
                peer = Transfers(Path(d)/"test.json", 0)
                try:
                    peer.resume = True
                    peer.files = {"a": dict(id="a"*24, size=len(original), name=path.name)}
                    calls = []
                    def fetch(ident, block, limit):
                        if isinstance(block, str):
                            return 200, b"".join(hashlib.sha256(data).digest()
                                                 for data in (original[:BLOCK], original[BLOCK:]))
                        calls.append(block)
                        data = original[block*BLOCK:(block+1)*BLOCK]
                        return 200, hashlib.sha256(data).digest()+data
                    peer.get = fetch
                    peer.update({"standalone": True, "destination": d, "jobs": {"a": {"folder": d}}})
                    peer.jobs["a"].thread.result(5)
                    snapshot = peer.snapshot()
                    self.assertIsInstance(snapshot["free"], int)
                    row = snapshot["jobs"][0]
                    self.assertEqual(row["status"], "Complete")
                    self.assertEqual(Path(row["path"]) == path, same)
                    self.assertEqual(bool(calls), not same)
                    self.assertEqual(Path(row["path"]).read_bytes(), original)
                finally:
                    peer.close()

    def test_full_disk_only_verifies_existing_originals(self):
        from types import SimpleNamespace
        with tempfile.TemporaryDirectory() as d:
            peer = Transfers(Path(d)/"guest.json", 0)
            try:
                peer.resume = True
                data = b"fLaC"+bytes(1024)
                for name in ("same", "different", "absent"):
                    peer.files[name] = dict(id=name, name=name+".flac", size=len(data))
                (Path(d)/"same.flac").write_bytes(data)
                other = data[:-1]+b"x"
                (Path(d)/"different.flac").write_bytes(other)
                calls = []
                def fetch(ident, block, limit):
                    calls.append(block)
                    return 200, hashlib.sha256(data).digest()
                peer.get = fetch
                with patch("tools.kairo_transfers.shutil.disk_usage", return_value=SimpleNamespace(free=0)):
                    peer.update(dict(standalone=True, jobs={k:dict(folder=d) for k in peer.files}))
                    for job in peer.jobs.values():
                        job.thread.result(timeout=5)
                self.assertTrue(peer.jobs["same"].result["duplicate"])
                self.assertEqual(peer.jobs["different"].result["status"], "Not enough space")
                self.assertEqual(peer.blocked["absent"]["status"], "Not enough space")
                self.assertEqual((Path(d)/"different.flac").read_bytes(), other)
                self.assertEqual(calls, ["h0-1", "h0-1"])
                self.assertFalse(list(Path(d).glob("*.part")))
            finally:
                peer.close()

    def test_snapshot_tracks_in_place_cover_changes(self):
        with tempfile.TemporaryDirectory() as d:
            peer = Transfers(Path(d)/"guest.json", 0)
            try:
                peer.files["a"] = dict(id="a", size=128, name="track.flac")
                old = peer.snapshot()
                self.assertEqual(old, peer.snapshot())
                peer.files["a"]["cover"] = "cover.png"
                self.assertNotEqual(old, peer.snapshot())
            finally:
                peer.close()

    def test_retry_reuses_received_blocks(self):
        from concurrent.futures import Future
        from tools.kairo_transfers import Download
        from unittest.mock import Mock
        job = Download.__new__(Download)
        job.mode, job.window, job.result = "Save", 4, {}
        job.service = Mock(standalone=True)
        job.service.stop.wait.return_value = False
        saved, queued = Future(), Future()
        saved.set_result((200, b"pending"))
        job.pending = {4:saved, 5:queued}
        job.retry()
        self.assertTrue(queued.cancelled())
        self.assertEqual(job.pending, {4:saved})
        self.assertEqual(job.window, 2)

    def test_seek_prefetch(self):
        from tools.kairo_transfers import Download
        from unittest.mock import Mock
        job = Download.__new__(Download)
        job.pending, job.blocks, job.window = {}, {0}, 4
        job.service, job.file = Mock(), {"id": "a"}
        job.request(50, 1, 100)
        self.assertEqual(set(job.pending), {51, 52, 53})

    def test_save_retry_after_destination_becomes_available(self):
        with tempfile.TemporaryDirectory() as d:
            peer = Transfers(Path(d)/"guest.json", 0)
            try:
                data = b"fLaC"+bytes(100)
                peer.files = {"a": dict(id="a"*24, name="a.flac", size=len(data))}
                peer.get = lambda *_: (200, hashlib.sha256(data).digest()+data)
                request = {"jobs": {"a": {"folder": d}}}
                with patch("tools.kairo_transfers.Download.open_part", side_effect=PermissionError):
                    peer.update(request)
                    peer.jobs["a"].thread.result(5)
                self.assertEqual(peer.jobs["a"].result["status"], "Cannot save file")
                request["jobs"]["a"]["retry"] = 1
                peer.update(request)
                peer.jobs["a"].thread.result(5)
                self.assertEqual((Path(d)/"a.flac").read_bytes(), data)
            finally:
                peer.close()

    def test_preflight(self):
        with tempfile.TemporaryDirectory() as d:
            peer = Transfers(Path(d)/"test.json", 0)
            try:
                peer.files = {k: dict(id=k, size=BLOCK, name=k+".flac") for k in ("a", "b")}
                with patch("tools.kairo_transfers.shutil.disk_usage") as usage:
                    usage.return_value.free = BLOCK
                    peer.update({"jobs": {k: {"folder": d} for k in peer.files}})
                self.assertFalse(peer.jobs)
                self.assertEqual(len(peer.blocked), 2)
                self.assertEqual(peer.snapshot()["jobs"][0]["required"], 2*BLOCK)
                peer.update({"jobs": {"a": {"folder": d}}})
                self.assertFalse(peer.jobs, "removing another blocked file must not start a transfer")
                peer.update({"jobs": {}})
                self.assertFalse(peer.blocked)
            finally:
                peer.close()

    def test_rejoin(self):
        for change in ("none", "local", "sender", "cancel"):
            with self.subTest(change=change), tempfile.TemporaryDirectory() as d, \
                    patch.dict(os.environ, LOCALAPPDATA=d), Relay(("127.0.0.1", 0)) as owner, \
                    Relay(("127.0.0.1", 0), guest_of=owner) as server, run_server(server) as port:
                root = Path(d)
                lib = server.library = Library()
                lib.standalone = True
                song = root/"song.flac"
                target = root/"out"
                target.mkdir()
                song.write_bytes(b"fLaC"+bytes(4*BLOCK))
                lib.sources = publish([song])
                def start(first):
                    peer = Transfers(root/"guest.json", port, token=lib.key)
                    peer.update({"standalone": True, "destination": str(target)})
                    peer.refresh()
                    key = next(iter(peer.files))
                    self.assertEqual(bool(peer.files[key].get("partial")), not first)
                    real = peer.get
                    calls = []
                    def fetch(ident, block, limit):
                        if ident == key and isinstance(block, int):
                            calls.append(block)
                            if first and block >= 2:
                                raise ConnectionResetError
                        return real(ident, block, limit)
                    peer.get = fetch
                    peer.update({"standalone": True, "jobs": {key: {"folder": str(target)}}})
                    return peer, peer.jobs[key], calls
                peer, job, calls = start(True)
                try:
                    wait_until(lambda: job.result["status"] == "Reconnecting")
                    if change == "cancel":
                        peer.update({})
                finally:
                    peer.close()
                    job.thread.result(timeout=5)
                if change == "cancel":
                    self.assertFalse(list(target.iterdir()))
                    continue
                partial, = target.glob("*.part")
                self.assertEqual(partial.stat().st_size, 2*BLOCK)
                if change != "none":
                    with (song if change == "sender" else partial).open("r+b") as stream:
                        stream.seek(BLOCK+9)
                        stream.write(b"changed")
                lib.sources = publish([song])
                peer, job, calls = start(False)
                try:
                    job.thread.result(timeout=8)
                    self.assertEqual(job.result["status"], "Complete")
                    expected = 2 if change == "none" else 1
                    self.assertEqual(job.result["reused"], expected*BLOCK)
                    self.assertEqual(min(calls), expected)
                    self.assertEqual((target/song.name).read_bytes(), song.read_bytes())
                    self.assertFalse(checkpoint(target, job.file).exists())
                finally:
                    peer.close()


class TransferTest(unittest.TestCase):
    def test_manifest_and_authorization(self):
        for name in ("../secret.mp3", "C:foo.mp4", "..\\file.ogg", "COM1.mp3", "a.exe",
                     "music.mp3:exe", ".hidden.flac", "bad\nname.mp3"):
            self.assertFalse(safe_name(name))
        with self.assertRaises(ValueError):
            manifest(b'{"files":[{"id":"aaaaaaaaaaaaaaaaaaaaaaaa","name":"../song.mp3","size":12}]}')
        lib = Library()
        visitor = secrets.token_hex(12)
        self.assertEqual(lib.serve(["wrong", visitor, "list", "0"])[0], 404)
        with tempfile.TemporaryDirectory() as d:
            song = Path(d)/"test.flac"
            song.write_bytes(b"fLaC"+b"x"*10)
            (Path(d)/"other.txt").write_bytes(b"private")
            lib.sources = publish([d], True)
            self.assertEqual(len(lib.sources), 1)
            ident = next(iter(lib.sources))
            self.assertNotIn(d, str(lib.serve([lib.key, visitor, "list", "0"])))
            self.assertEqual(lib.serve([lib.key, visitor, ident, "1"])[0], 416)
            self.assertEqual(lib.serve([lib.key, visitor, ident, "h0-1"])[0], 404)
            lib.standalone = True
            for invalid in ("h0-0", "h0-33", "h1-1", "h0-2"):
                self.assertEqual(lib.serve([lib.key, visitor, ident, invalid])[0], 416)
            self.assertEqual(lib.serve([lib.key, visitor, ident, "h0-1"])[1],
                             hashlib.sha256(song.read_bytes()).digest())
            song.write_bytes(b"different")
            self.assertEqual(lib.serve([lib.key, visitor, ident, "0"])[0], 409)

    def test_review_and_header_checks(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            (root/"disc").mkdir()
            good = root/"disc"/"song.flac"
            good.write_bytes(b"fLaC" + bytes(20))
            (root/"bad.mp3").write_bytes(b"MZ" + bytes(64))
            (root/"wrong.mp4").write_bytes(good.read_bytes())
            (root/".private").mkdir()
            (root/".private"/"song.flac").write_bytes(good.read_bytes())
            reviewed = preview_selection({"paths": [d], "folder": True})
            self.assertEqual([row["path"] for row in reviewed], [str(good.resolve())])
            stamps = {row["stamp"] for row in reviewed}
            (root/"late.flac").write_bytes(good.read_bytes())
            self.assertEqual(len(publish([good], approved=stamps)), 1)
            good.write_bytes(b"fLaC" + bytes(32))
            with self.assertRaises(ValueError):
                publish([good], approved=stamps)
            self.assertFalse(media_header("bad.mp3", b"ID3\x04\0\0\0\0\0\x20" + bytes(10)))
            self.assertFalse(media_header("bad.mkv", b"MZ" + bytes(128)))
            duplicate = dict(id="f"*24, name="x.flac", size=16)
            with self.assertRaises(ValueError):
                manifest(json.dumps({"files": [duplicate, duplicate]}))

    def test_standalone_lifetime(self):
        with tempfile.TemporaryDirectory() as d, Relay(("127.0.0.1", 0)) as owner, \
                Relay(("127.0.0.1", 0), guest_of=owner) as server, run_server(server) as port:
            root = Path(d)
            lib = server.library = Library()
            lib.standalone = True
            song = root/"song.flac"
            song.write_bytes(b"fLaC"+bytes(1024))
            lib.sources = publish([song])
            guest = Transfers(root/"guest.json", port, token=lib.key)
            try:
                guest.update({"standalone": True})
                guest.refresh()
                self.assertTrue(guest.heartbeat)
                self.assertTrue(guest.tile_support)
                guest.update({"standalone": True, "visible": [1, 1001]})
                guest.refresh()
                self.assertEqual(lib.wanted[guest.listener][1], {1})
                self.assertFalse(guest.tile_cache)
                guest.receive_tiles(b"bad", [1])
                guest.receive_tiles(b"\x00\x02"+bytes(6400), [1])
                self.assertFalse(guest.tile_cache)
                self.assertEqual(lib.serve([lib.key, guest.listener, "tiles", "0-../secret"])[0], 400)
                tile = bytes([1, 2, 3, 255])*1600
                from tools.kairo_transfers import small_cover
                cache = root/"thumb-1234abcd.bgra"
                cache.write_bytes(bytes([1, 2, 3, 255])*320*320)
                lib.tiles[1] = small_cover(cache)
                with self.assertRaises(ValueError):
                    small_cover(song)
                lib.wanted.clear()
                guest.refresh()
                self.assertEqual(Path(guest.tile_cache[1]).read_bytes(), tile)
                self.assertEqual(next(iter(guest.files.values()))["cover"], guest.tile_cache[1])
                real = guest.get
                def down(*args):
                    raise ConnectionResetError
                guest.get = down
                guest.refresh()
                self.assertTrue(guest.files)
                self.assertFalse(guest.ended)
                guest.get = real
                guest.refresh()
                self.assertEqual(guest.message, "Connected")
                key = next(iter(guest.files))
                self.assertTrue(lib.end_share())
                self.assertEqual(guest.get(key, 0, BLOCK+32)[0], 410)
                guest.refresh()
                self.assertTrue(guest.snapshot()["ended"])
                self.assertFalse(guest.files)
                guest.ended = False
                guest.get = down
                guest.last_contact = time.monotonic()-26
                guest.refresh()
                self.assertEqual(guest.message, "Sender unreachable")
                self.assertTrue(guest.ended)
            finally:
                guest.close()

    def test_reconnect_active_save_only(self):
        from types import SimpleNamespace
        with tempfile.TemporaryDirectory() as folder:
            guest = Transfers(Path(folder)/"guest.json", 0)
            try:
                guest.standalone = guest.resume = guest.heartbeat = True
                guest.last_contact = time.monotonic()-32
                guest.get = lambda *args: (503, b"")
                guest.jobs["a"] = SimpleNamespace(mode="Save", paused=False, cancelled=False,
                    thread=SimpleNamespace(done=lambda: False), file={"size": BLOCK}, result={"done": 0})
                guest.refresh()
                self.assertFalse(guest.ended)
                self.assertTrue(guest.restart_transport())
                self.assertFalse(guest.restart_transport())
                guest.restart_at = 0
                guest.jobs["a"].paused = True
                self.assertFalse(guest.restart_transport())
                guest.jobs.clear()
                guest.get = lambda *args: (410, b"")
                guest.refresh()
                self.assertTrue(guest.ended)
                self.assertFalse(guest.restart_transport())
            finally:
                guest.jobs.clear()
                guest.close()

    def test_save_window_and_header_gate(self):
        with tempfile.TemporaryDirectory() as d:
            base = Path(d)
            for standalone, limit, valid, expected in (
                    (True, 0, False, 1), (True, 0, True, 8),
                    (True, 1048576, True, 4), (False, 0, True, 4)):
                with self.subTest(standalone=standalone, limit=limit, valid=valid):
                    guest = Transfers(base/"guest.json", 0)
                    calls = []
                    def fetch(ident, block, maximum):
                        calls.append(block)
                        head = b"fLaC" if valid else b"MZ!!"
                        data = head + bytes(BLOCK-len(head))
                        return 200, hashlib.sha256(data).digest()+data
                    try:
                        guest.get = fetch
                        guest.files["track"] = dict(id="track", name="test.flac", size=10*BLOCK)
                        guest.update(dict(standalone=standalone, limit=limit,
                                          jobs={"track": {"folder": d}}))
                        job = guest.jobs["track"]
                        job.thread.result(timeout=10)
                        self.assertEqual(job.window, expected)
                        self.assertEqual(job.result["status"], "Complete" if valid else "Invalid media header")
                        self.assertEqual(sorted(calls), list(range(10)) if valid else [0])
                    finally:
                        guest.close()

    def test_transfers(self):
        with tempfile.TemporaryDirectory() as d, Relay(("127.0.0.1", 0)) as owner, \
                Relay(("127.0.0.1", 0), guest_of=owner) as server, run_server(server) as port:
            base = Path(d)
            output = base/"downloads"
            output.mkdir()
            source = base/"日本語.mkv"
            source.write_bytes(b"\x1aE\xdf\xa3matroska"+os.urandom(4*BLOCK+321))
            original = output/source.name
            original.write_bytes(b"untouched")
            song = base/"album.flac"
            song.write_bytes(b"fLaC"+os.urandom(65536))
            lib = server.library = Library()
            lib.sources = publish([str(source), str(song)])
            k, second = lib.sources
            guest = Transfers(base/"guest.json", port, token=lib.key)
            try:
                guest.refresh()
                self.assertEqual(len(guest.files), 2)
                fetch = guest.get
                def corrupt(*args):
                    status, data = fetch(*args)
                    return status, b"!"*32+data[32:]
                guest.get = corrupt
                save = {"folder": str(output)}
                guest.update({"jobs": {second: save}})
                guest.jobs[second].thread.result(timeout=5)
                self.assertEqual(guest.jobs[second].result["status"], "Integrity check failed")
                self.assertFalse((output/song.name).exists())
                guest.update({})
                def disguised(*args):
                    status, data = fetch(*args)
                    fake = b"MZ" + data[34:]
                    return status, hashlib.sha256(fake).digest() + fake
                guest.get = disguised
                guest.update({"jobs": {second: dict(save, mode="Original quality")}})
                guest.jobs[second].thread.result(timeout=5)
                self.assertEqual(guest.jobs[second].result["status"], "Invalid media header")
                self.assertFalse(guest.jobs[second].blocks)
                self.assertFalse(list(output.glob("*.part")))
                guest.update({})
                calls = []
                def reconnect(ident, i, limit):
                    if ident == k:
                        calls.append(i)
                        if i == 1 and calls.count(1) == 1:
                            raise ConnectionResetError()
                    return fetch(ident, i, limit)
                guest.get = reconnect
                cfg = {"jobs": {k: dict(save, mode="Download first"), second: save}}
                guest.update(cfg)
                wait_until(lambda: guest.jobs[k].result["status"] == "Reconnecting")
                cfg["jobs"][k]["paused"] = True
                guest.update(cfg)
                wait_until(lambda: guest.jobs[k].result["status"]=="Paused")
                self.assertEqual(guest.jobs[k].result["done"], BLOCK)
                cfg["jobs"][k]["paused"] = False
                guest.update(cfg)
                for job in guest.jobs.values():
                    job.thread.result(timeout=8)
                    self.assertEqual(job.result["status"], "Complete")
                self.assertEqual(calls.count(0), 1)
                self.assertEqual(original.read_bytes(), b"untouched")
                self.assertEqual(Path(guest.jobs[k].result["path"]).read_bytes(), source.read_bytes())
                self.assertEqual((output/song.name).read_bytes(), song.read_bytes())
                guest.update({})
                guest.update({"jobs": {k: dict(save, mode="Original quality")}, "limit": 2048})
                job = guest.jobs[k]
                conn = http.client.HTTPConnection("127.0.0.1", guest.player.server_port, timeout=6)
                conn.request("GET", "/"+job.key+".mkv", headers={"Range": f"bytes={BLOCK*4}-"})
                response = conn.getresponse()
                self.assertEqual(response.status, 206)
                self.assertEqual(response.read(), source.read_bytes()[BLOCK*4:])
                self.assertNotIn(3, job.blocks)
                conn.close()
                guest.update({})
                job.thread.result(timeout=5)
                self.assertFalse(list(output.glob("*.part")))
            finally:
                guest.close()


if __name__ == "__main__":
    unittest.main()
