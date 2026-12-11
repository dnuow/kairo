function X.toggle_fullscreen()
    local now=mp.get_time()
    local cw,ch=mp.get_osd_size()
    X.clear_images()
    X.fs_pending={w=cw or X.osd_w,h=ch or X.osd_h,until_t=now+.6}
    X.resize_until=math.max(X.resize_until or 0,now+.22)
    X.active_until=math.max(X.active_until or 0,now+.65)
    dirty=true
    if X.wake then X.wake('resize') end
    mp.add_timeout(.025,function()
        if not X.quitting then mp.commandv('cycle','fullscreen') end
    end)
end
function X.remember_settings_tab()
    local tab=cats[category] and cats[category].e
    if tab and prefs.last_settings_tab~=tab then X.commit_preference_values({last_settings_tab=tab}) end
end
function X.begin_shutdown()
    if X.quitting then return end
    X.quitting=true;X.osd_event=nil;X.osd_seek_pending=nil
    if ui_timer then ui_timer:kill() end
    X.clear_images()
    overlay:remove()
end
function X.quit()
    X.begin_shutdown()
    if X.jam_shared_title and X.jam_shared_title(gp('path')) then mp.commandv('quit')
    else mp.commandv('quit-watch-later') end
end
mp.register_event('start-file',function()
    if X.processing_start_file then X.processing_start_file() end
    X.cancel_menu_pause()
    X.preview_wait=nil;X.preview_interruptions=0
    if X.thumb_job and not X.thumb_job.item.discord_artwork then X.abort_thumbnail() end
    X.loading_media=mp.get_time();X.buffering=false;X.timeline_anchor=nil;X.timeline_visual=nil;X.music_visualizer_full=nil;X.music_tag_cache=nil; if X.integration_track_end then X.integration_track_end() end; X.osd_event=nil;X.osd_seek_pending=nil;X.osd_ready_at=math.huge; update_current();save_history();current=nil;dirty=true;if X.wake then X.wake('background') end end)
mp.register_event('file-loaded',function()
    if X.watch_playback_loaded and X.watch_playback_loaded() then
        X.loading_media=nil;X.buffering=false;X.music_tag_cache=nil;X.audio_only=false;X.music_session=false
        X.osd_ready_at=mp.get_time()+.3;X.media_loaded=true;X.osd_policy();X.idle_menu_dismissed=false
        X.playing=gp('path');X.apply_eq();X.normalize_apply()
        if X.processing_media_loaded then X.processing_media_loaded() end
        return
    end
    X.loading_media=nil;X.buffering=false;X.music_tag_cache=nil;
    X.osd_ready_at=mp.get_time()+.5;X.media_loaded=true;X.osd_policy();X.music_session=false;X.idle_menu_dismissed=false;X.audio_only=X.audio_file();if X.timeline_sheet_start then mp.add_timeout(.4,X.timeline_sheet_start) end;X.apply_eq();X.playing=gp('path');X.play_pos=0;X.play_duration=gn('duration',0);X.remember_tags();X.normalize_apply();remember();if X.online_loaded then X.online_loaded() end;if X.integration_track_start then X.integration_track_start() end;if pending then local t=pending;pending=nil;local p=gp('path');if p and absolute(p):gsub('^ytdl://','')==t.path and t.pos>0 and gb('seekable',true) then mp.commandv('seek',tostring(t.pos),'absolute','exact') end end;X.ui_stack={};set_mode(X.audio_only and prefs.music_mode=='yes' and 'music' or 'clean',true)
    if X.processing_media_loaded then X.processing_media_loaded() end
end)
mp.register_event('end-file',function(event)
    if event.reason=='error' and not (X.watch_native_guest and X.watch_native_guest()) then X.activity_log('Playback','Could not open media') end
end)
mp.register_event('end-file',function(e)
    if X.watch_native_guest and X.watch_native_guest() then
        X.cancel_menu_pause();X.loading_media=nil;X.buffering=false;X.media_loaded=false
        if e.reason=='quit' then X.begin_shutdown() end
        return
    end
    X.cancel_menu_pause();X.loading_media=nil;X.buffering=false;X.music_visualizer_full=nil;if X.timeline_sheet_stop then X.timeline_sheet_stop() end;if X.integration_track_end then X.integration_track_end() end; if e.reason=='quit' then X.begin_shutdown() end;X.osd_event=nil;X.osd_seek_pending=nil;X.media_loaded=false;X.music_session=false;if not X.quitting then X.visualizer_restore() end;X.audio_only=false;X.capture_progress(e.reason=='eof');if X.progress_dirty then X.save_progress() end;X.playing=nil;if current and e.reason=='eof' then current.pos=0 end;save_history();current=nil;if e.reason=='error' then if X.online_failed then X.online_failed(e) end;pending=nil;toast('Could not open media') end end)
mp.register_event('shutdown',function()
    if mode=='settings' then X.remember_settings_tab() end
    if X.integration_shutdown then X.integration_shutdown() end;X.begin_shutdown();X.sound_stop();if X.scan_manifest then os.remove(X.scan_manifest) end
    X.abort_thumbnail();if X.timeline_sheet_shutdown then X.timeline_sheet_shutdown() end;write(path('~~/kairo-cache-index.json'),X.cache_index);X.flush_playback_tags();update_current();if X.progress_dirty then X.save_progress() end;save_history();save_prefs()
    if X.relaunch_when_saved then X.relaunch_when_saved() end
end)
mp.observe_property('time-pos','number',function(_,v) if v then local r,_,position=X.watch_media();X.play_pos=r and position or v;if current then current.pos=v end;X.timeline_changed() end end)
mp.observe_property('duration','number',function(_,v) if v then local r,_,_,duration=X.watch_media();X.play_duration=r and duration or v;if current then current.duration=v end;dirty=true;X.wake('background') end end)
function X.update_window_title()
    local room=X.jam_room and X.jam_room()
    local title
    if room and room.role=='guest' then
        title=room.watch and X.language_text('一緒に観る','Watch Together') or X.language_text('ジャム','Jams')
    else title=idle() and 'Media Player' or '${media-title}' end
    mp.set_property('title','KAIRO / '..title)
end
mp.observe_property('idle-active','bool',function(_,v) if X.quitting or (X.watch_native_guest and X.watch_native_guest()) or (X.watch_restoring and X.watch_restoring()) then return end;X.osd_policy();if v and not dialog and not X.idle_menu_dismissed then X.finish_close_media(X.close_target);X.close_target=nil end; X.update_window_title() end)
mp.observe_property('focused','bool',function(_,focused)
    if focused~=false then return end
    X.cancel_drag()
    -- A modal field must still own Ctrl+V when the user returns from another app.
    if mode~='text-entry' and X.settings_search_finish then X.settings_search_finish() end
end)
mp.observe_property('track-list','native',function()
    if X.watch_native_guest and X.watch_native_guest() then X.audio_only=false
    elseif X.media_loaded and not idle() and not X.visualizer_owned then
        local audio=X.audio_file();if audio and not X.audio_only then X.audio_only=true;if prefs.music_mode=='yes' and (mode=='clean' or mode=='panel') then set_mode('music') end elseif not audio then X.audio_only=false end
    end
    dirty=true;X.wake('background')
end)
local function playback_osd(k,v)
    local r=X.jam_room and X.jam_room()
    if r and r.watch then
        if r.role=='guest' then
            if k=='speed' then v=r.state.watch and (r.state.watch.speed or 1000)/1000 or 1
            elseif k=='pause' then v=r.state.status=='paused'
            elseif k=='sid' or k=='aid' then return end
        elseif k=='pause' and X.watch_sync_paused then v=X.watch_sync_paused(r) end
    end
    X.osd_observe(k,v)
end
mp.observe_property('sid','native',function(k,v) playback_osd(k,v);dirty=true end)
for _,key in ipairs({'aid','chapter'}) do mp.observe_property(key,'native',function(k,v) playback_osd(k,v);dirty=true end) end
mp.observe_property('secondary-sid','native',function() dirty=true end)
mp.observe_property('eof-reached','bool',function(_,reached)
    if reached then X.cancel_menu_pause() end
end)
mp.observe_property('paused-for-cache','bool',function(_,v) X.preview_buffer_changed(v) end)
mp.observe_property('cache-buffering-state','number',function(_,v) X.buffer_pct=v;if X.buffering then dirty=true end end)
mp.observe_property('osd-dimensions','native',function()
    if X.quitting then return end
    local now=mp.get_time()
    local w,h=mp.get_osd_size()
    if not X.resize_check(w,h,now) then return end
    if w==X.osd_w and h==X.osd_h then return end
    X.resize_rendered=now
    render(now,w,h)
    if X.wake then X.wake('resize') end
end)
for _,key in ipairs({'pause','volume','speed','mute','fullscreen','window-maximized','sub-delay','audio-delay'}) do mp.observe_property(key,'native',function(k,v) if k=='pause' or k=='speed' then X.timeline_anchor=nil;X.timeline_visual=nil elseif k=='fullscreen' or k=='window-maximized' then local now=mp.get_time();X.clear_images();X.resize_until=math.max(X.resize_until or 0,now+.25);X.active_until=math.max(X.active_until or 0,X.resize_until+.05) end;if k~='window-maximized' then playback_osd(k,v) end;dirty=true;if X.wake then X.wake((k=='fullscreen' or k=='window-maximized') and 'resize' or 'background') end end) end

mp.register_event('video-reconfig',function() if X.processing_media_loaded then X.processing_media_loaded() end end)

mp.register_event('seek',function() X.timeline_anchor=nil;X.timeline_visual=nil;if X.media_loaded and not (X.watch_internal_seek and X.watch_internal_seek()) and mp.get_time()>=(X.osd_ready_at or 0) then X.osd_seek_pending=true end end)
mp.register_event('playback-restart',function() if X.osd_seek_pending then X.osd_seek_pending=nil;if not X.drag and not (X.osd_event and X.osd_event.kind=='Chapter' and X.osd_event.expires>mp.get_time()) then local pos=gn('time-pos',0);local duration=gn('duration',0);X.osd_emit('再生位置','Seek',clock(pos),duration>0 and clamp(pos/duration,0,1) or nil) end end end)
