"""Exercise protected playback without sending saved headers to other origins."""
from contextlib import contextmanager
from http.client import HTTPResponse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlsplit
from urllib.request import Request, urlopen

from tools import kairo_media_proxy as proxy_module
from tools.kairo_media_proxy import MediaProxy, ProxyError, inspect_media, register_proxy
from tools.kairo_media_servers import handle_request, item_id


MEDIA = bytes(range(256)) * 1024
PRIVATE = {"Authorization": "Bearer fixture-secret", "Cookie": "session=fixture-cookie",
           "X-Private": "fixture-custom", "User-Agent": "PrivateClient"}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def reply(self, body=b"", status=200, content_type="application/octet-stream", headers=None):
        body = body.encode() if isinstance(body, str) else body
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.end_headers()
        self.close_connection = True
        if self.command != "HEAD":
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def dispatch(self):
        parsed = urlsplit(self.path)
        record = {"path": parsed.path, "query": parse_qs(parsed.query), "headers": dict(self.headers), "method": self.command}
        self.server.fixture.calls.append(record)
        self.server.fixture.route(self, record)

    do_GET = do_HEAD = dispatch


class Origin:
    def __init__(self):
        self.calls = []
        self.other = None
        self.epoch = "one"
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.server.fixture = self
        self.base = "http://127.0.0.1:%d" % self.server.server_port
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def route(self, handler, call):
        path, headers, query = call["path"], call["headers"], call["query"]
        if path == "/same":
            return handler.reply(status=302, headers={"Location": self.base + "/binary"})
        if path == "/foreign":
            return handler.reply(status=302, headers={"Location": self.other.base + "/binary"})
        if path == "/roundtrip":
            return handler.reply(status=307, headers={"Location": self.other.base + "/return"})
        if path == "/return":
            return handler.reply(status=308, headers={"Location": self.other.base + "/binary"})
        if path.startswith("/redirect/"):
            number = int(path.rsplit("/", 1)[1])
            return handler.reply(status=302, headers={"Location": self.base + "/redirect/" + str(number + 1)})
        if path == "/error":
            return handler.reply("Do not expose fixture-secret or upstream details", 500)
        if path == "/master.m3u8":
            body = ('#EXTM3U\n#EXT-X-VERSION:3\n'
                    '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",NAME="Audio",URI="audio.m3u8"\n'
                    '#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Text",URI="' + self.other.base + '/subs.m3u8"\n'
                    '#EXT-X-SESSION-KEY:METHOD=AES-128,URI="' + self.other.base + '/key.bin"\n'
                    '#EXT-X-STREAM-INF:BANDWIDTH=1000000,AUDIO="audio",SUBTITLES="subs"\n' + self.other.base + '/variant.m3u8\n')
            return handler.reply(body, content_type="application/vnd.apple.mpegurl")
        if path in {"/audio.m3u8", "/subs.m3u8", "/variant.m3u8"}:
            media = "subtitle.vtt" if path == "/subs.m3u8" else "binary"
            return handler.reply('#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:5,\n' + media + '\n#EXT-X-ENDLIST\n', content_type="application/vnd.apple.mpegurl")
        if path in {"/live-no-end.m3u8", "/vod-type.m3u8"}:
            kind = "#EXT-X-PLAYLIST-TYPE:VOD\n" if path == "/vod-type.m3u8" else ""
            return handler.reply('#EXTM3U\n#EXT-X-TARGETDURATION:5\n' + kind + '#EXTINF:5,\nbinary\n', content_type="application/vnd.apple.mpegurl")
        if path == "/live-master.m3u8":
            return handler.reply('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\n' + self.other.base + '/live-no-end.m3u8\n', content_type="application/vnd.apple.mpegurl")
        if path == "/cycle.m3u8":
            return handler.reply('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\ncycle.m3u8\n', content_type="application/vnd.apple.mpegurl")
        if path in {"/signed", "/live.m3u8", "/segment"}:
            if query.get("token") != [self.epoch] or headers.get("Authorization") != "Bearer " + self.epoch:
                return handler.reply("Expired private token", 401)
            if path == "/live.m3u8":
                return handler.reply('#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:5,\nsegment?token=' + self.epoch + '\n#EXT-X-ENDLIST\n', content_type="application/vnd.apple.mpegurl")
        if path == "/key.bin":
            return handler.reply(b"0123456789abcdef")
        if path == "/subtitle.vtt":
            return handler.reply("WEBVTT\n\n00:00:00.000 --> 00:00:01.000\nExample\n", content_type="text/vtt")
        if path == "/head-disabled" and handler.command == "HEAD":
            return handler.reply(status=405)
        if path in {"/binary", "/signed", "/segment", "/head-disabled", "/dropped", "/changed"}:
            start, end, status = 0, len(MEDIA) - 1, 200
            byte_range = headers.get("Range")
            if byte_range:
                left, right = byte_range.removeprefix("bytes=").split("-", 1)
                if left:
                    start = int(left)
                    end = min(int(right) if right else end, end)
                else:
                    start = max(0, len(MEDIA) - int(right))
                if start >= len(MEDIA) or end < start:
                    return handler.reply(status=416, headers={"Content-Range": "bytes */%d" % len(MEDIA)})
                status = 206
            outgoing = {"Accept-Ranges": "bytes", "ETag": '"fixture"'}
            if path in {"/dropped", "/changed"}:
                if "If-Range" not in headers:
                    handler.send_response(status)
                    handler.send_header("Content-Length", str(end - start + 1))
                    handler.send_header("ETag", '"fixture"')
                    if status == 206:
                        handler.send_header("Content-Range", f"bytes {start}-{end}/{len(MEDIA)}")
                    handler.end_headers()
                    handler.wfile.write(MEDIA[start:start + 8192])
                    handler.close_connection = True
                    return
                if path == "/changed":
                    outgoing["ETag"] = '"replacement"'
            if status == 206:
                outgoing["Content-Range"] = "bytes %d-%d/%d" % (start, end, len(MEDIA))
            return handler.reply(MEDIA[start:end + 1], status, "video/mp4", outgoing)
        return handler.reply(status=404)


def get(url, method="GET", headers=None, data=None):
    try:
        response = urlopen(Request(url, method=method, headers=headers or {}, data=data), timeout=5)
    except HTTPError as error:
        response = error
    with response:
        return response.code, response.headers, response.read()


def manifest_urls(raw):
    text = raw.decode()
    return re.findall(r'URI="([^"]+)"', text) + [line for line in text.splitlines() if line and not line.startswith("#")]


class MediaProxyTests(unittest.TestCase):
    def test_player_can_revoke_lease_while_proxy_is_reading(self):
        with tempfile.TemporaryDirectory() as d:
            lease = Path(d)/"lease.json"
            lease.write_bytes(b"ready")
            with proxy_module.open_lease(lease) as reader:
                lease.unlink()
                self.assertEqual(reader.read(), b"ready")
            self.assertFalse(proxy_module.state_matches(lease, b"ready"))

    @classmethod
    def setUpClass(cls):
        cls.first, cls.second = Origin(), Origin()
        cls.first.other = cls.second
        cls.second.other = cls.first

    @classmethod
    def tearDownClass(cls):
        cls.first.close()
        cls.second.close()

    def setUp(self):
        self.first.calls.clear()
        self.second.calls.clear()
        self.first.epoch = self.second.epoch = "one"

    @contextmanager
    def session(self, path="/binary", headers=PRIVATE, resolver=None):
        if resolver is None:
            resolver = lambda: {"ok": True, "url": self.first.base + path, "headers": dict(headers), "title": "Example", "kind": "video"}
        with MediaProxy(resolver) as proxy:
            yield proxy

    def assert_no_private_headers(self, call):
        for name in ("Authorization", "Cookie", "X-Private"):
            self.assertNotIn(name, call["headers"])
        self.assertNotEqual(call["headers"].get("User-Agent"), "PrivateClient")

    def test_interrupted_transfer_resumes_at_first_missing_byte(self):
        with self.session("/dropped") as proxy:
            self.assertEqual(get(proxy.url)[2], MEDIA)
            self.assertEqual(get(proxy.url, headers={"Range": "bytes=19-12345"})[2], MEDIA[19:12346])
            self.assertEqual(self.first.calls[-1]["headers"]["Range"], "bytes=8211-12345")
            self.assertEqual(self.first.calls[-1]["headers"]["If-Range"], '"fixture"')

    def test_interrupted_transfer_never_splices_replaced_file(self):
        from http.client import IncompleteRead
        with self.session("/changed") as proxy:
            with self.assertRaises(IncompleteRead) as caught:
                get(proxy.url)
            self.assertEqual(caught.exception.partial, MEDIA[:8192])

    def test_direct_get_head_range_suffix_and_unsatisfied_seek(self):
        with self.session() as proxy:
            status, headers, body = get(proxy.url)
            self.assertEqual((status, body), (200, MEDIA))
            self.assertEqual(headers["Content-Length"], str(len(MEDIA)))
            status, headers, body = get(proxy.url, "HEAD")
            self.assertEqual((status, body), (200, b""))
            self.assertEqual(headers["Content-Length"], str(len(MEDIA)))
            status, headers, body = get(proxy.url, headers={"Range": "bytes=17-1050", "If-Range": '"fixture"'})
            self.assertEqual((status, body), (206, MEDIA[17:1051]))
            self.assertEqual(headers["Content-Range"], "bytes 17-1050/%d" % len(MEDIA))
            self.assertEqual(self.first.calls[-1]["headers"]["If-Range"], '"fixture"')
            self.assertEqual(get(proxy.url, headers={"Range": "bytes=-31"})[2], MEDIA[-31:])
            status, headers, body = get(proxy.url, headers={"Range": "bytes=999999-"})
            self.assertEqual((status, body), (416, b""))
            self.assertEqual(headers["Content-Range"], "bytes */%d" % len(MEDIA))
            self.assertTrue(all(call["headers"].get("Authorization") == PRIVATE["Authorization"] for call in self.first.calls))

    def test_redirects_drop_all_saved_headers_on_other_origin_and_do_not_restore_them(self):
        for path in ("/same", "/foreign", "/roundtrip"):
            with self.subTest(path=path), self.session(path) as proxy:
                self.first.calls.clear()
                self.second.calls.clear()
                status, _, body = get(proxy.url, headers={"Range": "bytes=10-19", "Authorization": "caller-secret", "X-Caller": "untrusted"})
                self.assertEqual((status, body), (206, MEDIA[10:20]))
                for call in self.first.calls + self.second.calls:
                    self.assertEqual(call["headers"]["Range"], "bytes=10-19")
                    self.assertNotIn("X-Caller", call["headers"])
                if path == "/same":
                    self.assertEqual(self.first.calls[-1]["headers"]["Authorization"], PRIVATE["Authorization"])
                else:
                    for call in self.second.calls:
                        self.assert_no_private_headers(call)
                    if path == "/roundtrip":
                        self.assert_no_private_headers(self.first.calls[-1])

    def test_hls_variants_keys_audio_subtitles_and_segments_use_opaque_routes(self):
        with self.session("/master.m3u8") as proxy:
            status, _, body = get(proxy.url)
            self.assertEqual(status, 200)
            self.assertNotIn(self.first.base.encode(), body)
            self.assertNotIn(self.second.base.encode(), body)
            self.assertNotIn(b"fixture-secret", body)
            children = manifest_urls(body)
            self.assertEqual(len(children), 4)
            for url in children:
                self.assertTrue(url.startswith(proxy.url.rsplit("/", 1)[0] + "/"))
                child_status, child_headers, child_body = get(url)
                self.assertEqual(child_status, 200)
                if child_headers["Content-Type"] == "application/vnd.apple.mpegurl":
                    for media in manifest_urls(child_body):
                        self.assertEqual(get(media)[0], 200)
            self.assertTrue(any(call["path"] == "/subtitle.vtt" for call in self.second.calls))
            self.assertTrue(any(call["path"] == "/key.bin" for call in self.second.calls))
            self.assertTrue(all(call["headers"].get("Authorization") == PRIVATE["Authorization"] for call in self.first.calls))
            for call in self.second.calls:
                self.assert_no_private_headers(call)

    def test_expired_direct_and_hls_child_tokens_refresh_without_changing_proxy_urls(self):
        for path in ("/signed", "/live.m3u8"):
            with self.subTest(path=path):
                self.first.epoch = "one"
                resolutions = []
                def resolve():
                    resolutions.append(self.first.epoch)
                    return {"ok": True, "url": self.first.base + path + "?token=" + self.first.epoch,
                            "headers": {"Authorization": "Bearer " + self.first.epoch}, "title": "Refresh", "kind": "video"}
                with self.session(resolver=resolve) as proxy:
                    root = proxy.url
                    body = get(root)[2]
                    playable = manifest_urls(body)[0] if path.endswith("m3u8") else root
                    self.assertEqual(get(playable)[2], MEDIA)
                    self.first.epoch = "two"
                    self.assertEqual(get(playable)[2], MEDIA)
                    self.assertEqual(proxy.url, root)
                    self.assertEqual(resolutions, ["one", "two"])
                    if path.endswith("m3u8"):
                        self.assertEqual(manifest_urls(get(root)[2])[0], playable)

    def test_register_keeps_origin_policy_and_rejects_wrong_token_host_and_browser_origin(self):
        with self.session() as proxy:
            for target in (self.first.base + "/subtitle.vtt", self.second.base + "/subtitle.vtt"):
                result = register_proxy({"proxy_url": proxy.url, "url": target})
                self.assertTrue(result["ok"], result)
                self.assertEqual(result["headers"], {})
                self.assertNotIn(target, result["url"])
                self.assertTrue(get(result["url"])[2].startswith(b"WEBVTT"))
            self.assertEqual(self.first.calls[-1]["headers"]["Authorization"], PRIVATE["Authorization"])
            self.assert_no_private_headers(self.second.calls[-1])
            endpoint = proxy.url.rsplit("/", 1)[0] + "/register"
            body = json.dumps({"url": self.first.base + "/binary"}).encode()
            for url, headers, status in ((endpoint.replace(proxy.token, "x" * 32), {"Content-Type": "application/json"}, 404),
                                         (endpoint, {"Content-Type": "application/json", "Host": "example.test"}, 403),
                                         (endpoint, {"Content-Type": "application/json", "Origin": "http://example.test"}, 403),
                                         (endpoint, {"Content-Type": "text/plain"}, 400)):
                self.assertEqual(get(url, "POST", headers, body)[0], status)
            self.assertFalse(register_proxy({"proxy_url": self.first.base + "/" + proxy.token + "/root", "url": "file:///etc/passwd"})["ok"])

    def test_route_manifest_redirect_and_connection_limits_fail_safely(self):
        with self.session() as proxy:
            with patch.object(proxy_module, "MAX_ROUTES", 6):
                first = proxy.register(self.first.base + "/unused/0")
                for index in range(1, 20):
                    proxy.register(self.first.base + "/unused/" + str(index))
                self.assertEqual(len(proxy.routes), 6)
                self.assertEqual(get(proxy.route_url(first))[0], 404)
            cycle = ('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\n' + self.first.base + '/binary\n').encode()
            with self.assertRaises(ProxyError):
                proxy.manifest(cycle, self.first.base + "/binary", "root")
            with patch.object(proxy_module, "MAX_MANIFEST", 64), self.assertRaises(ProxyError):
                proxy.manifest(b"#EXTM3U\n#EXT-X-VERSION:3\n" + b" " * 65, self.first.base, "root")
        with self.session() as proxy:
            for _ in range(proxy_module.MAX_CONNECTIONS):
                self.assertTrue(proxy.server.slots.acquire(timeout=1))
            try:
                calls = len(self.first.calls)
                # Saturation rejects a connection before parsing its request.
                # Read that response before a client write can race the close
                # and surface a Winsock reset instead of the HTTP status.
                target = urlsplit(proxy.url)
                with socket.create_connection((target.hostname, target.port), timeout=5) as denied:
                    with HTTPResponse(denied) as response:
                        response.begin()
                        self.assertEqual(response.status, 503)
                        self.assertEqual(response.read(), b"")
                self.assertEqual(len(self.first.calls), calls, "Rejected connections reached the origin")
            finally:
                for _ in range(proxy_module.MAX_CONNECTIONS):
                    proxy.server.slots.release()
            self.assertEqual(get(proxy.url, headers={"Range": "bytes=0-0"})[2], MEDIA[:1])
            self.assertEqual(get(proxy.url, headers={"Range": "bytes=0-1,3-4"})[0], 416)
        with self.session("/redirect/0") as proxy:
            self.first.calls.clear()
            self.assertEqual(get(proxy.url)[0], 502)
            self.assertEqual(len(self.first.calls), 6)
        with self.session("/error") as proxy:
            status, _, body = get(proxy.url)
            self.assertEqual(status, 502)
            self.assertNotIn(b"fixture-secret", body)

    def test_head_fallback_and_metadata_never_publish_upstream_addresses(self):
        with self.session("/head-disabled") as proxy:
            status, headers, body = get(proxy.url, "HEAD")
            self.assertEqual((status, body), (200, b""))
            self.assertEqual(headers["Content-Length"], str(len(MEDIA)))
        result = proxy_module.safe_metadata({"title": self.first.base + "/?token=secret", "artist": "http://secret", "album": "Safe album", "kind": "audio", "duration": 12})
        self.assertEqual(result, {"title": "Media server item", "album": "Safe album", "kind": "audio", "duration": 12})

    def test_inspection_distinguishes_live_vod_and_master_playlists_without_forwarding_auth(self):
        for path, live in (("/live-no-end.m3u8", True), ("/audio.m3u8", False), ("/vod-type.m3u8", False), ("/master.m3u8", False), ("/live-master.m3u8", True)):
            with self.subTest(path=path):
                result = inspect_media({"url": self.first.base + path, "headers": PRIVATE})
                self.assertEqual(result, {"ok": True, "is_hls": True, "is_live": live})
        self.assertTrue(self.second.calls)
        for call in self.second.calls:
            self.assert_no_private_headers(call)
        self.assertEqual(inspect_media({"url": self.first.base + "/foreign", "headers": PRIVATE}), {"ok": True, "is_hls": False})
        self.assert_no_private_headers(self.second.calls[-1])
        with self.session("/live-no-end.m3u8") as proxy:
            self.assertEqual(inspect_media({"url": proxy.url, "headers": {}}), {"ok": True, "is_hls": True, "is_live": True})

    def test_inspection_rejects_cycles_and_oversized_manifests_without_guessing_live(self):
        self.assertFalse(inspect_media({"url": self.first.base + "/cycle.m3u8"})["ok"])
        with patch.object(proxy_module, "INSPECT_MAX", 32):
            result = inspect_media({"url": self.first.base + "/master.m3u8", "headers": PRIVATE})
        self.assertFalse(result["ok"])
        self.assertNotIn(self.first.base, json.dumps(result))
        self.assertNotIn("fixture-secret", json.dumps(result))

    def test_dispatcher_readiness_register_and_owner_exit_cleanup(self):
        with tempfile.TemporaryDirectory(prefix="kairo-proxy-test-") as config:
            source = handle_request({"action": "save", "config_dir": config,
                                     "source": {"type": "http", "url": self.first.base + "/binary", "headers": PRIVATE, "name": "Example"}})["source"]
            state = Path(config) / "kairo-cache" / "media-proxy-test.json"
            owner = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            process = None
            try:
                request = {"action": "proxy", "config_dir": config, "source_id": source["id"], "item_id": item_id("http", "direct"), "state_path": str(state), "owner": owner.pid}
                env = os.environ.copy()
                env["KAIRO_MEDIA_REQUEST"] = json.dumps(request)
                process = subprocess.Popen([sys.executable, "tools/kairo_jams_peer.py", "--media-request"], env=env,
                                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                deadline = time.monotonic() + 8
                while not state.exists() and process.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.02)
                self.assertTrue(state.exists(), "The proxy did not publish readiness")
                ready = json.loads(state.read_text())
                self.assertTrue(ready["ok"])
                self.assertEqual(ready["headers"], {})
                self.assertNotIn(self.first.base, json.dumps(ready))
                self.assertNotIn("fixture-secret", json.dumps(ready))
                if os.name != "nt":
                    self.assertEqual(state.stat().st_mode & 0o777, 0o600)
                self.assertEqual(get(ready["url"])[2], MEDIA)
                payload = {"action": "proxy-register", "proxy_url": ready["url"], "url": self.first.base + "/subtitle.vtt"}
                result = subprocess.run([sys.executable, "tools/kairo_jams_peer.py", "--media-request"], input=json.dumps(payload).encode(),
                                        capture_output=True, timeout=8, check=True)
                registered = json.loads(result.stdout)
                self.assertTrue(registered["ok"], registered)
                self.assertEqual(registered["headers"], {})
                self.assertTrue(get(registered["url"])[2].startswith(b"WEBVTT"))
                owner.terminate()
                owner.wait(timeout=5)
                stdout, stderr = process.communicate(timeout=8)
                self.assertEqual(json.loads(stdout), {"ok": True, "stopped": True})
                self.assertEqual(stderr, b"")
                self.assertFalse(state.exists())
                self.assertFalse(Path(str(state) + ".tmp").exists())
            finally:
                for child in (process, owner):
                    if child is not None and child.poll() is None:
                        child.kill()
                        child.wait(timeout=5)

    @contextmanager
    def lifecycle_proxy(self, parent_wrapper=False):
        with tempfile.TemporaryDirectory(prefix="kairo-proxy-lifetime-") as config:
            source = handle_request({"action": "save", "config_dir": config,
                                     "source": {"type": "http", "url": self.first.base + "/binary", "headers": PRIVATE, "name": "Example"}})["source"]
            state = Path(config) / "kairo-cache" / "media-proxy-test.json"
            owner = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            process = None
            try:
                request = {"action": "proxy", "config_dir": config, "source_id": source["id"], "item_id": item_id("http", "direct"), "state_path": str(state), "owner": owner.pid}
                env = dict(os.environ, KAIRO_MEDIA_REQUEST=json.dumps(request))
                bundled = os.getenv("KAIRO_MEDIA_TEST_HELPER")
                command = [bundled, "--media-request"] if bundled else [sys.executable, "tools/kairo_jams_peer.py", "--media-request"]
                if parent_wrapper and not bundled:
                    command = [sys.executable, "-c", "import subprocess,sys,time; subprocess.Popen(sys.argv[1:]); time.sleep(30)", *command]
                process = subprocess.Popen(command, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                deadline = time.monotonic() + 8
                while not state.exists() and process.poll() is None and time.monotonic() < deadline:
                    time.sleep(.02)
                self.assertTrue(state.exists(), "The proxy did not publish readiness")
                ready = json.loads(state.read_text())
                self.assertEqual(get(ready["url"])[2], MEDIA)
                yield owner, process, state, ready["url"]
            finally:
                for child in (owner, process):
                    if child is not None and child.poll() is None:
                        child.kill()
                        child.wait(timeout=5)
                if process is not None:
                    process.communicate(timeout=5)

    def assert_listener_stops(self, url):
        target = urlsplit(url)
        deadline = time.monotonic() + 1
        while True:
            try:
                with socket.create_connection((target.hostname, target.port), timeout=.1):
                    pass
            except OSError:
                return
            self.assertLess(time.monotonic(), deadline, "The playback proxy kept listening after its session ended")
            time.sleep(.01)

    def test_removed_or_replaced_ready_token_stops_proxy_while_owner_is_alive(self):
        for replacement in (None, b'{"url":"replacement-session"}'):
            with self.subTest(replacement=replacement), self.lifecycle_proxy() as (owner, process, state, url):
                if replacement is None:
                    state.unlink()
                else:
                    state.write_bytes(replacement)
                self.assert_listener_stops(url)
                self.assertIsNone(owner.poll(), "The listener test must keep its player alive")
                stdout, stderr = process.communicate(timeout=5)
                self.assertEqual(json.loads(stdout), {"ok": True, "stopped": True})
                self.assertEqual(stderr, b"")
                if replacement is None:
                    self.assertFalse(state.exists())
                else:
                    self.assertEqual(state.read_bytes(), replacement, "Cleanup deleted another session's marker")

    def test_launcher_exit_stops_proxy_child_while_owner_is_alive(self):
        with self.lifecycle_proxy(parent_wrapper=True) as (owner, process, state, url):
            process.kill()
            process.wait(timeout=5)
            self.assert_listener_stops(url)
            self.assertIsNone(owner.poll(), "The proxy owner must remain alive after launcher cancellation")
            process.communicate(timeout=5)
            self.assertFalse(state.exists(), "The orphaned helper left its readiness token behind")

    def test_orphan_startup_does_not_recreate_readiness(self):
        with tempfile.TemporaryDirectory(prefix="kairo-proxy-orphan-") as config:
            state = Path(config) / "kairo-cache" / "media-proxy-test.json"
            with patch.object(proxy_module.os, "getppid", return_value=1), patch.object(proxy_module, "handle_request") as resolve:
                result = proxy_module.serve_proxy({"action": "proxy", "config_dir": config,
                    "state_path": str(state), "owner": os.getpid()}, None)
            self.assertFalse(result["ok"])
            resolve.assert_not_called()
            self.assertFalse(state.exists())
            @contextmanager
            def alive(_):
                yield lambda: True
            resolved = {"ok": True, "url": self.first.base + "/binary", "headers": PRIVATE}
            with patch.object(proxy_module.os, "getppid", side_effect=[123, 456]), \
                    patch.object(proxy_module, "handle_request", return_value=resolved), \
                    patch.object(proxy_module.os, "replace") as publish:
                result = proxy_module.serve_proxy({"action": "proxy", "config_dir": config,
                    "state_path": str(state), "owner": os.getpid()}, alive)
            self.assertFalse(result["ok"])
            publish.assert_not_called()
            self.assertFalse(state.exists(), "A cancelled late resolve recreated readiness")

    def test_web_session_routes_range_request_through_configured_proxy(self):
        source = proxy_module.session_source({"url": self.first.base + "/binary", "proxy": self.second.base})
        proxy = MediaProxy(lambda: source)
        # Force urllib to proxy loopback targets regardless of local bypass settings.
        with patch("urllib.request.proxy_bypass", return_value=False):
            response, _ = proxy.upstream(source["url"], transport={"Range": "bytes=12-63"})
        with response:
            self.assertEqual((response.code, response.read()), (206, MEDIA[12:64]))
        self.assertFalse(self.first.calls)
        self.assertEqual(self.second.calls[0]["headers"]["Host"], urlsplit(self.first.base).netloc)

    def test_web_session_cookie_scope_and_redirect_credentials(self):
        source = proxy_module.session_source({"url": self.first.base + "/binary",
            "headers": {"Authorization": "Bearer fixture-secret", "Referer": self.first.base},
            "cookies": "session=fixture-cookie; domain=127.0.0.1; path=/;\n"
                       "scoped=private; domain=127.0.0.1; path=/private/;\n"
                       "tls_session=private; domain=127.0.0.1; path=/; secure;\n"})
        with MediaProxy(lambda: source) as proxy:
            self.assertEqual(get(proxy.url)[2], MEDIA)
            sent = self.first.calls[-1]["headers"]
            self.assertEqual(sent["Authorization"], "Bearer fixture-secret")
            self.assertEqual(sent["Cookie"], "session=fixture-cookie")
            foreign = proxy.register(self.first.base + "/foreign")
            self.assertEqual(get(proxy.route_url(foreign))[2], MEDIA)
            self.assert_no_private_headers(self.second.calls[-1])
            self.assertNotIn("Referer", self.second.calls[-1]["headers"])
        for cookies in ("session=bad; domain=example.invalid;", "x" * 16385,
                        "x=y; path=relative;", "bad=value\x00"):
            with self.subTest(cookies=cookies[:40]), self.assertRaises(ProxyError):
                proxy_module.session_source({"url": self.first.base + "/binary", "cookies": cookies})

    def test_ephemeral_web_proxy_keeps_credentials_off_disk_and_exits(self):
        with tempfile.TemporaryDirectory(prefix="kairo-web-preview-") as config:
            state = Path(config) / "kairo-cache" / "web-preview.json"
            request = {"action": "proxy-session", "config_dir": config, "state_path": str(state),
                       "owner": os.getpid(), "url": self.first.base + "/binary", "headers": PRIVATE,
                       "cookies": "other=second-secret; domain=127.0.0.1; path=/;\n"}
            command = ([os.environ["KAIRO_MEDIA_TEST_HELPER"]] if os.getenv("KAIRO_MEDIA_TEST_HELPER")
                       else [sys.executable, "tools/kairo_jams_peer.py"])
            process = subprocess.Popen([*command, "--media-request"], stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                env=dict(os.environ, KAIRO_MEDIA_REQUEST=json.dumps(request)))
            try:
                deadline = time.monotonic() + 8
                while not state.exists() and process.poll() is None and time.monotonic() < deadline:
                    time.sleep(.02)
                self.assertTrue(state.exists(), "The web preview proxy did not publish readiness")
                ready = json.loads(state.read_text())
                self.assertEqual(ready["headers"], {})
                self.assertEqual(get(ready["url"], headers={"Range": "bytes=12-63"})[2], MEDIA[12:64])
                self.assertIn("session=fixture-cookie", self.first.calls[-1]["headers"].get("Cookie", ""))
                self.assertIn("other=second-secret", self.first.calls[-1]["headers"].get("Cookie", ""))
                for file in Path(config).rglob("*"):
                    if file.is_file():
                        text = file.read_text()
                        self.assertNotIn("secret", text)
                        self.assertNotIn(self.first.base, text)
                self.assertFalse((Path(config) / "kairo-media-servers.json").exists())
                state.unlink()
                stdout, stderr = process.communicate(timeout=8)
                self.assertEqual(json.loads(stdout), {"ok": True, "stopped": True})
                self.assertEqual(stderr, b"")
                self.assert_listener_stops(ready["url"])
            finally:
                if process.poll() is None:
                    process.kill()
                process.communicate(timeout=5)


if __name__ == "__main__":
    unittest.main()

class ResolverStatus(unittest.TestCase):
    def test_only_authentication_status_is_forwarded(self):
        for status in (401, 403, 404, '401', None):
            with self.subTest(status=status), self.assertRaises(ProxyError) as error:
                MediaProxy.refresh(type('Resolver', (), {
                    'resolver': staticmethod(lambda: {'ok': False, 'http_status': status})
                })())
            self.assertEqual(error.exception.status, status if status in (401,403) else 502)
