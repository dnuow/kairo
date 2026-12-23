-- Room video uses the existing player. The room owns its temporary stream,
-- while the user's queue and display preferences remain local.
local active,restoring,retired
local tracked={'speed','aid','sid','secondary-sid','sub-delay','secondary-sub-delay',
    'sub-visibility','secondary-sub-visibility','sub-pos','secondary-sub-pos','keep-open','idle','demuxer-lavf-format'}
local subtitle_properties={sub_visibility='sub-visibility',secondary_sub_visibility='secondary-sub-visibility',
    sub_delay='sub-delay',secondary_sub_delay='secondary-sub-delay',sub_pos='sub-pos',secondary_sub_pos='secondary-sub-pos'}

local function finite(value,default)
    value=tonumber(value)
    return value and value==value and value~=math.huge and value~=-math.huge and value or default
end

local function native_room()
    local r=X.jam_room and X.jam_room()
    if active and not active.music and r==active.room and r.watch and r.role=='guest' then return active,r end
end

function X.watch_is_transient(file)
    if type(file)~='string' then return false end
    local prefix=active and active.prefix
    return active and active.direct and file==active.url
        or active and file==active.previous and mp.get_time()<active.previous_until
        or prefix and file:sub(1,#prefix)==prefix
        or retired and mp.get_time()<retired.until_at and file:sub(1,#retired.prefix)==retired.prefix or false
end

function X.watch_native_guest() return active~=nil end
function X.room_music_guest() return active and active.music or false end
function X.watch_internal_seek()
    local s=native_room()
    return s and (s.pending_seek~=nil or mp.get_time()<(s.ignore_seek or 0)) or false
end
function X.watch_restoring() return restoring~=nil end

function X.watch_saved_session()
    local saved=active and active.snapshot or restoring
    if not saved then return end
    local queue={}
    for i,entry in ipairs(saved.queue or mp.get_property_native('playlist') or {}) do
        queue[i]={filename=entry.filename,title=entry.title}
    end
    -- Recovery callers receive a detached view of the user's original session.
    return {queue=queue,index=saved.index,position=saved.position,idle=saved.idle,paused=true}
end

local choices={aid=true,sid=true,['secondary-sid']=true}
local function put(s,key,value)
    local expected=value
    if choices[key] and (value=='no' or value==false) then expected=false;value='no' end
    s.expected[key]=expected
    if mp.get_property_native(key)~=expected then mp.set_property_native(key,value) end
end

local function watch_speed(s)
    return clamp(finite(s.room.state.watch and s.room.state.watch.speed,1000)/1000,.25,4)
end

local function target_position(s,now)
    local state=s.room.state or {}
    local clock=state.clock or {}
    local value=finite(clock.presentation_position,finite(state.track and state.track.position,0))/1000
    if clock.paused~=true and state.status=='playing' and not s.room.offline then
        value=value+clamp((now or mp.get_time())-(s.received_at or mp.get_time())
            +finite(state.state_age_ms,0)/1000+(s.transit or 0),0,2)*watch_speed(s)
    end
    local duration=finite(state.track and state.track.duration,0)/1000
    return duration>0 and clamp(value,0,duration) or math.max(0,value)
end

local function source_position(s)
    if not s.loaded or gp('path')~=s.url then return end
    local position=mp.get_property_number('time-pos')
    if s.direct then return position end
    local start=mp.get_property_number('demuxer-start-time')
    if not position or not start then return end
    local clock=s.room.state.clock or {}
    return math.max(0,position+start-finite(clock.offset,10000)/1000+finite(clock.source_start,0)/1000)
end

local function premature_eof(s)
    if s.direct then return false end
    local position=source_position(s)
    if not position then return false end
    local cache=mp.get_property_native('demuxer-cache-state')
    local drained=gb('eof-reached',false)
    if not drained and not (type(cache)=='table' and cache.eof==true) then return false end
    local edge=type(cache)=='table' and finite(cache['cache-end'])
    if edge then
        -- Cache duration excludes packets already handed to the decoders.
        -- Its end timestamp shares time-pos's origin and retains those frames.
        position=position+math.max(0,edge-(gn('time-pos',0)))
    elseif not drained then return false end
    local duration=finite(s.room.state.track and s.room.state.track.duration,0)/1000
    return duration<=0 or position+.15<duration
end

function X.watch_media()
    local s,r=native_room()
    if not s then return end
    local state=r.state or {}
    local track=state.track or {}
    local now=mp.get_time()
    if not state.track and (state.status=='unsupported' or state.status=='waiting') then return r,track,0,0 end
    local position=source_position(s) or target_position(s,now)
    return r,track,position,finite(track.duration,0)/1000
end

local function denied()
    toast(X.ui_text and X.ui_text('Host controls playback') or 'Host controls playback')
end

function X.watch_command()
    if not native_room() then return false end
    denied()
    return true
end

function X.watch_keybindings()
    if X.watch_sync_keybindings then X.watch_sync_keybindings() end
    local s=native_room()
    local quit_enabled=s~=nil
    if quit_enabled~=(X.watch_quit_keys and true or false) then
        X.watch_quit_keys=quit_enabled
        for _,key in ipairs({'q','Q'}) do
            local name='watch-native-quit-'..key
            if quit_enabled then mp.add_forced_key_binding(key,name,function() X.quit() end)
            else mp.remove_key_binding(name) end
        end
    end
    local enabled=s and (mode=='clean' or mode=='panel' or mode:match('^watch%-'))
    if (enabled and true or false)==(X.watch_keys_active and true or false) then return end
    X.watch_keys_active=enabled and true or false
    local keys={'SPACE','p','[',']','BS','SHARP','a','j','J','v','V','z','x',
        'Ctrl+z','Ctrl+x','Shift+LEFT','Shift+RIGHT','Ctrl+LEFT','Ctrl+RIGHT','b','n',',','.'}
    for _,key in ipairs(keys) do
        local name=key=='SPACE' and 'watch-native-pause' or 'watch-native-locked-'..key
        if enabled then mp.add_forced_key_binding(key,name,denied) else mp.remove_key_binding(name) end
    end
end

local function subtitle_time(value)
    value=math.max(0,math.floor(value+.5))
    return string.format('%02d:%02d:%02d.%03d',math.floor(value/3600000),math.floor(value/60000)%60,
        math.floor(value/1000)%60,value%1000)
end

local function subtitle_document(role,track,offset)
    if type(track)~='table' then return end
    local lines={'WEBVTT','','NOTE '..role,''}
    local count=0
    for _,cue in ipairs(track.cues or {}) do
        local start,finish=finite(cue.start),finite(cue['end'])
        if start and finish and finish>start and type(cue.text)=='string' and finish+offset>0 then
            lines[#lines+1]=subtitle_time(start+offset)..' --> '..subtitle_time(finish+offset)
            lines[#lines+1]=cue.text:gsub('&','&amp;'):gsub('<','&lt;'):gsub('>','&gt;'):gsub('\r',''):gsub('\n\n+','\n')
            lines[#lines+1]='';count=count+1
        end
    end
    return count>0 and table.concat(lines,'\n')..'\n' or nil
end

local function subtitle_remove(s,role)
    local entry=s.roles[role];s.roles[role]=nil
    if entry and entry.id then mp.commandv('sub-remove',tostring(entry.id)) end
end

local function subtitles_apply(s)
    if not s.loaded then return end
    if s.original then
        local watch=s.room.state.watch or {}
        put(s,'sub-delay',(watch.sub_delay or 0)/1000)
        put(s,'secondary-sub-delay',(watch.secondary_sub_delay or 0)/1000)
        for _,key in ipairs({'aid','sid','secondary-sid'}) do
            local id=watch[key=='secondary-sid' and 'secondary_sid' or key]
            if id and id~=s.roles[key] then put(s,key,id==0 and 'no' or id);s.roles[key]=id end
        end
        return
    end
    local start=s.direct and 0 or mp.get_property_number('demuxer-start-time')
    if not start then return end
    local state=s.room.state
    local clock=state.clock or {}
    local offset=finite(clock.offset,10000)-start*1000-finite(clock.source_start,0)
    local subtitles=state.subtitles or {}
    local watch=state.watch or {}
    for _,role in ipairs({'primary','secondary'}) do
        local key=role=='primary' and 'sid' or 'secondary-sid'
        local delay=role=='primary' and watch.sub_delay or watch.secondary_sub_delay
        local track=subtitles[role]
        local adjusted=offset+finite(delay,0)
        local layout,shift
        if X.watch_layout then layout,shift=X.watch_layout(s,role,track,adjusted) end
        put(s,role=='primary' and 'sub-delay' or 'secondary-sub-delay',shift or 0)
        local text=layout or subtitle_document(role,track,adjusted)
        if role=='primary' then
            local entry=s.layouts and s.layouts[role]
            s.room.caption_status=track and (layout and 'Original layout'
                or entry and (entry.tries>=3 and 'Text fallback' or 'Loading layout') or 'Text subtitles') or nil
        end
        local previous=s.roles[role]
        if not text then subtitle_remove(s,role);put(s,key,'no')
        elseif not previous or previous.text~=text or previous.host_id~=track.id then
            local uri='memory://'..text
            local format=gp('file-local-options/demuxer-lavf-format','')
            mp.set_property('file-local-options/demuxer-lavf-format',layout and 'ass' or 'webvtt')
            local ok=mp.commandv('sub-add',uri,'auto',track.title or 'Subtitles',track.lang or '')
            mp.set_property('file-local-options/demuxer-lavf-format',format)
            if ok then
                local id
                for _,item in ipairs(mp.get_property_native('track-list') or {}) do
                    if item.type=='sub' and item.external and item['external-filename']==uri then id=item.id end
                end
                if id then
                    s.roles[role]={id=id,host_id=track.id,text=text}
                    put(s,key,id)
                    if previous and previous.id~=id then mp.commandv('sub-remove',tostring(previous.id)) end
                end
            end
        else put(s,key,previous.id) end
    end
end

local function seek_source(s,target)
    local start=s.direct and 0 or mp.get_property_number('demuxer-start-time')
    if not start or not s.loaded or s.pending_seek then return false end
    local clock=s.room.state.clock or {}
    local position=s.direct and target or target-finite(clock.source_start,0)/1000+finite(clock.offset,10000)/1000-start
    if position<-.15 then return false end
    if not gb('seekable',true) then
        local cache=mp.get_property_native('demuxer-cache-state')
        local available=false
        for _,range in ipairs(type(cache)=='table' and cache['seekable-ranges'] or {}) do
            local first,last=finite(range.start),finite(range['end'])
            if first and last and position>=first and position<=last then available=true;break end
        end
        -- Live HLS can only seek inside its cache. A rejected decoder seek
        -- has no seek/restart events, so it must not acquire ownership.
        if not available then return false end
    end
    -- Keep ownership until the decoder acknowledges this seek. A busy video
    -- renderer can deliver its events after a fixed grace period has expired.
    s.pending_seek={observed=false}
    s.last_correction=mp.get_time()
    local ok=mp.commandv('seek',tostring(math.max(0,position)),'absolute','exact')
    if not ok then s.pending_seek=nil end
    return ok and true or false
end

local function correction_target(s,target,position)
    if s.pending_seek or gb('seeking',false) or gb('paused-for-cache',false) or not position then return end
    if s.direct then return gb('seekable',false) and target or nil end
    if target<=position then return target end
    local duration=finite(s.room.state.track and s.room.state.track.duration,0)/1000
    local state=s.room.state
    local held=state.status=='paused' or state.clock and state.clock.paused==true
    local reserve=held and 0
        or (duration>0 and math.min(.6,math.max(0,duration-target)) or .6)
    -- A running clock needs a readiness reserve after a forward correction.
    -- A held clock stays paused for refill after aligning its available frame.
    local available=(gn('demuxer-cache-duration',0))
    local cache=mp.get_property_native('demuxer-cache-state')
    local edge=type(cache)=='table' and finite(cache['cache-end'])
    local current=mp.get_property_number('time-pos')
    if edge and current then
        local forward=math.max(0,edge-current)
        -- Decoder lead can locate a held frame, but cannot satisfy mpv's
        -- demuxer-cache-duration reserve when playback is running.
        available=held and forward or math.min(available,forward)
    end
    if held and edge and current and not gb('seekable',true) then
        -- A paused reader cannot refill beyond its forward cache limit. Move
        -- through an available frame to make space for the held target.
        local wanted=current+target-position
        local next_position
        for _,range in ipairs(type(cache)=='table' and cache['seekable-ranges'] or {}) do
            local first,last=finite(range.start),finite(range['end'])
            if first and last then
                if available>=target-position and wanted>=first and wanted<=last then return target end
                local limit=math.min(current+available-.15,last-.15,wanted-.15)
                if available>.65 and limit>=first and limit-current>=.5 then
                    next_position=math.max(next_position or current,limit)
                end
            end
        end
        if next_position then return position+next_position-current end
        return
    end
    if available>=target-position+reserve then return target end
end

local function apply_state(s,force)
    if not s.loaded or gp('path')~=s.url then return end
    local r,state=s.room,s.room.state
    local now=mp.get_time()
    local clock=state.clock or {}
    local paused=clock.paused==true or state.status=='paused' or state.status=='waiting' or state.status=='unsupported'
    if r.offline and now-(r.offline_since or now)>1.75 then paused=true end
    local position=source_position(s)
    local target=target_position(s,now)
    local changed=s.applied_epoch~=state.epoch
    if changed then s.applied_epoch=state.epoch;s.last_correction=nil end
    local live=state.track and state.track.live==true
    local drift=not live and position and target-position or 0
    local aligned=position and math.abs(drift)<=.08 and not s.pending_seek and not gb('seeking',false)
    if s.held_target and (not paused or changed or target~=s.held_target or aligned) then
        if s.seek_offset then mp.set_property('file-local-options/hr-seek-demuxer-offset',s.seek_offset) end
        s.held_target=nil;s.seek_offset=nil;s.preroll=nil
    end
    local resumed=s.applied_pause==true and not paused
    if changed or paused or live then s.resume_settle_until=nil end
    if changed or paused or live or position and math.abs(drift)<=.1 then
        s.resume_correction=nil
    elseif resumed then s.resume_correction=true end
    s.applied_pause=paused
    s.applying=true
    local correction=not live and correction_target(s,target,position)
    -- Let the resumed stream refill before another small correction.
    if not live and (force or changed or correction)
        and (force or now>=(s.resume_settle_until or 0) or math.abs(drift)>2)
        and (force or changed or s.resume_correction and math.abs(drift)>.1 or paused and math.abs(drift)>.08 or math.abs(drift)>1.1)
        and (not s.last_correction or now-s.last_correction>(s.preroll==4 and 2 or paused and .2 or 1)) then
        -- A resume correction may need a later refill to retain its reserve.
        -- Keep it pending only until that correction or normal playback aligns.
        -- After the HLS window slides, FFmpeg can keep landing on the next
        -- segment. Decode from earlier without moving the requested frame.
        local held=paused and not s.direct and not live and gb('seekable',false)
        if held and s.held_target==target and drift<-.08 and correction then
            s.seek_offset=s.seek_offset or gp('hr-seek-demuxer-offset','0')
            s.preroll=math.min(4,(s.preroll or 0)+math.max(1.5,-drift))
            mp.set_property('file-local-options/hr-seek-demuxer-offset',tostring(math.max(s.preroll,tonumber(s.seek_offset) or 0)))
        end
        if seek_source(s,correction or target) then
            if held then s.held_target=target end
            if s.resume_correction and not s.direct then s.resume_settle_until=now+4 end
            s.resume_correction=nil
        end
    end
    put(s,'pause',paused)
    local speed=watch_speed(s)
    if not paused and math.abs(drift)>.12 then
        if math.abs(drift)<1.1 then speed=speed*(drift>0 and 1.025 or .975)
        -- A large forward jump may not fit the cache. Keep the same bounded
        -- catch-up available while a readiness reserve can support playback.
        elseif drift>0 and not gb('seeking',false) and not gb('paused-for-cache',false)
            and (gn('demuxer-cache-duration',0))>=.6 then speed=speed*1.025 end
    end
    put(s,'speed',speed)
    local watch=state.watch or {}
    if watch.aid~=nil and not s.original then
        local choice=watch.aid==0 and 'no' or nil
        if watch.aid~=0 then
            for _,track in ipairs(mp.get_property_native('track-list') or {}) do
                if track.type=='audio' then choice=track.id;break end
            end
        end
        -- Leave auto selection intact until the demuxer exposes its audio track.
        if choice then put(s,'aid',choice) end
        if choice and choice~='no' and not gb('pause',false) and not gb('paused-for-cache',false)
            and gn('audio-params/samplerate',0)>0 and gn('audio-out-params/samplerate',0)==0 then
            local now=mp.get_time()
            s.output_missing=s.output_missing or now
            if now-s.output_missing>=2 and s.output_retry~=s.url then
                s.output_retry=s.url
                mp.commandv('ao-reload')
                X.activity_log('Watch Together','Retrying guest audio','Decoder ready, output unavailable','warn')
            end
        else s.output_missing=nil end
    end
    for key,property in pairs(subtitle_properties) do
        local value=watch[key]
        if value~=nil and not key:match('_delay$') then put(s,property,value) end
    end
    subtitles_apply(s)
    s.applying=false
    X.play_pos=position or target;X.play_duration=finite(state.track and state.track.duration,0)/1000
    dirty=true
end

-- Keep a single snapshot across music/video handoffs. Never snapshot a room URL.
function X.room_playback_enter(r,music)
    if active and active.room~=r then return false end
    local snapshot
    if active then
        if active.music==music then return true end
        snapshot=active.snapshot
        for _,entry in pairs(active.layouts or {}) do
            if entry.job then mp.abort_async_command(entry.job) end
        end
        if active.url and gp('path')==active.url then mp.commandv('stop') end
    else
        restoring=nil
        update_current();save_history()
        snapshot={queue={},index=gn('playlist-pos',-1),position=gn('time-pos',0),idle=idle(),mode=mode,values={}}
        for _,entry in ipairs(mp.get_property_native('playlist') or {}) do
            snapshot.queue[#snapshot.queue+1]={filename=entry.filename,title=entry.title}
        end
        for _,key in ipairs(tracked) do snapshot.values[key]=mp.get_property_native(key) end
    end
    if X.visualizer_restore then X.visualizer_restore() end
    active={room=r,music=music,prefix=r.url..'/audio/',snapshot=snapshot,expected={},roles={},received_at=mp.get_time()}
    current=nil
    r.native_watch=not music
    r.native_music=music
    r.listener=nil
    mp.set_property_native('user-data/kairo-watch-interactive',false)
    X.audio_only=music
    X.cancel_menu_pause()
    mp.set_property_bool('pause',true)
    X.watch_keybindings()
    return true
end

function X.watch_playback_enter(r)
    return X.room_playback_enter(r,false)
end

function X.room_music_source(r,url)
    local s=active
    if not s or not s.music or s.room~=r then return end
    -- A start-file event can still be queued when a skip replaces the source.
    s.previous=s.url;s.previous_until=mp.get_time()+2
    s.url=url
    s.direct=true
    s.loaded=false
    return true
end

function X.watch_source_confirm_rows()
    local s=native_room()
    local site=s and s.pending_site
    if not site then return {} end
    return {
        {title=X.language_text('リンクを開く','Open link'),sub=site,fn=function()
            if native_room()~=s or s.pending_site~=site then return end
            if not X.watch_approve_site(site) then toast('Site approval could only be saved for this session') end
            s.pending_site=nil
            set_mode('panel',true)
            X.watch_playback_update(s.room)
        end},
        {title=X.language_text('ルームから退出','Leave room'),fn=function() X.jam_leave() end},
    }
end

local function direct_failed(s)
    if s.room.link_failed or s.retry_at then return end
    s.loaded=false;s.loading=false;s.pending_seek=nil
    s.direct_errors=(s.direct_errors or 0)+1
    if X.activity_log then
        X.activity_log('Watch Together','Shared link failed',s.direct_errors==1 and 'Retrying in 1 second'
            or 'Retry failed. Check site access and sign-in','error')
    end
    if s.direct_errors==1 then
        s.retry_at=mp.get_time()+1
    else
        s.room.link_failed=true
        s.presented=false
        set_mode('watch-together',true)
    end
end

function X.watch_retry_link(r)
    local s=active
    if not s or s.room~=r or not r.link_failed then return end
    r.link_failed=nil
    s.direct_errors=0;s.retry_at=mp.get_time()
    X.watch_playback_update(r)
end

function X.watch_playback_update(r,received)
    local s=active
    if not s or s.room~=r then return end
    if received or not s.received_at then
        s.received_at=mp.get_time()
        -- Estimate one-way transit without comparing clocks across machines.
        -- Smooth jitter and cap the effect of isolated slow requests.
        local sample=clamp(finite(r.state_roundtrip,0)*.5,0,.55)
        local deviation=math.abs(sample-(s.transit or sample))
        s.jitter=(s.jitter or 0)*.8+deviation*.2
        s.transit=s.transit and s.transit*.7+sample*.3 or sample
    end
    local state=r.state or {}
    local epoch=type(state.epoch)=='string' and state.epoch:match('^[1-9]%d*$') and state.epoch
    local link,site
    if state.direct_url then link,site=X.watch_direct_url(state.direct_url) end
    local direct=link~=nil and link==state.direct_url
    if state.direct_url and not direct then return end
    if epoch and direct and not X.watch_site_approved(site,r.watch and not s.music and link or nil) then
        if s.pending_site~=site then
            s.pending_site=site
            put(s,'pause',true)
            set_mode('watch-source-confirm')
        end
        return
    elseif s.pending_site then
        s.pending_site=nil
        if mode=='watch-source-confirm' then set_mode('panel',true) end
    end
    local item=state.track and state.track.id
    if item and r.original_wait==item and not direct then
        put(s,'pause',true)
        return
    end
    local original=not direct and r.original and r.original.track==item and r.original.url
    local url=original or direct and state.direct_url or epoch and s.prefix..epoch..'/live.m3u8'
    direct=direct or not not original
    local reload=s.url~=url or s.direct~=direct or (direct and s.item~=item)
    if r.link_failed and reload then s.presented=false end
    if reload then
        r.link_failed=nil;r.link_reason=nil;s.direct_errors=0;s.video_seen=nil
    elseif direct and r.link_failed then return
    elseif direct and s.loaded and not s.video_seen then
        local selected=false
        for _,track in ipairs(mp.get_property_native('track-list') or {}) do
            if track.type=='video' and track.selected and not track.image and not track.albumart then selected=true;break end
        end
        if selected and gn('video-params/w',0)>0 then s.video_seen=true
        elseif mp.get_time()-s.loaded_at>=6 and (not gb('paused-for-cache',false) or mp.get_time()-s.loaded_at>=25) then
            put(s,'pause',true)
            direct_failed(s)
            return
        end
    end
    -- keep-open retains a failed HLS stream without an end-file error. Retry
    -- that stream explicitly instead of waiting for a quality/clock restart.
    local ended=premature_eof(s)
    if s.loaded and (not ended or state.status=='paused') then s.retry_at=nil end
    if state.status=='playing' and s.loaded and not s.direct and not s.original
        and not r.offline and not s.pending_seek and not gb('seeking',false)
        and gb('paused-for-cache',false) and gn('demuxer-cache-duration',0)<.1 then
        local now=mp.get_time()
        s.empty_at=s.empty_at or now
        -- A live playlist can stay open indefinitely after a transport stall.
        -- Retry only a genuinely empty decoder and bound repeated reloads.
        if now-s.empty_at>=10 and now>=(s.reopen_after or 0) and not s.retry_at then
            s.retry_at=now;s.reopen_after=now+30
        end
    else s.empty_at=nil end
    if state.status~='paused' and not s.retry_at and ended then
        s.retry_at=mp.get_time()+1
    end
    if epoch and (reload or (not direct and s.epoch~=epoch) or s.retry_at and mp.get_time()>=s.retry_at
        and (not s.loaded or state.status~='paused')) then
        s.video_seen=nil
        s.delivery=nil;s.samples=nil;s.sample_at=nil;s.refill_start=nil;s.empty_at=nil
        s.output_missing=nil;s.output_retry=nil
        if s.direct and s.url and s.url~=url then s.previous=s.url;s.previous_until=mp.get_time()+2 end
        s.epoch=epoch;s.url=url;s.direct=direct;s.original=original;s.item=item;s.loading=true;s.loaded=false;s.retry_at=nil
        r.caption_status=nil;r.watch_health=nil
        s.roles={};s.expected={pause=true};s.ignore_seek=mp.get_time()+1;s.pending_seek=nil
        s.held_target=nil;s.seek_offset=nil;s.preroll=nil
        r.listen_epoch=epoch;r.listener=true
        local title=state.track and state.track.title or 'Watch Together'
        -- A held file frame can be in the first entry of a refilled manifest.
        -- Starting four entries from its end would skip that frame entirely.
        local start_index=state.track and state.track.live==true and -4 or 0
        -- Retain the window at an old epoch's EOF without changing pause:
        -- that property represents a shared user command, not decoder state.
        local options={pause='yes',idle='yes',['keep-open']='yes',['keep-open-pause']='no',
            ytdl=direct and 'yes' or 'no',['tls-verify']='yes',
            ['save-position-on-quit']='no',['resume-playback']='no',['loop-file']='no',
            ['ab-loop-a']='no',['ab-loop-b']='no',['force-media-title']=title}
        -- A held encoder deliberately stops advancing its live playlist. Some
        -- FFmpeg builds stop after three reloads, even with healthy responses.
        -- Allow a bounded wait across pauses without retrying bad segments more.
        local stream_options={
            ['network-timeout']='8',cache='yes',['cache-secs']='5',['demuxer-readahead-secs']='5',
            -- Our HLS stream has one known video stream and optional AAC.
            -- Probe within the first segment while the room clock holds.
            ['demuxer-lavf-analyzeduration']='0.25',
            ['cache-pause-initial']='yes',['cache-pause-wait']='0.6',['demuxer-lavf-format']='hls',
            ['demuxer-lavf-o']='live_start_index='..start_index..',seg_max_retry=3,max_reload=120'}
        options.vid='auto'
        -- Center the room video without carrying local pan or side margins
        -- into a shared stream. mpv restores these options on the next file.
        if not s.music then
            options['video-align-x']='0'
            options['video-align-y']='0'
            options['video-pan-x']='0'
            options['video-pan-y']='0'
            options['video-margin-ratio-left']='0'
            options['video-margin-ratio-right']='0'
        end
        if original then
            options.ytdl='no'
            options['access-references']='no'
            options['demuxer-lavf-o']='protocol_whitelist=http,tcp'
            options['network-timeout']='30'
            options.cache='yes'
            options['cache-secs']='20'
        elseif direct then
            -- A guest may have previously used an audio-only online format.
            if site=='youtu.be' or site=='youtube.com' or site:match('%.youtube%.com$') or gp('ytdl-format',''):match('^bestaudio') then
                options['ytdl-format']='bestvideo+bestaudio/best'
            end
            if (s.direct_errors or 0)>0 then
                options['ytdl-format']='best[ext=mp4][height<=?1080]/bestvideo[height<=?1080]+bestaudio/best'
                options.hwdec='no'
            end
        else for key,value in pairs(stream_options) do options[key]=value end end
        local ok=mp.command_native({name='loadfile',url=s.url,flags='replace',options=options})
        if ok==nil or ok==false then
            if direct then direct_failed(s) else s.retry_at=mp.get_time()+1 end
        end
    else
        if direct and epoch then s.epoch=epoch;r.listen_epoch=epoch end
        apply_state(s)
    end
end

function X.watch_playback_start()
    local s=active
    if not s then return false end
    if X.watch_is_transient(gp('path')) then return true end
    -- Opening another file deliberately replaces the room, not the new file.
    X.jam_leave(false)
    return false
end

local function restore_playlist_id(index)
    if index>=0 then return mp.get_property_number('playlist/'..index..'/id') end
end

local function restore_path_equal(left,right)
    if left==right then return left~=nil end
    if type(left)~='string' or type(right)~='string' or package.config:sub(1,1)~='\\'
        or left:find('://',1,true) or right:find('://',1,true) then return false end
    return left:gsub('\\','/'):lower()==right:gsub('\\','/'):lower()
end

function X.watch_playback_loaded()
    local s=active
    if s and s.music then
        if s.url and gp('path')==s.url and X.jam_native_loaded then X.jam_native_loaded(s.room) end
        return true
    end
    if s and gp('path')==s.url then
        s.loading=false;s.loaded=true;s.loaded_at=mp.get_time();s.roles={};s.applied_epoch=nil
        X.media_loaded=true;X.audio_only=false;X.loading_media=nil
        apply_state(s,true)
        if not s.presented then
            s.presented=true
            -- A guest may already be reviewing the original while the
            -- first streaming frame loads in the background.
            if not mode:match('^sharing') then X.ui_stack={};set_mode('panel',true) end
        end
        X.watch_keybindings()
        return true
    end
    if restoring then
        local restore=restoring
        local file=gp('path')
        if not file then return false end
        local entry=restore_playlist_id(gn('playlist-pos',-1))
        local same_path=restore_path_equal(file,restore.file)
        local matches
        if entry and restore.entry then matches=entry==restore.entry else matches=same_path end
        if (restore_path_equal(file,restore.displaced) or X.watch_is_transient(file))
            and not (same_path and matches) then return false end
        restoring=nil
        if not matches then return false end
        for key,value in pairs(restore.values) do if value~=nil then mp.set_property_native(key,value) end end
        mp.set_property_bool('pause',true)
        if restore.position>0 and gb('seekable',true) then mp.commandv('seek',tostring(restore.position),'absolute','exact') end
    end
    return false
end

function X.watch_playback_stop(r,restore)
    local s=active
    if not s or s.room~=r then return end
    retired={prefix=s.prefix,until_at=mp.get_time()+30}
    for _,entry in pairs(s.layouts or {}) do
        if entry.job then mp.abort_async_command(entry.job) end
    end
    if s.music and X.visualizer_restore then X.visualizer_restore() end
    active=nil;r.native_watch=nil;r.native_music=nil;r.listener=nil
    X.watch_keybindings()
    if X.quitting then return end
    for key,value in pairs(s.snapshot.values) do if value~=nil then mp.set_property_native(key,value) end end
    if restore==false then return end
    local old=s.snapshot
    local wanted=not old.idle and #old.queue>0 and old.index>=0 and math.min(old.index+1,#old.queue)
    -- mpv takes ownership of the queue below. Keep only the selected load
    -- identity and resume data, not another full Lua copy during decoding.
    restoring=wanted and {file=old.queue[wanted].filename,displaced=s.url,index=wanted-1,
        position=old.position,idle=false,values=old.values} or nil
    mp.set_property('idle','yes');mp.set_property_bool('pause',true)
    mp.commandv('stop');mp.commandv('playlist-clear')
    local selected,added=nil,0
    for i,entry in ipairs(old.queue) do
        local options={pause='yes'}
        if entry.title then options['force-media-title']=entry.title end
        local result=mp.command_native({name='loadfile',url=entry.filename,flags='append',options=options})
        if result then
            if i==wanted then
                selected=added
                restoring.index=added
                restoring.entry=type(result)=='table' and result.playlist_entry_id or restore_playlist_id(added)
            end
            added=added+1
        end
    end
    if selected~=nil and mp.commandv('playlist-play-index',tostring(selected)) then return end
    restoring=nil;set_mode(old.mode=='music' and 'music' or 'home',true)
end

function X.watch_playback_feedback(r)
    local s=active
    if not s or s.room~=r or not s.epoch or not r.state.track then return end
    local buffer=math.max(0,(gn('demuxer-cache-duration',0)))
    local position=source_position(s)
    local starved=s.loaded and (gb('paused-for-cache',false) or premature_eof(s)) or false
    local duration=finite(r.state.track.duration,0)/1000
    local remaining=position and math.max(0,duration-position) or duration
    local aligned=position and (r.state.clock and r.state.clock.paused~=true or math.abs(position-target_position(s))<.45)
    -- Keep enough media for the release message to cross a slow relay.
    -- Do not raise the normal playback threshold or prolong a stalled hold.
    local reserve=.6
    if r.state.status=='buffering' and not s.direct then
        s.refill_start=s.refill_start or mp.get_time()
        if mp.get_time()-s.refill_start<3 then
            reserve=math.max(.6,math.min(2.2,5*(s.transit or 0)+math.min(.45,3*(s.jitter or 0))))
        end
    else s.refill_start=nil end
    local ready=s.loaded and not s.loading and not s.pending_seek and position~=nil and aligned and not starved and not gb('seeking',false)
        and (buffer>=reserve or duration>0 and remaining<=buffer+.15 or gb('eof-reached',false))
    -- Sample the normal pre-roll. Never send a separate bandwidth probe.
    local rate=gn('cache-speed',0)
    local now=mp.get_time()
    if s.sample_at and now-s.sample_at>3 then s.samples=nil;s.delivery=nil end
    if not s.direct and not s.original and rate>0 and s.loaded and not s.pending_seek
        and (not s.sample_at or now-s.sample_at>=.35) then
        s.sample_at=now
        s.delivery=s.delivery and .75*s.delivery+.25*rate or rate
        s.samples=(s.samples or 0)+1
    end
    local measured=(s.samples or 0)>=3 and s.delivery or nil
    r.watch_health={speed=rate,suggest=measured and X.watch_recommend and X.watch_recommend(measured),
        buffer=buffer,drift=position and (position-target_position(s)) or nil,
        starved=starved,ready=ready,epoch=s.epoch}
    -- Older relays validate the exact key set. Send only after negotiation.
    local kbps=r.state.delivery_feedback==true and measured and math.floor(measured*.008+.5)
    return {delivery_kbps=kbps and kbps>0 and math.min(1000000,kbps) or nil,
        epoch=s.epoch,track_id=r.state.track.id,original=s.original and s.loaded and true or nil,ready=ready,buffer_ms=math.floor(math.min(buffer,60)*1000+.5),
        position=math.floor(math.max(0,position or target_position(s))*1000+.5),starved=starved}
end

local function observed(property,value)
    local s=native_room()
    if not s or not s.loaded or s.applying or s.loading or value==s.expected[property] then return end
    denied()
    if s.expected[property]~=nil then
        local value=s.expected[property]
        mp.set_property_native(property,choices[property] and value==false and 'no' or value)
    end
end

for _,property in ipairs({'pause','speed','aid','sid','secondary-sid','sub-delay','secondary-sub-delay',
    'sub-visibility','secondary-sub-visibility','sub-pos','secondary-sub-pos'}) do
    mp.observe_property(property,'native',observed)
end
mp.register_event('seek',function()
    local s=native_room()
    if s and s.pending_seek then s.pending_seek.observed=true;return end
    if not s or not s.loaded or s.applying or mp.get_time()<(s.ignore_seek or 0) then return end
    denied()
    seek_source(s,target_position(s))
end)
mp.register_event('playback-restart',function()
    local s=native_room()
    -- A restart queued by the initial file load can precede our seek event.
    -- Only the restart following an observed seek completes that correction.
    if s and s.pending_seek and s.pending_seek.observed then s.pending_seek=nil end
end)
mp.register_event('end-file',function(event)
    local s=active
    if not s then
        local restore=restoring
        if restore and restore.entry and event.playlist_entry_id==restore.entry then
            -- A playlist redirect has a known replacement identity; another
            -- terminal event must not leave stale seek/settings behind.
            local redirected=event.reason=='redirect' and tonumber(event.playlist_insert_id)
            if redirected and redirected>0 then restore.entry=redirected;restore.file=nil
            else restoring=nil end
        end
        return
    end
    if s.music then
        if X.jam_native_ended then X.jam_native_ended(s.room,event) end
        return
    end
    s.loaded=false;s.pending_seek=nil
    if event.reason=='error' then
        s.loading=false
        if s.direct then
            direct_failed(s)
        else s.retry_at=mp.get_time()+1 end
    end
end)
