function names(j,e)
    if prefs.language=='Português' then return '\1'..X.pt_text(e),nil,EN,EN end
    if prefs.language=='English only' or j==e then return '\1'..e,nil,EN,JP end
    if prefs.language=='Japanese only' then return '\1'..j,nil,JP,EN end
    if prefs.language=='EN / JP' then return '\1'..e,'\1'..j,EN,JP end
    return '\1'..j,'\1'..e,JP,EN
end
-- Split a bounded area by rendered line heights, including text scale.
local function line_heights(size,face,small,other,room)
    local first,second=X.text_height(size,face),X.text_height(small,other)
    local gap=math.min(2,math.max(0,room-16))
    if first+second+gap>room then
        local budget=math.max(14,room-gap)
        local part=clamp(math.floor(budget*first/(first+second)+.5),7,budget-7)
        size=X.fit_height(size,face,part)
        first=X.text_height(size,face)
        small=X.fit_height(small,other,budget-first)
        second=X.text_height(small,other)
    end
    return size,small,first,second,gap
end
function pair(x,y,j,e,size,c,sub,align,clip)
    local a,b,f,g=names(j,e)
    local small,first,second,gap
    if b then
        local room=clip and clip[4]-y or math.huge
        size,small,first,second,gap=line_heights(size,f,math.max(9,math.floor(size*.66)),g,room)
    end
    X.label(x,y,a,size,c,align,f,clip)
    if b then X.label(x,y+first+gap,b,small,sub or c,align,g,clip) end
end
function X.row_text(x,y,v,fg,muted,right,bottom,plain)
    local j=not plain and (v.j or X.translations[v.title])
    local dual=j and (prefs.language=='EN / JP' or prefs.language=='JP / EN')
    local title=j and prefs.language=='Japanese only' and j or v.title
    local face=plain and 'KAIRO_MEDIA_EN' or EN
    local detail=v.sub and v.sub~=''
    local h=bottom-y
    if not detail then
        if dual then
            local start=y+math.max(0,math.floor((h-X.pair_height(13,true))/2))
            pair(x,start,j,v.title,13,fg,muted,7,{x,y,right,bottom})
        else
            X.label(x,y+h/2,title,14,fg,4,face,{x,y,right,bottom},false,plain)
        end
        return
    end
    local sub_size=dual and 9 or 11
    local main_h=dual and X.pair_height(13,true) or X.text_height(14,face)
    local sub_h=X.text_height(sub_size,EN)
    local gap=dual and 2 or 3
    local block=math.min(h-4,main_h+gap+sub_h)
    local top_y=y+math.max(2,math.floor((h-block)/2))
    local split=math.min(bottom-sub_h-2,top_y+main_h+math.floor(gap/2))
    if dual then
        pair(x,top_y,j,v.title,13,fg,muted,7,{x,y,right,split})
    else
        X.label(x,(top_y+split)/2,title,14,fg,4,face,{x,y,right,split},false,plain)
    end
    local sub_bot=math.min(bottom-2,split+sub_h+gap)
    X.label(x,(split+sub_bot)/2,v.sub,sub_size,muted,4,EN,{x,split,right,bottom-2},false,plain)
end
local linear={}
for i=0,255 do
    local v=i/255
    linear[i]=v<=.04045 and v/12.92 or ((v+.055)/1.055)^2.4
end
local function luminance_of(background)
    local color=rgb(background)
    local luminance=.2126*linear[tonumber(color:sub(5,6),16)]
        +.7152*linear[tonumber(color:sub(3,4),16)]+.0722*linear[tonumber(color:sub(1,2),16)]
    return luminance
end
function X.readable_ink(preferred,background)
    local ink,bg=luminance_of(preferred),luminance_of(background)
    if math.max(ink,bg)+.05>=4.5*(math.min(ink,bg)+.05) then return preferred end
    return bg>.179 and '000000' or 'FFFFFF'
end
local legible_cache,legible_theme,legible_count={},nil,0
function X.clear_legible_cache()
    legible_cache,legible_theme,legible_count={},nil,0
end
function X.legible(background)
    local theme=prefs.color_theme or 'Obsidian'
    if theme~=legible_theme then legible_cache,legible_theme,legible_count={},theme,0 end
    local hit=legible_cache[background]
    if hit then return hit end
    local luminance=luminance_of(background)
    local ink=luminance>.179 and '000000' or 'FFFFFF'
    if legible_count>=1024 then legible_cache,legible_count={},0 end
    legible_cache[background]=ink;legible_count=legible_count+1
    return ink
end
-- A fixed red core with a contrasting bezel. Only the halo changes on
-- existing status refreshes, so the live signal never blinks out.
local dots={
    [4]='m 4 0 b 6 0 8 2 8 4 8 6 6 8 4 8 2 8 0 6 0 4 0 2 2 0 4 0',
    [5]='m 5 0 b 8 0 10 2 10 5 10 8 8 10 5 10 2 10 0 8 0 5 0 2 2 0 5 0',
    [6]='m 6 0 b 9 0 12 3 12 6 12 9 9 12 6 12 3 12 0 9 0 6 0 3 3 0 6 0',
    [3]='m 3 0 b 5 0 6 1 6 3 6 5 5 6 3 6 1 6 0 5 0 3 0 1 1 0 3 0',
    [2]='m 2 0 b 3 0 4 0 4 1 4 2 3 2 2 2 1 2 0 2 0 1 0 0 1 0 2 0'
}
local function dot(x,y,r,color,alpha)
    add(string.format('{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c&H%s&\\1a&H%s&\\p1}%s{\\p0}',
        x-r,y-r,rgb(color),alpha or '00',dots[r]))
end
function X.status_dot(cx,cy,background,live,idle_color,now)
    local dark=X.legible(background)=='FFFFFF'
    local core=live and (dark and '!FF3941' or '!D51C2A') or idle_color
    local x,y=math.floor(cx+.5),math.floor(cy+.5)
    if live then
        local pulse=prefs.motion~=0 and math.floor(now or mp.get_time())%2==0
        dot(x,y,6,core,pulse and 'A8' or 'D8')
    end
    dot(x,y,5,dark and '0B0E12' or 'FFFFFF')
    if live then
        dot(x,y,4,dark and '!C51C26' or '!950C1A')
        dot(x,y-1,3,core)
        dot(x,y,2,'!FFB1AA','56')
    else
        dot(x,y,4,core)
    end
end
local function button_labels(x,y,w,h,j,e,fg,subfg,press_sink,opacity,icon_name)
    local pad_x=math.min(12,math.max(6,math.floor(w*.08)))
    local clip={x+pad_x,y+2,x+w-pad_x,y+h-2}
    local p,q,f,g=names(j,e)
    local dark_etch=(not opacity or opacity>=75) and fg~='000000' and C.black or nil
    local outline=opacity and opacity<60 and fg~='000000' and C.black or nil
    local psize=q and math.min(13,math.max(10,math.floor(h*.35))) or math.min(14,math.max(11,math.floor(h*.39)))
    local text_x=x+w/2
    local qsize=math.min(11,math.max(9,math.floor(h*.27)))
    local py=y+press_sink+h/2
    local qy
    clip[2],clip[4]=y+press_sink+1,y+press_sink+h-1
    if q and h<25 then
        -- A single bilingual line leaves more space for each script on short keys.
        local both=p..'  '..q:sub(2)
        if X.text_width(both,psize,f)<=w-2*pad_x then p,q=both,nil end
    end
    if q then
        local first,second,gap
        psize,qsize,first,second,gap=line_heights(psize,f,qsize,g,h-2)
        qy=py+(first+gap)/2
        py=py-(second+gap)/2
    end
    if icon_name then
        local width=math.max(X.text_width(p,psize,f),q and X.text_width(q,qsize,g) or 0)
        local size=math.min(17,h-8)
        local group_width=size+6+width
        local icon_y=y+h/2+press_sink
        local room_caption_dy=0
        if (mode=='watch-together' or mode=='jams') and not q and not X.portrait_layout
            and ((icon_name=='music' and e=='Switch to Jam')
                or (icon_name=='chapter' and e=='Watch Together')
                or (icon_name=='history' and e=='Connection details')
                or (icon_name=='copy' and e=='Copy invite'))
            and (X.osd_w or W)>=W*1.2 and prefs.language=='English only'
            and (prefs.font_ui or 'Zen Kaku Gothic New')=='Zen Kaku Gothic New'
            and (prefs.font_weight or 'Original')=='Original'
            and (prefs.icon_style or 'Universal')=='Universal'
            and (prefs.icon_color or 'Original')=='Original' and (prefs.material or 'Metallic')=='Metallic'
            and (tonumber(prefs.text_scale) or 100)==100 and (tonumber(prefs.ui_scale) or 100)==100 then
            local room=X.jam_room and X.jam_room()
            if room and room.role=='host' and (room.watch==true)==(mode=='watch-together') then
                local scale=(X.osd_w or W)/W
                -- The clapper's dark upper half adds more silhouette than visible ink.
                if icon_name=='chapter' then
                    if scale>=1.35 and scale<1.85 then
                        icon_y=icon_y+.375
                        room_caption_dy=.5
                    end
                else
                    icon_y=icon_y+.625
                    room_caption_dy=icon_name=='copy' and scale<2.35 and 1.25 or 1
                end
            end
        end
        local library_dy=icon_name=='refresh' and e=='Reload page' and .625
            or icon_name=='filter' and e=='Filter' and 1 or 0
        if library_dy~=0 and mode=='library'
            and prefs.language=='English only'
            and (prefs.font_ui or 'Zen Kaku Gothic New')=='Zen Kaku Gothic New'
            and (prefs.font_weight or 'Original')=='Original'
            and (prefs.icon_color or 'Original')=='Original'
            and (tonumber(prefs.text_scale) or 100)==100 and (tonumber(prefs.ui_scale) or 100)==100 then
            icon_y=icon_y+library_dy
        end
        local online_caption_dy=0
        if mode=='online-media' and not q and not X.portrait_layout
            and (X.osd_w or W)>=W*1.2 and (tonumber(prefs.ui_scale) or 100)==100
            and (icon_name=='soulseek' and e=='Soulseek'
                or (prefs.language=='English only' or prefs.language=='Português')
                    and (icon_name=='server' and e=='Media servers' or icon_name=='jams' and e=='Jams'))
            and (prefs.font_ui or 'Zen Kaku Gothic New')=='Zen Kaku Gothic New'
            and (prefs.font_weight or 'Original')=='Original'
            and (prefs.icon_style or 'Universal')=='Universal'
            and (prefs.icon_color or 'Original')=='Original' then
            local scale=tonumber(prefs.text_scale) or 100
            icon_y=icon_y+.625
            online_caption_dy=scale>=120 and 1.5 or scale>=100 and .875 or .625
        end
        local collection_caption_dy=0
        if not q and not X.portrait_layout and (X.osd_w or W)>=W*1.2
            and (mode=='playlist' and icon_name=='link' and e=='Add URL'
                or mode=='favorites' and icon_name=='playlist' and e=='Create liked playlist')
            and (prefs.language=='English only' or prefs.language=='Português')
            and (prefs.font_ui or 'Zen Kaku Gothic New')=='Zen Kaku Gothic New'
            and (prefs.font_weight or 'Original')=='Original'
            and (prefs.icon_style or 'Universal')=='Universal'
            and (prefs.icon_color or 'Original')=='Original'
            and (tonumber(prefs.ui_scale) or 100)==100 then
            local scale=tonumber(prefs.text_scale) or 100
            if mode=='playlist' then
                collection_caption_dy=scale>=120 and 1.125 or .625
            else
                icon_y=icon_y+.625
                collection_caption_dy=scale>=120 and 1.5 or scale>=100 and .875 or .625
            end
        end
        if group_width<=w-2*pad_x and X.ui_icon(icon_name,text_x-group_width/2+size/2,
            icon_y,size,fg=='000000',fg) then
            text_x=text_x+(size+6)/2
            py=py-online_caption_dy-collection_caption_dy-room_caption_dy
        end
    end
    X.label(text_x,py,p,psize,fg,5,f,clip,false,false,outline,true,nil,dark_etch)
    if q then
        local sub_outline=opacity and opacity<60 and subfg~='000000' and C.black or nil
        X.label(text_x,qy,q,qsize,subfg,5,g,clip,false,false,sub_outline,true,nil,subfg~='000000' and dark_etch or nil)
    end
end
-- Keep label order, sizing and press travel consistent on custom faces.
function X.key_caption(x,y,w,h,j,e,fg,sink)
    button_labels(x,y,w,h,j,e,fg,fg,sink or 0)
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
        local light,base=X.layout.surface(top,bottom)
        colors={top,bottom,X.legible(mix(light,base,X.layout.surface_position(.5,h))),X.legible(mix(light,base,X.layout.surface_position(.75,h)))}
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
        local light=active and (.36+amount*.08) or amount*.24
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

function X.button_face(id,x,y,w,h,focus,opacity,minimum_highlight,profile,highlight_scale,amount)
    if profile then
        local fg,sink=X.action_key_face(id,x,y,w,h,focus,false,profile,amount)
        return fg,fg,sink
    end
    local a=amount~=nil and amount or tween(id,focused(id,focus) and 1 or 0)
    local press=X.settings_search_edit and 0 or X.press_feedback(id)
    local sink=press>.35 and 1 or 0
    local fg,sub=X.key_face(x,y+sink,w,h-sink,math.max(minimum_highlight or 0,a*(highlight_scale or 1)),opacity)
    return fg,sub,sink
end
function X.selector_face(id,x,y,w,h,selected,hot,corner_shade)
    local a=tween(id,hot and 1 or 0)
    local sink=X.press_feedback(id)>.35 and 1 or 0
    local top=mix(selected and mix(C.chrome,C.jade,.40) or C.panel,C.lcd,a*.38)
    local bottom=mix(selected and mix(C.panel,C.jade,.32) or C.deep,C.chrome,a*.46)
    bevel(x,y+sink,w,h-sink,top,bottom,selected and sink==0 and 'satin' or 'inset',nil,corner_shade)
    local light,base=X.layout.surface(top,bottom)
    return X.legible(mix(light,base,X.layout.surface_position(.5,h))),sink
end
function X.micro_key_face(id,x,y,w,h,focus,profile,selected)
    local a=tween(id,focused(id,focus) and 1 or 0)
    local press=X.settings_search_edit and 0 or X.press_feedback(id)
    local sink=press>.35 and 1 or 0
    local top=mix(mix(C.panel,C.chrome,.46),C.lcd,a*.75)
    local bottom=mix(mix(C.panel,C.chrome,.25),mix(C.chrome,C.lcd,.56),a*.75)
    if selected then
        top=mix(C.jade,C.lcd,.35+.4*a)
        bottom=mix(C.chrome,C.jade,.55+.25*a)
    end
    bevel(x,y+sink,w,h-sink,top,bottom,sink>0 and 'compact_inset' or profile or 'compact')
    local light,base=X.layout.surface(top,bottom)
    return X.legible(mix(light,base,X.layout.surface_position(.5,h))),sink
end
function X.action_key_face(id,x,y,w,h,focus,primary,profile,amount)
    local a=amount~=nil and amount or tween(id,focused(id,focus) and 1 or 0)
    local press=X.settings_search_edit and 0 or X.press_feedback(id)
    local sink=press>.35 and 1 or 0
    local base_top=primary and mix(C.chrome,C.jade,.29) or mix(C.chrome,C.pearl,.08)
    local base_bot=primary and mix(mix(C.chrome,C.jade,.28),C.panel,.22) or mix(C.panel,C.chrome,.56)
    local shared=profile=='home_satin'
    if shared then
        profile='satin'
        if primary then
            base_bot=mix(base_bot,base_top,.72)
        else
            base_top=mix(C.panel,C.chrome,.58)
            base_bot=mix(C.deep,C.panel,.64)
        end
    end
    local highlight=a*(shared and .78 or .85)
    local top=mix(base_top,C.lcd,highlight)
    local bottom=mix(base_bot,mix(C.chrome,C.lcd,.68),highlight)
    local shade=.135
    if shared and primary then
        -- Keep the selected face distinct without letting the upper reflection wash out the caption.
        local bright=X.legible(mix(base_bot,C.deep,.18))=='000000'
        shade=bright and .135 or (X.layout.finish().reflection and .42 or .34)
    end
    shade=shade*(1-a)
    top,bottom=mix(top,C.deep,shade),mix(bottom,C.deep,shade)
    bevel(x,y+sink,w,h-sink,top,bottom,sink>0 and 'inset' or profile or (primary and 'raised' or 'satin'))
    if shared and sink==0 then top=X.layout.raised_light(top,clamp(tonumber(prefs.bevel_strength) or 50,0,100)/50) end
    local light,base=X.layout.surface(top,bottom)
    local mid=mix(light,base,X.layout.surface_position(.5,h))
    return X.legible(mid),sink,mid
end
function X.icon_button_label(icon_name,x,y,w,h,label,fg,compact,skip_bitmap,icon_dy)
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
        if X.ui_icon(icon_name,ix,y+h/2+(icon_dy or 0),size,fg=='000000',fg) then
            if labeled then X.label(ix+size/2+5,y+h/2,label,10,fg,4,EN,clip,false,true) end
            return
        end
    end
    if compact and (icon_name=='trash' or icon_name=='search') then
        -- A long queue can exhaust mpv's bitmap overlay slots.
        X.vector_glyph(icon_name,cx,y+h/2,size,fg)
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
    local pitch=math.max(18,X.text_height(12,EN)+2)
    local count=math.min(3,#lines,math.max(0,math.floor((h-29)/pitch)))
    local text_h=24+(count>0 and 5+count*pitch or 0)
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
        X.label(cx,top+29+pitch*(i-.5),lines[i],12,mix(C.mute,C.pearl,.3),5,EN,clip,false,true)
    end
end

-- Inline actions share the row surface. Keep their own hit and press feedback.
function X.row_glyph(id,kind,x,y,ink,hot,vector)
    local draw=vector and X.vector_glyph or X.action_glyph
    draw(kind,x,y+X.press_feedback(id),hot and 14 or 12,ink)
end
function button(id,x,y,w,h,j,e,fn,focus,index,depth,opacity,minimum_highlight,icon_name,profile)
    -- Retain the original ASS drawing verbatim. Icon registration, presses
    -- and focus interpolation must still run on every frame.
    local raw=tween(id,focused(id,focus) and 1 or 0)
    local amount=math.max(minimum_highlight or 0,raw)
    local sink=not X.settings_search_edit and X.press_feedback(id)>.35 and 1 or 0
    local key
    -- Avoid evicting settled buttons with transient shades and positions.
    if not icon_name and surface_cache and not X.resize_until and shift==0 and type(anim[id])~='table' then
        local f,b=X.font_face(EN,false)
        local g,k=X.font_face(JP,false)
        key=table.concat({'button',profile or '',j or '',e or '',x,y,w,h,shift,sink,amount,opacity or 100,
            prefs.language,prefs.text_scale,f,g,b and 1 or 0,k and 1 or 0,W,H,X.osd_w or 0,X.osd_h or 0,
            prefs.material,prefs.gradient_quality,prefs.bevel_strength,prefs.color_theme,C.deep,C.chrome,
            C.panel,C.edge,C.pearl,C.black,C.lcd},'\0')
    end
    if key and surface_cache[key] then add(surface_cache[key])
    else
        local first=key and #layers
        local fg,sub
        if profile then fg,sub,sink=X.button_face(id,x,y,w,h,focus,opacity,minimum_highlight,profile,nil,raw)
        else fg,sub=X.key_face(x,y+sink,w,h-sink,amount,opacity) end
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
        local h=height or 36
        if v.disabled then
            X.key_face(left,y,width,h,0,opacity)
            button_labels(left,y,width,h,v[1],v[2],C.mute,C.mute,0,opacity,v.icon)
        else
            button('soft'..i,left,y,width,h,v[1],v[2],v[3],v[4],nil,1,opacity,
                emphasize_primary and v[5]=='primary' and .25 or nil,v.icon,v.profile)
        end
    end
end
