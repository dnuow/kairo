"""Check track menus in an isolated mpv profile, including a cold album index."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe") or shutil.which("mpv")

DRIVER = r"""
local c=dofile(os.getenv('KAIRO_ROOT')..'/scripts/kairo.lua')
local X=c.X
local function find(rows,title)
    for i,row in ipairs(rows) do if row.title==title then return row,i end end
end
local function click(rows,title)
    local entry,i=find(rows,title)
    assert(entry,'missing '..title)
    X.context_popup={rows=rows,page=c.mode,sel=i,previous_input='keyboard'}
    assert(X.context_activate() and not X.context_popup,'disabled '..title)
end
local function run()
    c.set_mode('home')
    X.ensure_library()
    local dir=os.getenv('KAIRO_TEST_DIR')..'/'
    local a,b=dir..'record/one.flac',dir..'record/two.flac'
    local saved='kairo-media://music/one'
    X.library.files={b,a,dir..'elsewhere/one.flac'}
    X.library.server_media={[saved]={kind='audio',title='Remote',artist='Band',album='Live',source_name='Test'}}
    X.library.album_order_revision=1
    X.library.media[X.key(a)]={album='Live',artist='Band',track=1}
    X.library.media[X.key(b)]={album='Live',artist='Band',track=2}
    X.library.media[X.key(X.library.files[3])]={album='Live',artist='Band',track=1}
    for i=1,1100 do X.library.files[#X.library.files+1]=dir..'other/'..i..'.mp3' end
    X.bump_index()
    local item={path=a,pos=17}
    c.history={item}
    local rows=X.context_recent(item)
    assert(rows[1].title=='Resume' and find(rows,'Open in folder') and find(rows,'Add to queue'))
    assert(find(rows,'Play album') and find(rows,'Queue album') and not X.records_by_key)
    assert(not find(X.context_recent({path=dir..'film.mp4'}),'Open album'))
    assert(not find(X.context_recent({path=dir..'unindexed.mp3'}),'Open album'))
    assert(not find(X.context_recent({path='https://example.org/music.flac'}),'Open album'))
    assert(find(X.context_recent({path=saved}),'Open album'))
    click(rows,'Open album')
    -- Ignore a completed index request after the history item disappears.
    c.history={}
    for _=1,200 do if X.records_by_key then break end;coroutine.yield(.025) end
    assert(X.records_by_key and c.mode=='home')
    c.history={item}
    X.bump_index()
    c.prefs.library_filter='Video'
    c.X.query='unrelated'
    local count=mp.get_property_number('playlist-count')
    click(X.context_recent(item),'Open album')
    for _=1,200 do if c.mode=='library' then break end;coroutine.yield(.025) end
    assert(c.mode=='library' and X.browser.view=='albums' and X.browser.album)
    local tracks=X.library_rows()
    assert(#tracks==2 and tracks[1].path==a and tracks[2].path==b)
    assert(mp.get_property_number('playlist-count')==count and c.prefs.library_filter=='Video')
    X.browser_back()
    assert(c.mode=='home')
    click(X.context_recent(item),'Add to favorites')
    assert(X.is_favorite(a))
    click(X.context_recent(item),'Remove from favorites')
    assert(not X.is_favorite(a))
    local original=X.collection_queue
    local queued
    X.collection_queue=function(album,play) queued={album=album,play=play} end
    click(X.context_recent(item),'Queue album')
    assert(queued and #queued.album.members==2 and queued.play==false)
    click(X.context_recent(item),'Play album')
    assert(queued.play==true)
    X.collection_queue=original
    c.set_mode('global-search')
    local entry={export_path=a}
    X.global_results={entry}
    local search=X.context_search(entry,1)
    local open=assert(find(search,'Open album'))
    X.global_results={}
    open.fn()
    assert(c.mode=='global-search')
    c.set_mode('file-browser')
    X.file_browser={token=1}
    local menu=X.context_browser_item({browser_path=a,browser_kind='audio'})
    assert(find(menu,'Open album') and find(menu,'Open in folder'))
    X.file_browser.token=2
    assert(not find(menu,'Open album').enabled())
    c.set_mode('home')
    local room=X.context_room_busy
    X.context_room_busy=function() return true end
    local busy=X.context_recent(item)
    assert(not find(busy,'Play album').enabled() and not find(busy,'Queue album').enabled())
    assert(not find(busy,'Edit tags'))
    X.context_room_busy=room

    -- Queue items are bound to entry IDs, including duplicate filenames.
    local row={id=21,filename=a,real_index=0}
    local queue={row,{id=22,filename=a,real_index=1}}
    c.set_mode('music')
    local queue_data=X.music_queue_data
    X.music_queue_data=function() return queue end
    local music=X.context_music_queue_local(row)
    local music_open=assert(find(music,'Open album'))
    assert(music_open.enabled() and find(music,'Open in folder'))
    local original_room=X.jam_room
    local jam={role='host',watch=false}
    X.jam_room=function() return jam end
    jam.transport={};jam.invite='KJ2-test'
    local offer=assert(find(X.room_overview_context_actions(jam,'music'),'Switch to web'))
    assert(offer.enabled())
    offer.fn()
    assert(c.mode=='jam-switch')
    X.jam_rows()[1].fn()
    assert(c.mode=='music' and X.jam_room()==jam)
    local start_web,requested=X.jam_start_web
    X.jam_start_web=function(watch,previous) requested=previous;assert(watch==false) end
    offer.fn()
    X.jam_rows()[2].fn()
    assert(requested==jam and c.mode=='music')
    X.jam_start_web=start_web
    jam.transport=nil
    assert(not find(X.room_overview_context_actions(jam,'music'),'Switch to web'))
    local hosted=X.context_music_queue_local(row)
    assert(find(hosted,'Play').enabled() and find(hosted,'Move down').enabled())
    jam={role='guest',watch=false}
    assert(not find(hosted,'Play').enabled() and #X.context_music_queue_local(row)==0)
    X.jam_room=original_room
    local code=string.rep('a',32)..'/'..string.rep('b',48)
    assert(X.jam_web_invite('https://relay.wound.jp.net/api/jams/'..code)=='https://relay.wound.jp.net/#join='..code)
    assert(X.jam_web_invite('KJ2-test')=='KJ2-test')
    assert(X.jam_web_invite('https://custom.invalid/api/jams/'..code)=='https://custom.invalid/api/jams/'..code)
    table.remove(queue,1)
    assert(not music_open.enabled())
    X.music_queue_data=queue_data
    c.set_mode('playlist')
    local native=mp.get_property_native
    mp.get_property_native=function(name,...)
        if name=='playlist' then return queue end
        return native(name,...)
    end
    local playlist=X.context_video_queue({playlist_id=22,export_path=a})
    local queue_open=assert(find(playlist,'Open album'))
    assert(queue_open.enabled())
    queue[1].filename=b
    assert(not queue_open.enabled())
    mp.get_property_native=native
    c.set_mode('home')
    local remote={path=saved,audio=true}
    c.history={item,remote}
    local server=X.context_recent(remote)
    assert(not find(server,'Open in folder') and not find(server,'Edit tags'))
    click(server,'Open album')
    local remote_rows=X.library_rows()
    assert(#remote_rows==1 and remote_rows[1].path==saved)
    X.browser_back()
    c.history={item}
    click(X.context_recent(item),'Remove from history')
    assert(#c.history==0)
end
local test=coroutine.create(run)
local function step()
    local ok,delay=coroutine.resume(test)
    if not ok then mp.msg.error(debug.traceback(test,delay));mp.commandv('quit','1')
    elseif coroutine.status(test)=='dead' then mp.commandv('quit','0')
    else mp.add_timeout(delay,step) end
end
mp.add_timeout(.2,step)
mp.add_timeout(15,function() mp.commandv('quit','9') end)
"""


@unittest.skipUnless(MPV, "mpv required")
class TrackActions(unittest.TestCase):
    def test_open_album_and_track_actions(self):
        with tempfile.TemporaryDirectory() as tmp:
            config = Path(tmp)
            shutil.copytree(ROOT / "kairo-modules", config / "kairo-modules")
            driver = config / "actions.lua"
            driver.write_text(DRIVER, encoding="utf-8")
            (config / "kairo-preferences.json").write_text(json.dumps({"ui": {
                "auto_update_check": "no", "watch_folders": "no", "library_read_tags": "no",
                "sounds": "no", "thumbnails": "no", "lrclib_enabled": "no"}}))
            result = subprocess.run(
                [MPV, "--config-dir=" + tmp, "--load-scripts=no", "--no-osc",
                 "--idle=yes", "--vo=null", "--ao=null", "--script=" + str(driver)],
                env=dict(os.environ, KAIRO_ROOT=str(ROOT), KAIRO_TEST_DIR=config.as_posix()),
                capture_output=True, timeout=25)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
