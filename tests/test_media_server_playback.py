"""Exercise saved media servers through real mpv hooks and authenticated HTTP."""
import base64
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from urllib.parse import quote, urlsplit
from xml.sax.saxutils import escape

from test_jams import DRIVER as JAM_DRIVER, DECODED, api, make_cover, player, wait_until
from test_jams_web import relay_server


ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe") or shutil.which("mpv")
FFMPEG = shutil.which("ffmpeg")
USERNAME = "fixture-user"
PASSWORD = "fixture-password-7uZ"
TUNNEL_TOKEN = "fixture-tunnel-header-8sQ"
AUTHORIZATION = "Basic " + base64.b64encode((USERNAME + ":" + PASSWORD).encode()).decode()
DAV_PATH = "/tunnel/library/"
MEDIA_PATH = DAV_PATH + "Clip%20one.mp4"
HLS_PATH = DAV_PATH + "stream.m3u8"


class MediaHandler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def record(self):
        headers = {key.lower(): value for key, value in self.headers.items()}
        self.server.requests.append({"method": self.command, "path": self.path, "headers": headers})
        return headers

    def authorized(self, headers):
        if headers.get("authorization") != AUTHORIZATION or headers.get("x-tunnel-token") != TUNNEL_TOKEN:
            self.send_error(401)
            return False
        return True

    def do_PROPFIND(self):
        headers = self.record()
        self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if not self.authorized(headers):
            return
        if urlsplit(self.path).path != DAV_PATH or headers.get("depth") != "1":
            self.send_error(404)
            return
        body = (
            '<?xml version="1.0" encoding="utf-8"?><d:multistatus xmlns:d="DAV:">'
            '<d:response><d:href>' + DAV_PATH + '</d:href><d:propstat><d:prop>'
            '<d:displayname>Library</d:displayname><d:resourcetype><d:collection/></d:resourcetype>'
            '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
            '<d:response><d:href>' + escape(self.server.dav_media_path) + '</d:href><d:propstat><d:prop>'
            '<d:displayname>Clip one</d:displayname><d:resourcetype/>'
            '<d:getcontenttype>' + self.server.dav_media_type + '</d:getcontenttype><d:getcontentlength>'
            + str(len(self.server.media)) + '</d:getcontentlength></d:prop>'
            '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>'
        ).encode()
        self.send_response(207)
        self.send_header("Content-Type", "application/xml; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_HEAD(self):
        self.serve(False)

    def do_GET(self):
        self.serve(True)

    def serve(self, include_body):
        headers = self.record()
        path = urlsplit(self.path).path
        if path in (MEDIA_PATH, "/music.m4a") or path in self.server.hls_files:
            if not self.authorized(headers):
                return
        elif path == "/public.mp4":
            if "authorization" in headers or "x-tunnel-token" in headers:
                self.send_error(403, "Unexpected connection credentials")
                return
        else:
            self.send_error(404)
            return
        media = self.server.hls_files.get(path)
        if media is None:
            media = self.server.audio if path == "/music.m4a" else self.server.media
        start, end, status = 0, len(media) - 1, 200
        if "range" in headers:
            match = re.fullmatch(r"bytes=(\d+)-(\d*)", headers["range"])
            if not match:
                self.send_error(416)
                return
            start = int(match[1])
            if match[2]:
                end = min(end, int(match[2]))
            if start > end:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{len(media)}")
                self.end_headers()
                return
            status = 206
        self.send_response(status)
        content_type = "application/vnd.apple.mpegurl" if path.endswith(".m3u8") else "video/mp2t" if path.endswith(".ts") else "audio/mp4" if path == "/music.m4a" else "video/mp4"
        self.send_header("Content-Type", content_type)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(media)}")
        self.end_headers()
        if include_body:
            try:
                self.wfile.write(media[start:end + 1])
            except (BrokenPipeError, ConnectionResetError):
                pass


@contextmanager
def media_server(media, audio=None, hls=None):
    with ThreadingHTTPServer(("127.0.0.1", 0), MediaHandler) as server:
        server.daemon_threads = True
        server.media = media.read_bytes()
        server.audio = audio.read_bytes() if audio else b""
        server.hls_files = {DAV_PATH + item.name: item.read_bytes() for item in hls.iterdir()} if hls else {}
        server.dav_media_path = HLS_PATH if hls else MEDIA_PATH
        server.dav_media_type = "application/vnd.apple.mpegurl" if hls else "video/mp4"
        server.requests = []
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield server, f"http://127.0.0.1:{server.server_port}"
        finally:
            server.shutdown()
            thread.join()


DRIVER = r"""
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local X=c.X
local fixture=c.read(c.path('~~/media-fixture.json'))
local loads,ended=0,{}
mp.register_event('file-loaded',function() loads=loads+1 end)
mp.register_event('end-file',function(event) ended[#ended+1]=event end)
local function wait(seconds) coroutine.yield(seconds or .05) end
local function until_true(predicate,message,seconds)
    for i=1,math.ceil((seconds or 12)/.05) do
        if predicate() then return end
        wait(.05)
    end
    error(message or 'The player did not reach the expected state')
end
local function draw()
    c.hits={};X.draw_media_servers()
    local result={}
    for _,target in ipairs(c.hits) do
        assert(target.x>=0 and target.y>=0 and target.x+target.w<=c.W+.5
            and target.y+target.h<=c.H+.5,'Server control outside viewport: '..target.id)
        result[target.id]=target
    end
    return result
end
local function inspect_ui(source)
    for _,size in ipairs({{432,768},{640,360},{960,540}}) do
        assert(c.layout(size[1],size[2]))
        local controls=draw()
        assert(controls['media-row-1'],'Saved server row missing')
    end
    X.media_server_edit(source)
    for _,size in ipairs({{432,768},{640,360},{960,540}}) do
        assert(c.layout(size[1],size[2]))
        for tab=1,3 do
            local controls=draw()
            assert(controls['media-action-tab-'..tab],'Server editor tab missing').fn()
            controls=draw()
            local footer=assert(controls.soft1,'Editor footer missing').y
            for id,target in pairs(controls) do
                if id:match('^media%-action%-field%-') then
                    assert(target.y+target.h<=footer,'Server editor field overlaps footer: '..id)
                end
            end
            if tab==2 then
                assert(controls['media-action-field-password'],'Password field missing').fn()
                assert(X.inline_setting and X.inline_setting.secure,'Password editor is not masked')
                X.settings_search_finish()
            end
        end
    end
    c.back()
    assert(c.mode=='media-servers','Closing server editor lost the source list')
end
local function expect_loaded(path,previous)
    until_true(function() return loads>previous and X.media_loaded and mp.get_property('path')==path end,
        'Media did not load: '..path)
end
local function run()
    local uri=assert(X.media_server_uri(fixture.source,fixture.item))
    local source_id,item_id=X.media_server_parse(uri)
    assert(source_id==fixture.source.id and item_id==fixture.item.id,'Stable media URI did not round trip')
    assert(not uri:find(fixture.base,1,true),'Server address escaped into the portable media ID')
    if fixture.cancel_resolve then
        local deferred
        local resolve=X.media_server_resolve
        X.media_server_resolve=function(_,callback) deferred=callback end
        mp.commandv('loadfile',uri,'replace')
        until_true(function() return deferred~=nil end,'Server resolve hook was not entered')
        wait(.2)
        local started=mp.get_time()
        mp.commandv('loadfile',fixture.local_file,'replace')
        until_true(function() return loads==1 and mp.get_property('path')==fixture.local_file end,
            'Replacing a pending server resolve blocked local playback',1)
        local elapsed=mp.get_time()-started
        assert(elapsed<1,'Cancelling server resolve took longer than one second')
        local stream=mp.get_property('stream-open-filename')
        deferred({url=fixture.media_url,title='Late server result',header_fields={'Authorization: late-credential'}})
        wait(.2)
        assert(mp.get_property('path')==fixture.local_file and mp.get_property('stream-open-filename')==stream,
            'A late server callback replaced local playback')
        assert(mp.get_property('media-title')~='Late server result' and not X.media_server_active(),
            'A late server callback changed local metadata')
        assert(#(mp.get_property_native('file-local-options/http-header-fields') or {})==0,
            'A late server callback installed stale credentials')
        X.media_server_resolve=resolve
        c.write(c.path('~~/media-result.json'),{cancel_seconds=elapsed,loads=loads})
        return
    end
    X.media_servers_open()
    until_true(function() return not X.media_servers.loading end,'Saved servers did not load')
    assert(not X.media_servers.error,X.media_servers.error)
    if fixture.removed then
        assert(#X.media_servers.sources==0,'Removed connection remained in the source list')
        mp.commandv('loadfile',uri,'replace')
        until_true(function() return #ended>0 end,'Removed source left its on-load hook suspended')
        assert(not X.media_server_active(uri),'Removed source retained playback credentials')
        local previous=loads
        mp.commandv('loadfile',fixture.local_file,'replace')
        expect_loaded(fixture.local_file,previous)
        return
    end
    assert(#X.media_servers.sources==1,'Saved server missing')
    inspect_ui(X.media_servers.sources[1])
    X.media_server_open(X.media_servers.sources[1])
    until_true(function() return not X.media_servers.loading end,'Server folder did not load')
    assert(not X.media_servers.error,X.media_servers.error)
    assert(#X.media_servers.items==1 and X.media_servers.items[1].title=='Clip one','WebDAV items were not rendered')
    if fixture.container then
        assert(X.media_servers.items[1].kind=='playlist','Playlist was not exposed as a browseable container')
        X.media_server_enter(X.media_servers.items[1])
        until_true(function() return not X.media_servers.loading end,'Server playlist did not load')
        assert(not X.media_servers.error,X.media_servers.error)
        local found=false
        for _,item in ipairs(X.media_servers.items) do
            if item.id==fixture.item.id and item.kind=='video' then found=true end
        end
        assert(found,'Server playlist did not expose its source-scoped child')
    end
    assert(c.layout(960,540));assert(draw()['media-row-1'],'Browser item control missing')
    local previous=loads
    assert(X.media_server_play(fixture.source,fixture.item,false))
    expect_loaded(uri,previous)
    assert(mp.get_property('media-title')=='Clip one','Resolved server title was not applied')
    assert(mp.get_property_number('video-params/w')==320,'Authenticated media did not decode')
    assert(mp.get_property('stream-open-filename')==fixture.media_url,'Playback did not use resolved media URL')
    assert(X.media_server_active(uri),'Active server source missing')
    assert(X.media_server_metadata(uri).title=='Clip one','Metadata cache lost resolved title')
    assert(mp.get_property_native('playlist')[1].filename==uri,'Resolved address replaced stable queue ID')
    mp.set_property_bool('pause',true)
    mp.commandv('seek','17','absolute+exact')
    until_true(function() return mp.get_property_number('time-pos',0)>=16.9 end,'Authenticated stream could not seek')
    c.update_current();c.save_history()
    local extra_uri
    if fixture.extra_item then
        extra_uri=assert(X.media_server_uri(fixture.source,fixture.extra_item))
        assert(X.media_server_play(fixture.source,fixture.extra_item,true))
    end
    mp.commandv('loadfile',fixture.public_url,'append')
    mp.commandv('loadfile',fixture.local_file,'append')
    local input=X.text_input
    X.text_input=function(_,_,callback) callback('Server queue') end
    X.save_queue_as_playlist();X.text_input=input
    local playlists=c.read(c.path('~~/kairo-playlists.json'))
    assert(playlists[1] and playlists[1].items[1].path==uri,'Saved playlist lost stable server ID')
    assert(playlists[1].items[1].title=='Clip one','Saved playlist lost server title')
    local export=c.path('~~/server-queue.m3u8')
    local dialog=X.file_dialog
    X.file_dialog=function(_,_,_,callback) callback(export) end
    for _,row in ipairs(X.saved_playlist_rows()) do if row.title=='Playlist options' then row.fn();break end end
    for _,row in ipairs(X.saved_playlist_rows()) do if row.title=='Export playlist' then row.fn();break end end
    X.file_dialog=dialog
    if extra_uri then
        previous=loads
        mp.commandv('playlist-play-index','1')
        expect_loaded(extra_uri,previous)
        assert(mp.get_property('stream-open-filename')==fixture.extra_url,'Playlist child resolved to the wrong origin')
        assert(#(mp.get_property_native('file-local-options/http-header-fields') or {})==0,
            'Server credentials reached another playlist origin')
        c.update_current();c.save_history()
    end
    previous=loads
    mp.commandv('playlist-play-index',extra_uri and '2' or '1')
    expect_loaded(fixture.public_url,previous)
    local fields=mp.get_property_native('file-local-options/http-header-fields') or {}
    assert(#fields==0,'Server credentials remained on unrelated queued HTTP media')
    assert(not X.media_server_active(),'Unrelated HTTP media retained an active server source')
    previous=loads
    mp.commandv('playlist-play-index',extra_uri and '3' or '2')
    expect_loaded(fixture.local_file,previous)
    fields=mp.get_property_native('file-local-options/http-header-fields') or {}
    assert(#fields==0,'Server credentials remained on local media')
    c.update_current();c.save_history()
    c.write(c.path('~~/media-result.json'),{uri=uri,extra_uri=extra_uri,loads=loads,seek=true,ui=true})
end
local test=coroutine.create(run)
local function step()
    local ok,delay=coroutine.resume(test)
    if not ok then mp.msg.error(debug.traceback(test,delay));mp.commandv('quit','1')
    elseif coroutine.status(test)=='dead' then mp.commandv('quit','0')
    else mp.add_timeout(delay,step) end
end
mp.add_timeout(.2,step)
"""


@unittest.skipUnless(MPV and FFMPEG, "mpv and FFmpeg required")
class MediaServerPlayback(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temporary = tempfile.TemporaryDirectory(prefix="kairo-media-playback-")
        cls.fixture_root = Path(cls.temporary.name)
        cls.video = cls.fixture_root / "clip.mp4"
        subprocess.run(
            [FFMPEG, "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=24",
             "-f", "lavfi", "-i", "sine=frequency=440", "-t", "35", "-threads", "2",
             "-c:v", "libx264", "-preset", "ultrafast", "-crf", "18", "-g", "24",
             "-c:a", "aac", "-movflags", "+faststart", str(cls.video)],
            check=True, timeout=45, capture_output=True)
        cls.audio = cls.fixture_root / "song.m4a"
        subprocess.run([FFMPEG, "-nostdin", "-v", "error", "-i", str(cls.video), "-vn", "-c:a", "copy", str(cls.audio)],
                       check=True, timeout=15, capture_output=True)
        cls.hls = cls.fixture_root / "hls"
        cls.hls.mkdir()
        subprocess.run([FFMPEG, "-nostdin", "-v", "error", "-i", str(cls.video), "-t", "24", "-c", "copy",
                        "-f", "hls", "-hls_time", "2", "-hls_list_size", "0", "-hls_playlist_type", "vod",
                        "-hls_segment_filename", str(cls.hls / "part%03d.ts"), str(cls.hls / "stream.m3u8")],
                       check=True, timeout=15, capture_output=True)

    @classmethod
    def tearDownClass(cls):
        cls.temporary.cleanup()

    def helper(self):
        executable = os.getenv("KAIRO_MEDIA_TEST_HELPER")
        return [executable] if executable else [sys.executable, str(ROOT / "tools/kairo_jams_peer.py")]

    def request(self, config, action, **data):
        payload = {"config_dir": str(config), "action": action, **data}
        result = subprocess.run([*self.helper(), "--media-request"], input=json.dumps(payload),
                                capture_output=True, text=True, timeout=25)
        self.assertEqual(result.returncode, 0, result.stderr)
        response = json.loads(result.stdout)
        self.assertTrue(response.get("ok"), response)
        return response

    def prepare(self, config, base, removed=False, audio=False, hls=False, playlist=False):
        shutil.copytree(ROOT / "kairo-modules", config / "kairo-modules")
        (config / "kairo-runtime.json").write_text(json.dumps({"media_helper": self.helper(), "mpv": MPV, "ffmpeg": FFMPEG}), encoding="utf-8")
        (config / "kairo-preferences.json").write_text(json.dumps({"ui": {
            "language": "English only", "history": "yes", "auto_update_check": "no", "sounds": "no",
            "thumbnails": "no", "timeline_preview": "no", "lrclib_enabled": "no",
            "discord_enabled": "no", "lastfm_enabled": "no", "pause_video_in_menus": "no",
            "music_mode": "no", "restore_playback": "no"
        }, "options": {}}), encoding="utf-8")
        source = self.request(config, "save", source={"name": "Server song" if audio else "Tunnel library", "type": "http" if audio else "webdav",
            "url": base + ("/music.m4a" if audio else DAV_PATH), "username": USERNAME, "password": PASSWORD,
            "headers": {"X-Tunnel-Token": TUNNEL_TOKEN}})["source"]
        items = self.request(config, "browse", source_id=source["id"])["items"]
        self.assertEqual(len(items), 1)
        self.assertEqual(items[0]["kind"], "audio" if audio else "playlist" if hls or playlist else "video")
        container = items[0] if hls or playlist else None
        if container:
            items = self.request(config, "browse", source_id=source["id"], container=container["id"])["items"]
            self.assertEqual(len(items), 2 if playlist else 1)
            self.assertEqual(items[0]["kind"], "video")
            if hls:
                self.assertEqual(items[0]["id"], container["id"], "HLS identity changed when browsing its container")
        fixture = {"source": source, "item": items[0], "base": base, "media_url": base + ("/music.m4a" if audio else HLS_PATH if hls else MEDIA_PATH),
                   "public_url": base + "/public.mp4", "local_file": str(self.video), "removed": removed}
        if container:
            fixture["container"] = container
        if playlist:
            fixture["extra_item"] = items[1]
        (config / "media-fixture.json").write_text(json.dumps(fixture), encoding="utf-8")
        (config / "media-driver.lua").write_text(DRIVER, encoding="utf-8")
        if removed:
            self.request(config, "delete", source_id=source["id"])
        return fixture

    def run_player(self, config):
        result = subprocess.run(
            [MPV, "--config-dir=" + str(config), "--load-scripts=no", "--no-osc", "--idle=yes",
             "--force-window=no", "--vo=null", "--ao=null", "--keep-open=yes", "--cache=no",
             "--demuxer-readahead-secs=0", "--stream-buffer-size=4096", "--demuxer-max-bytes=64KiB",
             "--script=" + str(config / "media-driver.lua")],
            env=dict(os.environ, KAIRO_ROOT=str(ROOT)), capture_output=True, timeout=55)
        self.assertEqual(result.returncode, 0, (result.stdout + result.stderr).decode(errors="replace"))

    def test_authenticated_playback_seek_mixed_queue_and_portable_history(self):
        with tempfile.TemporaryDirectory(prefix="kairo-media-profile-") as tmp, media_server(self.video) as (server, base):
            config = Path(tmp)
            fixture = self.prepare(config, base)
            self.run_player(config)
            result = json.loads((config / "media-result.json").read_text())
            self.assertEqual(result["loads"], 3)
            self.assertTrue(result["seek"])
            history = json.loads((config / "kairo-history.json").read_text())
            self.assertTrue(any(entry.get("path") == result["uri"] for entry in history), history)
            playlists = json.loads((config / "kairo-playlists.json").read_text())
            self.assertEqual(playlists[0]["items"][0]["path"], result["uri"])
            export = (config / "server-queue.m3u8").read_text()
            self.assertIn(result["uri"], export)
            persisted = json.dumps(history) + json.dumps(playlists) + export
            for private in (PASSWORD, TUNNEL_TOKEN, AUTHORIZATION, fixture["media_url"], base + DAV_PATH):
                self.assertNotIn(private, persisted)
            playback = [row for row in server.requests if row["method"] == "GET" and row["path"] == MEDIA_PATH]
            self.assertTrue(playback, server.requests)
            self.assertTrue(all(row["headers"].get("authorization") == AUTHORIZATION for row in playback))
            self.assertTrue(any(re.match(r"bytes=[1-9]\d*-", row["headers"].get("range", "")) for row in playback), playback)
            public = [row for row in server.requests if row["path"] == "/public.mp4"]
            self.assertTrue(public, server.requests)
            self.assertTrue(all("authorization" not in row["headers"] and "x-tunnel-token" not in row["headers"] for row in public))

    def test_removed_source_finishes_load_and_allows_local_playback(self):
        with tempfile.TemporaryDirectory(prefix="kairo-media-removed-") as tmp, media_server(self.video) as (server, base):
            config = Path(tmp)
            self.prepare(config, base, removed=True)
            self.run_player(config)
            self.assertFalse(any(row["method"] == "GET" for row in server.requests), server.requests)

    def test_replacing_pending_server_resolve_ignores_late_callback(self):
        with tempfile.TemporaryDirectory(prefix="kairo-media-cancel-") as tmp, media_server(self.video) as (server, base):
            config = Path(tmp)
            fixture = self.prepare(config, base)
            fixture["cancel_resolve"] = True
            (config / "media-fixture.json").write_text(json.dumps(fixture), encoding="utf-8")
            self.run_player(config)
            result = json.loads((config / "media-result.json").read_text())
            self.assertLess(result["cancel_seconds"], 1)
            self.assertEqual(result["loads"], 1)
            self.assertFalse(any(row["method"] == "GET" for row in server.requests), server.requests)

    def test_authenticated_hls_keeps_headers_on_segments_and_stable_playlist_id(self):
        with tempfile.TemporaryDirectory(prefix="kairo-media-hls-") as tmp, media_server(self.video, hls=self.hls) as (server, base):
            config = Path(tmp)
            self.prepare(config, base, hls=True)
            self.run_player(config)
            result = json.loads((config / "media-result.json").read_text())
            self.assertEqual(result["loads"], 3)
            playback = [row for row in server.requests if row["method"] == "GET" and row["path"] in server.hls_files]
            self.assertTrue(any(row["path"] == HLS_PATH for row in playback), playback)
            self.assertGreaterEqual(len({row["path"] for row in playback if row["path"].endswith(".ts")}), 2)
            self.assertTrue(all(row["headers"].get("authorization") == AUTHORIZATION
                                and row["headers"].get("x-tunnel-token") == TUNNEL_TOKEN for row in playback), playback)
            playlists = json.loads((config / "kairo-playlists.json").read_text())
            self.assertEqual(playlists[0]["items"][0]["path"], result["uri"])

    def test_webdav_m3u_children_keep_authentication_private_and_scoped(self):
        with tempfile.TemporaryDirectory(prefix="kairo-media-playlist-") as tmp, media_server(self.video) as (public_server, public_base):
            root = Path(tmp)
            playlist = root / "playlist"
            playlist.mkdir()
            signature = "fixture-private-playlist-query"
            (playlist / "stream.m3u8").write_text(
                "#EXTM3U\n#EXTINF:35,Clip one\nClip%20one.mp4?ticket=" + signature
                + "\n#EXTINF:35,Public clip\n" + public_base + "/public.mp4\n", encoding="utf-8")
            config = root / "config"
            config.mkdir()
            with media_server(self.video, hls=playlist) as (server, base):
                fixture = self.prepare(config, base, playlist=True)
                fixture["media_url"] += "?ticket=" + signature
                fixture["extra_url"] = public_base + "/public.mp4"
                (config / "media-fixture.json").write_text(json.dumps(fixture), encoding="utf-8")
                self.run_player(config)
                result = json.loads((config / "media-result.json").read_text())
                self.assertEqual(result["loads"], 4)
                self.assertTrue(result["extra_uri"].startswith("kairo-media://"))
                history = json.loads((config / "kairo-history.json").read_text())
                self.assertTrue(any(item.get("path") == result["uri"] for item in history), history)
                playlists = json.loads((config / "kairo-playlists.json").read_text())
                self.assertEqual([item["path"] for item in playlists[0]["items"][:2]],
                                 [result["uri"], result["extra_uri"]])
                export = (config / "server-queue.m3u8").read_text()
                self.assertIn(result["uri"], export)
                self.assertIn(result["extra_uri"], export)
                persisted = json.dumps(history) + json.dumps(playlists) + export
                for private in (PASSWORD, TUNNEL_TOKEN, AUTHORIZATION, signature, base + DAV_PATH, public_base):
                    self.assertNotIn(private, persisted)
                authenticated = [row for row in server.requests if row["method"] == "GET"
                                 and urlsplit(row["path"]).path in (MEDIA_PATH, HLS_PATH)]
                self.assertTrue(any(urlsplit(row["path"]).path == MEDIA_PATH for row in authenticated), authenticated)
                self.assertTrue(all(row["headers"].get("authorization") == AUTHORIZATION
                                    and row["headers"].get("x-tunnel-token") == TUNNEL_TOKEN for row in authenticated))
            public = [row for row in public_server.requests if row["method"] == "GET" and row["path"] == "/public.mp4"]
            self.assertTrue(public, public_server.requests)
            self.assertTrue(all("authorization" not in row["headers"] and "x-tunnel-token" not in row["headers"] for row in public))

    @contextmanager
    def sharing_host(self, root, base, relay, watch):
        root.mkdir(parents=True)
        config = root / "config"
        config.mkdir()
        fixture = self.prepare(config, base, audio=not watch)
        shutil.copytree(ROOT / "scripts", config / "scripts")
        (root / "driver.lua").write_text(JAM_DRIVER, encoding="utf-8")
        (root / "decoded.lua").write_text(DECODED, encoding="utf-8")
        make_cover(root / "cover.png")
        spool = root / "spool"
        spool.mkdir()
        uri = "kairo-media://" + quote(fixture["source"]["id"], safe="") + "/" + quote(fixture["item"]["id"], safe="")
        process = subprocess.Popen(
            [MPV, "--config-dir=" + str(config), "--load-scripts=no", "--ao=null", "--vo=null",
             "--idle=yes", "--force-window=no", "--loop-file=inf", "--script=" + str(root / "driver.lua"),
             "--log-file=" + str(root / "player.log"), uri],
            env=dict(os.environ, JAM_FIXTURE=root.as_posix(), JAM_ROLE="host", JAM_WATCH="1" if watch else "0",
                     JAM_RELAY=relay, TEMP=str(spool), TMPDIR=str(spool)),
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            yield fixture, uri
        except Exception:
            if (root / "player.log").exists():
                print("\nServer host log:\n" + "\n".join((root / "player.log").read_text(errors="replace").splitlines()[-100:]), file=sys.stderr)
            raise
        finally:
            (root / "exit").touch()
            try:
                process.wait(7)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(3)

    def inspect_room(self, state, base, uri):
        serialized = json.dumps(state)
        for private in (base, PASSWORD, TUNNEL_TOKEN, AUTHORIZATION, "X-Tunnel-Token", uri):
            self.assertNotIn(private, serialized)
        self.assertEqual(state["status"], "playing")
        self.assertTrue(state["queue"])

    @unittest.skipUnless(shutil.which("curl"), "curl required for room transport")
    def test_saved_webdav_video_shares_authenticated_media_without_exposing_source(self):
        with tempfile.TemporaryDirectory(prefix="kairo-server-watch-") as tmp, media_server(self.video) as (server, base), relay_server() as (_, relay):
            host, guest = Path(tmp) / "host", Path(tmp) / "guest"
            with self.sharing_host(host, base, relay, True) as (_, uri):
                wait_until((host / "invite").exists, "server video shared by host", 25)
                with player(guest, "guest", JAM_INVITE=(host / "invite").read_text()):
                    wait_until((guest / "video-1-1").exists, "guest decoded authenticated server video", 25)
                    wait_until((guest / "audio-1").exists, "guest decoded server video audio", 15)
                    room = (guest / "guest-url").read_text()
                    state = api(room + "/state")
                    self.inspect_room(state, base, uri)
                    self.assertEqual(state["track"]["title"], "Clip one")
                    self.assertEqual(state["media_kind"], "video")
                    self.assertEqual((guest / "video-1-1").read_text(), "320x180")
                    self.assertTrue(state["track"]["can_seek"])
                    (host / "interactive").touch()
                    wait_until(lambda: api(room + "/state")["interactive"], "server video guest controls enabled")
                    (guest / "control-pause").touch()
                    wait_until(lambda: api(room + "/state")["status"] == "paused", "guest paused server playback")
                    (guest / "control-play").touch()
                    wait_until((guest / "video-1-2").exists, "server video resumed in original guest window", 25)
                    self.assertFalse((guest / "listener-2.log").exists())
            requests = [row for row in server.requests if row["method"] == "GET" and row["path"] == MEDIA_PATH]
            self.assertGreaterEqual(len(requests), 2)
            self.assertTrue(all(row["headers"].get("authorization") == AUTHORIZATION for row in requests))

    @unittest.skipUnless(shutil.which("curl"), "curl required for room transport")
    def test_saved_authenticated_audio_plays_in_music_jams(self):
        with tempfile.TemporaryDirectory(prefix="kairo-server-jams-") as tmp, media_server(self.video, self.audio) as (server, base), relay_server() as (_, relay):
            host, guest = Path(tmp) / "host", Path(tmp) / "guest"
            with self.sharing_host(host, base, relay, False) as (_, uri):
                wait_until((host / "invite").exists, "server music shared by host", 25)
                with player(guest, "guest", JAM_INVITE=(host / "invite").read_text()):
                    wait_until((guest / "decoded-1").exists, "guest decoded authenticated server music", 25)
                    room = (guest / "guest-url").read_text()
                    state = api(room + "/state")
                    self.inspect_room(state, base, uri)
                    self.assertEqual(state["track"]["title"], "Server song")
                    self.assertEqual(state.get("media_kind", "audio"), "audio")
                    self.assertFalse((guest / "video-1-1").exists())
                    (host / "pause").touch()
                    wait_until(lambda: api(room + "/state")["status"] == "paused", "server music paused")
                    (host / "resume").touch()
                    wait_until(lambda: api(room + "/state")["status"] == "playing", "server music resumed")
            requests = [row for row in server.requests if row["method"] == "GET" and row["path"] == "/music.m4a"]
            self.assertGreaterEqual(len(requests), 2)
            self.assertTrue(all(row["headers"].get("authorization") == AUTHORIZATION for row in requests))


if __name__ == "__main__":
    unittest.main()
