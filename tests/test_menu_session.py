"""Exercise menu transitions and persisted UI preferences in an isolated mpv."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe") or shutil.which("mpv")
FFMPEG = shutil.which("ffmpeg")

DRIVER = r"""
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local X=c.X
local function wait(seconds) coroutine.yield(seconds or .15) end
local function until_true(predicate)
    for i=1,40 do if predicate() then return end;wait(.1) end
    error('player did not reach expected state')
end
local function pause() return mp.get_property_bool('pause') end
local function change(key,value) X.setting_choose(X.setting_specs[key],value) end
local function run()
    until_true(function() return X.media_loaded end)
    if os.getenv('KAIRO_PHASE')=='conflict' then
        local presentation=X.setting_specs.matrix_presentation
        assert(X.setting_apply(presentation,'Hanging panel'))
        local undo=#X.setting_undo_stack
        local volume=mp.get_property('volume')
        local prefs_file=assert(io.open(c.pp,'wb'))
        assert(prefs_file:write('{"ui":{"language":"Português","matrix_presentation":"Hanging panel"},"options":{}}'))
        assert(prefs_file:close())
        assert(not X.setting_apply(presentation,'Full window'))
        assert(c.prefs.matrix_presentation=='Hanging panel' and #X.setting_undo_stack==undo)
        assert(not X.setting_undo(false) and #X.setting_undo_stack==undo and #X.setting_redo_stack==0)
        local ok=X.commit_preference_values({matrix_presentation='Full window'},{volume=53})
        assert(not ok and mp.get_property('volume')==volume and c.prefs.matrix_presentation=='Hanging panel')
        X.request_all_reset();X.category_reset_rows()[2].fn()
        assert(c.mode=='category-reset' and X.reset_all_pending and #X.setting_undo_stack==undo)
        assert(c.prefs.pause_video_in_menus=='yes' and mp.get_property('volume')==volume)
        X.import_pending={kind='preferences',data={ui={matrix_presentation='Full window'},options={volume=78}}}
        c.set_mode('import-confirm');X.import_rows()[2].fn()
        assert(c.mode=='import-confirm' and X.import_pending and #X.setting_undo_stack==undo)
        assert(c.prefs.matrix_presentation=='Hanging panel' and mp.get_property('volume')==volume)
        assert(c.read(c.pp).ui.language=='Português')
        return
    end
    if os.getenv('KAIRO_PHASE')=='restart' then
        assert(c.prefs.matrix_presentation=='Full window' and c.prefs.pause_video_in_menus=='yes')
        return
    end
    assert(X.playing_video_track() and not X.audio_only)
    assert(c.prefs.matrix_presentation=='Hanging panel' and c.prefs.pause_video_in_menus=='no')
    c.home();assert(not pause());c.close_ui()
    change('matrix_presentation','Full window')
    change('pause_video_in_menus','yes')
    assert(X.setting_undo(false) and c.prefs.pause_video_in_menus=='no')
    assert(X.setting_undo(true) and c.prefs.pause_video_in_menus=='yes')
    assert(X.preference_data({ui={matrix_presentation='Full window',pause_video_in_menus='yes'},options={}}).ui.pause_video_in_menus=='yes')
    assert(not X.preference_data({ui={matrix_presentation='MAXIMIZED'},options={}}))
    c.home();until_true(function() return X.menu_paused_path end);assert(pause() and X.full_app_presentation())
    c.set_mode('settings');until_true(function() return X.menu_paused_path end);assert(pause() and X.full_app_presentation())
    c.W,c.H=960,540
    local w,h=X.menu_size(780,450,590)
    assert(w==c.W and h==c.H)
    assert(X.setting_specs.matrix_presentation.e=='App presentation')
    local ci
    for i,cat in ipairs(c.cats) do if cat.e=='Interface' then ci=i end end
    X.reset_category(ci)
    assert(c.prefs.matrix_presentation=='Hanging panel' and c.prefs.pause_video_in_menus=='no')
    assert(X.setting_undo(false) and c.prefs.matrix_presentation=='Full window')
    c.close_ui();assert(pause(),'reset must surrender ownership')
    mp.set_property_bool('pause',false);wait()
    c.home();c.set_mode('library');c.home();wait()
    assert(pause() and X.menu_paused_path);c.close_ui();assert(not pause())
    mp.set_property_bool('pause',true);wait()
    c.home();c.close_ui();assert(pause(),'preserve existing pause')
    mp.set_property_bool('pause',false);wait()
    c.set_mode('panel');assert(not pause() and not X.full_app_presentation())
    c.set_mode('settings');until_true(function() return X.menu_paused_path end);assert(pause() and X.full_app_presentation())
    mp.set_property_bool('pause',false);wait()
    mp.set_property_bool('pause',true);wait()
    assert(not X.menu_paused_path,'missed a manual play')
    c.back();assert(c.mode=='panel','back went to '..c.mode);assert(pause(),'later user pause wins')
    mp.set_property_bool('pause',false);wait()
    c.home();wait()
    -- Raw mpv writes can arrive in one observer update. Watch invalidations
    -- after the initial notification to detect this unchanged final value.
    mp.set_property_bool('pause',false)
    mp.set_property_bool('pause',true)
    wait()
    assert(not X.menu_paused_path,'missed coalesced pause changes')
    c.close_ui();assert(pause())
    mp.set_property_bool('pause',false);wait()
    c.home()
    mp.set_property_bool('pause',false)
    mp.set_property_bool('pause',true)
    wait()
    assert(not X.menu_paused_path,'a pause issued in the menu-opening batch wins')
    c.close_ui();assert(pause())
    mp.set_property_bool('pause',false);wait()
    c.home()
    X.transport_command('set pause no')
    X.transport_command('set pause yes')
    c.close_ui();assert(pause(),'explicit transport before initial observer must win')
    mp.set_property_bool('pause',false);wait()
    c.home();until_true(function() return X.menu_paused_path end);change('pause_video_in_menus','no')
    change('pause_video_in_menus','yes');c.close_ui();assert(pause(),'re-enabling must not reacquire')
    mp.set_property_bool('pause',false);wait()
    c.home();until_true(function() return X.menu_paused_path end)
    if os.getenv('KAIRO_SEEKABLE_FIXTURE') then
        mp.commandv('seek','24','absolute+exact')
        mp.set_property_bool('pause',false)
        until_true(function() return mp.get_property_bool('eof-reached') and not X.menu_paused_path end)
        c.close_ui();assert(pause(),'dismissing at EOF must not resume')
        mp.commandv('seek','1','absolute+exact')
        until_true(function() return not mp.get_property_bool('eof-reached') end)
        mp.set_property_bool('pause',false);wait()
        c.home();until_true(function() return X.menu_paused_path end)
    end
    X.play(mp.get_property('path'),true)
    until_true(function() return c.mode=='clean' and not X.menu_paused_path end)
    assert(not pause(),'Library Play inherited the previous menu pause')
    mp.set_property_bool('pause',true);wait()
    c.home();X.play(mp.get_property('path'))
    assert(not pause(),'Selecting the current item must resume it')
    c.home();until_true(function() return X.menu_paused_path end)
    mp.commandv('loadfile',mp.get_property('path'),'replace')
    until_true(function() return c.mode=='clean' and not X.menu_paused_path end)
    mp.set_property_bool('pause',false);wait()
    c.home();until_true(function() return X.menu_paused_path end)
    mp.commandv('stop')
    until_true(function() return mp.get_property_bool('idle-active') and not X.menu_paused_path end)
    local audio=os.getenv('KAIRO_COVER_AUDIO')
    if audio then
        mp.commandv('loadfile',audio,'replace')
        until_true(function() return X.media_loaded and X.audio_only end)
        local art=false
        for _,t in ipairs(mp.get_property_native('track-list')) do
            if t.type=='video' and (t.albumart or t.image) then art=true end
        end
        assert(art and not X.playing_video_track())
        mp.set_property_bool('pause',false);wait()
        c.home();assert(not pause());c.close_ui();assert(c.mode=='music' and not pause())
    end
    -- Exercise the real transfer callbacks, substituting only the file picker.
    local export_path=c.path('~~/menu-settings-export.json')
    X.file_dialog=function(_,_,_,done) done(export_path) end
    X.transfer('preferences','export')
    local exported=c.read(export_path)
    assert(exported.ui.matrix_presentation=='Full window' and exported.ui.pause_video_in_menus=='yes')
    change('matrix_presentation','Hanging panel')
    change('pause_video_in_menus','no')
    X.transfer('preferences','import')
    assert(c.mode=='import-confirm' and X.import_pending)
    X.import_rows()[2].fn()
    assert(c.prefs.matrix_presentation=='Full window' and c.prefs.pause_video_in_menus=='yes')
    c.save_prefs()
end
local test=coroutine.create(run)
local function step()
    local ok,delay=coroutine.resume(test)
    if not ok then mp.msg.error(debug.traceback(test,delay));mp.commandv('quit','1')
    elseif coroutine.status(test)=='dead' then mp.commandv('quit','0')
    else mp.add_timeout(delay,step) end
end
mp.add_timeout(.2,step)
"""


@unittest.skipUnless(MPV, "mpv required")
class MenuSession(unittest.TestCase):
    def test_pause_ownership_and_preferences(self):
        with tempfile.TemporaryDirectory() as tmp:
            config = Path(tmp)
            shutil.copytree(ROOT / "kairo-modules", config / "kairo-modules")
            driver = config / "menu_driver.lua"
            driver.write_text(DRIVER, encoding="utf-8")
            (config / "kairo-preferences.json").write_text(json.dumps({"ui": {
                "auto_update_check": "no", "sounds": "no", "lrclib_enabled": "no",
                "timeline_preview": "no", "thumbnails": "no"
            }, "options": {}}))
            env = dict(os.environ, KAIRO_ROOT=str(ROOT))
            movie = "av://lavfi:testsrc2=s=128x96:r=10:d=25"
            if FFMPEG:
                movie = str(config / "menu-test.mkv")
                subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i",
                                "testsrc2=s=128x96:r=10:d=25", "-c:v", "ffv1", movie],
                               check=True, timeout=30)
                env["KAIRO_SEEKABLE_FIXTURE"] = "1"
                audio = config / "cover.mp3"
                subprocess.run([FFMPEG, "-v", "error", "-f", "lavfi", "-i",
                                "anullsrc=d=12", "-f", "lavfi", "-i", "color=s=64x64:r=1:d=1",
                                "-map", "0:a", "-map", "1:v",
                                "-id3v2_version", "3", "-disposition:v", "attached_pic",
                                str(audio)], check=True, timeout=30)
                env["KAIRO_COVER_AUDIO"] = str(audio)
            for phase in ("exercise", "restart", "conflict"):
                env["KAIRO_PHASE"] = phase
                result = subprocess.run(
                    [MPV, "--config-dir=" + tmp, "--load-scripts=no", "--no-osc",
                     "--idle=yes", "--vo=null", "--ao=null", "--keep-open=yes",
                     "--script=" + str(driver), movie],
                    env=env, capture_output=True, timeout=30)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
