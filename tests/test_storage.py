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

    @unittest.skipUnless(os.name == "nt", "Windows catalog digest required")
    def test_quick_exit_tracks_follow_their_catalog(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            library = folder / "kairo-library.json"
            pending = folder / "kairo-playback-tags.json"
            original = json.dumps({"padding": "x" * 300000, "files": ["one.flac"]}).encode()
            library.write_bytes(original)
            driver = folder / "close.lua"
            driver.write_text("""
utils=require('mp.utils')
local root=os.getenv('STATE')
local modules=os.getenv('MODULES')..'/'
local phase=os.getenv('PHASE')
function path(p) return (p:gsub('^~~/',root..'/')) end
function toast(message) error(message) end
function gp() return 'one.flac' end
function absolute(p) return p end
local function run()
    for _,name in ipairs({'core/storage','library/state','library/paths','library/navigation','library/catalog'}) do
        dofile(modules..name..'.lua')
    end
    assert(not rawget(X,'library'))
    local lib=X.library
    if phase=='quit' then
        X.remember_tags()
        assert(X.playback_tags_dirty)
        X.quitting=true
        X.flush_playback_tags()
        assert(not X.playback_tags_dirty)
    elseif phase=='stale' then
        assert(lib.added['one.flac'])
        local f=assert(io.open(root..'/kairo-playback-tags.json','ab'))
        f:write(' ');f:close()
        assert(not write(root..'/kairo-library.json',lib))
    elseif phase=='merge' then
        assert(lib.media['one.flac'] and lib.added['one.flac'])
        assert(X.save_library(true))
    else
        assert(not lib.added['one.flac'])
    end
end
local ok,err=pcall(run)
if not ok then mp.msg.error(err) end
mp.commandv('quit',ok and 0 or 1)
""", encoding="utf-8")

            def run(phase):
                env = dict(os.environ, STATE=folder.as_posix(), MODULES=STORAGE.parents[1].as_posix(), PHASE=phase)
                subprocess.run([MPV, "--no-config", "--load-scripts=no", "--idle=yes", "--vo=null",
                                "--ao=null", "--script=" + str(driver)], env=env, check=True, timeout=10)

            run("quit")
            self.assertEqual(library.read_bytes(), original)
            updates = pending.read_bytes()
            run("stale")
            self.assertEqual(library.read_bytes(), original)
            run("merge")
            self.assertIn("one.flac", json.loads(library.read_bytes())["added"])
            self.assertFalse(pending.exists())
            pending.write_bytes(updates)
            library.write_bytes(original.replace(b"one.flac", b"two.flac"))
            run("different")

    def test_favorite_atomic_reload_and_stale_scan_writer(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            file = folder / "kairo-library.json"
            progress = folder / "kairo-progress.json"
            media = "/fixture/needle.flac"
            record = {"pos": 4, "duration": 90, "updated": 2}
            progress.write_text(json.dumps({media: record}), encoding="utf-8")
            progress_bytes = progress.read_bytes()
            original = {"files": [media], "media": {media: {"title": "Needle", "artist": "Artist", "album": "Album"}},
                        "progress": {media: {"pos": 2, "duration": 90, "updated": 1}}}
            file.write_text(json.dumps(original), encoding="utf-8")
            script = folder / "favorite.lua"
            script.write_text("""
utils=require('mp.utils')
local root=os.getenv('STATE')
local modules=os.getenv('MODULES')..'/'
local phase=os.getenv('PHASE')
local media='/fixture/needle.flac'
local file=root..'/kairo-library.json'
local calls={}
local function run()
    path=function(p) return (p:gsub('^~~/',root..'/')) end
    toast=function(text) calls[#calls+1]=text end
    prefs={};history={}
    idle=function() return true end
    gp=function(_,fallback) return fallback end
    absolute=function(p) return p end
    for _,name in ipairs({'core/storage','library/state','library/paths','library/navigation','library/catalog','pages/media_navigation'}) do
        dofile(modules..name..'.lua')
    end
    X.language_text=function(_,en) return en end
    local lib=X.library
    local p=X.key(media)
    assert(lib.progress[p].pos==4)
    if phase=='stale' then
        -- Simulate an independent index writer that legitimately loaded and
        -- saved a newer generation while this player retains its old library.
        local old_write=write
        dofile(modules..'core/storage.lua')
        local scanned=read(file)
        scanned.scan={count=2}
        scanned.files[2]='/fixture/scanned.flac'
        assert(write(file,scanned))
        write=old_write
    end
    local old_write=write
    local writes=0
    write=function(p,data)
        assert(p==file,'Favorite must not write another state document: '..p)
        writes=writes+1
        return old_write(p,data)
    end
    X.save_progress=function() error('Favorite must not flush playback progress') end
    X.progress_dirty=true
    local marker={}
    X.records=marker
    if phase=='add' then
        assert(not X.is_favorite(media) and X.favorite(media))
        assert(X.is_favorite(media) and X.library.favorite_paths[p]==media)
        local m=X.favorite_saved_metadata(media)
        assert(m.title=='Needle' and m.artist=='Artist' and m.album=='Album')
    elseif phase=='remove' then
        assert(X.is_favorite(media) and X.library.favorite_paths[p]==media)
        assert(X.favorite_saved_metadata(media).title=='Needle')
        assert(X.favorite(media) and not X.is_favorite(media))
        assert(not X.library.favorite_paths[p] and not X.library.favorite_metadata[p])
    else
        assert(not X.favorite(media) and not X.is_favorite(media))
        assert(not X.library.favorite_paths[p] and not X.library.favorite_metadata[p])
        assert(calls[#calls]=='Library could not be saved')
    end
    assert(writes==1 and X.progress_dirty and X.records==marker and X.index_rev==nil)
end
local ok,err=pcall(run)
if not ok then mp.msg.error(err) end
mp.commandv('quit',ok and 0 or 1)
""", encoding="utf-8")

            def run(phase):
                env = dict(os.environ, STATE=folder.as_posix(), MODULES=STORAGE.parents[1].as_posix(), PHASE=phase)
                subprocess.run([MPV, "--no-config", "--load-scripts=no", "--idle=yes", "--vo=null", "--ao=null",
                                "--script=" + str(script)], env=env, check=True, timeout=10)
                self.assertEqual(progress.read_bytes(), progress_bytes)
                return json.loads(file.read_text(encoding="utf-8"))

            added = run("add")
            self.assertEqual(added["favorites"], {media: True})
            self.assertEqual(added["favorite_paths"], {media: media})
            self.assertEqual(added["progress"][media], record)
            self.assertEqual(added["media"], original["media"])
            backup = Path(str(file) + ".bak")
            self.assertEqual(json.loads(backup.read_text(encoding="utf-8")), original)
            removed = run("remove")
            for key in ("favorites", "favorite_paths", "favorite_metadata"):
                self.assertEqual(removed[key], {})
            self.assertEqual(json.loads(backup.read_text(encoding="utf-8")), added)
            scanned = run("stale")
            self.assertEqual(scanned, dict(removed, scan={"count": 2}, files=[media, "/fixture/scanned.flac"]))
            self.assertEqual(json.loads(backup.read_text(encoding="utf-8")), removed)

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
