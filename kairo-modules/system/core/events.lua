function X.toggle_fullscreen()
    local now=mp.get_time()
    -- Let the size observer handle the actual change, keeping artwork
    -- visible until there is a new client area to draw into.
    X.window_transition=now+.6
    X.active_until=math.max(X.active_until or 0,now+.65)
    dirty=true
    if X.wake then X.wake('resize') end
    if not X.quitting then mp.commandv('cycle','fullscreen') end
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
local playback_errors={
    {{'429','too many requests'},'リクエストが多すぎます (429)','Too many requests (429). Try again later'},
    {{'private video','private track','members-only'},'非公開または会員限定です','Private or members-only media'},
    {{'certificate verify failed','tls handshake','ssl certificate'},'安全な接続に失敗しました。時計を確認してください','Secure connection failed. Check the system clock'},
    {{'getaddrinfo','resolve host','name resolution','name or service not known'},'サイト名を解決できません (DNS)','Could not resolve the site address (DNS)'},
    {{'timed out','timeout'},'接続がタイムアウトしました','Connection timed out. Try again'},
    {{'connection refused','connection reset','network is unreachable'},'サイトに接続できません','Could not connect to the site'},
    {{'403 forbidden','http error 403'},'アクセスが拒否されました (403)','Site denied access (403)'},
    {{'http error 404','404 not found'},'リンク先が見つかりません (404)','Media not found (404). Check the link'},
    {{'unsupported url'},'未対応のリンクです','Unsupported link. Check the site and URL'},
    {{'format is not available','no video formats'},'形式がありません。画質を自動にしてください','Format unavailable. Try Automatic quality'},
    {{'video unavailable','track unavailable','has been removed'},'メディアが利用できません','Media is unavailable or was removed'},
    {{'failed to launch','not found or not executable','could not find yt-dlp'},'yt-dlp を起動できません','Could not start yt-dlp. Check installation'},
    {{'challenge solving failed','javascript runtime'},'yt-dlp と Deno を確認してください','YouTube verification failed. Check yt-dlp and Deno'},
}
local media_error,buffer_since
local function playback_message(event)
    return (X.media_server_playback_error and X.media_server_playback_error(event)) or media_error or 'Could not open media'
end
local function playback_context()
    local scope=(gp('path','') or ''):match('^%a[%w+.-]*://') and 'Network' or 'Local'
    local waited=X.loading_media and type(X.loading_media)=='number' and math.floor((mp.get_time()-X.loading_media)*1000)
    return scope..(waited and ' | '..waited..' ms' or '')
end
if mp.enable_messages then
    mp.enable_messages('error')
    mp.register_event('log-message',function(event)
        if event.prefix~='ytdl_hook' then return end
        local text=(event.text or ''):lower()
        if text:find('geo restriction',1,true) or text:find('not available in your country',1,true) then
            media_error=X.language_text('この地域では再生できません','This media is unavailable in your region')
        elseif text:find('drm protected',1,true) then
            media_error=X.language_text('DRM保護されたメディアです','This media is protected by DRM')
        elseif text:find('sign in to confirm',1,true) then
            media_error=X.language_text('サイトでログイン認証が必要です','The site requires sign-in verification')
        elseif not media_error then
            for _,rule in ipairs(playback_errors) do
                for _,part in ipairs(rule[1]) do
                    if text:find(part,1,true) then media_error=X.language_text(rule[2],rule[3]);return end
                end
            end
        end
    end)
end

-- Volume belongs to the player. Keep resume positions, but do not save
-- per-file levels that could override a quieter session on the next play.
local previous_volume=gn('volume',nil)
if mp.commandv then mp.commandv('change-list','watch-later-options','remove','volume') end

local observed,observed_set={},{}
X.observed=observed;X.observed_set=observed_set
local file_observed_props={'track-list','chapter-list','ab-loop-a','ab-loop-b','video-params','audio-params','audio-codec-name'}
local function reset_file_observed()
    for _,k in ipairs(file_observed_props) do observed[k]=nil;observed_set[k]=nil end
end
function X.obs_prop(k,default,fn)
    if observed_set[k] then
        local v=observed[k]
        if v~=nil then return v end
        return default
    end
    return fn(k,default)
end
function X.track_list()
    if observed_set['track-list'] then return observed['track-list'] or {} end
    return mp.get_property_native('track-list') or {}
end

mp.register_event('start-file',function()
    reset_file_observed()
    -- mpv applies older watch-later entries before start-file, even when
    -- volume is no longer saved. Never raise a quieter level on load.
    local level=gn('volume',nil)
    if level and previous_volume and level>previous_volume then
        mp.set_property_number('volume',previous_volume)
    end
    X.history_candidate=nil
    media_error=nil;buffer_since=nil
    if X.processing_start_file then X.processing_start_file() end
    X.cancel_menu_pause()
    if X.thumb_job and not X.thumb_job.item.discord_artwork then X.abort_thumbnail() end
    X.loading_media=mp.get_time();X.buffering=false;X.timeline_anchor=nil;X.timeline_visual=nil;X.music_visualizer_full=nil;X.music_tag_cache=nil; if X.integration_track_end then X.integration_track_end() end; X.osd_event=nil;X.osd_seek_pending=nil;X.osd_ready_at=math.huge; update_current();X.defer_playback_save();current=nil;dirty=true;if X.wake then X.wake('background') end end)
mp.register_event('file-loaded',function()
    reset_file_observed()
    if X.activity_log then
        local watch=X.watch_native_guest and X.watch_native_guest()
        X.activity_log(X.room_music_guest and X.room_music_guest() and 'Jams' or watch and 'Watch Together' or 'Playback','Media opened',
            playback_context()..(gp('aid')=='no' and ' | Audio off' or ''))
    end
    if X.watch_playback_loaded and X.watch_playback_loaded() then
        X.loading_media=nil;X.buffering=false;X.music_tag_cache=nil;X.audio_only=X.room_music_guest and X.room_music_guest() or false;X.music_session=false
        X.osd_ready_at=mp.get_time()+.3;X.media_loaded=true;X.osd_policy();X.idle_menu_dismissed=false
        X.playing=gp('path');X.apply_eq();X.normalize_apply()
        if X.audio_only and X.visualizer_apply then X.visualizer_apply() end
        if X.processing_media_loaded then X.processing_media_loaded() end
        return
    end
    X.loading_media=nil;X.buffering=false;X.music_tag_cache=nil;
    X.osd_ready_at=mp.get_time()+.5;X.media_loaded=true;X.osd_policy();X.music_session=false;X.idle_menu_dismissed=false;X.audio_only=X.audio_file();if X.timeline_sheet_start then mp.add_timeout(.4,X.timeline_sheet_start) end;X.apply_eq();X.playing=gp('path');X.play_pos=0;X.play_duration=gn('duration',0);X.remember_tags();X.normalize_apply();remember();if X.online_loaded then X.online_loaded() end;if X.integration_track_start then X.integration_track_start() end;if pending then local t=pending;pending=nil;local p=gp('path');if p and absolute(p):gsub('^ytdl://','')==t.path and t.pos>0 and gb('seekable',true) then mp.commandv('seek',tostring(t.pos),'absolute','exact') end end;X.ui_stack={};set_mode(X.audio_only and prefs.music_mode=='yes' and 'music' or 'clean',true)
    if X.processing_media_loaded then X.processing_media_loaded() end
end)
mp.register_event('end-file',function(event)
    reset_file_observed()
    X.history_candidate=nil
    if event.reason~='error' then return end
    if X.watch_native_guest and X.watch_native_guest() then
        local r=X.jam_room()
        if r and media_error then
            r.link_reason=media_error
            X.activity_log(r.native_music and 'Jams' or 'Watch Together',media_error,playback_context(),'error')
        end
    else
        X.activity_log('Playback',playback_message(event),playback_context(),'error')
    end
end)
mp.register_event('end-file',function(e)
    local message=e.reason=='error' and playback_message(e)
    if X.shader_guard_restore then X.shader_guard_restore() end
    if X.watch_native_guest and X.watch_native_guest() then
        X.cancel_menu_pause();X.loading_media=nil;X.buffering=false;X.media_loaded=false
        if e.reason=='quit' then X.begin_shutdown() end
        return
    end
    X.cancel_menu_pause();X.loading_media=nil;X.buffering=false;X.music_visualizer_full=nil;if X.timeline_sheet_stop then X.timeline_sheet_stop() end;if X.integration_track_end then X.integration_track_end() end; if e.reason=='quit' then X.begin_shutdown() end;X.osd_event=nil;X.osd_seek_pending=nil;X.media_loaded=false;X.music_session=false;if not X.quitting then X.visualizer_restore() end;X.audio_only=false;X.capture_progress(e.reason=='eof')
    X.playing=nil
    if current and e.reason=='eof' then current.pos=0;current.finished=true end
    X.defer_playback_save();current=nil
    if message then if X.online_failed then X.online_failed(e,media_error) end;pending=nil;toast(message) end end)
mp.register_event('shutdown',function()
    if mode=='settings' then X.remember_settings_tab() end
    if X.integration_shutdown then X.integration_shutdown() end;X.begin_shutdown();X.sound_stop();if X.scan_manifest then os.remove(X.scan_manifest) end
    X.abort_thumbnail()
    if X.timeline_sheet_shutdown then X.timeline_sheet_shutdown() end
    if X.cache_index_dirty then write(path('~~/kairo-cache-index.json'),X.cache_index) end
    X.flush_playback_tags()
    update_current()
    if X.progress_dirty then X.save_progress() end
    save_history()
    save_prefs()
    if X.relaunch_when_saved then X.relaunch_when_saved() end
end)
mp.observe_property('time-pos','number',function(_,v) if v then local r,_,position=X.watch_media();X.play_pos=r and position or v;if X.history_candidate then X.history_candidate.sample(v) end;if current then current.pos=v end;X.timeline_changed() end end)
mp.observe_property('duration','number',function(_,v) if v then local r,_,_,duration=X.watch_media();X.play_duration=r and duration or v;if current then current.duration=v end;dirty=true;X.wake('background') end end)
function X.update_window_title()
    local room=X.jam_room and X.jam_room()
    local title
    if room and room.role=='guest' then
        title=room.watch and X.language_text('一緒に観る','Watch Together') or X.language_text('ジャム','Jams')
    else title=idle() and 'Media Player' or '${media-title}' end
    mp.set_property('title','KAIRO / '..title)
end
mp.observe_property('idle-active','bool',function(_,v) X.idle_sample=v;if X.quitting or (X.watch_native_guest and X.watch_native_guest()) or (X.watch_restoring and X.watch_restoring()) then return end;X.osd_policy();if v and not dialog and not X.idle_menu_dismissed then X.finish_close_media(X.close_target);X.close_target=nil end; X.update_window_title() end)
mp.observe_property('focused','bool',function(_,focused)
    if focused~=false then return end
    X.cancel_drag()
    -- A modal field must still own Ctrl+V when the user returns from another app.
    if mode~='text-entry' and X.settings_search_finish then X.settings_search_finish() end
end)
for _,spec in ipairs({
    {'current-vo','string',false},{'chapter-list','native',true},{'ab-loop-a','native',true},{'ab-loop-b','native',true},
    {'video-params','native',false},{'audio-params','native',true},{'audio-codec-name','string',true},
    {'loop-file','string',true},{'loop-playlist','string',true},{'seeking','bool',false},{'volume-max','number',true},
}) do
    local k,redraw=spec[1],spec[3]
    mp.observe_property(k,spec[2],function(_,v)
        local changed=not observed_set[k] or observed[k]~=v
        observed[k]=v;observed_set[k]=true
        if redraw and changed then dirty=true;if X.wake then X.wake('background') end end
    end)
end

mp.observe_property('track-list','native',function(_,v)
    observed['track-list']=v;observed_set['track-list']=true
    if X.watch_native_guest and X.watch_native_guest() then X.audio_only=X.room_music_guest and X.room_music_guest() or false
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
mp.observe_property('sid','native',function(k,v) observed['track-list']=nil;observed_set['track-list']=nil;playback_osd(k,v);dirty=true end)
for _,key in ipairs({'aid','chapter'}) do mp.observe_property(key,'native',function(k,v) if k=='aid' then observed['track-list']=nil;observed_set['track-list']=nil end;playback_osd(k,v);dirty=true end) end
mp.observe_property('secondary-sid','native',function() observed['track-list']=nil;observed_set['track-list']=nil;dirty=true end)
mp.observe_property('eof-reached','bool',function(_,reached)
    if reached then X.cancel_menu_pause() end
end)
mp.observe_property('paused-for-cache','bool',function(_,v)
    observed['paused-for-cache']=v;observed_set['paused-for-cache']=true
    if v and X.shader_guard_reset then X.shader_guard_reset() end
    if X.history_candidate then X.history_candidate.at=nil end
    if v then buffer_since=buffer_since or mp.get_time()
    elseif buffer_since then
        local elapsed=mp.get_time()-buffer_since
        if elapsed>=1 and X.activity_log then
            X.activity_log(X.room_music_guest and X.room_music_guest() and 'Jams'
                or X.watch_native_guest and X.watch_native_guest() and 'Watch Together' or 'Playback',
                'Buffering ended',math.floor(elapsed*1000)..' ms waiting | '..math.floor(gn('cache-speed',0)/1024)..' KiB per second','warn')
        end
        buffer_since=nil
    end
    X.preview_buffer_changed(v)
end)
mp.observe_property('cache-buffering-state','number',function(_,v) X.buffer_pct=v;if X.buffering then dirty=true end end)
-- Let animation ticks prepare the next layout while the previous one
-- presents. The renderer still verifies actual size before submission.
mp.observe_property('mouse-pos','native',function(_,p)
    local prev=X.pointer_sample
    X.pointer_sample=p
    -- A script or input.conf can own MOUSE_MOVE. Wake on actual position changes too.
    if p and X.wake
        and (not prev or p.x~=prev.x or p.y~=prev.y or p.hover~=prev.hover) then
        X.wake('pointer')
    end
end)
mp.observe_property('osd-dimensions','native',function()
    if X.quitting then return end
    local now=mp.get_time()
    local w,h=mp.get_osd_size()
    if not X.resize_check(w,h,now) then return end
    if w==X.osd_w and h==X.osd_h then return end
    -- Coalesce size notifications. The UI timer samples the latest dimensions.
    dirty=true
    if X.wake then X.wake('resize') end
end)
-- Sliders, keyboard shortcuts, wheel and media keys share the same level.
-- Ignore the initial observation so a fresh launch still honors mpv.conf.
local volume_timer
mp.observe_property('volume','number',function(_,value)
    if not value or value==previous_volume or X.quitting then return end
    previous_volume=value
    if stored.volume==value then return end
    stored.volume=value
    if volume_timer then volume_timer:kill() end
    volume_timer=mp.add_timeout(.6,function()
        volume_timer=nil
        if not X.quitting then save_prefs({k='volume'}) end
    end)
end)

for _,key in ipairs({'pause','volume','speed','mute','fullscreen','window-maximized','sub-delay','audio-delay'}) do mp.observe_property(key,'native',function(k,v) observed[k]=v;observed_set[k]=true;if k=='pause' or k=='speed' then if X.history_candidate then X.history_candidate.at=nil end;X.timeline_anchor=nil;X.timeline_visual=nil elseif k=='fullscreen' or k=='window-maximized' then local now=mp.get_time();X.window_transition=now+.25;X.active_until=math.max(X.active_until or 0,now+.30) end;if k~='window-maximized' then playback_osd(k,v) end;dirty=true;if X.wake then X.wake((k=='fullscreen' or k=='window-maximized') and 'resize' or 'background') end end) end

mp.register_event('video-reconfig',function() observed['video-params']=nil;observed_set['video-params']=nil;observed['track-list']=nil;observed_set['track-list']=nil;if X.processing_media_loaded then X.processing_media_loaded() end end)

mp.register_event('seek',function() if X.shader_guard_reset then X.shader_guard_reset() end;if X.history_candidate then X.history_candidate.at=nil end;X.timeline_anchor=nil;X.timeline_visual=nil;if X.media_loaded and not (X.watch_internal_seek and X.watch_internal_seek()) and mp.get_time()>=(X.osd_ready_at or 0) then X.osd_seek_pending=true end end)
mp.register_event('playback-restart',function() if X.osd_seek_pending then X.osd_seek_pending=nil;if not X.drag and not (X.osd_event and X.osd_event.kind=='Chapter' and X.osd_event.expires>mp.get_time()) then local pos=gn('time-pos',0);local duration=gn('duration',0);X.osd_emit('再生位置','Seek',clock(pos),duration>0 and clamp(pos/duration,0,1) or nil) end end end)
