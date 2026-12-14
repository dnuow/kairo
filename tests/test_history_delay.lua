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

local home='kairo-modules/system/pages/home.lua'
if setfenv then local chunk=assert(loadfile(home));setfenv(chunk,env);chunk()
else assert(loadfile(home,'t',env))() end
X.library={progress={old={completed=true}}}
X.key=function(path) return path end
env.history={{path='movie',duration=100,pos=95},{path='old',pos=0},
    {path='four.flac',pos=0,finished=true},{path='partial',duration=100,pos=94},
    {path='unknown',duration=0,pos=9},{path='https://example.org/a',finished=true}}
assert(X.home_history()==env.history)
env.prefs.hide_completed_recent='yes'
local visible=X.home_history()
assert(#visible==2 and visible[1].path=='partial' and visible[2].path=='unknown')
assert(#env.history==6,'Home filtering must preserve full history')
env.prefs.library_completed=100
assert(#X.home_history()==3)
props['time-pos']=0;env.remember()
assert(#X.home_history()==4 and X.home_history()[1].path=='four.flac')
env.prefs.hide_completed_recent='no'
assert(#X.home_history()==6)
print('Recent Media completion threshold, replay and full history passed')

now=100;env.prefs.history_delay=nil
props.path='default.flac';props.speed=1;env.remember()
advance(0,0);advance(29,29)
assert(not env.current and X.history_candidate)
advance(1,30)
assert(env.current.path=='default.flac' and not X.history_candidate)
