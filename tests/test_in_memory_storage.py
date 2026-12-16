"""Unit tests for desktop KAIRO's shared Python in-memory storage layer."""
import http.client
import json
import unittest

from tests.in_memory_storage import InMemoryStorage, in_memory_webdav_server


class InMemoryStorageTests(unittest.TestCase):
    def test_backup_recovery_and_stale_writer_rejection(self):
        store = InMemoryStorage({
            "state.json": b"{corrupt",
            "state.json.bak": {"value": 1},
        })
        s1 = store.session()
        self.assertEqual(s1.read_json("state.json"), {"value": 1})
        self.assertTrue(s1.write_json("state.json", {"value": 2}))

        s2 = store.session()
        self.assertEqual(s2.read_json("state.json"), {"value": 2})
        self.assertTrue(s1.write_json("state.json", {"value": 3}))
        # s2 still holds generation 2 and must be rejected
        self.assertFalse(s2.write_json("state.json", {"value": 99}))
        self.assertEqual(json.loads(store.read_bytes("state.json")), {"value": 3})
        self.assertEqual(json.loads(store.read_bytes("state.json.bak")), {"value": 2})

    def test_virtual_file_open_and_simulated_failure(self):
        store = InMemoryStorage()
        with store.open("playlist.m3u", "w") as f:
            f.write("#EXTM3U\n/a.flac\n")
        self.assertTrue(store.exists("playlist.m3u"))
        with store.open("playlist.m3u", "r") as f:
            self.assertEqual(f.read(), "#EXTM3U\n/a.flac\n")

        store.fail_writes = True
        self.assertFalse(store.session().write_json("x.json", {"k": 1}))
        self.assertTrue(store.remove("playlist.m3u"))
        self.assertFalse(store.exists("playlist.m3u"))

    def test_in_memory_webdav_server(self):
        with in_memory_webdav_server({
            "A+B & C": {"track.flac": bytes(range(256)) * 4},
        }) as port:
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
            conn.request("PROPFIND", "/", headers={"Depth": "1"})
            resp = conn.getresponse()
            body = resp.read()
            self.assertEqual(resp.status, 207)
            self.assertIn(b"A%2BB%20%26%20C", body)

            conn.request("GET", "/A%2BB%20%26%20C/track.flac", headers={"Range": "bytes=0-127"})
            r2 = conn.getresponse()
            chunk = r2.read()
            self.assertEqual(r2.status, 206)
            self.assertEqual(len(chunk), 128)
            self.assertEqual(r2.getheader("Content-Range"), "bytes 0-127/1024")

            conn.request("GET", "/../secret.txt")
            r3 = conn.getresponse()
            r3.read()
            self.assertEqual(r3.status, 404)
            conn.close()


if __name__ == "__main__":
    unittest.main()
