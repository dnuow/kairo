"""Exercise KAIRO's scanner with real mpv, FFmpeg, and a disposable music library."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.com") or shutil.which("mpv")
FFMPEG = shutil.which("ffmpeg")

HARNESS = """
utils=require('mp.utils')
local function env(key) return assert(os.getenv(key)) end
local function read(file)
    local f=assert(io.open(file,'rb'));local s=f:read('*a');f:close();return s
end
local state=env('TEST_STATE')
local root=env('TEST_MUSIC')
local modules=env('TEST_MODULES')
local prev=io.open(state,'rb')
if prev then prev:close() end
X={library=prev and utils.parse_json(read(state)) or {roots={root},files={},media={},added={}}}
prefs={library_read_tags='yes',library_recursive='yes'}
path=function(p) return env('TEST_TEMP')..'/'..p:sub(4) end
clamp=function(v,a,b) return math.min(math.max(v,a),b) end
dofile(modules..'/library/paths.lua')
dofile(modules..'/library/navigation.lua')
X.invalidate=function() end
X.bump_index=function() end
X.ensure_library=function() end
X.save_library=function() return true end
X.inside=function(p,r) return p:sub(1,#r+1)==r..package.config:sub(1,1) end
toast=function(msg)
    if X.scan_busy then return end
    local f=assert(io.open(state,'wb'));assert(f:write(utils.format_json(X.library)));assert(f:close())
    mp.commandv('quit',X.scan_problem and 1 or 0)
end
dofile(modules..'/system/subprocess.lua')
dofile(modules..'/library/indexer.lua')
if os.getenv('TEST_POSIX_READER')=='yes' then
    local scan_tags=X.scan_tags
    X.scan_tags=function(...)
        package.config='/'..package.config:sub(2)
        return scan_tags(...)
    end
end
X.scan(root)
"""


@unittest.skipUnless(MPV and FFMPEG and shutil.which("ffprobe"), "requires mpv, ffmpeg and ffprobe")
class LibraryRescan(unittest.TestCase):
    def test_external_edits_and_unchanged_files(self):
        self.check_rescan(False)

    @unittest.skipUnless(os.name == "nt", "native reader already uses ffprobe")
    def test_ffprobe_reader_on_windows(self):
        self.check_rescan(True)

    def check_rescan(self, posix_reader):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "music"
            folder.mkdir()
            state = Path(tmp) / "index.json"
            script = Path(tmp) / "scan.lua"
            script.write_text(HARNESS, encoding="utf-8")
            env = dict(os.environ, TEST_STATE=str(state), TEST_MUSIC=str(folder),
                       TEST_TEMP=tmp, TEST_MODULES=str(ROOT / "kairo-modules/system"),
                       TEST_POSIX_READER="yes" if posix_reader else "no")

            def write_track(name, title, artist=None):
                args = [FFMPEG, "-v", "error", "-y", "-f", "lavfi", "-i",
                        "anullsrc=r=8000:cl=mono", "-t", "0.1", "-metadata", "title=" + title]
                if artist:
                    args.extend(["-metadata", "artist=" + artist])
                subprocess.run([*args, str(folder / name)], check=True)

            def scan():
                subprocess.run([MPV, "--no-config", "--idle=yes", "--vo=null", "--ao=null",
                                "--script=" + str(script)], env=env, check=True, timeout=30)
                return json.loads(state.read_text(encoding="utf-8"))

            write_track("01.flac", "Original", "Original artist")
            write_track("02.flac", "Second")
            def key(p):
                return p.replace("\\", "/").lower() if os.name == "nt" else p

            first, second = (key(str(folder / name)) for name in ("01.flac", "02.flac"))
            if os.name != "nt":
                write_track("02.FLAC", "Case-distinct file")
            index = scan()
            if os.name != "nt":
                self.assertEqual(index["media"][str(folder / "02.FLAC")]["title"], "Case-distinct file")
            self.assertEqual(index["media"][first]["title"], "Original")
            self.assertEqual(index["media"][first]["artist"], "Original artist")
            signature = index["media"][first]["fingerprint"]
            index["media"][second]["title"] = "Cached title"
            offline = str(Path(tmp) / "other-root" / "offline.flac")
            index["roots"].append(str(Path(offline).parent))
            index["files"].append(offline)
            index["media"][key(offline)] = {"title": "Offline track"}
            state.write_text(json.dumps(index), encoding="utf-8")
            original_stat = (folder / "01.flac").stat()
            write_track("01.flac", "Renamed on disk")
            if os.name != "nt":
                os.utime(folder / "01.flac", ns=(original_stat.st_atime_ns, original_stat.st_mtime_ns))
            index = scan()
            self.assertEqual(index["media"][first]["title"], "Renamed on disk")
            self.assertNotIn("artist", index["media"][first])
            self.assertNotEqual(index["media"][first]["fingerprint"], signature)
            self.assertEqual(index["media"][second]["title"], "Cached title")
            self.assertIn(offline, index["files"])
            self.assertEqual(index["media"][key(offline)], {"title": "Offline track"})


if __name__ == "__main__":
    unittest.main()
