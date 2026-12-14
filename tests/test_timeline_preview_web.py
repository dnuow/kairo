"""Decode authenticated web hover frames through the shipped private proxy."""
import errno
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile
import time
import unittest
from urllib.error import HTTPError
from urllib.parse import urlsplit
from urllib.request import urlopen

from runner_timeout import RunnerTimeout, retry_windows_timeout
from test_jams_web import FFMPEG, MPV, make_video, media_server

ROOT = Path(__file__).resolve().parents[1]

DRIVER = r"""
local mp=require 'mp'
local utils=require 'mp.utils'
local function path(value) return mp.command_native({'expand-path',value}) end
local function read(file)
    local f=io.open(file,'rb');if not f then return {} end
    local raw=f:read('*a');f:close();return utils.parse_json(raw) or {}
end
local env=setmetatable({mp=mp,utils=utils,path=path,read=read,
    X={thumbs={},media_loaded=false,audio_only=false},
    prefs={timeline_preview='yes',thumbnails='yes',timeline_interval=5},
    gp=function(k,d) return mp.get_property(k,d) end,
    gb=function(k,d) return mp.get_property_bool(k,d) end,
    gn=function(k,d) return mp.get_property_number(k,d) end,
    absolute=function(v) return v end,clamp=function(v,a,b) return math.max(a,math.min(b,v)) end}, {__index=_G})
local function load(name)
    local file=os.getenv('KAIRO_PREVIEW_ROOT')..'/kairo-modules/system/'..name..'.lua'
    local chunk
    if setfenv then chunk=assert(loadfile(file));setfenv(chunk,env)
    else chunk=assert(loadfile(file,'t',env)) end
    chunk()
end
load('media/servers');load('media/watch_source');load('media/preview')
local X=env.X
local source=os.getenv('KAIRO_PREVIEW_URL')
local helper_count,decoder_count=0,0
local native=mp.command_native_async
mp.command_native_async=function(spec,callback)
    local args=spec.args or {}
    for _,value in ipairs(args) do
        assert(not value:find('preview-private',1,true),'A private header leaked into command arguments')
    end
    if args[#args]=='--media-request' then helper_count=helper_count+1 end
    if args[#args]=='pipe:1' then decoder_count=decoder_count+1 end
    return native(spec,callback)
end
mp.add_hook('on_load',5,function()
    -- Some libavformat versions compare a cookie domain to host:port. Use an
    -- explicit header only to establish native playback on this random port.
    -- The preview below must independently use the scoped cookie file.
    mp.set_property_native('file-local-options/http-header-fields',{
        'Authorization: Bearer preview-private-auth','Referer: https://page.example/preview-private-reference',
        'Cookie: preview_session=preview-private-cookie'})
    mp.set_property('file-local-options/user-agent','preview-fixture-client')
    mp.set_property_bool('file-local-options/cookies',true)
    mp.set_property('file-local-options/cookies-file',path('~~/cookies.txt'))
end)
local done=false
local function finish(result)
    if done then return end;done=true
    X.timeline_sheet_shutdown()
    local file=assert(io.open(os.getenv('KAIRO_PREVIEW_RESULT'),'wb'))
    file:write(utils.format_json(result));file:close()
    mp.commandv('quit',result.ok and '0' or '1')
end
mp.register_event('shutdown',X.timeline_sheet_shutdown)
mp.register_event('file-loaded',function()
    X.media_loaded=true
    local ok,err=pcall(function()
        mp.set_property_native('file-local-options/http-header-fields',{
            'Authorization: Bearer preview-private-auth','Referer: https://page.example/preview-private-reference'})
        X.timeline_sheet_start()
        local sheet=assert(X.timeline_sheet,'No web timeline')
        assert(sheet.proxy_source,'Authorization did not create a private input')
        assert(sheet.proxy_source.cookies:find('preview-private-cookie',1,true),'Scoped cookie missing')
        assert(sheet.proxy_source.cookies:find('domain=127.0.0.1; path=/media/;',1,true),'Cookie scope missing')
        for name in pairs(sheet.proxy_source.headers) do
            assert(name:lower()~='cookie','Preview reused the initial playback Cookie header')
        end
        X.timeline_hover_request(source,7)
    end)
    if not ok then finish({ok=false,error=tostring(err)}) end
end)
local frames=0
mp.add_periodic_timer(.15,function()
    if done then return end
    local ok,err=pcall(function()
        local sheet=X.timeline_sheet
        if not sheet then return end
        local frame=X.timeline_sheet_frame(source,frames==0 and 7 or 16)
        if not frame then return end
        assert(utils.file_info(frame).size==256*128*4,'Malformed decoded frame')
        frames=frames+1
        if frames==1 then X.timeline_hover_request(source,16);return end
        local proxy=assert(sheet.preview_proxy)
        local url=assert(proxy.url)
        X.timeline_hover_leave()
        assert(not sheet.preview_proxy and not utils.file_info(proxy.state_path),'Private helper remained after hover leave')
        assert(helper_count==1 and decoder_count==2,'Hovering did not reuse one helper')
        finish({ok=true,frames=frames,helpers=helper_count,decoders=decoder_count,closed_proxy=url})
    end)
    if not ok then finish({ok=false,error=tostring(err)}) end
end)
mp.add_timeout(15,function()
    finish({ok=false,error='Authenticated preview timed out',frames=frames,
        helpers=helper_count,decoders=decoder_count})
end)
"""


@unittest.skipUnless(MPV and FFMPEG, "mpv and FFmpeg are required")
class TimelinePreviewWeb(unittest.TestCase):
    @retry_windows_timeout
    def test_selected_headers_cookies_frames_and_cleanup(self):
        with tempfile.TemporaryDirectory(prefix="kairo-private-preview-") as temporary:
            root = Path(temporary)
            media = root / "fixture.mp4"
            make_video(media, "320x180", "24", "20")
            required = {"Authorization": "Bearer preview-private-auth",
                        "Referer": "https://page.example/preview-private-reference",
                        "User-Agent": "preview-fixture-client", "Cookie": "preview_session=preview-private-cookie"}
            with media_server({"/media/video.mp4": media}, {"/media/video.mp4": [required]}) as server:
                url = server.base + "/media/video.mp4"
                with self.assertRaises(HTTPError) as denied:
                    urlopen(url, timeout=3)
                self.assertEqual(denied.exception.code, 403)
                helper = os.getenv("KAIRO_MEDIA_TEST_HELPER") or str(ROOT / "kairo-modules/system/assets" /
                    ("kairo-jams-peer.exe" if os.name == "nt" else "kairo-jams-peer"))
                self.assertTrue(Path(helper).is_file(), "The shipped media helper is required")
                (root / "kairo-cache").mkdir()
                (root / "kairo-runtime.json").write_text(json.dumps({"media_helper": helper, "ffmpeg": FFMPEG}))
                (root / "cookies.txt").write_text("127.0.0.1\tFALSE\t/media/\tFALSE\t0\tpreview_session\tpreview-private-cookie\n")
                driver = root / "driver.lua"
                driver.write_text(DRIVER, encoding="utf-8")
                result_file = root / "result.json"
                env = dict(os.environ, KAIRO_PREVIEW_ROOT=str(ROOT), KAIRO_PREVIEW_URL=url,
                           KAIRO_PREVIEW_RESULT=str(result_file))
                run = subprocess.run([MPV, "--config-dir=" + str(root), "--load-scripts=no", "--script=" + str(driver),
                                      "--ytdl=no", "--vo=null", "--ao=null", "--pause=yes", "--idle=yes", "--keep-open=yes",
                                      url], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                     timeout=20)
                result = json.loads(result_file.read_text()) if result_file.exists() else None
                credentials = [{key: request['headers'].get(key.lower()) == value
                                for key, value in required.items()} for request in server.requests]
                # The first request is the deliberate unauthenticated 403 probe.
                # Never retry a credential mismatch, duplicate helper or failed assertion.
                if (run.returncode == 1 and result and result.get("error") == "Authenticated preview timed out"
                        and result["helpers"] == 1 and result["decoders"] <= 2
                        and len(credentials) > 1 and all(all(row.values()) for row in credentials[1:])):
                    raise RunnerTimeout(f"Authenticated preview stalled after {result['frames']} frames "
                                        f"and {result['decoders']} decoder launches")
                self.assertEqual(run.returncode, 0,
                                 f"Preview failed: {result}; required headers present: {credentials}")
                self.assertTrue(result and result["ok"], result)
                self.assertEqual(result["frames"], 2)
                # State deletion requests asynchronous helper shutdown. Give
                # the already-running listener its bounded cleanup interval.
                endpoint = urlsplit(result["closed_proxy"])
                self.assertEqual((endpoint.scheme, endpoint.hostname), ('http', '127.0.0.1'))
                self.assertIsNotNone(endpoint.port)
                stopped = False
                connection_checks = []
                check_started = time.monotonic()
                deadline = check_started + 3
                while True:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        break
                    try:
                        with socket.create_connection((endpoint.hostname, endpoint.port),
                                                      timeout=remaining):
                            pass
                        connection_checks.append({'result': 'connected',
                                                  'elapsed': round(time.monotonic() - check_started, 3)})
                    except OSError as error:
                        connection_checks.append({'result': type(error).__name__, 'errno': error.errno,
                                                  'winerror': getattr(error, 'winerror', None),
                                                  'elapsed': round(time.monotonic() - check_started, 3)})
                        if isinstance(error, ConnectionRefusedError) or error.errno == errno.ECONNREFUSED:
                            stopped = True
                            break
                    time.sleep(max(0, min(.05, deadline - time.monotonic())))
                self.assertTrue(stopped, 'The private preview helper did not stop after hover leave: ' +
                                json.dumps(connection_checks))
                authorized = [request for request in server.requests if all(
                    request["headers"].get(key.lower()) == value for key, value in required.items())]
                self.assertGreaterEqual(len(authorized), 3, "Playback and both preview seeks must keep required credentials")
                self.assertFalse(list((root / "kairo-cache").iterdir()), "Preview cleanup left files behind")
                print("Authenticated web preview: two decoded hover frames, one reused helper, origin headers and cookies retained, helper stopped", flush=True)


if __name__ == "__main__":
    unittest.main()
