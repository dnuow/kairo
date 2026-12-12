-- An empty JSON array retains its mp.utils array metatable after decoding.
local options=setmetatable({},{__jsontype='array'})
local saved,observer,timer
local env=setmetatable({X={},mp={},pp='prefs',hp='history'}, {__index=_G})
env.read=function(k) return k=='prefs' and {options=options} or {} end
env.write=function(_,data)
    assert(not getmetatable(data.options))
    saved=data.options.volume
    return true
end
env.clamp=function(n,a,b) return math.min(math.max(n,a),b) end
env.mp.get_property_number=function() return 70 end
env.mp.register_event=function() end
env.mp.observe_property=function(k,t,fn)
    if k=='volume' and t=='number' then observer=fn end
end
env.mp.add_timeout=function(_,fn) timer={kill=function() end,fire=fn};return timer end
local function load_module(name)
    assert(loadfile('kairo-modules/system/'..name..'.lua','t',env))()
end
load_module('core/preferences')
load_module('core/events')
load_module('media/playback_controls')
observer('volume',70)
assert(not timer and env.stored.volume==nil)
local level
env.mp.set_property_number=function(_,n) level=n end
env.X.control_geometry={['volume-control']={property='volume',min=0,max=100,x=0,w=100}}
env.X.control_set('volume-control',33)
observer('volume',level)
assert(timer and not saved)
timer.fire()
assert(saved==33)
observer('volume',0)
timer.fire()
assert(saved==0)
options={volume=33,speed=1}
load_module('core/preferences')
assert(env.stored.volume==33 and env.stored.speed==1)
print('Volume persistence and slider debounce passed')
