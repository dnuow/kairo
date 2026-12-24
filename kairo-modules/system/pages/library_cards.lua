function X.focus_ring(x,y,w,h)
    rect(x,y,w,1,C.pearl);rect(x,y+h-1,w,1,C.pearl)
    rect(x,y,1,h,C.pearl);rect(x+w-1,y,1,h,C.pearl)
end
function X.mark_badge(row,x,y)
    if not row.path or not X.reload_marks[X.key(row.path)] then return end
    rect(x,y,19,18,C.lcd)
    txt(x+9,y+9,'✓',14,C.ink,5,EN)
end
function X.library_offline(row)
    if not X.server_offline then return false end
    local id=row.server_id
    if not id and row.path and X.library.server_media and X.library.server_media[row.path] then id=X.media_server_parse(row.path) end
    return id and X.server_offline(id)
end
function X.draw_album_tracks(data,x,y,w,h,count,actions)
    local first=data[1]
    if not first then return end
    local artwork=prefs.thumbnails=='yes' and prefs.library_covers=='yes' and first.thumb
    local cover=artwork and (first.thumb.server_art and first.thumb or
        {path=first.path,art_key='album:'..X.browser.album,library_preview=true})
    local head=math.min(70,math.floor(h*.23))
    if cover and w>=530 and h>=276 then
        -- Keep the album fixed while the track list scrolls.
        local pane=math.floor(math.min(w*.32,h-94,266))
        local size=pane-20
        X.row_surface(x,y,pane,h-4,C.panel,C.deep)
        rect(x,y,pane,1,C.edge)
        rect(x+9,y+9,size+2,size+2,C.line)
        X.thumb(cover,x+10,y+10,size,size,'library-square')
        local cy=y+size+26
        X.label(x+10,cy,first.album or '',17,C.pearl,4,'KAIRO_MEDIA_EN',{x+8,cy-13,x+pane-9,cy+13},false,true)
        local tracks=X.ui_text(#data..(#data==1 and ' track' or ' tracks'))
        local artist=first.artist or ''
        local meta=artist~='' and (artist..'   ·   '..tracks) or tracks
        X.label(x+10,cy+21,meta,12,C.jade,4,'KAIRO_MEDIA_EN',{x+8,cy+10,x+pane-9,cy+32},false,true)
        if actions then actions(x+10,y+h-45,size,30) end
        x=x+pane+10;w=w-pane-10;head=0
    else
        X.row_surface(x,y,w,head,C.panel,C.deep)
        local tx=x+12
        if cover then
            X.thumb(cover,x+5,y+4,head-8,head-8,'library-square')
            tx=x+head+6
        end
        local right=x+w-8
        if actions then
            local width=math.min(186,math.floor(w*.44))
            local bh=math.min(30,math.floor(head-8))
            actions(right-width,y+math.floor((head-bh)/2),width,bh)
            right=right-width-10
        end
        X.label(tx,y+head*.36,first.album or '',18,C.pearl,4,'KAIRO_MEDIA_EN',{tx,y,right,y+head*.68},false,true)
        X.label(tx,y+head*.77,first.artist or '',12,C.mute,4,'KAIRO_MEDIA_EN',{tx,y+head*.55,right,y+head},false,true)
    end
    local last=math.min(#data,offset+count)
    local breaks=0
    for i=offset+1,last do
        if i==offset+1 or (data[i].disc or 1)~=(data[i-1].disc or 1) then breaks=breaks+1 end
    end
    local room=h-head-4
    local label_h=math.min(19,room/(count+breaks)*.62)
    local row_h=(room-breaks*label_h)/count
    local by=y+head+(head>0 and 3 or 0)
    for i=offset+1,last do
        local row=data[i]
        if i==offset+1 or (row.disc or 1)~=(data[i-1].disc or 1) then
            rect(x,by,w,label_h,C.deep)
            txt(x+8,by+label_h/2,X.ui_text('Disc')..' '..(row.disc or 1),10,C.jade,4,EN)
            rect(x,by+label_h-1,w,1,C.line)
            by=by+label_h
        end
        local focus=input_mode=='keyboard' and X.browser.focus=='content' and sel==i
        local hot=input_mode=='mouse' and (hover_id=='librow'..i or hover_id=='rowact'..i or hover_id=='queue-track'..i)
        if focus or hot then
            X.row_surface(x,by,w,row_h-1,C.chrome,mix(C.panel,C.jade,.24))
        else
            rect(x,by,w,row_h-1,i%2==0 and C.deep or mix(C.deep,C.panel,.46))
        end
        local cy=by+row_h/2
        if X.playing and X.key(X.playing)==X.key(row.path) then X.action_glyph('play',x+11,cy,10,C.lcd) end
        txt(x+28,cy,row.track and row.track>0 and string.format('%02d',row.track) or '–',12,C.mute,4,NUM)
        X.mark_badge(row,x+52,cy-9)
        local title_x=x+(X.mark_count>0 and 76 or 56)
        local title=X.library_offline(row) and X.ui_text('Offline')..'  ·  '..row.title or row.title
        local duration=row.thumb and tonumber(row.thumb.duration)
        local stamp=duration and duration>0 and clock(duration) or '–'
        local stamp_x=x+w-73
        local title_end=stamp_x-X.text_width(stamp,11,NUM)-9
        X.label(title_x,cy,title,14,C.pearl,4,'KAIRO_MEDIA_EN',{title_x,by,title_end,by+row_h},false,true)
        txt(stamp_x,cy,stamp,11,C.mute,6,NUM)
        local first_hit=X.blend_targets and #hits+1
        if focus or hot then
            local function small(id,right,fn,queue)
                local bw,bh=24,math.min(24,row_h-3)
                local bx=x+w-right
                local sy=cy-bh/2
                local cx=bx+bw/2
                X.row_glyph(id,queue and 'queue' or 'dots',cx,cy,
                    queue and hover_id~=id and C.mute or C.pearl,hover_id==id)
                hit(id,bx,sy,bw,bh,fn)
            end
            small('queue-track'..i,59,function() X.queue_library_track(row.path) end,true)
            small('rowact'..i,30,function(px,py) sel=i;X.context_open(row,px,py) end)
        end
        hit('librow'..i,x,by,w,row_h,function() sel=i;X.browser.focus='content';row.fn() end,i)
        hits[#hits].library_row=row
        if first_hit then X.row_focus_bounds(first_hit,x,by,w,row_h-1) end
        by=by+row_h
    end
end
function X.card_shape(v)
    if v.card_shape then return v.card_shape end
    local key=v.art_key or ''
    if key:match('^album:') or key:match('^artist:') or v.kind=='Music' then return 'square' end
    if (key:match('^series:') or key:match('^season:') or v.kind=='Movies') and v.thumb and X.cover_source(v.thumb) then return 'poster' end
    return nil
end
local function show_card_image(v)
    return (prefs.thumbnails=='yes' or v.card_icon) and (not v.folder_card or (v.thumb and X.cover_source(v.thumb)~=nil))
end
function X.card_image(v,x,y,w,h)
    local shape=X.card_shape(v);local ratio=shape=='poster' and 2/3 or shape=='square' and 1 or 16/9
    local dw=math.min(w,h*ratio);local dh=dw/ratio
    local dx=x+(w-dw)/2;local dy=y+(h-dh)/2
    local preview=v.thumb and prefs.thumbnails=='yes'
    local style=shape and ('library-'..shape) or 'library-frame'
    local silent=preview and v.card_icon and v.thumb.silent_preview
    if v.card_icon and (not preview or (silent and not X.thumb(v.thumb,dx,dy,dw,dh,style))) then
        icon(x+w/2,y+h/2,v.card_icon,C.mute,C.deep,math.floor(math.min(42,dw*.68,dh*.68)))
        return
    end
    X.shadow(dx-1,dy-1,dw+2,dh+2,1)
    rect(dx-1,dy-1,dw+2,dh+2,mix(C.edge,C.chrome,.50))
    rect(dx,dy,dw,dh,C.black)
    if preview then
        if not silent then X.thumb(v.thumb,dx,dy,dw,dh,style) end
    else txt(x+w/2,y+h/2,v.path and 'MEDIA' or 'COLLECTION',10,C.mute,5,EN) end
end
local previous_first,forward=0,true
local function preload_album_covers(data,first,last,columns)
    if prefs.thumbnails~='yes' or X.scan_stage=='files' or X.buffering then return end
    -- During playback only warm already cached tiles. sync_thumbs still
    -- requires idle or paused playback before launching a decoder.
    if not idle() and not gb('pause',false) and (prefs.menu_gpu~='yes' or not X.audio_only) then return end
    local function add_cover(row)
        if row and row.thumb and row.art_key and row.art_key:match('^album:') then
            local item={}
            for k,v in pairs(row.thumb) do item[k]=v end
            item.preview_shape='library-square'
            X.prefetch_thumbs[#X.prefetch_thumbs+1]=item
        end
    end
    if first~=previous_first then forward=first>previous_first end
    previous_first=first
    local next_count=columns and prefs.menu_gpu=='yes' and math.min(8,columns) or 4
    for distance=1,next_count do add_cover(data[forward and last+distance or first-distance]) end
    for distance=1,math.min(4,9-next_count) do add_cover(data[forward and first-distance or last+distance]) end
end

-- Two screenfuls of final ASS captions. Keep original font shaping,
-- language conversion, clipping and antialiasing on the retained plane.
local caption_slots={}
local grid_offset
function X.draw_cards(data,rx,y,rw,h,top_y,options)
    -- Do not animate the previous row's focus across a page jump.
    local jumped=not options and grid_offset~=offset
    if not options then grid_offset=offset end
    local cols,rows
    if options then cols,rows=options.columns,options.rows else cols,rows=X.library_grid() end
    local cy0=top_y or (y+106)
    local avail=options and options.height or (h-75-(cy0-y))
    local layout=options and 'server' or X.library_layout()
    local cards=layout=='Cards'
    local tiles=layout=='Tiles'
    local gallery=layout=='Gallery'
    local rh=avail/rows
    local tight=prefs.library_preview_size=='Dense' or prefs.library_preview_size=='Extra Dense'
    local gap=tight and 5 or 8
    local highlight=mix(C.panel,C.jade,.28)
    local shine=mix(C.chrome,C.jade,.18)
    local normal=X.legible(C.deep)
    local muted=mix(normal,C.deep,.20)
    local panel_key=surface_cache and not X.resize_until and table.concat({'card',layout,C.line,C.panel,C.deep,C.black,C.chrome,C.edge,
        prefs.color_theme,prefs.material or 'Metallic',prefs.bevel_strength or 50,prefs.gradient_quality},':')
    -- Keep the original frame, bevels and font metrics at every scroll speed.
    -- Only captions and controls above this plane need to change on a page jump.
    local captions=not options and X.retain_cards and {} or nil
    local style=captions and table.concat({layout,prefs.language or '',prefs.text_scale or 100,
        X.font_face('KAIRO_MEDIA_EN',false),X.font_face(NUM,false),prefs.font_weight or '',
        prefs.color_theme or '',X.osd_w or 0,X.osd_h or 0,X.readability and X.readability() or '',shift or 0,rows>=3 and 1 or 0},':')
    for j=1,cols*rows do local i=offset+j;local v=data[i];if v then
        local column=(j-1)%cols;local row=math.floor((j-1)/cols)
        local cx,cw=X.layout.cell(rx,rw,cols,gap,column)
        local cy,ch=X.layout.track(cy0,rh,tight and 5 or 7,row)
        local id=(options and 'media-row-' or 'libcard')..i
        local first_hit=X.blend_targets and #hits+1
        local action_id=(options and 'media-action-item-' or 'cardact')..i
        local sel_here=input_mode=='keyboard' and (options or X.browser.focus=='content') and sel==i
        local hot=hover_id==id or hover_id==action_id
        if jumped and anim then anim[id]=nil end
        local a=tween(id,(sel_here or hot) and 1 or 0)
        local key=panel_key and table.concat({panel_key,cw,ch},':')
        local px,py=math.floor(cx+.5),math.floor(cy+shift+.5)
        if key and surface_cache[key] then X.surface_emit(surface_cache[key],px,py)
        else
            local saved_shift=shift
            if key then shift=0 end
            local ox,oy=key and 0 or cx,key and 0 or cy
            local first=key and #layers
            if cards then
                bevel(ox,oy,cw,ch,mix(C.panel,C.chrome,.34),mix(C.deep,C.panel,.52),'satin')
            elseif options or gallery then
                X.shadow(ox,oy,cw,ch,.65)
                rect(ox-1,oy-1,cw+2,ch+2,C.black,'54')
                bevel(ox,oy,cw,ch,mix(C.panel,C.chrome,.29),mix(C.deep,C.panel,.52),'compact')
            else
                X.shadow(ox,oy,cw,ch,.38)
                bevel(ox,oy,cw,ch,mix(C.panel,C.chrome,.38),mix(C.deep,C.panel,.16),'compact')
            end
            if key then shift=saved_shift;X.surface_store_template(key,first,px,py) end
        end
        if a>.01 then X.hover_coat(cx,cy,cw,ch,shine,highlight,a*.88,C.jade) end

        local dense=rows>=3
        if tiles then dense=ch<50 end
        local pad=dense and 6 or 8
        local footer_h=(dense and 32 or 43)+((cards or (v.progress and v.progress>0)) and 5 or 0)
        local full_h=math.max(16,ch-footer_h)
        local th=math.min(math.max(8,full_h-10),math.floor((cw-pad*2)*1.2))
        local content_y=cy+math.floor((full_h-th)/2)
        local title_y=cy+full_h+1
        local value_y=title_y+(dense and 14 or 18)
        local fg,subfg=normal,muted
        if a>.01 then
            local low=mix(C.deep,highlight,a*.82)
            fg=X.legible(low)
            subfg=mix(fg,low,.20)
        end
        local text_x=cx+pad+2
        local image=options or show_card_image(v)
        local starred=not options and not tiles and v.path and v.title:sub(1,5)=='★  '
            and X.library.favorites[X.key(v.path)]
        local offline=not options and X.library_offline(v)
        local single=gallery and image and not offline
        local thumb_count=#X.thumbs
        if options or (image and not tiles) then
            if gallery then
                footer_h=single and 29 or (dense and 37 or 48)
                full_h=ch-footer_h
                th=math.max(8,full_h-8)
                content_y=cy+4
                title_y=cy+full_h+(single and 3 or 1)
                value_y=title_y+(dense and 14 or 18)
            end
            local base=mix(C.deep,highlight,a*.82)
            -- Carry the same caption fade through server and local Library cards.
            local fade=math.min(24,math.floor(full_h*.38))
            local fw=math.floor(cw-4+.5)
            local fx,fy=math.floor(cx+2+.5),math.floor(cy+full_h-fade+shift+.5)
            local fkey=a<=.01 and table.concat({'cardfade',fw,fade,base,prefs.color_theme or ''},':')
            if fkey and surface_cache[fkey] then
                X.surface_emit(surface_cache[fkey],fx,fy)
            else
                local saved_shift=shift
                if fkey then shift=0 end
                local first=fkey and #layers
                local ox,oy=fkey and 0 or (cx+2),fkey and 0 or (cy+full_h-fade)
                for n=1,fade do
                    local t=n/fade
                    local alpha=math.floor(255*(1-t*t*(3-2*t))+.5)
                    rect(ox,oy+n-1,fw,1,base,string.format('%02X',alpha))
                end
                if fkey then shift=saved_shift;X.surface_store_template(fkey,first,fx,fy) end
            end
            rect(cx+2,cy+full_h,cw-4,footer_h-2,base)
            local inset=gallery and 4 or pad
            -- Keep the badge clear of the separate cover overlay on narrow cards.
            if starred then inset=math.max(inset,math.min(23,math.floor(cw*.23))) end
            X.card_image(v,cx+inset,content_y,cw-inset*2,th)
        else
            if image then
                local side=math.min(ch-12,math.floor(cw*.34))
                local width=math.min(math.floor(cw*.34),side*1.25)
                X.card_image(v,cx+6,cy+6,width,ch-12)
                text_x=cx+width+14
            end
            title_y=cy+math.floor((ch-(dense and 29 or 36))/2)-(tiles and 2 or 0)
            value_y=title_y+(dense and 15 or 19)
        end
        if not options and not offline and hover_id==id and v.path and #X.thumbs>thumb_count then
            local t=X.thumbs[#X.thumbs]
            if t.item.path==v.path and t.item.library_preview and t.item.preview_shape=='library-frame' then
                t.hover_card=id
            end
        end
        local base=layers
        if captions then layers=captions end
        -- Reserve the action column only while its button is visible.
        local show_action=(options and v.actions) or (not options and (sel_here or hot))
        local title_right=cx+cw-(show_action and (dense and 28 or 34) or pad)
        local album=not options and v.art_key and v.art_key:match('^album:') and v.sub and v.sub~=''
        local artist=not options and v.kind=='Music' and v.artist and v.artist~='' and v.artist
        local value=offline and X.ui_text('Offline') or album and v.sub or artist or v.value
        local media_text=(album or artist) and not offline
        local caption=v.title
        if starred then
            caption=caption:gsub('^★  ','',1)
            txt(cx+cw-13,cy+12,'★',15,C.lcd,5,EN,nil,false,true)
        end
        local slot=style and i%128
        local saved=slot and caption_slots[slot]
        local plain=not not (v.path or v.source)
        if saved and saved.style==style and saved.title==caption and saved.value==value
            and saved.x==text_x and saved.single==single and saved.w==cw and saved.y==title_y and saved.y2==value_y
            and saved.right==title_right and saved.artist==media_text and saved.plain==plain
            and saved.fg==fg and saved.sub==subfg then
            add(saved.payload)
        else
            local start=#layers
            X.label(text_x,title_y,caption,dense and 12 or 14,fg,7,'KAIRO_MEDIA_EN',{text_x-2,title_y-3,title_right,title_y+(dense and 16 or 19)},false,plain)
            if not single then X.label(text_x,value_y,value or '',dense and 10 or 11,subfg,7,media_text and 'KAIRO_MEDIA_EN' or NUM,{text_x-2,value_y-2,title_right,value_y+(dense and 13 or 15)},false,media_text) end
            if slot and #layers>start then
                local payload=table.concat(layers,'\n',start+1)
                if #payload<=2048 then
                    caption_slots[slot]={style=style,title=caption,value=value,x=text_x,single=single,w=cw,y=title_y,
                        y2=value_y,right=title_right,artist=media_text,plain=plain,fg=fg,sub=subfg,payload=payload}
                end
            end
        end
        if v.progress and v.progress>0 and (options or (not v.watched and v.progress<1)) then
            local bar_y=cy+ch-(tiles and 6 or single and 6 or dense and 6 or 8)
            local bar_w=cx+cw-pad-2-text_x
            rect(text_x,bar_y,bar_w,options and 3 or 2,C.line)
            rect(text_x,bar_y,bar_w*v.progress,options and 3 or 2,C.jade)
        end
        X.mark_badge(v,cx+6,cy+5)
        local mx_btn=cx+cw-(dense and 24 or 28)
        local my_btn=math.min(title_y+3,cy+ch-(dense and 28 or 30))
        if tiles then my_btn=cy+math.floor((ch-20)/2) elseif single then my_btn=cy+ch-25 end
        local act_hot=hover_id==action_id
        if show_action then
            -- Dense server grids use the vector fallback throughout.
            X.row_glyph(action_id,'dots',mx_btn+10,my_btn+10,fg,act_hot,options)
            hit(action_id,mx_btn-2,my_btn-2,24,24,function(px,py)
                sel=i
                if options then v.actions(px or mx_btn,py or (my_btn+20))
                else X.browser.focus='content';X.context_open(v,px or (mx_btn+10),py or (my_btn+20)) end
            end)
        end
        hit(id,cx,cy,cw,ch,function()
            sel=i
            if not options then X.browser.focus='content' end
            v.fn()
        end,i)
        layers=base
        if first_hit then X.row_focus_bounds(first_hit,cx,cy,cw,ch) end
        if not options then hits[#hits].library_row=v
        elseif X.context_attach and v.context then X.context_attach(hits[#hits],v.context) end
    end end
    if captions and #captions>0 then
        X.plane_split=#layers
        add(table.concat(captions,'\n'))
    end
    if not options then preload_album_covers(data,offset+1,offset+cols*rows,cols) end
end

function X.draw_coverflow(data,rx,y,rw,h,top_y)
    if #data==0 then return 0,0 end
    local top=top_y or (y+106)
    local available=math.max(120,h-75-(top-y))
    local center_idx=clamp(sel,1,#data)
    local cv=data[center_idx]
    local stage=available-52
    -- Slide a full window along the ordered collection, without wrapping or duplicates.
    local capacity=math.max(1,X.library_capacity())
    local count=math.min(#data,capacity)
    local first=clamp(center_idx-math.floor((count-1)/2),1,#data-count+1)
    local left,right=center_idx-first,first+count-1-center_idx
    local sides=(capacity-1)/2
    local gap=clamp(math.floor(rw*.012),4,10)
    local shape=X.card_shape(cv)
    local aspect=shape=='poster' and 2/3 or shape=='square' and 1 or 16/9
    local hero=math.floor(math.min((stage-12)*.82*aspect,(rw-68)/(1+sides*.38)))
    hero=math.max(26,hero)
    local hh=math.floor(hero/aspect)
    local baseline=top+math.floor((stage-hh*1.18)/2)+hh
    local mid_y=baseline-math.floor(hh/2)
    local function weight(n) return (1-.83^n)/.17 end
    local room=math.max(0,rw-68-hero-(count-1)*gap)
    local wing=math.min(hero*.56,room/math.max(1,weight(left)+weight(right)))
    local function extent(n) return n*gap+math.floor(wing*weight(n)+.5) end
    local origin=math.floor(rx+(rw-hero+extent(left)-extent(right))/2+.5)
    local mid=origin+hero/2
    -- The wall and floor meet at the same shade, behind the reflection.
    local horizon=baseline-math.floor(hh*.08)
    local glow=mix(C.panel,C.chrome,.23)
    grad(rx,top,rw,horizon-top,mix(C.deep,C.black,.27),glow,32)
    grad(rx,horizon,rw,top+stage-horizon,glow,C.deep,24)
    local function slot(idx,d,x,w,h)
        local v=data[idx];if not v then return end
        local id='flow'..idx
        local hot=hover_id==id
        local lift=d~=0 and math.floor(4*tween(id,hot and 1 or 0)) or 0
        local cy=baseline-h-lift
        local square=X.card_shape(v)=='square'
        if show_card_image(v) and v.thumb and square then
            if d==0 then
                X.shadow(x-2,cy-2,w+4,h+4,1)
                bevel(x-2,cy-2,w+4,h+4,C.edge,C.deep,1)
            end
            local n=#X.thumbs
            X.thumb(v.thumb,x,cy,w,h,'library-square')
            if #X.thumbs>n then X.thumbs[#X.thumbs].flow=d end
        elseif show_card_image(v) then
            X.card_image(v,x,cy,w,h)
        else
            bevel(x,cy,w,h,C.chrome,C.deep,1)
            X.label(x+w/2,cy+h/2,v.title,d==0 and 16 or 12,C.pearl,5,'KAIRO_MEDIA_EN',{x+2,cy,x+w-2,cy+h},false,true)
        end
        X.mark_badge(v,x+6,cy+5)
        hit(id,x,cy,w,h,function()
            if sel==idx then v.fn() else sel=idx;offset=math.max(0,sel-1);X.browser.focus='content';dirty=true end
        end,idx);hits[#hits].library_row=v
    end
    slot(center_idx,0,origin,hero,hh)
    for d=1,math.max(left,right) do
        local edge=extent(d)
        local w=edge-extent(d-1)-gap
        local height=math.floor(hh*.84*.90^(d-1))
        if d<=left then slot(center_idx-d,-d,origin-edge,w,height) end
        if d<=right then slot(center_idx+d,d,origin+hero+edge-w,w,height) end
    end
    preload_album_covers(data,first,first+count-1)
    local cap=top+stage
    grad(rx,cap,rw,52,C.deep,mix(C.deep,C.panel,.50),16)
    local clip={rx+40,cap,rx+rw-40,cap+52}
    X.label(mid,cap+14,cv.title,18,C.pearl,5,'KAIRO_MEDIA_EN',clip,false,true)
    local sub=cv.sub or ''
    local value=(cv.value or ''):gsub('%s*>%s*$','')
    local meta=sub..(sub~='' and value~='' and '   ·   ' or '')..value
    X.label(mid,cap+36,meta,13,C.jade,5,'KAIRO_MEDIA_EN',clip,false,true)
    local act='flowact'..center_idx
    local ax=rx+rw-21
    X.action_glyph('dots',ax,cap+25,15,hover_id==act and C.pearl or C.jade)
    hit(act,ax-15,cap+10,30,30,function(px,py) X.context_open(cv,px or ax,py or cap) end)
    local function arrow(dir,id)
        local target=center_idx+dir
        if not data[target] then return end
        local x=dir<0 and rx+16 or rx+rw-16
        local a=tween(id,hover_id==id and 1 or 0)
        polygon(x,mid_y,{-3*dir,-7,-dir,-7,6*dir,0,-dir,7,-3*dir,7,4*dir,0},mix(C.jade,C.pearl,a))
        hit(id,x-16,mid_y-26,32,52,function()
            sel=target;offset=math.max(0,sel-1);X.browser.focus='content';dirty=true
        end)
    end
    arrow(-1,'flow-prev');arrow(1,'flow-next')
    return first-1,count
end
