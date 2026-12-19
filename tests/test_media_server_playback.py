"""Exercise saved media servers through real mpv hooks and authenticated HTTP."""
import base64
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from urllib.parse import quote, urlsplit
from xml.sax.saxutils import escape

from test_jams import DRIVER as JAM_DRIVER, DECODED, api, make_cover, player, wait_until
from test_jams_web import assert_watch_pause_resume, relay_server, wait_for_watch_playback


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
        if path in self.server.redirects:
            if not self.authorized(headers):
                return
            self.send_response(302)
            self.send_header("Location", self.server.redirects[path])
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if path in self.server.public_paths:
            if "authorization" in headers or "x-tunnel-token" in headers:
                self.send_error(403, "Unexpected connection credentials")
                return
        elif path in (MEDIA_PATH, "/music.m4a") or path in self.server.hls_files:
            if not self.authorized(headers):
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
        server.redirects = {}
        server.public_paths = {"/public.mp4"}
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
local loads,ended,restarts=0,{},0
local proxy_started,proxy_exited=0,0
local request=X.media_server_request
X.media_server_request=function(data,callback)
    if data.action~='proxy' then return request(data,callback) end
    proxy_started=proxy_started+1
    return request(data,function(...)
        proxy_exited=proxy_exited+1
        callback(...)
    end)
end
mp.register_event('file-loaded',function() loads=loads+1 end)
mp.register_event('end-file',function(event) ended[#ended+1]=event end)
mp.register_event('playback-restart',function() restarts=restarts+1 end)
local function wait(seconds) coroutine.yield(seconds or .05) end
local function until_true(predicate,message,seconds)
    for i=1,math.ceil((seconds or 12)/.05) do
        if predicate() then return end
        wait(.05)
    end
    error(message or 'The player did not reach the expected state')
end
local function draw()
    c.hits={}
    if c.mode=='library' then X.draw_browser() else X.draw_media_servers() end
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
    assert(c.mode=='library' and X.browser.view=='servers','Closing server editor lost the source list')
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
    if fixture.jelly_audio then
        X.media_servers.sources={fixture.source}
        assert(mp.set_property('aid','no'))
        assert(X.media_server_play(fixture.source,fixture.item,false))
        expect_loaded(uri,0)
        assert(mp.get_property_number('aid'),'Server song opened with audio off')
        until_true(function() return (mp.get_property_number('time-pos') or 0)>2 end,'Song stalled after opening')
        assert(not mp.get_property_bool('pause'))
        mp.commandv('stop')
        until_true(function() return not X.media_server_active() end,'Jellyfin proxy did not close')
        assert(mp.get_property('options/aid')=='no','Changed audio preference for other files')
        return
    end
    if fixture.auto_dj then
        X.media_server_open(fixture.source)
        until_true(function() return not X.media_servers.loading end,'Online catalog did not load')
        assert(#X.media_servers.items==2 and #X.library.files==0)
        local first,second=X.media_servers.items[1],X.media_servers.items[2]
        assert(c.prefs.media_server_layout=='Cards')
        assert(c.layout(960,540))
        local controls=draw()
        assert(X.list_geometry.columns and controls['media-action-item-1'])
        controls['media-action-item-1'].fn(controls['media-action-item-1'].x,controls['media-action-item-1'].y)
        assert(X.dropdown and X.dropdown.items[1].label=='Add to Library')
        X.dropdown.items[1].fn()
        assert(c.read(c.path('~~/kairo-library.json')).server_media[uri],'Saved server item was not persisted')
        X.open_library()
        X.nav_to(X.nav_index('all'))
        local added
        for _,row in ipairs(X.library_rows()) do if row.path==uri then added=row end end
        assert(added and added.title==first.title and added.kind=='Music','Saved media missing from local Library views')
        X.media_server_open(fixture.source)
        until_true(function() return not X.media_servers.loading end,'Online catalog did not reopen')
        controls=draw()
        controls['media-action-list'].fn()
        assert(c.read(c.path('~~/kairo-preferences.json')).ui.media_server_layout=='List')
        controls=draw()
        assert(not X.list_geometry.columns and controls['media-row-queue-1'],'Original List view was not preserved')
        local expected=assert(X.media_server_uri(fixture.source,second))
        c.prefs.music_auto_dj='yes'
        assert(X.media_server_play(fixture.source,first,false))
        expect_loaded(uri,0)
        assert(mp.get_property_bool('options/cache-pause-initial'))
        assert(mp.get_property_number('options/cache-pause-wait')==4)
        mp.commandv('seek','22','absolute+exact')
        until_true(function() return mp.get_property_number('playlist-count')==2 end,'Auto DJ did not continue on the server')
        assert(mp.get_property_native('playlist')[2].filename==expected,'Auto DJ queued an unexpected source')
        mp.commandv('playlist-next','force')
        expect_loaded(expected,1)
        assert(mp.get_property('media-title')==second.title,'Auto DJ track did not decode with its saved title')
        mp.commandv('stop')
        until_true(function() return not X.media_server_active() end,'Auto DJ proxy did not close')
        return
    end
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
    if fixture.cancel_proxy then
        mp.commandv('loadfile',uri,'replace')
        until_true(function() return proxy_started==1 and c.read(fixture.cancel_proxy).pid~=nil end,
            'The proxy startup helper was not entered')
        local started=mp.get_time()
        mp.commandv('loadfile',fixture.local_file,'replace')
        until_true(function() return loads==1 and mp.get_property('path')==fixture.local_file end,
            'Replacing pending proxy startup blocked local playback',1)
        local elapsed=mp.get_time()-started
        until_true(function() return proxy_exited==1 end,'Cancelled proxy startup left its helper alive',1)
        assert(not X.media_server_active(),'Cancelled proxy startup retained an active source')
        assert(#(mp.get_property_native('file-local-options/http-header-fields') or {})==0,
            'Cancelled proxy startup installed server credentials')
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
    for _,row in ipairs(X.media_server_rows()) do
        local expected=row.item.kind=='video' and 'frame' or 'square'
        assert(X.card_shape(row)==expected,'Server media artwork uses the wrong proportions')
    end
    assert(X.media_server_library_add(fixture.source,{fixture.item}))
    assert(X.card_shape(X.file_row(uri))=='frame','Saved server video lost its landscape preview')
    X.media_server_library_remove(uri)
    local previous=loads
    assert(X.media_server_play(fixture.source,fixture.item,false))
    expect_loaded(uri,previous)
    assert(mp.get_property('media-title')=='Clip one','Resolved server title was not applied')
    assert(mp.get_property_number('video-params/w')==320,'Authenticated media did not decode')
    local active=assert(X.media_server_active(uri),'Active server source missing')
    local proxy_url=mp.get_property('stream-open-filename')
    assert(active.proxy_job and proxy_url:match('^http://127%.0%.0%.1:%d+/[%w_-]+/root$')
        and proxy_url~=fixture.media_url,'Authenticated playback did not use its private local proxy')
    assert(#(mp.get_property_native('file-local-options/http-header-fields') or {})==0,
        'Saved server credentials reached the player HTTP client')
    local refreshed
    X.media_server_resolve(uri,function(value) refreshed=value end)
    assert(refreshed and refreshed.url==proxy_url and next(refreshed.headers)==nil,
        'Refreshing an active source exposed its upstream URL or credentials')
    assert(X.media_server_metadata(uri).title=='Clip one','Metadata cache lost resolved title')
    assert(mp.get_property_native('playlist')[1].filename==uri,'Resolved address replaced stable queue ID')
    mp.set_property_bool('pause',true)
    local seek_restarts=restarts
    mp.commandv('seek','17','absolute+exact')
    -- time-pos can report a target before the range request is issued.
    -- HLS waits for decoder restart after unpausing below.
    until_true(function()
        return mp.get_property_number('time-pos',0)>=16.9 and (fixture.wait_for_public_segments
            or restarts>seek_restarts and not mp.get_property_bool('seeking',false))
    end,'Authenticated stream could not seek')
    if fixture.wait_for_public_segments then
        -- time-pos can report the requested seek before its segment is read.
        -- Keep this source playing until the decoder and HTTP observations agree.
        mp.set_property_bool('pause',false)
        until_true(function()
            return restarts>seek_restarts and not mp.get_property_bool('seeking',false)
                and mp.get_property_number('time-pos',0)>=16.9
        end,'Authenticated HLS seek did not finish')
        local resumed=mp.get_property_number('time-pos',0)
        until_true(function()
            if mp.get_property_bool('pause',true) or mp.get_property_bool('seeking',false)
                or mp.get_property_number('time-pos',0)<=resumed+.5 then return false end
            local marker=io.open(c.path('~~/public-segments-ready'),'rb')
            if not marker then return false end
            marker:close();return true
        end,'Authenticated HLS did not advance after fetching two public segments')
        assert(mp.get_property('path')==uri and mp.get_property_number('video-params/w')==320,
            'Authenticated HLS playback changed while checking public segments')
        mp.set_property_bool('pause',true)
    end
    if fixture.external_audio then
        local routed,route_error
        X.media_server_proxy_input(uri,fixture.external_audio,function(value,err) routed=value;route_error=err end)
        until_true(function() return routed or route_error end,'External audio registration did not finish')
        assert(routed,route_error)
        assert(routed.url~=fixture.external_audio and next(routed.headers)==nil,'External audio registration exposed upstream credentials')
        mp.commandv('audio-add',routed.url,'select')
        until_true(function()
            for _,track in ipairs(mp.get_property_native('track-list') or {}) do
                if track.type=='audio' and track.external and track.selected then return true end
            end
        end,'The protected external audio track did not load')
        assert(not X.watch_source_get(uri),'An unregistered external encoder input became ready synchronously')
        local source,source_error
        X.watch_source_refresh(uri,function(value,err) source=value;source_error=err end)
        until_true(function() return source or source_error end,'External encoder audio did not resolve')
        assert(source,source_error)
        assert(source.audio and source.audio.url:match('^http://127%.0%.0%.1:')
            and not source.audio.headers:lower():find('authorization',1,true)
            and not source.audio.headers:lower():find('x%-tunnel%-token') and source.audio.cookies=='',
            'External audio encoder input contained saved credentials')
        local decoded,decode_error
        mp.command_native_async({name='subprocess',args={fixture.ffmpeg,'-nostdin','-v','error',
            '-protocol_whitelist','http,https,tcp,tls,crypto,httpproxy','-i',source.audio.url,'-t','0.1','-vn','-sn','-f','null','-'},
            playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,result)
                decoded=ok and result and result.status==0
                decode_error=not decoded and ('The external encoder audio did not decode: '..tostring(result and result.stderr)) or nil
            end)
        until_true(function() return decoded or decode_error end,'The external encoder audio stalled')
        assert(decoded,decode_error)
    end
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
    until_true(function() return proxy_exited==proxy_started end,'Leaving server playback kept its proxy helper alive',2)
    c.write(c.path('~~/proxy-idle.json'),{proxy_url=proxy_url})
    until_true(function()
        local file=io.open(c.path('~~/proxy-closed.json'),'rb')
        if not file then return false end
        file:close();return true
    end,'The playback proxy did not stop while the player stayed open',2)
    c.update_current();c.save_history()
    c.write(c.path('~~/media-result.json'),{uri=uri,extra_uri=extra_uri,loads=loads,seek=true,ui=true,proxy_url=proxy_url})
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


@unittest.skipUnless(MPV, "mpv required")
class MediaHelperTransport(unittest.TestCase):
    def test_repeated_helper_requests_preserve_unicode_and_private_transport(self):
        driver = r"""
utils=require('mp.utils')
X={}
function path(value) return mp.command_native({'expand-path',value}) end
function read(file)
    local handle=io.open(file,'rb')
    if not handle then return {} end
    local raw=handle:read('*a');handle:close()
    return utils.parse_json(raw) or {}
end
dofile(os.getenv('KAIRO_ROOT')..'/kairo-modules/system/media/servers.lua')
local sizes={0,32,256,4096,8192,16384}
local index,source_id=0,nil
local name='音楽 · música'
local function step()
    index=index+1
    if index>#sizes*2 then
        local file=assert(io.open(path('~~/transport-result.json'),'wb'))
        local payload=assert(utils.format_json({requests=index-1}))
        assert(file:write(payload));assert(file:close())
        mp.commandv('quit','0');return
    end
    local save=index%2==1
    local request={action=save and 'save' or 'list',
        padding='日本語 '..string.rep('x',sizes[math.ceil(index/2)])}
    if save then
        request.source={id=source_id,name=name,type='http',url='http://127.0.0.1:65534/song.mp3',
            username='fixture-user',password='fixture-private-音楽-"-\\'}
    end
    X.media_server_request(request,function(data,err)
        local ok,message=pcall(function()
            assert(data,err)
            local source=save and data.source or data.sources and data.sources[1]
            assert(source and source.name==name,'Helper transport changed Unicode source metadata')
            assert(source.has_password and source.password==nil,'Helper response exposed a stored password')
            source_id=source.id
        end)
        if not ok then mp.msg.error(message);mp.commandv('quit','1');return end
        mp.add_timeout(0,step)
    end)
end
mp.add_timeout(0,step)
"""
        with tempfile.TemporaryDirectory(prefix="kairo-helper-transport-") as tmp:
            config = Path(tmp)
            helper = os.getenv("KAIRO_MEDIA_TEST_HELPER")
            argv = [helper] if helper else [sys.executable, str(ROOT / "tools/kairo_jams_peer.py")]
            (config / "kairo-runtime.json").write_text(json.dumps({"media_helper": argv}), encoding="utf-8")
            script = config / "transport-driver.lua"
            script.write_text(driver, encoding="utf-8")
            env = dict(os.environ, KAIRO_ROOT=str(ROOT))
            if os.name == "nt":
                env["KAIRO_MEDIA_REQUEST"] = "stale-parent-request"
            result = subprocess.run(
                [MPV, "--config-dir=" + str(config), "--load-scripts=no", "--no-osc", "--idle=yes",
                 "--force-window=no", "--vo=null", "--ao=null", "--script=" + str(script)],
                env=env, capture_output=True, timeout=45)
            output = (result.stdout + result.stderr).decode(errors="replace")
            self.assertEqual(result.returncode, 0, output)
            self.assertNotIn("fixture-private-", output)
            self.assertEqual(json.loads((config / "transport-result.json").read_text()), {"requests": 12})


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
            # Short playback probes need an immediate entry to check the saved URI for credentials.
            "language": "English only", "history": "yes", "history_delay": 0, "auto_update_check": "no", "sounds": "no",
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

    def run_player(self, config, public_segments_ready=None):
        with tempfile.TemporaryFile() as output:
            with subprocess.Popen(
                [MPV, "--config-dir=" + str(config), "--load-scripts=no", "--no-osc", "--idle=yes",
                 "--force-window=no", "--vo=null", "--ao=null", "--keep-open=yes", "--cache=no",
                 "--demuxer-readahead-secs=0", "--stream-buffer-size=4096", "--demuxer-max-bytes=64KiB",
                 "--script=" + str(config / "media-driver.lua")],
                env=dict(os.environ, KAIRO_ROOT=str(ROOT)), stdout=output, stderr=subprocess.STDOUT) as process:
                marker, acknowledgment = config / "proxy-idle.json", config / "proxy-closed.json"
                deadline = time.monotonic() + 55
                try:
                    while process.poll() is None:
                        if public_segments_ready is not None and public_segments_ready():
                            (config / "public-segments-ready").write_text("ready", encoding="utf-8")
                            public_segments_ready = None
                        if marker.exists() and not acknowledgment.exists():
                            try:
                                state = json.loads(marker.read_text())
                            except json.JSONDecodeError:
                                state = None
                            if state:
                                self.assert_proxy_closed(state["proxy_url"])
                                self.assertIsNone(process.poll(), "Player exited before idle proxy cleanup was verified")
                                acknowledgment.write_text("{}", encoding="utf-8")
                        if time.monotonic() >= deadline:
                            self.fail("Media playback regression timed out")
                        time.sleep(.02)
                finally:
                    if process.poll() is None:
                        process.kill()
                    process.wait(timeout=5)
                output.seek(0)
                self.assertEqual(process.returncode, 0, output.read().decode(errors="replace"))
        self.assertEqual(list((config / "kairo-cache").glob("media-proxy-*")), [], "Temporary playback state was not removed")
        state_path = config / "media-result.json"
        state = json.loads(state_path.read_text()) if state_path.exists() else {}
        if state.get("proxy_url"):
            self.assertTrue((config / "proxy-closed.json").exists(), "Idle proxy cleanup was not checked before player exit")
            self.assert_proxy_closed(state["proxy_url"])

    def assert_proxy_closed(self, url):
        proxy = urlsplit(url)
        def closed():
            try:
                with socket.create_connection((proxy.hostname, proxy.port), timeout=.05):
                    return False
            except OSError:
                return True
        wait_until(closed, "the idle playback proxy to stop listening", timeout=1)

    def test_jellyfin_audio_recovers_disabled_track_and_interrupted_stream(self):
        from test_media_servers import Fixture
        jelly = Fixture()
        self.addCleanup(jelly.close)
        route = jelly.route
        transfers = []
        with tempfile.TemporaryDirectory(prefix="kairo-jelly-") as tmp, media_server(self.video) as (_, base):
            config = Path(tmp)
            fixture = self.prepare(config, base)
            song = config / "track.flac"
            subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "anoisesrc=d=8",
                            "-f", "lavfi", "-i", "color=s=64x64:d=0.04", "-c:v", "png",
                            "-disposition:v", "attached_pic", "-c:a", "flac", str(song)], check=True, timeout=15)
            media = song.read_bytes()
            self.assertGreater(len(media), 131072)
            def serve(handler, request):
                if request["path"] != "/jelly/Audio/track0/stream":
                    return route(handler, request)
                if jelly.token not in request["headers"].get("Authorization", ""):
                    return handler.reply({}, 401)
                transfers.append(request)
                if len(transfers) == 1:
                    return handler.reply({}, 503)
                start = int(request["headers"].get("Range", "bytes=0-")[6:].split("-")[0])
                handler.send_response(206)
                handler.send_header("Content-Type", "audio/flac")
                handler.send_header("Last-Modified", "Sat, 25 Jul 2026 17:07:54 GMT")
                handler.send_header("Content-Length", str(len(media)-start))
                handler.send_header("Content-Range", f"bytes {start}-{len(media)-1}/{len(media)}")
                handler.send_header("Connection", "close")
                handler.end_headers()
                handler.wfile.write(media[start:start+131072] if len(transfers)==2 else media[start:])
            jelly.route = serve
            source = self.request(config, "save", source={"name": "Music", "type": "jellyfin",
                "url": jelly.base + "/jelly/", "username": "listener", "password": "secret"})["source"]
            item = self.request(config, "search", source_id=source["id"], query="Track")["items"][0]
            fixture.update(source=source, item=item, jelly_audio=True)
            (config / "media-fixture.json").write_text(json.dumps(fixture), encoding="utf-8")
            self.run_player(config)
            self.assertEqual(sum(r["path"].endswith("/PlaybackInfo") for r in jelly.calls), 1)
            self.assertTrue(any(r["headers"].get("If-Range") for r in transfers))

    def test_auto_dj_continues_in_an_authenticated_online_library(self):
        with tempfile.TemporaryDirectory(prefix="kairo-media-dj-") as tmp, media_server(self.video, self.audio) as (server, base):
            config = Path(tmp)
            fixture = self.prepare(config, base, audio=True)
            server.hls_files["/music.m3u"] = b"#EXTM3U\n#EXTINF:35,First song\n/music.m4a\n#EXTINF:35,Next song\n/second.m4a\n"
            server.hls_files["/second.m4a"] = self.audio.read_bytes()
            source = self.request(config, "save", source={"name": "Online music", "type": "http",
                "url": base + "/music.m3u", "username": USERNAME, "password": PASSWORD,
                "headers": {"X-Tunnel-Token": TUNNEL_TOKEN}})["source"]
            items = self.request(config, "browse", source_id=source["id"])["items"]
            self.assertEqual([item["kind"] for item in items], ["audio", "audio"])
            fixture.update(source=source, item=items[0], auto_dj=True)
            (config / "media-fixture.json").write_text(json.dumps(fixture), encoding="utf-8")
            self.run_player(config)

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
            for private in (PASSWORD, TUNNEL_TOKEN, AUTHORIZATION, fixture["media_url"], base + DAV_PATH, result["proxy_url"]):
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

    def test_replacing_pending_proxy_startup_stops_helper_promptly(self):
        with tempfile.TemporaryDirectory(prefix="kairo-media-proxy-cancel-") as tmp, media_server(self.video) as (server, base):
            config = Path(tmp)
            fixture = self.prepare(config, base)
            marker = config / "proxy-started.json"
            wrapper = config / "slow-proxy-helper.py"
            wrapper.write_text(
                "import json, os, pathlib, subprocess, sys, time\n"
                "raw = os.environ.pop('KAIRO_MEDIA_REQUEST', '') or sys.stdin.read()\n"
                "request = json.loads(raw)\n"
                "if request['action'] == 'proxy':\n"
                f"    pathlib.Path({str(marker)!r}).write_text(json.dumps({{'pid': os.getpid()}}))\n"
                "    time.sleep(30)\n"
                "else:\n"
                f"    result = subprocess.run({self.helper()!r} + ['--media-request'], input=raw, text=True, capture_output=True)\n"
                "    sys.stdout.write(result.stdout)\n"
                "    sys.stderr.write(result.stderr)\n"
                "    sys.exit(result.returncode)\n", encoding="utf-8")
            runtime = config / "kairo-runtime.json"
            settings = json.loads(runtime.read_text())
            settings["media_helper"] = [sys.executable, str(wrapper)]
            runtime.write_text(json.dumps(settings), encoding="utf-8")
            fixture["cancel_proxy"] = str(marker)
            (config / "media-fixture.json").write_text(json.dumps(fixture), encoding="utf-8")
            self.run_player(config)
            result = json.loads((config / "media-result.json").read_text())
            self.assertLess(result["cancel_seconds"], 1)
            self.assertEqual(result["loads"], 1)
            self.assertFalse(any(row["method"] == "GET" for row in server.requests), server.requests)

    def test_authenticated_external_audio_uses_proxy_for_encoder_input(self):
        with tempfile.TemporaryDirectory(prefix="kairo-media-external-audio-") as tmp, media_server(self.video, self.audio) as (server, base):
            config = Path(tmp)
            fixture = self.prepare(config, base)
            fixture.update(external_audio=base + "/music.m4a", ffmpeg=FFMPEG)
            (config / "media-fixture.json").write_text(json.dumps(fixture), encoding="utf-8")
            self.run_player(config)
            audio = [row for row in server.requests if row["method"] == "GET" and row["path"] == "/music.m4a"]
            self.assertGreaterEqual(len(audio), 2, server.requests)
            self.assertTrue(all(row["headers"].get("authorization") == AUTHORIZATION
                                and row["headers"].get("x-tunnel-token") == TUNNEL_TOKEN for row in audio), audio)

    def test_cross_origin_redirect_keeps_saved_headers_at_configured_origin(self):
        with tempfile.TemporaryDirectory(prefix="kairo-media-redirect-") as tmp, media_server(self.video) as (foreign, foreign_base), media_server(self.video) as (server, base):
            server.redirects[MEDIA_PATH] = foreign_base + "/public.mp4"
            config = Path(tmp)
            self.prepare(config, base)
            self.run_player(config)
            private = [row for row in server.requests if urlsplit(row["path"]).path == MEDIA_PATH]
            self.assertTrue(private, server.requests)
            self.assertTrue(all(row["headers"].get("authorization") == AUTHORIZATION
                                and row["headers"].get("x-tunnel-token") == TUNNEL_TOKEN for row in private), private)
            public = [row for row in foreign.requests if row["path"] == "/public.mp4"]
            self.assertTrue(public, foreign.requests)
            self.assertTrue(all("authorization" not in row["headers"] and "x-tunnel-token" not in row["headers"] for row in public), public)
            self.assertTrue(any(re.match(r"bytes=[1-9]\d*-", row["headers"].get("range", "")) for row in public), public)

    def test_absolute_hls_segments_do_not_receive_saved_headers_at_other_origin(self):
        with tempfile.TemporaryDirectory(prefix="kairo-media-hls-origin-") as tmp, media_server(self.video, hls=self.hls) as (foreign, foreign_base), media_server(self.video, hls=self.hls) as (server, base):
            foreign.public_paths.update(foreign.hls_files)
            lines = server.hls_files[HLS_PATH].decode().splitlines()
            count = 0
            for index, line in enumerate(lines):
                if line and not line.startswith("#"):
                    if count % 2 == 0:
                        lines[index] = foreign_base + DAV_PATH + line
                    count += 1
            server.hls_files[HLS_PATH] = ("\n".join(lines) + "\n").encode()
            config = Path(tmp)
            fixture = self.prepare(config, base, hls=True)
            fixture["wait_for_public_segments"] = True
            (config / "media-fixture.json").write_text(json.dumps(fixture), encoding="utf-8")
            def public_segments_ready():
                return len({row["path"] for row in foreign.requests
                            if row["method"] == "GET" and row["path"].endswith(".ts")}) >= 2
            self.run_player(config, public_segments_ready=public_segments_ready)
            private = [row for row in server.requests if row["path"] in server.hls_files]
            self.assertTrue(any(row["path"] == HLS_PATH for row in private), private)
            self.assertTrue(all(row["headers"].get("authorization") == AUTHORIZATION
                                and row["headers"].get("x-tunnel-token") == TUNNEL_TOKEN for row in private), private)
            public = [row for row in foreign.requests if row["method"] == "GET" and row["path"].endswith(".ts")]
            self.assertGreaterEqual(len({row["path"] for row in public}), 2, public)
            self.assertTrue(all("authorization" not in row["headers"] and "x-tunnel-token" not in row["headers"] for row in public), public)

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
        driver = JAM_DRIVER
        if not watch:
            # Provide a generated server cover through the artwork API while
            # retaining the real authenticated audio proxy and Jam encoder.
            make_cover(root / "server-art.png")
            art = (root / "server-art.png").read_bytes().hex()
            driver = driver.replace("local X=c.X", """local X=c.X
c.prefs.thumbnails='yes'
local original=X.media_server_request
X.media_server_request=function(request,done)
    if request.action=='resolve' then
        return original(request,function(result,err)
            if result then result.cover='fixture_cover' end
            done(result,err)
        end)
    elseif request.action=='artwork' then
        assert(request.cover_id=='fixture_cover')
        mp.add_timeout(.01,function() done({cover='""" + art + """',extension='png'}) end)
        return
    end
    return original(request,done)
end""", 1)
        (root / "driver.lua").write_text(driver, encoding="utf-8")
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
                with player(guest, "guest", JAM_INVITE=(host / "invite").read_text(), JAM_WATCH_PROBE="1"):
                    wait_until((guest / "video-1-1").exists, "guest decoded authenticated server video", 25)
                    wait_until((guest / "audio-1").exists, "guest decoded server video audio", 15)
                    room = (guest / "guest-url").read_text()
                    state, _ = wait_for_watch_playback(guest, room, "authenticated server video is playing")
                    self.inspect_room(state, base, uri)
                    self.assertEqual(state["track"]["title"], "Clip one")
                    self.assertEqual(state["media_kind"], "video")
                    self.assertEqual((guest / "video-1-1").read_text(), "320x180")
                    self.assertTrue(state["track"]["can_seek"])
                    assert_watch_pause_resume(self, host, guest, room)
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
                    wait_until(lambda: api(room + "/state").get("has_cover"), "shared server cover", 15)
                    self.assertNotIn("fixture_cover", json.dumps(api(room + "/state")))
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
