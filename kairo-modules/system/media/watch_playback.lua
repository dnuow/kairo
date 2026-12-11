-- Room video uses the existing player. The room owns its temporary stream,
-- while the user's queue and display preferences remain local.
local active,restoring,retired
local tracked={'speed','aid','sid','secondary-sid','sub-delay','secondary-sub-delay',
    'sub-visibility','secondary-sub-visibility','sub-pos','secondary-sub-pos','keep-open','idle'}
local subtitle_properties={sub_visibility='sub-visibility',secondary_sub_visibility='secondary-sub-visibility',
    sub_delay='sub-delay',secondary_sub_delay='secondary-sub-delay',sub_pos='sub-pos',secondary_sub_pos='secondary-sub-pos'}

local function finite(value,default)
    value=tonumber(value)
    return value and value==value and value~=math.huge and value~=-math.huge and value or default
end

local function native_room()
    local r=X.jam_room and X.jam_room()
    if active and r==active.room and r.watch and r.role=='guest' then return active,r end
end

function X.watch_is_transient(file)
    if type(file)~='string' then return false end
    local prefix=active and active.prefix
    return prefix and file:sub(1,#prefix)==prefix
        or retired and mp.get_time()<retired.until_at and file:sub(1,#retired.prefix)==retired.prefix or false
end

function X.watch_native_guest() return native_room()~=nil end
function X.watch_internal_seek()
    local s=native_room()
    return s and mp.get_time()<(s.ignore_seek or 0) or false
end
function X.watch_restoring() return restoring~=nil end

function X.watch_saved_session()
    local saved=active and active.snapshot or restoring
    if not saved then return end
    local queue={}
    for i,entry in ipairs(saved.queue) do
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
            +finite(state.state_age_ms,0)/1000,0,2)*watch_speed(s)
    end
    local duration=finite(state.track and state.track.duration,0)/1000
    return duration>0 and clamp(value,0,duration) or math.max(0,value)
end

local function source_position(s)
    if not s.loaded or gp('path')~=s.url then return end
    local position=mp.get_property_number('time-pos')
    local start=mp.get_property_number('demuxer-start-time')
    if not position or not start then return end
    local clock=s.room.state.clock or {}
    return math.max(0,position+start-finite(clock.offset,10000)/1000+finite(clock.source_start,0)/1000)
end

local function premature_eof(s)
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
    if s.preview_until and now>s.preview_until then s.preview_position=nil;s.preview_until=nil end
    local position=s.preview_position or source_position(s) or target_position(s,now)
    return r,track,position,finite(track.duration,0)/1000
end

function X.watch_preview_position(position)
    local s=native_room()
    if not s then return false end
    s.preview_position=math.max(0,finite(position,0));s.preview_until=mp.get_time()+5
    dirty=true
    return true
end

function X.watch_cancel_preview()
    local s=native_room()
    if s and not s.pending_seek then s.preview_position=nil;s.preview_until=nil end
end

local function denied()
    toast(X.ui_text and X.ui_text('Host controls playback') or 'Host controls playback')
end

function X.watch_command(action,value)
    local s,r=native_room()
    if not s then return false end
    if not X.jam_can_control(r) then denied();return true end
    if action=='seek-relative' then
        local _,_,position=X.watch_media()
        action,value='seek',(position or 0)+finite(value,0)
    end
    if action=='seek' then
        local track=r.state.track or {}
        if track.can_seek==false or track.live==true or finite(track.duration,0)<=0 then return true end
        value=clamp(finite(value,0),0,track.duration/1000)
        X.watch_preview_position(value)
        s.resume_correction=nil
        s.pending_seek=value;s.pending_seek_at=mp.get_time()
        X.jam_control('seek',value)
        if X.osd_emit then X.osd_emit('再生位置','Seek',clock(value),track.duration>0 and value*1000/track.duration or nil) end
    elseif action=='settings' then
        if type(value)=='table' then
            s.wanted=s.wanted or {}
            for key,v in pairs(value) do s.wanted[key]={value=v,until_at=mp.get_time()+4,track=r.state.track.id} end
            X.jam_watch_change(value)
        end
    elseif action=='speed' then
        X.watch_command('settings',{speed=math.floor(clamp(finite(value,1000),250,4000)+.5)})
    elseif action=='play' or action=='pause' or action=='toggle' or action=='previous' or action=='next' then
        X.jam_control(action)
    end
    return true
end

local function setting_value(s,key)
    local desired=s.wanted and s.wanted[key]
    local state=s.room.state
    if desired and state.watch and state.watch[key]==desired.value then s.wanted[key]=nil;desired=nil end
    if desired and desired.until_at>mp.get_time() and state.track and desired.track==state.track.id then return desired.value end
    return state.watch and state.watch[key]
end

local function cycle_track(s,key,list)
    local entries={{id=0}}
    for _,track in ipairs(s.room.state.watch and s.room.state.watch[list] or {}) do
        if key~='secondary_sid' or track.id~=setting_value(s,'sid') then entries[#entries+1]=track end
    end
    local selected=setting_value(s,key) or 0
    local index=0
    for i,item in ipairs(entries) do if item.id==selected then index=i end end
    X.watch_command('settings',{[key]=entries[index%#entries+1].id})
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
    local keys={
        {'SPACE','pause',function() X.watch_command('toggle') end},
        {'p','pause-alt',function() X.watch_command('toggle') end},
        {'[','slower',function() X.watch_command('speed',(setting_value(s,'speed') or 1000)*.9) end},
        {']','faster',function() X.watch_command('speed',(setting_value(s,'speed') or 1000)*1.1) end},
        {'BS','normal-speed',function() X.watch_command('speed',1000) end},
        {'SHARP','audio',function() cycle_track(s,'aid','audio_tracks') end},
        {'a','audio-letter',function() cycle_track(s,'aid','audio_tracks') end},
        {'j','subtitles',function() cycle_track(s,'sid','subtitle_tracks') end},
        {'J','secondary',function() cycle_track(s,'secondary_sid','subtitle_tracks') end},
        {'v','sub-visible',function() X.watch_command('settings',{sub_visibility=not setting_value(s,'sub_visibility')}) end},
        {'V','second-visible',function() X.watch_command('settings',{secondary_sub_visibility=not setting_value(s,'secondary_sub_visibility')}) end},
        {'z','primary-earlier',function() X.watch_command('settings',{sub_delay=clamp((setting_value(s,'sub_delay') or 0)-100,-300000,300000)}) end},
        {'x','primary-later',function() X.watch_command('settings',{sub_delay=clamp((setting_value(s,'sub_delay') or 0)+100,-300000,300000)}) end},
        {'Ctrl+z','secondary-earlier',function() X.watch_command('settings',{secondary_sub_delay=clamp((setting_value(s,'secondary_sub_delay') or 0)-100,-300000,300000)}) end},
        {'Ctrl+x','secondary-later',function() X.watch_command('settings',{secondary_sub_delay=clamp((setting_value(s,'secondary_sub_delay') or 0)+100,-300000,300000)}) end},
        {'Shift+LEFT','seek-back',function() X.watch_command('seek-relative',-30) end},
        {'Shift+RIGHT','seek-forward',function() X.watch_command('seek-relative',30) end},
        {'Ctrl+LEFT','previous',function() X.watch_command('previous') end},
        {'Ctrl+RIGHT','next',function() X.watch_command('next') end},
        {'b','previous-letter',function() X.watch_command('previous') end},
        {'n','next-letter',function() X.watch_command('next') end},
        {',','frame-back',function() X.watch_command('pause');X.watch_command('seek-relative',-1/math.max(1,(gn('container-fps',24)))) end},
        {'.','frame-forward',function() X.watch_command('pause');X.watch_command('seek-relative',1/math.max(1,(gn('container-fps',24)))) end},
    }
    for _,entry in ipairs(keys) do
        local name='watch-native-'..entry[2]
        if enabled then mp.add_forced_key_binding(entry[1],name,entry[3]) else mp.remove_key_binding(name) end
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
    local start=mp.get_property_number('demuxer-start-time')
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
        local text=subtitle_document(role,track,offset+finite(delay,0))
        local previous=s.roles[role]
        if not text then subtitle_remove(s,role);put(s,key,'no')
        elseif not previous or previous.text~=text or previous.host_id~=track.id then
            local uri='memory://'..text
            local format=gp('demuxer-lavf-format','')
            mp.set_property('demuxer-lavf-format','webvtt')
            local ok=mp.commandv('sub-add',uri,'auto',track.title or 'Subtitles',track.lang or '')
            mp.set_property('demuxer-lavf-format',format)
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
    local start=mp.get_property_number('demuxer-start-time')
    if not start or not s.loaded then return false end
    local clock=s.room.state.clock or {}
    local position=target-finite(clock.source_start,0)/1000+finite(clock.offset,10000)/1000-start
    if position<-.15 then return false end
    s.ignore_seek=mp.get_time()+.65
    s.last_correction=mp.get_time()
    mp.commandv('seek',tostring(math.max(0,position)),'absolute','exact')
    return true
end

local function correction_ready(s,target,position)
    if gb('seeking',false) or gb('paused-for-cache',false) or not position then return false end
    if target<=position then return true end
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
    return available>=target-position+reserve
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
    if changed then s.applied_epoch=state.epoch;s.last_correction=nil;s.pending_seek=nil;s.preview_position=nil;s.preview_until=nil end
    if s.pending_seek and (now-(s.pending_seek_at or now)>5 or math.abs(target-s.pending_seek)<.8) then
        s.pending_seek=nil;s.preview_position=nil;s.preview_until=nil
    end
    local live=state.track and state.track.live==true
    local drift=not live and position and target-position or 0
    local resumed=s.applied_pause==true and not paused
    if changed or paused or live or s.pending_seek or position and math.abs(drift)<=.1 then
        s.resume_correction=nil
    elseif resumed then s.resume_correction=true end
    s.applied_pause=paused
    s.applying=true
    if not live and (force or changed or correction_ready(s,target,position))
        and (force or changed or s.resume_correction and math.abs(drift)>.1 or paused and math.abs(drift)>.08 or math.abs(drift)>1.1) and not s.pending_seek
        and (not s.last_correction or now-s.last_correction>(paused and .2 or 1)) then
        -- A resume correction may need a later refill to retain its reserve.
        -- Keep it pending only until that correction or normal playback aligns.
        if seek_source(s,target) then s.resume_correction=nil end
    end
    put(s,'pause',paused)
    local speed=watch_speed(s)
    if not paused and not s.pending_seek and math.abs(drift)>.12 then
        if math.abs(drift)<1.1 then speed=speed*(drift>0 and 1.025 or .975)
        -- A large forward jump may not fit the cache. Keep the same bounded
        -- catch-up available while a readiness reserve can support playback.
        elseif drift>0 and not gb('seeking',false) and not gb('paused-for-cache',false)
            and (gn('demuxer-cache-duration',0))>=.6 then speed=speed*1.025 end
    end
    put(s,'speed',speed)
    mp.set_property_native('user-data/kairo-watch-interactive',X.jam_can_control(r) and true or false)
    local watch=state.watch or {}
    if watch.aid~=nil then
        local choice='no'
        if watch.aid~=0 then
            for _,track in ipairs(mp.get_property_native('track-list') or {}) do
                if track.type=='audio' then choice=track.id;break end
            end
        end
        put(s,'aid',choice)
    end
    for key,property in pairs(subtitle_properties) do
        local value=watch[key]
        if value~=nil then put(s,property,key:match('_delay$') and 0 or value) end
    end
    subtitles_apply(s)
    s.applying=false
    X.play_pos=position or target;X.play_duration=finite(state.track and state.track.duration,0)/1000
    dirty=true
end

function X.watch_playback_enter(r)
    if active then return active.room==r end
    update_current();save_history()
    local snapshot={queue={},index=gn('playlist-pos',-1),position=gn('time-pos',0),idle=idle(),mode=mode,values={}}
    for _,entry in ipairs(mp.get_property_native('playlist') or {}) do
        snapshot.queue[#snapshot.queue+1]={filename=entry.filename,title=entry.title}
    end
    for _,key in ipairs(tracked) do snapshot.values[key]=mp.get_property_native(key) end
    active={room=r,prefix=r.url..'/audio/',snapshot=snapshot,expected={},roles={},received_at=mp.get_time()}
    current=nil
    r.native_watch=true
    X.audio_only=false
    X.cancel_menu_pause()
    mp.set_property_bool('pause',true)
    X.watch_keybindings()
    return true
end

function X.watch_playback_update(r,received)
    local s=active
    if not s or s.room~=r then return end
    if received or not s.received_at then s.received_at=mp.get_time() end
    local state=r.state or {}
    local epoch=type(state.epoch)=='string' and state.epoch:match('^[1-9]%d*$') and state.epoch
    -- keep-open retains a failed HLS stream without an end-file error. Retry
    -- that stream explicitly instead of waiting for a quality/clock restart.
    local ended=premature_eof(s)
    if s.loaded and (not ended or state.status=='paused' or s.pending_seek) then s.retry_at=nil end
    if state.status~='paused' and not s.retry_at and not s.pending_seek and ended then
        s.retry_at=mp.get_time()+1
    end
    if epoch and (s.epoch~=epoch or s.retry_at and mp.get_time()>=s.retry_at
        and (not s.loaded or state.status~='paused')) then
        s.epoch=epoch;s.url=s.prefix..epoch..'/live.m3u8';s.loading=true;s.loaded=false;s.retry_at=nil
        s.roles={};s.expected={pause=true};s.ignore_seek=mp.get_time()+1
        r.listen_epoch=epoch;r.listener=true
        local title=state.track and state.track.title or 'Watch Together'
        -- A held file frame can be in the first entry of a refilled manifest.
        -- Starting four entries from its end would skip that frame entirely.
        local start_index=state.track and state.track.live==true and -4 or 0
        -- Retain the window at an old epoch's EOF without changing pause:
        -- that property represents a shared user command, not decoder state.
        local options={pause='yes',idle='yes',['keep-open']='yes',['keep-open-pause']='no',ytdl='no',['tls-verify']='yes',
            ['save-position-on-quit']='no',['resume-playback']='no',['loop-file']='no',
            ['ab-loop-a']='no',['ab-loop-b']='no',
            ['network-timeout']='8',cache='yes',['cache-secs']='3',['demuxer-readahead-secs']='3',
            ['cache-pause-initial']='yes',['cache-pause-wait']='0.6',['demuxer-lavf-format']='hls',
            ['demuxer-lavf-o']='live_start_index='..start_index..',seg_max_retry=3',['force-media-title']=title}
        local ok=mp.command_native({name='loadfile',url=s.url,flags='replace',options=options})
        if ok==nil or ok==false then s.retry_at=mp.get_time()+1 end
    else apply_state(s) end
end

function X.watch_playback_start()
    local s=active
    if not s then return false end
    if X.watch_is_transient(gp('path')) then return true end
    -- Opening another file deliberately replaces the room, not the new file.
    X.jam_leave(false)
    return false
end

function X.watch_playback_loaded()
    local s=active
    if s and gp('path')==s.url then
        s.loading=false;s.loaded=true;s.loaded_at=mp.get_time();s.roles={};s.applied_epoch=nil
        X.media_loaded=true;X.audio_only=false;X.loading_media=nil
        apply_state(s,true)
        if not s.presented then s.presented=true;X.ui_stack={};set_mode('panel',true) end
        X.watch_keybindings()
        return true
    end
    if restoring then
        local restore=restoring;restoring=nil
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
    active=nil;r.native_watch=nil;r.listener=nil
    X.watch_keybindings()
    if X.quitting then return end
    for key,value in pairs(s.snapshot.values) do if value~=nil then mp.set_property_native(key,value) end end
    if restore==false then return end
    local old=s.snapshot
    restoring=old
    mp.set_property('idle','yes');mp.set_property_bool('pause',true)
    mp.commandv('stop');mp.commandv('playlist-clear')
    for _,entry in ipairs(old.queue) do
        local options={pause='yes'}
        if entry.title then options['force-media-title']=entry.title end
        mp.command_native({name='loadfile',url=entry.filename,flags='append',options=options})
    end
    if not old.idle and #old.queue>0 and old.index>=0 then
        mp.commandv('playlist-play-index',tostring(math.min(old.index,#old.queue-1)))
    else
        restoring=nil;set_mode(old.mode=='music' and 'music' or 'home',true)
    end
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
    local ready=s.loaded and not s.loading and position~=nil and aligned and not starved and not gb('seeking',false)
        and (buffer>=.6 or duration>0 and remaining<=buffer+.15 or gb('eof-reached',false))
    return {epoch=s.epoch,track_id=r.state.track.id,ready=ready,buffer_ms=math.floor(math.min(buffer,60)*1000+.5),
        position=math.floor(math.max(0,position or target_position(s))*1000+.5),starved=starved}
end

local function observed(property,value)
    local s,r=native_room()
    if not s or not s.loaded or s.applying or s.loading or value==s.expected[property] then return end
    if property=='pause' then
        X.watch_command(value and 'pause' or 'play')
    elseif property=='speed' then
        X.watch_command('speed',finite(value,1)*1000)
    elseif property=='aid' then
        local id=(value=='no' or value==false or value==0) and 0 or nil
        if id==0 then X.watch_command('settings',{aid=0}) end
    elseif property=='sid' or property=='secondary-sid' then
        local id=(value=='no' or value==false or value==0) and 0 or nil
        for _,entry in pairs(s.roles) do if tostring(entry.id)==tostring(value) then id=entry.host_id end end
        if id then X.watch_command('settings',{[property:gsub('-','_')]=id}) end
    else
        local key=property:gsub('-','_')
        if key:match('_delay$') then value=(setting_value(s,key) or 0)+finite(value,0)*1000 end
        X.watch_command('settings',{[key]=value})
    end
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
    if not s or not s.loaded or s.applying or mp.get_time()<(s.ignore_seek or 0) then return end
    local position=source_position(s)
    if position then X.watch_command('seek',position) end
    seek_source(s,target_position(s))
end)
mp.register_event('end-file',function(event)
    local s=active
    if not s then return end
    s.loaded=false
    if event.reason=='error' then s.loading=false;s.retry_at=mp.get_time()+1 end
end)
