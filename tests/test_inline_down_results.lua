-- Actual forced inline keys, Music queue snapshots and navigation; all mpv work is synthetic.
local function noop() end
local function scenario(width,height)
    local keys,forced,forced_names,commands,jobs={},{},{},{},{}
    local entries,ime,current,loading,libraries_activated={},false,0,false,0
    local env=setmetatable({
        X={query='',browser={focus='nav',view='all',stack={}},scrollbars={}},
        prefs={visualizer='Off',language='English only'},allowed={},stored={},
        mode='music',W=width,H=height,shift=0,sel=1,offset=0,
        input_mode='mouse',list_names={library=true,history=true},hits={},
        clamp=function(v,a,b) return math.min(b,math.max(a,v)) end,
        idle=function() return false end,
        gn=function(k,d) if k=='playlist-count' then return #entries elseif k=='playlist-pos' then return current end;return d end,
        gb=function() return false end,toast=noop,
        mp={
            add_key_binding=function(_,name,fn) keys[name]=fn end,
            add_forced_key_binding=function(key,name,fn) forced[key]=fn;forced_names[name]=key end,
            remove_key_binding=function(name) local k=forced_names[name];if k then forced[k]=nil;forced_names[name]=nil end end,
            register_script_message=noop,observe_property=noop,register_event=noop,add_periodic_timer=noop,add_timeout=noop,
            get_time=function() return 1 end,
            get_property_native=function(k) if k=='input-ime' then return ime elseif k=='playlist' then return entries end end,
            set_property_native=function(k,v) assert(k=='input-ime');ime=v;return true end,
            commandv=function(cmd,value) commands[#commands+1]=cmd..':'..tostring(value);return true end
        }
    },{__index=_G})
    local X=env.X
    X.wake=noop;X.sound=noop;X.jam_music_media=noop;X.apply_video_margins=noop
    X.queue_track_title=function(row) return row.title end
    X.language_text=function(_,e) return e end
    X.start_selection=function(ok) return ok end
    X.invalidate=function() X.cache=nil end
    X.library_index_loading=function() return loading end
    X.library_rows=function() return X.cache or {} end
    X.library_find_soulseek=function() error('Do not activate empty results or public services') end
    X.schedule_catalog_work=function(work,current_job,apply)
        jobs[#jobs+1]={work=work,current=current_job,apply=apply}
    end
    env.get_list=function() return X.cache or {} end
    env.set_mode=function(m) env.mode=m end
    local prefix='kairo-modules/system/'
    for _,module in ipairs({'pages/settings','pages/music','pages/lists','render/layout','input/navigation','input/bindings'}) do
        local path=prefix..module..'.lua'
        local c
        if setfenv then c=assert(loadfile(path));setfenv(c,env)
        else c=assert(loadfile(path,'t',env)) end
        c()
    end
    env.set_mode=function(m) env.mode=m end
    assert(env.layout(width,height))
    local portrait=X.music_geometry().tabs_y~=nil
    local function type_text(text) forced.ANY_UNICODE({event='press',key_text=text}) end
    local function replace_text(text) forced['Ctrl+a']();type_text(text) end
    local function paint_music()
        if portrait and X.music_pane=='lyrics' then X.music_queue_geometry=nil;return {} end
        local rows,index,_,pending=X.music_queue_data()
        local cap=3
        local off=pending and 0 or env.clamp(X.music_queue_window(index,cap,X.query~='',rows),0,math.max(0,#rows-cap))
        if not pending then X.music_queue_offset=off end
        X.music_queue_geometry={count=pending and 0 or cap,offset=off,rows=rows,pending=pending,query=X.query or ''}
        return rows
    end
    local function force(key) assert(forced[key],key)() end
    entries={{id=31,title='Different',current=true},{id=32,title='猫'},{id=33,title='猫'}}
    X.music_pane=portrait and 'lyrics' or 'queue'
    keys.search()
    assert(X.inline_setting and ime and (not portrait or X.music_pane=='queue'),
        'Portrait Ctrl+F must reveal a visible Queue editor')
    type_text('猫')
    force('ESC')
    assert(not ime and not X.inline_setting and env.mode=='music' and X.query=='' and #commands==0)
    assert(not portrait or X.music_pane=='lyrics','Cancel should restore the previous Lyrics pane')
    keys.search()
    type_text('猫')
    force('DOWN')
    assert(X.inline_setting and ime and #commands==0,'No handoff before the matching queue draw')
    paint_music()
    force('UP')
    assert(X.inline_setting,'Up retains its prior behavior')
    force('DOWN')
    assert(not X.inline_setting and not ime and X.query=='猫' and X.music_queue_focus
        and X.music_queue_selected_id==32 and env.input_mode=='keyboard' and #commands==0,
        'Ready Down must commit and focus the first duplicate without playing it')
    keys.enter()
    assert(commands[1]=='playlist-play-index:1')
    entries[2],entries[3]=entries[3],entries[2];X.music_queue_cache=nil
    keys.enter()
    assert(#commands==1,'Reordered duplicate cannot reuse the stale rendered slot')
    paint_music()
    assert(X.music_queue_selected_id==32 and X.music_queue_selected==2)
    entries[2],entries[3]=entries[3],entries[2];X.music_queue_cache=nil
    -- A pointer-opened filter still uses the ordinary Enter-to-commit behavior.
    X.music_queue_focus=false
    X.music_queue_search_begin()
    replace_text('Different')
    force('ENTER')
    assert(not X.inline_setting and not X.music_queue_focus and #commands==1)
    env.mode='library';X.query='';X.cache=nil
    keys.search();type_text('local')
    loading=true;X.library_geometry={filter_query='local',filter_ready=false}
    force('DOWN');assert(X.inline_setting and ime and X.browser.focus=='nav')
    loading=false;X.cache={};X.library_geometry.filter_ready=true
    force('DOWN');assert(X.inline_setting,'No-match Library Down preserves editing')
    local function activate_library() libraries_activated=libraries_activated+1 end
    X.cache={{fn=activate_library}}
    X.library_geometry.filter_query='stale'
    force('DOWN');assert(X.inline_setting,'A stale Library draw cannot transfer focus')
    X.library_geometry.filter_query='local'
    force('DOWN')
    assert(not ime and not X.inline_setting and X.query=='local' and env.sel==1
        and X.browser.focus=='content' and libraries_activated==0)
    X.library_find_soulseek=function() return false end
    keys.enter()
    assert(libraries_activated==1 and #commands==1)
    env.mode='history';X.query=''
    keys.search();type_text('history');force('DOWN')
    assert(X.inline_setting and X.query=='history','History Down must not change')
    force('ESC');assert(not X.inline_setting and X.query=='')
    if not portrait then
        -- A real 1000+ row prewarm/query-generation sequence. No job launches.
        env.mode='music';X.query='';X.music_queue_cache=nil;X.music_queue_focus=false
        entries={}
        for i=1,1001 do entries[i]={id=10000+i,title=i==1000 and '猫 latest' or (i==20 and 'old match' or 'other')} end
        keys.search();type_text('old')
        paint_music()
        assert(X.music_queue_geometry.pending and #jobs==1)
        force('DOWN');assert(X.inline_setting and ime and #commands==1)
        local prep=jobs[1]
        assert(prep.current());prep.apply(prep.work(noop))
        paint_music()
        assert(X.music_queue_geometry.pending and #jobs==2)
        local old_job=jobs[2]
        assert(old_job.current())
        replace_text('latest')
        paint_music()
        assert(X.music_queue_geometry.pending and #jobs==3 and not old_job.current())
        force('DOWN');assert(X.inline_setting and not X.music_queue_focus and #commands==1)
        local job=jobs[3]
        assert(job.current())
        job.apply(job.work(noop))
        force('DOWN');assert(X.inline_setting,'Ready in memory is not ready on screen')
        paint_music()
        assert(X.inline_setting and not X.music_queue_focus,'No deferred transfer may steal focus')
        force('DOWN')
        assert(not X.inline_setting and X.music_queue_selected_id==11000 and #commands==1)
        keys.enter()
        assert(commands[2]=='playlist-play-index:999')
        keys.search();replace_text('nowhere')
        paint_music()
        job=jobs[#jobs];assert(job.current());job.apply(job.work(noop))
        paint_music()
        force('DOWN')
        assert(X.inline_setting and X.query=='nowhere' and #commands==2)
        force('ESC')
        assert(not X.inline_setting and X.query=='' and not ime and env.mode=='music')
    end
end
scenario(960,540)
scenario(480,640)
print('Inline filter Down: wide and portrait, latest rendered queue, no matches, stable Enter, cancel, IME and other contexts passed')
