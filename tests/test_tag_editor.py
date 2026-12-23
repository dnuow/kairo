"""Exercise the installed Windows tag protocol with throwaway FLAC files."""
import gzip
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which('mpv.exe')
FFMPEG = shutil.which('ffmpeg')
PROBE = 'kairo-modules/system/assets/kairo-tag-deps/ffprobe.exe'

DRIVER = r"""
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local X=c.X
local function wait_until(fn)
    for _=1,120 do if fn() then return end;coroutine.yield(.05) end
    error('Editor timed out')
end
local function button(label)
    for _,b in ipairs(X.tag_editor_buttons()) do
        if b[2]==label then assert(not b.disabled,label);b[3]();return end
    end
    error('Missing '..label)
end
local function run()
    wait_until(function() return X.tag_editor_backend end)
    local file=os.getenv('KAIRO_TAG_SAMPLE')
    if os.getenv('KAIRO_TAG_CASE')=='album' then
        local other=file..'.second.flac'
        X.context={title='Compilation',members={file,other,file},art_key='album:compilation'}
        local action
        for _,row in ipairs(X.context_rows(true)) do
            if row.title=='Edit album tags' then action=row end
        end
        assert(action,'Missing album menu entry').fn()
        wait_until(function() return #X.tag_editor_rows()==5 end)
        local rows=X.tag_editor_rows()
        assert(rows[3].value=='Mixed values')
        rows[1].fn()
        X.inline_setting.text='Compilation'
        rows[4].fn()
        X.inline_setting.text='2024-02-29'
        button('Review changes')
        assert(#X.tag_editor_rows()==2)
        button('Save tags')
        wait_until(function() return #X.tag_editor_buttons()>0 end)
        assert(X.tag_editor_buttons()[1][2]=='Done')
        assert(X.library.media[X.key(other)].album=='Compilation')
        return
    end
    assert(X.tag_editor_open(file))
    wait_until(function() return #X.tag_editor_rows()==8 end)
    local rows=X.tag_editor_rows()
    assert(rows[1].value=='Original' and rows[2].value=='Artist')
    if os.getenv('KAIRO_TAG_CASE')=='readonly' then
        assert(not rows[1].fn and X.tag_editor_buttons()[3][2]=='Retry')
        return
    end
    rows[1].fn()
    X.inline_setting.text='Edited'
    X.inline_setting.on_tab(1)
    assert(X.inline_setting.row[1]=='ARTIST')
    X.inline_setting.on_tab(-1)
    assert(X.inline_setting.text=='Edited')
    rows[7].fn()
    X.inline_setting.text='2025-02-29'
    button('Review changes')
    assert(X.inline_setting and #X.tag_editor_rows()==8,'invalid date was accepted')
    X.inline_setting.text='2024-02-29'
    button('Review changes')
    assert(#X.tag_editor_rows()==2 and X.tag_editor_rows()[1].value=='Edited')
    c.back()
    assert(c.mode=='tag-editor' and #X.tag_editor_rows()==8)
    c.back()
    button('Keep editing')
    button('Review changes')
    if os.getenv('KAIRO_TAG_CASE')=='busy' then
        local signal=assert(io.open(file..'.ready','wb'));signal:close()
        wait_until(function() return c.utils.file_info(file..'.locked') end)
        button('Save tags')
        wait_until(function() return #X.tag_editor_buttons()==3 end)
        assert(X.tag_editor_buttons()[3][2]=='Save tags')
        local unlock=assert(io.open(file..'.unlock','wb'));unlock:close()
        wait_until(function() return c.utils.file_info(file..'.released') end)
    end
    button('Save tags')
    wait_until(function() return #X.tag_editor_buttons()>0 end)
    local buttons=X.tag_editor_buttons()
    assert(buttons[1][2]=='Done',buttons[1][2]..' / '..buttons[#buttons][2])
    assert(X.tag_editor_rows()[1].value=='Edited')
    assert(X.library.media[X.key(file)].title=='Edited')
end
local test=coroutine.create(run)
local function step()
    local ok,delay=coroutine.resume(test)
    if not ok then mp.msg.error(debug.traceback(test,delay));mp.commandv('quit','1')
    elseif coroutine.status(test)=='dead' then mp.commandv('quit','0')
    else mp.add_timeout(delay,step) end
end
mp.add_timeout(.2,step)
mp.add_timeout(26,function() mp.commandv('quit','9') end)
"""


@unittest.skipUnless(os.name == 'nt' and MPV and FFMPEG, 'Windows mpv and ffmpeg required')
class TagEditor(unittest.TestCase):
    def exercise(self, case):
        with tempfile.TemporaryDirectory() as tmp:
            config = Path(tmp).resolve()
            tmp = str(config)
            shutil.copytree(ROOT/'kairo-modules', config/'kairo-modules')
            probe = config/PROBE
            if not probe.exists():
                data = gzip.decompress((ROOT/'tools/tags/ffprobe.exe.gz').read_bytes())
                self.assertEqual(hashlib.sha256(data).hexdigest(),
                                 'df0199f606faa88e9ad192732a7c3987acfb647663534c297772e17730611a08')
                probe.write_bytes(data)
            (config/'kairo-preferences.json').write_text(json.dumps({'ui': {
                'language': 'English only', 'auto_update_check': 'no', 'watch_folders': 'no',
                'sounds': 'no', 'thumbnails': 'no', 'lrclib_enabled': 'no'}}))
            # Mirror the per-user installation in this disposable profile.
            # Elevated runner tokens can default to a group owner. Only the two
            # copied dependencies need the current user as their explicit owner.
            if os.environ.get('RUNNER_OS') == 'Windows':
                subprocess.run(['powershell.exe', '-NoProfile', '-NonInteractive', '-Command', r"""
                    $ErrorActionPreference = 'Stop'
                    $user = [Security.Principal.WindowsIdentity]::GetCurrent().User
                    foreach ($name in 'TagLibSharp.dll', 'ffprobe.exe') {
                        $p = [IO.Path]::Combine($env:KAIRO_FIXTURE_DEPS, $name)
                        $type = [Security.Principal.SecurityIdentifier]
                        $owner = [IO.File]::GetAccessControl($p).GetOwner($type)
                        if (!$owner.Equals($user)) {
                            Write-Output "Preparing a per-user copy of $name"
                            $acl = New-Object System.Security.AccessControl.FileSecurity
                            $acl.SetOwner($user)
                            [IO.File]::SetAccessControl($p, $acl)
                            if (![IO.File]::GetAccessControl($p).GetOwner($type).Equals($user)) { throw $name }
                        }
                    }
                """], env=dict(os.environ, KAIRO_FIXTURE_DEPS=str(probe.parent)),
                               check=True, timeout=20)
            # Windows can return an 8.3 temp path even for a long user name.
            # Exercise the short spelling for the player, media and request spool.
            if case == 'save':
                import ctypes
                short = ctypes.create_unicode_buffer(512)
                n = ctypes.windll.kernel32.GetShortPathNameW(str(config), short, len(short))
                if 0 < n < len(short):
                    tmp = short.value
                    config = Path(tmp).resolve()
            tmp = str(config)
            sample = config/'01 - Test.flac'
            subprocess.run([FFMPEG, '-v', 'error', '-f', 'lavfi', '-i', 'sine=duration=1',
                            '-metadata', 'title=Original', '-metadata', 'artist=Artist', str(sample)],
                           check=True, timeout=10)
            writer = config/'kairo-modules/system/assets/kairo-tags.exe'
            probe_reply = subprocess.check_output([str(writer), 'probe'], timeout=10)
            self.assertEqual(json.loads(probe_reply)['status'], 'READY', probe_reply)
            original = sample.read_bytes()
            if case == 'album':
                other = Path(str(sample)+'.second.flac')
                subprocess.run([FFMPEG, '-v', 'error', '-i', str(sample), '-c', 'copy',
                                '-metadata', 'title=Second', '-metadata', 'artist=Guest',
                                '-metadata', 'track=2', str(other)], check=True, timeout=10)
            def audio():
                return subprocess.check_output([FFMPEG, '-v', 'error', '-i', str(sample),
                                                '-f', 's16le', '-'], timeout=10)
            pcm = audio()
            script = config/'edit.lua'
            script.write_text(DRIVER, encoding='utf-8')
            if case == 'readonly':
                sample.chmod(stat.S_IREAD)
            try:
                with subprocess.Popen([MPV, '--config-dir='+tmp, '--load-scripts=no', '--no-osc',
                                       '--idle=yes', '--vo=null', '--ao=null', '--script='+str(script)],
                                      env=dict(os.environ, TMP=tmp, TEMP=tmp, KAIRO_ROOT=str(ROOT), KAIRO_TAG_CASE=case,
                                               KAIRO_TAG_SAMPLE=sample.as_posix()),
                                      stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as proc:
                    try:
                        if case == 'busy':
                            self.lock_during_save(proc, sample, original)
                        out = proc.communicate(timeout=30)[0]
                        self.assertEqual(proc.returncode, 0, out[-2000:])
                    finally:
                        if proc.poll() is None:
                            proc.kill()
            finally:
                if case == 'readonly':
                    sample.chmod(stat.S_IWRITE)
            if case == 'readonly':
                self.assertEqual(original, sample.read_bytes())
            else:
                self.assertEqual(pcm, audio())
                tags = json.loads(subprocess.check_output(
                    [str(probe), '-v', 'error', '-show_entries', 'format_tags', '-of', 'json', str(sample)],
                    timeout=10))['format']['tags']
                tags = {k.lower():v for k,v in tags.items()}
                self.assertEqual((tags['title'], tags['artist'], tags['date']),
                                 ('Original' if case == 'album' else 'Edited', 'Artist', '2024-02-29'))
                if case == 'album':
                    self.assertEqual(tags['album'], 'Compilation')
                    second = json.loads(subprocess.check_output(
                        [str(probe), '-v', 'error', '-show_entries', 'format_tags', '-of', 'json', str(other)],
                        timeout=10))['format']['tags']
                    second = {k.lower():v for k,v in second.items()}
                    self.assertEqual(tuple(second[k] for k in ('album','date','track','title','artist')),
                                     ('Compilation','2024-02-29','2','Second','Guest'))

    def lock_during_save(self, proc, sample, original):
        import time
        def wait_for(suffix):
            for _ in range(200):
                if Path(str(sample)+suffix).exists() or proc.poll() is not None:
                    return
                time.sleep(.05)
            self.fail('No signal '+suffix)
        wait_for('.ready')
        if proc.poll() is not None:
            return
        with sample.open('rb'):
            Path(str(sample)+'.locked').touch()
            wait_for('.unlock')
            self.assertEqual(sample.read_bytes(), original)
        Path(str(sample)+'.released').touch()

    def test_read_only_shows_values_without_writing(self):
        self.exercise('readonly')

    def test_busy_save_keeps_edits_for_retry(self):
        self.exercise('busy')

    def test_review_save_and_readback(self):
        self.exercise('save')

    def test_album_shared_fields_preserve_track_metadata(self):
        self.exercise('album')
