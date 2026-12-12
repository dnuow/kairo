-- Folder actions must never extend over the displayed path or the gap.
local hits={}
local env=setmetatable({
    X={label=function() end,text_width=function() return 42 end}, C={},
    rect=function() end, hit=function() error('unexpected extra hit target') end,
    button=function(id,x,y,w,h,j,e,fn,focus,index)
        hits[#hits+1]={id=id,x=x,y=y,w=w,h=h,fn=fn,index=index}
    end,
},{__index=_G})
assert(loadfile('kairo-modules/system/pages/sharing.lua','t',env))()
local function choose() end
local function open() end
for _,width in ipairs({508,862}) do
    for _,configured in ipairs({false,true}) do
        hits={}
        env.X.share_destination({folder=configured and 'Music',open=configured and open,choose=choose},0,0,width,3)
        local change=hits[#hits]
        assert(change.fn==choose and change.index==3 and change.x+change.w==width-3)
        assert(change.y==3 and change.h==28 and hits[1].x>width/2)
        if configured then
            assert(#hits==2 and hits[1].fn==open and hits[1].x+hits[1].w==change.x-4)
        else
            assert(#hits==1)
        end
    end
end
