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
    local n=math.min(X.library_capacity(),#data-offset);local width=rw/math.max(1,n)
    local center=sel;local top=top_y or (y+106);local available=h-75-(top-y)
    for j=1,n do
        local i=offset+j;local v=data[i]
        local active=input_mode=='keyboard' and X.browser.focus=='content' and i==center
        local hot=hover_id=='flow'..i or hover_id=='flowact'..i
        local a=tween('flow'..i,(active or hot) and 1 or 0)
        local cx=rx+(j-1)*width+4;local cw=width-8;local ch=available*(.74+a*.24);local cy=top+(available-ch)/2
        X.shadow(cx,cy,cw,ch,.75)
        rect(cx-1,cy-1,cw+2,ch+2,C.black,'58')
        grad(cx,cy,cw,ch,C.panel,C.deep)
        if a>.01 then X.hover_coat(cx,cy,cw,ch,C.chrome,mix(C.deep,C.jade,.25),a*.82,C.jade) end
        rect(cx,cy,cw,2,active and C.pearl or C.edge)
        local th=math.max(20,ch-54);X.card_image(v,cx+6,cy+8,cw-12,th)
        txt(cx+8,cy+th+12,v.title,12,C.pearl,7,'KAIRO_MEDIA_EN',{cx+6,cy+th+8,cx+cw-30,cy+ch-20},active,true)
        txt(cx+8,cy+ch-16,v.value or '',9,C.mute,7,NUM,{cx+6,cy+ch-20,cx+cw-30,cy+ch})
        if active or hot then
            local mx_btn,my_btn=cx+cw-26,cy+th+12
            local act_hot=hover_id=='flowact'..i
            local dot_color=X.key_face(mx_btn,my_btn,20,20,act_hot and .85 or .12)
            X.vector_glyph('dots',mx_btn+10,my_btn+10,12,dot_color)
            hit('flowact'..i,mx_btn-2,my_btn-2,24,24,function(px,py)
                sel=i;X.browser.focus='content';X.context_open(v,px or mx_btn,py or my_btn)
            end)
        end
        hit('flow'..i,cx,cy,cw,ch,function() if sel==i then v.fn() else sel=i;X.browser.focus='content';dirty=true end end,i);hits[#hits].library_row=v
    end
end
