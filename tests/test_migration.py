"""Real filesystem tests for the 0.6.9 > system-layout transition.

Set LUA and PWSH to executables when they are not on PATH. PowerShell on Linux
tests actual script flow, but cannot establish Windows sharing/rename behavior.
All writes, fault injection, installer data and mocked commands stay in temp dirs.
"""
from __future__ import annotations

import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
MODULE = "kairo-modules/system/"
LEGACY = "kairo-modules/r6.5-system/"
PS = os.environ.get("PWSH") or shutil.which("pwsh") or shutil.which("powershell.exe")
LUA = os.environ.get("LUA") or shutil.which("lua5.4") or shutil.which("lua")
VERSION = (ROOT / "VERSION").read_text().strip()


def write_files(root, files):
    for name, data in files.items():
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)


def fixture_payload(legacy=False):
    prefix = LEGACY if legacy else MODULE
    files = {
        "scripts/kairo.lua": b"local modules = {\n 'core/bootstrap',\n 'core/other',\n}\n",
        prefix + "core/bootstrap.lua": f"KAIRO_VERSION = '{VERSION}'\n".encode(),
        prefix + "core/other.lua": b"-- complete module\n",
        prefix + "settings/descriptions_data.lua": b"return {}\n",
        prefix + "locales/pt_help.lua": b"return {}\n",
        prefix + "assets/kairo-tray.exe": b"native tray fixture\n",
        prefix + "assets/kairo-sound.exe": b"native sound fixture\n",
        prefix + "assets/apply-update.ps1": b"# helper\n",
        prefix + "assets/apply-update.sh": b"#!/bin/bash\n",
    }
    if legacy:
        files[prefix + ".kairo-system-bridge"] = (VERSION + "\n").encode()
    return files


def actual_payload(legacy=False):
    result = {"scripts/kairo.lua": (ROOT / "scripts/kairo.lua").read_bytes()}
    for path in (ROOT / MODULE).rglob("*"):
        if path.is_file():
            name = path.relative_to(ROOT).as_posix()
            if legacy:
                name = name.replace(MODULE, LEGACY, 1)
            result[name] = path.read_bytes()
    if legacy:
        result[LEGACY + ".kairo-system-bridge"] = (VERSION + "\n").encode()
    return result


def archive(path, files, extra=()):
    with tarfile.open(path, "w:gz", format=tarfile.PAX_FORMAT) as tar:
        for name in ("./", "./scripts/", "./kairo-modules/"):
            item = tarfile.TarInfo(name)
            item.type = tarfile.DIRTYPE
            item.mode = 0o755
            tar.addfile(item)
        for name, data in files.items():
            item = tarfile.TarInfo(name)
            item.size = len(data)
            item.mode = 0o644
            tar.addfile(item, io.BytesIO(data))
        for item, data in extra:
            if data is not None:
                item.size = len(data)
            tar.addfile(item, io.BytesIO(data) if data is not None else None)


class Fixture(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="kairo-migration-test-")
        self.root = Path(self.temporary.name)
        self.config = self.root / "config [one] 日本 ' $"
        self.config.mkdir()
        write_files(self.config, {
            "scripts/kairo.lua": b"old loader\n",
            MODULE + "core/bootstrap.lua": b"old canonical module\n",
            LEGACY + "core/bootstrap.lua": b"old legacy module\n",
            "kairo-runtime.json": b'{"version":"0.6.9","variant":"lite","mpv":"custom/mpv","extra":42}\n',
            "mpv.conf": b"keep custom config\r\n",
            "input.conf": b"keep custom keybinds\r\n",
            "kairo-prefs.json": b'{"language":"Japanese only"}\n',
            "kairo-history.json": b"[123]\n",
            "kairo-playlists.json": b'["saved playlist"]\n',
            "fonts/user.ttf": b"user font\n",
            "scripts/other.lua": b"unrelated script\n",
            "kairo-modules/other/user.bin": b"unrelated module\n",
            "kairo-modules/r5.9-navigation/assets/icons/keep.bin": b"asset bank\n",
        })
        self.before = self.live_files()
        self.payload = self.root / "payload [one] 日本 ' $"
        self.payload.mkdir()
        self.archive = self.root / "patch [one] 日本 ' $.tar.gz"

    def tearDown(self):
        self.temporary.cleanup()

    def live_files(self):
        return {p.relative_to(self.config).as_posix(): p.read_bytes()
                for p in self.config.rglob("*") if p.is_file()
                and "kairo-update-backups" not in p.relative_to(self.config).parts
                and not p.relative_to(self.config).parts[0].startswith(".kairo-")}

    def assert_preserved(self, runtime_changes=False):
        for name, data in self.before.items():
            if name == "scripts/kairo.lua" or name.startswith((MODULE, LEGACY)):
                continue
            if name == "kairo-runtime.json" and runtime_changes:
                runtime = json.loads((self.config / name).read_text())
                self.assertEqual(runtime, {**json.loads(data), "version": VERSION})
            else:
                self.assertEqual((self.config / name).read_bytes(), data, name)

    def assert_rejected(self, result):
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.live_files(), self.before, result.stderr)
        self.assertFalse((self.config / ".kairo-update.lock").exists(), result.stderr)
        self.assertFalse(list(self.config.glob(".kairo-update.*")), result.stderr)


class HelperCases:
    def test_same_version_rejects_older_build_but_allows_repair(self):
        name = MODULE + "build-info.json"
        current = json.dumps({"version": VERSION, "source_epoch": 200}).encode()
        write_files(self.config, {name: current})
        files = fixture_payload()
        files[name] = json.dumps({"version": VERSION, "source_epoch": 100}).encode()
        write_files(self.payload, files)
        result = self.run_helper(payload=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("[OLDER_BUILD]", result.stderr)
        self.assertEqual((self.config / name).read_bytes(), current)
        (self.payload / name).write_bytes(current)
        result = self.run_helper(payload=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_canonical_pc_payload_preserves_user_files_and_backups(self):
        files = actual_payload()
        write_files(self.payload, files)
        result = self.run_helper(payload=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_preserved(self.windows)
        for name, data in files.items():
            self.assertEqual((self.config / name).read_bytes(), data, name)
        self.assertFalse((self.config / LEGACY).exists())
        self.assertFalse((self.config / ".kairo-update.lock").exists())
        self.assertFalse(list(self.config.glob(".kairo-update.*")))
        backups = list((self.config / "kairo-update-backups").iterdir())
        self.assertEqual(len(backups), 1)
        for rel, old in (("system/core/bootstrap.lua", b"old canonical module\n"),
                         ("r6.5-system/core/bootstrap.lua", b"old legacy module\n"),
                         ("kairo.lua", b"old loader\n")):
            self.assertEqual((backups[0] / rel).read_bytes(), old)

    def test_actual_bridge_archive_installs_canonical_directly(self):
        archive(self.archive, actual_payload(legacy=True))
        result = self.run_helper()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_preserved(self.windows)
        for name, data in actual_payload().items():
            self.assertEqual((self.config / name).read_bytes(), data, name)
        self.assertFalse((self.config / LEGACY).exists())
        self.assertFalse((self.config / MODULE / ".kairo-system-bridge").exists())
        self.assertFalse((self.config / ".kairo-update.lock").exists())
        self.assertFalse(list(self.config.glob(".kairo-update.*")))

    def test_wrong_version_and_missing_marker_are_rejected(self):
        files = fixture_payload(legacy=True)
        archive(self.archive, files)
        self.assert_rejected(self.run_helper(expected="9.9.9"))
        files.pop(LEGACY + ".kairo-system-bridge")
        archive(self.archive, files)
        self.assert_rejected(self.run_helper())

    def test_every_required_file_is_preflighted(self):
        files = fixture_payload()
        for name in files:
            with self.subTest(missing=name):
                archive(self.archive, {p: data for p, data in files.items() if p != name})
                self.assert_rejected(self.run_helper())

    def test_truncated_archive_links_traversal_and_case_aliases(self):
        archive(self.archive, fixture_payload())
        self.archive.write_bytes(self.archive.read_bytes()[:100])
        self.assert_rejected(self.run_helper())
        for name, kind, link in (("../escaped.txt", tarfile.REGTYPE, ""),
                                 (MODULE + "link", tarfile.SYMTYPE, "../../outside"),
                                 (MODULE + "hard", tarfile.LNKTYPE, "scripts/kairo.lua"),
                                 (MODULE + "core/BOOTSTRAP.lua", tarfile.REGTYPE, "")):
            with self.subTest(name=name):
                item = tarfile.TarInfo(name)
                item.type = kind
                item.linkname = link
                archive(self.archive, fixture_payload(), [(item, b"extra" if kind == tarfile.REGTYPE else None)])
                self.assert_rejected(self.run_helper())
        self.assertFalse((self.root / "escaped.txt").exists())

    def test_abandoned_lock_recovers(self):
        lock = self.config / ".kairo-update.lock"
        lock.write_text("a" * 32 if self.windows else "bash-99999999-12-34\n")
        archive(self.archive, fixture_payload())
        result = self.run_helper()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(lock.exists())
        self.assert_preserved(self.windows)

    def test_interrupted_commit_recovers_before_invalid_download(self):
        suffix = "-" + "b"*32 if self.windows else ".abc12345"
        saved = self.config / "kairo-update-backups" / ("update-" + VERSION + suffix)
        saved.mkdir(parents=True)
        (saved / ".pending").touch()
        (self.config / MODULE).rename(saved / "system")
        (self.config / "scripts/kairo.lua").rename(saved / "kairo.lua")
        write_files(self.config, {MODULE + "core/bootstrap.lua": b"incomplete install"})
        self.archive.write_bytes(b"bad archive")
        result = self.run_helper()
        self.assert_rejected(result)
        self.assertFalse((saved / ".pending").exists())
        self.assertEqual((saved / "interrupted-system/core/bootstrap.lua").read_bytes(), b"incomplete install")

    def test_active_lock_is_preserved(self):
        archive(self.archive, fixture_payload())
        lock = self.config / ".kairo-update.lock"
        if self.windows:
            lock.write_text("d"*32)
        else:
            lock.write_text(f"bash-{os.getpid()}-1-2\n")
        with lock.open("rb") as handle:
            if self.windows and os.name != "nt":
                import fcntl
                fcntl.flock(handle, fcntl.LOCK_EX)
            result = self.run_helper()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("UPDATE_LOCK", result.stderr)
        self.assertTrue(lock.exists())
        self.assertEqual(self.live_files(), self.before)

    def test_existing_lock_is_preserved(self):
        lock = self.config / ".kairo-update.lock"
        lock.write_text("another owner")
        archive(self.archive, fixture_payload())
        result = self.run_helper()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(lock.read_text(), "another owner")
        self.assertEqual(self.live_files(), self.before)

    def test_closed_guard_does_not_mutate_or_kill(self):
        write_files(self.payload, fixture_payload())
        result = self.run_helper(payload=True, running=True)
        self.assertIn('Close mpv', result.stderr)
        self.assert_rejected(result)

    def test_each_commit_move_failure_restores_previous_files(self):
        archive(self.archive, fixture_payload())
        for move in range(1, self.commit_moves + 1):
            with self.subTest(move=move):
                result = self.run_helper(fail_moves=str(move))
                self.assertIn('Simulated locked move', result.stderr)
                self.assert_rejected(result)

    def test_blocked_restore_keeps_backups_and_staging(self):
        archive(self.archive, fixture_payload())
        result = self.run_helper(fail_moves=f"{self.commit_moves},{self.commit_moves + 1}")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("restor", result.stderr.lower())
        self.assertTrue(list(self.config.glob(".kairo-update.*")), result.stderr)
        self.assertTrue(list((self.config / "kairo-update-backups").glob("*/system/core/bootstrap.lua")))
        self.assert_preserved()


@unittest.skipUnless(os.name != "nt" and shutil.which("bash"), "Bash/GNU environment unavailable")
class BashHelpers(HelperCases, Fixture):
    windows = False
    commit_moves = 5

    def run_helper(self, payload=False, expected=VERSION, fail_moves="", running=False):
        env = os.environ.copy()
        mockbin = self.root / "mockbin"
        mockbin.mkdir(exist_ok=True)
        if fail_moves:
            counter = self.root / "move-count"
            counter.write_text("0")
            env.update(KAIRO_TEST_MV=shutil.which("mv"), KAIRO_TEST_COUNTER=str(counter), KAIRO_TEST_FAIL="," + fail_moves + ",")
            (mockbin / "mv").write_text('''#!/usr/bin/env bash
n=$(cat "$KAIRO_TEST_COUNTER"); n=$((n+1)); printf '%s' "$n" > "$KAIRO_TEST_COUNTER"
case "$KAIRO_TEST_FAIL" in *",$n,"*) echo 'Simulated locked move' >&2; exit 99 ;; esac
exec "$KAIRO_TEST_MV" "$@"
''')
            (mockbin / "mv").chmod(0o755)
        elif (mockbin / "mv").exists():
            (mockbin / "mv").unlink()
        (mockbin / "pgrep").write_text("#!/bin/sh\nexit " + ("0\n" if running else "1\n"))
        (mockbin / "pgrep").chmod(0o755)
        env["PATH"] = str(mockbin) + os.pathsep + env["PATH"]
        args = ["bash", str(ROOT / MODULE / "assets/apply-update.sh"),
                "--payload" if payload else "--archive", str(self.payload if payload else self.archive),
                "--config-dir", str(self.config), "--expected-version", expected]
        if running:
            args.append("--require-closed")
        return subprocess.run(args, env=env, capture_output=True, text=True, timeout=30)


@unittest.skipUnless(PS, "PowerShell unavailable; set PWSH for actual script tests")
class PowerShellHelpers(HelperCases, Fixture):
    windows = True
    commit_moves = 7

    def test_interrupted_commit_recovers_before_invalid_download(self):
        # Create a real generation receipt before changing the synthetic live files.
        token = "b" * 32
        saved = self.config / "kairo-update-backups" / ("update-" + VERSION + "-" + token)
        saved.mkdir(parents=True)
        staged = self.config / (".kairo-update." + token)
        write_files(staged / "payload", fixture_payload())
        write_files(staged, {"kairo-runtime.json": json.dumps({"version": VERSION}).encode()})
        helper = ROOT / MODULE / "assets/apply-update.ps1"
        receipt_writer = self.root / "write-receipt.ps1"
        receipt_writer.write_text(r'''param($Helper, $Config, $Backup, $Stage, $Token)
$ErrorActionPreference = 'Stop'
. $Helper -PayloadRoot $Config -ConfigDir $Config
$parts = @(
    @{Live=(Join-Path $Config 'kairo-modules/system'); Backup=(Join-Path $Backup 'system'); New=(Join-Path $Stage 'payload/kairo-modules/system')},
    @{Live=(Join-Path $Config 'kairo-modules/r6.5-system'); Backup=(Join-Path $Backup 'r6.5-system'); New=''},
    @{Live=(Join-Path $Config 'scripts/kairo.lua'); Backup=(Join-Path $Backup 'kairo.lua'); New=(Join-Path $Stage 'payload/scripts/kairo.lua')},
    @{Live=(Join-Path $Config 'kairo-runtime.json'); Backup=(Join-Path $Backup 'kairo-runtime.json'); New=(Join-Path $Stage 'kairo-runtime.json')}
)
Write-KairoRecoveryReceipt $Backup $Token $parts
Write-KairoRecoveryFile (Join-Path $Backup '.pending') ([Text.Encoding]::ASCII.GetBytes('rollback'))
''', encoding="utf-8")
        subprocess.run([PS, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(receipt_writer),
                        str(helper), str(self.config), str(saved), str(staged), token],
                       check=True, capture_output=True, text=True, timeout=20)
        (self.config / MODULE).rename(saved / "system")
        (self.config / "scripts/kairo.lua").rename(saved / "kairo.lua")
        (staged / "payload" / MODULE).rename(self.config / MODULE)
        self.archive.write_bytes(b"bad archive")
        result = self.run_helper()
        self.assertIn("restored an interrupted update", result.stdout)
        self.assert_rejected(result)
        self.assertTrue((saved / "generation.json").is_file())
        self.assertFalse((saved / ".pending").exists())
        self.assertFalse((saved / ".cleanup.todo").exists())
        self.assertFalse((saved / "interrupted-system").exists())

    def test_interrupted_legacy_without_receipt_preserves_unknown_files(self):
        token = "c" * 32
        saved = self.config / "kairo-update-backups" / ("update-" + VERSION + "-" + token)
        saved.mkdir(parents=True)
        write_files(saved, {".pending": b"rollback"})
        (self.config / MODULE).rename(saved / "system")
        (self.config / "scripts/kairo.lua").rename(saved / "kairo.lua")
        write_files(self.config, {MODULE + "core/bootstrap.lua": b"unknown partial install"})
        staged = self.config / (".kairo-update." + token)
        write_files(staged, {"payload/unverified.bin": b"unknown staging bytes"})
        self.archive.write_bytes(b"bad archive")

        def evidence_files():
            return {p.relative_to(self.config).as_posix(): p.read_bytes()
                    for base in (saved, staged) for p in base.rglob("*") if p.is_file()}

        before, evidence = self.live_files(), evidence_files()
        result = self.run_helper()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("[RESTORE_FAILED]", result.stderr)
        self.assertIn("no generation receipt", result.stderr)
        self.assertEqual(self.live_files(), before)
        self.assertEqual(evidence_files(), evidence)
        self.assertFalse((self.config / ".kairo-update.lock").exists())

    @unittest.skipUnless(os.name == "nt", "Windows file sharing semantics")
    def test_process_death_releases_lock(self):
        script = self.root / "interruption.ps1"
        script.write_text(r'''param($Helper, $Config)
. $Helper -PayloadRoot $Config -ConfigDir $Config
$previous = ''
$handle = Enter-KairoUpdate (Join-Path $Config '.kairo-update.lock') ([ref]$previous)
[Console]::Out.WriteLine('owned')
[Console]::Out.Flush()
Start-Sleep -Seconds 30
''', encoding='ascii')
        archive(self.archive, fixture_payload())
        with subprocess.Popen([PS, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
                               str(script), str(ROOT / MODULE / 'assets/apply-update.ps1'),
                               str(self.config)], stdout=subprocess.PIPE, text=True) as proc:
            try:
                self.assertEqual(proc.stdout.readline().strip(), 'owned')
                result = self.run_helper()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('UPDATE_LOCK', result.stderr)
            finally:
                proc.kill()
                proc.wait(timeout=10)
        self.assertFalse((self.config / '.kairo-update.lock').exists())
        result = self.run_helper()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_preserved(True)

    @unittest.skipUnless(os.name == "nt", "Windows file sharing semantics")
    def test_locked_module_retries_and_reports_busy(self):
        script = self.root / "lock-test.ps1"
        script.write_text(r'''param($Helper, $Config)
. $Helper -PayloadRoot $Config -ConfigDir $Config
$source = Join-Path $Config 'kairo-modules/system'
$target = Join-Path $Config 'moved'
$file = [IO.File]::OpenRead((Join-Path $source 'core/bootstrap.lua'))
function Start-Sleep($Milliseconds) {
    $script:attempts++
    if ($script:release) { $file.Dispose() }
}
try {
    $script:release = $false
    $script:attempts = 0
    try { Move-KairoPath $source $target; throw 'unexpected success' }
    catch { if ($_.Exception.Message -notmatch 'FILES_BUSY') { throw } }
    if ($script:attempts -ne 6) { throw 'retry limit' }
    $script:release = $true
    Move-KairoPath $source $target
    if (-not [IO.Directory]::Exists($target)) { throw 'retry failed' }
} finally { $file.Dispose() }
''', encoding="ascii")
        subprocess.run([PS, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script,
                        ROOT / MODULE / "assets/apply-update.ps1", self.config], check=True, timeout=20)

    def run_helper(self, payload=False, expected=VERSION, fail_moves="", running=False):
        helper = ROOT / MODULE / "assets/apply-update.ps1"
        args = [PS, "-NoProfile", "-ExecutionPolicy", "Bypass", "-File"]
        if fail_moves or running:
            harness = self.root / "fault-harness.ps1"
            harness.write_text(r'''param($Helper, $PayloadRoot, $Archive, $ConfigDir, $ExpectedVersion, $FailMoves, $Running)
$request = @{Payload=$PayloadRoot; Archive=$Archive; Config=$ConfigDir; Expected=$ExpectedVersion}
. $Helper -PayloadRoot $ConfigDir -ConfigDir $ConfigDir
$script:originalMove = (Get-Command Move-KairoPath).ScriptBlock
$script:moveCount = 0
$script:failAt = @($FailMoves.Split(',') | Where-Object { $_ } | ForEach-Object { [int]$_ })
function Move-KairoPath($Source, $Destination) {
    $script:moveCount++
    if ($script:moveCount -in $script:failAt) { throw 'Simulated locked move' }
    & $script:originalMove $Source $Destination
}
if ($Running -eq 'yes') { function Get-Process { [pscustomobject]@{ ProcessName='mpv' } } }
try { Invoke-KairoUpdate $request.Payload $request.Archive $request.Config $request.Expected ($Running -eq 'yes'); exit 0 }
catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }
''', encoding="utf-8")
            args += [str(harness), "-Helper", str(helper), "-FailMoves", fail_moves, "-Running", "yes" if running else "no"]
            # Dot sourcing binds the helper's mandatory Payload parameter; the
            # harness then calls the actual operation with just one input kind.
            args += ["-PayloadRoot", str(self.payload) if payload else ""]
            if not payload:
                args += ["-Archive", str(self.archive)]
        else:
            args += [str(helper), "-PayloadRoot" if payload else "-Archive", str(self.payload if payload else self.archive)]
        args += ["-ConfigDir", str(self.config), "-ExpectedVersion", expected]
        return subprocess.run(args, capture_output=True, text=True, errors="replace", timeout=30)

    def test_bad_utf8_and_invalid_runtime_do_not_replace_app(self):
        files = fixture_payload()
        files[MODULE + "core/other.lua"] = b"-- bad UTF-8 \xff\n"
        archive(self.archive, files)
        self.assert_rejected(self.run_helper())
        (self.config / "kairo-runtime.json").write_text("[1,2]")
        self.before = self.live_files()
        archive(self.archive, fixture_payload())
        self.assert_rejected(self.run_helper())


@unittest.skipUnless(LUA and os.name != "nt", "Lua/POSIX fixture environment unavailable")
class LoaderMigration(Fixture):
    def run_loader(self, fail_move=0):
        harness = self.root / "loader-harness.lua"
        harness.write_text(r'''local cfg, loader, fail_at = arg[1], arg[2], tonumber(arg[3])
local function quote(s) return "'"..s:gsub("'", "'\\''").."'" end
local function exists(p)
    local ok = os.execute('test -e '..quote(p))
    return ok == true or ok == 0
end
package.loaded.mp = {command_native=function(argv) return (argv[2]:gsub('^~~/', cfg..'/')) end}
package.loaded['mp.utils'] = {getpid=function() return 12345 end, file_info=function(p) return exists(p) and {} or nil end}
local rename, moves = os.rename, 0
os.rename=function(a,b) moves=moves+1; if moves==fail_at then return nil,'simulated failed move' end; return rename(a,b) end
local input=assert(io.open(loader,'rb')); local source=input:read('*a'); input:close()
-- Stop before executing application modules; real syntax validation and all
-- migration filesystem calls above this boundary execute unchanged.
source=assert(source:match('^(.-)\nlocal function load_module'))
assert(load(source,'@'..loader))()
''', encoding="utf-8")
        return subprocess.run([LUA, str(harness), str(self.config), str(ROOT / "scripts/kairo.lua"), str(fail_move)],
                              capture_output=True, text=True, timeout=30)

    def test_old_069_apply_then_new_loader_migrates_real_tree_once(self):
        archive(self.archive, actual_payload(legacy=True))
        harness = self.root / "old-updater-harness.lua"
        harness.write_text(r'''local cfg, archive, temporary, fixture = arg[1],arg[2],arg[3],arg[4]
local function quote(s) return "'"..s:gsub("'", "'\\''").."'" end
local function execute(spec)
    local argv={}; for _,v in ipairs(spec.args) do argv[#argv+1]=quote(v) end
    local ok,_,status=os.execute(table.concat(argv,' ')); return {status=(ok==true or ok==0) and 0 or (status or 1)}
end
local function exists(p) local ok=os.execute('test -e '..quote(p)); return ok==true or ok==0 end
is_win=false; X={updater={}}; dirty=false
path=function(s) return (s:gsub('^~~/',cfg..'/')) end
utils={join_path=function(a,b) return a..'/'..b end, file_info=function(p) return exists(p) and {} or nil end}
temp_dir=function() return temporary end; tar_bin=function() return 'tar' end
label=function(_,english) return english end; toast=function() end
read=function() return {} end; write=function() end; relaunch_kairo=function() error('No player may be launched by this fixture') end
mp={command_native=execute, command_native_async=function(spec,callback) local r=execute(spec);callback(r.status==0,r) end, add_timeout=function() end}
assert(loadfile(fixture))()(archive, 'v0.6.10')
assert(X.updater.state=='updated','Published 0.6.9 apply logic rejected bridge archive')
''', encoding="utf-8")
        result = subprocess.run([LUA, str(harness), str(self.config), str(self.archive), str(self.root),
                                 str(ROOT / "tests/fixtures/updater-0.6.9-patch.lua")], capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue((self.config / LEGACY / ".kairo-system-bridge").exists())
        result = self.run_loader()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.config / LEGACY).exists())
        for name, data in actual_payload().items():
            self.assertEqual((self.config / name).read_bytes(), data, name)
        self.assert_preserved()
        before = self.live_files()
        self.assertEqual(self.run_loader().returncode, 0)
        self.assertEqual(self.live_files(), before)

    def test_incomplete_bridge_and_failed_move_preserve_old_files(self):
        write_files(self.config, actual_payload(legacy=True))
        missing = self.config / LEGACY / "media/playlists.lua"
        data = missing.read_bytes(); missing.unlink()
        before = self.live_files()
        self.assertNotEqual(self.run_loader().returncode, 0)
        self.assertEqual(self.live_files(), before)
        missing.write_bytes(data)
        before = self.live_files()
        # Claim, preserve old canonical, move new legacy into canonical.
        result = self.run_loader(fail_move=3)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.live_files(), before, result.stderr)
        self.assertFalse(list((self.config / LEGACY).glob(".kairo-system-bridge.claim-*")))

    def test_valid_canonical_wins_over_stale_incomplete_bridge(self):
        for installed_version in (VERSION, '0.6.11'):
            with self.subTest(installed_version=installed_version):
                files = actual_payload()
                files[MODULE + "core/bootstrap.lua"] = files[MODULE + "core/bootstrap.lua"].replace(VERSION.encode(), installed_version.encode(), 1)
                write_files(self.config, files)
                write_files(self.config, {LEGACY + ".kairo-system-bridge": (VERSION + "\n").encode()})
                result = self.run_loader()
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertFalse((self.config / LEGACY).exists())
                archived = list((self.config / "kairo-modules").glob("r6.5-system.superseded-*"))
                self.assertEqual(len(archived), 1)
                shutil.rmtree(archived[0])  # Only this fixture's archived old tree.
                for name, data in files.items():
                    self.assertEqual((self.config / name).read_bytes(), data)

    def test_valid_older_canonical_is_backed_up_for_new_bridge(self):
        files = actual_payload()
        files[MODULE + "core/bootstrap.lua"] = files[MODULE + "core/bootstrap.lua"].replace(VERSION.encode(), b'0.6.9', 1)
        write_files(self.config, files)
        write_files(self.config, actual_payload(legacy=True))
        result = self.run_loader()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.config / LEGACY).exists())
        backups = list((self.config / "kairo-modules").glob("system.before-migration-*"))
        self.assertEqual(len(backups), 1)
        self.assertEqual((backups[0] / "core/bootstrap.lua").read_bytes(), files[MODULE + "core/bootstrap.lua"])
        self.assertEqual((self.config / MODULE / "core/bootstrap.lua").read_bytes(), actual_payload()[MODULE + "core/bootstrap.lua"])


@unittest.skipUnless(os.name != "nt", "Linux installer fixture")
class LinuxInstaller(Fixture):
    def test_custom_config_runtime_marker_preservation_and_scoped_uninstall(self):
        mockbin = self.root / "bin"
        mockbin.mkdir()
        for name in ("mpv", "ffmpeg", "yt-dlp", "zenity", "fc-cache", "update-desktop-database"):
            command = mockbin / name
            command.write_text("#!/bin/sh\nexit 0\n"); command.chmod(0o755)
        env = {**os.environ, "PATH": str(mockbin) + os.pathsep + os.environ["PATH"],
               "XDG_CONFIG_HOME": str(self.root / "xdg-config"), "XDG_DATA_HOME": str(self.root / "xdg-data")}
        result = subprocess.run(["bash", str(ROOT / "installer/install-linux.sh"), "--no-prompt", "--config-dir", str(self.config)],
                                env=env, capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        for name in ("mpv.conf", "input.conf", "kairo-prefs.json", "kairo-history.json", "kairo-playlists.json"):
            self.assertEqual((self.config / name).read_bytes(), self.before[name])
        runtime = json.loads((self.config / "kairo-runtime.json").read_text())
        self.assertEqual(runtime["version"], VERSION)
        self.assertEqual(runtime["mpv"], str(mockbin / "mpv"))
        desktop = (self.root / "xdg-data/applications/kairo.desktop").read_text()
        self.assertIn('--config-dir=', desktop)
        self.assertIn("config [one] 日本", desktop)
        self.assertFalse((self.root / "xdg-config/mpv").exists())
        self.assertEqual((self.config / "mpv.conf.kairo-default").read_bytes(), (ROOT / "config/mpv-linux.conf").read_bytes())
        result = subprocess.run(["bash", str(ROOT / "installer/uninstall-linux.sh"), "--config-dir", str(self.config)],
                                env=env, capture_output=True, text=True, timeout=30)
        self.assertEqual(result.returncode, 0, result.stderr)
        for name in ("scripts/other.lua", "kairo-modules/other/user.bin", "mpv.conf", "input.conf", "kairo-playlists.json"):
            self.assertEqual((self.config / name).read_bytes(), self.before[name])
        self.assertFalse((self.config / MODULE).exists())
        self.assertTrue((self.config / "kairo-update-backups").exists())


if __name__ == "__main__":
    unittest.main()
