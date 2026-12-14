function names(j,e)
    if prefs.language=='Português' then return '\1'..X.pt_text(e),nil,EN,EN end
    if prefs.language=='English only' or j==e then return '\1'..e,nil,EN,JP end
    if prefs.language=='Japanese only' then return '\1'..j,nil,JP,EN end
    if prefs.language=='EN / JP' then return '\1'..e,'\1'..j,EN,JP end
    return '\1'..j,'\1'..e,JP,EN
end
function pair(x,y,j,e,size,c,sub,align,clip)
    local a,b,f,g=names(j,e)
    size=X.label(x,y,a,size,c,align,f,clip)
    if b then
        X.label(x,y+math.floor(size*clamp(tonumber(prefs.text_scale) or 100,80,120)/100+.5)+2,b,math.max(9,math.floor(size*.66)),sub or c,align,g,clip)
    end
end
function X.row_text(x,y,v,fg,muted,right,bottom,plain)
    local j=not plain and (v.j or X.translations[v.title])
    if j and (prefs.language=='EN / JP' or prefs.language=='JP / EN') then
        local scale=clamp(tonumber(prefs.text_scale) or 100,80,120)/100
        local title_size=bottom-y<45 and scale>1 and 12 or 13
        local subtitle_y=math.min(bottom-math.ceil(10*scale),y+math.floor(title_size*scale+.5)+math.floor(9*scale+.5)+5)
        pair(x,y+1,j,v.title,title_size,fg,muted,7,{x,y,right,math.min(bottom,subtitle_y)})
        X.label(x,subtitle_y,v.sub,9,muted,7,EN,{x,subtitle_y,right,bottom},false,false)
    else
        local title=j and prefs.language=='Japanese only' and j or v.title
        X.label(x,y+5,title,14,fg,7,plain and 'KAIRO_MEDIA_EN' or EN,{x,y,right,y+26},false,plain)
        local detail_size=bottom-y>=42 and 11 or 9
        X.label(x,y+26,v.sub,detail_size,muted,7,EN,{x,y+25,right,bottom},false,plain)
    end
end
function X.legible(background)
    local color=rgb(background)
    local function linear(i)
        local v=tonumber(color:sub(i,i+1),16)/255
        return v<=.04045 and v/12.92 or ((v+.055)/1.055)^2.4
    end
    local luminance=.2126*linear(5)+.7152*linear(3)+.0722*linear(1)
    return luminance>.179 and '000000' or 'FFFFFF'
end
local function button_labels(x,y,w,h,j,e,fg,subfg,press_sink,opacity,icon_name)
    local pad_x=math.min(12,math.max(6,math.floor(w*.08)))
    local clip={x+pad_x,y+2,x+w-pad_x,y+h-2}
    local p,q,f,g=names(j,e)
    local dark_etch=(not opacity or opacity>=75) and fg~='000000' and C.black or nil
    local outline=opacity and opacity<60 and fg~='000000' and C.black or nil
    local psize=q and math.min(13,math.max(10,math.floor(h*.35))) or math.min(14,math.max(11,math.floor(h*.39)))
    local py=y+press_sink+(q and math.floor(h*.34+.5) or math.floor(h*.50+.5))
    local text_x=x+w/2
    local qsize=math.min(10,math.max(8,math.floor(h*.25)))
    if icon_name then
        local width=math.max(X.text_width(p,psize,f),q and X.text_width(q,qsize,g) or 0)
        local size=math.min(17,h-8)
        local group_width=size+6+width
        if group_width<=w-2*pad_x and X.ui_icon(icon_name,text_x-group_width/2+size/2,
            y+h/2+press_sink,size,fg=='000000',fg) then text_x=text_x+(size+6)/2 end
    end
    X.label(text_x,py,p,psize,fg,5,f,clip,false,false,outline,true,nil,dark_etch)
    if q then
        local qy=y+press_sink+math.floor(h*.71+.5)
        local sub_outline=opacity and opacity<60 and subfg~='000000' and C.black or nil
        X.label(text_x,qy,q,qsize,subfg,5,g,clip,false,false,sub_outline,true,nil,subfg~='000000' and dark_etch or nil)
    end
end
-- Share RGB calculations at the actual rendered intensity for
-- every matching face in the frame, especially repeated queue controls.
local faces,owner={},nil
function X.key_face(x,y,w,h,amount,opacity)
    local q=clamp(amount,0,1)
    if owner~=layers then owner=layers;faces={} end
    local colors=faces[q]
    if not colors then
        local top=mix(mix(C.panel,C.chrome,.22),C.lcd,q)
        local bottom=mix(C.deep,mix(C.chrome,C.lcd,.66),q)
        colors={top,bottom,X.legible(mix(top,bottom,.5)),X.legible(mix(top,bottom,.75))}
        faces[q]=colors
    end
    bevel(x,y,w,h,colors[1],colors[2],1,opacity)
    local fg,sub=colors[3],colors[4]
    if opacity and opacity<80 and q<.65 then return C.pearl,C.pearl end
    return fg,sub
end
-- Recessed navigation rails use the same material and edge lighting as keys.
function X.section_face(x,y,w,h)
    rect(x,y,w,h,C.deep)
    grad(x+1,y+1,w-2,h-2,mix(C.panel,C.deep,.52),mix(C.panel,C.chrome,.16),8)
end

-- Keep the selected tab brighter than a hovered neighbour.
function X.tab_face(id,x,y,w,h,active,hot)
    local a=tween(id,hot and 1 or 0)
    local sink=X.press_feedback(id)>.35 and 1 or 0
    local level=active and .78+.14*a or .04+.26*a
    local fg=X.key_face(x,y+sink,w,h-sink,level)
    return fg,sink
end

function X.nav_face(x,y,w,h,active,amount)
    if active or amount>.01 then
        local light=math.max(active and .22 or 0,amount*.32)
        bevel(x,y,w,h,mix(C.chrome,C.jade,light),mix(C.panel,C.jade,light*.68),1)
    else
        X.row_surface(x,y,w,h,mix(C.panel,C.chrome,.05),mix(C.panel,C.deep,.68),6)
        rect(x,y,w,1,mix(C.chrome,C.panel,.78))
    end
end

function X.choice_arrow(cx,cy,ink,open)
    local d=open and -1 or 1
    polygon(cx,cy,{-4,-d,-3,-d,0,2*d,3,-d,4,-d,0,3*d},ink)
end

function X.button_face(id,x,y,w,h,focus,opacity,minimum_highlight)
    local a=tween(id,focused(id,focus) and 1 or 0)
    local press=X.settings_search_edit and 0 or X.press_feedback(id)
    local sink=press>.35 and 1 or 0
    local fg,sub=X.key_face(x,y+sink,w,h,math.max(minimum_highlight or 0,a),opacity)
    return fg,sub,sink
end
function X.icon_button_label(icon_name,x,y,w,h,label,fg,compact,skip_bitmap)
    -- names() marks translated text. Plain labels bypass the usual marker removal.
    if label:byte(1)==1 then label=label:sub(2) end
    local size=math.min(16,h-5)
    local label_width=not skip_bitmap and not compact and X.text_width(label,10,EN) or 0
    local group_width=size+5+label_width
    local labeled=not compact and group_width<=w-8
    local cx=x+w/2
    local clip={x+3,y,x+w-3,y+h}
    if not skip_bitmap and (compact or labeled) then
        local ix=labeled and cx-group_width/2+size/2 or cx
        if X.ui_icon(icon_name,ix,y+h/2,size,fg=='000000',fg) then
            if labeled then X.label(ix+size/2+5,y+h/2,label,10,fg,4,EN,clip,false,true) end
            return
        end
    end
    if compact and icon_name=='trash' then
        -- A long queue can exhaust mpv's bitmap overlay slots.
        X.vector_glyph('trash',cx,y+h/2,size,fg)
        return
    end
    X.label(cx,y+h/2,label,10,fg,5,EN,clip,false,true)
end
function X.action_glyph(kind,x,y,size,color)
    if not X.ui_icon(kind,x,y,size+3,color=='000000',color) then
        X.vector_glyph(kind,x,y,size,color)
    end
end
-- Empty panes share the same vertical rhythm, including short floating panels.
-- The caller owns the surrounding frame and any keyboard-accessible actions.
function X.empty_pane(x,y,w,h,glyph,title,detail)
    if w<24 or h<14 then return end
    local cx=x+w/2
    local lines={}
    if detail and detail~='' and h>=64 then
        lines=X.wrap_readable(detail,w-28,12,EN,false)
    end
    local count=math.min(3,#lines)
    local text_h=24+(count>0 and 5+count*18 or 0)
    local size=math.min(50,math.floor((h-text_h-20)*.55))
    local with_icon=glyph and size>=24 and w>=112
    local top=y+math.floor((h-text_h-(with_icon and size+15 or 0))/2)
    if with_icon then
        local cy=top+size/2
        local gap=size/2+13
        local line=math.min(66,math.floor(w*.33-gap))
        if line>0 then
            rect(cx-gap-line,cy,line,1,C.line)
            rect(cx+gap,cy,line,1,C.line)
        end
        local pixels=math.min(size,86*W/math.max(1,X.osd_w or W))
        if not X.ui_icon(glyph,cx,cy,pixels,false,C.pearl) then
            icon(cx,cy,glyph,C.mute,C.deep,pixels)
        end
        top=top+size+15
    end
    local clip={x+8,y,x+w-8,y+h}
    X.label(cx,top+12,title,h<76 and 13 or 17,C.pearl,5,EN,clip,false,true)
    for i=1,count do
        X.label(cx,top+20+18*i,lines[i],12,C.mute,5,EN,clip,false,true)
    end
end

function X.draw_remove_button(x,y,w,hot)
    local fg=X.key_face(x,y,w,20,hot and .8 or .12)
    X.icon_button_label('trash',x,y,w,20,X.language_text('削除','Del'),fg,w<50)
end
function button(id,x,y,w,h,j,e,fn,focus,index,depth,opacity,minimum_highlight,icon_name)
    -- Retain the original ASS drawing verbatim. Icon registration, presses
    -- and focus interpolation must still run on every frame.
    local amount=math.max(minimum_highlight or 0,tween(id,focused(id,focus) and 1 or 0))
    local sink=not X.settings_search_edit and X.press_feedback(id)>.35 and 1 or 0
    local key
    -- Avoid evicting settled buttons with transient shades and positions.
    if not icon_name and surface_cache and not X.resize_until and shift==0 and type(anim[id])~='table' then
        local f,b=X.font_face(EN,false)
        local g,k=X.font_face(JP,false)
        key=table.concat({'button',j or '',e or '',x,y,w,h,shift,sink,amount,opacity or 100,
            prefs.language,prefs.text_scale,f,g,b and 1 or 0,k and 1 or 0,W,H,X.osd_w or 0,X.osd_h or 0,
            prefs.material,prefs.gradient_quality,prefs.bevel_strength,prefs.color_theme,C.deep,C.chrome,
            C.panel,C.edge,C.pearl,C.black,C.lcd},'\0')
    end
    if key and surface_cache[key] then add(surface_cache[key])
    else
        local first=key and #layers
        local fg,sub=X.key_face(x,y+sink,w,h,amount,opacity)
        button_labels(x,y,w,h,j,e,fg,sub,sink,opacity,icon_name)
        if key then surface_store(key,first) end
    end
    hit(id,x,y,w,h,fn,index)
end
function frame(w,h,j,e,short_title)
    local x,y=X.layout.center(w,h)
    X.frame_bounds={x=x,y=y,w=w,h=h}
    local flush=w==W and h==H
    if not flush then
        if not X.frame_idle and not X.full_app_presentation() then rect(0,0,W,H,C.black,'44',true) end
        rect(x-4,y-3,w+8,2,C.black,'68');rect(x-4,y+h+2,w+8,3,C.black,'68');rect(x-4,y-1,2,h+3,C.black,'68');rect(x+w+2,y-1,2,h+3,C.black,'68')
        rect(x-2,y-2,w+4,1,C.black,'24');rect(x-2,y+h+1,w+4,2,C.black,'24');rect(x-2,y-1,1,h+2,C.black,'24');rect(x+w+1,y-1,1,h+2,C.black,'24')
        rect(x-1,y-1,w+2,1,C.edge);rect(x-1,y+h,w+2,1,C.edge);rect(x-1,y,1,h,C.edge);rect(x+w,y,1,h,C.edge)
    end
    rect(x,y,w,h,C.panel)
    grad(x,y,w,44,C.chrome,C.deep)
    X.optical_sheen(x,y,w,44,.95)
    rect(x,y,w,1,mix(C.edge,C.pearl,X.layout.finish().header))
    rect(x,y+43,w,1,C.black,'50')
    rect(x,y+44,w,1,C.line)
    rect(x+1,y+h-1,w-2,1,mix(C.line,C.black,.45))
    txt(x+15,y+4,'K A I R O',22,C.pearl,7,THIN,nil,false,false,C.pearl,true,.32,C.black)
    txt(x+17,y+29,prefs.language=='Japanese only' and 'メディアプレーヤー' or (prefs.language=='Português' and 'R E P R O D U T O R   D E   M Í D I A' or 'M E D I A   P L A Y E R'),8,C.mute,7,EN,nil,false,false,nil,true,nil,C.black)
    local a,b,f,g=names(j,e)
    local title_left=x+(prefs.ui_clock=='yes' and math.max(180,w/2+72) or 180)
    local title_clip={title_left,y+2,x+w-12,y+43}
    local draw_title=short_title and title_clip[3]-title_left>=170 and txt or X.label
    local progress=X.title_motion or 1
    local right=x+w-15-math.floor(12*(1-progress)+.5)
    local ink=progress<1 and mix(C.mute,C.pearl,progress) or C.pearl
    draw_title(right,y+(b and 6 or 12),a,16,ink,9,f,title_clip,false,false,nil,true,nil,C.black)
    if b then draw_title(right,y+28,b,9,C.mute,9,g,title_clip,false,false,nil,true,nil,C.black) end
    if X.header_clock then X.header_clock(x,y,w) end
    return x,y
end
function soft(x,y,w,items,opacity)
    X.role_soft(x,y,w,items,36,opacity)
end
function X.role_soft(x,y,w,items,height,opacity,emphasize_primary)
    if X.retain_controls and not X.plane_split and (mode=='home' or mode=='settings') then
        X.plane_split=#layers
    end
    local gap=6
    for i,v in ipairs(items) do
        local left,width=X.layout.cell(x,w,#items,gap,i-1)
        button('soft'..i,left,y,width,height or 36,v[1],v[2],v[3],v[4],nil,1,opacity,
            emphasize_primary and v[5]=='primary' and .25 or nil,v.icon)
    end
end
