local checks=0
local function check(value,message) checks=checks+1;assert(value,message) end
local function fixture(mode)
    local f={now=0,props={['video-params/w']=1920,['video-params/h']=1080,speed=1}}
    local env=setmetatable({X={},prefs={watch_quality=mode or 'Auto'},
        mp={get_time=function() return f.now end},
        gn=function(key,fallback) return f.props[key] or fallback end},{__index=_G})
    local chunk
    if setfenv then chunk=assert(loadfile('kairo-modules/system/media/watch_quality.lua'));setfenv(chunk,env)
    else chunk=assert(loadfile('kairo-modules/system/media/watch_quality.lua','t',env)) end
    chunk();f.X=env.X;f.env=env;f.room={watch=true,track='one',path='/one.mkv',epoch=1}
    function f:plan(fps) return self.X.watch_quality_plan(self.room,fps or 60) end
    function f:sample(t,kind,values)
        self.now=t
        local sample={at=t,epoch=tostring(self.room.epoch),kind=kind,duration=.5,elapsed=.1}
        for key,value in pairs(values or {}) do sample[key]=value end
        return self.X.watch_quality_sample(self.room,sample)
    end
    function f:guest(t,values)
        local sample={count=1,ready=1,min_buffer_ms=1000,starved=false}
        for key,value in pairs(values or {}) do sample[key]=value end
        return self:sample(t,'guest',sample)
    end
    function f:segment(t,id,bytes,values)
        local sample={segment=string.format('s%08d.ts',id),bytes=bytes}
        for key,value in pairs(values or {}) do sample[key]=value end
        return self:sample(t,'upload',sample)
    end
    return f
end

do
    local f=fixture();f:plan();f:guest(1)
    local empty={ready=0,min_buffer_ms=0,starved=true}
    for _,t in ipairs({9,13}) do
        check(not f:guest(t,empty),'Allow isolated brief stalls')
        check(not f:guest(t+.3,empty),'One empty buffer is one event')
        check(not f:guest(t+.6),'Do not restart on recovery')
    end
    check(f:guest(17,empty),'Auto responds to three brief freezes within twelve seconds')
end

do
    local f=fixture();f:plan();f:guest(0)
    for t=1,3 do f:segment(t,t,500000) end
    local thin={delivery_kbps=4000,min_buffer_ms=710}
    check(not f:guest(3,thin),'One low sample is inconclusive')
    check(not f:guest(4,thin),'Allow a short fluctuation')
    check(f:guest(5,thin),'Low delivery plus a thin buffer lowers Auto before starvation')
    check(f:plan().video_kbps==2744,'Leave a quarter for bursts and reserve audio and mux bandwidth')
    local stable=fixture();stable:plan();stable:guest(0)
    for t=1,12 do
        stable:segment(t,t,500000)
        check(not stable:guest(t,{delivery_kbps=4000,min_buffer_ms=2400}),'Healthy paced playback remains stable')
    end
end

for _,fps in ipairs({23.976,30,60,120}) do
    local f=fixture();local p=f:plan(fps)
    check(p.profile=='high' and p.crf==18 and p.video_kbps==48000 and p.audio_kbps==192,'Auto starts at the requested high-quality baseline')
    check(p.fps==fps and not p.vf:find('fps=',1,true),'High preserves source frame rate without duplication or a hidden cap')
    check(p.gop==math.ceil(fps/2) and p.bufsize_kbps==12000,'Half-second segments and bounded high-quality bursts')
end
do
    local f=fixture();f.props['video-params/w']=640;f.props['video-params/h']=360
    local p=f:plan()
    check(p.width==640 and p.height==360,'A small source is never upscaled for transmission')
    f.props['video-params/w']=3840;f.props['video-params/h']=2160
    p=f:plan();check(p.width==1920 and p.height==1080,'High follows the established1080p transmission ceiling')
end
do
    local f=fixture('Economy');local p=f:plan(120)
    check(p.fps==30 and p.vf:find('fps=30,',1,true)==1,'The explicit lowest tier caps frame rate')
    for t=10,30 do check(not f:sample(t,'upload',{elapsed=10}),'A manual selection never changes itself') end
    check(f.X.watch_quality_state(f.room).profile=='economy','Manual mode retains its chosen profile')
end
do
    local f=fixture();f:plan()
    for t=0,7 do check(not f:sample(t,'upload',{elapsed=2}),'Startup is not mistaken for poor steady playback') end
    check(not f:sample(8,'upload',{elapsed=2}),'One slow segment does not trigger a switch')
    check(not f:sample(9,'upload'), 'A healthy segment interrupts a transient stall')
    check(not f:sample(10,'upload',{elapsed=2,epoch='old'}),'Late measurements from an older epoch are ignored')
    for t=10,13 do check(not f:sample(t,'upload',{elapsed=1}),'Pressure must persist before reducing quality') end
    check(f:sample(14,'upload',{elapsed=1}),'Sustained upload pressure reduces one tier')
    check(f.X.watch_quality_state(f.room).profile=='high','Pending choices do not impersonate a running encoder')
    f.room.epoch=2;local p=f:plan()
    check(p.profile=='balanced' and p.reason=='network','The new encoder reports its actual tier and measured reason')
    for t=15,28 do check(not f:sample(t,'upload',{elapsed=1}),'Cooldown prevents rapid quality oscillation') end
    check(f:sample(29,'upload',{elapsed=1}),'Persistent pressure may reduce another tier after cooldown')
end
do
    local f=fixture();f:plan()
    for t=8,11 do f:sample(t,'encoder',{elapsed=.7}) end
    check(f:sample(12,'encoder',{elapsed=.7}),'Sustained encoding delay is measured separately from upload')
    f.room.epoch=2;local p=f:plan();check(p.reason=='encoding','Encoding pressure is reported accurately')
    for t=20,64 do check(not f:sample(t,'upload'),'Recovery requires a long continuous healthy window') end
    check(f:sample(65,'upload'),'Stable measured uploads recover one tier')
    f.room.epoch=3;p=f:plan();check(p.profile=='high' and p.reason=='recovery','Recovery restores the high tier')
end
do
    local f=fixture();f:plan()
    for t=8,18 do check(not f:sample(t,'guest',{count=1,ready=0,min_buffer_ms=0,starved=false}),'An unresolved joining guest is not a measured starvation event') end
    check(not f:sample(19,'guest',{count=1,ready=1,min_buffer_ms=2500}),'A ready guest establishes playback')
    for t=20,23 do check(not f:sample(t,'guest',{count=1,ready=1,min_buffer_ms=100,starved=1}),'Guest pressure is debounced') end
    check(f:sample(24,'guest',{count=1,ready=1,min_buffer_ms=100,starved=1}),'A playing guest that persistently starves causes fallback')
    f.room.epoch=2;check(f:plan().reason=='buffering','Guest-buffer pressure has its own reason')
end
do
    local f=fixture('Low');f:plan();f.env.prefs.watch_quality='Auto'
    check(f:plan().profile=='high','Returning to Auto deliberately retries its high-quality baseline')
    f.room.track='two';f.room.path='/two.mkv';f.room.epoch=2
    check(f:plan().profile=='high','A different source gets a fresh bounded quality decision')
end

local bad={ready=0,min_buffer_ms=0,starved=true}
local refill={ready=0,min_buffer_ms=500,starved=false}
local function pressure(f,start)
    local changed=false
    for t=start,start+4 do changed=f:guest(t,bad) or changed end
    return changed
end
local function segments(f,start,first,bytes,values)
    for i=0,5 do f:segment(start+i*.05,first+i,bytes,values) end
end
local function capped()
    local f=fixture();f:plan();f:guest(1)
    segments(f,2,0,117500,{paused=true})
    check(pressure(f,9),'Established repeated starvation requests a smaller stream')
    f.room.epoch=f.room.epoch+1
    return f,f:plan()
end

do
    local f=fixture();f:plan();f:guest(1)
    for _,item in ipairs({{9,bad},{10,bad},{11,refill},{12,refill},{13,bad},{14,bad}}) do
        check(not f:guest(item[1],item[2]),'Short starvation bursts require accumulated measured time')
    end
    check(f:guest(15,refill),'Neutral refills must not erase four seconds of recent starvation')
    check(f:plan().profile=='balanced','Recurring starvation selects only the next tier')
    f=fixture();f:plan();f:guest(1)
    f:guest(9,bad);f:guest(10,bad)
    for t=11,30 do check(not f:guest(t,refill),'An isolated short stall must expire without a downshift') end
    f=fixture();f:plan();f:guest(1)
    for t=9,12 do check(not f:guest(t,{ready=0,min_buffer_ms=200}),'Established low-buffer pressure remains debounced') end
    check(f:guest(13,{ready=0,min_buffer_ms=200}),'A drained established guest is pressure even before cache-pause is reported')
end

do
    local f=fixture();f:plan();f:guest(1)
    local held_refill={held=true,ready=0,min_buffer_ms=500,starved=false}
    for t=9,12 do
        check(not f:guest(t,held_refill),'An automatic hold below the readiness reserve still requires measured pressure')
    end
    check(f:guest(13,held_refill),'An established guest repeatedly holding below 600 ms must request a smaller stream')
    check(f:plan().reason=='buffering','An incomplete held refill reports buffering pressure')

    for _,case in ipairs({'active','enough_buffer','all_ready','unresolved','manual','not_boolean'}) do
        f=fixture(case=='manual' and 'High' or 'Auto');f:plan()
        if case~='unresolved' then f:guest(1) end
        local value={held=true,ready=0,min_buffer_ms=500,starved=false}
        if case=='active' then value.held=false
        elseif case=='enough_buffer' then value.min_buffer_ms=600
        elseif case=='all_ready' then value.ready=1
        elseif case=='not_boolean' then value.held='true' end
        for t=9,24 do
            check(not f:guest(t,value),'Held refill pressure must retain its evidence guards: '..case)
        end
    end

    for _,flag in ipairs({'paused','seeking'}) do
        f=fixture();f:plan();f:guest(1)
        for t=9,11 do f:guest(t,held_refill) end
        local interrupted={held=true,ready=0,min_buffer_ms=500,starved=false};interrupted[flag]=true
        check(not f:guest(12,interrupted),'An explicit pause or seek suppresses held refill pressure')
        for t=13,16 do
            check(not f:guest(t,held_refill),'An interruption clears the earlier held refill history')
        end
        check(f:guest(17,held_refill),'Fresh established hold pressure can adapt after the interruption')
    end
end

do
    local f=fixture();f:plan()
    for t=1,8 do check(not f:guest(t,bad),'Loaded starvation must respect initial join grace') end
    check(pressure(f,9),'A loaded decoder may need a smaller stream before its first successful refill')
    f=fixture();f:plan();f:guest(1,bad)
    for t=9,12 do check(not f:guest(t,bad),'Initial loaded starvation still requires four observed seconds') end
    check(f:guest(13,refill),'An initial loaded decoder refill must age, not discard, measured starvation')
    for _,flag in ipairs({'paused','seeking'}) do
        f=fixture();f:plan();f:guest(1)
        f:guest(9,bad);f:guest(10,bad);f:guest(11,bad)
        local event={ready=0,min_buffer_ms=0,starved=true};event[flag]=true
        check(not f:guest(12,event),'Explicit pause and seek are not delivery pressure')
        for t=13,16 do check(not f:guest(t,bad),'Pause or seek must clear the earlier pressure history') end
        check(f:guest(17,bad),'Fresh sustained pressure after the interruption can still adapt')
    end
end

do
    local f=fixture();f:plan();f.room.guest_count=1;f:guest(1)
    f.now=20;f.room.epoch=2;f:plan()
    for _,t in ipairs({20,21,28}) do
        check(not f:guest(t,{count=0,ready=0,min_buffer_ms=0}), 'Missing fresh epoch feedback supplies no pressure')
    end
    f:guest(29)
    check(pressure(f,30),'A connected guest returning after seek must not receive a second full join grace')
    f=fixture();f:plan();f:guest(1)
    f:guest(9,bad);f:guest(10,bad);f:guest(11,{count=0,ready=0,min_buffer_ms=0})
    for t=12,19 do check(not f:guest(t,bad),'A real new join receives its own grace and no departed pressure') end
    for t=20,23 do check(not f:guest(t,bad),'A returning guest must build fresh measured pressure') end
    check(f:guest(24,bad),'Pressure may adapt after the true join grace and debounce')
end

do
    local f=fixture();f:plan();f:guest(1)
    f:guest(9,bad);f:guest(10,bad);f:guest(11,bad)
    for _,values in ipairs({{at=11},{at=10},{at=30},{epoch='old'}}) do
        local sample={ready=0,min_buffer_ms=0,starved=true}
        for key,value in pairs(values) do sample[key]=value end
        check(not f:guest(12,sample),'Stale, future and old-epoch feedback cannot add pressure')
    end
    for _,t in ipairs({20,25,30,35,40}) do
        check(not f:guest(t,bad),'Long missing intervals cannot become inferred starvation time')
    end
    f=fixture();f:plan();f:guest(1,{sequence=1})
    f:guest(9,{sequence=2,ready=0,min_buffer_ms=0,starved=true})
    for t=10,30 do check(not f:guest(t,{sequence=2,ready=0,min_buffer_ms=0,starved=true}),'A repeated feedback sequence supplies no new evidence') end
    f=fixture();f:plan();f:guest(1)
    for i=0,200 do check(not f:guest(9+i*.25,refill),'Neutral feedback is not starvation') end
    check(#f.room.watch_quality.channels.guest.pressure<=49,'The guest history stays within its fixed twelve-second window')
end

do
    local f=fixture();f:plan();f:guest(1)
    for t=9,12 do check(not f:guest(t,{ready=0,min_buffer_ms=0,starved=true}),'Collect delivery pressure') end
    check(not f:guest(13,{ready=1,min_buffer_ms=1875,starved=false}),'Do not restart on a healthy refill')
    check(f:guest(14,{ready=0,min_buffer_ms=0,starved=true}),'A new stall should retain the earlier pressure')
end

do
    -- Retained numeric observations from a slow delivery path alternate
    -- starvation and refill; no individual bad streak reaches four seconds.
    local observations={{67.294,0,167,true},{67.744,1,1042,false},{68.195,1,1042,false},
        {68.796,1,1042,false},{68.946,0,208,false},{69.997,0,208,false},{70.597,0,0,true},
        {71.348,0,0,true},{72.399,0,448,true},{73.600,0,939,true},{74.200,0,917,false},
        {75.401,0,583,false},{76.001,1,1375,false},{76.152,1,1375,false},{76.902,1,1375,false},
        {77.802,0,333,false},{78.553,0,0,true},{79.003,0,0,true}}
    local f=fixture();f:plan();f:guest(1)
    local changed
    for _,item in ipairs(observations) do
        if f:guest(item[1],{ready=item[2],min_buffer_ms=item[3],starved=item[4]}) then changed=item[1];break end
    end
    check(changed~=nil,'A measured starvation/refill cycle must cause Auto to respond instead of resetting forever')
end

do
    local f,p=capped()
    check(p.profile=='balanced' and p.video_kbps==966 and p.bufsize_kbps==241 and p.audio_kbps==192,
        'The next video ceiling uses measured muxed demand with audio and transport allowance')
    check(p.fps==60 and not p.vf:find('fps=',1,true),'A demand budget must preserve the tier source cadence')
    check(#f.room.watch_quality.media.segments==0,'A replacement epoch must not reuse its earlier demand samples')
    f:guest(14)
    segments(f,22,6,76986,{paused=true})
    for t=22,27 do check(not f:guest(t,bad),'A measured cap must retain the fifteen-second switch cooldown') end
    check(f:guest(28,bad),'Continued delivery pressure may request a further bounded reduction')
    check(f.X.watch_quality_state(f.room).video_kbps==966,'Pending caps must not be reported as the applied encoder')
    f.room.epoch=3;p=f:plan()
    check(p.profile=='low' and p.video_kbps==576 and p.bufsize_kbps==144 and p.audio_kbps==160,
        'Further adaptation uses the most recently offered segment demand')
    f.now=29;f.room.epoch=4;p=f:plan(120)
    check(p.video_kbps==576 and p.fps==120 and #f.room.watch_quality.media.segments==0,
        'A source seek retains the chosen budget while clearing its measurement window')
    f.room.track='different';f.room.path='/different.mkv'
    check(f:plan().video_kbps==48000,'A different source must start from its normal High ceiling')
    check(f.room.watch_quality.suggest~=nil,'Retain a recent recommendation without applying a cap')
end

do
    for _,case in ipairs({'missing','few','short','stale','duplicate','invalid','old_epoch'}) do
        local f=fixture();f:plan();f:guest(1)
        if case=='few' then for i=0,1 do f:segment(10+i*.05,i,117500,{paused=true}) end
        elseif case=='short' then segments(f,10,0,117500,{paused=true,duration=.1})
        elseif case=='stale' then segments(f,1,0,117500,{paused=true})
        elseif case=='duplicate' then for i=0,5 do f:segment(10+i*.05,0,117500,{paused=true}) end
        elseif case=='invalid' then segments(f,10,0,8*1024*1024+1,{paused=true})
        elseif case=='old_epoch' then segments(f,10,0,117500,{paused=true,epoch='old'}) end
        check(pressure(f,14),'Missing demand evidence must not disable the existing profile fallback')
        check(f:plan().video_kbps==20000,'Incomplete, repeated, invalid or stale demand must not invent a bitrate cap: '..case)
    end
    local f=fixture();f:plan();f:guest(1)
    for i=0,9 do f:segment(2+i*.05,i,1000+i,{paused=true}) end
    local media=f.room.watch_quality.media
    check(#media.segments==6 and media.bytes==6039 and media.duration==3,
        'Unique successful segments are measured during grace and holds before timing throttles')
    f:segment(3,0,8*1024*1024);f:segment(3.1,9,8*1024*1024)
    check(media.bytes==6039,'An old uploaded segment cannot re-enter the bounded estimate')
    f:plan();check(f.room.watch_quality.media==media,'Same-plan resume preserves useful current-epoch demand')
    f.props['video-params/w']=1280;f:plan()
    check(#f.room.watch_quality.media.segments==0,'A changed applied encoding plan clears the demand window')
end

do
    for _,mode in ipairs({'High','Balanced','Low','Economy'}) do
        local f=fixture(mode);local p=f:plan();f:guest(1)
        segments(f,10,0,117500)
        check(not pressure(f,14) and f:plan().video_kbps==p.video_kbps,
            'Manual '..mode..' must not acquire an adaptive bitrate ceiling')
    end
    local f=fixture();f:plan();f:guest(1)
    local q=f.room.watch_quality;q.index=4;q.cap=576;f:plan()
    segments(f,10,0,20000,{paused=true})
    check(pressure(f,9),'Economy may still lower its measured budget when delivery remains constrained')
    local limited=f:plan()
    check(limited.video_kbps==256,'The adaptive video budget has a fixed positive lower bound')
    check(limited.constrained and limited.audio_kbps==48 and limited.width<=320 and limited.height<=180 and limited.fps==16,
        'Match resolution and audio to the lowest guest budget')
    local manual=fixture('Economy'):plan()
    check(manual.video_kbps==3000 and manual.audio_kbps==128 and manual.fps==30,
        'Manual Economy keeps its normal settings')
    segments(f,25,6,10000,{paused=true})
    for t=21,40 do check(not f:guest(t,bad),'Pressure at the minimum budget must not cause endless replacement epochs') end
end

local function healthy(f,start,finish,omit)
    local changed=false
    for t=start,finish do
        if omit~='guest' then changed=f:guest(t,{min_buffer_ms=650}) or changed end
        if omit~='encoder' then changed=f:sample(t,'encoder',{elapsed=.5}) or changed end
        if omit~='upload' then changed=f:sample(t,'upload') or changed end
    end
    return changed
end

do
    for _,missing in ipairs({'guest','encoder','upload'}) do
        local f=capped();f:guest(14)
        check(not healthy(f,22,80,missing),'Cap recovery requires fresh '..missing..' evidence throughout the healthy period')
        check(f:plan().video_kbps==966,'A silent measurement channel cannot raise a guest-derived cap')
    end
    local f=capped();f:guest(14)
    check(not healthy(f,22,66),'A cap recovery must wait for the full healthy hysteresis')
    check(healthy(f,67,67),'All-ready native buffer with healthy delivery and encoding permits recovery')
    local p=f:plan()
    check(p.profile=='high' and p.video_kbps==1207,'A recovered tier raises the actual video ceiling by at most twenty-five percent')
    check(healthy(f,68,113),'A cap can continue gradual recovery after the profile has reached High')
    check(f:plan().video_kbps==1508,'High must retain its cap until gradual recovery reaches the normal profile ceiling')
    local q=f.room.watch_quality;q.cap=40000;q.channels={};q.changed=113;q.index=1;f:plan()
    check(healthy(f,114,159) and f:plan().video_kbps==48000 and q.cap==nil,
        'The cap is cleared only when bounded recovery reaches the normal High ceiling')
end

do
    local f=fixture();f:plan();f:guest(1)
    local q=f.room.watch_quality;q.cap=40000;q.index=2;f:plan()
    check(f.X.watch_quality_state(f.room).video_kbps==20000,'A lower profile may constrain a previously larger cap')
    check(healthy(f,9,54),'Healthy capped playback can recover from an independent profile fallback')
    check(f:plan().video_kbps==25000,'Recovery is bounded from the actual applied ceiling, not an older larger cap')
    for t=55,68 do check(not f:guest(t,bad),'A recovered cap still observes switch cooldown') end
    check(f:guest(69,bad) and q.recovery_delay==90,'A rapid failed recovery doubles the next healthy interval')
end

do
    -- Actual half-second production observations during uninterrupted native
    -- playback. Timer quantization occasionally reports a 0.72-second poll.
    local elapsed={
        0.480220,0.480181,0.480377,0.480091,0.480097,0.480240,0.480167,0.480201,0.480120,0.480421,
        0.480096,0.720871,0.480067,0.480404,0.480025,0.479997,0.480203,0.480213,0.480251,0.480244,
        0.480072,0.480199,0.480309,0.480337,0.720086,0.480132,0.480278,0.480054,0.480300,0.480192,
        0.480164,0.480327,0.480140,0.480224,0.480169,0.480230,0.720375,0.480127,0.480231,0.480150,
        0.480230,0.480151,0.480221,0.480287,0.480072,0.480283,0.480203,0.481012,0.719657,0.480946,
        0.479804,0.479931,0.480211,0.480154,0.481513,0.479247,0.480115,0.480257,0.480154,0.720634,
        0.480290,0.479955,0.480272,0.479965,0.480301,0.480199,0.480358,0.480101,0.480103,0.480457,
        0.479989,0.480199,0.720416,0.480431,0.479875,0.480094,0.480208,0.480237,0.480194,0.480191,
        0.480186,0.480184,0.480215,0.480308,0.720251,0.480137,0.480191,0.480137,0.480224,0.480263,
        0.481005,0.479296,0.480105,0.480261,0.480148,0.480213,0.720250,0.480189,0.480226,0.480216,
        0.480325,0.480011,0.480258,0.480159,0.480093,0.480252,0.480361,0.480102,0.480148,0.720349,
        0.480654,0.480252,0.479680,0.480232,0.480282,0.480179,0.480294,0.480107,0.480259,0.480184,
        0.480344,0.720103,
    }
    local f=fixture();f:plan();f:guest(1)
    f.room.watch_quality.cap=1000;f:plan()
    local t,changed=8.777952,false
    for _,duration in ipairs(elapsed) do
        t=t+duration
        changed=f:guest(t) or changed
        changed=f:sample(t,'upload') or changed
        changed=f:sample(t,'encoder',{elapsed=duration}) or changed
    end
    check(changed and f:plan().video_kbps==1250,
        'Healthy measured production cadence must permit the full forty-five-second capped recovery')
end

do
    local f=fixture();f:plan()
    for t=8,11 do check(not f:sample(t,'encoder',{elapsed=.65}),'Genuine encoding pressure retains its four-second debounce') end
    check(f:sample(12,'encoder',{elapsed=.65}),'A duration-weighted window must still detect a sustained 1.3x slow encoder')
    f=fixture();f:plan()
    for i=0,15 do f:sample(8+i*.5,'encoder',{duration=1,elapsed=.5,speed=2}) end
    local channel=f.room.watch_quality.channels.encoder
    check(channel.good_since==8 and #channel.timing.samples==6 and channel.timing.duration==3,
        'The encoder window measures expected playback duration at the shared speed and stays bounded')
    for _,flag in ipairs({'paused','seeking'}) do
        local sample={elapsed=.5};sample[flag]=true
        f:sample(f.now+.5,'encoder',sample)
        check(f.room.watch_quality.channels.encoder==nil,'An intentional pause or seek discards old encoder timing')
        f:sample(f.now+.5,'encoder',{elapsed=.5})
        check(#f.room.watch_quality.channels.encoder.timing.samples==1,'Resumed encoder timing starts from fresh production')
    end
    f:sample(f.now+5,'encoder',{elapsed=.5})
    check(#f.room.watch_quality.channels.encoder.timing.samples==1,'Missing encoder observations cannot extend an old healthy window')
    f.room.epoch=2;f:plan()
    check(f.room.watch_quality.channels.encoder==nil,'An epoch change discards the previous encoder cadence')
end
do
    local f=fixture()
    f.env.mp.observe_property=function() end
    f.props['time-pos']=20;f.props.duration=120
    local path='kairo-modules/system/media/watch_sync.lua'
    if setfenv then setfenv(assert(loadfile(path)),f.env)() else assert(loadfile(path,'t',f.env))() end
    local e={segment_seconds=1,sent_list=true,published_end=24}
    local r={role='host',watch=true,encoder=e,watch_sync={held=true}}
    check(not f.X.watch_sync_freeze(r),'Leave time to deliver the next segment on a slow connection')
    e.published_end=24.75
    check(f.X.watch_sync_freeze(r),'Keep the paused frame inside the six-segment window')
end
print('Watch quality checks passed: '..checks)

do
    local api=fixture().X
    assert(api.watch_recommend(0)==nil)
    assert(api.watch_recommend(500000)=='Economy')
    assert(api.watch_recommend(2000000)=='Low')
    assert(api.watch_recommend(4000000)=='Balanced')
    assert(api.watch_recommend(10000000)=='High')
end
