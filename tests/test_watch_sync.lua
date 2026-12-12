local function load_module(name,env)
    local chunk
    if setfenv then chunk=assert(loadfile(name));setfenv(chunk,env)
    else chunk=assert(loadfile(name,'t',env)) end
    chunk()
end

local function fixture()
    local f={now=1,props={pause=false,['time-pos']=20,duration=120},observers={},keys={}}
    local env=setmetatable({X={},mode='panel'}, {__index=_G})
    env.mp={get_time=function() return f.now end,
        set_property_bool=function(name,value)
            f.props[name]=value
            if f.observers[name] then f.observers[name](name,value) end
        end,
        observe_property=function(name,_,callback) f.observers[name]=callback end,
        add_forced_key_binding=function(key,name,callback) f.keys[name]={key=key,fn=callback} end,
        remove_key_binding=function(name) f.keys[name]=nil end}
    env.gb=function(name,default) if f.props[name]==nil then return default end;return f.props[name] end
    env.gn=function(name,default) return tonumber(f.props[name]) or default end
    env.X.jam_room=function() return f.room end
    env.X.cancel_menu_pause=function() f.menu_cancelled=true end
    load_module('kairo-modules/system/media/watch_sync.lua',env)
    f.X=env.X;f.env=env
    f.room={role='host',watch=true,epoch=7,track=2,guest_count=1,
        encoder={sent_list='ready',published_end=23}}
    f.X.watch_sync_start(f.room)
    return f
end

do
    local f=fixture();local r=f.room
    r.encoder.segment_seconds=.75
    f.X.watch_sync_reset(r)
    assert(not f.X.watch_sync_freeze(r),'Retain additional local media during a hold')
    r.encoder.published_end=23.75
    assert(f.X.watch_sync_freeze(r),'Retain the current frame within six local segments')
end

local function feedback(ready,starved,epoch)
    return {epoch=tostring(epoch or 7),track_id=2,count=1,ready=ready and 1 or 0,
        min_buffer_ms=ready and 1300 or 100,starved=starved==true,min_position=20000,max_position=20000}
end

do
    local f=fixture();local r=f.room
    f.X.watch_sync_reset(r)
    assert(f.props.pause and r.watch_sync.held and not f.X.watch_sync_paused(r),
        'Waiting for a guest must not overwrite the requested Play state')
    assert(f.X.watch_sync_status(r,'playing')=='buffering')
    local clock=f.X.watch_sync_clock(r,18)
    assert(clock.paused and clock.presentation_position==20000 and clock.source_start==18000)
    f.X.watch_sync_feedback(r,feedback(true,false,6))
    assert(f.props.pause,'Stale epoch readiness must not release the host')
    f.X.watch_sync_feedback(r,feedback(true,false))
    assert(not f.props.pause and not r.watch_sync.held)
    assert(f.X.watch_sync_clock(r,18).paused==false,
        'A false requested pause must not fall through to another property value')
    f.now=3;f.X.watch_sync_feedback(r,feedback(false,true))
    assert(f.props.pause and r.watch_sync.held,'A boolean starvation report must hold the shared clock')
    f.now=4;f.X.watch_sync_feedback(r,feedback(true,false))
    assert(not f.props.pause and not r.watch_sync.held,'Recovered buffers must resume the shared clock')
end

do
    local f=fixture();local r=f.room
    f.X.watch_sync_reset(r)
    f.X.watch_sync_feedback(r,feedback(false,true))
    f.now=9;f.X.watch_sync_feedback(r,feedback(false,true))
    assert(not f.props.pause and not r.watch_sync.held,'A guest that never becomes ready cannot hold the host forever')
    f.now=10;f.X.watch_sync_feedback(r,feedback(false,true))
    assert(not f.props.pause,'Timeout recovery needs a grace period before holding again')
    f.X.watch_sync_transport('set pause yes')
    f.now=40;f.X.watch_sync_feedback(r,feedback(true,false))
    assert(f.props.pause and f.X.watch_sync_paused(r),'Guest readiness must never undo an explicit host pause')
    f.X.watch_sync_transport('cycle pause')
    assert(not f.props.pause and f.menu_cancelled)
end

do
    local f=fixture();local r=f.room
    f.X.watch_sync_reset(r)
    r.guest_count=0;f.X.watch_sync_feedback(r,nil)
    assert(not f.props.pause and not r.watch_sync.held,'A departed guest must release an automatic hold')
    r.guest_count=1;r.source={live=true};f.X.watch_sync_reset(r)
    f.X.watch_sync_feedback(r,feedback(false,true))
    assert(not f.props.pause and not r.watch_sync.held,'Live video must not acquire a seekable-file readiness barrier')
    r.source=nil;f.X.watch_sync_reset(r)
    r.encoder={sent_list='ready',published_end=21.5}
    assert(not f.X.watch_sync_freeze(r),'A short held buffer must leave the encoder running for resume runway')
    r.encoder.published_end=23
    assert(f.X.watch_sync_freeze(r),'The encoder should stop growing after the held frame has a bounded buffer')
    f.room=nil;f.X.watch_sync_stop(r)
    assert(not f.props.pause,'Ending a room releases only its own automatic hold')
end

do
    local f=fixture();local r=f.room
    f.X.watch_sync_reset(r)
    f.X.watch_sync_transport('cycle pause')
    assert(f.X.watch_sync_paused(r) and f.props.pause and not r.watch_sync.held,
        'Pause while waiting must change logical intent even when the physical player was already paused')
    f.room=nil;f.X.watch_sync_stop(r)
    assert(f.props.pause,'Ending a room preserves an explicit pause')
end

do
    local f=fixture();local r=f.room
    f.X.watch_sync_feedback(r,feedback(true,false))
    f.X.watch_sync_transport('set pause yes')
    f.X.watch_sync_feedback(r,feedback(false,true))
    f.X.watch_sync_transport('set pause no')
    assert(f.props.pause and r.watch_sync.held and not f.X.watch_sync_paused(r),
        'Do not start then stall while a rejoining guest is still buffering')
    assert(f.X.watch_sync_status(r,'playing')=='buffering')
    local stale=feedback(true,false)
    stale.min_position=18000
    f.X.watch_sync_feedback(r,stale)
    assert(f.props.pause,'A previous guest frame must not release resume')
    f.X.watch_sync_feedback(r,feedback(true,false))
    assert(not f.props.pause and not r.waiting_for_guest)
    f.X.watch_sync_transport('set pause yes')
    r.guest_count=0;f.X.watch_sync_feedback(r,nil)
    f.X.watch_sync_transport('cycle pause')
    f.X.watch_sync_feedback(r,nil)
    assert(not f.props.pause,'A departed guest must not block resume')
    f.now=5
    f.X.watch_sync_transport('set pause yes')
    f.X.watch_sync_transport('set pause no')
    assert(not f.props.pause,'Old guest reports must not delay an empty room')
    r.guest_count=1;r.direct_url='https://example.org/watch'
    f.X.watch_sync_transport('set pause yes')
    f.X.watch_sync_transport('set pause no')
    assert(not f.props.pause,'Direct playback has no shared encoder to wait for')
end

for _,observed in ipairs({{63792,62416},{68875,66583}}) do
    local f=fixture();local r=f.room
    f.props['time-pos']=observed[1]/1000
    r.encoder.published_end=f.props['time-pos']+3
    f.X.watch_sync_reset(r)
    local report=feedback(true,false)
    report.min_position=observed[2];report.max_position=observed[2]
    f.X.watch_sync_feedback(r,report)
    assert(f.props.pause and r.watch_sync.held,
        'Ready feedback from before the held clock must not release a guest more than a second behind')
    report.min_position=observed[1]-100;report.max_position=observed[1]+100
    f.X.watch_sync_feedback(r,report)
    assert(not f.props.pause and not r.watch_sync.held,
        'An aligned ready guest must release the held frame without an extra delay')
end

do
    local f=fixture();local r=f.room
    r.guest_count=2;f.X.watch_sync_reset(r)
    local report=feedback(true,false);report.count=2;report.ready=2
    report.min_position=19500;report.max_position=20000
    f.X.watch_sync_feedback(r,report)
    assert(f.props.pause,'The slowest ready guest must be aligned before a hold is released')
    report.min_position=20000;report.max_position=20600
    f.X.watch_sync_feedback(r,report)
    assert(f.props.pause,'A ready guest ahead of the held frame must also align')
    report.min_position=19800;report.max_position=20300
    f.X.watch_sync_feedback(r,report)
    assert(not f.props.pause and not r.watch_sync.held,'All aligned ready guests must resume together')
    report.min_position=17000;report.max_position=23000
    f.X.watch_sync_feedback(r,report)
    assert(not f.props.pause,'An unheld clock must retain its existing playback behavior')
end

do
    local f=fixture();local r=f.room
    f.X.watch_sync_reset(r)
    local report=feedback(true,false);report.min_position=18000;report.max_position=18000
    f.now=9;f.X.watch_sync_feedback(r,report)
    assert(not f.props.pause and not r.watch_sync.held,
        'An unaligned guest must retain the bounded readiness timeout')
    f.now=10;f.X.watch_sync_feedback(r,feedback(false,true))
    assert(not f.props.pause,'Timeout recovery must retain its reconnect grace period')
end

do
    local f=fixture();local r=f.room
    f.X.watch_sync_reset(r)
    local report=feedback(true,false)
    r.encoder.published_end=21.5;r.encoder.produced_end=23
    f.X.watch_sync_feedback(r,report)
    assert(f.props.pause and r.watch_sync.held and not f.X.watch_sync_freeze(r),
        'A ready guest must wait for published runway instead of consuming its refill during encoder restart')
    r.encoder.published_end=22.499
    f.X.watch_sync_feedback(r,report)
    assert(f.props.pause,'Unpublished production does not satisfy the resume runway')
    r.encoder.published_end=22.5
    assert(f.X.watch_sync_freeze(r),'The refill remains bounded within the current three-second manifest')
    f.X.watch_sync_feedback(r,report)
    assert(not f.props.pause and not r.watch_sync.held,
        'An aligned guest and the published runway release the original shared Play intent')
end

do
    local f=fixture();local r=f.room
    f.X.watch_sync_reset(r)
    r.encoder=nil
    f.X.watch_sync_feedback(r,feedback(true,false))
    assert(f.props.pause,'Readiness cannot release a hold before its encoder has published media')
    f.now=9;f.X.watch_sync_feedback(r,feedback(true,false))
    assert(not f.props.pause and not r.watch_sync.held,
        'An unavailable runway preserves the bounded wait for a failed or slow encoder')
end

do
    local f=fixture();local r=f.room
    f.props['time-pos']=119.4
    f.X.watch_sync_reset(r)
    local report=feedback(true,false)
    report.min_position=119400;report.max_position=119400;report.min_buffer_ms=550
    r.encoder.published_end=119.8
    f.X.watch_sync_feedback(r,report)
    assert(f.props.pause,'An ending video still waits for its available final media')
    r.encoder.published_end=119.95
    assert(f.X.watch_sync_freeze(r),'The runway must not demand media beyond the source ending')
    f.X.watch_sync_feedback(r,report)
    assert(not f.props.pause,'A buffered final half-second resumes without an eight-second timeout')
    f.X.watch_sync_transport('set pause yes')
    f.X.watch_sync_feedback(r,report)
    assert(f.props.pause and f.X.watch_sync_paused(r),
        'Published runway never overrides a deliberate user pause')
end

do
    local f=fixture();local r=f.room
    f.X.watch_sync_reset(r)
    f.X.watch_sync_feedback(r,feedback(true,false))
    f.X.watch_sync_feedback(r,feedback(false,true))
    f.X.watch_sync_feedback(r,feedback(false,true))
    assert(r.watch_sync.target_ms==900,'Count one stall once')
    local partial=feedback(true,false);partial.min_buffer_ms=700
    f.X.watch_sync_feedback(r,partial)
    assert(f.props.pause,'Do not resume on a thin refill after a stall')
    f.X.watch_sync_feedback(r,feedback(true,false))
    assert(not f.props.pause)
    f.X.watch_sync_feedback(r,feedback(false,true))
    assert(r.watch_sync.target_ms==1200)
    f.now=6;f.X.watch_sync_feedback(r,partial)
    assert(not f.props.pause,'Release extra reserve before the hard timeout')
    f.now=28;f.X.watch_sync_feedback(r,feedback(true,false))
    assert(r.watch_sync.target_ms==900)
    f.now=50;f.X.watch_sync_feedback(r,feedback(true,false))
    assert(r.watch_sync.target_ms==600)
end

do
    local f=fixture();local r=f.room
    r.encoder.segment_seconds=.75;r.encoder.published_end=23.75
    f.X.watch_sync_reset(r)
    f.X.watch_sync_feedback(r,feedback(true,false))
    for _,target in ipairs({1500,2250,2700,2700}) do
        f.X.watch_sync_feedback(r,feedback(false,true))
        local report=feedback(true,false);report.min_buffer_ms=target-1
        f.X.watch_sync_feedback(r,report)
        assert(f.props.pause and r.watch_sync.target_ms==target)
        report.min_buffer_ms=target
        f.X.watch_sync_feedback(r,report)
        assert(not f.props.pause)
    end
end

print('Watch clock: readiness, held-frame alignment, starvation, bounded waits, live streams and pause ownership passed')
