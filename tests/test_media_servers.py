"""Exercise media-server protocols against local authenticated HTTP fixtures."""
import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
import socket
import ssl
from pathlib import Path
import tempfile
import threading
import unittest
from unittest import mock
from urllib.error import URLError
from urllib.parse import parse_qs, unquote, urlsplit
import xml.etree.ElementTree as ET

from tools.kairo_media_servers import (
    Client, MAX_BODY, MediaError, Store, append_url, handle_request, http_url,
    discover, item_id, origin, parse_id, parse_xml,
)


class FixtureHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def reply(self, data=b"", code=200, mime="application/json", headers=None):
        if isinstance(data, (dict, list)):
            data = json.dumps(data, ensure_ascii=False).encode("utf-8")
        elif isinstance(data, str):
            data = data.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(data)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        if self.command != "HEAD":
            try:
                self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError):
                pass

    def dispatch(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        parsed = urlsplit(self.path)
        request = {"method": self.command, "path": parsed.path, "query": parse_qs(parsed.query),
                   "headers": dict(self.headers), "body": body}
        self.server.calls.append(request)
        try:
            self.server.fixture.route(self, request)
        except Exception as error:
            self.server.failures.append(repr(error))
            self.reply({"error": "Fixture failure"}, 500)

    do_GET = do_POST = do_PROPFIND = do_HEAD = dispatch


class Fixture:
    def __init__(self):
        self.calls = []
        self.failures = []
        self.track_count = 5
        self.token = "session-secret-1"
        self.signature = "signature-one"
        self.upnp_total = "3"
        self.modern_views = False
        self.admin_key = False
        self.dav_playlists = False
        self.upnp_playlist = False
        self.upnp_same_origin = False
        self.overfull_pages = False
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), FixtureHandler)
        self.server.fixture = self
        self.server.calls = self.calls
        self.server.failures = self.failures
        self.base = "http://127.0.0.1:" + str(self.server.server_port)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def require(self, handler, condition):
        if not condition:
            handler.reply({"error": "Denied"}, 401)
            return False
        return True

    def route(self, h, request):
        path, query, headers = request["path"], request["query"], request["headers"]
        if path.startswith("/music/rest/"):
            return self.subsonic(h, request)
        if path.startswith("/jelly/") or path.startswith("/emby/"):
            return self.jelly(h, request)
        if path.startswith("/dav/"):
            return self.webdav(h, request)
        if path == "/tunnel/device.xml":
            if self.upnp_same_origin and not self.require(h, query.get("access") == ["tunnel+key"]):
                return
            root_url = self.base + "/tunnel/" if self.upnp_same_origin else "http://192.168.50.20:8888/"
            control_url = "ContentDirectory/control" if self.upnp_same_origin else "/ContentDirectory/control"
            return h.reply('''<?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0">
                <URLBase>''' + root_url + '''</URLBase><device><friendlyName>Foobar Library</friendlyName><UDN>uuid:foobar-fixture</UDN>
                <serviceList><service><serviceType>urn:schemas-upnp-org:service:ContentDirectory:1</serviceType>
                <controlURL>''' + control_url + '''</controlURL></service></serviceList></device></root>''', mime="text/xml")
        if path == "/tunnel/ContentDirectory/control":
            if self.upnp_same_origin and not self.require(h, query.get("access") == ["tunnel+key"]):
                return
            return self.upnp(h, request)
        if path == "/tunnel/media/list.m3u":
            return h.reply("#EXTM3U\n#EXTINF:180,Tunneled song\nsong.flac?id=1&token=" + self.signature + "\n", mime="audio/x-mpegurl")
        if path == "/lists/library.m3u":
            return h.reply("#EXTM3U\n#EXTINF:180,First song\n../direct/track.flac?id=1&token=" + self.signature
                           + "\n#EXTINF:200,Second song\n../direct/track.flac?id=2&token=" + self.signature
                           + "\n#EXTINF:100,Other host\nhttp://127.0.0.2:9000/music.mp3\nfile:///etc/passwd\n", mime="audio/x-mpegurl")
        if path == "/lists/radio.pls":
            return h.reply("[playlist]\nFile2=../direct/video.mp4\nTitle2=Video\nLength2=20\nFile1=../direct/song.mp3\nTitle1=Station\nLength1=-1\nNumberOfEntries=2\n", mime="audio/x-scpls")
        if path == "/lists/nested.m3u":
            return h.reply("#EXTM3U\n#EXTINF:0,Nested PLS\nradio.pls\n", mime="audio/x-mpegurl")
        if path == "/lists/live.m3u8":
            return h.reply("#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:5,\nseg1.ts\n", mime="application/vnd.apple.mpegurl")
        if path == "/redirect":
            return h.reply(b"", 302, headers={"Location": self.base + "/direct/video.mp4"})
        if path == "/foreign-redirect":
            return h.reply(b"", 302, headers={"Location": "http://127.0.0.2:9000/stolen"})
        if path == "/bad-json/rest/ping.view":
            return h.reply("<html>Sign in to your tunnel</html>", mime="text/html")
        if path == "/failed/rest/ping.view":
            return h.reply({"subsonic-response": {"status": "failed", "error": {"code": 40, "message": "never return this secret"}}})
        if path == "/oversized/rest/ping.view":
            return h.reply(b" " * (MAX_BODY + 1))
        if path.startswith("/direct/"):
            return h.reply(b"fixture-media", mime="audio/flac" if path.endswith(".flac") else "video/mp4")
        return h.reply(b"", 404)

    def subsonic(self, h, r):
        q = r["query"]
        if q.get("apiKey") == ["fixture-api-key"]:
            valid = not any(name in q for name in ("u", "p", "t", "s"))
        else:
            salt = q.get("s", [""])[0]
            valid = q.get("u") == ["listener"] and len(salt) >= 6 and q.get("t") == [hashlib.md5(("pässword" + salt).encode("utf-8")).hexdigest()]
        valid = valid and q.get("v") == ["1.16.1"] and q.get("c") == ["Kairo"] and q.get("f") == ["json"]
        if not self.require(h, valid):
            return
        result = {"status": "ok", "version": "1.16.1"}
        endpoint = r["path"].rsplit("/", 1)[1].removesuffix(".view")
        track = lambda i: {"id": "song/" + str(i), "title": "Song " + str(i), "artist": "Artist", "album": "Album", "duration": 180, "size": 123456}
        if endpoint == "getAlbumList2":
            offset, size = int(q["offset"][0]), int(q["size"][0])
            if self.overfull_pages:
                size = 5
            result["albumList2"] = {"album": [{"id": str(i), "name": "Album " + str(i)} for i in range(offset, min(5, offset + size))]}
        elif endpoint == "getAlbum":
            result["album"] = {"song": [track(i) for i in range(5)]}
        elif endpoint == "getArtists":
            result["artists"] = {"index": [{"name": "A", "artist": [{"id": "artist-1", "name": "Artist"}]}]}
        elif endpoint == "getArtist":
            result["artist"] = {"album": [{"id": "0", "name": "Album 0"}]}
        elif endpoint == "getMusicFolders":
            result["musicFolders"] = {"musicFolder": [{"id": "folder1", "name": "Music"}]}
        elif endpoint == "getIndexes":
            result["indexes"] = {"index": [{"artist": [{"id": "directory1", "name": "Collection"}]}], "child": [track(1)]}
        elif endpoint == "getMusicDirectory":
            result["directory"] = {"child": [{"id": "nested", "title": "Nested", "isDir": True}, track(1)]}
        elif endpoint == "getPlaylists":
            result["playlists"] = {"playlist": [{"id": "playlist1", "name": "Favorites"}]}
        elif endpoint == "getPlaylist":
            result["playlist"] = {"entry": [track(1)]}
        elif endpoint == "search3":
            start, count = int(q["songOffset"][0]), int(q["songCount"][0])
            if self.overfull_pages:
                count = 5
            result["searchResult3"] = {"song": [track(i) for i in range(start, min(5, start + count))]}
        elif endpoint == "getSong":
            result["song"] = track(q["id"][0].rsplit("/", 1)[-1])
        elif endpoint != "ping":
            return h.reply({}, 404)
        return h.reply({"subsonic-response": result})

    def jelly(self, h, r):
        vendor = r["path"].split("/")[1]
        endpoint = r["path"][len(vendor) + 2:]
        expected = "MediaBrowser " if vendor == "jelly" else "Emby "
        auth = r["headers"].get("Authorization", "")
        if not self.require(h, auth.startswith(expected) and 'Client="Kairo"' in auth and 'DeviceId="' in auth):
            return
        if endpoint == "Users/AuthenticateByName":
            body = json.loads(r["body"])
            if not self.require(h, body == {"Username": "listener", "Pw": "secret"}):
                return
            return h.reply({"AccessToken": self.token, "User": {"Id": "user1"}})
        valid = ('Token="' + self.token + '"') in auth if vendor == "jelly" else r["headers"].get("X-Emby-Token") == self.token
        if not self.require(h, valid):
            return
        views = [{"Id": "view" + str(i), "Name": "Library " + str(i), "IsFolder": True} for i in range(3)]
        tracks = [{"Id": "track" + str(i), "Name": "Track " + str(i), "MediaType": "Audio", "Type": "Audio", "IndexNumber": i+1, "ParentIndexNumber": 2, "Artists": ["Singer " + str(i)], "Album": "Album", "AlbumId": "release1", "AlbumArtist": "Various", "ImageTags": {"Primary": "track-art"}, "RunTimeTicks": 1800000000} for i in range(self.track_count)]
        if endpoint == "UserViews" and self.modern_views:
            return h.reply({"Items": views, "TotalRecordCount": len(views)})
        if endpoint == "Users/user1/Views":
            return h.reply({"Items": views, "TotalRecordCount": len(views)})
        if endpoint == "Users/Me":
            if self.admin_key:
                return h.reply({"error": "API key has no user"}, 400)
            return h.reply({"Id": "user1", "Name": "listener"})
        if endpoint == "Users":
            return h.reply([{"Id": "unrelated", "Name": "another"}, {"Id": "user1", "Name": "listener"}])
        if endpoint in {"Items", "Users/user1/Items"}:
            start = int(r["query"].get("StartIndex", [0])[0])
            limit = int(r["query"].get("Limit", [100])[0])
            selected = [entry for entry in tracks if entry["Id"] in r["query"].get("Ids", [""])[0].split(",")] if "Ids" in r["query"] else tracks
            if self.overfull_pages:
                limit = len(selected)
            return h.reply({"Items": selected[start:start + limit], "TotalRecordCount": len(selected)})
        if endpoint.endswith("/PlaybackInfo"):
            return h.reply({"MediaSources": [{"Id": "original", "SupportsDirectPlay": True}, {"Id": "transcoded", "SupportsDirectPlay": False}], "PlaySessionId": "play-session"})
        if endpoint.startswith("Items/") or endpoint.startswith("Users/user1/Items/"):
            entry = next((entry for entry in tracks if entry["Id"] == endpoint.rsplit("/", 1)[1]), None)
            return h.reply(entry or {}, 200 if entry else 404)
        return h.reply({}, 404)

    def webdav(self, h, r):
        auth = "Basic " + base64.b64encode("listener:pässword".encode("utf-8")).decode("ascii")
        if not self.require(h, r["headers"].get("Authorization") == auth):
            return
        if r["method"] == "GET" and unquote(r["path"]) == "/dav/Café & Song.flac":
            return h.reply(getattr(self, "flac", b"fLaCfixture"), mime="audio/flac")
        if getattr(self, "dav_artwork", False) and r["method"] == "GET" and r["path"] in {"/dav/cover.jpg", "/dav/movie.jpg"}:
            return h.reply(b"\xff\xd8\xff" + r["path"].encode(), mime="image/jpeg")
        if r["method"] == "GET" and self.dav_playlists:
            if r["path"] == "/dav/list.m3u":
                if not self.require(h, r["query"].get("token") == [self.signature]):
                    return
                return h.reply("#EXTM3U\n#EXTINF:180,Protected relative\ntrack.flac?id=1&token=" + self.signature
                               + "\n#EXTINF:200,Other origin\nhttp://127.0.0.2:9000/outside.mp3\n"
                               + "#EXTINF:0,Nested playlist\nnested.pls?token=" + self.signature
                               + "\nfile:///etc/passwd\njavascript:alert(1)\n", mime="audio/x-mpegurl")
            if r["path"] == "/dav/nested.pls":
                if not self.require(h, r["query"].get("token") == [self.signature]):
                    return
                return h.reply("[playlist]\nFile1=deep.flac?token=" + self.signature + "\nTitle1=Deep track\n", mime="audio/x-scpls")
            if r["path"] == "/dav/loop.m3u":
                return h.reply("#EXTM3U\nloop.m3u\n", mime="audio/x-mpegurl")
            if r["path"] == "/dav/live.m3u8":
                return h.reply("#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:5,\nseg1.ts\n", mime="application/vnd.apple.mpegurl")
        if not self.require(h, r["method"] == "PROPFIND" and r["headers"].get("Depth") == "1"):
            return
        if r["path"] == "/dav/":
            entries = [("/dav/", "Music", True, "", "0"),
                       ("/dav/Album%20One/", "Album One", True, "", "0"),
                       ("/dav/Caf%C3%A9%20%26%20Song.flac?token=" + self.signature, "Café & Song", False, "audio/flac", "23456"),
                       ("/dav/movie.mkv", "Movie", False, "video/x-matroska", "45678"),
                       ("/dav/notes.txt", "Notes", False, "text/plain", "123"),
                       ("/dav/%2E%2E/private.mp3", "Escape", False, "audio/mpeg", "123"),
                       ("http://127.0.0.2:9000/dav/stolen.mp3", "Foreign", False, "audio/mpeg", "123")]
            if getattr(self, "dav_artwork", False):
                entries.extend([("/dav/cover.jpg", "Folder cover", False, "image/jpeg", "300"),
                                ("/dav/movie.jpg", "Movie cover", False, "image/jpeg", "300"),
                                ("/dav/other.mp4", "Other movie", False, "video/mp4", "400")])
            if self.dav_playlists:
                entries.extend([("/dav/list.m3u?token=" + self.signature, "Playlist", False, "audio/x-mpegurl", "300"),
                                ("/dav/loop.m3u", "Loop", False, "audio/x-mpegurl", "20"),
                                ("/dav/live.m3u8", "Live", False, "application/vnd.apple.mpegurl", "80")])
        else:
            entries = [(r["path"], "Album", True, "", "0"), (r["path"] + "inside.mp3", "Inside", False, "audio/mpeg", "100")]
        tree = ET.Element("{DAV:}multistatus")
        for path, title, folder, mime, size in entries:
            response = ET.SubElement(tree, "{DAV:}response")
            ET.SubElement(response, "{DAV:}href").text = path
            propstat = ET.SubElement(response, "{DAV:}propstat")
            ET.SubElement(propstat, "{DAV:}status").text = "HTTP/1.1 200 OK"
            prop = ET.SubElement(propstat, "{DAV:}prop")
            ET.SubElement(prop, "{DAV:}displayname").text = title
            resource = ET.SubElement(prop, "{DAV:}resourcetype")
            if folder:
                ET.SubElement(resource, "{DAV:}collection")
            ET.SubElement(prop, "{DAV:}getcontenttype").text = mime
            ET.SubElement(prop, "{DAV:}getcontentlength").text = size
        return h.reply(ET.tostring(tree, encoding="utf-8", xml_declaration=True), 207, "application/xml")

    def upnp(self, h, r):
        body = ET.fromstring(r["body"])
        values = {node.tag.rsplit("}", 1)[-1]: node.text or "" for node in body.iter()}
        if not self.require(h, r["headers"].get("Soapaction") == '"urn:schemas-upnp-org:service:ContentDirectory:1#Browse"'):
            return
        metadata = values["BrowseFlag"] == "BrowseMetadata"
        offset = int(values["StartingIndex"])
        count = int(values["RequestedCount"])
        didl = ET.Element("{urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/}DIDL-Lite")
        objects = [("folder", "0/1", "Collection"), ("audio", "0/song", "Original song"), ("video", "0/movie", "Movie")]
        if self.upnp_playlist:
            objects.append(("playlist", "0/list", "Device playlist"))
        if self.overfull_pages:
            count = len(objects)
        selected = [x for x in objects if x[1] == values["ObjectID"]] if metadata else objects[offset:offset + count]
        for kind, identity, title in selected:
            entry = ET.SubElement(didl, "container" if kind == "folder" else "item", {"id": identity, "parentID": "0"})
            ET.SubElement(entry, "{http://purl.org/dc/elements/1.1/}title").text = title
            if kind != "folder":
                ET.SubElement(entry, "{urn:schemas-upnp-org:metadata-1-0/upnp/}class").text = "object.item." + ("audioItem.musicTrack" if kind == "audio" else "videoItem.movie")
                ET.SubElement(entry, "res", {"protocolInfo": "http-get:*:image/jpeg:*", "size": "999999999"}).text = "http://192.168.50.20:8888/thumb.jpg"
                ET.SubElement(entry, "res", {"protocolInfo": "http-get:*:audio/mpeg:DLNA.ORG_CI=1", "bitrate": "100000"}).text = "http://192.168.50.20:8888/transcoded.mp3"
                mime, name = ("audio/x-mpegurl", "list.m3u") if kind == "playlist" else ("audio/flac", "song.flac") if kind == "audio" else ("video/mp4", "movie.mp4")
                resource = self.base + "/tunnel/media/" + name + "?id=1&sig=a%2Bb%20c" if self.upnp_same_origin else "http://192.168.50.20:8888/media/" + name
                ET.SubElement(entry, "res", {"protocolInfo": "http-get:*:" + mime + ":DLNA.ORG_CI=0", "bitrate": "50000", "duration": "0:03:20.5"}).text = resource
        response = ET.Element("{http://schemas.xmlsoap.org/soap/envelope/}Envelope")
        soap_body = ET.SubElement(response, "{http://schemas.xmlsoap.org/soap/envelope/}Body")
        result = ET.SubElement(soap_body, "{urn:schemas-upnp-org:service:ContentDirectory:1}BrowseResponse")
        ET.SubElement(result, "Result").text = ET.tostring(didl, encoding="unicode")
        ET.SubElement(result, "NumberReturned").text = str(len(selected))
        if self.upnp_total is not None:
            ET.SubElement(result, "TotalMatches").text = self.upnp_total
        return h.reply(ET.tostring(response, encoding="utf-8"), mime="text/xml")


class MediaServers(unittest.TestCase):
    def test_discovery_handles_root_replies_and_deduplicates_device_descriptions(self):
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as device:
            device.bind(("127.0.0.1", 0))
            device.settimeout(2)
            port = device.getsockname()[1]
            base = self.fixture.base
            target = base + "/tunnel/device.xml"

            def respond():
                for _ in range(6):
                    data, recipient = device.recvfrom(2048)
                    if b"ST: ssdp:all" not in data:
                        continue
                    for url in (target, target+"?adapter=2", base+"/router.xml", "http://127.0.0.2/other.xml"):
                        reply = f"HTTP/1.1 200 OK\r\nST: upnp:rootdevice\r\nLOCATION: {url}\r\n\r\n"
                        device.sendto(reply.encode("ascii"), recipient)

            with ThreadPoolExecutor(max_workers=1) as pool, \
                    mock.patch("tools.kairo_media_servers.SSDP_GROUP", ("127.0.0.1", port)), \
                    mock.patch("tools.kairo_media_servers.ssdp_interfaces", return_value=[]):
                pending = pool.submit(respond)
                result = discover(.4)
                pending.result(timeout=3)
            self.assertEqual(result["sources"], [{"name": "Foobar Library", "type": "upnp", "url": target}])

    @classmethod
    def setUpClass(cls):
        cls.fixture = Fixture()

    @classmethod
    def tearDownClass(cls):
        cls.fixture.close()

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.config = self.directory.name
        self.fixture.calls.clear()
        self.fixture.failures.clear()
        self.fixture.signature = "signature-one"
        self.fixture.token = "session-secret-1"
        self.fixture.upnp_total = "3"
        self.fixture.modern_views = False
        self.fixture.admin_key = False
        self.fixture.dav_artwork = False
        self.fixture.dav_playlists = False
        self.fixture.upnp_playlist = False
        self.fixture.upnp_same_origin = False
        self.fixture.overfull_pages = False

    def tearDown(self):
        self.assertEqual(self.fixture.failures, [])

    def call(self, action, **values):
        return handle_request({"action": action, "config_dir": self.config, **values})

    def success(self, action, **values):
        result = self.call(action, **values)
        self.assertTrue(result["ok"], result)
        return result

    def save(self, kind="subsonic", path="/music/", **values):
        source = {"name": "Fixture", "type": kind, "url": self.fixture.base + path, **values}
        return self.success("save", source=source)["source"]

    def sub(self):
        return self.save(username="listener", password="pässword")

    def test_store_secret_fields_edit_clear_and_permissions(self):
        saved = self.save("http", "/direct/video.mp4?token=private", username="listener", password="password", api_key="secret-key", headers={"CF-Access-Client-Secret": "private-header"})
        visible = self.success("list")
        encoded = json.dumps(visible)
        for secret in ("private-header", "secret-key", '"password":', "token=private"):
            self.assertNotIn(secret, encoded)
        self.assertTrue(saved["has_password"])
        self.assertTrue(saved["has_headers"])
        updated = self.success("save", source={**saved, "name": "Edited"})["source"]
        stored = Store(self.config).snapshot()["sources"][0]
        self.assertEqual(stored["password"], "password")
        self.assertTrue(stored["url"].endswith("?token=private"))
        self.assertEqual(updated["name"], "Edited")
        self.success("save", source={"id": saved["id"], "password": "", "api_key": "", "headers": []})
        self.assertFalse(self.success("list")["sources"][0]["has_credentials"])
        if os.name != "nt":
            self.assertEqual((Path(self.config) / "kairo-media-servers.json").stat().st_mode & 0o777, 0o600)
        self.success("delete", source_id=saved["id"])
        self.assertFalse(self.call("resolve", source_id=saved["id"], item_id=item_id("http", "direct"))["ok"])

    def test_concurrent_saves_do_not_lose_connections(self):
        def save(index):
            return self.call("save", source={"name": "Source " + str(index), "type": "http", "url": self.fixture.base + "/direct/" + str(index) + ".mp4"})
        with ThreadPoolExecutor(max_workers=8) as pool:
            results = list(pool.map(save, range(20)))
        for index, result in enumerate(results):
            if not result["ok"]:
                self.assertEqual(result, {"ok": False, "error": "Media-server settings are busy. Try again."})
                results[index] = save(index)
        self.assertTrue(all(x["ok"] for x in results), results)
        sources = self.success("list")["sources"]
        self.assertEqual(len(sources), 20)
        self.assertEqual(len({s["id"] for s in sources}), 20)
        self.assertEqual({s["id"] for s in sources}, {result["source"]["id"] for result in results})
        self.assertEqual({s["name"] for s in sources}, {"Source " + str(index) for index in range(20)})
        self.assertEqual({s["url"] for s in sources}, {self.fixture.base + "/direct/" + str(index) + ".mp4" for index in range(20)})

    def test_source_validation_blocks_userinfo_headers_and_schemes(self):
        for url in ("file:///etc/passwd", "http://user:secret@localhost/", "ftp://localhost/", "http://localhost/#fragment", "http://localhost:99999/", "http://localhost/\r\nSecret: x"):
            self.assertFalse(self.call("save", source={"type": "http", "url": url})["ok"], url)
        for headers in ({"Host": "other"}, {"Authorization": "token\r\nInjected: yes"}, {"Bad Header": "x"}, {"Authorization": "one", "authorization": "two"}):
            self.assertFalse(self.call("save", source={"type": "http", "url": self.fixture.base, "headers": headers})["ok"])
        self.assertEqual(self.success("list")["sources"], [])

    def test_subsonic_auth_browsing_and_original_stream(self):
        source = self.sub()
        self.success("test", source_id=source["id"])
        root = self.success("browse", source_id=source["id"])["items"]
        self.assertEqual([row["title"] for row in root], ["Albums", "Artists", "Music folders", "Playlists"])
        first = self.success("browse", source_id=source["id"], container=root[0]["id"], limit=2)
        second = self.success("browse", source_id=source["id"], container=root[0]["id"], limit=2, offset=first["next_offset"])
        self.assertEqual([x["title"] for x in first["items"] + second["items"]], ["Album 0", "Album 1", "Album 2", "Album 3"])
        album = self.success("browse", source_id=source["id"], container=first["items"][0]["id"], limit=2, offset=2)
        self.assertEqual([x["title"] for x in album["items"]], ["Song 2", "Song 3"])
        resolved = self.success("resolve", source_id=source["id"], item_id=album["items"][0]["id"])
        query = parse_qs(urlsplit(resolved["url"]).query)
        self.assertEqual(query["id"], ["song/2"])
        self.assertEqual(query["format"], ["raw"])
        self.assertEqual(query["maxBitRate"], ["0"])
        self.assertNotIn("p", query)
        self.assertNotIn("pässword", json.dumps(resolved))
        salts = [x["query"]["s"][0] for x in self.fixture.calls if "s" in x["query"]]
        self.assertEqual(len(salts), len(set(salts)))

    def test_subsonic_other_library_routes_and_search_pagination(self):
        source = self.sub()
        root = self.success("browse", source_id=source["id"])["items"]
        for branch in root[1:]:
            rows = self.success("browse", source_id=source["id"], container=branch["id"])["items"]
            self.assertTrue(rows)
            children = self.success("browse", source_id=source["id"], container=rows[0]["id"])["items"]
            self.assertTrue(children)
        search = self.success("search", source_id=source["id"], query="Song", offset=3, limit=2)
        self.assertEqual([row["title"] for row in search["items"]], ["Song 3", "Song 4"])

    def test_subsonic_api_key_omits_legacy_credentials(self):
        source = self.save(api_key="fixture-api-key", username="ignored", password="ignored")
        self.success("test", source_id=source["id"])
        self.assertEqual(self.fixture.calls[-1]["query"]["apiKey"], ["fixture-api-key"])
        self.assertFalse(any(key in self.fixture.calls[-1]["query"] for key in ("u", "p", "t", "s")))

    def test_catalog_pages_remain_bounded_when_servers_ignore_the_requested_limit(self):
        self.fixture.overfull_pages = True
        sub = self.sub()
        albums = self.success("browse", source_id=sub["id"])["items"][0]["id"]
        routes = [("browse", sub["id"], {"container": albums}, "Album "),
                  ("search", sub["id"], {"query": "Song"}, "Song ")]
        for vendor, path in (("jellyfin", "/jelly/"), ("emby", "/emby/")):
            source = self.save(vendor, path, username="listener", password="secret")
            routes.append(("browse", source["id"], {"container": item_id("folder", "view0")}, "Track "))
        for action, source_id, values, prefix in routes:
            with self.subTest(source=source_id, action=action):
                titles, offset = [], 0
                for _ in range(4):
                    page = self.success(action, source_id=source_id, offset=offset, limit=2, **values)
                    self.assertLessEqual(len(page["items"]), 2)
                    self.assertEqual(page["offset"], offset)
                    titles.extend(row["title"] for row in page["items"])
                    if page["next_offset"] is None:
                        break
                    self.assertEqual(page["next_offset"], offset + 2)
                    offset = page["next_offset"]
                else:
                    self.fail("The bounded catalog did not reach its final page")
                self.assertEqual(titles, [prefix + str(i) for i in range(5)])

    def test_json_api_errors_are_sanitized_and_bounded(self):
        for prefix in ("/bad-json/", "/failed/", "/oversized/"):
            source = self.save(path=prefix, username="listener", password="sensitive-password")
            response = self.call("test", source_id=source["id"])
            self.assertFalse(response["ok"])
            self.assertNotIn("sensitive-password", json.dumps(response))
            self.assertNotIn("never return this secret", json.dumps(response))

    def test_jellyfin_and_emby_login_views_paging_and_original_stream(self):
        for vendor, path in (("jellyfin", "/jelly/"), ("emby", "/emby/")):
            with self.subTest(vendor=vendor):
                source = self.save(vendor, path, username="listener", password="secret")
                views = self.success("browse", source_id=source["id"], limit=1, offset=1)
                self.assertEqual([x["title"] for x in views["items"]], ["Library 1"])
                self.assertEqual(views["next_offset"], 2)
                tracks = self.success("browse", source_id=source["id"], container=views["items"][0]["id"], limit=2, offset=2)
                self.assertEqual([x["title"] for x in tracks["items"]], ["Track 2", "Track 3"])
                resolved = self.success("resolve", source_id=source["id"], item_id=tracks["items"][0]["id"])
                parsed = urlsplit(resolved["url"])
                self.assertEqual(parsed.path, path + "Audio/track2/stream")
                query = parse_qs(parsed.query)
                self.assertEqual(query["Static"], ["true"])
                self.assertEqual(query["MediaSourceId"], ["original"])
                self.assertNotIn("api_key", query)
                self.assertIn("Authorization", resolved["headers"])
                self.assertEqual(resolved["duration"], 180)
                self.assertNotIn(self.fixture.token, json.dumps(self.success("list")))

    def test_jellyfin_import_pages_nested_views_and_deduplicates_tracks(self):
        self.fixture.modern_views = True
        source = self.save("jellyfin", "/jelly/", username="listener", password="secret")["id"]
        folder = self.success("browse", source_id=source)["items"][0]["id"]
        with mock.patch.object(self.fixture, "track_count", 601):
            for container in (folder, None):
                result = self.success("library-items", source_id=source, container=container)
                self.assertFalse(result["limited"])
                self.assertEqual(len(result["items"]), 601)
                self.assertEqual({r["album_id"] for r in result["items"]}, {"release1"})
                self.assertEqual(result["items"][0]["albumartist"], "Various")
                self.assertEqual(result["items"][1]["artist"], "Singer 1")
                self.assertEqual((result["items"][0]["track"], result["items"][0]["disc"]), (1, 2))
                self.assertEqual(self.fixture.calls[-1]["query"]["Recursive"], ["true"])
                self.assertEqual({row["title"] for row in result["items"]}, {"Track " + str(i) for i in range(601)})
                self.assertNotIn(self.fixture.token, json.dumps(result))

    def test_jellyfin_tls_errors_are_specific_and_private(self):
        source = dict(type="jellyfin", url="https://localhost:8920/?token=hidden", username="listener",
                      password="private-password")
        cases = {
            62: "name mismatch", 64: "name mismatch", 0x800B010F: "name mismatch",
            9: "not valid yet", 10: "expired", 0x800B0101: "certificate dates",
            18: "Self-signed", 0x800B0109: "Untrusted", 20: "issuer unavailable",
            0x800B010A: "issuer unavailable", 23: "revoked", 26: "server authentication",
            9999: "Error code 9999",
        }
        for code, hint in cases.items():
            error = ssl.SSLCertVerificationError("private-host.example")
            error.verify_code = code
            with self.subTest(code=code), mock.patch("tools.kairo_media_servers.media_opener") as opener:
                opener.return_value.open.side_effect = URLError(error) if code != 64 else error
                result = self.call("test", source=source)
                self.assertFalse(result["ok"])
                self.assertIn(hint, result["error"])
                self.assertNotRegex(json.dumps(result), "private|hidden|localhost|listener")
                opener.return_value.open.assert_called_once()

    def test_media_tls_context_reaches_loopback_and_remote_https(self):
        from tools.kairo_media_servers import media_opener
        from urllib.request import HTTPSHandler, Request
        context = ssl.create_default_context()
        with mock.patch("tools.kairo_media_servers._media_tls_context", return_value=context):
            for url in ("https://localhost:8920/", "https://media.example/"):
                opener = media_opener(url)
                handler, = [h for h in opener.handlers if isinstance(h, HTTPSHandler)]
                with mock.patch.object(handler, "do_open") as send:
                    handler.https_open(Request(url))
                    self.assertIs(send.call_args.kwargs["context"], context)
                    self.assertTrue(context.check_hostname)
                    self.assertEqual(context.verify_mode, ssl.CERT_REQUIRED)

    def test_localhost_login_bypasses_proxy_preserves_host_and_uses_ipv4(self):
        url = self.fixture.base.replace("127.0.0.1", "localhost") + "/jelly/"
        with mock.patch.dict(os.environ, {"http_proxy": "http://127.0.0.1:1", "no_proxy": ""}):
            self.success("test", source=dict(type="jellyfin", name="Local", url=url,
                                             username="listener", password="secret"))
        self.assertEqual(self.fixture.calls[0]["headers"]["Host"], urlsplit(url).netloc)

    def test_localhost_socket_falls_back_to_ipv6(self):
        from tools.kairo_media_servers import _loopback_connection
        with mock.patch("socket.create_connection", side_effect=[ConnectionRefusedError(), "connected"]) as connect:
            self.assertEqual(_loopback_connection(("localhost", 8096), 2, None), "connected")
            self.assertEqual(connect.call_args.args[0], ("::1", 8096))

    def test_jellyfin_expired_session_refreshes(self):
        source = self.save("jellyfin", "/jelly/", username="listener", password="secret")
        self.success("browse", source_id=source["id"])
        self.fixture.token = "session-secret-2"
        result = self.success("search", source_id=source["id"], query="Track")
        self.assertTrue(result["items"])
        stored = Store(self.config).snapshot()["sources"][0]
        self.assertEqual(stored["_token"], self.fixture.token)
        self.assertEqual(len([x for x in self.fixture.calls if x["path"].endswith("AuthenticateByName")]), 2)

    def test_jellyfin_api_key_browses_without_password(self):
        source = self.save("jellyfin", "/jelly/", api_key=self.fixture.token)
        self.success("test", source_id=source["id"])
        result = self.success("search", source_id=source["id"], query="Track", limit=2)
        self.assertEqual(len(result["items"]), 2)
        self.assertFalse(any(x["path"].endswith("AuthenticateByName") for x in self.fixture.calls))

    def test_jellyfin_modern_views_and_admin_key_user_selection(self):
        self.fixture.modern_views = True
        self.fixture.admin_key = True
        source = self.save("jellyfin", "/jelly/", api_key=self.fixture.token, username="listener")
        result = self.success("browse", source_id=source["id"], limit=1, offset=2)
        self.assertEqual(result["items"][0]["title"], "Library 2")
        stored = Store(self.config).snapshot()["sources"][0]
        self.assertEqual(stored["_user_id"], "user1")
        self.assertTrue(any(x["path"] == "/jelly/UserViews" for x in self.fixture.calls))
        self.assertFalse(any(x["path"] == "/jelly/Users/user1/Views" for x in self.fixture.calls))
        calls = len([x for x in self.fixture.calls if x["path"] == "/jelly/Users/Me"])
        self.success("browse", source_id=source["id"])
        self.assertEqual(len([x for x in self.fixture.calls if x["path"] == "/jelly/Users/Me"]), calls)
        self.success("save", source={"id": source["id"], "api_key": "updated"})
        updated = Store(self.config).snapshot()["sources"][0]
        self.assertNotIn("_user_id", updated)
        self.assertNotIn("_key_user_checked", updated)

    def test_jellyfin_admin_key_without_user_uses_item_root(self):
        self.fixture.admin_key = True
        source = self.save("jellyfin", "/jelly/", api_key=self.fixture.token)
        rows = self.success("browse", source_id=source["id"], limit=2)["items"]
        self.assertEqual([x["title"] for x in rows], ["Track 0", "Track 1"])
        self.assertFalse(any(x["path"] == "/jelly/Users" for x in self.fixture.calls))

    def test_webdav_album_tags_in_bounded_signed_range(self):
        source = self.save("webdav", "/dav/", username="listener", password="pässword")
        def field(value):
            data = value.encode()
            return len(data).to_bytes(4, "little") + data
        comments = field("test") + (5).to_bytes(4, "little") + b"".join(map(field, [
            "ALBUM=桜", "ALBUM ARTIST=Various", "ARTIST=Singer", "TRACKNUMBER=02/12", "DISCNUMBER=1"]))
        self.fixture.flac = b"fLaC" + bytes([132]) + len(comments).to_bytes(3, "big") + comments
        track = self.success("browse", source_id=source["id"])["items"][1]
        self.fixture.signature = "new"
        result = self.success("dav-tags", source_id=source["id"], ids=[track["id"]])
        self.assertEqual(result["items"], [dict(id=track["id"], album="桜", albumartist="Various",
                                               artist="Singer", track=2, disc=1, stamp=track["stamp"])])
        self.assertEqual(self.fixture.calls[-1]["headers"]["Range"], "bytes=0-65535")
        self.assertEqual(self.fixture.calls[-1]["query"]["token"], ["new"])

    def test_webdav_namespaces_unicode_folders_auth_and_signed_href_refresh(self):
        source = self.save("webdav", "/dav/", username="listener", password="pässword")
        rows = self.success("browse", source_id=source["id"])["items"]
        self.assertEqual([x["title"] for x in rows], ["Album One", "Café & Song", "Movie"])
        self.assertEqual([x["kind"] for x in rows], ["folder", "audio", "video"])
        folder = self.success("browse", source_id=source["id"], container=rows[0]["id"])
        self.assertEqual(folder["items"][0]["title"], "Inside")
        self.fixture.signature = "signature-two"
        resolved = self.success("resolve", source_id=source["id"], item_id=rows[1]["id"])
        self.assertTrue(resolved["url"].endswith("token=signature-two"))
        self.assertIn("Authorization", resolved["headers"])
        self.assertNotIn("signature", json.dumps(rows))
        page = self.success("search", source_id=source["id"], query="CAFÉ", limit=1)
        self.assertEqual(page["total"], 1)
        self.assertEqual(page["items"][0]["title"], "Café & Song")

    def test_server_library_import_includes_nested_media_and_download_keeps_existing_file(self):
        source = self.save("webdav", "/dav/", username="listener", password="pässword")["id"]
        result = self.success("library-items", source_id=source)
        self.assertFalse(result["limited"])
        by_name = {item["title"]: item for item in result["items"]}
        self.assertEqual(set(by_name), {"Inside", "Café & Song", "Movie"})
        folder = Path(self.config)
        name = "Café & Song.flac"
        (folder/name).write_bytes(b"Existing media")
        downloaded = self.success("download", source_id=source, item_id=by_name["Café & Song"]["id"],
                                  destination=str(folder))
        self.assertEqual(downloaded["name"], "Café & Song (2).flac")
        self.assertEqual((folder/downloaded["name"]).read_bytes(), b"fLaCfixture")
        self.assertEqual((folder/name).read_bytes(), b"Existing media")
        self.assertFalse(list(folder.glob(".kairo-download-*.part")))

    def test_webdav_keeps_album_art_and_uses_per_video_sidecars(self):
        self.fixture.dav_artwork = True
        source = self.save("webdav", "/dav/", username="listener", password="pässword")
        entries = {item["title"]: item for item in self.success("browse", source_id=source["id"])["items"]}
        self.assertEqual(parse_id(entries["Café & Song"]["cover"], ("dav-cover",))["i"], "/dav/cover.jpg")
        self.assertEqual(parse_id(entries["Movie"]["cover"], ("dav-cover",))["i"], "/dav/movie.jpg")
        self.assertNotIn("cover", entries["Other movie"])
        for title, path in (("Café & Song", "/dav/cover.jpg"), ("Movie", "/dav/movie.jpg")):
            artwork = self.success("artwork", source_id=source["id"], cover_id=entries[title]["cover"])
            self.assertEqual(bytes.fromhex(artwork["cover"]), b"\xff\xd8\xff" + path.encode())
        for path in ("/private.jpg", "/dav/%2e%2e/private.jpg", "/dav/movie.mkv"):
            cover = self.call("artwork", source_id=source["id"], cover_id=item_id("dav-cover", path))
            self.assertFalse(cover["ok"])

    def test_webdav_rejects_forged_outside_folder_identifier(self):
        source = self.save("webdav", "/dav/", username="listener", password="pässword")
        for path in ("/private.mp3", "/dav/%2e%2e/private.mp3", "/dav/../private.mp3", "/dav/%5c..%5cprivate.mp3"):
            result = self.call("resolve", source_id=source["id"], item_id=item_id("audio", path))
            self.assertFalse(result["ok"], path)
        self.assertEqual(self.fixture.calls, [])

    def test_webdav_tunnel_query_is_preserved_for_media(self):
        source = self.save("webdav", "/dav/?access=tunnel%2Bkey", username="listener", password="pässword")
        rows = self.success("browse", source_id=source["id"])["items"]
        resolved = self.success("resolve", source_id=source["id"], item_id=rows[2]["id"])
        self.assertEqual(parse_qs(urlsplit(resolved["url"]).query), {"access": ["tunnel+key"]})
        signed = self.success("resolve", source_id=source["id"], item_id=rows[1]["id"])
        self.assertEqual(parse_qs(urlsplit(signed["url"]).query), {"access": ["tunnel+key"], "token": ["signature-one"]})

    def dav_playlist(self, name="Playlist"):
        self.fixture.dav_playlists = True
        source = self.save("webdav", "/dav/?access=tunnel-key", username="listener", password="pässword", headers={"X-Tunnel-Key": "private"})
        rows = self.success("browse", source_id=source["id"])["items"]
        return source, next(row for row in rows if row["title"] == name)

    def test_webdav_playlist_browse_pages_signed_children_and_auth_isolation(self):
        source, playlist = self.dav_playlist()
        self.assertEqual(playlist["kind"], "playlist")
        rejected = self.call("resolve", source_id=source["id"], item_id=playlist["id"])
        self.assertFalse(rejected["ok"])
        self.assertIn("Open this playlist", rejected["error"])
        first = self.success("browse", source_id=source["id"], container=playlist["id"], limit=1)
        second = self.success("browse", source_id=source["id"], container=playlist["id"], limit=1, offset=first["next_offset"])
        self.assertEqual(first["total"], 3)
        self.assertEqual(first["search_scope"], "playlist")
        self.assertEqual(first["items"][0]["title"], "Protected relative")
        self.assertEqual(parse_id(first["items"][0]["id"])["k"], "playlist-entry")
        self.assertEqual(parse_id(first["items"][0]["id"])["p"], playlist["id"])
        self.assertNotIn("token", json.dumps(first["items"]))
        self.fixture.signature = "new-parent-and-child-signature"
        resolved = self.success("resolve", source_id=source["id"], item_id=first["items"][0]["id"])
        self.assertEqual(parse_qs(urlsplit(resolved["url"]).query), {"id": ["1"], "token": [self.fixture.signature], "access": ["tunnel-key"]})
        self.assertIn("Authorization", resolved["headers"])
        self.assertEqual(resolved["headers"]["X-Tunnel-Key"], "private")
        foreign = self.success("resolve", source_id=source["id"], item_id=second["items"][0]["id"])
        self.assertEqual(foreign["headers"], {})
        self.assertEqual(foreign["url"], "http://127.0.0.2:9000/outside.mp3")
        self.assertNotIn("_headers", resolved)

    def test_nested_playlist_resolution_refreshes_all_parents(self):
        source, playlist = self.dav_playlist()
        rows = self.success("browse", source_id=source["id"], container=playlist["id"])["items"]
        nested = next(row for row in rows if row["title"] == "Nested playlist")
        self.assertEqual(nested["kind"], "playlist")
        contents = self.success("search", source_id=source["id"], container=nested["id"], query="deep")
        self.assertEqual(contents["total"], 1)
        self.assertEqual(contents["items"][0]["title"], "Deep track")
        self.fixture.signature = "latest-nested-signature"
        resolved = self.success("resolve", source_id=source["id"], item_id=contents["items"][0]["id"])
        self.assertTrue(urlsplit(resolved["url"]).path.endswith("deep.flac"))
        self.assertEqual(parse_qs(urlsplit(resolved["url"]).query)["token"], [self.fixture.signature])
        self.assertIn("Authorization", resolved["headers"])

    def test_cyclic_playlist_browsing_stops_at_four_levels(self):
        source, playlist = self.dav_playlist("Loop")
        identifier = playlist["id"]
        for _ in range(4):
            rows = self.success("browse", source_id=source["id"], container=identifier)["items"]
            self.assertEqual(len(rows), 1)
            identifier = rows[0]["id"]
        before = len(self.fixture.calls)
        result = self.call("browse", source_id=source["id"], container=identifier)
        self.assertFalse(result["ok"])
        self.assertIn("nested too deeply", result["error"])
        self.assertEqual(len(self.fixture.calls), before)

    def test_webdav_hls_playlist_browses_as_single_playable_video(self):
        source, playlist = self.dav_playlist("Live")
        rows = self.success("browse", source_id=source["id"], container=playlist["id"])["items"]
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["id"], playlist["id"])
        self.assertEqual(rows[0]["kind"], "video")
        resolved = self.success("resolve", source_id=source["id"], item_id=rows[0]["id"])
        self.assertEqual(resolved["kind"], "video")
        self.assertEqual(urlsplit(resolved["url"]).path, "/dav/live.m3u8")

    def test_upnp_soap_pagination_tunnel_and_original_resource_selection(self):
        source = self.save("upnp", "/tunnel/device.xml", media_base_url=self.fixture.base + "/tunnel/")
        self.success("test", source_id=source["id"])
        first = self.success("browse", source_id=source["id"], limit=1)
        self.assertEqual(first["items"][0]["title"], "Collection")
        self.assertEqual(first["next_offset"], 1)
        second = self.success("browse", source_id=source["id"], offset=1, limit=1)
        self.assertEqual(second["items"][0]["kind"], "audio")
        resolved = self.success("resolve", source_id=source["id"], item_id=second["items"][0]["id"])
        self.assertEqual(resolved["url"], self.fixture.base + "/tunnel/media/song.flac")
        self.assertEqual(resolved["duration"], 200.5)
        self.assertNotIn("192.168", json.dumps(second))

    def test_upnp_unknown_totals_continue_until_empty_and_filter_page_scope(self):
        source = self.save("upnp", "/tunnel/device.xml", media_base_url=self.fixture.base + "/tunnel/")
        for total in ("0", None):
            with self.subTest(total=total):
                self.fixture.upnp_total = total
                empty_matches = self.success("search", source_id=source["id"], query="song", limit=1)
                self.assertEqual(empty_matches["items"], [])
                self.assertEqual(empty_matches["next_offset"], 1)
                self.assertEqual(empty_matches["search_scope"], "page")
                found = self.success("search", source_id=source["id"], query="song", offset=1, limit=1)
                self.assertEqual(found["items"][0]["title"], "Original song")
                self.assertEqual(found["next_offset"], 2)
                finished = self.success("browse", source_id=source["id"], offset=3, limit=1)
                self.assertIsNone(finished["next_offset"])

    def test_upnp_overfull_pages_preserve_offsets_and_filter_only_the_bounded_page(self):
        self.fixture.overfull_pages = True
        source = self.save("upnp", "/tunnel/device.xml", media_base_url=self.fixture.base + "/tunnel/")
        titles = []
        for offset in range(3):
            page = self.success("browse", source_id=source["id"], offset=offset, limit=1)
            self.assertEqual(len(page["items"]), 1)
            self.assertEqual(page["total"], 3)
            self.assertEqual(page["next_offset"], offset + 1 if offset < 2 else None)
            titles.append(page["items"][0]["title"])
        self.assertEqual(titles, ["Collection", "Original song", "Movie"])
        first = self.success("search", source_id=source["id"], query="song", limit=1)
        self.assertEqual(first["items"], [])
        self.assertEqual(first["search_scope"], "page")
        self.assertEqual(first["next_offset"], 1)
        second = self.success("search", source_id=source["id"], query="song", offset=1, limit=1)
        self.assertEqual(second["items"][0]["title"], "Original song")

    def test_upnp_same_origin_control_and_media_keep_tunnel_queries(self):
        self.fixture.upnp_same_origin = True
        source = self.save("upnp", "/tunnel/device.xml?access=tunnel%2Bkey&route=device")
        rows = self.success("browse", source_id=source["id"])["items"]
        audio = next(row for row in rows if row["kind"] == "audio")
        resolved = self.success("resolve", source_id=source["id"], item_id=audio["id"])
        self.assertEqual(urlsplit(resolved["url"]).query, "access=tunnel%2Bkey&route=device&id=1&sig=a%2Bb%20c")
        controls = [request for request in self.fixture.calls if request["method"] == "POST"]
        self.assertTrue(controls)
        self.assertTrue(all(request["query"] == {"access": ["tunnel+key"], "route": ["device"]} for request in controls))
        self.assertNotIn("tunnel", json.dumps(rows))
        client = Client(Store(self.config).snapshot()["sources"][0])
        foreign = "http://127.0.0.2:9000/media/song.flac?sig=foreign"
        self.assertEqual(client.rewrite_upnp(foreign), foreign)
        own_query = client.rewrite_upnp(self.fixture.base + "/media/song.flac?access=resource")
        self.assertEqual(parse_qs(urlsplit(own_query).query), {"route": ["device"], "access": ["resource"]})

    def test_upnp_override_preserves_signed_resource_queries(self):
        source = self.save("upnp", "/tunnel/device.xml?device=one&access=source-secret", media_base_url=self.fixture.base + "/tunnel/?access=tunnel%2Bkey")
        stored = Store(self.config).snapshot()["sources"][0]
        target = Client(stored).rewrite_upnp("http://192.168.50.20:8888/stream?id=123&sig=a%2Bb%20c")
        self.assertEqual(urlsplit(target).path, "/tunnel/stream")
        self.assertEqual(urlsplit(target).query, "device=one&access=tunnel%2Bkey&id=123&sig=a%2Bb%20c")
        foreign = Client({**stored, "media_base_url": "http://127.0.0.2:9000/tunnel/?override=allowed"})
        target = foreign.rewrite_upnp("http://192.168.50.20:8888/stream?id=123&sig=a%2Bb%20c")
        self.assertEqual(urlsplit(target).query, "override=allowed&id=123&sig=a%2Bb%20c")

    def test_upnp_playlist_children_keep_tunnel_queries(self):
        self.fixture.upnp_playlist = True
        source = self.save("upnp", "/tunnel/device.xml", media_base_url=self.fixture.base + "/tunnel/?access=tunnel-key")
        rows = self.success("browse", source_id=source["id"])["items"]
        playlist = next(row for row in rows if row["title"] == "Device playlist")
        self.assertEqual(playlist["kind"], "playlist")
        tracks = self.success("browse", source_id=source["id"], container=playlist["id"])["items"]
        self.assertEqual(tracks[0]["title"], "Tunneled song")
        result = self.success("resolve", source_id=source["id"], item_id=tracks[0]["id"])
        self.assertEqual(urlsplit(result["url"]).path, "/tunnel/media/song.flac")
        self.assertEqual(parse_qs(urlsplit(result["url"]).query)["access"], ["tunnel-key"])

    def test_http_m3u_stable_signed_items_and_cross_origin_header_isolation(self):
        source = self.save("http", "/lists/library.m3u", headers={"Authorization": "Bearer private", "CF-Access-Client-Secret": "tunnel-secret"})
        rows = self.success("browse", source_id=source["id"])["items"]
        self.assertEqual(len(rows), 3)
        self.assertNotEqual(rows[0]["id"], rows[1]["id"])
        self.assertNotIn("signature", json.dumps(rows))
        self.fixture.signature = "signature-two"
        resolved = self.success("resolve", source_id=source["id"], item_id=rows[0]["id"])
        self.assertIn("token=signature-two", resolved["url"])
        self.assertEqual(resolved["headers"]["Authorization"], "Bearer private")
        foreign = self.success("resolve", source_id=source["id"], item_id=rows[2]["id"])
        self.assertEqual(foreign["headers"], {})
        self.assertEqual(foreign["url"], "http://127.0.0.2:9000/music.mp3")

    def test_http_pls_hls_and_direct_sources(self):
        pls = self.save("http", "/lists/radio.pls")
        rows = self.success("browse", source_id=pls["id"])["items"]
        self.assertEqual([x["title"] for x in rows], ["Station", "Video"])
        self.assertEqual(rows[0]["duration"], 0)
        hls = self.save("http", "/lists/live.m3u8")
        row = self.success("browse", source_id=hls["id"])["items"][0]
        self.assertEqual(row["kind"], "video")
        self.assertEqual(self.success("resolve", source_id=hls["id"], item_id=row["id"])["url"], self.fixture.base + "/lists/live.m3u8")
        direct = self.save("http", "/direct/video.mp4")
        self.success("test", source_id=direct["id"])
        before = len(self.fixture.calls)
        row = self.success("browse", source_id=direct["id"])["items"][0]
        self.success("resolve", source_id=direct["id"], item_id=row["id"])
        self.assertEqual(len(self.fixture.calls), before)

    def test_http_nested_playlists_use_stable_child_ids(self):
        source = self.save("http", "/lists/nested.m3u", headers={"Authorization": "Bearer private"})
        nested = self.success("browse", source_id=source["id"])["items"][0]
        self.assertEqual(nested["kind"], "playlist")
        tracks = self.success("browse", source_id=source["id"], container=nested["id"])["items"]
        self.assertEqual([track["title"] for track in tracks], ["Station", "Video"])
        resolved = self.success("resolve", source_id=source["id"], item_id=tracks[0]["id"])
        self.assertEqual(resolved["url"], self.fixture.base + "/direct/song.mp3")
        self.assertEqual(resolved["headers"]["Authorization"], "Bearer private")

    def test_api_redirects_do_not_forward_secrets_to_other_origin(self):
        good = self.save("http", "/redirect", headers={"Authorization": "Bearer secret"})
        self.success("test", source_id=good["id"])
        bad = self.save("http", "/foreign-redirect", headers={"Authorization": "Bearer secret"})
        result = self.call("test", source_id=bad["id"])
        self.assertFalse(result["ok"])
        self.assertIn("redirected", result["error"])
        self.assertNotIn("Bearer secret", json.dumps(result))

    def test_xml_entity_documents_are_rejected(self):
        entity_document = '<!DOCTYPE root [<!ENTITY x SYSTEM "file:///etc/passwd">]><root>&x;</root>'
        for data in (entity_document.encode("utf-8"), entity_document.encode("utf-16"), b'<!ENTITY secret "x"><root/>'):
            with self.assertRaises(MediaError):
                parse_xml(data)

    def test_compact_ids_and_urls_preserve_prefixes(self):
        identity = item_id("song", "abc/日本語:?&=")
        self.assertEqual(parse_id(identity)["i"], "abc/日本語:?&=")
        self.assertNotIn("/", identity)
        self.assertEqual(append_url("https://music.example/tunnel/prefix/?access=key", "/rest/ping.view", {"x": "one two"}),
                         "https://music.example/tunnel/prefix/rest/ping.view?access=key&x=one+two")
        with self.assertRaises(MediaError):
            parse_id("invalid\nidentifier")
        self.assertEqual(http_url("https://música.example/Música/Café Song%23live.flac?key=a%2Bb c"),
                         "https://xn--msica-7ua.example/M%C3%BAsica/Caf%C3%A9%20Song%23live.flac?key=a%2Bb%20c")
        self.assertEqual(http_url("http://localhost/a%20b.flac"), "http://localhost/a%20b.flac")


if __name__ == "__main__":
    unittest.main()
