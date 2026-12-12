local function noop() end
local display
local mp={add_timeout=noop,add_key_binding=noop,get_time=function() return 10 end,
    add_periodic_timer=function(t) return {timeout=t,kill=noop,resume=noop} end,
    observe_property=function(key,_,cb) if key=='display-fps' then display=cb end end}
local X={motion_ms=function() return 0 end}
local prefs={ui_refresh='Adaptive',idle_saving='yes',ui_clock='no'}
local env=setmetatable({X=X,mp=mp,prefs=prefs,opened=0,W=1200,mode='music',
    idle=function() return false end,gb=function(_,d) return d end,gn=function(_,d) return d end,
    clamp=function(v,a,b) return math.max(a,math.min(b,v)) end,set_mode=noop}, {__index=_G})
assert(loadfile('kairo-modules/system/core/scheduler.lua','t',env))()
display('display-fps',100)
assert(X.refresh_target()==100)
display('display-fps',500)
assert(X.refresh_interval()==.002)
display('display-fps',600)
assert(X.refresh_target()==600)
display('display-fps',100)
prefs.ui_refresh='500 FPS'
X.active_until=11
assert(X.ui_interval(10)==.002)
X.menu_gpu_active='seek'
X.seek_geometry={duration=240,w=900}
assert(X.ui_interval(12)==.2,'Idle playback must not poll at 500 Hz')
env.perf={seek_cost={}}
assert(X.ui_interval(12)==.2,'F9 should sample normal playback')
X.seek_geometry.second=12
X.timeline_visual={mark=1,sec=12}
X.timeline_position=function() return 12.2 end
X.menu_gpu_seek=function() return true end
X.timeline_frame(12,1200)
assert(#env.perf.seek_cost==1 and not env.dirty)
env.perf=nil
X.play_pos=12.95
assert(math.abs(X.ui_interval(12)-.05)<.0001)
X.next_lyric_time=12.97
assert(math.abs(X.ui_interval(12)-.02)<.0001)
X.seek_geometry.jam=true
assert(X.ui_interval(12)==.1)
X.tray_hidden=true
assert(X.ui_interval(10)==1)
print('High refresh targets and idle throttling passed')
