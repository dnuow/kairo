"""Exercise the production Last.fm timer across separate mpv processes, with a fake transport."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe") or shutil.which("mpv")
HARNESS = """
utils=require('mp.utils')
local real_mp=mp
local clock,tick,request=0,nil,nil
local scenario=os.getenv('PHASE')
local phase=scenario=='reconnect' and 'offline' or scenario
local folder=os.getenv('OUTBOX')
local modules=os.getenv('MODULES')
prefs={lastfm_enabled='yes',lastfm_session='test-session',lastfm_user=os.getenv('ACCOUNT')}
X={music_tags=function() return {artist=' Artist ',title='Song',album='Album'} end}
path=function() return folder end
gp=function() return 'local.flac' end
local blocked=false
gb=function(k) return blocked and k=='paused-for-cache' end
idle=function() return phase~='offline' end
local fixture_mp=setmetatable({
    get_time=function() return clock end,
    get_property_number=function() return 40 end,
    add_periodic_timer=function(_,callback) tick=callback end,
    register_event=function() end,
    add_timeout=function() end,
    command_native_async=function(spec,cb)
        local args=table.concat(spec.args,'|')
        if args:find('method=track.scrobble',1,true) then request=args end
        if phase=='online' then cb(true,{status=0,stdout='{"scrobbles":{"@attr":{"accepted":"1"}}}'})
        else cb(false,{status=1}) end
    end
},{__index=real_mp})
local function run()
    mp=fixture_mp
    dofile(modules..'/core/storage.lua')
    dofile(modules..'/media/lastfm.lua')
    if scenario=='server' then
        phase='offline'
        gp=function() return 'kairo-server://private-item' end
        X.music_tags=function() return {title='Media server item',artist='Unknown artist',album='Unknown album'} end
        X.media_server_metadata=function() return {title='FixtureSong',artist='FixtureArtist',album='FixtureAlbum'} end
    end
    if phase=='offline' then
        blocked=true
        for i=0,25 do clock=i;tick() end
        assert(not request,'buffering counted as listening')
        blocked=false
        for i=26,47 do clock=i;tick() end
        assert(request,'eligible play never submitted')
        if scenario=='reconnect' then
            phase='online';request=nil
            for i=48,70 do clock=i;tick() end
            assert(request and request:find('method=track.scrobble',1,true),'no automatic retry while idle')
        end
    else tick() end
    local f=assert(io.open(folder..'/observed','wb'));f:write(request or '');f:close()
end
real_mp.register_event('file-loaded',function()
    local ok,err=pcall(run)
    mp=real_mp
    if not ok then mp.msg.error(err) end
    mp.commandv('quit',ok and 0 or 1)
end)
"""

@unittest.skipUnless(MPV, "mpv required")
class OfflineScrobbles(unittest.TestCase):
    def test_retry_after_restart_without_another_play(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            script = folder / "harness.lua"
            script.write_text(HARNESS, encoding="utf-8")

            def run(phase, account):
                env = dict(os.environ, PHASE=phase, ACCOUNT=account, OUTBOX=tmp,
                           MODULES=str(ROOT / "kairo-modules/system"))
                observed = folder / "observed"
                observed.unlink(missing_ok=True)
                subprocess.run([MPV, "--no-config", "--load-scripts=no", "--no-osc", "--vo=null", "--ao=null",
                                "--script=" + str(script), "av://lavfi:anullsrc=d=2"],
                               env=env, check=True, timeout=30)
                return observed.read_text()

            server = run("server", "serverlistener")
            for tag in ("FixtureArtist", "FixtureSong", "FixtureAlbum"):
                self.assertIn(tag, server)
            self.assertNotIn("private-item", server)
            run("online", "serverlistener")
            run("reconnect", "listener")
            self.assertFalse(list(folder.glob("kairo-scrobble-*")))
            original = run("offline", "listener")
            entry, = folder.glob("kairo-scrobble-*.json")
            self.assertEqual(json.loads(entry.read_text())["track"], "Song")
            self.assertNotIn("test-session", entry.read_text())
            self.assertEqual(run("online", "someone-else"), "")
            self.assertTrue(entry.exists())
            retry = run("online", "listener")
            self.assertEqual(sorted(original.split("|")), sorted(retry.split("|")))
            self.assertFalse(list(folder.glob("kairo-scrobble-*")))
            self.assertEqual(run("online", "listener"), "")
