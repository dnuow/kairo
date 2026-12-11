"""Exercise the first Settings save and queue recovery after Sync in mpv."""
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import unittest
import wave

from tools.build_release import BUILD_INFO, LEGACY_ROOT, MODULE_ROOT, make_patch, validate


MPV = shutil.which("mpv.exe") or shutil.which("mpv")
PARENT = """
local c=dofile(mp.command_native({'expand-path','~~/scripts/kairo.lua'}))
assert(c.KAIRO_VERSION==os.getenv('SYNC_BEFORE'),'wrong starting version')
local command=mp.command_native_async
mp.command_native_async=function(spec,callback)
    if spec.name=='subprocess' and (spec.args[1]=='curl' or spec.args[1]=='curl.exe') then
        assert(spec.args[#spec.args-2]=='-o' and spec.args[#spec.args]==
            'https://github.com/dnuow/kairo/releases/latest/download/KAIRO-Patch.tar.gz')
        local url=os.getenv('SYNC_URL')
        if url and url~='' then spec.args[#spec.args]=url end
    end
    return command(spec,callback)
end
local function sync()
    c.prefs.ui_clock='no'
    for _,item in ipairs(c.history) do if item.path=='/fixture/episode.mkv' then item.pos=87 end end
    c.X.library.progress['/fixture/episode.mkv'].pos=87
    c.X.progress_dirty=true
    c.X.github_sync()
    if c.mode=='sync-confirm' then c.X.github_sync_rows()[2].fn() end
end
if os.getenv('SYNC_QUEUE_TEST')=='1' then
    mp.register_event('file-loaded',function()
        assert(mp.get_property('path'):match('1%.wav$'),'fixture did not open the second track')
        mp.commandv('seek','3','absolute','exact')
        mp.add_timeout(.2,sync)
    end)
else mp.add_timeout(.1,sync) end
mp.add_timeout(30,function() mp.commandv('quit','9') end)
"""
CHILD = """
if (mp.get_property_native('script-opts') or {}).kairo_sync_phase=='parent' then return end
local result
local utils=require'mp.utils'
local c=dofile(mp.command_native({'expand-path','~~/scripts/kairo.lua'}))
mp.register_event('shutdown',function()
    local marker=os.getenv('SYNC_FIXTURE')..'/result.json'
    local f=assert(io.open(marker..'.tmp','wb'))
    local payload=assert(utils.format_json(result))
    f:write(payload);f:close()
    assert(os.rename(marker..'.tmp',marker))
end)
local function finish(ok,err)
    result={ok=ok,error=err}
    mp.commandv('quit',ok and '0' or '1')
end
local function restore_queue()
    local X=c.X
    assert(mp.get_property_bool('idle-active') and X.can_restore_sync_queue(),'queue recovery must wait for consent')
    local saved=c.read(c.path('~~/kairo-sync-queue.json'))
    assert(saved.index==2,'snapshot current item was '..tostring(saved.index))
    assert(math.abs(saved.position-3)<.1,'snapshot position was '..tostring(saved.position))
    assert(c.mode=='sync-resume','recovery offer never opened')
    c.activate()  -- Later is the default. Leave the saved queue available for a manual restore.
    assert(c.mode=='home' and X.can_restore_sync_queue() and mp.get_property_bool('idle-active'))
    c.set_mode('playlist')
    c.set_mode('sync-resume')
    c.move('right')
    mp.register_event('file-loaded',function()
        mp.add_timeout(.2,function() finish(pcall(function()
            assert(mp.get_property_number('playlist-pos')==1,'current item changed')
            assert(mp.get_property_bool('pause'),'paused state changed')
            assert(math.abs(mp.get_property_number('time-pos',0)-3)<.1,'playback position changed')
        end)) end)
    end)
    c.activate()
    local restored=assert(mp.get_property_native('playlist'))
    assert(#restored==3,'queue length changed')
    for i,entry in ipairs(restored) do
        assert(X.basename(entry.filename)==tostring(3-i)..'.wav','queue order changed')
    end
    assert(not c.read(c.path('~~/kairo-sync-queue.json')).files,'queue should be offered only once')
end
local ok,err=pcall(function()
    local X=c.X
    assert(c.KAIRO_VERSION==os.getenv('SYNC_AFTER'),'wrong version after Sync')
    assert(c.prefs.ui_clock=='no','final preference write missing at load')
    local old
    for _,item in ipairs(c.history) do if item.path=='/fixture/episode.mkv' then old=item end end
    assert(old and old.pos==87,'final history write missing at load')
    assert(X.library.progress['/fixture/episode.mkv'].pos==87,'final progress write missing at load')
    assert(c.prefs.matrix_presentation=='Full window' and c.prefs.color_theme=='Copper')
    assert(X.setting_apply(X.setting_specs.matrix_presentation,'Hanging panel'),'first Settings save failed')
    assert(c.read(c.pp).ui.matrix_presentation=='Hanging panel','first change never reached disk')
    if os.getenv('SYNC_QUEUE_TEST')=='1' then
        -- Exercise the visible recovery action after the idle menu opens.
        mp.add_timeout(.4,function()
            local restoring,why=pcall(restore_queue)
            if not restoring then finish(restoring,why) end
        end)
    end
end)
if not ok or os.getenv('SYNC_QUEUE_TEST')~='1' then finish(ok,err) end
"""


@contextmanager
def serve_patch(data, public):
    if public:
        yield ''
        return

    class Download(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != '/KAIRO-Patch.tar.gz':
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(('127.0.0.1', 0), Download) as server:
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            yield f'http://127.0.0.1:{server.server_port}/KAIRO-Patch.tar.gz'
        finally:
            server.shutdown()
            worker.join()


@unittest.skipUnless(MPV and shutil.which('curl') and (sys.platform=="win32" or sys.platform.startswith("linux") and
                     all(shutil.which(tool) for tool in ("bash", "tar", "flock"))),
                     "mpv and the platform update tools are required")
class SyncRestart(unittest.TestCase):
    def test_relaunch_reads_final_state_and_can_save_on_entry(self):
        self.exercise_sync()

    def test_sync_can_restore_a_paused_queue_in_order(self):
        self.exercise_sync(queue=True)

    @unittest.skipUnless(os.getenv('KAIRO_PREVIOUS_PATCH') and os.getenv('KAIRO_CANDIDATE_PATCH'),
                         'published previous and candidate patches are required')
    def test_published_previous_version_syncs_and_recovers_queue(self):
        self.exercise_sync(queue=True, previous_patch=os.environ['KAIRO_PREVIOUS_PATCH'])

    @unittest.skipUnless(os.getenv('KAIRO_INSTALLED_RELEASE_PATCH') and os.getenv('KAIRO_CANDIDATE_PATCH'),
                         'published and refreshed patches for the same version are required')
    def test_same_version_release_refresh_preserves_profile_and_queue(self):
        self.exercise_sync(queue=True, previous_patch=os.environ['KAIRO_INSTALLED_RELEASE_PATCH'], same_version=True)

    def exercise_sync(self, queue=False, previous_patch=None, same_version=False):
        with tempfile.TemporaryDirectory(prefix="kairo sync ") as tmp:
            root = Path(tmp)
            cfg = root / "config"
            version, app = validate()
            before, original = version, app.copy()
            if previous_patch:
                with tarfile.open(previous_patch) as previous:
                    marker = LEGACY_ROOT + '/.kairo-system-bridge'
                    before = previous.extractfile(marker).read().decode('ascii').strip()
                    if same_version:
                        self.assertEqual(before, version)
                    else:
                        self.assertLess(tuple(map(int, before.split('.'))), tuple(map(int, version.split('.'))))
                    original = {}
                    for item in previous.getmembers():
                        name = item.name
                        if name == marker:
                            continue
                        self.assertTrue(item.isfile() and '..' not in Path(name).parts and '\\' not in name, name)
                        self.assertTrue(name == 'scripts/kairo.lua' or name.startswith(LEGACY_ROOT + '/'), name)
                        installed = name.replace(LEGACY_ROOT + '/', MODULE_ROOT + '/', 1)
                        self.assertNotIn(installed, original)
                        original[installed] = previous.extractfile(item).read()
                candidate_path = Path(os.environ['KAIRO_CANDIDATE_PATCH'])
                patch = candidate_path.read_bytes()
                with tarfile.open(candidate_path) as candidate:
                    metadata_name = BUILD_INFO.replace(MODULE_ROOT + '/', LEGACY_ROOT + '/', 1)
                    app[BUILD_INFO] = candidate.extractfile(metadata_name).read()
                build = json.loads(app[BUILD_INFO])
                self.assertEqual((build['schema'], build['version'], build['modified']), (1, version, False))
                self.assertRegex(build['revision'], r'^[0-9a-f]{40}$')
                if os.getenv('GITHUB_SHA'):
                    self.assertEqual(build['revision'], os.environ['GITHUB_SHA'])
                if same_version:
                    self.assertNotEqual(json.loads(original[BUILD_INFO])['revision'], build['revision'])
                self.assertNotEqual(original, app, 'The test baseline must contain older application files')
            else:
                app['scripts/kairo.lua'] += b'\n-- Sync test replacement\n'
                patch = make_patch(app, version, 0)
            for name, data in original.items():
                file = cfg / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(data)
            (root / "parent.lua").write_text(PARENT, encoding="utf-8")
            (root / "child.lua").write_text(CHILD, encoding="utf-8")
            if queue:
                for index in range(3):
                    with wave.open(str(root / f"{index}.wav"), "wb") as tone:
                        tone.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
                        tone.writeframes(b"\0" * 160000)
            (cfg / "mpv.conf").write_text(
                "idle=yes\nvo=null\nao=null\nforce-window=no\nload-scripts=no\n"
                f'watch-later-directory="{(root / "watch-later").as_posix()}"\n'
                f'script="{(root / "child.lua").as_posix()}"\n'
                f'log-file="{(root / "child.log").as_posix()}"\n', encoding="utf-8")
            (cfg / "input.conf").write_text("F2 script-binding kairo/menu\n")
            media = "/fixture/episode.mkv"
            state = {
                "library": {"roots": ["/fixture"], "files": [media], "favorites": {media: True}},
                "history": [{"path": media, "title": "Episode", "pos": 21, "duration": 100}],
                "progress": {media: {"pos": 21, "duration": 100, "updated": 42}},
                "bookmarks": {media: [{"name": "Scene", "time": 20}]},
                "playlists": [{"name": "Fixtures", "items": [{"path": media, "title": "Episode"}]}],
                "online": {"history": ["https://example.org/radio"], "metadata": {}},
                "runtime": {"mpv": MPV, "version": before},
                "soulseek": {"port": 5030, "download_dir": (root / 'downloads').as_posix()},
                "soulseek-downloads": [{"title": "Saved download fixture"}],
                "preferences": {"ui": {"matrix_presentation": "Full window", "ui_clock": "yes",
                                       "language": "Português", "color_theme": "Copper",
                                       "auto_update_check": "no", "discord_enabled": "no",
                                       "lastfm_enabled": "no", "sounds": "no"}, "options": {}},
            }
            for name, value in state.items():
                (cfg / f"kairo-{name}.json").write_text(json.dumps(value))
            (cfg / 'kairo-soulseek-key.txt').write_text('X-API-Key: disposable-fixture-key\n')
            updated = {"kairo-preferences.json", "kairo-history.json", "kairo-progress.json"}
            if queue:
                updated.add("kairo-library.json")
            unchanged = {p: p.read_bytes() for p in cfg.iterdir() if p.is_file() and p.name not in updated}
            env = dict(os.environ, SYNC_FIXTURE=root.as_posix(), SYNC_QUEUE_TEST="1" if queue else "0",
                       SYNC_BEFORE=before, SYNC_AFTER=version)
            launch_media = (["--pause", "--playlist-start=1", *(str(root / f"{i}.wav") for i in (2, 1, 0))]
                            if queue else [])
            # The detached Windows player can inherit standard handles. Keep
            # its diagnostics in mpv's logs so it cannot lock a test output file.
            with serve_patch(patch, bool(previous_patch) and os.getenv('KAIRO_SYNC_PUBLIC') == '1') as url:
                env['SYNC_URL'] = url
                result = subprocess.run(
                    [MPV, "--config-dir=" + str(cfg), "--script-opts=kairo_sync_phase=parent",
                     "--script=" + str(root / "parent.lua"), "--log-file=" + str(root / "parent.log"), *launch_media],
                    env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=40)
            deadline = time.monotonic() + 10
            marker = root / "result.json"
            while not marker.exists() and time.monotonic() < deadline:
                time.sleep(.02)
            logs = "\n".join(p.read_text(encoding="utf-8", errors="replace")
                             for p in (root / "parent.log", root / "child.log") if p.exists())
            self.assertEqual(result.returncode, 0, logs[-7000:])
            self.assertTrue(marker.exists(), logs[-7000:])
            playback = "\n".join(line for line in logs.splitlines()
                                 if 'Run command: playlist-play-index' in line or 'Playing:' in line)
            self.assertEqual(json.loads(marker.read_text()), {"ok": True}, playback + '\n' + logs[-4000:])
            self.assertNotIn("Could not commit state", logs)
            for name, data in app.items():
                self.assertEqual((cfg / name).read_bytes(), data, name)
            for name in original.keys() - app.keys():
                self.assertFalse((cfg / name).exists(), name)
            for path, data in unchanged.items():
                if path.name=="kairo-runtime.json":
                    # Windows records the application update here. On Linux this file
                    # describes the installer and the loader reports the live version.
                    runtime = json.loads(data)
                    if sys.platform == 'win32':
                        runtime['version'] = version
                    self.assertEqual(json.loads(path.read_bytes()), runtime)
                else:
                    self.assertEqual(path.read_bytes(), data, path.name)
            if queue:
                library = json.loads((cfg / "kairo-library.json").read_bytes())
                expected_library = state["library"]
                self.assertEqual({key: library[key] for key in expected_library}, expected_library)
            prefs = json.loads((cfg / "kairo-preferences.json").read_bytes())
            expected = {**state["preferences"]["ui"], "matrix_presentation": "Hanging panel", "ui_clock": "no"}
            self.assertEqual({key: prefs["ui"][key] for key in expected}, expected)


if __name__ == "__main__":
    unittest.main()
