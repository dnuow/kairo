"""Check the first interactive Home frame in an isolated Windows profile."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe" if os.name == "nt" else "mpv")
FONTS = os.getenv("KAIRO_GPU_TEST_FONTS")
DRIVER = r"""
local c=dofile(mp.command_native({'expand-path','~~/scripts/kairo.lua'}))
local X,render=c.X,c.render
local first
c.render=function(...)
    render(...)
    if not first and c.mode=='home' and X.canvas_live then
        first={cold=not rawget(X,'library')}
        for _,hit in ipairs(c.hits) do first[hit.id]=hit.fn end
    end
end
mp.add_timeout(1,function()
    local ok,err=pcall(function()
        assert(first and first.cold,'Home waited for the catalog')
        assert(first.tile1 and first.tile9 and first.recent1,'missing startup controls')
        assert(rawget(X,'library') and not X.home_pending,'recent media did not finish loading')
        assert(X.library.files[1]=='fixture.flac','catalog was not restored')
    end)
    local f=assert(io.open(os.getenv('KAIRO_RESULT'),'wb'))
    f:write(ok and 'ok' or tostring(err))
    f:close()
    X.quit()
end)
"""


@unittest.skipUnless(os.name == "nt" and MPV and FONTS, "Windows mpv and KAIRO_GPU_TEST_FONTS required")
class Startup(unittest.TestCase):
    def test_home_controls_before_catalog(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp)
            shutil.copytree(ROOT / "kairo-modules/system", cfg / "kairo-modules/system")
            shutil.copytree(FONTS, cfg / "fonts")
            (cfg / "scripts").mkdir()
            shutil.copyfile(ROOT / "scripts/kairo.lua", cfg / "scripts/kairo.lua")
            shutil.copyfile(ROOT / "config/mpv.conf", cfg / "mpv.conf")
            (cfg / "kairo-history.json").write_text(json.dumps([
                dict(path="fixture.flac", title="Recent track", pos=0, duration=60)
            ]))
            (cfg / "kairo-library.json").write_text(json.dumps({"files": ["fixture.flac"]}))
            (cfg / "kairo-preferences.json").write_text(json.dumps({"ui": dict(
                thumbnails="no", hide_completed_recent="yes", menu_gpu="yes", auto_update_check="no",
                discord_enabled="no", lastfm_enabled="no", sounds="no", watch_folders="no")}))
            script = cfg / "startup.lua"
            script.write_text(DRIVER, encoding="utf-8")
            result = cfg / "result"
            subprocess.run([MPV, "--config-dir=" + tmp, "--load-scripts=no", "--script=" + str(script),
                            "--focus-on=never", "--no-terminal", "--ao=null", "--geometry=960x540"],
                           cwd=cfg, env=dict(os.environ, KAIRO_RESULT=result.as_posix()), check=True, timeout=20)
            self.assertEqual(result.read_text(encoding="utf-8"), "ok")

# Keep timing deterministic. Force a yield at each time budget check and
# interleave several consumers using mpv's actual JSON reader.
CATALOG_DRIVER = r"""
local root=os.getenv("KAIRO_ROOT").."/kairo-modules/system/"
utils=require "mp.utils"
function path(name) return mp.command_native({"expand-path",name}) end
local file=path('~~/kairo-library.json')
local function check()
    dofile(root.."core/storage.lua")
    dofile(root.."library/state.lua")
    local now,steps,callbacks=0,{},0
    local realmp=mp
    mp=setmetatable({
        get_time=function() now=now+.01;return now end,
        add_timeout=function(_,callback) steps[#steps+1]=callback end,
    },{__index=realmp})
    local function complete()
        callbacks=callbacks+1
        assert(rawget(X,'library'))
    end
    X.prepare_library(complete)
    X.prepare_library(complete)
    assert(#steps==1 and callbacks==0 and not rawget(X,'library'))
    local scenario=os.getenv('KAIRO_SCENARIO')
    if scenario=='foreground' then
        assert(#X.library.files==8000)
        X.library.session_change=true
    end
    local n=0
    while #steps>0 do
        if scenario~='foreground' then assert(not rawget(X,'library')) end
        table.remove(steps,1)()
        n=n+1
        assert(n<500)
    end
    assert(callbacks==2)
    local lib=X.library
    if scenario=='backup' then
        assert(#lib.files==1 and lib.files[1]=='backup.flac')
        return
    end
    assert(n>1 or lib.session_change)
    assert(lib.path_key_revision==1 and #lib.files==8000)
    assert(lib.progress['old'].completed and lib.progress['new'].updated==9)
    for i,p in ipairs(lib.files) do
        assert(lib.added[p]==i and lib.media[p].track==i)
        assert(lib.media[p].tags[2].title==p and lib.media[p].tags[1]==false)
    end
    assert(utils.parse_json(utils.format_json(lib)).files[8000]==lib.files[8000])
end
local real=mp
local ok,err=pcall(check)
if not ok then real.msg.error(tostring(err)) end
real.commandv('quit',ok and '0' or '1')
"""


@unittest.skipUnless(MPV, 'mpv required')
class CatalogStartup(unittest.TestCase):
    def test_large_catalog_readers_and_recovery(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp)
            script = cfg / "catalog.lua"
            script.write_text(CATALOG_DRIVER, encoding='utf-8')
            files = [f'音楽/Album [}}], "track" \\ {i}.flac' for i in range(1, 8001)]
            catalog = json.dumps(dict(
                media={p: dict(track=i, tags=[False, dict(title=p)]) for i, p in enumerate(files, 1)},
                files=files, path_key_revision=1, added={p: i for i, p in enumerate(files, 1)},
                progress={'new': {'updated': 9}}), ensure_ascii=False)
            (cfg / "kairo-library.json.bak").write_text('{"files":["backup.flac"]}')
            (cfg / "kairo-progress.json").write_text('{"old":{"completed":true},"new":{"updated":3}}')
            for case in ('background', 'foreground', 'backup'):
                with self.subTest(case=case):
                    (cfg / "kairo-library.json").write_text(
                        catalog[:-5] if case == 'backup' else catalog, encoding='utf-8')
                    result = subprocess.run(
                        [MPV, '--config-dir=' + tmp, '--load-scripts=no', '--idle=yes',
                         '--vo=null', '--ao=null', '--script=' + str(script)],
                        env=dict(os.environ, KAIRO_ROOT=ROOT.as_posix(), KAIRO_SCENARIO=case),
                        capture_output=True, timeout=15)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
