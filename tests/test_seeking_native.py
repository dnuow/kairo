"""Drag the ordinary HTTP timeline in the full player and verify its final frame."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from test_jams_web import MPV, FFMPEG, make_video, media_server

ROOT = Path(__file__).resolve().parents[1]
DRIVER = r"""
local c=dofile(os.getenv('KAIRO_SEEK_ROOT')..'/scripts/kairo.lua')
local X=c.X
local seeks={}
local command=mp.commandv
mp.commandv=function(name,...)
    if name=='seek' then seeks[#seeks+1]={...} end
    return command(name,...)
end
local finished,started=false,false
local function finish(error)
    if finished then return end
    finished=true
    local file=assert(io.open(os.getenv('KAIRO_SEEK_RESULT'),'wb'))
    file:write(require('mp.utils').format_json({error=error,seeks=seeks,
        position=mp.get_property_number('time-pos'),path=mp.get_property('path')}));file:close()
    mp.commandv('quit',error and '1' or '0')
end
mp.register_event('file-loaded',function()
    if started then return end;started=true
    mp.add_timeout(.2,function()
        X.seek_geometry={x=0,w=100,duration=mp.get_property_number('duration')}
        X.drag=true
        local count,timer=0
        timer=mp.add_periodic_timer(.02,function()
            count=count+1
            X.seek_at(count*2,false)
            if count==25 then
                timer:kill()
                mp.add_timeout(.3,function()
                    if #seeks~=1 or seeks[1][2]~='absolute+keyframes' then
                        finish('A moving web drag did not collapse to one settled preview');return
                    end
                    local target=20.125
                    X.seek_at(target/X.seek_geometry.duration*100,true)
                    X.drag=nil;X.seek_preview=nil
                    mp.add_timeout(.7,function()
                        local position=mp.get_property_number('time-pos',-100)
                        if #seeks~=2 or seeks[2][2]~='absolute+exact' or math.abs(position-target)>.05 then
                            finish('The timeline did not land on its final exact source frame');return
                        end
                        X.seek_at(90,false);X.seek_cancel_pending()
                        mp.add_timeout(.3,function()
                            finish(#seeks~=2 and 'A canceled drag issued a late seek' or nil)
                        end)
                    end)
                end)
            end
        end)
    end)
end)
mp.add_timeout(15,function() finish('HTTP timeline test timed out') end)
"""


@unittest.skipUnless(MPV and FFMPEG, "mpv and FFmpeg required")
class NativeSeeking(unittest.TestCase):
    def test_web_drag_seeks_once_after_settling_and_once_on_release(self):
        with tempfile.TemporaryDirectory(prefix="kairo-web-seek-") as temporary:
            root = Path(temporary)
            video = root / "seek.mp4"
            make_video(video, dimensions="320x180", fps="24", seconds="35")
            config = root / "config"
            shutil.copytree(ROOT / "kairo-modules", config / "kairo-modules",
                            ignore=shutil.ignore_patterns("*.exe", "kairo-jams-peer", "*.build.json"))
            (config / "kairo-preferences.json").write_text(json.dumps({"ui": {
                "auto_update_check": "no", "auto_update_install": "no", "timeline_preview": "no",
                "discord_enabled": "no", "sounds": "no", "seek_live": "yes"}}))
            driver, result = root / "driver.lua", root / "result.json"
            driver.write_text(DRIVER)
            with media_server({"/seek.mp4": video}) as server:
                url = server.base + "/seek.mp4"
                process = subprocess.run([MPV, "--config-dir=" + str(config), "--load-scripts=no",
                    "--script=" + str(driver), "--vo=null", "--ao=null", "--force-window=no",
                    "--pause", "--keep-open=yes", "--ytdl=no", url],
                    env=dict(os.environ, KAIRO_SEEK_ROOT=str(ROOT), KAIRO_SEEK_RESULT=str(result)),
                    capture_output=True, timeout=20)
                self.assertEqual(process.returncode, 0, (process.stdout + process.stderr).decode(errors="replace")[-6000:])
                data = json.loads(result.read_text())
                self.assertIsNone(data.get("error"), data)
                self.assertEqual(len(data["seeks"]), 2)
                self.assertAlmostEqual(data["position"], 20.125, delta=.05)
                self.assertEqual(data["path"], url)
                self.assertTrue(any(call["headers"].get("range") for call in server.requests),
                                "The fixture never exercised HTTP range playback")


if __name__ == "__main__":
    unittest.main()
