
local root='kairo-modules/system/'
local function noop() end
local function scenario(sw,sh,scale,language)
    local e=setmetatable({X={},W=960,H=540,shift=0,layers={},hits={},anim={},mode='music',
        C=setmetatable({deep='1D2515',panel='293321',chrome='596B42',jade='A9C47B',lcd='DDE9BE',
            pearl='EDF2E3',edge='63744B',black='090D06',mute='B4C0A1'}, {__index=function() return '778866' end}),
        prefs={ui_scale=100,text_scale=scale,language=language,visualizer='Off',material='Metallic'},
        EN='EN',JP='JP',NUM='NUM',input_mode='mouse',mp={get_time=function() return 10 end},
        idle=function() return false end,rect=noop,grad=noop,bevel=noop,add=noop}, {__index=_G})
    local X=e.X
    e.clamp=function(v,a,b) return math.min(b,math.max(a,v)) end
    e.rgb=function(c) return c:sub(5,6)..c:sub(3,4)..c:sub(1,2) end
    e.mix=function(a,b,t)
        local function channel(i)
            local x,y=tonumber(a:sub(i,i+1),16),tonumber(b:sub(i,i+1),16)
            return math.floor(x+(y-x)*t+.5)
        end
        return string.format('%02X%02X%02X',channel(1),channel(3),channel(5))
    end
    e.clock=function(v) return tostring(v) end
    for _,k in ipairs({'apply_video_margins','shadow','finished_gradient','label','scrollbar','focus_ring'}) do X[k]=noop end
    X.jam_music_media=function() return nil end
    X.language_text=function(j,en) return language=='Japanese only' and j or en end
    X.pt_text=function(en) return en end
    X.motion_ms=function() return 0 end
    X.bevel_shadow_strength=function() return 0 end
    X.text_height=function(n) return math.floor(n*scale/100+.5) end
    X.fit_height=function(size,_,part) return math.min(size,part) end
    X.text_width=function(s,n) return utf8.len(s)*n*.6*scale/100 end
    for _,name in ipairs({'render/layout','ui/hit_animation','ui/components','pages/music'}) do
        assert(loadfile(root..name..'.lua','t',e))()
    end
    local face,caption,outline
    local actual_face=X.action_key_face
    X.action_key_face=function(id,x,y,w,h,focus,primary,profile)
        if id=='music-lyric-follow' then face={x=x,y=y,w=w,h=h,profile=profile,primary=primary} end
        return actual_face(id,x,y,w,h,focus,primary,profile)
    end
    local actual_caption=X.key_caption
    X.key_caption=function(x,y,w,h,j,en,fg,sink)
        caption={j=j,en=en,y=y,w=w,h=h,fg=fg,sink=sink}
        actual_caption(x,y,w,h,j,en,fg,sink)
    end
    -- Paint paths below do not require the legacy control's ASS capture.
    e.button=function(id,x,y,w,h,_,_,fn) e.hit(id,x,y,w,h,fn) end
    e.bevel=function(x,y,w,h,top,bottom,p)
        if face and x==face.x and y>=face.y and y<=face.y+1 then
            outline={x=x,y=y,w=w,h=h,top=top,bottom=bottom,style=p}
        end
    end
    X.press_feedback=function(id) return e.pressed==id and 1 or 0 end
    assert(e.layout(sw,sh))
    local g=X.music_geometry()
    local lx,ly,lw,lh=g.pad,g.ly,g.left,g.lh
    local draw
    for i=1,50 do
        local name,v=debug.getupvalue(X.draw_music,i)
        if name=='draw_lyrics' then draw=v;break end
    end
    assert(draw)
    local lines={}
    for i=1,70 do lines[i]={text='Original synthetic line '..i,time=i*3} end
    local timed=true
    X.music_lyrics=function() return lines,timed end
    local function paint()
        e.hits={};face=nil;caption=nil;outline=nil
        draw(lx,ly,lw,lh,'synthetic-local-track',100,not g.tabs_y,nil,220,nil)
        for _,h in ipairs(e.hits) do if h.id=='music-lyric-follow' then return h end end
    end
    assert(not paint(),'Automatic follow has no manual action')
    assert(X.music_lyric_geometry.total>X.music_lyric_geometry.count)
    X.music_lyric_scroll(1)
    assert(X.lyric_manual)
    local h=assert(paint())
    assert(face and face.profile=='home_satin' and not face.primary,'Follow must use the shared queue satin face')
    local rest=assert(outline)
    assert(rest.style=='satin' and caption.en=='Follow' and caption.j~='' and caption.sink==0)
    local fw=math.min(115,lw*.36)
    assert(h.x==lx+lw-fw-5 and h.y==ly+3 and h.w==fw and h.h==19)
    assert(face.x==h.x and face.y==h.y+1 and face.w==h.w and face.h==17)
    assert(h.y+h.h<=ly+25 and h.x+h.w<lx+lw)
    assert(X.pointer_target(h.x,h.y+h.h/2)==h and X.pointer_target(h.x+h.w-1,h.y+h.h/2)==h)
    e.hover_id=h.id;h=assert(paint())
    assert(outline.top~=rest.top and face.profile=='home_satin','Native hover highlight is still wired')
    e.pressed=h.id;h=assert(paint())
    assert(outline.style=='inset' and caption.sink==1,'Native press travel is still wired')
    e.pressed=nil;e.hover_id=nil
    X.pointer_target(h.x+h.w/2,h.y+h.h/2).fn()
    assert(not X.lyric_manual and not paint(),'The same click returns to timed follow')
    timed=false;X.lyric_manual=true
    assert(not paint(),'Untimed lyrics have no Follow action')
end
for _,sz in ipairs({{960,540},{480,700},{560,380}}) do
    for _,scale in ipairs({80,100,120}) do
        for _,language in ipairs({'English only','Japanese only','EN / JP'}) do
            scenario(sz[1],sz[2],scale,language)
        end
    end
end
print('Follow matches queue satin through actual timed lyrics draw, pointer click and state; 27 size/scale/language scenarios')
