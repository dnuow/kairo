function X.card_shape(v)
    local key=v.art_key or ''
    if key:match('^album:') or key:match('^artist:') or v.kind=='Music' then return 'square' end
    if (key:match('^series:') or key:match('^season:') or v.kind=='Movies') and v.thumb and X.cover_source(v.thumb) then return 'poster' end
    return nil
end
function X.card_image(v,x,y,w,h)
    local shape=X.card_shape(v);local ratio=shape=='poster' and 2/3 or shape=='square' and 1 or 16/9
    local dw=math.min(w,h*ratio);local dh=dw/ratio
    local dx=x+(w-dw)/2;local dy=y+(h-dh)/2
    rect(dx-1,dy-1,dw+2,dh+2,C.line)
    rect(dx,dy,dw,dh,C.black)
    if v.thumb and prefs.thumbnails=='yes' then X.thumb(v.thumb,dx,dy,dw,dh,shape and ('library-'..shape) or 'library-frame')
    else txt(x+w/2,y+h/2,v.path and 'MEDIA' or 'COLLECTION',10,C.mute,5,EN) end
end
function X.draw_cards(data,rx,y,rw,h,top_y)
    local cols,rows=X.library_grid()
    local cy0=top_y or (y+106)
    local avail=h-75-(cy0-y)
    local rh=avail/rows
    local gap=8
    local cw=(rw-(cols-1)*gap)/cols
    for j=1,cols*rows do local i=offset+j;local v=data[i];if v then
        local cx=rx+((j-1)%cols)*(cw+gap);local cy=cy0+math.floor((j-1)/cols)*rh
        local ch=rh-7
        local sel_here=input_mode=='keyboard' and X.browser.focus=='content' and sel==i
        local hot=hover_id=='libcard'..i or hover_id=='cardact'..i
        local a=tween('libcard'..i,(sel_here or hot) and 1 or 0)
        X.shadow(cx,cy,cw,ch,.65)
        rect(cx-1,cy-1,cw+2,ch+2,C.black,'54')
        grad(cx,cy,cw,ch,C.panel,C.deep)
        if a>.01 then X.hover_coat(cx,cy,cw,ch,mix(C.chrome,C.lcd,.56),mix(C.panel,C.jade,.28),a*.88,C.jade) end
        rect(cx,cy,cw,2,sel_here and C.pearl or (hot and C.lcd or C.jade))
        local mid=mix(C.panel,C.lcd,a*.50)
        local fg=X.legible(mid)
        local subfg=fg=='000000' and mix(C.ink,'000000',.35) or C.mute
        local dense=rows>=3
        local pad=dense and 6 or 8
        local footer_h=dense and 40 or 58
        local th=math.max(24,ch-footer_h)
        X.card_image(v,cx+pad,cy+pad,cw-pad*2,th)
        txt(cx+pad+2,cy+th+(dense and 9 or 14),v.title,dense and 11 or 13,fg,7,'KAIRO_MEDIA_EN',{cx+pad,cy+th+(dense and 6 or 10),cx+cw-(dense and 28 or 34),cy+th+(dense and 24 or 33)},sel_here,v.path or v.source)
        txt(cx+pad+2,cy+ch-(dense and 17 or 22),v.value or '',dense and 9 or 10,subfg,7,NUM,{cx+pad,cy+ch-(dense and 20 or 26),cx+cw-(dense and 28 or 34),cy+ch-(dense and 5 or 8)})
        if v.progress and v.progress>0 then rect(cx+pad+2,cy+ch-(dense and 6 or 8),cw-(pad+2)*2,3,C.line);rect(cx+pad+2,cy+ch-(dense and 6 or 8),(cw-(pad+2)*2)*v.progress,3,C.jade) end
        local mx_btn,my_btn=cx+cw-(dense and 24 or 28),cy+th+(dense and 8 or 13)
        local act_hot=hover_id=='cardact'..i
        if sel_here or hot then
            local dot_color=X.key_face(mx_btn,my_btn,20,20,act_hot and .85 or .12)
            X.vector_glyph('dots',mx_btn+10,my_btn+10,12,dot_color)
            hit('cardact'..i,mx_btn-2,my_btn-2,24,24,function(px,py)
                sel=i;X.browser.focus='content';X.context_open(v,px or (mx_btn+10),py or (my_btn+20))
            end)
        end
        hit('libcard'..i,cx,cy,cw,ch,function() sel=i;X.browser.focus='content';v.fn() end,i);hits[#hits].library_row=v
    end end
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
    local s1,s2=.72,.48
    local side_count=inner_w>=720 and 2 or (inner_w>=400 and 1 or 0)
    local span=side_count==2 and (1+2*s1+2*s2) or (side_count==1 and (1+2*s1) or 1)
    local gap_total=side_count*2*gap
    local cv=data[center_idx]
    local cshape=cv and X.card_shape(cv) or nil
    local max_hero_h=math.max(100,stage_h-10)
    local aspect=cshape=='poster' and .72 or (cshape=='square' and 1.0 or 1.28)
    local hero_w=math.floor(math.min((inner_w-gap_total)/span,max_hero_h*aspect))
    local hero_h=math.floor(math.min(max_hero_h,hero_w/aspect))
    hero_w=math.max(96,hero_w)
    hero_h=math.max(96,hero_h)
    local mid_x=rx+rw/2
    local mid_y=top+stage_h/2

    local slots={{idx=center_idx,dist=0,cx=math.floor(mid_x-hero_w/2),cy=math.floor(mid_y-hero_h/2),cw=hero_w,ch=hero_h}}
    local left_edge=slots[1].cx
    local right_edge=slots[1].cx+hero_w
    local scales={s1,s2}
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
        tween('flow'..idx,(is_center or hot) and 1 or 0)
        X.shadow(cx,cy,cw,ch,is_center and .85 or .45)
        rect(cx-1,cy-1,cw+2,ch+2,C.black,is_center and '30' or '58')
        bevel(cx,cy,cw,ch,is_center and mix(C.panel,C.chrome,.32) or C.deep,C.deep,1)
        if is_center then
            rect(cx,cy,cw,2,hot and C.lcd or C.jade)
            if X.optical_sheen then X.optical_sheen(cx+1,cy+2,cw-2,math.floor(ch*.26),.45) end
        elseif hot then
            rect(cx,cy,cw,2,C.edge)
        end
        local pad=is_center and 8 or 5
        local img_h=math.max(24,ch-pad*2)
        X.card_image(v,cx+pad,cy+pad,cw-pad*2,img_h)
        if is_center and (hot or input_mode=='keyboard') then
            local mx_btn,my_btn=cx+cw-28,cy+8
            local act_hot=hover_id=='flowact'..idx
            local dot_color=X.key_face(mx_btn,my_btn,20,20,act_hot and .85 or .22)
            X.vector_glyph('dots',mx_btn+10,my_btn+10,12,dot_color)
            hit('flowact'..idx,mx_btn-2,my_btn-2,24,24,function(px,py)
                sel=idx;X.browser.focus='content';X.context_open(v,px or mx_btn,py or (my_btn+20))
            end)
        end
        hit('flow'..idx,cx,cy,cw,ch,function()
            if sel==idx then v.fn() else sel=idx;offset=math.max(0,sel-1);X.browser.focus='content';dirty=true end
        end,idx);hits[#hits].library_row=v
    end

    for i=#slots,1,-1 do draw_slot(slots[i]) end

    if cv then
        local cap_y=top+stage_h+4
        local cap_w=math.min(rw-80,520)
        local cap_x=math.floor(mid_x-cap_w/2)
        rect(cap_x,cap_y,cap_w,1,C.line)
        txt(mid_x,cap_y+14,cv.title,14,C.pearl,8,'KAIRO_MEDIA_EN',{cap_x,cap_y+4,cap_x+cap_w,cap_y+28},true,true)
        local meta=(cv.sub and cv.sub~='' and cv.sub or '')..(cv.value and cv.value~='' and ('   ·   '..cv.value) or '')
        txt(mid_x,cap_y+34,meta,10,C.jade,8,NUM,{cap_x,cap_y+26,cap_x+cap_w,cap_y+48},false,true)
    end

    if center_idx>1 then
        local lx,ly=rx+6,math.floor(mid_y-18)
        local lhot=hover_id=='flow-prev'
        local lfg=X.key_face(lx,ly,26,36,lhot and .88 or .18)
        txt(lx+13,ly+18,'‹',18,lfg,5,EN,nil,false,true)
        hit('flow-prev',lx,ly,26,36,function() sel=math.max(1,sel-1);offset=math.max(0,sel-1);dirty=true end)
    end
    if center_idx<#data then
        local rx_btn,ry_btn=rx+rw-32,math.floor(mid_y-18)
        local rhot=hover_id=='flow-next'
        local rfg=X.key_face(rx_btn,ry_btn,26,36,rhot and .88 or .18)
        txt(rx_btn+13,ry_btn+18,'›',18,rfg,5,EN,nil,false,true)
        hit('flow-next',rx_btn,ry_btn,26,36,function() sel=math.min(#data,sel+1);offset=math.max(0,sel-1);dirty=true end)
    end
end
