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

def native_probe():
    binary = Path(shutil.which("ffprobe"))
    chocolatey = os.environ.get("ChocolateyInstall")
    if chocolatey and binary.parent.resolve() == (Path(chocolatey) / "bin").resolve():
        candidates = list((Path(chocolatey) / "lib/ffmpeg/tools").glob("*/bin/ffprobe.exe"))
        if len(candidates) != 1:
            raise AssertionError("Expected one installed FFprobe binary behind the Chocolatey shim")
        return candidates[0]
    return binary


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
if os.getenv('TEST_SHELL_FAULT') then
    local original=X.ps
    X.ps=function(code,callback)
        local fault=[[function Get-KairoTestShell {throw 'Shell metadata reader unavailable'}
]]
        if os.getenv('TEST_SHELL_FAULT')=='property' or os.getenv('TEST_SHELL_FAULT')=='empty' then
            fault=[[function Get-KairoTestShell {
    $item=[pscustomobject]@{}
    $item | Add-Member -MemberType ScriptMethod -Name ExtendedProperty -Value {param($name) throw 'Property reader failed'}
    $folder=[pscustomobject]@{Item=$item}
    $folder | Add-Member -MemberType ScriptMethod -Name ParseName -Value {param($name) return $this.Item}
    $shell=[pscustomobject]@{Folder=$folder}
    $shell | Add-Member -MemberType ScriptMethod -Name NameSpace -Value {param($name) return $this.Folder}
    return $shell
}
]]
            if os.getenv('TEST_SHELL_FAULT')=='empty' then
                fault=fault:gsub("throw 'Property reader failed'",'return $null')
            end
        end
        code=fault..code:gsub('New%-Object %-ComObject Shell%.Application','Get-KairoTestShell')
        if os.getenv('TEST_HIDE_PATH_PROBE') then
            code=code:gsub('Get%-Command ffprobe%.exe %-ErrorAction SilentlyContinue','$null')
        end
        return original(code,callback)
    end
end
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

    @unittest.skipUnless(os.name == "nt", "Windows Shell fallback")
    def test_probe_survives_shell_creation_failure(self):
        self.check_rescan(False, shell_fault="create")

    @unittest.skipUnless(os.name == "nt", "Windows Shell fallback")
    def test_probe_survives_shell_property_failure(self):
        self.check_rescan(False, shell_fault="property")

    @unittest.skipUnless(os.name == "nt", "Windows runtime probe discovery")
    def test_runtime_probe_without_shell_or_path_probe(self):
        self.check_rescan(False, shell_fault="create", bundled_probe=True)

    def check_rescan(self, posix_reader, shell_fault=None, bundled_probe=False):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "music 日本語 d'água [01]"
            folder.mkdir()
            state = Path(tmp) / "index.json"
            script = Path(tmp) / "scan.lua"
            script.write_text(HARNESS, encoding="utf-8")
            env = dict(os.environ, TEST_STATE=str(state), TEST_MUSIC=str(folder),
                       TEST_TEMP=tmp, TEST_MODULES=str(ROOT / "kairo-modules/system"),
                       TEST_POSIX_READER="yes" if posix_reader else "no")
            if shell_fault:
                env["TEST_SHELL_FAULT"] = shell_fault
            if bundled_probe:
                binary_dir = Path(tmp) / "runtime 日本語" / "bin"
                binary_dir.mkdir(parents=True)
                shutil.copy2(native_probe(), binary_dir / "ffprobe.exe")
                (Path(tmp) / "kairo-runtime.json").write_text(
                    json.dumps({"ffmpeg": str(binary_dir / "ffmpeg.exe")}), encoding="utf-8")
                env["TEST_HIDE_PATH_PROBE"] = "1"

            def write_track(name, title, artist=None):
                args = [FFMPEG, "-v", "error", "-y", "-f", "lavfi", "-i",
                        "anullsrc=r=8000:cl=mono", "-t", "0.1"]
                if title is not None:
                    args.extend(["-metadata", "title=" + title])
                if artist:
                    args.extend(["-metadata", "artist=" + artist])
                subprocess.run([*args, str(folder / name)], check=True)

            def scan():
                subprocess.run([MPV, "--no-config", "--idle=yes", "--vo=null", "--ao=null",
                                "--script=" + str(script)], env=env, check=True, timeout=30)
                return json.loads(state.read_text(encoding="utf-8"))

            write_track("01.flac", "Original 日本語 á", "Original artist")
            write_track("02.flac", "Second")
            write_track("03.flac", None)
            def key(p):
                return p.replace("\\", "/").lower() if os.name == "nt" else p

            first, second = (key(str(folder / name)) for name in ("01.flac", "02.flac"))
            if os.name != "nt":
                write_track("02.FLAC", "Case-distinct file")
            index = scan()
            if os.name != "nt":
                self.assertEqual(index["media"][str(folder / "02.FLAC")]["title"], "Case-distinct file")
            self.assertEqual(index["media"][first]["title"], "Original 日本語 á")
            self.assertEqual(index["media"][first]["artist"], "Original artist")
            untagged = key(str(folder / "03.flac"))
            self.assertIn(untagged, [key(file) for file in index["files"]])
            self.assertNotIn("title", index["media"][untagged])
            self.assertGreater(index["media"][untagged]["duration"], 0)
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
            if os.name == "nt" and not posix_reader:
                previous = index["media"][first]["fingerprint"]
                self.assertTrue(previous.endswith(":ffprobe-v6"))
                index["media"][first]["fingerprint"] = previous.removesuffix(":ffprobe-v6") + ":ffprobe-v5"
                index["media"][first]["title"] = "Legacy cached title"
                state.write_text(json.dumps(index), encoding="utf-8")
                index = scan()
                self.assertEqual(index["media"][first]["title"], "Renamed on disk")
                self.assertEqual(index["media"][first]["fingerprint"], previous)

    def test_failed_tags_keep_files_and_previous_metadata(self):
        self.check_failed_tags(False)

    @unittest.skipUnless(os.name == "nt", "Windows empty Shell property handling")
    def test_empty_shell_properties_do_not_replace_cached_metadata(self):
        self.check_failed_tags(True)

    def check_failed_tags(self, empty_shell):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "music"
            folder.mkdir()
            good, bad = folder / "untagged.flac", folder / "unreadable.flac"
            subprocess.run([FFMPEG, "-v", "error", "-y", "-f", "lavfi", "-i",
                            "anullsrc=r=8000:cl=mono", "-t", "0.1", str(good)], check=True)
            bad.write_bytes(b"fLaC\x80\x00\x00\x22" + b"\x00" * 10)
            key = lambda file: str(file).replace("\\", "/").lower() if os.name == "nt" else str(file)
            previous = {"title": "Saved title", "artist": "Saved artist", "fingerprint": "older-reader"}
            state = Path(tmp) / "index.json"
            state.write_text(json.dumps({"roots": [str(folder)], "files": [str(bad)],
                                         "media": {key(bad): previous}, "added": {}}), encoding="utf-8")
            script = Path(tmp) / "scan.lua"
            script.write_text(HARNESS, encoding="utf-8")
            env = dict(os.environ, TEST_STATE=str(state), TEST_MUSIC=str(folder),
                       TEST_TEMP=tmp, TEST_MODULES=str(ROOT / "kairo-modules/system"))
            if os.name == "nt":
                env["TEST_SHELL_FAULT"] = "empty" if empty_shell else "property"
                if empty_shell:
                    env["TEST_HIDE_PATH_PROBE"] = "1"
            result = subprocess.run([MPV, "--no-config", "--idle=yes", "--vo=null", "--ao=null",
                                     "--script=" + str(script)], env=env, timeout=30)
            self.assertEqual(result.returncode, 1, "Unreadable metadata must still report an incomplete scan")
            index = json.loads(state.read_text(encoding="utf-8"))
            self.assertEqual({key(file) for file in index["files"]}, {key(good), key(bad)})
            self.assertEqual(index["media"][key(bad)], previous)
            if empty_shell:
                self.assertNotIn(key(good), index["media"])
            else:
                self.assertGreater(index["media"][key(good)]["duration"], 0)
                self.assertNotIn("title", index["media"][key(good)])


if __name__ == "__main__":
    unittest.main()
