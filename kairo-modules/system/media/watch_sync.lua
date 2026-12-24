-- Keep the room's requested playback state separate from temporary waits for
-- a guest buffer. Encoding may continue while the displayed frame is held.
local function state(r)
    if not r or not r.watch or r.role~='host' then return end
    if not r.watch_sync then
        r.watch_sync={paused=gb('pause',false),expected=gb('pause',false),held=false}
    end
    return r.watch_sync
end

local function pause(r,value)
    local s=state(r)
    if not s then return end
    s.expected=value
    if gb('pause',false)~=value then mp.set_property_bool('pause',value) end
end

local function is_live(r)
    return r.source and r.source.live or r.state and r.state.track and r.state.track.live
end

local function buffered_until(r)
    local position,duration=gn('time-pos',0),gn('duration',0)
    -- Retain enough published media for encoder restart, delivery and the
    -- guest's resume correction, leaving a segment inside the HLS window.
    local segment=r.encoder and r.encoder.segment_seconds
    local ahead=segment==1 and 4.75 or segment==.75 and 3.5 or 2.5
    if duration>0 then ahead=math.min(ahead,math.max(0,duration-position-.1)) end
    return position+ahead
end

function X.watch_sync_start(r)
    state(r)
    if X.watch_keybindings then X.watch_keybindings() end
end

function X.watch_sync_keybindings()
    local r=X.jam_room and X.jam_room()
    local enabled=r and r.watch and r.role=='host' and r.watch_sync and (mode=='clean' or mode=='panel' or mode:match('^watch%-'))
    if (enabled and true or false)==(X.watch_host_keys and true or false) then return end
    X.watch_host_keys=enabled and true or false
    for _,key in ipairs({'SPACE','p'}) do
        local name='watch-host-pause-'..key
        if enabled then mp.add_forced_key_binding(key,name,function() X.watch_sync_transport('cycle pause') end)
        else mp.remove_key_binding(name) end
    end
end

function X.watch_sync_paused(r)
    local s=state(r)
    if s then return s.paused end
    return gb('pause',false)
end

local function request_pause(r,s,value)
    if value then
        s.held=false;s.wait_started=nil;s.resume_ready=nil
    elseif s.paused and not s.resume_ready and not r.direct_url and not is_live(r)
        and not r.offline and ((r.guest_count or 0)>0 or s.last_guest and mp.get_time()-s.last_guest<1.5) then
        -- A guest can leave and rejoin between two host polls. Keep the
        -- paused frame until the next poll confirms readiness or no guests.
        s.held=true;s.wait_started=mp.get_time();s.aligned=false;s.retry_after=nil
    end
    s.paused=value
    r.waiting_for_guest=s.held
    pause(r,value or s.held)
    r.next_poll=0;dirty=true
end

function X.watch_sync_transport(command)
    local r=X.jam_room and X.jam_room()
    local s=state(r)
    if not s then return false end
    local paused
    if command=='cycle pause' then paused=not s.paused
    elseif command=='set pause yes' then paused=true
    elseif command=='set pause no' then paused=false
    else return false end
    if X.cancel_menu_pause then X.cancel_menu_pause() end
    request_pause(r,s,paused)
    return true
end

function X.watch_sync_reset(r)
    local s=state(r)
    if not s then return end
    s.feedback=nil;s.resume_ready=nil;s.aligned=false;s.retry_after=nil
    s.pressure=0;s.starving=false;s.last_stall=nil;s.target_ms=600
    s.held=not r.direct_url and not s.paused and not is_live(r) and (r.guest_count or 0)>0
    s.wait_started=s.held and mp.get_time() or nil
    pause(r,s.paused or s.held)
end

function X.watch_sync_status(r,status)
    local s=state(r)
    if not s then return status end
    if is_live(r) then s.held=false;pause(r,s.paused);return status end
    if s.held and not s.paused and status=='playing' then return 'buffering' end
    return status
end

function X.watch_sync_clock(r,source_start)
    local s=state(r)
    return {source_start=math.floor((source_start or gn('time-pos',0))*1000+.5),offset=10000,
        presentation_position=math.floor(math.max(0,(gn('time-pos',0)))*1000+.5),
        paused=s~=nil and (s.paused or s.held) or s==nil and gb('pause',false),version=r.epoch}
end

function X.watch_sync_feedback(r,feedback)
    local s=state(r)
    if not s then return end
    local now=mp.get_time()
    local was_held=s.held
    if r.direct_url or is_live(r) then s.held=false;r.waiting_for_guest=nil;pause(r,s.paused);return end
    local guests=r.guest_count or 0
    local matching=type(feedback)=='table' and tostring(feedback.epoch)==tostring(r.epoch)
        and feedback.track_id==r.track
    if matching then
        s.feedback=feedback
        if (feedback.count or 0)>0 then s.last_guest=now end
    end
    local remaining=math.max(0,gn('duration',0)-gn('time-pos',0))
    -- Raise the recovery target once per actual underrun, not once per
    -- poll of the same stall. A stable connection gradually returns to 600 ms.
    if guests==0 then s.pressure=0;s.starving=false;s.last_stall=nil
    elseif matching and not s.paused then
        if feedback.starved==true and not s.starving then
            s.starving=true;s.last_stall=now
            s.pressure=math.min(3,(s.pressure or 0)+1)
        elseif feedback.starved~=true and (feedback.ready or 0)>=guests then
            s.starving=false
            if s.last_stall and now-s.last_stall>=20 and not s.held then
                s.pressure=math.max(0,(s.pressure or 0)-1);s.last_stall=now
            end
        end
    end
    local pressure=s.pressure or 0
    local target=600+300*pressure
    -- Local video has a 3.5 s published runway. Retain two full segments
    -- after the first underrun and leave room for a resume correction.
    local seg=r.encoder and r.encoder.segment_seconds
    if pressure>0 and (seg==.75 or seg==1) then
        target=math.min(seg==1 and 3500 or 2700,math.floor(seg*1000*(1+pressure)+.5))
    end
    -- Never extend the existing eight-second wait for the extra reserve.
    if s.held and s.wait_started and now-s.wait_started>=4 then target=600 end
    local buffer_required=remaining>0 and math.min(target,math.max(0,remaining*1000-100)) or target
    s.target_ms=buffer_required
    local ready=matching and (feedback.count or 0)>=guests and (feedback.ready or 0)>=guests
        and feedback.starved~=true and (feedback.min_buffer_ms or 0)>=buffer_required
    if ready and (s.held or s.paused) then
        -- A ready frame alone can exhaust its small refill while the encoder
        -- restarts. Build the same bounded runway that a paused encoder keeps.
        local e=r.encoder
        ready=e and e.sent_list and e.published_end and e.published_end>=buffered_until(r) or false
    end
    if ready and (s.held or s.paused) then
        -- Ready feedback may have been sent before the guest saw this hold.
        -- Check its displayed frame against the target that is still held.
        local target=gn('time-pos',0)*1000
        local first,last=tonumber(feedback.min_position),tonumber(feedback.max_position)
        ready=first and last and math.abs(first-target)<450 and math.abs(last-target)<450 or false
    end
    s.resume_ready=s.paused and guests>0 and ready
    if guests==0 then
        s.held=false;s.wait_started=nil;s.aligned=false
    elseif not s.paused and not ready and now>=(s.retry_after or 0)
        and (not s.aligned or matching and feedback.starved==true) then
        if not s.held then s.held=true;s.wait_started=now end
    elseif ready then
        s.held=false;s.wait_started=nil;s.aligned=true
    end
    -- A disconnected or very slow guest must not take over the host's player.
    -- Resume after a bounded wait and allow time to reconnect before holding again.
    if s.held and s.wait_started and now-s.wait_started>=8 then
        s.held=false;s.aligned=true;s.wait_started=nil;s.retry_after=now+10
    end
    pause(r,s.paused or s.held)
    r.waiting_for_guest=s.held
    if was_held~=s.held then r.next_poll=0 end
end

function X.watch_sync_freeze(r)
    local s=state(r)
    local e=r.encoder
    if not s or not e or not e.sent_list or not e.published_end or is_live(r) then return false end
    return (s.paused or s.held) and e.published_end>=buffered_until(r)
end

function X.watch_sync_stop(r)
    local s=r.watch_sync
    if not s then return end
    r.watch_sync=nil;r.waiting_for_guest=nil
    X.watch_sync_keybindings()
    if s.held and not s.paused and not X.quitting then mp.set_property_bool('pause',false) end
end

mp.observe_property('pause','bool',function(_,value)
    local r=X.jam_room and X.jam_room()
    local s=state(r)
    if not s or type(value)~='boolean' or value==s.expected then return end
    request_pause(r,s,value)
end)
