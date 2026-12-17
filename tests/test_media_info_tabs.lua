-- Check actual Media Information tab styles, selection and unchanged hit geometry.
local function fixture(w)
    local faces,hits={},{}
    local focus,press
    local env=setmetatable({
        X={},C={panel='panel',chrome='chrome',jade='jade',deep='deep',mute='mute'},
        EN='Test font',input_mode='keyboard',sel=1,offset=0,
        idle=function() return false end,
        frame=function() return 0,0 end,
        clamp=function(v,a,b) return math.max(a,math.min(b,v)) end,
        mix=function(a,b,amount) return string.format('%s:%s:%.3f',a,b,amount) end,
        rect=function() end,
        focused=function(id,fallback) return id==focus or fallback end,
        tween=function(_,value) return value end,
        hit=function(id,x,y,width,h,fn) hits[id]={x=x,y=y,w=width,h=h,fn=fn} end
    },{__index=_G})
    env.bevel=function(x,y,w0,h,top,bottom,style)
        if y==51 or y==52 then faces[#faces+1]={x=x,y=y,w=w0,h=h,top=top,bottom=bottom,style=style} end
    end
    local X=env.X
    X.language_text=function(_,en) return en end
    X.layout={
        span=function(total,count) return total/count end,
        cell=function(x,width,count,gap,i)
            local cell=(width-(count-1)*gap)/count
            return x+i*(cell+gap),cell
        end,
        surface=function(top,bottom) return top,bottom end,
        surface_position=function() return .5 end
    }
    X.list_capacity=function() return 6 end
    X.menu_size=function() return w,320 end
    X.scroll_selection=function() end
    X.scrollbar=function() end
    X.role_soft=function() end
    X.label=function() end
    X.legible=function() return 'ink' end
    X.press_feedback=function(id) return id==press and 1 or 0 end
    local path='kairo-modules/system/pages/playback_utilities.lua'
    local chunk
    if setfenv then chunk=assert(loadfile(path));setfenv(chunk,env)
    else chunk=assert(loadfile(path,'t',env)) end
    chunk()
    X.media_info_rows=function()
        local rows={}
        for _,caption in ipairs({'File','Video','Audio','Rendering','Processing','Tracks'}) do
            rows[#rows+1]={section=caption,title=caption,j=caption,sub='Test data'}
        end
        return rows
    end
    local function draw()
        faces,hits={},{}
        X.draw_media_info()
        assert(#faces==6)
        return faces,hits
    end
    local resting,resting_hits=draw()
    for i=1,6 do
        assert(resting[i].style==(i==1 and 'satin' or 'compact'))
        assert(resting[i].h==28 and resting_hits['info-section'..i].h==28)
    end
    focus,press='info-section2','info-section2'
    local pressing,click=draw()
    assert(pressing[2].style=='compact' and pressing[2].top~=resting[2].top,
        'Inactive tab still uses the existing keyboard/hover feedback')
    local target=click['info-section2']
    assert(pressing[2].y==resting[2].y+1 and pressing[2].h==27)
    assert(target.x==resting[2].x and target.w==resting[2].w and target.y==51 and target.h==28)
    target.fn()
    assert(env.sel==2)
    press=nil
    local selected=draw()
    assert(selected[1].style=='compact' and selected[2].style=='satin')
    assert(selected[2].top:find('jade',1,true),'The active tab keeps its accent')
end
fixture(480)
fixture(960)
print('Media Information tabs: active and compact profiles, focus/press, target order and selection passed')
