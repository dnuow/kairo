X={frame_time=1}
mode='settings'
W,H,shift=960,540,0
prefs={scrollbars='Auto-hide'}
C={black='edge',jade='accent',lcd='bright',line='rail'}
local shapes={}
function mix(a,b,t) return t==1 and b or a end
function rgb(c) return c end
function add(s) shapes[#shapes+1]=s end
local function width()
    local function bounds(shape)
        assert(not shape:find(' b '))
        local l,t,r,_,_,b=shape:match('}m (%d+) (%d+) l (%d+) (%d+) (%d+) (%d+)')
        return l,t,r,b
    end
    local left,top,right,bottom=bounds(shapes[1])
    local l,t,r,b=bounds(shapes[2])
    local scale=(X.osd_w or W)/W
    for _,gap in ipairs({l-left,t-top,right-r,bottom-b}) do
        assert(math.abs(gap*scale/64-1)<.02)
    end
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
assert(draw()==12 and X.pointer_target(102,50).id=='list')
-- Three inset grooves, each followed by a one-pixel highlight.
for i=0,2 do
    local mid=(17+i*3)*64
    for lip=0,1 do
        local l,t,r,_,_,b=shapes[7+i*2+lip]:match('}m (%d+) (%d+) l (%d+) (%d+) (%d+) (%d+)')
        assert(tonumber(t)==mid+(lip-1)*64 and tonumber(b)==mid+lip*64)
        assert(tonumber(l)==101*64 and tonumber(r)==104*64)
    end
end
-- Older Windows renderers inspect the suffix after the drawing scale.
assert(shapes[1]:match('\\p7[^}]+}'))
X.frame_time=3
assert(draw()==12 and not X.scrollbar_pointer_changed())
mx=5
assert(X.scrollbar_pointer_changed())
X.frame_time=5
assert(draw()==0)
position=20
assert(draw()==12 and width()==5 and X.scrollbar_deadline>1)
X.frame_time=6
assert(draw()==0)
hover_id='list'
assert(draw()==12 and width()==7)
X.scroll_drag=X.scrollbars.list
X.scroll_drag.anchor=0
hover_id=nil
X.scroll_drag_to(160)
assert(position==80 and draw()==12 and width()==7)
X.scroll_drag=nil
prefs.scrollbars='Hidden'
assert(draw()==0 and #hits==0 and not X.scrollbars.list)
prefs.scrollbars='Always'
X.frame_time=5
assert(draw()==12 and #hits==1)

for _,scale in ipairs({1,1.25,1.5,2}) do
    X.osd_w,X.osd_h=W*scale,H*scale
    assert(draw()==12 and math.abs(width()*scale-5*scale)<=.51)
end
X.motion_ms=function() return 140 end
motion=.01
hover_id='list'
assert(draw()==12 and width()>5 and width()<7)
