"""Exercise first launch, persisted choices and reset on the host mpv runtime."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe") if os.name == "nt" else shutil.which("mpv")
CONFIG = ROOT / "config" / ("mpv.conf" if os.name == "nt" else "mpv-linux.conf")

DRIVER = r"""
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local X=c.X
local function run()
    local phase=os.getenv('KAIRO_DEFAULTS_PHASE')
    local function prop(k) return mp.get_property(k) end
    local function check(k,v)
        local actual=prop(k)
        assert(actual==v or tonumber(v) and tonumber(actual)==tonumber(v),
               k..': expected '..tostring(v)..', got '..tostring(actual))
    end
    local function check_ui()
        for _,cat in ipairs(c.cats) do
            for _,r in ipairs(cat.rows) do
                if r.ui then
                    assert(c.prefs[r.k]==r.default, r.k..' first-launch/reset mismatch')
                end
            end
        end
    end
    if phase=='fresh' or phase=='reopen' or phase=='reset' then
        if phase=='reset' then
            assert(c.prefs.eq_enabled=='yes' and c.prefs.visualizer=='Waveform')
            local theme=X.setting_specs.color_theme
            c.change(theme,0,true)
            assert(c.prefs.color_theme=='Obsidian','resetting the theme must select Obsidian')
            assert(X.setting_apply(theme,'Fixture palette'))
            X.profile('Efficient')
            assert(c.prefs.av_profile=='Efficient')
            X.request_all_reset()
            X.category_reset_rows()[2].fn()
        end
        check_ui()
        assert(c.prefs.color_theme=='Obsidian','new and reset profiles must use Obsidian')
        assert(c.prefs.visualizer=='Off' and c.prefs.eq_enabled=='no' and c.prefs.eq_preset=='Flat')
        assert(c.prefs.eq_125==0 and c.prefs.av_profile=='Original')
        assert(c.prefs.lrclib_enabled=='no' and c.prefs.clock_seconds=='no' and c.prefs.sounds=='no')
        assert(c.prefs.discord_enabled=='no' and c.prefs.lastfm_enabled=='no' and c.prefs.library_view=='All media')
        assert(c.prefs.screenshot_dir=='' and c.prefs.record_dir=='')
        check('scale','spline36');check('cscale','spline36');check('deband','no')
        check('volume','70');check('sub-font','M PLUS 1p');check('sub-auto','all')
        check('slang','eng,en,por,pt,jpn,ja');check('alang','jpn,ja,eng,en,por,pt')
        if phase=='reset' then
            assert(c.prefs.lastfm_session=='offline-fixture-account')
            assert(c.prefs.pinned_folders[1]=='fixture-library')
            assert(c.prefs.palette_presets['Fixture palette'].bg=='123456')
            assert(#X.library.files==1)
            check('audio-device','auto')
            X.profile('Efficient');X.profile('Original')
            check('scale','spline36')
        end
        -- A font combination is one reversible edit, preserving other typography settings.
        local ui,timer=c.prefs.font_ui,c.prefs.font_timer
        local weight,size=c.prefs.font_weight,c.prefs.text_scale
        local undo=#X.setting_undo_stack
        assert(X.apply_font_group({font_ui='Original',font_timer='Original'}))
        assert(c.prefs.font_ui=='Original' and c.prefs.font_timer=='Original')
        assert(c.prefs.font_weight==weight and c.prefs.text_scale==size)
        assert(#X.setting_undo_stack==undo+1)
        assert(X.setting_undo(false) and c.prefs.font_ui==ui and c.prefs.font_timer==timer)
        assert(X.setting_undo(true) and c.prefs.font_ui=='Original')
        assert(X.setting_undo(false))
    elseif phase=='gallery' then
        local theme=X.setting_specs.color_theme
        for _,entry in ipairs({{'Aubergine','E1A9C6'},{'Petrol','86CBE2'},{'Ochre','EAC779'},{'Dusk','F3B398'},{'Sea Glass','A7DEC2'},{'Midnight Gold','EEC476'}}) do
            local name=entry[1]
            assert(X.builtin_theme_names[name] and not c.prefs.palette_presets[name])
            assert(X.setting_apply(theme,name))
            assert(c.prefs.color_theme==name and c.C.jade==entry[2])
            for key in pairs(X.color_defaults) do
                assert(X.builtin_palettes[name][key],name..' missing '..key)
            end
        end
    elseif phase=='gallery-reopen' then
        assert(c.prefs.color_theme=='Midnight Gold' and c.C.jade=='EEC476')
        c.change(X.setting_specs.color_theme,0,true)
        assert(c.prefs.color_theme=='Obsidian' and c.C.jade=='A6B0BE')
    elseif phase=='custom-config' then
        check('scale','bilinear');check('volume','43');check('sub-auto','no')
        check('slang','');check('options/demuxer-max-bytes','33554432')
    elseif phase=='existing' then
        assert(c.prefs.library_view=='Albums' and c.prefs.lrclib_enabled=='yes')
        assert(c.prefs.color_theme=='Olive','a saved theme must survive a new default')
        assert(c.prefs.sounds=='yes' and c.prefs.clock_seconds=='yes')
        assert(c.prefs.gradient_quality=='Balanced' and c.prefs.library_limit==10000)
        assert(c.prefs.font_timer=='Arial' and c.prefs.panel_height==24 and c.prefs.timer_visible=='yes')
        assert(c.prefs.eq_enabled=='yes' and c.prefs.visualizer=='Waveform')
        check('deband','yes');check('volume','36')
    end
    c.save_prefs()
end
mp.add_timeout(.45,function()
    local ok,err=xpcall(run,debug.traceback)
    if not ok then mp.msg.error(err) end
    mp.commandv('quit',ok and '0' or '1')
end)
"""


@unittest.skipUnless(MPV, "mpv required")
class PlayerDefaults(unittest.TestCase):
    def test_fresh_existing_and_reset(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp)
            shutil.copytree(ROOT / "kairo-modules", cfg / "kairo-modules")
            shutil.copyfile(ROOT / "config/input.conf", cfg / "input.conf")
            driver = cfg / "defaults.lua"
            driver.write_text(DRIVER, encoding="utf-8")
            prefs = cfg / "kairo-preferences.json"
            for phase in ("fresh", "reopen", "gallery", "gallery-reopen", "custom-config", "existing", "reset"):
                conf = CONFIG.read_text(encoding="utf-8")
                if phase == "custom-config":
                    prefs.unlink()
                    conf += "\nscale=bilinear\nslang=\nvolume=43\nsub-auto=no\ndemuxer-max-bytes=32MiB\n"
                if phase == "existing":
                    ui = {"sounds": "yes", "clock_seconds": "yes", "lrclib_enabled": "yes",
                          "library_view": "Albums", "library_limit": 10000, "panel_height": 24,
                          "gradient_quality": "Balanced", "font_timer": "Arial", "color_theme": "Olive",
                          "playback_layout": "Minimal", "timer_visible": "yes",
                          "eq_enabled": "yes", "eq_125": 4, "eq_preset": "Custom",
                          "visualizer": "Waveform", "screenshot_dir": "fixture-shots",
                          "record_dir": "fixture-recordings", "pinned_folders": ["fixture-library"],
                          "lastfm_session": "offline-fixture-account",
                          "palette_presets": {"Fixture palette": {"bg": "123456"}}}
                    prefs.write_text(json.dumps({"ui": ui, "options": {"volume": 36, "deband": "yes"}}))
                    (cfg / "kairo-library.json").write_text(json.dumps({"files": ["fixture-track.flac"]}))
                (cfg / "mpv.conf").write_text(conf, encoding="utf-8")
                result = subprocess.run(
                    [MPV, "--config-dir=" + str(cfg), "--load-scripts=no", "--script=" + str(driver),
                     "--idle=yes", "--no-resume-playback", "--pause", "--vo=null", "--ao=null", "--no-osc",
                     "av://lavfi:testsrc2=s=64x64:r=1:d=30"],
                    env=dict(os.environ, KAIRO_ROOT=str(ROOT), KAIRO_DEFAULTS_PHASE=phase),
                    capture_output=True, timeout=20)
                self.assertEqual(result.returncode, 0, (phase, result.stdout + result.stderr))
