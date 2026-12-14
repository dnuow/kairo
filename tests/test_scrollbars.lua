X={frame_time=1}
mode='settings'
W,H,shift=960,540,0
prefs={scrollbars='Auto-hide'}
C={jade='accent',lcd='bright',line='rail'}
local shapes={}
function mix(a,b,t) return t==1 and b or a end
function rgb(c) return c end
function add(s) shapes[#shapes+1]=s end
local function width()
    local _,curves=shapes[1]:gsub(' b ','')
    assert(curves==4 and not shapes[1]:find('rail'))
    local left=shapes[1]:match('}m (%d+)')
    local right=shapes[1]:match(' l (%d+)')
    return (right-left)/64
end
function clamp(v,lo,hi) return math.max(lo,math.min(hi,v)) end
dofile('kairo-modules/system/input/scroll.lua')
dofile('kairo-modules/system/ui/hit_animation.lua')
X.motion_ms=function() return 0 end
anim={}
local position=0
local function draw()
    shapes,hits,X.scrollbars={},{},{}
    X.scrollbar('list',10,100,0,200,100,20,position,function(v) position=v end)
    return #shapes
end
assert(draw()==0)
input_mode='mouse'
mx,my=35,60
assert(X.scrollbar_pointer_changed())
assert(draw()==1 and X.pointer_target(102,50).id=='list')
-- Older Windows renderers inspect the suffix after the drawing scale.
assert(shapes[1]:match('\\p7[^}]+}'))
X.frame_time=3
assert(draw()==1 and not X.scrollbar_pointer_changed())
mx=5
assert(X.scrollbar_pointer_changed())
X.frame_time=5
assert(draw()==0)
position=20
assert(draw()==1 and width()==3 and X.scrollbar_deadline>1)
X.frame_time=6
assert(draw()==0)
hover_id='list'
assert(draw()==1 and width()==5)
X.scroll_drag=X.scrollbars.list
X.scroll_drag.anchor=0
hover_id=nil
X.scroll_drag_to(160)
assert(position==80 and draw()==1 and width()==5)
X.scroll_drag=nil
prefs.scrollbars='Hidden'
assert(draw()==0 and #hits==0 and not X.scrollbars.list)
prefs.scrollbars='Always'
X.frame_time=5
assert(draw()==1 and #hits==1)

for _,scale in ipairs({1,1.25,1.5,2}) do
    X.osd_w,X.osd_h=W*scale,H*scale
    assert(draw()==1 and math.abs(width()*scale-3*scale)<=.51)
end
X.motion_ms=function() return 140 end
motion=.01
hover_id='list'
assert(draw()==1 and width()>3 and width()<5)
