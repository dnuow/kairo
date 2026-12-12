"""Exercise mpv's actual key dispatcher with a temporary KAIRO profile."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe") if os.name == "nt" else None

DRIVER = r"""
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local X=c.X
local function press(key)
    mp.commandv('keypress','GAMEPAD_'..key)
    coroutine.yield()
end
local test=coroutine.create(function()
    assert(mp.get_property_bool('input-gamepad'))
    c.set_mode('home');c.sel=1
    press('DPAD_RIGHT');assert(c.sel==2)
    press('LEFT_STICK_DOWN');assert(c.sel==5)
    press('ACTION_LEFT');assert(c.mode=='sharing')
    press('DPAD_RIGHT');assert(c.sel==2)
    press('DPAD_LEFT');assert(c.sel==1)
    press('ACTION_RIGHT');assert(c.mode=='home')
    press('ACTION_LEFT');press('BACK');assert(c.mode=='home')
    c.set_mode('settings')
    local focus=c.settings_focus
    press('ACTION_UP');assert(focus~=c.settings_focus)
    press('START');assert(c.mode=='home')
    local answer
    local function prompt()
        X.text_input('Transfer limit in KiB/s','123',function(v) answer=v end)
        coroutine.yield()
    end
    prompt();press('START');assert(c.mode=='text-entry')
    press('ACTION_RIGHT');assert(not answer and not X.settings_search_edit)
    prompt();press('ACTION_DOWN');assert(answer=='123' and not X.settings_search_edit)
    c.set_mode('clean')
    mp.set_property_bool('pause',true)
    press('ACTION_DOWN');assert(not mp.get_property_bool('pause'))
    press('ACTION_DOWN');assert(mp.get_property_bool('pause'))
    local volume=mp.get_property_number('volume')
    press('DPAD_DOWN');assert(mp.get_property_number('volume')<volume)
    local seek
    X.watch_command=function(cmd,value) seek={cmd,value};return true end
    press('DPAD_RIGHT');assert(seek[1]=='seek-relative' and seek[2]>0)
end)
local function step()
    local ok,err=coroutine.resume(test)
    if not ok then mp.msg.error(debug.traceback(test,err));mp.commandv('quit',1)
    elseif coroutine.status(test)=='dead' then mp.commandv('quit',0)
    else mp.add_timeout(.15,step) end
end
mp.add_timeout(.55,step)
"""


@unittest.skipUnless(MPV, "Windows mpv with gamepad support required")
class Gamepad(unittest.TestCase):
    def test_controller_routing(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp)
            shutil.copytree(ROOT / "kairo-modules", cfg / "kairo-modules")
            for name in ("mpv.conf", "input.conf"):
                shutil.copyfile(ROOT / "config" / name, cfg / name)
            driver = cfg / "controller.lua"
            driver.write_text(DRIVER, encoding="utf-8")
            (cfg / "kairo-preferences.json").write_text(json.dumps({"ui": {
                "auto_update_check": "no", "sounds": "no", "discord_enabled": "no",
                "lastfm_enabled": "no", "timeline_preview": "no", "thumbnails": "no"
            }}))
            result = subprocess.run(
                [MPV, "--config-dir=" + str(cfg), "--load-scripts=no", "--script=" + str(driver),
                 "--idle=yes", "--no-resume-playback", "--pause", "--vo=null", "--ao=null",
                 "--no-osc", "av://lavfi:testsrc2=s=64x64:r=1:d=30"],
                env=dict(os.environ, KAIRO_ROOT=str(ROOT)), capture_output=True, timeout=20)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
