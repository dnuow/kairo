"""Drive the Soulseek filter fields with local results and mpv input events."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe" if os.name == "nt" else "mpv")

DRIVER = r"""
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local X=c.X
local S=X.soulseek
local function draw(w,h)
    assert(c.layout(w or 960,h or 540))
    c.hits={};c.layers={}
    X.draw_soulseek()
end
local function control(name)
    for _,hit in ipairs(c.hits) do
        if hit.id=='soulseek-action-'..name then return hit end
    end
    error('missing control '..name)
end
local function key(id)
    mp.commandv('script-binding',mp.get_script_name()..'/settings-search-'..id)
    coroutine.yield()
end
local function track(name,ext)
    return {filename='Halozy/東京/'..name..'.'..ext,name=name,ext=ext,size=1234}
end
local work=coroutine.create(function()
    c.set_mode('soulseek')
    S.configured=true
    S.query='Halozy'
    X.soulseek_submit=function() error('filter sent a new search') end
    local tracks={track('Eliminate Anthem','flac'),track('Eliminate Anthem (Remix)','mp3'),
        track('Eliminate Anthem LIVE','flac'),track('Anthem [50%]','wav')}
    S.results={
        {key='a',username='Peer A',title='Album',folder='Halozy/東京',files=tracks,free_slot=true},
        {key='b',username='Peer B',title='Album',folder='Halozy/東京',files={track('Eliminate','mp3'),track('Anthem','mp3')}},
    }
    X.soulseek_filter('All formats',false)
    for _,language in ipairs({'English only','Japanese only','Português','EN / JP','JP / EN'}) do
        c.prefs.language=language
        for _,size in ipairs({{960,540},{540,960},{1440,900}}) do
            draw(size[1],size[2])
            local a,b=control('include'),control('exclude')
            assert(a.x+a.w<b.x and a.y+a.h<control('format').y)
            assert(a.y>control('field').y+control('field').h)
        end
    end
    draw()
    control('include').fn()
    key('literal-h')
    assert(S.include_words=='h' and #S.visible_results==2)
    local entry=X.inline_setting
    entry.text='HALOZY eliminate anthem'
    entry.on_change(entry.text)
    assert(#S.visible_results==1 and #S.visible_results[1].files==3)
    key('enter')
    draw()
    control('exclude').fn()
    entry=X.inline_setting
    entry.text='remix, live'
    entry.on_change(entry.text)
    local result=S.visible_results[1]
    assert(#result.files==1 and result.files[1]==tracks[1] and result.all_files==tracks)
    assert(result.formats.FLAC and not result.formats.MP3)
    key('escape')
    assert(S.exclude_words=='' and #S.visible_results[1].files==3)
    local request=mp.command_native_async
    S.config={port=1}
    local listing={}
    mp.command_native_async=function(_,callback)
        callback(true,{status=0,stdout=c.utils.format_json({files=listing})..'\n200'})
    end
    for _,files in ipairs({{},{tracks[1],tracks[2]},tracks}) do
        listing=files
        X.soulseek_open_folder(result)
        assert(S.folder.complete==(files==tracks))
        if S.folder.complete then assert(#S.folder.files==4)
        else assert(#S.folder.files==1 and S.folder.files[1]==tracks[1]) end
        c.back()
    end
    mp.command_native_async=request
    S.config=nil
    X.soulseek_filter_words('東京','remix LIVE')
    X.soulseek_filter('MP3',true)
    assert(#S.visible_results==0)
    X.soulseek_filter('Lossless',true)
    assert(#S.visible_results==1 and #S.visible_results[1].files==2)
    X.soulseek_filter_words('[50%]','')
    assert(S.visible_results[1].files[1]==tracks[4])
    X.soulseek_filter_words('eliminate','live')
    draw()
    control('include-clear').fn()
    assert(S.include_words=='' and S.exclude_words=='live')
    control('exclude-clear').fn()
    X.soulseek_filter('All formats',false)
    assert(#S.visible_results==2 and #S.visible_results[1].files==4 and S.query=='Halozy')
    mp.commandv('quit','0')
end)
mp.add_periodic_timer(.05,function()
    if coroutine.status(work)=='dead' then return end
    local ok,err=coroutine.resume(work)
    if not ok then mp.msg.error(err);mp.commandv('quit','1') end
end)
mp.add_timeout(8,function() mp.commandv('quit','2') end)
"""


@unittest.skipUnless(MPV, "mpv required")
class WordFilters(unittest.TestCase):
    def test_edit_and_clear(self):
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp)
            shutil.copytree(ROOT / "kairo-modules/system", cfg / "kairo-modules/system")
            (cfg / "kairo-preferences.json").write_text(json.dumps({"ui": {
                "sounds": "no", "auto_update_check": "no", "discord_enabled": "no", "watch_folders": "no"
            }}))
            script = cfg / "filters.lua"
            script.write_text(DRIVER, encoding="utf-8")
            log = cfg / "player.log"
            result = subprocess.run([MPV, "--config-dir=" + tmp, "--script=" + str(script),
                                     "--load-scripts=no", "--idle=yes", "--vo=null", "--ao=null",
                                     "--force-window=no", "--log-file=" + str(log)], cwd=cfg,
                                    env=dict(os.environ, KAIRO_ROOT=ROOT.as_posix()), timeout=15)
            self.assertEqual(result.returncode, 0, "\n".join(
                line for line in log.read_text(encoding="utf-8", errors="replace").splitlines()
                if "[e][filters]" in line or "[f][filters]" in line))
