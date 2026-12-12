"""Exercise the packaged Windows renderer, including switching it off mid-session."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe")
DRIVER = r"""
local c=dofile(os.getenv('KAIRO_TEST_ROOT')..'/scripts/kairo.lua')
local X=c.X
local index=0
local steps={'home','settings','popup','music','panel','jams','watch-together','software','resume','clean'}
local function finish(result)
    local f=assert(io.open(os.getenv('KAIRO_RESULT'),'wb'));f:write(result);f:close()
    mp.commandv('quit')
end
local function next_step()
    local ok,err=pcall(function()
        local last=steps[index]
        if last=='software' then
            assert(not X.canvas_live and #c.overlay.data>0,'missing software fallback')
        elseif last=='clean' then
            assert(not X.canvas_live,'canvas survived close')
        elseif last then
            assert(X.canvas_live and #c.overlay.data==0,'missing native page '..last)
            if last=='popup' then assert(X.dropdown and X.dropdown.items[2].palette=='Random') end
        end
        index=index+1
        local step=steps[index]
        if not step then finish('ok');return end
        if step=='settings' then X.open_settings('Appearance')
        elseif step=='popup' then
            assert(X.roll_palette());assert(X.dropdown_open_for_row(X.setting_specs.color_theme))
        elseif step=='software' or step=='resume' then
            c.set_mode('home')
            c.prefs.menu_gpu=step=='software' and 'no' or 'yes'
            X.menu_gpu_reset(true)
        else c.set_mode(step) end
        c.dirty=true;X.wake()
        mp.add_timeout(.45,next_step)
    end)
    if not ok then finish(tostring(err)) end
end
mp.add_timeout(.8,next_step)
"""


class SettingsArtwork(unittest.TestCase):
    def test_knobs_and_rails(self):
        data = (ROOT / 'kairo-modules/system/assets/navigation-icons-v2.bgra').read_bytes()
        offset = 0
        for size in (24, 34, 40, 56, 80):
            stride = size * size * 4
            def pixel(bank, x, y):
                start = offset + bank * stride + (int(y*size/80)*size + int(x*size/80))*4
                return data[start:start+4]
            for variant in (0, 5, 6, 11):
                gray = 1440 + variant*11 + 6
                for hue in range(12):
                    bank = (hue*12+variant)*10+6
                    for x, knob in ((22, 47), (40, 29), (58, 42)):
                        for y in (21, knob, 60):
                            self.assertNotEqual(pixel(bank,x,y),pixel(gray,x,y),(size,variant,hue,x,y))
                    self.assertEqual(pixel(bank,12,30),pixel(gray,12,30))
            offset += stride * (1440+132)
        self.assertEqual(len(data), offset)


@unittest.skipUnless(os.name == 'nt' and MPV and os.getenv('KAIRO_GPU_TEST_FONTS'),
                     'Set KAIRO_GPU_TEST_FONTS to the staged fonts on a Windows GPU desktop')
class WindowsCanvas(unittest.TestCase):
    def test_native_ui(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp)
            shutil.copytree(ROOT / 'kairo-modules/system', cfg / 'kairo-modules/system')
            shutil.copytree(os.environ['KAIRO_GPU_TEST_FONTS'], cfg/'fonts')
            (cfg/'kairo-preferences.json').write_text(json.dumps({'ui': dict(
                menu_gpu='yes', motion_style='Fluid', motion=80, auto_update_check='no',
                discord_enabled='no', lastfm_enabled='no', tray_enabled='no', sounds='no')}))
            script = cfg/'native_ui.lua'
            script.write_text(DRIVER,encoding='utf8')
            result = cfg/'result'
            subprocess.run([MPV,'--config-dir='+tmp,'--load-scripts=no','--script='+str(script),
                            '--idle=yes','--force-window=immediate','--no-osc','--ao=null',
                            '--no-terminal','--vo=gpu-next','--gpu-api=d3d11','--geometry=960x540'],
                           env=dict(os.environ, KAIRO_TEST_ROOT=ROOT.as_posix(),
                                    KAIRO_RESULT=result.as_posix()),check=True,timeout=25)
            self.assertEqual(result.read_text(encoding='utf8'), 'ok')
