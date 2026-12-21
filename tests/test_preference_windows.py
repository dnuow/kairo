"""Exercise idle windows and preference changes in isolated mpv profiles."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe") or shutil.which("mpv")


@unittest.skipUnless(MPV, "mpv required")
class PreferenceWindows(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.profile = Path(tmp.name)
        shutil.copytree(ROOT / "kairo-modules", self.profile / "kairo-modules")
        self.file = self.profile / "kairo-preferences.json"

    def launch(self, action=""):
        driver = self.profile / "idle.lua"
        driver.write_text("""
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
mp.add_timeout(.2,function()
    %s
    mp.commandv('quit')
end)
""" % action, encoding="utf-8")
        result = subprocess.run(
            [MPV, "--config-dir=" + str(self.profile), "--load-scripts=no", "--no-osc",
             "--idle=yes", "--vo=null", "--ao=null", "--script=" + str(driver)],
            env=dict(os.environ, KAIRO_ROOT=str(ROOT)), capture_output=True, timeout=12)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_idle_exit_preserves_generation_and_nested_changes_save(self):
        self.file.write_text(json.dumps({"ui": {"auto_update_check": "no", "sounds": "no",
                                                "pinned_folders": ["one", "two"]}}))
        self.launch()
        # Force a different serialization so the test is independent of Lua hash order.
        before = json.dumps(json.loads(self.file.read_bytes()), sort_keys=True, indent=2).encode()
        self.file.write_bytes(before)
        self.launch()
        self.assertEqual(self.file.read_bytes(), before)
        self.launch("c.prefs.pinned_folders[2]='three'")
        self.assertEqual(json.loads(self.file.read_bytes())["ui"]["pinned_folders"], ["one", "three"])

    def test_empty_array_recovers_as_settings_object(self):
        self.file.write_bytes(b'{"ui":[],"options":[]}')
        self.launch("c.prefs.seek=17")
        self.assertEqual(json.loads(self.file.read_bytes())["ui"]["seek"], 17)

    def test_two_live_windows_merge_distinct_changes_and_protect_conflicts(self):
        self.file.write_bytes(b'{"ui":{"auto_update_check":"no","sounds":"no","seek":5}}')
        self.launch()
        driver = self.profile / "second.lua"
        driver.write_text("""
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local function signal(name) return os.getenv('KAIRO_SYNC')..'/'..name end
assert(io.open(signal('ready'),'wb')):close()
local poll
poll=mp.add_periodic_timer(.05,function()
    local f=io.open(signal('continue'),'rb')
    if not f then return end
    f:close()
    -- Slow saves can leave another tick due before mpv processes quit.
    poll:kill()
    if not c.X.commit_preference_values({volume_step=7}) then return mp.commandv('quit','2') end
    if c.X.commit_preference_values({seek=20}) then return mp.commandv('quit','3') end
    if c.prefs.seek~=5 then return mp.commandv('quit','4') end
    if not c.X.commit_preference_values({volume_step=8}) then return mp.commandv('quit','5') end
    if not c.X.setting_apply(c.X.setting_specs.seek,20) then return mp.commandv('quit','7') end
    mp.commandv('quit')
end)
mp.add_timeout(15,function() mp.commandv('quit','6') end)
""", encoding="utf-8")
        with subprocess.Popen(
            [MPV, "--config-dir=" + str(self.profile), "--load-scripts=no", "--no-osc",
             "--idle=yes", "--vo=null", "--ao=null", "--script=" + str(driver)],
            env=dict(os.environ, KAIRO_ROOT=str(ROOT), KAIRO_SYNC=str(self.profile)),
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        ) as other:
            try:
                for _ in range(200):
                    if (self.profile / "ready").exists() or other.poll() is not None:
                        break
                    time.sleep(.025)
                self.assertTrue((self.profile / "ready").exists())
                self.launch("c.prefs.seek=10;c.prefs.pinned_folders={'saved'}")
                (self.profile / "continue").touch()
                self.assertEqual(other.wait(timeout=10), 0)
            finally:
                if other.poll() is None:
                    other.kill()
        ui = json.loads(self.file.read_bytes())["ui"]
        self.assertEqual((ui["seek"], ui["volume_step"]), (20, 8))
        self.assertEqual(ui["pinned_folders"], ["saved"])

    def test_save_race_retries_and_exit_does_not_replay_stale_values(self):
        self.file.write_bytes(b'{"ui":{"auto_update_check":"no","seek":5},"options":{}}')
        self.launch()
        self.launch("""
    local open=io.open
    local function external_save(step)
        local data=c.read(c.pp)
        data.ui.seek=step
        local file=assert(open(c.pp,'wb'))
        assert(file:write(c.utils.format_json(data)))
        assert(file:close())
    end
    -- Another player wins the write lock just as the first temp file opens.
    io.open=function(path,mode)
        if mode=='wb' and path:find(c.pp..'.tmp.',1,true)==1 then
            io.open=open
            external_save(10)
        end
        return open(path,mode)
    end
    if not c.X.setting_apply(c.X.setting_specs.volume_step,6) then return mp.commandv('quit','2') end
    if c.read(c.pp).ui.seek~=10 then return mp.commandv('quit','3') end
    -- Re-selecting the displayed value is an explicit edit too.
    if not c.X.setting_apply(c.X.setting_specs.seek,5) then return mp.commandv('quit','4') end
    if c.read(c.pp).ui.seek~=5 then return mp.commandv('quit','5') end
    external_save(15)
""")
        ui = json.loads(self.file.read_bytes())["ui"]
        self.assertEqual((ui["seek"], ui["volume_step"]), (15, 6))
