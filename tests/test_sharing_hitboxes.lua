-- Folder actions must never extend over the displayed path or the gap.
local hits={}
local env=setmetatable({
    X={label=function() end,text_width=function() return 42 end}, C={},
    rect=function() end, hit=function() error('unexpected extra hit target') end,
    button=function(id,x,y,w,h,j,e,fn,focus,index)
        hits[#hits+1]={id=id,x=x,y=y,w=w,h=h,fn=fn,index=index}
    end,
},{__index=_G})
local menu_size=env.X.menu_size
assert(loadfile('kairo-modules/system/render/layout.lua','t',env))()
env.X.menu_size=menu_size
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

-- Footer labels must not reserve bitmap space. The visible Save rectangle
-- and pointer target match, including in portrait and pressed states.
-- A bilingual caption must leave room before the folder, even at 120%.
local bounds={}
env.X.ui_text=function(s) return s=='Save to' and '保存先 / Save to' or s end
env.X.text_width=function() return 102 end
env.X.label=function(_,_,s,_,_,_,_,clip) bounds[s]=clip end
env.X.share_destination({folder='Music',open=open,choose=choose},0,0,508,3)
assert(bounds['保存先 / Save to'][3]<bounds.Music[1])
env.X.ui_text=nil
env.X.text_width=function() return 42 end
for _,width in ipairs({460,536,890}) do
    local face,caption,target
    local footer={}
    local function noop() end
    local rows={kind='receive',first_file=5,session={message='Connected'},
        {kind='summary',title='Incoming files',sub='Review',value='1 file'},
        {kind='transfers',title='Transfers'},
        {kind='stop',title='Decline'},
        {kind='primary',title='Accept all'},
        {kind='file',title='test.flac',value='1 MiB',fn=noop}}
    env.X.sharing_rows=function() return rows end
    env.X.menu_size=function() return width,410 end
    env.mode='sharing-files';env.list_names={[env.mode]={'','Sharing'}}
    env.prefs={thumbnails='no'};env.offset=0;env.sel=1
    env.frame=function() return 0,0 end
    env.X.row_surface=noop;env.X.panel_light=noop;env.X.divider=noop;env.grad=noop;env.icon=noop;env.mix=noop;env.back=noop
    env.focused=function() return false end
    env.clamp=function(x,a,b) return math.min(math.max(x,a),b) end
    env.button=function(id,x,y,w,h,j,e,fn,focus,index,depth,opacity,highlight,glyph)
        assert(not glyph and x%1==0 and w%1==0)
        footer[e]={x=x,w=w}
    end
    env.X.button_face=function(id,x,y,w,h)
        face={x,y,w,h};return 'white',nil,1
    end
    env.hit=function(id,x,y,w,h) target={x,y,w,h} end
    env.X.label=function(x,y,text,size,color,anchor)
        if text=='Save' then caption={x,y,anchor} end
    end
    env.X.draw_shared_files()
    assert(footer.Transfers and footer['Accept all'] and footer.Decline and footer.Back)
    assert(footer.Transfers.x+footer.Transfers.w<=footer.Decline.x-6)
    assert(footer['Accept all'].x+footer['Accept all'].w==width-14)
    for i=1,4 do assert(face[i]==target[i]) end
    assert(caption[1]==face[1]+face[3]/2 and caption[2]==face[2]+face[4]/2+1 and caption[3]==5)
end
