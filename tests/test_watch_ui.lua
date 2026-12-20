local function load_module(name,env)
    local chunk
    if setfenv then chunk=assert(loadfile(name));setfenv(chunk,env)
    else chunk=assert(loadfile(name,'t',env)) end
    chunk()
end

local function fixture(width)
    local f={hits={},text={},commands={},shared={},preview={},returned=0,interactive=true,footer={},icons={}}
    local props={duration=8,['time-pos']=3,pause=false,volume=70,['volume-max']=100,
        speed=1,['media-title']='Temporary HLS transport',path='http://127.0.0.1/private/stream.m3u8',
        ['chapter-list']={},['track-list']={},['demuxer-cache-state']={}}
    local env=setmetatable({X={},hits={},allowed={},stored={},list_names={audio={'音声','Audio'},
        subtitles={'字幕','Subtitles'},secondary={'第二字幕','Secondary subtitles'}},prefs={seek=5,seek_live='yes',watch_quality='Auto',
        panel_opacity=80,timeline_preview='yes',thumbnails='yes',timeline_chapters='yes',timeline_bookmarks='yes'},
        W=width,H=600,shift=0,mode='panel',sel=1,offset=0,input_mode='mouse',mx=-1,my=-1,
        EN='EN',JP='JP',NUM='NUM',THIN='THIN'}, {__index=_G})
    local X=env.X
    env.C=setmetatable({},{__index=function() return 'AAAAAA' end})
    local function noop() end
    X.divider=noop
    env.mp={get_time=function() return 1 end,get_property_native=function(key) return props[key] end,
        get_property_number=function(key,default) return tonumber(props[key]) or default end,
        commandv=function(...) f.commands[#f.commands+1]={...};return true end}
    env.gp=function(key,default) return props[key] or default end
    env.gn=function(key,default) return tonumber(props[key]) or default end
    env.gb=function(key,default) if props[key]==nil then return default end;return props[key] end
    env.clamp=function(value,low,high) return math.max(low,math.min(high,value)) end
    env.clock=function(value) return 'time:'..tostring(math.floor(value)) end
    env.mix=function(value) return value end
    env.names=function(j,e) return e,nil,'EN','JP' end
    env.focused=function() return false end
    env.tween=function() return 0 end
    env.idle=function() return false end
    env.set_mode=function(value) env.mode=value end
    for _,name in ipairs({'rect','grad','bevel','icon','polygon','back','home','close_ui','toast'}) do env[name]=noop end
    env.txt=function(_,_,value) f.text[#f.text+1]=tostring(value) end
    X.label=env.txt;X.timer_text=env.txt
    env.hit=function(id,x,y,w,h,fn)
        assert(w>=0 and h>=0,'Negative hit region: '..id)
        f.hits[id]={id=id,x=x,y=y,w=w,h=h,fn=fn}
        env.hits[#env.hits+1]=f.hits[id]
    end
    env.button=function(id,x,y,w,h,j,e,fn) env.txt(x,y,e);env.hit(id,x,y,w,h,fn) end
    env.frame=function() return 0,0 end
    X.language_text=function(_,e) return e end
    X.ui_text=function(value) return tostring(value or '') end
    X.text_width=function(value,size) return #value*size*.5 end
    X.button_face=function() return 'FFFFFF','AAAAAA',0 end
    X.ui_icon=function(name) f.icons[name]=true;return true end
    X.control_icon_size=function() return 20 end
    X.playback_dock_height=function() return 132 end
    X.playback_header_height=function() return 32 end
    X.timer_enabled=function() return true end
    X.timer_colors=function() return '000000','111111','EEEEEE' end
    X.timer_alpha=function() return 100 end
    X.alpha=function() return '00' end
    X.timeline_position=function() return props['time-pos'] end
    X.favorite_current_active=function() return false end
    X.bookmark_markers=function() return {} end
    X.menu_size=function(w,h) return math.min(w,env.W-24),h end
    X.adaptive_height=function(h) return h end
    X.full_app_presentation=function() return false end
    X.role_soft=function(_,_,_,buttons) f.footer=buttons end
    env.list_position=function(total) return tostring(total) end
    for _,name in ipairs({'playback_surface','playback_backing','closed_track','track_fill','track_thumb',
        'timeline_hover_leave','panel_controls','scrollbar','draw_choice_dropdown','deck_heading',
        'bookmark_open','bookmark_quick','favorite_current','close_media','toggle_fullscreen','jam_leave'}) do X[name]=noop end
    X.jam_video_available=function() return true end
    f.room={watch=true,role='guest',listener=true,state={status='playing',interactive=true,guest_count=1,
        quality={mode='Auto',profile='high',height=1080,fps=60},
        track={id=7,title='Shared episode',duration=600000,can_seek=true},
        queue={{id=7,title='Shared episode',place='current'},{id=8,title='Next episode',place='next'}}}}
    X.jam_room=function() return f.room end
    X.jam_can_control=function() return f.interactive end
    X.watch_media=function()
        if f.room and f.room.role=='guest' then return f.room,f.room.state.track,120,600 end
    end
    X.watch_command=function(action,value) f.shared[#f.shared+1]={action,value};return true end
    X.watch_preview_position=function(value) f.preview[#f.preview+1]=value end
    X.transport_command=function() X.watch_command('toggle') end
    X.jam_show_video=function() f.returned=f.returned+1;env.mode='panel' end
    X.jam_watch_rows=function(view)
        f.catalog=view
        return {{title='English',raw_title=true,value='SELECTED',fn=function() f.selected=true end}}
    end
    X.return_to_playback_panel=function() f.returned=f.returned+1;return f.return_panel~=false end
    load_module('kairo-modules/system/render/layout.lua',env)
    load_module('kairo-modules/system/pages/lists.lua',env)
    load_module('kairo-modules/system/pages/jams.lua',env)
    load_module('kairo-modules/system/pages/playback.lua',env)
    f.env=env;f.X=X;f.props=props
    return f
end

for _,width in ipairs({480,960}) do
    local f=fixture(width)
    f.env.mode='jams'
    f.room.watch=false
    f.env.prefs.thumbnails='no'
    f.room.listener_ready=true
    local dot,playing,role,bars
    f.X.status_dot=function(_,y) dot=y end
    f.X.label=function(_,y,text)
        if text=='Playing' then playing=y elseif text=='Guest' then role=y end
    end
    f.env.rect=function(_,y,w,h) if w==2 and h==10 then bars=y+h/2 end end
    f.X.draw_jams()
    assert(playing and dot==playing+1 and role==playing,'Guest status must align with the indicator and role')
    f.room.state.status='paused'
    f.X.draw_jams()
    assert(bars==dot,'Pausing must keep the indicator centered on the same line')
end

for _,width in ipairs({480,960}) do
    local f=fixture(width)
    f.env.mode='watch-together'
    f.X.jam_view_joined(f.room)
    assert(f.env.mode=='panel','Joining Watch Together must open the normal player immediately')
    f.env.draw_panel()
    local rendered=table.concat(f.text,'\n')
    assert(rendered:find('Shared episode',1,true) and not rendered:find('Temporary HLS',1,true),
        'Guest playback must show the shared title rather than its transport identity')
    assert(rendered:find('time:120',1,true) and rendered:find('time:600',1,true),
        'The normal timeline must use source time and duration')
    assert(not f.X.seek_geometry and f.hits['panel-watch-together'],
        'Guest timeline is read-only even when an older host advertises controls')
    assert(not f.hits['panel-favorite'] and not f.hits['panel-bookmark-add'],
        'Temporary room transports must not be offered as persistent media references')
    f.hits['panel-playlist'].fn()
    assert(f.env.mode=='watch-queue' and #f.env.get_list()==2,'Queue must display the shared video queue')
    for _,pair in ipairs({{'audio','watch-audio'},{'subtitles','watch-subtitles'},{'secondary','watch-secondary'}}) do
        f.env.mode=pair[1]
        local rows=f.env.get_list()
        assert(f.catalog==pair[2],'Normal track controls must use the shared track catalog')
        f.text={};f.footer={}
        f.env.draw_list()
        local text=table.concat(f.text,'\n')
        assert(text:find('Host controls playback',1,true)
            and not text:find('TRACKS\n',1,true),'The track-section heading must carry the shared permission status')
        for _,action in ipairs(f.footer) do
            assert(action[2]~='Add audio track' and action[2]~='Load external subtitle',
                'Guest catalog footers must not expose local-only track imports')
        end
        assert(rows[1] and f.env.mode==pair[1], 'Track details stay accessible during synchronized playback')
    end
    f.interactive=false;f.hits={};f.text={};f.env.mode='panel'
    f.env.draw_panel()
    assert(not f.X.seek_geometry and not f.hits['transport-play'] and not f.hits['transport-ff'],
        'Host-only playback must not expose active guest transport controls')
    assert(f.hits['panel-fullscreen'] and f.hits['panel-audio'] and f.hits['panel-watch-together'],
        'Local viewing and readable shared-track details must remain accessible')
    assert(table.concat(f.text,'\n'):find('Host controls playback',1,true),'Host-only state must be explained')
    f.hits={};f.env.mode='watch-together'
    f.X.draw_jams()
    assert(f.hits['jam-watch-video'] and not f.hits['jam-watch-seek'] and not f.hits['jam-play-pause']
        and not f.hits['volume-control'],'The room page must not duplicate the normal player transport')
    f.hits['jam-watch-video'].fn()
    assert(f.env.mode=='panel','Return to video must use the existing player')

    f.room.role='host';f.room.waiting_for_guest=true;f.props.pause=true
    f.X.watch_sync_paused=function() return false end
    f.text={};f.icons={};f.env.draw_panel()
    assert(f.icons['transport-pause'] and not f.icons['transport-play']
        and table.concat(f.text,'\n'):find('Waiting for guest',1,true),
        'A temporary host wait must preserve the requested pause action and explain the hold')
    f.env.mode='watch-together';f.env.prefs.watch_quality='High';f.hits={}
    f.X.setting_specs={watch_quality={k='watch_quality',values={'Auto','High','Balanced','Low','Economy'}}}
    f.X.setting_value_label=function(_,value) return value end
    f.X.setting_apply=function(row,value) assert(row.k=='watch_quality');f.applied_quality=value end
    f.X.jam_toggle_queue=function() end
    f.X.draw_jams()
    assert(not f.hits['jam-queue-switch'] and f.hits['jam-copy-invite'] and f.hits['jam-end'],
        'Watch host keeps room actions without a guest control switch')
    f.room.direct_url='https://example.org/watch'
    f.X.jam_stream_current=function(r) assert(r==f.room);f.stream=true end
    f.X.draw_jams()
    f.hits['jam-stream-video'].fn()
    assert(f.stream)
    f.room.direct_url=nil
    f.hits['jam-watch-quality'].fn()
    assert(f.X.dropdown.sel==2,'Opening quality choices must focus the current preference')
    f.X.dropdown.items[3].fn()
    assert(f.applied_quality=='Balanced' and not f.X.dropdown,
        'The room preference must use the shared save, undo and apply path')
end

for _,width in ipairs({480,960}) do
    local f=fixture(width)
    f.room.role='host'
    f.env.mode='watch-together'
    f.env.mp.register_script_message=function() end
    local hits=f.env.hits
    load_module('kairo-modules/system/pages/settings.lua',f.env)
    load_module('kairo-modules/system/input/navigation.lua',f.env)
    f.X.draw_jams()
    local id='jam-guests-video'
    local count=0
    for _,target in ipairs(hits) do
        if target.id==id then
            count=count+1
            assert(target.h==36 and target.w>=144,'Use the entire visible switch-and-caption target')
        end
    end
    assert(count==1,'Wide room switch must register one focus target')
    for _,direction in ipairs({1,-1}) do
        local visited,complete={}
        f.X.collection_focus=nil
        for _=1,#hits+1 do
            assert(f.X.collection_tab(direction))
            local focused=f.X.collection_focus
            if not focused then complete=true;break end
            assert(not visited[focused],'Tab must not loop on duplicated room controls')
            visited[focused]=true
        end
        assert(complete and visited[id] and visited['jam-end'],'Tab must reach and leave the room switch')
    end
    local target=f.hits[id]
    target.fn(target.x+1,target.y+1)
    assert(f.room.guest_videos==true,'Clicking the caption must toggle guest videos')
end

do
    local f=fixture(480)
    local writes=0
    local temporary=f.props.path
    f.env.path=function(value) return value end
    f.env.read=function() return {} end
    f.env.write=function() writes=writes+1;return true end
    f.env.absolute=function(value) return value end
    f.X.watch_is_transient=function(value) return value==temporary end
    f.X.key=function(value) return value end
    f.X.tags=function() return {} end
    f.X.media_kind=function() return 'Video' end
    f.X.invalidate=function() end
    f.X.library={favorites={},files={}}
    f.X.save_library=function() writes=writes+1;return true end
    load_module('kairo-modules/system/pages/media_navigation.lua',f.env)
    load_module('kairo-modules/system/media/bookmarks.lua',f.env)
    assert(not f.X.bookmark_add('Temporary',temporary,30) and not f.X.bookmark_quick())
    assert(not f.X.favorite(temporary))
    f.X.favorite_current()
    assert(writes==0 and not next(f.X.bookmarks) and not next(f.X.library.favorites),
        'Shortcut and explicit save paths must not persist temporary room transport URLs')
    local saved='/videos/saved.mkv'
    assert(f.X.bookmark_add('Saved scene',saved,30) and f.X.favorite(saved) and writes==2,
        'Guests must still be able to manage saved media independently of the room')
end

print('Watch UI: native title/time, source seeking, shared catalogs, permissions, one-window flow and transient references passed')
