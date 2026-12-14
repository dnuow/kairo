"""Exercise KAIRO's scanner with real mpv, FFmpeg, and a disposable music library."""
import json
from contextlib import ExitStack
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest

from runner_timeout import RunnerTimeout, retry_windows_timeout

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe" if os.name == "nt" else "mpv") or shutil.which("mpv")
FFMPEG = shutil.which("ffmpeg")

def native_media_tool(name):
    binary = Path(shutil.which(name))
    chocolatey = os.environ.get("ChocolateyInstall")
    if chocolatey and binary.parent.resolve() == (Path(chocolatey) / "bin").resolve():
        candidates = list((Path(chocolatey) / "lib/ffmpeg/tools").glob("*/bin/" + name + ".exe"))
        if len(candidates) != 1:
            raise AssertionError("Expected one installed " + name + " binary behind the Chocolatey shim")
        return candidates[0]
    return binary


def cleanup_runtime_tool(binary):
    # Windows can briefly retain a mapped executable after the scanner exits.
    # Retry just the disposable fixture copy, never the installed tool.
    for attempt in range(21):
        try:
            binary.unlink(missing_ok=True)
            return
        except PermissionError:
            if attempt == 20:
                raise
            time.sleep(.1)


def configure_runtime(tmp, name):
    binary_dir = Path(tmp) / "runtime 日本語 d'água [01]" / "bin"
    binary_dir.mkdir(parents=True)
    binary = binary_dir / (name + ".exe")
    shutil.copy2(native_media_tool(name), binary)
    (Path(tmp) / "kairo-runtime.json").write_text(
        json.dumps({"ffmpeg": str(binary_dir / "ffmpeg.exe")}), encoding="utf-8")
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
        print('WINDOWS TAG READER')
        local fault=[[function Get-KairoTestShell {throw 'Shell metadata reader unavailable'}
]]
        if os.getenv('TEST_SHELL_FAULT')=='property' or os.getenv('TEST_SHELL_FAULT')=='empty' or os.getenv('TEST_SHELL_FAULT')=='duration' then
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
            elseif os.getenv('TEST_SHELL_FAULT')=='duration' then
                fault=fault:gsub("throw 'Property reader failed'",
                    "if ($name -eq 'System.Media.Duration') {return 5000000}; return $null")
            end
        end
        code=fault..code:gsub('New%-Object %-ComObject Shell%.Application','Get-KairoTestShell')
        if os.getenv('TEST_HIDE_PATH_PROBE') then
            code=code:gsub('Get%-Command ffprobe%.exe %-ErrorAction SilentlyContinue','$null')
        end
        if os.getenv('TEST_HIDE_PATH_FFMPEG') then
            code=code:gsub('Get%-Command ffmpeg%.exe %-ErrorAction SilentlyContinue','$null')
        end
        if os.getenv('TEST_STALL_PROBE') then
            code=code:gsub('WaitForExit%(15000%)','WaitForExit(250)')
            code=code:gsub("Invoke%-KairoTagReader %$probe @%(.-%)",
                [[Invoke-KairoTagReader 'powershell.exe' @('-NoProfile','-NonInteractive','-Command','Start-Sleep -Seconds 30')]])
        end
        if os.getenv('TEST_PORTUGUESE_CULTURE') then
            code="[Threading.Thread]::CurrentThread.CurrentCulture=[Globalization.CultureInfo]::GetCultureInfo('pt-BR')\\n"..code
        end
        return original(code,callback)
    end
end
if os.getenv('TEST_NATIVE_MPV') then
    if os.getenv('TEST_SKIP_MUSIC') then prefs.library_read_tags='no' end
    local old_path=path
    path=function(p)
        if p:find('library-scan.lua',1,true) then return modules..'/assets/library-scan.lua' end
        return old_path(p)
    end
    _G.read=function() return {mpv=env('TEST_NATIVE_MPV')} end
    local async=mp.command_native_async
    mp.command_native_async=function(spec,callback)
        if spec.args[1]==env('TEST_NATIVE_MPV') then print('NATIVE BATCH')
        elseif spec.args[1]~='stat' then print('EXTERNAL READER') end
        return async(spec,callback)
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
if os.getenv('TEST_CAPTURE_POWERSHELL') then
    package.config=string.char(92)..package.config:sub(2)
    X.ps=function(code,callback)
        local f=assert(io.open(env('TEST_CAPTURE_POWERSHELL'),'wb'))
        assert(f:write(code));assert(f:close())
        mp.commandv('quit',0)
    end
    local function capture_when_idle(_,active)
        if not active then return end
        mp.unobserve_property(capture_when_idle)
        X.scan_tags({root..'/placeholder.flac'},1,'Captured scan command',false,true)
    end
    mp.observe_property('idle-active','bool',capture_when_idle)
else
    -- A cached/native scan can finish synchronously. Wait for the initial
    -- idle transition so mpv cannot consume our quit during initialization.
    local function scan_when_idle(_,active)
        if not active then return end
        mp.unobserve_property(scan_when_idle)
        X.scan(root)
    end
    mp.observe_property('idle-active','bool',scan_when_idle)
end
"""


@unittest.skipUnless(MPV and FFMPEG and shutil.which("ffprobe"), "requires mpv, ffmpeg and ffprobe")
class LibraryRescan(unittest.TestCase):
    def test_windows_scan_command_separates_manifest_assignment(self):
        for attempt in range(5):
            with self.subTest(attempt=attempt), tempfile.TemporaryDirectory() as tmp:
                script = Path(tmp) / "scan.lua"
                script.write_text(HARNESS, encoding="utf-8")
                captured = Path(tmp) / "scan.ps1"
                log = Path(tmp) / "mpv.log"
                env = dict(os.environ, TEST_STATE=str(Path(tmp) / "index.json"), TEST_MUSIC=tmp,
                           TEST_TEMP=tmp, TEST_MODULES=str(ROOT / "kairo-modules/system"),
                           TEST_CAPTURE_POWERSHELL=str(captured))
                try:
                    subprocess.run([MPV, "--no-config", "--idle=yes", "--vo=null", "--ao=null",
                                    "--osc=no", "--load-scripts=no", "--input-terminal=no", "--ytdl=no",
                                    "--load-stats-overlay=no", "--load-auto-profiles=no", "--load-console=no",
                                    "--log-file=" + str(log), "--script=" + str(script)],
                                   env=env, check=True, timeout=10)
                except subprocess.TimeoutExpired:
                    detail = log.read_text(encoding="utf-8", errors="replace") if log.is_file() else "<no mpv log>"
                    self.fail(f"Scanner capture timed out (output exists: {captured.exists()}):\n{detail[-6000:]}")
                command = captured.read_text(encoding="utf-8")
                self.assertRegex(command, r"(?m)^\$manifest='(?:[^']|'')+';\r?\n\$job=Get-Content")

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

    @unittest.skipUnless(os.name == "nt", "Windows runtime FFmpeg fallback")
    def test_runtime_ffmpeg_without_shell_or_probe(self):
        self.check_rescan(False, shell_fault="create", ffmpeg_fallback="runtime")

    @unittest.skipUnless(os.name == "nt", "Windows PATH FFmpeg fallback")
    def test_path_ffmpeg_without_shell_or_probe(self):
        self.check_rescan(False, shell_fault="property", ffmpeg_fallback="path")

    def check_rescan(self, posix_reader, shell_fault=None, bundled_probe=False, ffmpeg_fallback=None):
        with tempfile.TemporaryDirectory() as tmp, ExitStack() as cleanup:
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
                cleanup.callback(cleanup_runtime_tool, configure_runtime(tmp, "ffprobe"))
                env["TEST_HIDE_PATH_PROBE"] = "1"
            if ffmpeg_fallback:
                env["TEST_HIDE_PATH_PROBE"] = "1"
                env["TEST_PORTUGUESE_CULTURE"] = "1"
                if ffmpeg_fallback == "runtime":
                    cleanup.callback(cleanup_runtime_tool, configure_runtime(tmp, "ffmpeg"))
                    env["TEST_HIDE_PATH_FFMPEG"] = "1"

            def write_track(name, title, artist=None):
                args = [FFMPEG, "-v", "error", "-y", "-f", "lavfi", "-i",
                        "anullsrc=r=8000:cl=mono", "-t", "0.1"]
                if title is not None:
                    args.extend(["-metadata", "title=" + title])
                if artist:
                    args.extend(["-metadata", "artist=" + artist])
                if title is not None:
                    args.extend(["-metadata", "ALBUM=Album ; # = \\ 日本語",
                                 "-metadata", "TRACKNUMBER=2/11", "-metadata", "DISCNUMBER=1/2"])
                subprocess.run([*args, str(folder / name)], check=True)

            def scan():
                subprocess.run([MPV, "--no-config", "--idle=yes", "--vo=null", "--ao=null",
                                "--script=" + str(script)], env=env, check=True, timeout=30)
                return json.loads(state.read_text(encoding="utf-8"))

            original_title = " Original 日本語 á = # ; \\\nsecond line "
            write_track("01.flac", original_title, "Original artist")
            write_track("02.flac", "Second")
            write_track("03.flac", None)
            # A leading ID3 tag requires the external reader. Keep testing
            # tool discovery and mixed batches alongside ordinary FLACs.
            wrapped = folder / "wrapped.flac"
            wrapped.write_bytes(b"ID3\x04\x00\x00\x00\x00\x00\x00" + (folder / "01.flac").read_bytes())
            if ffmpeg_fallback:
                unknown_duration = bytearray((folder / "01.flac").read_bytes())
                unknown_duration[21] &= 0xF0
                unknown_duration[22:26] = b"\x00" * 4
                (folder / "unknown-duration.flac").write_bytes(unknown_duration)
                subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i",
                                "anullsrc=r=8000:cl=mono", "-t", "0.1", "-metadata:s:a:0",
                                "TITLE=Stream title", "-metadata:s:a:0", "ARTIST=Stream artist",
                                str(folder / "stream.ogg")], check=True)
                cover = Path(tmp) / "cover.png"
                subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "color=c=red:s=16x16",
                                "-frames:v", "1", str(cover)], check=True)
                subprocess.run([FFMPEG, "-v", "error", "-i", str(folder / "01.flac"), "-i", str(cover),
                                "-map", "0:a", "-map", "1:v", "-c", "copy", "-disposition:v", "attached_pic",
                                str(folder / "covered.flac")], check=True)
                chapters = Path(tmp) / "chapters.txt"
                chapters.write_text(";FFMETADATA1\ntitle=Global title\n[CHAPTER]\n"
                                    "TIMEBASE=1/1000\nSTART=0\nEND=100\ntitle=Chapter title\n", encoding="utf-8")
                subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "anullsrc=r=8000:cl=mono",
                                "-i", str(chapters), "-map", "0:a:0", "-map_metadata", "1",
                                "-map_chapters", "1", "-t", "0.1", "-c:a", "aac",
                                str(folder / "chapters.m4a")], check=True)
            def key(p):
                return p.replace("\\", "/").lower() if os.name == "nt" else p

            first, second = (key(str(folder / name)) for name in ("01.flac", "02.flac"))
            if os.name != "nt":
                write_track("02.FLAC", "Case-distinct file")
            index = scan()
            if os.name != "nt":
                self.assertEqual(index["media"][str(folder / "02.FLAC")]["title"], "Case-distinct file")
            self.assertEqual(index["media"][first]["title"], original_title)
            self.assertEqual(index["media"][first]["artist"], "Original artist")
            self.assertEqual(index["media"][first]["album"], "Album ; # = \\ 日本語")
            self.assertEqual(index["media"][first]["track"], "2/11")
            self.assertEqual(index["media"][first]["disc"], "1/2")
            untagged = key(str(folder / "03.flac"))
            self.assertIn(untagged, [key(file) for file in index["files"]])
            self.assertNotIn("title", index["media"][untagged])
            self.assertGreater(index["media"][untagged]["duration"], 0)
            self.assertFalse(index["media"][untagged]["has_art"])
            if ffmpeg_fallback:
                self.assertAlmostEqual(index["media"][untagged]["duration"], 0.1, places=2)
                unknown = index["media"][key(str(folder / "unknown-duration.flac"))]
                self.assertEqual(unknown["title"], original_title)
                self.assertNotIn("duration", unknown)
                stream = index["media"][key(str(folder / "stream.ogg"))]
                self.assertEqual(stream["title"], "Stream title")
                self.assertEqual(stream["artist"], "Stream artist")
                self.assertTrue(index["media"][key(str(folder / "covered.flac"))]["has_art"])
                self.assertEqual(index["media"][key(str(folder / "chapters.m4a"))]["title"], "Global title")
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
                self.assertIn(":flac-v1", index["media"][first]["fingerprint"])
                first = key(str(wrapped))
                previous = index["media"][first]["fingerprint"]
                suffix = ":ffmpeg-v2" if ffmpeg_fallback else ":ffprobe-v8"
                self.assertTrue(previous.endswith(suffix))
                old_suffix = ":windows-v5" if ffmpeg_fallback else ":ffprobe-v6"
                index["media"][first]["fingerprint"] = previous.removesuffix(suffix) + old_suffix
                index["media"][first]["title"] = "Legacy cached title"
                state.write_text(json.dumps(index), encoding="utf-8")
                index = scan()
                self.assertEqual(index["media"][first]["title"], original_title)
                self.assertEqual(index["media"][first]["fingerprint"], previous)

    @unittest.skipUnless(os.name == "nt", "Windows FLAC recovery")
    @retry_windows_timeout
    def test_flac_recovery_without_windows_readers(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp) / "music"
            folder.mkdir()
            state = Path(tmp) / "index.json"
            good = folder / "01 - sample.flac"
            cover = Path(tmp) / "cover.png"
            subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "color=c=red:s=16x16",
                            "-frames:v", "1", str(cover)], check=True)
            subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo",
                            "-i", str(cover), "-map", "0:a", "-map", "1:v", "-t", "1", "-c:v", "copy",
                            "-disposition:v", "attached_pic", "-metadata", "TITLE=Olá 日本語",
                            "-metadata", "ARTIST=Band", "-metadata", "ALBUM=Album",
                            "-metadata", "TRACKNUMBER=1/12", "-metadata", "DATE=2014",
                            "-metadata", "UNSYNCEDLYRICS=line one\nline two", str(good)], check=True)
            script = Path(tmp) / "scan.lua"
            script.write_text(HARNESS.replace("if X.scan_busy then return end",
                                               "if X.scan_busy then return end;print(msg)"), encoding="utf-8")
            env = dict(os.environ, TEST_STATE=str(state), TEST_MUSIC=str(folder),
                       TEST_TEMP=tmp, TEST_MODULES=str(ROOT / "kairo-modules/system"),
                       TEST_SHELL_FAULT="create", TEST_HIDE_PATH_PROBE="1", TEST_HIDE_PATH_FFMPEG="1")
            command = [MPV, "--no-config", "--idle=yes", "--vo=null", "--ao=null", "--script=" + str(script)]
            for pass_number in (1, 2):
                try:
                    proc = subprocess.run(command, env=env, timeout=45, check=True, capture_output=True)
                except subprocess.TimeoutExpired as error:
                    if b"WINDOWS TAG READER" in (error.stdout or b"") + (error.stderr or b""):
                        self.fail("FLAC scan unexpectedly started the Windows tag reader")
                    raise RunnerTimeout(f"FLAC scan {pass_number} exceeded 45 seconds") from None
                self.assertNotIn(b"WINDOWS TAG READER", proc.stdout + proc.stderr)
            tags = json.loads(state.read_bytes())["media"][good.as_posix().lower()]
            self.assertEqual((tags["title"], tags["artist"], tags["album"], tags["track"], tags["year"]),
                             ("Olá 日本語", "Band", "Album", "1/12", "2014"))
            self.assertTrue(tags["has_art"])
            self.assertIn(":flac-v1", tags["fingerprint"])
            self.assertAlmostEqual(tags["duration"], 1, places=2)
            (folder / "broken.flac").write_bytes(b"fLaC\x00\x00\x00\x22")
            proc = subprocess.run(command, env=env, timeout=20, capture_output=True)
            self.assertEqual(proc.returncode, 1)
            self.assertIn(b"WINDOWS TAG READER", proc.stdout + proc.stderr)
            self.assertIn(b"broken.flac", proc.stdout + proc.stderr)
            rescanned = json.loads(state.read_bytes())["media"][good.as_posix().lower()]
            # The short-lived same-second fingerprint can settle between scans.
            self.assertIn(":flac-v1", rescanned.pop("fingerprint"))
            tags.pop("fingerprint")
            self.assertEqual(rescanned, tags)

    def test_native_mixed_library(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            folder = root / "music 日本語"
            folder.mkdir()
            script = root / "scan.lua"
            state = root / "state.json"
            script.write_text(HARNESS, encoding="utf-8")
            env = dict(os.environ, TEST_STATE=str(state), TEST_MUSIC=str(folder), TEST_TEMP=tmp,
                       TEST_MODULES=str(ROOT / "kairo-modules/system"), TEST_NATIVE_MPV=MPV)
            command = [MPV, "--no-config", "--idle=yes", "--vo=null", "--ao=null", "--script=" + str(script)]

            def generate(name, source, *args):
                target = folder / name
                subprocess.run([FFMPEG, "-y", "-v", "error", "-f", "lavfi", "-i", source,
                                *args, "-metadata", "title=Olá 日本語", "-metadata", "artist=Artist",
                                "-metadata", "album=Album", "-metadata", "track=2/7", str(target)], check=True)
                os.utime(target, (1600000000, 1600000000))

            def scan(expected, **extra):
                result = subprocess.run(command, env=dict(env, **extra), capture_output=True, timeout=30)
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, 0, output[-1500:])
                self.assertEqual(output.count(b"NATIVE BATCH"), expected)
                self.assertNotIn(b"EXTERNAL READER", output)
                return {Path(k).name: v for k, v in json.loads(state.read_bytes())["media"].items()}

            for ext in ("wav", "m4a", "flac", "mka"):
                generate("song." + ext, "sine=duration=1")
            generate("song.mp3", "sine=duration=1", "-f", "lavfi", "-i", "color=red:s=16x16:d=0.04",
                     "-map", "0:a", "-map", "1:v", "-c:v", "png", "-threads", "1", "-disposition:v", "attached_pic")
            for ext in ("mp4", "mkv"):
                generate("show s01e02." + ext, "color=blue:s=160x120:d=2", "-c:v", "mpeg4")
            media = scan(1)
            self.assertEqual(len(media), 7)
            for name, tags in media.items():
                if name.startswith("show"):
                    self.assertNotIn("title", tags)
                    self.assertAlmostEqual(tags["duration"], 2, delta=.1)
                else:
                    self.assertEqual((tags["title"], tags["artist"], tags["album"], tags["track"]),
                                     ("Olá 日本語", "Artist", "Album", "2/7"))
                    self.assertEqual(tags["has_art"], name.endswith("mp3"))
                    self.assertAlmostEqual(tags["duration"], 1, delta=.1)
            self.assertEqual(media, scan(0))
            generate("song.wav", "sine=duration=2")
            changed = scan(1)
            self.assertAlmostEqual(changed["song.wav"]["duration"], 2, delta=.1)
            self.assertEqual(changed["song.mp3"], media["song.mp3"])
            state.unlink()
            self.assertEqual(set(scan(1, TEST_SKIP_MUSIC="yes")), {"show s01e02.mp4", "show s01e02.mkv"})

    def test_failed_tags_keep_files_and_previous_metadata(self):
        self.check_failed_tags(False)

    @unittest.skipUnless(os.name == "nt", "Windows partial tag coverage")
    def test_stalled_probe_preserves_partial_tags_and_retries(self):
        with tempfile.TemporaryDirectory(prefix="kairo-partial-tags-") as tmp:
            root = Path(tmp)
            folder = root / "music"
            folder.mkdir()
            track = folder / "track.wav"
            subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i", "anullsrc=r=8000:cl=mono",
                            "-t", "0.1", "-metadata", "title=Recovered", str(track)], check=True)
            key = str(track).replace("\\", "/").lower()
            state = root / "index.json"
            state.write_text(json.dumps({"roots": [str(folder)], "files": [str(track)], "added": {},
                                         "media": {key: {"title": "Cached", "album": "Saved album",
                                                         "fingerprint": "legacy"}}}), encoding="utf-8")
            script = root / "scan.lua"
            script.write_text(HARNESS, encoding="utf-8")
            env = dict(os.environ, TEST_STATE=str(state), TEST_MUSIC=str(folder), TEST_TEMP=tmp,
                       TEST_MODULES=str(ROOT / "kairo-modules/system"), TEST_SHELL_FAULT="duration",
                       TEST_HIDE_PATH_FFMPEG="1")
            command = [MPV, "--no-config", "--idle=yes", "--vo=null", "--ao=null", "--script=" + str(script)]
            result = subprocess.run(command, env=dict(env, TEST_STALL_PROBE="1"), timeout=15)
            self.assertEqual(result.returncode, 1)
            partial = json.loads(state.read_text(encoding="utf-8"))["media"][key]
            self.assertEqual((partial["title"], partial["album"], partial["duration"]), ("Cached", "Saved album", .5))
            self.assertNotIn("fingerprint", partial)
            subprocess.run(command, env=env, timeout=15, check=True)
            resolved = json.loads(state.read_text(encoding="utf-8"))["media"][key]
            self.assertEqual(resolved["title"], "Recovered")
            self.assertTrue(resolved["fingerprint"].endswith(":ffprobe-v8"))

    @unittest.skipUnless(os.name == "nt", "Windows empty Shell property handling")
    def test_empty_shell_properties_do_not_replace_cached_metadata(self):
        self.check_failed_tags(True)

    @unittest.skipUnless(os.name == "nt", "Windows FFmpeg failure handling")
    def test_failed_ffmpeg_keeps_files_and_previous_metadata(self):
        self.check_failed_tags(False, ffmpeg_fallback=True)

    def check_failed_tags(self, empty_shell, ffmpeg_fallback=False):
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
                    env["TEST_HIDE_PATH_FFMPEG"] = "1"
                elif ffmpeg_fallback:
                    configure_runtime(tmp, "ffmpeg")
                    env["TEST_HIDE_PATH_PROBE"] = "1"
                    env["TEST_HIDE_PATH_FFMPEG"] = "1"
            result = subprocess.run([MPV, "--no-config", "--idle=yes", "--vo=null", "--ao=null",
                                     "--script=" + str(script)], env=env, timeout=30, capture_output=True,
                                    text=True, encoding="utf-8", errors="replace")
            self.assertEqual(result.returncode, 1, "Unreadable metadata must still report an incomplete scan")
            self.assertNotIn("KAIRO music tag batch failed", result.stdout + result.stderr)
            index = json.loads(state.read_text(encoding="utf-8"))
            self.assertEqual({key(file) for file in index["files"]}, {key(good), key(bad)})
            self.assertEqual(index["media"][key(bad)], previous)
            self.assertGreater(index["media"][key(good)]["duration"], 0)
            self.assertNotIn("title", index["media"][key(good)])


if __name__ == "__main__":
    unittest.main()
