"""Check the first interactive Home frame in an isolated Windows profile."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe")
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
                dict(path="fixture.flac", title="Recent track", pos=15, duration=60, finished=False)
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
