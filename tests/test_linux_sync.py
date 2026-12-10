"""Exercise Linux Sync and the first Settings save in the relaunched mpv."""
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

from tools.build_release import make_patch, validate


MPV = shutil.which("mpv")
PARENT = """
local c=dofile(mp.command_native({'expand-path','~~/scripts/kairo.lua'}))
local command=mp.command_native_async
mp.command_native_async=function(spec,callback)
    if spec.name=='subprocess' and spec.args[1]=='curl' then
        assert(spec.args[#spec.args-2]=='-o' and spec.args[#spec.args]:match('/KAIRO%-Patch%.tar%.gz$'))
        -- Supply the real package locally so the test never updates from GitHub.
        spec.args={'cp',os.getenv('SYNC_FIXTURE')..'/patch.tar.gz',spec.args[#spec.args-1]}
    end
    return command(spec,callback)
end
mp.add_timeout(.1,function()
    c.prefs.ui_clock='no'
    c.history[1].pos=87
    c.X.library.progress['/fixture/episode.mkv'].pos=87
    c.X.progress_dirty=true
    c.X.github_sync()
end)
mp.add_timeout(15,function() mp.commandv('quit','9') end)
"""
CHILD = """
local result
local utils=require'mp.utils'
local c=dofile(mp.command_native({'expand-path','~~/scripts/kairo.lua'}))
mp.register_event('shutdown',function()
    local marker=os.getenv('SYNC_FIXTURE')..'/result.json'
    local f=assert(io.open(marker..'.tmp','wb'))
    f:write(utils.format_json(result));f:close()
    assert(os.rename(marker..'.tmp',marker))
end)
local ok,err=pcall(function()
    local X=c.X
    assert(c.prefs.ui_clock=='no','final preference write missing at load')
    assert(c.history[1].pos==87,'final history write missing at load')
    assert(X.library.progress['/fixture/episode.mkv'].pos==87,'final progress write missing at load')
    assert(c.prefs.matrix_presentation=='Full window' and c.prefs.color_theme=='Copper')
    assert(X.setting_apply(X.setting_specs.matrix_presentation,'Hanging panel'),'first Settings save failed')
    assert(c.read(c.pp).ui.matrix_presentation=='Hanging panel','first change never reached disk')
end)
result={ok=ok,error=err}
mp.commandv('quit',ok and '0' or '1')
"""


@unittest.skipUnless(sys.platform.startswith("linux") and MPV and
                     all(shutil.which(tool) for tool in ("bash", "tar", "flock")),
                     "Linux mpv and the update tools are required")
class LinuxSync(unittest.TestCase):
    def test_relaunch_reads_final_state_and_can_save_on_entry(self):
        with tempfile.TemporaryDirectory(prefix="kairo sync ") as tmp:
            root = Path(tmp)
            cfg = root / "config"
            version, app = validate()
            for name, data in app.items():
                file = cfg / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(data)
            app["scripts/kairo.lua"] += b"\n-- Sync test replacement\n"
            (root / "patch.tar.gz").write_bytes(make_patch(app, version, 0))
            (root / "parent.lua").write_text(PARENT, encoding="utf-8")
            (root / "child.lua").write_text(CHILD, encoding="utf-8")
            wrapper = root / "mpv wrapper"
            exe = shlex.quote(MPV)
            wrapper.write_text(f'#!/bin/sh\nexec {exe} "$@" --load-scripts=no '
                               '--script="$SYNC_FIXTURE/child.lua" --log-file="$SYNC_FIXTURE/child.log"\n')
            wrapper.chmod(0o700)
            (cfg / "mpv.conf").write_text("idle=yes\nvo=null\nao=null\nforce-window=no\n")
            (cfg / "input.conf").write_text("F2 script-binding kairo/menu\n")
            media = "/fixture/episode.mkv"
            progress = {"pos": 21, "duration": 100, "updated": 42}
            state = {
                "library": {"roots": ["/fixture"], "files": [media], "favorites": {media: True}},
                "history": [{"path": media, "title": "Episode", "pos": 21, "duration": 100}],
                "progress": {media: progress},
                "bookmarks": {media: [{"name": "Scene", "time": 20}]},
                "playlists": [{"name": "Fixtures", "items": [{"path": media, "title": "Episode"}]}],
                "online": {"history": ["https://example.org/radio"], "metadata": {}},
                "cache-index": {},
                "runtime": {"mpv": str(wrapper), "version": version},
                "preferences": {"ui": {"matrix_presentation": "Full window", "ui_clock": "yes",
                                       "language": "Português", "color_theme": "Copper",
                                       "auto_update_check": "no", "discord_enabled": "no",
                                       "lastfm_enabled": "no", "sounds": "no"}, "options": {}},
            }
            for name, value in state.items():
                (cfg / f"kairo-{name}.json").write_text(json.dumps(value))
            unchanged = {p: p.read_bytes() for p in cfg.iterdir() if p.is_file() and p.name not in
                         {"kairo-preferences.json", "kairo-history.json", "kairo-progress.json", "kairo-cache-index.json"}}
            env = dict(os.environ, SYNC_FIXTURE=str(root))
            with (root / "process.log").open("wb") as output:
                result = subprocess.run(
                    [MPV, "--config-dir=" + str(cfg), "--load-scripts=no",
                     "--script=" + str(root / "parent.lua"), "--log-file=" + str(root / "parent.log")],
                    env=env, stdout=output, stderr=output, timeout=22)
            deadline = time.monotonic() + 8
            marker = root / "result.json"
            while not marker.exists() and time.monotonic() < deadline:
                time.sleep(.02)
            logs = "\n".join(p.read_text(encoding="utf-8", errors="replace")
                             for p in (root / "parent.log", root / "child.log") if p.exists())
            self.assertEqual(result.returncode, 0, logs[-5000:])
            self.assertTrue(marker.exists(), logs[-5000:])
            self.assertEqual(json.loads(marker.read_text()), {"ok": True}, logs[-5000:])
            self.assertNotIn("Could not commit state", logs)
            for name, data in app.items():
                self.assertEqual((cfg / name).read_bytes(), data, name)
            for path, data in unchanged.items():
                self.assertEqual(path.read_bytes(), data, path.name)
            prefs = json.loads((cfg / "kairo-preferences.json").read_text())
            expected = {**state["preferences"]["ui"], "matrix_presentation": "Hanging panel", "ui_clock": "no"}
            self.assertEqual({key: prefs["ui"][key] for key in expected}, expected)


if __name__ == "__main__":
    unittest.main()
