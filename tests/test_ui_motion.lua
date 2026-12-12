X={refresh_interval=function() return 1/120 end}
prefs={motion_style='Fluid',motion=140}
function clamp(a,b,c) return math.max(b,math.min(c,a)) end
anim={};motion=.1
dofile('kairo-modules/system/themes/design.lua')
dofile('kairo-modules/system/ui/hit_animation.lua')
local function sample(at,target)
    X.frame_time=at
    active_animation=false
    return tween('row',target)
end
assert(sample(0,0)==0)
local first=sample(10,1)
assert(first>0 and first<.15 and active_animation)
assert(sample(10,1)==first)
local mid=sample(10.06,1)
assert(mid>.45 and mid<.75)
local back=sample(10.07,0)
assert(back>0 and back<mid and mid-back<.15)
assert(sample(10.22,0)==0 and not active_animation)
for _,hz in ipairs({30,60,100,120,240}) do
    X.refresh_interval=function() return 1/hz end
    anim={}
    sample(0,0)
    local prev=0
    for i=0,math.ceil(.14*hz) do
        local v=sample(1+i/hz,1)
        assert(v>=prev and v<=1)
        prev=v
    end
    assert(prev==1 and not active_animation)
end
assert(sample(2,0)>0)
prefs.motion_style='Instant'
assert(sample(2.01,0)==0 and not active_animation)
prefs.motion_style='Classic';motion=.016
assert(sample(3,1)>0 and active_animation)
prefs.motion_style='Fluid';X.settings_search_edit=true
assert(sample(4,0)==0 and not active_animation)
X.settings_search_edit=nil
mode='home';X.pressed_control={mode=mode,id='row',time=5}
X.frame_time=5
assert(X.press_feedback('row')==1)
X.frame_time=5.055
assert(math.abs(X.press_feedback('row')-.5)<.001)
X.frame_time=5.12;active_animation=false
assert(X.press_feedback('row')==0 and not active_animation)
-- A compositor transition submits the destination only once. If unavailable,
-- the caller restores the source values and uses the timed fallback.
X.blend_targets={}
anim={row=0,other=1}
assert(sample(6,1)==1 and X.blend_targets.row==0 and not active_animation)
assert(tween('other',0)==0 and X.blend_targets.other==1 and not active_animation)
assert(tween('new',1)==1 and X.blend_targets.new==nil)
X.pressed_control={mode=mode,id='row',time=6}
assert(X.press_feedback('row')==0 and X.blend_press==X.pressed_control)
for id,old in pairs(X.blend_targets) do anim[id]=old end
X.blend_targets=nil
local v=sample(6.01,1)
assert(v>0 and v<1 and active_animation)
assert(sample(6.2,1)==1 and not active_animation)
print('UI motion passed')
