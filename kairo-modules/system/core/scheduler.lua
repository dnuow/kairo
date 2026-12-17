collectgarbage('setpause',108)
collectgarbage('setstepmul',300)

local ok_ffi,ffi=pcall(require,'ffi')
local use_ffi=ok_ffi and jit and jit.os=='Windows' and not rawget(_G,'__KAIRO_MOCK')
local kernel32
if use_ffi then
    pcall(ffi.cdef,[[
        void* GetCurrentProcess(void);
        typedef struct {
            unsigned long size, faults;
            size_t peak_rss,rss,peak_paged,paged,peak_nonpaged,nonpaged,pagefile,peak_pagefile,private_bytes;
        } kairo_process_memory;
        int __stdcall K32GetProcessMemoryInfo(void*,kairo_process_memory*,unsigned long);
        unsigned int __stdcall GetDriveTypeA(const char *lpRootPathName);
        int SetProcessWorkingSetSize(void *hProcess, size_t dwMinimumWorkingSetSize, size_t dwMaximumWorkingSetSize);
    ]])
    local ok,lib=pcall(ffi.load,'kernel32')
    if ok then kernel32=lib else use_ffi=false end
end

function X.process_memory_report()
    if use_ffi and kernel32 then
        local ok,result=pcall(function()
            local counters=ffi.new('kairo_process_memory[1]')
            counters[0].size=ffi.sizeof(counters)
            if kernel32.K32GetProcessMemoryInfo(kernel32.GetCurrentProcess(),counters,counters[0].size)~=0 then
                return string.format('Working set %.1f MiB | Private commit %.1f MiB',
                    tonumber(counters[0].rss)/1048576,tonumber(counters[0].private_bytes)/1048576)
            end
        end)
        if ok then return result end
    else
        local f=io.open('/proc/self/smaps_rollup','r')
        if f then
            local raw=f:read('*a');f:close()
            local rss=tonumber(raw:match('Rss:%s*(%d+)'))
            local clean=tonumber(raw:match('Private_Clean:%s*(%d+)'))
            local dirty_pages=tonumber(raw:match('Private_Dirty:%s*(%d+)'))
            if rss and clean and dirty_pages then
                return string.format('RSS %.1f MiB | Private resident %.1f MiB',rss/1024,(clean+dirty_pages)/1024)
            end
        end
    end
end
local function collect_idle_memory(tray_audio)
    -- No input does not mean the decoder or room is idle, except the explicitly
    -- guarded one-shot path for already-parked local audio below.
    if (not idle() and not tray_audio) or X.jam_room and X.jam_room() then
        collectgarbage('step',160)
        return
    end
    collectgarbage('collect')
    if use_ffi and kernel32 then
        pcall(function() kernel32.SetProcessWorkingSetSize(kernel32.GetCurrentProcess(),ffi.cast('size_t',-1),ffi.cast('size_t',-1)) end)
    end
end

function X.header_clock(x,y,w)
    if prefs.ui_clock~='yes' then return end
    X.timer_text(x+w/2,y+21,X.clock_text or '',17,C.pearl,5)
end
function X.refresh_clock()
    if prefs.ui_clock~='yes' then return end
    local visible=mode~='clean' and mode~='panel'
    if not visible then return end
    local format=prefs.clock_24h=='yes' and '%H:%M' or '%I:%M'
    if prefs.clock_seconds=='yes' then format=format..':%S' end
    if prefs.clock_24h~='yes' then format=format..' %p' end
    local value=os.date(format)
    if X.clock_text~=value then X.clock_text=value;dirty=true;if X.wake then X.wake('background') end end
end

X.frame_interval=1/60
X.display_refresh=60
function X.refresh_target()
    local selected=tonumber(tostring(prefs.ui_refresh or "Adaptive"):match("^(%d+) FPS$"))
    return clamp(selected or X.display_refresh or 60,30,600)
end
function X.refresh_interval() return 1/X.refresh_target() end
X.active_until=0
X.ui_ticks=0
function X.ui_interval(now)
    if X.tray_hidden then return 1 end
    local active=X.exit_scene or X.resize_until or prefs.idle_saving=='no' or X.settings_search_edit or X.drag or X.control_drag or X.eq_drag or X.palette_drag or X.scroll_drag or X.music_queue_drag or X.export_drag or active_animation or now<X.active_until or mode~='clean' and now-opened<X.motion_ms()/1000
    if active then return X.refresh_interval() end
    local interval=1
    if (mode=='panel' or mode=='music') and not gb('pause',false) and not idle() then
        interval=X.refresh_interval()
        local g=X.seek_geometry
        if g and g.duration>0 and g.w>0 then
            -- A high motion target must not busy-poll a stationary progress bar.
            local pixels=g.w*(X.osd_w or W)/math.max(1,W)
            local speed=math.max(.01,gn('speed',1))
            local step=g.duration/(2*math.max(1,pixels)*speed)
            if mode=='music' and X.menu_gpu_active=='seek' and not g.jam then
                step=g.duration/(math.max(1,g.w)*speed)
                -- Sleep only until the next visible thumb, time or lyric change.
                local pos=X.play_pos
                if type(pos)=='number' and pos>=0 then
                    local due=math.floor(pos)+1
                    if X.next_lyric_time then due=math.min(due,X.next_lyric_time) end
                    step=math.min(step,(due-pos)/speed)
                end
                interval=clamp(step,interval,.20)
            else interval=clamp(step,interval,.10) end
        end
    end
    local meter=X.queue_meter_interval and X.queue_meter_interval(now)
    if meter then interval=math.min(interval,meter) end
    if X.osd_event and X.osd_event.expires>now then interval=math.min(interval,math.max(.01,X.osd_event.expires-now)) end
    if notice and notice_until>now then interval=math.min(interval,math.max(.01,notice_until-now)) end
    return interval
end
function X.wake(kind)
    if X.quitting or X.tray_hidden then return end
    local now=mp.get_time()
    local input=kind==nil or kind=='pointer'
    if input then
        -- A moving pointer keeps the timer awake. Let the compositor finish
        -- settled transitions without polling for their entire duration.
        X.active_until=math.max(X.active_until,now+math.max(.035,2*X.refresh_interval()))
    end
    if not ui_timer then return end
    local interval=kind=='timeline' and X.ui_interval(now) or X.refresh_interval()
    -- After idle, submit on the next event-loop turn. Repeated input must
    -- neither postpone this tick nor outrun the chosen refresh cadence.
    if input and ui_timer.timeout>interval+.001 then
        interval=math.max(.001,interval-(now-(last_frame or 0)))
    end
    if ui_timer.timeout>interval+.001 then ui_timer.timeout=interval;ui_timer:kill();ui_timer:resume() end
end
function X.timeline_position(now)
    if X.watch_media then local room,_,position=X.watch_media();if room then return position or 0 end end
    local pos=gn('time-pos',0)
    local a=X.timeline_anchor
    if not a or gb('pause',false) or gb('paused-for-cache',false) or gb('seeking',false) or idle() then return pos end
    now=now or mp.get_time();local elapsed=now-a.at
    if elapsed<0 or elapsed>.15 then return pos end
    local dur=gn('duration',0);if dur<=0 then return pos end
    return clamp(math.max(pos,a.pos+elapsed*math.max(0,gn('speed',1))),0,dur)
end
function X.timeline_frame(now,sw)
    if X.queue_meter_tick then X.queue_meter_tick(now) end
    if (mode~='panel' and mode~='music') or idle() or gb('pause',false) or X.drag then X.timeline_visual=nil;return end
    local g=X.seek_geometry
    if not g then return end
    local pos=X.timeline_position(now)
    local mark=g.duration and g.duration>0 and math.floor(pos/g.duration*g.w*sw/math.max(1,W)*2+.5) or 0
    local sec=math.floor(pos)
    local v=X.timeline_visual
    if v and v.mark==mark and v.sec==sec and not (X.next_lyric_time and pos>=X.next_lyric_time) then return end
    X.timeline_visual={mark=mark,sec=sec}
    -- A moving thumb does not invalidate the queue, cover, buttons or lyrics.
    -- An input event, second boundary or lyric cue still gets a full frame.
    if mode=='music' and X.menu_gpu_active=='seek' and not g.jam and g.second==sec
        and not dirty and not active_animation and not X.resize_until
        and not perf_report and not X.buffering and g.duration>0 and v and mark>=v.mark
        and (not X.next_lyric_time or pos<X.next_lyric_time) then
        local knob=g.knob or math.min(12,math.floor(g.w*.25))
        local at=math.floor((g.w-knob)*clamp(pos/g.duration,0,1)+.5)
        local started=perf and mp.get_time()
        if X.menu_gpu_seek(g.x,g.y,g.w,9,at,knob,true) then
            if started and perf then
                local times=perf.seek_cost
                if times then times[#times+1]=(mp.get_time()-started)*1000 end
            end
            return
        end
    end
    dirty=true
end
function X.timeline_changed()
    if X.tray_hidden or (mode~='panel' and mode~='music') then
        X.timeline_anchor=nil
        return
    end
    local now=mp.get_time()
    local anchor=X.timeline_anchor
    if anchor then
        anchor.pos=X.play_pos
        anchor.at=now
    else
        X.timeline_anchor={pos=X.play_pos,at=now}
    end
    if gb('pause',false) or gb('seeking',false) or not X.seek_geometry then dirty=true end
    X.wake('timeline')
end

ui_timer=mp.add_periodic_timer(X.refresh_interval(),tick)
mp.add_key_binding('MOUSE_MOVE','pointer-move',function() X.wake('pointer') end)
mp.observe_property('display-fps','number',function(_,fps)
    if fps and fps>=30 and fps<=600 then
        X.display_refresh=fps
        X.frame_interval=X.refresh_interval()
        ui_timer.timeout=X.ui_interval(mp.get_time());ui_timer:kill();ui_timer:resume()
    end
end)
-- Both safeguards sample the same player. Reuse numeric reads within this tick only.
local readings={}
local function playback_number(key,default)
    local value=readings[key]
    if value==nil then value=gn(key,default);readings[key]=value end
    return value
end
mp.add_periodic_timer(.5,function()
    for key in pairs(readings) do readings[key]=nil end
    if X.preview_tick then X.preview_tick(playback_number) end
    if X.shader_guard_tick then X.shader_guard_tick(playback_number) end
    X.refresh_clock()
    if mode=='media-info' or (mode=='settings' and cats[category].e=='System')
        or (mode=='activity-log' and X.jam_room and X.jam_room()) then
        dirty=true;X.wake('background')
    end
end)
X.refresh_clock()
mp.add_periodic_timer(15,function() update_current();if current then save_history() end;if X.progress_dirty then X.save_progress() end end)
set_mode(idle() and 'home' or 'clean')

mp.add_timeout(2,function()
    if not X.quitting and prefs.watch_folders=='yes' and X.toggle_folder_monitor then X.toggle_folder_monitor(true) end
end)
-- Empty launches can reclaim the catalog parser's temporary allocations
-- while the video output starts. Keep the timer as fallback for file opens.
function X.collect_startup()
    X.collect_startup=nil
    collectgarbage('collect')
end
mp.add_timeout(.15,function()
    for _,k in ipairs(X.profile_keys) do X.profile_original[k]=gp(k) end
    if prefs.av_profile~='Original' then X.profile(prefs.av_profile) end
    X.palette_apply();if prefs.sounds=='yes' then X.sound_start() end;X.normalize_apply();if prefs.eq_enabled=='yes' then X.apply_eq() end
    for p in pairs(type(prefs.kairo_shaders)=='table' and prefs.kairo_shaders or {}) do
        if utils.file_info(p) then
            local present=false;for _,v in ipairs(mp.get_property_native('glsl-shaders') or {}) do if X.key(path(v))==X.key(p) then present=true end end
            if not present then mp.commandv('change-list','glsl-shaders','append',p) end
        end
    end
    if X.collect_startup then X.collect_startup() end
end)

mp.add_periodic_timer(30,function() X.cache_prune();collectgarbage('step',160) end)

local trim_done=false
local idle_ws_done=false
local clean_since=nil
local soft_trim_at=0
function X.trim_memory(deep)
    local in_lib=mode=='library' or mode=='series' or mode=='library-actions' or mode=='metadata-edit' or mode=='global-search'
    local in_set=mode=='settings' or mode=='setting-search' or mode=='setting-info' or mode=='setting-values' or mode=='font-preview'
    local in_guide=mode=='guide' or mode=='guide-detail'
    if not in_lib then
        if X.release_cover_grid then X.release_cover_grid() end
        if X.unload_readings then X.unload_readings() end
        X.cache=nil
        if deep or #X.library.files>20000 or mp.get_time()-(X.library_viewed_at or 0)>60 then
            if X.release_search_projection then X.release_search_projection() end
            X.row_job=nil;X.records=nil;X.records_by_key=nil;X.records_rev=nil;X.records_source=nil;X.video_index=nil;X.album_index=nil
            X.cover_results={};X.cover_cache={}
        end
    end
    if not in_set then
        if X.unload_descriptions then X.unload_descriptions() end
        if X.search_index_reset then X.search_index_reset() end
        if X.font_scan_state=='Ready' then X.font_inventory={};X.font_scan_state='Not scanned' end
    end
    if not in_guide then X.guide_cache=nil end
    if deep then
        X.thumb_paths={};X.thumb_path_count=0
        X.info_cache={};X.info_keys={};X.info_next=1;X.thumb_state={};X.failed={}
        X.music_tag_cache=nil
        X.clear_surface_cache();X.clear_measure_cache()
        -- A closed menu can still show playback overlays. frame.lua recycles them once empty.
        if X.clear_color_cache then X.clear_color_cache() end
        X.last_scene=nil;layers={}
    end
    if deep then collect_idle_memory()
    else collectgarbage('step',160) end
end

local last_tray_audio_trim=nil
local function can_trim_tray_audio(session,now)
    if not session or not session.hidden_at or now-session.hidden_at<5
        or (last_tray_audio_trim and now-last_tray_audio_trim<30)
        or not use_ffi or not kernel32 or idle() or not X.media_loaded
        or X.loading_media or X.buffering or X.recording or gb('seeking',true)
        or gb('paused-for-cache',true) or gb('demuxer-via-network',true)
        or not X.audio_file() then return false end
    if X.jam_room then
        local room,opening,watch_opening=X.jam_room()
        if room or opening or watch_opening then return false end
    end
    -- Treat unknown drives, mapped network paths, UNC and URL inputs as active streams.
    local drive=gp('path',''):match('^([A-Za-z]:)[/\\]')
    if not drive then return false end
    local ok,kind=pcall(function() return kernel32.GetDriveTypeA(drive..'\\') end)
    return ok and kind==3 -- DRIVE_FIXED
end

local function trim_tick()
    local now=mp.get_time()
    if X.quitting or X.exit_scene or X.resize_until or active_animation or X.thumb_job or X.scan_busy or perf then
        clean_since=nil;trim_done=false;idle_ws_done=false;return
    end
    if mode=='clean' or X.tray_hidden then
        local session=X.tray_hidden and X.tray_session
        if can_trim_tray_audio(session,now) then
            -- One reclamation for this actual hide, never once per song or tick.
            session.hidden_at=nil
            last_tray_audio_trim=now
            X.music_queue_cache=nil
            X.playlist_view=nil
            if X.release_playlist_rows then X.release_playlist_rows() end
            collect_idle_memory(true)
            trim_done=true
        end
        if not clean_since then clean_since=now;return end
        if trim_done or now-clean_since<4 then return end
        X.trim_memory(true)
        trim_done=true
    else
        clean_since=nil;trim_done=false
        if now-last_input<6 then idle_ws_done=false;return end
        local period=mode=='music' and not idle() and 30 or 6
        if now-soft_trim_at>=period then
            soft_trim_at=now
            X.trim_memory(false)
        end
        if not idle_ws_done and now-last_input>=15 then
            idle_ws_done=true
            collect_idle_memory()
        end
    end
end
mp.add_periodic_timer(2,trim_tick)
