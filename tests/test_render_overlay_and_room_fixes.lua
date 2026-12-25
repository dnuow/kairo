-- Regression checks for render/overlay state transitions, icon slot overflow,
-- button tween deduplication, Watch 1s stall targets, and guest Jam queue actions.
local root='kairo-modules/system/'
local function load_into(file,env)
    if setfenv then
        local chunk=assert(loadfile(file))
        setfenv(chunk,env)
        chunk()
    else
        assert(loadfile(file,'t',env))()
    end
end

-- 1. frame.lua: player_overlay flip clears measure cache and cancels DComp blends/entry;
--    exit_draw shifts floating-point \pos coordinates cleanly.
do
    local cleared_measure,cleared_blends,primed_arg,entry_arg=0,0,nil,nil
    local ov={update=function() end,remove=function() end}
    local env=setmetatable({
        W=1052,H=598,anim={},overlay=ov,opened=0,mode='home',layers={},
        prefs={menu_gpu='yes',motion_style='Classic'},
        mp={get_time=function() return 1 end,get_osd_size=function() return 1052,598 end,
            create_osd_overlay=function() return ov end,add_timeout=function() end},
        X={
            resize_check=function() return true end,
            full_app_presentation=function() return false end,
            theme_background=function() return '000000' end,
            playback_header_height=function() return 40 end,
            playback_dock_height=function() return 60 end,
            motion_ms=function() return 0 end,
            menu_gpu_stats=function() return true end,
            sync_icons=function() end,sync_thumbs=function() end,osd_draw=function() end,
            clear_measure_cache=function(keep) if keep then cleared_measure=cleared_measure+1 end end,
            clear_blends=function() cleared_blends=cleared_blends+1 end,
            prime_motion=function(v) primed_arg=v end,
            music_entry_layer=function(v) entry_arg=v end,
            audio_only=true,playing='song',osd_w=1052,osd_h=598,
        },
        idle=function() return false end,
        layout=function() return true end,
        clamp=function(v,a,b) return math.max(a,math.min(v,b)) end,
        rect=function() end,
        add=function(s) env_layers[#env_layers+1]=s end,
        draw_home=function() end,
    },{__index=_G})
    env.add=function(s) env.layers[#env.layers+1]=s end
    load_into(root..'render/frame.lua',env)
    -- Initially player_overlay is false -> first render transitions nil -> false (clears measure cache once).
    env.render(1,1052,598)
    assert(not env.X.player_overlay)
    local baseline_measure=cleared_measure
    -- Flip to true (visualizer starts) -> clears measure cache, blends, prime, entry.
    env.X.visualizer_owned='active'
    env.render(2,1052,598)
    assert(env.X.player_overlay)
    assert(cleared_measure==baseline_measure+1,'player_overlay flip must clear measure cache')
    assert(cleared_blends==1,'player_overlay=true must clear active blends')
    assert(primed_arg==false,'player_overlay=true must cancel primed motion')
    assert(entry_arg==0,'player_overlay=true must cancel entry layer')
    -- Flip back to false -> clears measure cache again.
    env.X.visualizer_owned=nil
    env.render(3,1052,598)
    assert(not env.X.player_overlay)
    assert(cleared_measure==baseline_measure+2,'returning from player_overlay must clear measure cache')
    -- Floating-point \pos in exit_draw shifts cleanly.
    env.layers={}
    env.X.icons={};env.X.thumbs={}
    env.X.exit_scene={start=0,duration=1,scene={
        mode='panel',w=1052,h=598,sw=1052,sh=598,header=40,dock=60,
        payload='{\\an5\\pos(120.5,580.25)\\p1}m 0 0 l 10 0',icons={},thumbs={}
    }}
    assert(env.X.exit_draw(.5))
    assert(env.layers[1] and env.layers[1]:find('\\pos(120.5,610.25)',1,true),
        'expected float \\pos shift, got '..tostring(env.layers[1]))
end

-- 2. ui/components.lua: button() with profile calls tween() once, not twice.
do
    local tween_calls=0
    local env=setmetatable({
        W=1052,H=598,EN='EN',JP='JP',shift=0,layers={},anim={},
        C={deep='101010',chrome='404040',panel='202020',edge='606060',pearl='ffffff',black='000000',lcd='80c0ff',jade='40c080',mute='888888',line='333333'},
        prefs={language='en',text_scale=100,material='Metallic',gradient_quality='High',bevel_strength=50,color_theme='Default'},
        X={
            font_face=function(f) return f,false end,
            press_feedback=function() return 0 end,
            legible=function() return 'ffffff' end,
            label=function() end,
            text_width=function() return 20 end,
            text_height=function() return 14 end,
            layout={
                surface=function(a,b) return a,b end,
                surface_position=function() return .5 end,
                raised_light=function(c) return c end,
                finish=function() return {} end,
            },
        },
        clamp=function(v,a,b) return math.max(a,math.min(v,b)) end,
        rgb=function(c) return c end,
        mix=function(a) return a end,
        focused=function() return false end,
        tween=function() tween_calls=tween_calls+1;return .5 end,
        bevel=function() end,
        hit=function() end,
        add=function() end,
        names=function(_,e) return e,nil end,
    },{__index=_G})
    load_into(root..'ui/components.lua',env)
    env.button('btn1',10,10,100,32,'','Test',function() end,false,nil,nil,nil,nil,nil,'home_satin')
    assert(tween_calls==1,'button() with profile must call tween() once, got '..tween_calls)
end

-- 3. themes/icons.lua: canvas_live overflow >64 never falls back to invisible overlay-add.
do
    local overlay_calls,pic_calls=0,0
    local env=setmetatable({
        W=1920,H=1080,prefs={menu_gpu='yes'},mode='library',
        mp={
            get_osd_size=function() return 1920,1080 end,
            commandv=function(cmd) if cmd=='overlay-add' then overlay_calls=overlay_calls+1 end;return true end,
        },
        X={
            canvas_live={},
            canvas_picture=function(slot) assert(slot<64);pic_calls=pic_calls+1;return true end,
            icons={},
        },
    },{__index=_G})
    load_into(root..'themes/icons.lua',env)
    for i=1,70 do env.X.icons[i]={file='icon'..i,x=i*10,y=10,size=24} end
    env.X.sync_icons(false,1920,1080)
    assert(pic_calls==64,'expected 64 native canvas icon slots, got '..pic_calls)
    assert(overlay_calls==0,'overflow icons must not fall back to overlay-add behind canvas_live')
end

-- 4. media/watch_sync.lua: 1-second Watch segments keep full-segment buffer targets on stall.
do
    local env=setmetatable({
        list_names={},
        X={},
        gn=function(name,def) return name=='duration' and 120 or name=='time-pos' and 10 or def end,
        gb=function() return false end,
        mp={get_time=function() return 50 end,set_property_bool=function() end,set_property_number=function() end,
            observe_property=function() end,register_event=function() end},
    },{__index=_G})
    load_into(root..'media/watch_sync.lua',env)
    local r={
        role='host',watch=true,guest_count=1,epoch='e1',track='t1',
        watch_sync={held=false,paused=false,pressure=0,starving=false},
        encoder={segment_seconds=1,sent_list=true,published_end=20},
    }
    env.X.watch_sync_feedback(r,{epoch='e1',track_id='t1',count=1,ready=0,starved=true,min_buffer_ms=100})
    assert(r.watch_sync.pressure==1 and r.watch_sync.target_ms==2000,
        'expected 2000ms target for 1s segment at pressure 1, got '..tostring(r.watch_sync.target_ms))
    r.watch_sync.starving=false
    env.X.watch_sync_feedback(r,{epoch='e1',track_id='t1',count=1,ready=0,starved=true,min_buffer_ms=100})
    assert(r.watch_sync.pressure==2 and r.watch_sync.target_ms==3000,
        'expected 3000ms target for 1s segment at pressure 2, got '..tostring(r.watch_sync.target_ms))
    r.watch_sync.starving=false
    env.X.watch_sync_feedback(r,{epoch='e1',track_id='t1',count=1,ready=0,starved=true,min_buffer_ms=100})
    assert(r.watch_sync.pressure==3 and r.watch_sync.target_ms==3500,
        'expected 3500ms cap for 1s segment at pressure 3, got '..tostring(r.watch_sync.target_ms))
end

-- 5. pages/music.lua: guest Jam queue preserves row table identity across unchanged polls.
do
    local room={state={revision=5,queue={{id='a',title='First',place='current'},{id='b',title='Second',place='next'}}}}
    local env=setmetatable({
        W=1052,H=598,mp={get_time=function() return 0 end},
        X={jam_music_media=function() return room end,query='',match=function() return true end},
        prefs={},
        clamp=function(v,a,b) return math.max(a,math.min(v,b)) end,
        gn=function(_,d) return d end,
        gb=function(_,d) return d end,
    },{__index=_G})
    load_into(root..'pages/music.lua',env)
    local rows1=env.X.music_queue_data()
    -- Simulate poll replacing state.queue with a new table of identical items at same revision.
    room.state={revision=5,queue={{id='a',title='First',place='current'},{id='b',title='Second',place='next'}}}
    local rows2=env.X.music_queue_data()
    assert(rows1==rows2,'unchanged poll must preserve view_queue rows table identity')
    -- Changing revision or place must rebuild rows.
    room.state={revision=6,queue={{id='a',title='First',place='played'},{id='b',title='Second',place='current'}}}
    local rows3=env.X.music_queue_data()
    assert(rows3~=rows1 and rows3[2].current,'updated revision must rebuild view_queue rows')
end

-- 6. pages/jams.lua: guest context menu enables Remove from shared queue on active track.
do
    local room={role='guest',state={revision=3,interactive=true,queue={{id='cur',title='Now Playing',place='current'}}}}
    local removed_id,removed_op
    local env=setmetatable({
        list_names={},mode='music',
        X={
            query='',
            language_text=function(_,e) return e end,
            jam_music_media=function() return room end,
            jam_can_control=function() return true end,
            music_queue_action=function(id,op) removed_id=id;removed_op=op end,
        },
        tr=function(_,e) return e end,
        prefs={},
    },{__index=_G})
    load_into(root..'pages/jams.lua',env)
    local actions=env.X.jam_guest_context_actions(room,'cur')
    local remove_action
    for _,a in ipairs(actions) do
        if a.title=='Remove from shared queue' then remove_action=a;break end
    end
    assert(remove_action and remove_action.enabled() and remove_action.fn(),
        'Remove from shared queue must be enabled for active track in interactive Jam')
    assert(removed_id=='cur' and removed_op=='remove')
end

-- 7. core/events.lua: file-loaded and track selection clear stale observed track-list cache.
do
    local handlers,observers={},{}
    local live_tracks={{type='video',id=1,selected=true}}
    local env=setmetatable({
        prefs={music_mode='yes'},stored={},mode='home',
        mp={
            get_time=function() return 1 end,
            register_event=function(name,fn) handlers[name]=handlers[name] or {};handlers[name][#handlers[name]+1]=fn end,
            observe_property=function(name,_,fn) observers[name]=observers[name] or {};observers[name][#observers[name]+1]=fn end,
            get_property_native=function(name) if name=='track-list' then return live_tracks end end,
            set_property=function() end,set_property_number=function() end,commandv=function() end,
        },
        X={
            osd_policy=function() end,apply_eq=function() end,normalize_apply=function() end,
            remember_tags=function() end,audio_file=function() return false end,
            cancel_menu_pause=function() end,defer_playback_save=function() end,
            osd_observe=function() end,watch_media=function() return nil end,
            preview_buffer_changed=function() end,wake=function() end,
        },
        gp=function() return '' end,gn=function(_,d) return d end,gb=function(_,d) return d end,
        idle=function() return false end,remember=function() end,set_mode=function() end,
        update_current=function() end,absolute=function(p) return p end,
    },{__index=_G})
    load_into(root..'core/events.lua',env)
    -- Initial idle observation caches an empty track-list.
    for _,fn in ipairs(observers['track-list']) do fn('track-list',{}) end
    assert(#env.X.track_list()==0)
    -- Firing file-loaded must clear the stale empty cache so synchronous readers see live tracks.
    for _,fn in ipairs(handlers['file-loaded']) do fn() end
    assert(#env.X.track_list()==1 and env.X.track_list()[1].type=='video',
        'file-loaded must invalidate stale observed track-list')
    -- Re-arm cache, then switching sid must invalidate it too.
    for _,fn in ipairs(observers['track-list']) do fn('track-list',{}) end
    assert(#env.X.track_list()==0)
    for _,fn in ipairs(observers['sid']) do fn('sid',1) end
    assert(#env.X.track_list()==1,'sid change must invalidate observed track-list')
end

print('Render, overlay, icon slot, watch 1s target, Jam queue, and event cache fixes passed')
