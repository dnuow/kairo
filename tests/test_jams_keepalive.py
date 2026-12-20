"""Keep successful HLS reads on one bounded relay connection."""
from http.client import HTTPConnection
import socket
import threading
import time
import unittest

from tools.kairo_jam_relay import PEER_ROOM, Relay, Room


class CountingRelay(Relay):
    def __init__(self):
        self.accepted = 0
        super().__init__(("127.0.0.1", 0))

    def get_request(self):
        result = super().get_request()
        self.accepted += 1
        return result


class HlsKeepAlive(unittest.TestCase):
    def setUp(self):
        self.segment = b"\x47" + bytes(187)
        self.manifest = (b"#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXTINF:0.500000,\n"
                         b"s00000000.ts\n")
        self.room = Room(audio_epoch="1", segments={"s00000000.ts": self.segment},
                         playlist=self.manifest, latest_segment=time.monotonic())
        self.server = CountingRelay()
        self.server.rooms["fixture-room"] = self.room
        self.guest = "/api/jams/fixture-room/" + self.room.guest
        self.host = "/api/jams/fixture-room/" + self.room.host
        self.worker = threading.Thread(target=self.server.serve_forever,
                                       kwargs={"poll_interval": .05}, daemon=True)
        self.worker.start()
        self.addCleanup(self.stop_server)

    def stop_server(self):
        self.server.shutdown()
        self.server.server_close()
        self.worker.join(timeout=2)

    def connection(self):
        connection = HTTPConnection("127.0.0.1", self.server.server_port, timeout=2)
        self.addCleanup(connection.close)
        return connection

    def test_live_music_stays_on_one_connection_and_stops_at_epoch_change(self):
        conn = self.connection()
        conn.request("GET", self.guest + "/audio/1/live.ts")
        with conn.getresponse() as response:
            self.assertEqual(response.status, 200)
            self.assertEqual(response.read(188), self.segment)
            second = b"\x47" + bytes([1])*187
            with self.server.audio_ready:
                self.room.segments["s00000001.ts"] = second
                self.server.audio_ready.notify_all()
            self.assertEqual(response.read(188), second)
            with self.server.audio_ready:
                self.room.clear_audio("2")
                self.server.audio_ready.notify_all()
            self.assertEqual(response.read(), b"")
        self.assertEqual(self.server.accepted, 1)
        conn.request("GET", self.guest + "/audio/1/live.ts")
        self.assertEqual(conn.getresponse().status, 404)

    def test_native_pcm_is_bounded_exact_and_epoch_scoped(self):
        with self.server.lock:
            self.server.rooms[PEER_ROOM] = self.server.rooms.pop("fixture-room")
        root = "/api/jams/" + PEER_ROOM + "/"
        guest = root + self.room.guest + "/audio/1/"
        host = root + self.room.host + "/audio/1/"

        def put(path, data):
            conn = self.connection()
            conn.request("PUT", path, data)
            return conn.getresponse().status

        suffix = "-s16le-44100-2.pcm"
        self.assertEqual(put(guest+"p00000000"+suffix, bytes(4)), 404)
        self.assertEqual(put(host+"p00000000"+suffix, bytes(3)), 400)
        for i in range(8):
            self.assertEqual(put(host+f"p{i:08d}"+suffix, bytes([i])*4096), 200)
        self.assertEqual(len(self.room.pcm), 6)
        self.assertEqual(put(host+"p00000008-s32le-48000-1.pcm", bytes(4)), 409)
        conn = self.connection()
        conn.request("GET", guest+"live.pcm")
        with conn.getresponse() as response:
            self.assertEqual(response.status, 200)
            self.assertEqual(response.read(8192), bytes([6])*4096+bytes([7])*4096)
            self.assertEqual(put(host+"p00000008"+suffix, bytes(4096)), 200)
            self.assertEqual(response.read(4096), bytes(4096))
            with self.server.audio_ready:
                self.room.clear_audio("2")
                self.server.audio_ready.notify_all()
            self.assertEqual(response.read(), b"")
        self.assertFalse(self.room.pcm)
        self.assertFalse(self.room.pcm_format)
        self.assertEqual(put(host+"p00000009"+suffix, bytes(4)), 404)

    def read_media(self, connection, name):
        connection.request("GET", self.guest + "/audio/1/" + name)
        response = connection.getresponse()
        self.assertEqual(response.status, 200)
        self.assertEqual(response.getheader("Connection"), "keep-alive")
        self.assertFalse(response.will_close)
        return response.read()

    def closed_request(self, method, path, *, version="HTTP/1.1", headers=(), body=b""):
        request = f"{method} {path} {version}\r\nHost: 127.0.0.1\r\n"
        request += "".join(name + ": " + value + "\r\n" for name, value in headers)
        with socket.create_connection(("127.0.0.1", self.server.server_port), timeout=2) as stream:
            stream.sendall(request.encode("ascii") + b"\r\n" + body)
            data = bytearray()
            while True:
                block = stream.recv(4096)
                if not block:
                    break
                data.extend(block)
                self.assertLess(len(data), 65536)
        head, response = bytes(data).split(b"\r\n\r\n", 1)
        self.assertIn(b"\r\nConnection: close", head)
        self.assertEqual(bytes(data).count(b"HTTP/1.1 "), 1,
                         "Unread request bytes must not become a second request")
        return int(head.split(b" ", 2)[1]), response

    def test_manifest_and_segments_share_one_tcp_connection(self):
        connection = self.connection()
        for name, expected in (("live.m3u8", self.manifest), ("s00000000.ts", self.segment),
                               ("live.m3u8", self.manifest)):
            self.assertEqual(self.read_media(connection, name), expected)
        self.assertEqual(self.server.accepted, 1)

    def test_every_reused_request_checks_credentials_and_route(self):
        for path, status in ((self.guest.replace(self.room.guest, "x" * 24) + "/audio/1/live.m3u8", 404),
                             (self.guest + "/state", 200)):
            with self.subTest(status=status):
                connection = self.connection()
                self.read_media(connection, "live.m3u8")
                accepts = self.server.accepted
                connection.request("GET", path)
                response = connection.getresponse()
                self.assertEqual(response.status, status)
                self.assertEqual(response.getheader("Connection"), "close")
                self.assertTrue(response.will_close)
                response.read()
                self.assertEqual(self.server.accepted, accepts)

    def test_unsupported_framing_and_client_close_do_not_persist(self):
        path = self.guest + "/audio/1/live.m3u8"
        next_request = f"GET {path} HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".encode("ascii")
        cases = [
            ("HTTP/1.0", (("Connection", "keep-alive"),), b""),
            ("HTTP/1.1", (("Connection", "close"),), b""),
            ("HTTP/1.1", (("Connection", "keep-alive, CLOSE"),), b""),
            ("HTTP/1.1", (("Content-Length", "4"),), b"data" + next_request),
            ("HTTP/1.1", (("Content-Length", "0"),), b""),
            ("HTTP/1.1", (("Transfer-Encoding", "chunked"),), b"0\r\n\r\n" + next_request),
        ]
        for version, headers, body in cases:
            with self.subTest(version=version, headers=headers):
                status, response = self.closed_request("GET", path, version=version, headers=headers, body=body)
                self.assertEqual(status, 200)
                self.assertEqual(response, self.manifest)

    def test_errors_posts_and_puts_close_the_connection(self):
        status, _ = self.closed_request("GET", self.guest + "/audio/1/missing.ts")
        self.assertEqual(status, 404)
        status, _ = self.closed_request("POST", "/api/jams/rooms", headers=(("Content-Length", "2"),), body=b"{}")
        self.assertEqual(status, 201)
        status, _ = self.closed_request("PUT", self.host + "/audio/1/s00000001.ts",
                                       headers=(("Content-Length", str(len(self.segment))),), body=self.segment)
        self.assertEqual(status, 200)

    def test_idle_media_connection_expires_after_the_existing_timeout(self):
        connection = self.connection()
        self.read_media(connection, "live.m3u8")
        stream = connection.sock
        self.assertIsNotNone(stream)
        stream.settimeout(6.5)
        self.assertEqual(stream.recv(1), b"", "An idle media connection must release its existing relay slot")

    def test_persistent_quota_reserves_transient_slots_and_is_released(self):
        retained = [self.connection() for _ in range(24)]
        for connection in retained:
            self.read_media(connection, "live.m3u8")
        connection = self.connection()
        connection.request("GET", self.guest + "/audio/1/s00000000.ts")
        response = connection.getresponse()
        self.assertEqual(response.status, 200)
        self.assertEqual(response.getheader("Connection"), "close")
        self.assertEqual(response.read(), self.segment)
        status, _ = self.closed_request("GET", self.guest + "/state")
        self.assertEqual(status, 200, "Persistent media must leave connection slots for controls")
        retained.pop().close()
        deadline = time.monotonic() + 2
        while True:
            connection.request("GET", self.guest + "/audio/1/live.m3u8")
            response = connection.getresponse()
            self.assertEqual(response.status, 200)
            persistent = not response.will_close
            self.assertEqual(response.read(), self.manifest)
            if persistent:
                break
            self.assertLess(time.monotonic(), deadline, "Closing a media connection did not release its quota")
            time.sleep(.01)


if __name__ == "__main__":
    unittest.main()
