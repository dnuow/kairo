local now,props=0,{path='one.flac',duration=300,['time-pos']=90}
local function get(k,fallback) if props[k]~=nil then return props[k] end;return fallback end
local env=setmetatable({
    mp={get_time=function() return now end},gp=get,gn=get,gb=get,
    absolute=function(p) return p end,
    prefs={history='yes',history_delay=5},history={{path='other.flac'},{path='one.flac',pos=42}},
    clamp=function(n,a,b) return math.max(a,math.min(n,b)) end
},{__index=_G})
local file='kairo-modules/system/core/state_history.lua'
if setfenv then local chunk=assert(loadfile(file));setfenv(chunk,env);chunk()
else assert(loadfile(file,'t',env))() end
local saves=0
local X={defer_playback_save=function() saves=saves+1 end}
env.X=X
local function advance(dt,pos)
    now=now+dt;props['time-pos']=pos;X.history_candidate.sample(pos)
end
env.remember()
advance(0,90);advance(1,91)
props.pause=true;advance(10,91);props.pause=false
advance(0,91);advance(1,92);advance(.1,200)
props['paused-for-cache']=true;advance(10,200);props['paused-for-cache']=false
advance(0,200);advance(2,202)
assert(not env.current and saves==0 and env.history[2].pos==42)
advance(1,203)
assert(#env.history==2 and env.history[1].pos==203 and saves==1 and not X.history_candidate)
props.path='two.flac';env.remember();advance(0,0);advance(4,4)
props.path='three.flac';env.remember();props.speed=2;advance(0,0);advance(3,6)
assert(#env.history==2 and not env.current)
advance(2,10)
assert(env.history[1].path=='three.flac' and #env.history==3)
props.path='four.flac';env.remember();advance(0,0);env.prefs.history='no';advance(10,20)
assert(not X.history_candidate and #env.history==3)
env.prefs.history='yes';env.prefs.history_delay=0;env.remember()
assert(env.current.path=='four.flac' and #env.history==4)
print('Recent Media playback delay passed')
