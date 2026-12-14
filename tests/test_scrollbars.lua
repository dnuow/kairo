X={frame_time=1}
mode='settings'
W,shift=960,0
prefs={scrollbars='Auto-hide'}
C={jade='accent',lcd='bright',line='rail'}
local shapes={}
function rect(...) shapes[#shapes+1]={...} end
function clamp(v,lo,hi) return math.max(lo,math.min(hi,v)) end
dofile('kairo-modules/system/input/scroll.lua')
dofile('kairo-modules/system/ui/hit_animation.lua')
X.motion_ms=function() return 0 end
anim={}
local position=0
local function draw()
    shapes,hits,X.scrollbars={},{},{}
    X.scrollbar('list',100,0,200,100,20,position,function(v) position=v end)
    return #shapes
end
assert(draw()==0 and X.pointer_target(102,50).id=='list')
position=20
assert(draw()==3 and shapes[1][3]==3 and X.scrollbar_deadline>1)
X.frame_time=2
assert(draw()==0)
hover_id='list'
assert(draw()==4 and shapes[2][3]==5)
X.scroll_drag=X.scrollbars.list
X.scroll_drag.anchor=0
hover_id=nil
X.scroll_drag_to(160)
assert(position==80 and draw()==4)
X.scroll_drag=nil
prefs.scrollbars='Hidden'
assert(draw()==0 and #hits==0 and not X.scrollbars.list)
prefs.scrollbars='Always'
X.frame_time=5
assert(draw()==3 and #hits==1)
