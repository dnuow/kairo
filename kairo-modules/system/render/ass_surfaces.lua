local function escape(s) return tostring(s or ''):gsub('\\','／'):gsub('{','｛'):gsub('}','｝'):gsub('[\r\n]',' ') end
function add(s) layers[#layers+1]=s end
function rect(x,y,w,h,c,a,static)
    if w<=0 or h<=0 then return end
    y=y+(static and 0 or shift)
    local x1=math.floor(x+0.5)
    local y1=math.floor(y+0.5)
    local x2=math.floor(x+w+0.5)
    local y2=math.floor(y+h+0.5)
    if x2<=x1 or y2<=y1 then return end
    add(string.format(
        '{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c&H%s&\\1a&H%s&\\p1}m 0 0 l %d 0 %d %d 0 %d{\\p0}',
        x1,y1,rgb(c),a or '00',x2-x1,x2-x1,y2-y1,y2-y1
    ))
end
surface_cache,surface_order,surface_next={}, {},1
local surface_count,surface_bytes=0,0
local surface_limit=1024*1024
local surface_slots=512
local function surface_evict(slot)
    local key=surface_order[slot];if not key then return end
    local data=surface_cache[key];if data then surface_bytes=surface_bytes-#data;surface_count=surface_count-1 end
    surface_cache[key]=nil;surface_order[slot]=nil
end
function surface_store(key,first)
    local last=#layers
    local payload=last>first and table.concat(layers,'\n',first+1,last) or ''
    for i=last,first+1,-1 do layers[i]=nil end
    if payload~='' then add(payload) end
    if #payload>surface_limit then return end
    surface_evict(surface_next)
    surface_order[surface_next]=key;surface_cache[key]=payload
    surface_count=surface_count+1;surface_bytes=surface_bytes+#payload
    surface_next=surface_next%surface_slots+1
    for _=1,surface_slots do if surface_bytes<=surface_limit then break end;surface_evict(surface_next);surface_next=surface_next%surface_slots+1 end
end
local positioned_templates={}
local positioned_bytes=0
-- A full queue can exceed 230 KiB of positioned bevels in a single frame.
-- Keep the active frame warm and still release everything on deep trim.
local positioned_budget=1024*1024
function X.surface_emit(template,px,py)
    if not template or template=='' then return end
    if px==0 and py==0 then add(template);return end
    local pos_key=px*65536+py
    local variants=positioned_templates[template]
    local payload=variants and variants[pos_key]
    if not payload then
        -- Card borders, shadows and fade strips each have their own local
        -- position. Translate every layer, including negative rim offsets.
        payload=template:gsub('\\pos%((%-?%d+),(%-?%d+)%)',function(x,y)
            return '\\pos('..(px+tonumber(x))..','..(py+tonumber(y))..')'
        end)
        if not X.resize_until then
            local size=#payload+64+(variants and 0 or #template)
            if size<=positioned_budget then
                if positioned_bytes+size>positioned_budget then
                    positioned_templates={}
                    positioned_bytes=0
                    variants=nil
                    size=#payload+64+#template
                end
                if size<=positioned_budget then
                    if not variants then variants={};positioned_templates[template]=variants end
                    variants[pos_key]=payload
                    positioned_bytes=positioned_bytes+size
                end
            end
        end
    end
    add(payload)
end
function X.surface_store_template(key,first,px,py)
    local last=#layers
    local template=last>first and table.concat(layers,'\n',first+1,last) or ''
    for i=last,first+1,-1 do layers[i]=nil end
    if template~='' then X.surface_emit(template,px,py) end
    if not key or X.resize_until or #template>surface_limit then return end
    surface_evict(surface_next)
    surface_order[surface_next]=key;surface_cache[key]=template
    surface_count=surface_count+1;surface_bytes=surface_bytes+#template
    surface_next=surface_next%surface_slots+1
    for _=1,surface_slots do if surface_bytes<=surface_limit then break end;surface_evict(surface_next);surface_next=surface_next%surface_slots+1 end
end
function X.clear_surface_cache()
    positioned_templates={};positioned_bytes=0
    surface_cache={};surface_order={};surface_next=1;surface_count=0;surface_bytes=0
end
function X.surface_cache_stats()
    return surface_count,surface_bytes
end

local function shade(a,b,t,h)
    return mix(a,b,X.layout.surface_position(t,h))
end
local function grad_render_local(w,h,a,b,steps,opacity)
    local iw,ih=math.floor(w+.5),math.floor(h+.5)
    if iw<=0 or ih<=0 then return end
    if a==b then
        add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H%s&\\p1}m 0 0 l %d 0 %d %d 0 %d{\\p0}',rgb(a),opacity and X.alpha(opacity) or '00',iw,iw,ih,ih))
        return
    end
    local delta=0
    for i=1,5,2 do
        delta=math.max(delta,math.abs(tonumber(a:sub(i,i+1),16)-tonumber(b:sub(i,i+1),16)))
    end
    local quality=prefs.gradient_quality
    local cap,step=32,2
    if quality=='Fast' then cap,step=14,4 elseif quality=='Smooth' then cap,step=72,1 end
    local alpha=opacity and string.format('%02X',math.floor((100-clamp(tonumber(opacity) or 100,0,100))*2.55+.5)) or nil
    if alpha and alpha~='00' then
        local A=(255-tonumber(alpha,16))/255;if A<=0 then return end
        local n=math.min(steps or 16,math.max(2,math.ceil(delta/3)),math.max(2,ih))
        for i=0,n-1 do
            local y1=math.floor(ih*i/n+.5)
            local y2=math.floor(ih*(i+1)/n+.5)
            if y2>y1 then
                add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H%s&\\p1}m 0 %d l %d %d %d %d 0 %d{\\p0}',
                    rgb(shade(a,b,i/(n-1),ih)),alpha,y1,iw,y1,iw,y2,y2))
            end
        end
        return
    end
    local n=math.min(steps or cap,math.max(2,math.ceil(delta/step)),math.max(2,ih),delta+1)
    local previous,start=nil,0
    local function band(last,color)
        local y1=math.floor(ih*start/n+.5)
        local y2=math.min(ih,math.floor(ih*last/n+.5)+(last<n and 1 or 0))
        if y2>y1 then
            add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H00&\\p1}m 0 %d l %d %d %d %d 0 %d{\\p0}',color,y1,iw,y1,iw,y2,y2))
        end
    end
    for i=0,n-1 do
        local color=rgb(shade(a,b,i/(n-1),ih))
        if previous and color~=previous then band(i,previous);start=i end
        previous=color
    end
    if previous then band(n,previous) end
end
X.grad_render_local=grad_render_local
local function grad_translucent_abs(px,py,iw,ih,a,b,steps,qop)
    local alpha=string.format('%02X',math.floor((100-clamp(qop,0,100))*2.55+.5))
    if alpha=='FF' then return end
    local sx=(X.osd_w or W)/W;local sy=(X.osd_h or H)/H
    local left,right=math.floor(px*sx+.5),math.floor((px+iw)*sx+.5)
    local top,bottom=math.floor(py*sy+.5),math.floor((py+ih)*sy+.5)
    local height=bottom-top
    if height<=0 or right<=left then return end
    local x1,x2=math.floor(left*64/sx+.5),math.floor(right*64/sx+.5)
    local delta=0
    for i=1,5,2 do delta=math.max(delta,math.abs(tonumber(a:sub(i,i+1),16)-tonumber(b:sub(i,i+1),16))) end
    local n=a==b and 1 or math.min(steps or 16,math.max(2,math.ceil(delta/3)),height)
    local start,last_color=top,nil
    local function band(r1,r2,color)
        if r2<=r1 then return end
        local y1,y2=math.floor(r1*64/sy+.5),math.floor(r2*64/sy+.5)
        add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\p7\\1c&H%s&\\1a&H%s&}m %d %d l %d %d %d %d %d %d{\\p0}',color,alpha,x1,y1,x2,y1,x2,y2,x1,y2))
    end
    for i=0,n-1 do
        local edge=top+math.floor(height*i/n+.5)
        local color=rgb(n==1 and a or shade(a,b,i/(n-1),ih))
        if last_color and color~=last_color then band(start,edge,last_color);start=edge end
        last_color=color
    end
    band(start,bottom,last_color)
end
function grad(x,y,w,h,a,b,steps,opacity,continuous)
    -- Keep meter fills, hairlines and solid colors literal.
    if h>=12 and a~=b then a,b=X.layout.surface(a,b) end
    X.finished_gradient(x,y,w,h,a,b,steps,opacity,continuous)
end
function X.finished_gradient(x,y,w,h,a,b,steps,opacity,continuous)
    local px,py=math.floor(x+.5),math.floor(y+shift+.5)
    local iw,ih=math.floor(x+w+.5)-px,math.floor(y+shift+h+.5)-py
    if iw<=0 or ih<=0 then return end
    local qop=opacity and opacity<100 and (continuous and opacity or math.floor(opacity/12.5+.5)*12) or nil
    if qop then grad_translucent_abs(px,py,iw,ih,a,b,steps,qop);return end
    local key=not X.resize_until and ('g3:'..tostring(prefs.material)..':'..iw..':'..ih..':'..a..':'..b..':'..tostring(steps)..':'..tostring(qop)..':'..prefs.gradient_quality..':'..prefs.color_theme) or nil
    local template=key and surface_cache[key] or nil
    if template~=nil then X.surface_emit(template,px,py);return end
    local first=#layers
    grad_render_local(iw,ih,a,b,steps,qop)
    X.surface_store_template(key,first,px,py)
end
function X.shadow(x,y,w,h,strength)
    local s=clamp(tonumber(strength) or 1,0,2)
    if s<=0 or w<=2 or h<=2 then return end
    local a1=string.format('%02X',math.floor(clamp(255-96*s,0,255)+.5))
    local a2=string.format('%02X',math.floor(clamp(255-44*s,0,255)+.5))
    rect(x+1,y+h,w-2,1,C.black,a1)
    if h>=18 then rect(x+2,y+h+1,w-4,1,C.black,a2) end
end
-- Finish exposed ends inside the surface so adjacent rows share their layout.
-- Free-standing dividers fade into the panel. Frames and meters keep their edges.
function X.divider(x,y,w)
    local unit=math.min(5,math.floor(w/16))
    if unit<1 then return end
    rect(x+4*unit,y,w-8*unit,1,C.line,'54')
    for i,alpha in ipairs({'F4','D8','A8','78'}) do
        rect(x+(i-1)*unit,y,unit,1,C.line,alpha)
        rect(x+w-i*unit,y,unit,1,C.line,alpha)
    end
end
function X.row_edges(x,y,w,h,amount)
    if w<36 or h<12 then return end
    local s=(amount or 1)*X.bevel_shadow_strength()
    s=s*X.layout.finish().edge
    if s<=.01 then return end
    local hi=string.format('%02X',255-math.floor(27*s+.5))
    local lo=string.format('%02X',255-math.floor(72*s+.5))
    rect(x,y,w-1,1,C.pearl,hi)
    rect(x,y+1,1,h-2,C.pearl,hi)
    rect(x+w-1,y,1,h,C.black,lo)
    rect(x,y+h-1,w-1,1,C.black,lo)
end
function X.row_surface(x,y,w,h,top,bottom,steps)
    grad(x,y,w,h,top,bottom,steps)
    X.row_edges(x,y,w,h)
end

-- Fade the light into the material, preserving the existing base gradient.
function X.panel_light(x,y,w,h)
    local px,py=math.floor(x+.5),math.floor(y+shift+.5)
    local iw,ih=math.floor(x+w+.5)-px,math.floor(y+shift+h+.5)-py
    if iw<=0 or ih<=0 then return end
    local strength=X.layout.finish().edge
    local tint=mix(C.jade,C.pearl,.28)
    local key=not X.resize_until and ('pl:'..iw..':'..ih..':'..tint..':'..tostring(strength)) or nil
    local template=key and surface_cache[key] or nil
    if template~=nil then X.surface_emit(template,px,py);return end
    local first=#layers
    local saved_shift=shift;shift=0
    for i=0,ih-1 do
        local alpha=255-math.floor(68*strength*(1-i/ih)^2+.5)
        if alpha>=255 then break end
        rect(0,i,iw,1,tint,string.format('%02X',alpha))
    end
    shift=saved_shift
    X.surface_store_template(key,first,px,py)
end
function X.optical_sheen(x,y,w,h,strength)
    local s=clamp(tonumber(strength) or 1,0,2)
    if s<=0 or w<=4 or h<=10 or not X.layout.finish().sheen then return end
    local top_h=math.max(2,math.floor(h*.44))
    local a1=string.format('%02X',math.floor(clamp(255-24*s,0,254)+.5))
    local a2=string.format('%02X',math.floor(clamp(255-10*s,0,254)+.5))
    local split=math.max(1,math.floor(top_h*.45))
    rect(x+1,y+1,w-2,split,C.pearl,a1)
    if top_h>split then rect(x+1,y+1+split,w-2,top_h-split,C.pearl,a2) end
end
function X.hover_coat(x,y,w,h,hi_top,hi_bot,a,accent,background,flush_right)
    if a<=.01 or w<=2 or h<=2 then return end
    local q=math.floor(clamp(a,0,1)*100+.5)
    if q<=0 then return end
    if q>=100 then grad(x,y,w,h,hi_top,hi_bot)
    else grad(x,y,w,h,hi_top,hi_bot,14,q,true) end
    if background then
        -- Nested washes avoid seams between anti-aliased edges at fractional scales.
        local fade=math.min(14,math.floor(w/4))
        local previous=1
        for i=fade,1,-1 do
            local t=i/(fade+1)
            local weight=t*t*(3-2*t)
            local alpha=string.format('%02X',math.floor(255*weight/previous+.5))
            rect(x,y,i,h,background,alpha)
            if not flush_right then rect(x+w-i,y,i,h,background,alpha) end
            previous=weight
        end
    else X.row_edges(x,y,w,h,q/100) end
end
-- Text is drawn in canvas units. Fade out the small-window adjustment
-- as the output already magnifies the canvas. Keep measurement identical.
function X.readability()
    if not X.osd_w or not W or W<=0 then return 0 end
    return clamp(2-X.osd_w/W,0,1)
end
local function font_size(size,scale,face)
    -- Keep fixed-cell clocks independent of proportional text fitting.
    if face~='KAIRO_TIMER' then
        local gain=math.max(0,math.min(4,(21-size)*.44,(size-7)*2.5))
        size=size+gain*X.readability()
    end
    return math.max(7,math.floor(size*scale/100+.5))
end
function X.text_height(size,face)
    if face==THIN then return size end
    return font_size(size,clamp(tonumber(prefs.text_scale) or 100,80,120),face)
end
function X.pair_height(size,dual)
    return X.text_height(size,EN)+(dual and X.text_height(math.max(9,math.floor(size*.66)),JP)+2 or 0)
end
function X.fit_height(size,face,available)
    while size>7 and X.text_height(size,face)>available do size=size-1 end
    return size
end
function txt(x,y,s,size,c,align,face,clip,bold,plain,outline,no_wrap,outline_width,etch)
    if s==nil or s=='' then return end
    if not plain then s=X.ui_text(s) end
    size=X.text_height(size,face)
    face,bold=X.font_face(face,bold)
    local cl=no_wrap and '\\q2' or ''; if clip then cl=cl..string.format('\\clip(%d,%d,%d,%d)',math.floor(clip[1]),math.floor(clip[2]+shift),math.floor(clip[3]),math.floor(clip[4]+shift)) end
    if outline then cl=cl..'\\bord'..tostring(outline_width or .45)..'\\3c&H'..rgb(outline)..'&' end
    local sh='\\shad0'
    if etch then sh='\\xshad0\\yshad0.85\\4c&H'..rgb(etch)..'&\\4a&H68&' end
    add(string.format('{\\an%d\\pos(%d,%d)\\fn%s\\fs%d\\b%d\\bord0%s\\1c&H%s&%s}%s',align or 7,math.floor(x),math.floor(y+shift),face or JP,size,bold and 1 or 0,sh,rgb(c),cl,escape(s)))
end
function polygon(x,y,pts,c,a)
    local p={}; for i=1,#pts,2 do p[#p+1]=string.format('%s%d %d',i==1 and 'm ' or i==3 and 'l ' or '',math.floor(x+pts[i]+.5),math.floor(y+shift+pts[i+1]+.5)) end
    add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H%s&\\p1}%s{\\p0}',rgb(c),a or '00',table.concat(p,' ')))
end
function X.vector_glyph(kind,cx,cy,size,color)
    local s=math.max(8,math.floor(size+.5));local h=math.floor(s/2)
    local x,y=math.floor(cx-h+.5),math.floor(cy-h+.5)
    if kind=='trash' then
        rect(x+2,y+2,s-4,2,color)
        rect(cx-2,y,4,2,color)
        rect(x+3,y+5,1,s-7,color)
        rect(x+s-4,y+5,1,s-7,color)
        rect(x+3,y+s-2,s-6,1,color)
        if s>=12 then rect(cx,y+6,1,s-10,color) end
    elseif kind=='folder' then
        rect(x,y+2,math.floor(s*.44),2,color)
        rect(x,y+4,s,s-5,color,'28')
        rect(x,y+4,s,1,color)
        rect(x,y+s-2,s,1,color)
        rect(x,y+4,1,s-5,color)
        rect(x+s-1,y+4,1,s-5,color)
    elseif kind=='drive' then
        rect(x,y+3,s,s-5,color,'38')
        rect(x,y+3,s,1,color);rect(x,y+s-3,s,1,color);rect(x,y+3,1,s-5,color);rect(x+s-1,y+3,1,s-5,color)
        rect(x+s-4,y+math.floor(s*.52),2,2,C.jade)
    elseif kind=='audio' then
        rect(x+3,y+2,2,s-4,color);rect(x+3,y+2,s-5,2,color);rect(x+s-3,y+2,2,s-5,color)
        rect(x+1,y+s-4,4,3,color);rect(x+s-5,y+s-5,4,3,color)
    elseif kind=='video' or kind=='file' then
        polygon(cx,cy,{-h+3,-h+2, h-2,0, -h+3,h-2},color)
    elseif kind=='pin' then
        rect(cx-3,cy-4,6,2,color);rect(cx-2,cy-2,4,3,color);rect(cx-1,cy+1,2,4,color)
    elseif kind=='up' then
        polygon(cx,cy,{0,-h+3, h-2,h-3, -h+2,h-3},color)
    elseif kind=='dots' then
        for d=-1,1 do rect(cx+d*4-1,cy-1,2,2,color) end
    elseif kind=='search' then
        local px,py=math.floor(cx+.5),math.floor(cy+shift+.5)
        add(string.format('{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c&H%s&\\1a&H00&\\p1}m -1 -6 b 2 -6 4 -4 4 -1 b 4 2 2 4 -1 4 b -4 4 -6 2 -6 -1 b -6 -4 -4 -6 -1 -6 m -1 -4 b -3 -4 -4 -3 -4 -1 b -4 1 -3 2 -1 2 b 1 2 2 1 2 -1 b 2 -3 1 -4 -1 -4 m 2 3 l 3 2 7 6 6 7{\\p0}',px,py,rgb(color)))
    else
        rect(cx-2,cy-2,4,4,color)
    end
end

function X.playback_surface(x,y,w,h,a,b,opacity)
    if opacity>=100 then grad(x,y,w,h,a,b,nil,100)
    else rect(x,y,w,h,mix(a,b,.45),X.alpha(opacity)) end
end
function X.playback_backing(y,h,ix,iy,iw,ih,opacity)
    local function pt(x,v) return math.floor(x+.5)..' '..math.floor(v+shift+.5) end
    local outer='m '..pt(0,y)..' l '..pt(W,y)..' '..pt(W,y+h)..' '..pt(0,y+h)
    local inner='m '..pt(ix,iy)..' l '..pt(ix,iy+ih)..' '..pt(ix+iw,iy+ih)..' '..pt(ix+iw,iy)
    add('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H'..rgb(mix(C.panel,C.deep,.45))..'&\\1a&H'..X.alpha(opacity)..'&\\p1}'..outer..' '..inner..'{\\p0}')
end
function X.track_fill(x,y,w,h,value)
    local usable=math.max(0,w-6);local fill=usable*clamp(value,0,1)
    if fill>0 then rect(x+3,y+2,fill,h-4,C.jade);if h>=7 then rect(x+3,y+2,fill,1,mix(C.jade,C.pearl,.55)) end end
end
function X.track_thumb(x,y,w,h,value)
    local tw=math.min(6,math.max(4,w-4));local cx=x+2+(w-4-tw)*clamp(value,0,1)
    rect(cx,y,tw,h,C.edge);rect(cx+1,y+1,tw-2,h-2,C.lcd);rect(cx+1,y+1,tw-2,1,C.pearl);rect(cx+1,y+h-2,tw-2,1,C.ink)
end
function X.closed_track(x,y,w,h,value,thumb)
    rect(x,y,w,h,C.edge);rect(x+1,y+1,w-2,h-2,C.deep);rect(x+2,y+2,w-4,h-4,C.line)
    X.track_fill(x,y,w,h,value)
    if thumb then X.track_thumb(x,y,w,h,value) end
end

local measure_overlay,measure_cache,measure_keys,measure_next=nil,{},{},1
local measure_marker={}
local last_w,last_h,last_sw,last_sh
local function update_viewport()
    if last_w==W and last_h==H and last_sw==X.osd_w and last_sh==X.osd_h then return end
    last_w,last_h,last_sw,last_sh=W,H,X.osd_w,X.osd_h
    X.clear_measure_cache(true)
end
local fit_cache,fit_keys,fit_next={},{},1
function X.release_measure_overlay()
    if measure_overlay then measure_overlay:remove();measure_overlay=nil end
end
function X.clear_measure_cache(keep_renderer)
    if not keep_renderer then X.release_measure_overlay() end
    measure_cache={};measure_keys={};measure_next=1;measure_marker={}
    fit_cache={};fit_keys={};fit_next=1
end
local function measure(value,size,family,weight,scale,face,no_cache)
    if value=='' then return 0 end
    if scale then size=font_size(size,scale,face) end
    local signature=family..'\0'..size..(weight and 'b' or 'r')
    local key=signature..'\0'..value
    local cached=measure_cache[key];if cached then return cached end
    local function bounds(text)
        if not mp or not mp.create_osd_overlay then return nil end
        if not measure_overlay then measure_overlay=mp.create_osd_overlay('ass-events');measure_overlay.hidden=true;measure_overlay.compute_bounds=true end
        measure_overlay.res_x=W;measure_overlay.res_y=H
        measure_overlay.data=string.format('{\\an7\\pos(16,16)\\q2\\fn%s\\fs%d\\b%d\\bord0\\shad0}%s',family,size,weight and 1 or 0,escape(text))
        local ok,b=pcall(function() return measure_overlay:update() end)
        if ok and type(b)=='table' and type(b.x1)=='number' then return b.x1 end
    end
    local width=X.canvas_width and X.canvas_width(escape(value),size,family,weight)
    if not width then
        local startpos=measure_marker[signature]
        if startpos==nil then startpos=bounds('|') or false;measure_marker[signature]=startpos end
        local endpos=startpos and bounds(value..'|')
        if endpos and startpos then width=math.max(0,endpos-startpos) end
    end
    if not width then
        width=0;for ch in value:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
            local ratio=#ch>1 and 1 or ch:match('[ilI1%.,:;|!]') and .29 or ch:match('[MW@]') and .82 or ch==' ' and .31 or .52
            width=width+size*ratio
        end
    end
    if not no_cache then
        local old=measure_keys[measure_next]
        if old then measure_cache[old]=nil end
        measure_keys[measure_next]=key
        measure_next=measure_next%2048+1
        measure_cache[key]=width
    end
    return width
end
function X.text_width(value,size,face,bold)
    update_viewport()
    -- names() marks already-localized labels. The marker is never painted.
    if type(value)=='string' and value:byte(1)==1 then value=value:sub(2) end
    local family,weight=X.font_face(face,bold)
    return measure(value,size,family,weight,face~=THIN and clamp(tonumber(prefs.text_scale) or 100,80,120),face)
end
function X.text_boundaries(q)
    local points={0};for i=1,#q do local b=q:byte(i+1);if not b or b<128 or b>=192 then points[#points+1]=i end end;return points
end
function X.fit_text(value,width,size,face,bold,plain,min_size)
    local text=tostring(value or '')
    if not plain then text=X.ui_text(text) end
    width=math.max(0,width or 0)
    local rd=X.readability()
    local minimum=math.min(size,min_size or math.max(9+math.floor(2*rd+.5),math.floor(size*.83)))
    local family,weight=X.font_face(face,bold)
    local scale=face~=THIN and clamp(tonumber(prefs.text_scale) or 100,80,120) or 100
    update_viewport()
    local fkey=text..'\0'..math.floor(width*10+.5)..'\0'..size..'\0'..minimum..'\0'..family..'\0'..(weight and '1' or '0')..'\0'..scale..'\0'..rd..'\0'..(face==THIN and '1' or face=='KAIRO_TIMER' and '2' or '0')
    local fcached=fit_cache[fkey]
    if fcached then return fcached[1],fcached[2] end
    local out_text,out_size=text,size
    local cur_w=measure(text,out_size,family,weight,face~=THIN and scale,face)
    while out_size>minimum and cur_w>width do
        out_size=out_size-1
        cur_w=measure(text,out_size,family,weight,face~=THIN and scale,face,true)
    end
    if cur_w>width then
        local ellipsis='…'
        if measure(ellipsis,out_size,family,weight,face~=THIN and scale,face)>width then
            out_text=''
        else
            local points=X.text_boundaries(text);local lo,hi,best=1,#points,1
            while lo<=hi do
                local mid=math.floor((lo+hi)/2)
                if measure(text:sub(1,points[mid])..ellipsis,out_size,family,weight,face~=THIN and scale,face,true)<=width then best=mid;lo=mid+1 else hi=mid-1 end
            end
            out_text=text:sub(1,points[best]):gsub('%s+$','')..ellipsis
        end
    end
    local old=fit_keys[fit_next]
    if old then fit_cache[old]=nil end
    fit_keys[fit_next]=fkey
    fit_next=fit_next%2048+1
    fit_cache[fkey]={out_text,out_size}
    return out_text,out_size
end
function X.label(x,y,value,size,color,align,face,clip,bold,plain,outline,no_wrap,outline_width,etch)
    if clip then
        local row=math.floor(((align or 7)-1)/3)
        local height=row==2 and clip[4]-y or row==0 and y-clip[2] or 2*math.min(y-clip[2],clip[4]-y)
        size=X.fit_height(size,face,height)
        local column=((align or 7)-1)%3
        local width=column==0 and clip[3]-x or column==2 and x-clip[1] or 2*math.min(x-clip[1],clip[3]-x)
        local original=value
        value,size=X.fit_text(value,math.max(0,width-2),size,face,bold,plain)
        -- Keep the two scripts together on short controls. Never split
        -- media metadata, literal labels or path / shortcut separators.
        if not plain and value:sub(-3)=='…' and (prefs.language=='JP / EN' or prefs.language=='EN / JP')
            and type(original)=='string' and original:byte(1)~=1 and X.split_bilingual then
            local text=X.ui_text(original)
            local j,e=X.split_bilingual(text)
            if j and e and j~='' and e~='' then
                local jp=prefs.language=='JP / EN'
                local first,second=jp and j or e,jp and e or j
                if align==5 and height>=24 then
                    local half=math.floor(height/2)
                    local primary,secondary=jp and JP or EN,jp and EN or JP
                    local a=X.fit_height(math.min(13,size+1),primary,half)
                    local b=X.fit_height(math.min(11,size),secondary,half)
                    local aa,sz1=X.fit_text(first,width-2,a,primary,bold,true)
                    local bb,sz2=X.fit_text(second,width-2,b,secondary,false,true)
                    if aa==first and bb==second then
                        txt(x,y-half/2,first,sz1,color,5,primary,clip,bold,true,outline,true,outline_width,etch)
                        txt(x,y+half/2,second,sz2,color,5,secondary,clip,false,true,outline,true,outline_width,etch)
                        return sz1
                    end
                end
                value,size=X.fit_text(first,math.max(0,width-2),size,face,bold,true)
            end
        end
        plain=true
    end
    txt(x,y,value,size,color,align,face,clip,bold,plain,outline,true,outline_width,etch)
    return size
end
function X.text_field_size(h) return clamp(math.floor(h*.48+.5),13,18) end
function X.text_field_layout(q,cursor,anchor,x,y,w,h,face)
    local size=X.text_field_size(h)
    local points=X.text_boundaries(q);local function width(s) return X.text_width(s,size,face,false) end
    -- Leave room to compose at the end of a horizontally scrolled field.
    local reserve=X.text_ime_active and X.position_ime and math.min(w*.35,size*4) or 7
    local total=math.max(8,w-reserve);local left=0
    if width(q:sub(1,cursor))>total then
        local lo,hi=1,#points
        while lo<hi do local mid=math.floor((lo+hi)/2);local at=points[mid]
            if at>=cursor or width(q:sub(at+1,cursor))<=total then hi=mid else lo=mid+1 end
        end
        left=math.min(cursor,points[lo])
    end
    local a,b=math.max(left,math.min(anchor or cursor,cursor)),math.max(left,math.max(anchor or cursor,cursor))
    local from,to=width(q:sub(left+1,a)),math.min(total,width(q:sub(left+1,b)))
    if to>from then rect(x+from,y+3,to-from,h-6,C.chrome) end
    local caret=x+math.min(total,width(q:sub(left+1,cursor)))
    if X.text_ime_active and X.position_ime then X.position_ime(caret,y,h,x+w-caret) end
    return {q=q,left=left,x=x,y=y,w=w,h=h,face=face,size=size,caret=caret,value=q:sub(left+1)}
end
function X.text_field_click(g,x)
    if not g or not x then return false end
    local points=X.text_boundaries(g.q);local target=clamp(x-g.x,0,g.w);local lo,hi=1,#points
    local function width(at) return X.text_width(g.q:sub(g.left+1,at),g.size,g.face,false) end
    while lo<hi do
        local mid=math.floor((lo+hi)/2);local at=points[mid]
        if at<=g.left then lo=mid+1 else
            local prev=math.max(g.left,points[mid-1] or 0)
            local w1,w2=width(prev),width(at)
            if target<(w1+w2)/2 then hi=mid else lo=mid+1 end
        end
    end
    local at=points[lo];local prev=math.max(g.left,points[lo-1] or 0)
    local w1,w2=width(prev),width(at)
    local best=math.max(g.left,target<(w1+w2)/2 and prev or at)
    X.settings_search_cursor=g.offsets and g.offsets[best+1] or best
    X.settings_search_anchor=nil;dirty=true;X.wake();return true
end

function X.wrap_readable(text,width,size,face,bold)
    local result={}
    local function fits(v) return X.text_width(v,size,face,bold)<=width end
    for paragraph in (tostring(text or '')..'\n'):gmatch('([^\n]*)\n') do
        local rest=paragraph
        if rest=='' then result[#result+1]='' end
        while rest~='' do
            if fits(rest) then result[#result+1]=rest;break end
            local points=X.text_boundaries(rest);local lo,hi=2,#points;local best=2
            while lo<=hi do local mid=math.floor((lo+hi)/2);if fits(rest:sub(1,points[mid])) then best=mid;lo=mid+1 else hi=mid-1 end end
            local n=points[best];local chunk=rest:sub(1,n)
            local space=chunk:match('^.*() ')
            if space and space>1 and not chunk:sub(space+1):find('[\128-\255]') then n=space-1 end
            result[#result+1]=rest:sub(1,n):gsub('%s+$','');rest=rest:sub(n+1):gsub('^%s+','')
        end
    end
    return result
end
