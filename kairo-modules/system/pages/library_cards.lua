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
        grad(x,y,pane,h-4,C.panel,C.deep)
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
        grad(x,y,w,head,C.panel,C.deep)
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
            grad(x,by,w,row_h-1,C.chrome,mix(C.panel,C.jade,.24))
            rect(x,by,3,row_h-1,C.jade)
        else
            rect(x,by,w,row_h-1,i%2==0 and C.deep or mix(C.deep,C.panel,.46))
        end
        local cy=by+row_h/2
        if X.playing and X.key(X.playing)==X.key(row.path) then txt(x+11,cy,'▶',11,C.lcd,5,EN) end
        txt(x+28,cy,row.track and row.track>0 and string.format('%02d',row.track) or '–',12,C.mute,4,NUM)
        X.mark_badge(row,x+52,cy-9)
        local title_x=x+(X.mark_count>0 and 76 or 56)
        local title=X.library_offline(row) and X.ui_text('Offline')..'  ·  '..row.title or row.title
        X.label(title_x,cy,title,14,C.pearl,4,'KAIRO_MEDIA_EN',{title_x,by,x+w-112,by+row_h},false,true)
        local duration=row.thumb and tonumber(row.thumb.duration)
        txt(x+w-73,cy,duration and duration>0 and clock(duration) or '–',11,C.mute,6,NUM)
        if focus or hot then
            local function small(id,right,fn,queue)
                local bw,bh=24,math.min(24,row_h-3)
                local bx=x+w-right
                local sy=cy-bh/2
                local cx=bx+bw/2
                local ink=C.pearl
                if hover_id==id then
                    rect(bx,sy,bw,bh,C.jade)
                    ink=X.legible(C.jade)
                end
                if queue then
                    for n=0,2 do rect(cx-6,cy-4+3*n,n==2 and 5 or 11,1,ink) end
                    rect(cx+1,cy+2,5,1,ink);rect(cx+3,cy,1,5,ink)
                else
                    for n=-1,1 do rect(cx+5*n-1,cy-1,2,2,ink) end
                end
                hit(id,bx,sy,bw,bh,fn)
            end
            small('queue-track'..i,59,function() X.queue_library_track(row.path) end,true)
            small('rowact'..i,30,function(px,py) sel=i;X.context_open(row,px,py) end)
        end
        hit('librow'..i,x,by,w,row_h,function() sel=i;X.browser.focus='content';row.fn() end,i)
        hits[#hits].library_row=row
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
    rect(dx-1,dy-1,dw+2,dh+2,C.line)
    rect(dx,dy,dw,dh,C.black)
    if v.thumb and prefs.thumbnails=='yes' then X.thumb(v.thumb,dx,dy,dw,dh,shape and ('library-'..shape) or 'library-frame')
    elseif v.card_icon then icon(x+w/2,y+h/2,v.card_icon,C.mute,C.deep,math.floor(math.min(42,dw*.55,dh*.55)))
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
    local rh=avail/rows
    local tight=prefs.library_preview_size=='Dense' or prefs.library_preview_size=='Extra Dense'
    local gap=tight and 5 or 8
    local highlight=mix(C.panel,C.jade,.28)
    local shine=mix(C.chrome,C.jade,.18)
    local normal=X.legible(C.deep)
    local muted=mix(normal,C.deep,.20)
    local panel_key=surface_cache and not X.resize_until and table.concat({'card',C.panel,C.deep,C.black,
        prefs.color_theme,prefs.gradient_quality,shift or 0},':')
    -- Keep the original frame, bevels and font metrics at every scroll speed.
    -- Only captions and controls above this plane need to change on a page jump.
    local captions=not options and X.retain_cards and {} or nil
    local style=captions and table.concat({prefs.language or '',prefs.text_scale or 100,
        X.font_face('KAIRO_MEDIA_EN',false),X.font_face(NUM,false),prefs.font_weight or '',
        prefs.color_theme or '',shift or 0,rows>=3 and 1 or 0},':')
    for j=1,cols*rows do local i=offset+j;local v=data[i];if v then
        local column=(j-1)%cols;local row=math.floor((j-1)/cols)
        local cx,cw=X.layout.cell(rx,rw,cols,gap,column)
        local cy,ch=X.layout.track(cy0,rh,tight and 5 or 7,row)
        local id=(options and 'media-row-' or 'libcard')..i
        local action_id=(options and 'media-action-item-' or 'cardact')..i
        local sel_here=input_mode=='keyboard' and (options or X.browser.focus=='content') and sel==i
        local hot=hover_id==id or hover_id==action_id
        if jumped and anim then anim[id]=nil end
        local a=tween(id,(sel_here or hot) and 1 or 0)
        local key=panel_key and table.concat({panel_key,cx,cy,cw,ch},':')
        if key and surface_cache[key] then add(surface_cache[key])
        else
            local first=key and #layers
            X.shadow(cx,cy,cw,ch,.65)
            rect(cx-1,cy-1,cw+2,ch+2,C.black,'54')
            grad(cx,cy,cw,ch,C.panel,C.deep)
            if key then surface_store(key,first) end
        end
        if a>.01 then X.hover_coat(cx,cy,cw,ch,shine,highlight,a*.88,C.jade) end
        if a>.01 then rect(cx,cy,cw,2,mix(C.edge,C.jade,a)) end
        local dense=rows>=3
        local pad=dense and 6 or 8
        local footer_h=(dense and 32 or 43)+(v.progress and v.progress>0 and 5 or 0)
        local full_h=math.max(16,ch-footer_h)
        local th=math.min(full_h-4,math.floor((cw-pad*2)*1.2))
        local content_y=cy+math.floor((full_h-th)/2)+1
        local title_y=cy+full_h+1
        local value_y=title_y+(dense and 14 or 18)
        local fg,subfg=normal,muted
        if a>.01 then
            local low=mix(C.deep,highlight,a*.82)
            fg=X.legible(low)
            subfg=mix(fg,low,.20)
        end
        if options or show_card_image(v) then
            X.card_image(v,cx+pad,content_y,cw-pad*2,th)
        else
            title_y=cy+math.floor((ch-footer_h)/2)+5
            value_y=title_y+(dense and 17 or 23)
        end
        local base=layers
        if captions then layers=captions end
        -- Reserve the action column only while its button is visible.
        local show_action=(options and v.actions) or (not options and (sel_here or hot))
        local title_right=cx+cw-(show_action and (dense and 28 or 34) or pad)
        local album=not options and v.art_key and v.art_key:match('^album:') and v.sub and v.sub~=''
        local offline=not options and X.library_offline(v)
        local value=offline and X.ui_text('Offline') or album and v.sub or v.value
        local slot=style and i%128
        local saved=slot and caption_slots[slot]
        local plain=not not (v.path or v.source)
        if saved and saved.style==style and saved.title==v.title and saved.value==value
            and saved.x==cx and saved.w==cw and saved.y==title_y and saved.y2==value_y
            and saved.right==title_right and saved.artist==(album and not offline) and saved.plain==plain
            and saved.fg==fg and saved.sub==subfg then
            add(saved.payload)
        else
            local start=#layers
            X.label(cx+pad+2,title_y,v.title,dense and 12 or 14,fg,7,'KAIRO_MEDIA_EN',{cx+pad,title_y-3,title_right,title_y+(dense and 16 or 19)},false,plain)
            X.label(cx+pad+2,value_y,value or '',dense and 10 or 11,subfg,7,album and 'KAIRO_MEDIA_EN' or NUM,{cx+pad,value_y-2,title_right,value_y+(dense and 13 or 15)},false,album and not offline)
            if slot and #layers>start then
                local payload=table.concat(layers,'\n',start+1)
                if #payload<=2048 then
                    caption_slots[slot]={style=style,title=v.title,value=value,x=cx,w=cw,y=title_y,
                        y2=value_y,right=title_right,artist=album and not offline,plain=plain,fg=fg,sub=subfg,payload=payload}
                end
            end
        end
        if v.progress and v.progress>0 then rect(cx+pad+2,cy+ch-(dense and 6 or 8),cw-(pad+2)*2,3,C.line);rect(cx+pad+2,cy+ch-(dense and 6 or 8),(cw-(pad+2)*2)*v.progress,3,C.jade) end
        X.mark_badge(v,cx+6,cy+5)
        local mx_btn=cx+cw-(dense and 24 or 28)
        local my_btn=math.min(title_y+3,cy+ch-(dense and 28 or 30))
        local act_hot=hover_id==action_id
        if show_action then
            local dot_color=X.key_face(mx_btn,my_btn,20,20,tween(action_id,act_hot and .85 or .12))
            -- A server grid can exceed the overlay budget mid-row.
            if options then X.vector_glyph('dots',mx_btn+10,my_btn+10,12,dot_color)
            else X.action_glyph('dots',mx_btn+10,my_btn+10,12,dot_color) end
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
        if not options then hits[#hits].library_row=v end
    end end
    if captions and #captions>0 then
        X.plane_split=#layers
        add(table.concat(captions,'\n'))
    end
    if not options then preload_album_covers(data,offset+1,offset+cols*rows,cols) end
end

function X.draw_coverflow(data,rx,y,rw,h,top_y)
    if #data==0 then return end
    local top=top_y or (y+106)
    local available=math.max(120,h-75-(top-y))
    local center_idx=clamp(sel,1,#data)
    local stage_h=available-54
    local gap=12
    local margin_x=38
    local inner_l=rx+margin_x
    local inner_r=rx+rw-margin_x
    local inner_w=math.max(140,inner_r-inner_l)
    local scales={.72,.48,.40,.34}
    local side_count=(X.library_capacity()-1)/2
    local span=1
    for d=1,side_count do span=span+2*scales[d] end
    local gap_total=side_count*2*gap
    local cv=data[center_idx]
    local cshape=cv and X.card_shape(cv) or nil
    local max_hero_h=math.max(100,stage_h-10)
    local aspect=cshape=='poster' and .72 or (cshape=='square' and 1.0 or 1.28)
    local hero_w=math.floor(math.min((inner_w-gap_total)/span,max_hero_h*aspect))
    local hero_h=math.floor(math.min(max_hero_h,hero_w/aspect))
    hero_w=math.max(1,hero_w)
    hero_h=math.max(1,hero_h)
    local mid_x=rx+rw/2
    local mid_y=top+stage_h/2

    local slots={{idx=center_idx,dist=0,cx=math.floor(mid_x-hero_w/2),cy=math.floor(mid_y-hero_h/2),cw=hero_w,ch=hero_h}}
    local left_edge=slots[1].cx
    local right_edge=slots[1].cx+hero_w
    for d=1,side_count do
        local sc=scales[d]
        local cw=math.floor(hero_w*sc)
        local ch=math.floor(hero_h*sc)
        local cy=math.floor(mid_y-ch/2+d*8)
        local lx=left_edge-gap-cw
        local rx_slot=right_edge+gap
        if lx>=inner_l and center_idx-d>=1 then
            slots[#slots+1]={idx=center_idx-d,dist=-d,cx=lx,cy=cy,cw=cw,ch=ch}
        end
        if rx_slot+cw<=inner_r and center_idx+d<=#data then
            slots[#slots+1]={idx=center_idx+d,dist=d,cx=rx_slot,cy=cy,cw=cw,ch=ch}
        end
        left_edge=lx
        right_edge=rx_slot+cw
    end

    local function draw_slot(slot)
        local idx,dist,cx,cy,cw,ch=slot.idx,slot.dist,slot.cx,slot.cy,slot.cw,slot.ch
        local v=data[idx];if not v then return end
        local hot=hover_id=='flow'..idx or hover_id=='flowact'..idx
        local is_center=dist==0
        local highlight=tween('flow'..idx,hot and 1 or 0)
        X.shadow(cx,cy,cw,ch,is_center and .85 or .45)
        rect(cx-1,cy-1,cw+2,ch+2,C.black,is_center and '30' or '58')
        bevel(cx,cy,cw,ch,is_center and mix(C.panel,C.chrome,.32) or C.deep,C.deep,1)
        if is_center then
            rect(cx,cy,cw,2,mix(C.jade,C.lcd,highlight))
            if X.optical_sheen then X.optical_sheen(cx+1,cy+2,cw-2,math.floor(ch*.26),.45) end
        elseif highlight>0 then
            rect(cx,cy,cw,2,C.edge,X.alpha(highlight*100))
        end
        local pad=is_center and 8 or 5
        local img_h=math.max(24,ch-pad*2)
        if show_card_image(v) then
            X.card_image(v,cx+pad,cy+pad,cw-pad*2,img_h)
        else
            X.label(cx+cw/2,cy+ch/2,v.title,is_center and 16 or 13,C.pearl,5,'KAIRO_MEDIA_EN',
                {cx+pad,cy+pad,cx+cw-pad,cy+ch-pad},is_center,true)
        end
        X.mark_badge(v,cx+6,cy+5)
        if is_center and (hot or input_mode=='keyboard') then
            local mx_btn,my_btn=cx+cw-28,cy+8
            local act_hot=hover_id=='flowact'..idx
            local dot_color=X.key_face(mx_btn,my_btn,20,20,tween('flowact'..idx,act_hot and .85 or .22))
            X.action_glyph('dots',mx_btn+10,my_btn+10,12,dot_color)
            hit('flowact'..idx,mx_btn-2,my_btn-2,24,24,function(px,py)
                sel=idx;X.browser.focus='content';X.context_open(v,px or mx_btn,py or (my_btn+20))
            end)
        end
        hit('flow'..idx,cx,cy,cw,ch,function()
            if sel==idx then v.fn() else sel=idx;offset=math.max(0,sel-1);X.browser.focus='content';dirty=true end
        end,idx);hits[#hits].library_row=v
    end

    local first,last=center_idx,center_idx
    for i=#slots,1,-1 do
        draw_slot(slots[i])
        first=math.min(first,slots[i].idx)
        last=math.max(last,slots[i].idx)
    end
    preload_album_covers(data,first,last)

    if cv then
        local cap_y=top+stage_h+4
        local cap_w=math.min(rw-80,520)
        local cap_x=math.floor(mid_x-cap_w/2)
        rect(cap_x,cap_y,cap_w,1,C.line)
        local has_image=show_card_image(cv)
        if has_image then
            txt(mid_x,cap_y+14,cv.title,14,C.pearl,8,'KAIRO_MEDIA_EN',{cap_x,cap_y+4,cap_x+cap_w,cap_y+28},true,true)
        end
        local meta=(cv.sub and cv.sub~='' and cv.sub or '')..(cv.value and cv.value~='' and ('   ·   '..cv.value) or '')
        txt(mid_x,cap_y+(has_image and 34 or 21),meta,10,C.jade,8,NUM,{cap_x,cap_y+26,cap_x+cap_w,cap_y+48},false,true)
    end

    if center_idx>1 then
        local lx,ly=rx+6,math.floor(mid_y-18)
        local lhot=hover_id=='flow-prev'
        local lfg=X.key_face(lx,ly,26,36,tween('flow-prev',lhot and .88 or .18))
        txt(lx+13,ly+18,'‹',18,lfg,5,EN,nil,false,true)
        hit('flow-prev',lx,ly,26,36,function() sel=math.max(1,sel-1);offset=math.max(0,sel-1);dirty=true end)
    end
    if center_idx<#data then
        local rx_btn,ry_btn=rx+rw-32,math.floor(mid_y-18)
        local rhot=hover_id=='flow-next'
        local rfg=X.key_face(rx_btn,ry_btn,26,36,tween('flow-next',rhot and .88 or .18))
        txt(rx_btn+13,ry_btn+18,'›',18,rfg,5,EN,nil,false,true)
        hit('flow-next',rx_btn,ry_btn,26,36,function() sel=math.min(#data,sel+1);offset=math.max(0,sel-1);dirty=true end)
    end
end
