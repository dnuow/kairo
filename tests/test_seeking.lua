local now,commands,timers,events=10,{},{},{}
local properties={path='https://media.example/video', ['stream-open-filename']='https://cdn.example/video.mp4',
    ['playlist-pos']=0,['playlist/0/id']=1}
local env=setmetatable({X={},prefs={seek_live='yes'},
    gp=function(key,default) return properties[key] or default end,
    gn=function(key,default) return tonumber(properties[key]) or default end,
    mp={get_time=function() return now end,
        get_property_native=function(key) return properties[key] end,
        commandv=function(...) commands[#commands+1]={...} end,
        register_event=function(name,callback) events[name]=callback end,
        add_timeout=function(seconds,callback)
            local timer={at=now+seconds,callback=callback}
            function timer:kill() self.killed=true end
            timers[#timers+1]=timer;return timer
        end}}, {__index=_G})
local chunk=assert(loadfile('kairo-modules/system/media/seeking.lua','t',env));chunk()
local function advance(seconds)
    now=now+seconds
    for _,timer in ipairs(timers) do
        if not timer.killed and not timer.fired and timer.at<=now then timer.fired=true;timer.callback() end
    end
end
local checks=0
local function check(value,message) checks=checks+1;assert(value,message) end
local function count() return #commands end

for target=1,25 do env.X.seek_target(target,false);advance(.02) end
check(count()==0,'moving across a network timeline must not flush it on every pointer update')
advance(.19)
check(count()==1 and tonumber(commands[1][2])==25 and commands[1][3]=='absolute+keyframes','settled drag target uses one keyframe preview')
for _=1,20 do env.X.seek_target(25,false);advance(.03) end
check(count()==1,'stationary pointer ticks must not request the same network range repeatedly')
env.X.seek_target(32,false);advance(.05);env.X.seek_target(34.125,true);advance(1)
check(count()==2 and tonumber(commands[2][2])==34.125 and commands[2][3]=='absolute+exact','release goes directly to the final exact position and cancels an older preview')

for _,event in ipairs({'start-file','end-file','shutdown'}) do
    env.X.seek_target(45,false);events[event]();advance(.3)
    check(count()==2,event..' must cancel a pending seek')
end
env.X.seek_target(50,false);env.X.seek_cancel_pending();advance(.3)
check(count()==2,'canceling a drag must cancel its pending seek')
env.X.seek_target(55,false);properties['playlist/0/id']=2;advance(.3)
check(count()==2,'a stale request must not seek a replacement item')
env.prefs.seek_live='no';env.X.seek_target(60,false);advance(.3)
check(count()==2,'live seeking off waits for release')
env.X.seek_target(61,true)
check(count()==3 and commands[3][3]=='absolute+exact','live seeking off still seeks exactly on release')

env.prefs.seek_live='yes';properties.path='kairo-media://saved/item';properties['stream-open-filename']=''
env.X.seek_target(63,false);advance(.19)
check(count()==4 and commands[4][3]=='absolute+keyframes','saved server media follows bounded network seeking')
properties.path='/library/movie.mkv';env.X.seek_target(70,false)
check(count()==4,'local drag retains the existing short throttle')
advance(.13);env.X.seek_target(72,false)
check(count()==5 and commands[5][3]=='absolute+exact','local drag retains exact preview behavior')
env.X.seek_target(0/0,true);env.X.seek_target(math.huge,true)
check(count()==5,'non-finite positions are rejected')
print('Seeking: '..checks..' checks passed')
