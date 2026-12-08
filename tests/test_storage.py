"""Validate saved generations, backup recovery and stale-writer rejection inside mpv."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest

MPV = shutil.which("mpv.com") or shutil.which("mpv")
STORAGE = Path(__file__).resolve().parents[1] / "kairo-modules/system/core/storage.lua"
HARNESS = """
utils=require('mp.utils')
local file=os.getenv('STATE')
local function run()
    dofile(os.getenv('STORAGE'))
    local state=read(file)
    assert(state.value==tonumber(os.getenv('FROM')))
    local value=tonumber(os.getenv('TO'))
    if value==3 then
        -- A second KAIRO Lua context takes a snapshot before the first commits.
        local stale_write=write
        dofile(os.getenv('STORAGE'))
        assert(read(file).value==state.value)
        assert(write(file,{value=value}))
        assert(not stale_write(file,{value=99}))
    else assert(write(file,{value=value})) end
end
local ok,err=pcall(run)
if not ok then mp.msg.error(err) end
mp.commandv('quit',ok and 0 or 1)
"""

@unittest.skipUnless(MPV, "mpv required")
class Storage(unittest.TestCase):
    def test_recovery_and_conflicting_generations(self):
        with tempfile.TemporaryDirectory() as tmp:
            file = Path(tmp) / "state.json"
            backup = Path(str(file) + ".bak")
            script = Path(tmp) / "store.lua"
            script.write_text(HARNESS, encoding="utf-8")
            file.write_text("{broken")
            backup.write_text('{"value":1}')
            def save(old, new):
                env = dict(os.environ, STORAGE=str(STORAGE), STATE=str(file), FROM=str(old), TO=str(new))
                subprocess.run([MPV, "--no-config", "--idle=yes", "--script="+str(script)],
                               env=env, check=True, timeout=10)
                self.assertEqual(json.loads(file.read_text()), {"value": new})
                self.assertEqual(json.loads(backup.read_text()), {"value": old})
            save(1, 2)
            save(2, 3)

    def test_two_players_save_the_same_generation(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            state = folder / "state.json"
            state.write_text('{"value":0}')
            script = folder / "race.lua"
            script.write_text("""
utils=require('mp.utils')
dofile(os.getenv('STORAGE'))
local file=os.getenv('STATE')
local id=os.getenv('WRITER')
assert(read(file).value==0)
assert(io.open(file..'.ready'..id,'wb')):close()
local timer
timer=mp.add_periodic_timer(.01,function()
    if utils.file_info(file..'.go') then
        timer:kill()
        local ok=write(file,{value=tonumber(id)})
        mp.commandv('quit',ok and 0 or 7)
    end
end)
""", encoding="utf-8")
            processes = []
            try:
                for id in ("1", "2"):
                    env = dict(os.environ, STORAGE=str(STORAGE), STATE=str(state), WRITER=id)
                    processes.append(subprocess.Popen([MPV, "--no-config", "--idle=yes",
                                     "--script="+str(script)], env=env))
                deadline = time.monotonic()+8
                while len(list(folder.glob("*.ready*"))) != 2:
                    self.assertLess(time.monotonic(), deadline)
                    time.sleep(.02)
                Path(str(state)+".go").touch()
                self.assertEqual(sorted(proc.wait(timeout=8) for proc in processes), [0, 7])
                self.assertIn(json.loads(state.read_text())["value"], (1, 2))
                self.assertEqual(json.loads(Path(str(state)+".bak").read_text())["value"], 0)
            finally:
                for proc in processes:
                    if proc.poll() is None:
                        proc.kill()
                        proc.wait()
