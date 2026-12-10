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
    return f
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
    for t=8,18 do check(not f:sample(t,'guest',{count=1,ready=0,min_buffer_ms=0,starved=1}),'A newly joining guest is not a reason to downgrade') end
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
print('Watch quality checks passed: '..checks)
