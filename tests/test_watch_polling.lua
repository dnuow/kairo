local function upvalue(fn,wanted,value,replace)
    for index=1,64 do
        local name,current=debug.getupvalue(fn,index)
        if not name then break end
        if name==wanted then
            if replace then debug.setupvalue(fn,index,value) end
            return current
        end
    end
    error('Missing fixture upvalue: '..wanted)
end

local function fixture(watch)
    local f={now=0,calls={},updates=0}
    local env=setmetatable({X={},mode='home'}, {__index=_G})
    env.require=function(name)
        assert(name=='mp.options')
        return {read_options=function() end}
    end
    env.utils={parse_json=function() return f.response end}
    env.mp={
        get_time=function() return f.now end,
        register_event=function() end,
        observe_property=function() end,
        command_native_async=function(spec,callback)
            f.calls[#f.calls+1]={at=f.now,spec=spec,callback=callback}
            return #f.calls
        end,
    }
    env.X.watch_playback_update=function() f.updates=f.updates+1 end
    local chunk
    if setfenv then chunk=assert(loadfile('kairo-modules/system/media/jams.lua'));setfenv(chunk,env)
    else chunk=assert(loadfile('kairo-modules/system/media/jams.lua','t',env)) end
    chunk()
    f.room={role='guest',watch=watch,native_watch=watch,next_poll=0,
        url='http://127.0.0.1:1234/api/jams/fixture'}
    f.state={interactive=true,status=watch and 'playing' or 'paused',queue={},
        epoch=watch and '1' or '',media_kind=watch and 'video' or nil}
    f.X=env.X
    local tick=upvalue(upvalue(f.X.jam_start,'join'),'guest_tick')
    function f:attach(room) upvalue(self.X.jam_room,'room',room,true) end
    function f:tick(at) self.now=at;tick(self.room) end
    function f:reply(index,at,code)
        self.now=at;self.response=self.state
        self.calls[index].callback(true,{status=0,stdout='state\n'..(code or 200)})
    end
    f:attach(f.room)
    return f
end

do
    local f=fixture(true)
    f:tick(0);f:reply(1,.105)
    -- A retained relay trace had .449s host state age and an .823s next
    -- reply. Include the real .24s polling timer and the .1s clock margin.
    f:tick(.345)
    assert(#f.calls==1,'Video state polling must still wait between completed requests')
    f:tick(.585)
    assert(#f.calls==2,'The video poll waited too long to refresh the captured relay clock within its two-second horizon')
    for _,at in ipairs({.825,1.065,1.305}) do f:tick(at) end
    assert(#f.calls==2,'A slow relay reply must never create overlapping state requests')
    local received=f.calls[2].at+.823
    f:reply(2,received)
    assert(.449+(received-.105)+.1<2,
        'Avoidable polling delay exhausted the shared clock prediction horizon')
    assert(f.updates>2,'Native playback updates must continue while a state request is in flight')
end

do
    local f=fixture(false)
    f:tick(0);f:reply(1,0)
    -- While the guest has no audio yet, the next timer tick should pick
    -- up the first playable stream without waiting for an idle-room poll.
    f:tick(.19)
    assert(#f.calls==1,'Music must bound polling while connecting')
    f:tick(.24)
    assert(#f.calls==2,'Music did not poll for a playable stream on the next tick')
    f:tick(.48)
    assert(#f.calls==2,'Slow music state replies must not create overlapping requests')
    f.room.listener_ready=true
    f:reply(2,.5)
    f:tick(.74)
    assert(#f.calls==2,'A connected guest must back off from startup polling')
    f:tick(.98)
    assert(#f.calls==3,'A connected guest must continue checking for host changes')
end

do
    local f=fixture(false)
    local tick=upvalue(upvalue(f.X.jam_start,'join'),'guest_tick')
    local prefer=upvalue(tick,'prefer_live')
    f:tick(0);f:reply(1,1.4)
    f:tick(2);f:reply(2,3.8)
    for i=1,12 do
        local at=4+i*.48
        f:tick(at);f:reply(i+2,at+.04)
        if i==6 then assert(prefer(f.room,f.now),'Repeated slow replies must renew the live audio hold') end
    end
    assert(not prefer(f.room,f.now),'A recovered route should allow prefetch before a short song ends')
    f.room.live_until=60
    f:tick(11);f:reply(15,12)
    assert(f.room.live_until==60,'A slow poll must preserve a longer audio failure hold')
end

for _,watch in ipairs({true,false}) do
    local f=fixture(watch)
    f.state.interactive=false;f.state.status='paused'
    f:tick(0);f:reply(1,0)
    f:tick(watch and .24 or .96)
    assert(#f.calls==1,'A paused room polled before its interval elapsed')
    f:tick(watch and .48 or 1.2)
    assert(#f.calls==2,'Paused Watch must follow host resume promptly while Music Jams keep their idle cadence')
end

do
    local f=fixture(true)
    f:tick(0);f:reply(1,0,503)
    assert(f.room.offline,'A failed state request must preserve offline reporting')
    f:tick(.48)
    assert(#f.calls==2,'A known video room must retain its bounded polling interval during recovery')
    local replacement={next_poll=99,state={status='waiting'}}
    f:attach(replacement)
    f:reply(2,1)
    assert(replacement.next_poll==99 and replacement.state.status=='waiting',
        'A retired guest request changed the replacement room')
end

print('watch guest polling checks passed')
