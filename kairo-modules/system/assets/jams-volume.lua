local options={path='',stream='',copy=false,audio_stream=false,ready_path=''}
require('mp.options').read_options(options,'jam_volume')
if options.path=='' then return end

if options.ready_path~='' then
    local ready,reported,next_sample
    local last_position,advanced_at,last_health
    mp.add_periodic_timer(.25,function()
        -- A paused decoder can expose a bitrate and a position indefinitely.
        -- Require progress on the guest clock, independent of the host timer.
        local now=mp.get_time()
        local position=mp.get_property_number('time-pos')
        if mp.get_property_bool('pause',false) or mp.get_property_bool('eof-reached',false)
            or mp.get_property('aid')=='no' then position=nil end
        if not position or not last_position or position<last_position then
            advanced_at=nil
        elseif position>last_position then advanced_at=now end
        last_position=position
        local playing=advanced_at~=nil and now-advanced_at<1.5
            and mp.get_property_native('audio-params')~=nil
            and not mp.get_property_bool('paused-for-cache',false)
            and not mp.get_property_bool('idle-active',false)
        -- Write only state transitions. Never include a file, device name or stream URL.
        local health=mp.get_property_bool('mute',false) and 'muted'
            or mp.get_property_number('volume',100)==0 and 'zero'
            or mp.get_property('aid')=='no' and 'disabled'
            or mp.get_property_bool('eof-reached',false) and 'ended'
            or mp.get_property_bool('paused-for-cache',false) and 'buffering'
            or mp.get_property_bool('pause',false) and 'paused'
            or not mp.get_property_native('audio-params') and 'opening'
            or playing and 'advancing' or 'stalled'
        if last_health~=health then
            local marker=io.open(options.ready_path..'.health','wb')
            if marker then marker:write(health);marker:close();last_health=health end
        end
        if playing==ready and (not playing or mp.get_time()<next_sample) then return end
        if playing then
            next_sample=mp.get_time()+5
            local params=mp.get_property_native('audio-params') or {}
            local codec=mp.get_property('audio-codec-name',''):upper():gsub('[^%w_.%-]',''):sub(1,24)
            local rate=math.floor(mp.get_property_number('audio-bitrate',0)/1000)
            local info=string.format('%s %d %d',codec,params.samplerate or 0,rate)
            if info==reported then return end
            local marker=io.open(options.ready_path,'wb')
            if not marker then return end
            marker:write(info)
            marker:close()
            reported=info
        else
            reported=nil
            os.remove(options.ready_path)
        end
        ready=playing
    end)
    mp.register_event('shutdown',function() os.remove(options.ready_path);os.remove(options.ready_path..'.health') end)
end

local previous
mp.add_periodic_timer(.12,function()
    local file=io.open(options.path,'rb')
    if not file then return end
    local value=file:read(80)
    file:close()
    if value==previous then return end
    local volume,mute=(value or ''):match('^(%d+%.%d+) ([01])\n$')
    if not volume then return end
    previous=value
    mp.set_property_number('volume',tonumber(volume))
    mp.set_property_bool('mute',mute=='1')
end)

if options.copy then
    local utils=require 'mp.utils'
    local next_sync,received=0,0
    local last_raw,last_epoch
    local aligning=false
    mp.add_periodic_timer(.15,function()
        local file=io.open(options.path..'.music','rb')
        if not file then return end
        local raw=file:read(1024)
        file:close()
        local state=raw and utils.parse_json(raw)
        if type(state)~='table' then return end
        local now=mp.get_time()
        if last_raw~=raw then last_raw=raw;received=now end
        if now-received>2 then return end
        local changed_epoch=state.epoch~='' and state.epoch~=last_epoch
        if changed_epoch then last_epoch=state.epoch;next_sync=0 end
        local speed=tonumber(state.speed) or 1
        speed=math.max(.25,math.min(4,speed))
        local position=mp.get_property_number('time-pos')
        local target=tonumber(state.position)
        local duration=mp.get_property_number('duration',0)
        if not position or not target then return end
        if not state.pause then target=target+(now-received)*speed end
        local skew=target-position
        local eof=mp.get_property_bool('eof-reached',false)
        if aligning and mp.get_property_bool('seeking',false) then return end
        aligning=false
        if target<duration and math.abs(skew)>(changed_epoch and .24 or state.pause and .22 or .90)
            and (changed_epoch or not eof) and now>=next_sync then
            next_sync=now+.8
            aligning=true
            mp.commandv('seek',tostring(math.max(0,target)),'absolute','exact')
            -- A slow seek can put us outside the correction threshold again.
            -- Release startup pause before returning to the alignment loop.
            if state.pause==false and mp.get_property_bool('pause') then mp.set_property_bool('pause',false) end
            return
        end
        local adjustment=not state.pause and not eof and math.abs(skew)>.12
            and math.max(-.04,math.min(.04,skew*.12)) or 0
        local desired=math.max(.25,math.min(4,speed*(1+adjustment)))
        if math.abs(mp.get_property_number('speed',1)-desired)>.004 then mp.set_property_number('speed',desired) end
        if type(state.pause)=='boolean' and mp.get_property_bool('pause')~=state.pause then
            mp.set_property_bool('pause',state.pause)
        end
    end)
    return
end

if options.audio_stream then
    local stalled_at,reported
    mp.add_periodic_timer(.25,function()
        if not mp.get_property_bool('paused-for-cache',false) then
            stalled_at=nil
            if reported then os.remove(options.path..'.starved');reported=nil end
            return
        end
        local now=mp.get_time()
        stalled_at=stalled_at or now
        if not reported and now-stalled_at>=1.25 then
            local marker=io.open(options.path..'.starved','wb')
            if marker then marker:close();reported=true end
        end
    end)
end

if options.stream=='' then return end

local utils=require 'mp.utils'
local active,desired,retry_at,state,state_message,loaded_at
local expected,commands,wanted={},{},{}
local sequence,ignore_seek,last_position=0,0,0
local subtitle_properties={sub_visibility='sub-visibility',secondary_sub_visibility='secondary-sub-visibility',
    sub_delay='sub-delay',secondary_sub_delay='secondary-sub-delay',sub_pos='sub-pos',secondary_sub_pos='secondary-sub-pos'}

local function set_value(property,value,force)
    local changed=expected[property]~=value
    expected[property]=value
    if (changed or force) and mp.get_property_native(property)~=value then mp.set_property_native(property,value) end
end

local function send(action,values)
    if not state or not state.interactive then
        mp.osd_message('Host controls playback',1.5)
        return false
    end
    sequence=sequence+1
    local command={sequence=sequence,epoch=state.epoch,track_id=state.track_id,action=action}
    for key,value in pairs(values or {}) do command[key]=value end
    commands[#commands+1]=command
    while #commands>16 do table.remove(commands,1) end
    local text=utils.format_json({commands=commands})
    local file=text and io.open(options.path..'.control','wb')
    if not file then return false end
    local ok=file:write(text)
    ok=file:close() and ok~=nil
    if ok and action=='settings' then
        for key,value in pairs(values.settings) do
            wanted[key]={value=value,track=state.track_id,until_at=mp.get_time()+5}
        end
    end
    return ok
end

local function settings(patch) return send('settings',{settings=patch}) end

local function setting_value(key)
    local pending=wanted[key]
    if pending and state and pending.track==state.track_id and pending.until_at>mp.get_time() then return pending.value end
    return state and state.watch and state.watch[key]
end

local function apply_state(force)
    if not state then return end
    local watch=state.watch or {}
    for key,pending in pairs(wanted) do
        if pending.track~=state.track_id or pending.until_at<=mp.get_time() or watch[key]==pending.value then wanted[key]=nil end
    end
    set_value('pause',state.paused==true,force)
    set_value('speed',state.speed or 1,force)
    set_value('user-data/kairo-watch-interactive',state.interactive==true)
    if loaded_at and watch.aid~=nil then
        local selection=watch.aid==0 and 'no' or nil
        for _,track in ipairs(mp.get_property_native('track-list') or {}) do
            if watch.aid~=0 and track.type=='audio' then selection=track.id;break end
        end
        if selection~=nil then set_value('aid',selection,force) end
    end
    for key,property in pairs(subtitle_properties) do
        local value=watch[key]
        if value~=nil then
            -- Timing is baked into each role's cues before clamping WebVTT's
            -- nonnegative timestamps. Native adjustments are sent as deltas.
            if key:match('_delay$') then value=0 end
            set_value(property,value,force)
        end
    end
    -- Relay the validated JSON without serializing parsed empty arrays again.
    mp.commandv('script-message','kairo-watch-subtitles',state_message)
end

local window_request,restore_window_top
local function update_watch()
    local file=io.open(options.path..'.watch','rb')
    local value=file and file:read(98305)
    if file then file:close() end
    local parsed=value and #value<=98304 and utils.parse_json(value)
    if type(parsed)~='table' then return end
    if type(parsed.epoch)~='string' or type(parsed.paused)~='boolean' then return end
    state,state_message=parsed,value
    if type(state.show_window)=='number' and state.show_window~=window_request then
        window_request=state.show_window
        mp.set_property_bool('window-minimized',false)
        if not restore_window_top and not mp.get_property_bool('ontop',false) then
            mp.set_property_bool('ontop',true)
            restore_window_top=mp.add_timeout(.45,function()
                restore_window_top=nil
                mp.set_property_bool('ontop',false)
            end)
        end
    end
    if state.paused then
        desired=nil
        apply_state()
        return
    end
    local epoch=state.epoch:match('^([1-9]%d*)$')
    if not epoch or #epoch>9 then return end
    local resumed=desired~=epoch
    desired=epoch
    if active~=epoch or retry_at and mp.get_time()>=retry_at then
        active=epoch
        retry_at=nil
        loaded_at=nil
        expected.aid=nil
        ignore_seek=mp.get_time()+.6
        mp.commandv('loadfile',options.stream..epoch..'/live.m3u8','replace')
        apply_state()
    elseif resumed then
        apply_state()
    else
        apply_state()
    end
    last_position=mp.get_property_number('time-pos',last_position)
end

mp.register_event('file-loaded',function()
    loaded_at=mp.get_time()
    ignore_seek=loaded_at+.6
    apply_state(true)
end)
mp.register_event('end-file',function(event)
    loaded_at=nil
    expected.aid=nil
    if event.reason=='error' or event.reason=='eof' then retry_at=mp.get_time()+1 end
end)
-- keep-open retains an ended stream without emitting end-file. Remember the
-- retry while paused too; update_watch only reloads once the host is playing.
mp.observe_property('eof-reached','bool',function(_,ended)
    if ended then retry_at=mp.get_time()+1 end
end)

mp.observe_property('pause','bool',function(_,value)
    if not state or not loaded_at or value and mp.get_property_bool('eof-reached',false)
        or expected.pause==nil or value==expected.pause then return end
    send(value and 'pause' or 'play')
    set_value('pause',expected.pause,true)
end)
mp.observe_property('speed','number',function(_,value)
    if not state or not value or expected.speed==nil or math.abs(value-expected.speed)<.0001 then return end
    settings({speed=math.floor(math.max(.25,math.min(4,value))*1000+.5)})
    set_value('speed',expected.speed,true)
end)
mp.observe_property('aid','native',function()
    if not state or not loaded_at or expected.aid==nil then return end
    local value=mp.get_property('aid','no')
    if value==tostring(expected.aid) then return end
    local id=value=='no' and 0 or state.watch and state.watch.aid
    if id and id~=0 or value=='no' then settings({aid=id}) end
    mp.set_property_native('aid',expected.aid)
end)
for key,property in pairs(subtitle_properties) do
    local setting,property_name=key,property
    mp.observe_property(property_name,'native',function(_,value)
        if not state or value==nil or expected[property_name]==nil or value==expected[property_name] then return end
        local wire=value
        if type(wire)=='number' then
            if setting:match('_delay$') then wire=wire*1000+(setting_value(setting) or 0) end
            wire=math.floor(wire+.5)
        end
        settings({[setting]=wire})
        set_value(property_name,expected[property_name],true)
    end)
end
mp.register_script_message('kairo-watch-subtitle-control',function(key,id)
    if key~='sid' and key~='secondary_sid' then return end
    local value=tonumber(id)
    if value and value>=0 and value<=1000000 and value%1==0 then settings({[key]=value}) end
end)
mp.register_event('seek',function()
    if not state or not loaded_at or mp.get_time()<ignore_seek then return end
    local position=mp.get_property_number('time-pos')
    local start=mp.get_property_number('demuxer-start-time')
    if not position or not start then return end
    if state.interactive and state.can_seek then
        local source=(state.source_start or 0)+position+start-(state.clock_offset or 10)
        send('seek',{position=math.max(0,math.floor(source*1000+.5))})
    else
        ignore_seek=mp.get_time()+.3
        mp.commandv('seek',tostring(last_position),'absolute+exact')
    end
end)

local function relative(seconds)
    if state and state.can_seek then send('seek-relative',{seconds=seconds})
    else mp.osd_message('This stream follows the live edge',1.5) end
end
local function cycle_track(key,list)
    local watch=state and state.watch
    if not watch then return end
    local ids={0}
    for _,track in ipairs(watch[list] or {}) do
        if key~='secondary_sid' or track.id~=setting_value('sid') then ids[#ids+1]=track.id end
    end
    local selected=1
    for index,id in ipairs(ids) do if id==setting_value(key) then selected=index end end
    settings({[key]=ids[selected%#ids+1]})
end
local function adjust(key,delta,minimum,maximum)
    local watch=state and state.watch
    local current=setting_value(key)
    if watch and type(current)=='number' then
        settings({[key]=math.max(minimum,math.min(maximum,current+delta))})
    end
end
local bindings={
    {'SPACE','pause',function() send('toggle') end}, {'p','pause-letter',function() send('toggle') end},
    {'LEFT','seek-back',function() relative(-5) end}, {'RIGHT','seek-forward',function() relative(5) end},
    {'DOWN','seek-back-minute',function() relative(-60) end}, {'UP','seek-forward-minute',function() relative(60) end},
    {'j','primary-track',function() cycle_track('sid','subtitle_tracks') end},
    {'J','secondary-track',function() cycle_track('secondary_sid','subtitle_tracks') end},
    {'SHARP','audio-track',function() cycle_track('aid','audio_tracks') end},
    {'v','primary-visible',function() if state and state.watch then settings({sub_visibility=not setting_value('sub_visibility')}) end end},
    {'V','secondary-visible',function() if state and state.watch then settings({secondary_sub_visibility=not setting_value('secondary_sub_visibility')}) end end},
    {'z','primary-earlier',function() adjust('sub_delay',-100,-300000,300000) end},
    {'x','primary-later',function() adjust('sub_delay',100,-300000,300000) end},
    {'Ctrl+z','secondary-earlier',function() adjust('secondary_sub_delay',-100,-300000,300000) end},
    {'Ctrl+x','secondary-later',function() adjust('secondary_sub_delay',100,-300000,300000) end},
    {'[','slower',function() adjust('speed',-250,250,4000) end},
    {']','faster',function() adjust('speed',250,250,4000) end},
    {'BS','normal-speed',function() settings({speed=1000}) end},
    {'m','mute',function() mp.commandv('cycle','mute') end},
    {'9','quieter',function() mp.commandv('add','volume','-5') end},
    {'0','louder',function() mp.commandv('add','volume','5') end},
}
for _,binding in ipairs(bindings) do mp.add_forced_key_binding(binding[1],'watch-'..binding[2],binding[3]) end
mp.add_periodic_timer(.12,update_watch)
mp.add_forced_key_binding('ESC','close-watch',function() mp.commandv('quit','0') end)
mp.add_forced_key_binding('q','quit-watch',function() mp.commandv('quit','0') end)
mp.add_forced_key_binding('f','fullscreen-watch',function() mp.commandv('cycle','fullscreen') end)
