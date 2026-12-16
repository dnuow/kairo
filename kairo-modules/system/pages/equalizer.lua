function X.eq_pointer(band,my)
    local g=X.eq_geometry;if not g or not band then return end
    local top,bottom=g.top,g.bottom
    if not top or not bottom or bottom<=top then return end
    X.eq_band=clamp(band,1,10)
    local val=clamp((bottom-(my-shift))/(bottom-top)*24-12,-12,12)
    X.eq_set_band(X.eq_band,val,false)
end
function X.draw_equalizer()
    local w,h=X.menu_size(936,492,760)
    local x,y=frame(w,h,'イコライザー','TEN-BAND EQUALIZER')
    local enabled=prefs.eq_enabled=='yes'
    local inset=w<600 and 10 or 16
    local left,span=x+inset,w-inset*2
    local preset=prefs.eq_preset or 'Custom'
    local slots=0
    for _,name in ipairs(X.eq_names) do if X.eq_presets[name] then slots=slots+1 end end
    local slot=0
    for _,name in ipairs(X.eq_names) do
        if X.eq_presets[name] then
            local bx,bw=X.layout.cell(left,span,slots,5,slot)
            slot=slot+1
            local id='tone-'..name
            local fg,sink=X.action_key_face(id,bx,y+52,bw,36,false,preset==name,'home_satin')
            local graph=bw>=128 and 44 or 0
            if graph>0 then
                -- A miniature of the actual gains, with zero at the midpoint.
                for band,value in ipairs(X.eq_presets[name]) do
                    local n=math.abs(value)*2
                    rect(bx+10+(band-1)*3,y+69+sink-math.max(0,value*2),2,n+2,fg)
                end
            end
            X.key_caption(bx+graph,y+52,bw-graph,36,X.translations[name] or name,name,fg,sink)
            hit(id,bx,y+52,bw,36,function() X.eq_preset(name);dirty=true end)
        end
    end
    local top,bottom=y+134,y+h-126
    local mid=(top+bottom)/2
    local bed=mix(C.deep,C.panel,.30)
    bevel(left,y+98,span,h-186,mix(C.panel,C.chrome,.15),C.deep,'framed')
    local gutter=w>=600 and 40 or 5
    local start,area=left+gutter,span-2*gutter
    local width=area/10
    local rail=math.floor(width*.20)
    bevel(start+2,top-30,area-4,22,C.deep,bed,'compact_inset')
    local ink=X.legible(bed)
    local muted=X.readable_ink(mix(ink,bed,.27),bed)
    local accent=enabled and C.jade or C.chrome
    if gutter>5 then
        txt(left+21,top-20,'dB',11,muted,5,EN)
        txt(left+21,bottom+20,'Hz',11,muted,5,EN)
        for mark=-12,12,6 do
            local cy=mid-mark*(bottom-top)/24
            local label=mark==0 and '0' or string.format('%+d',mark)
            txt(left+21,cy,label,11,muted,5,NUM)
            txt(left+span-21,cy,label,11,muted,5,NUM)
        end
    end
    X.eq_geometry={x=start,y=top-30,w=area,h=bottom-top+60,top=top,bottom=bottom}
    for i,f in ipairs(X.eq_freqs) do
        local cx=start+(i-.5)*width
        local gain=clamp(tonumber(prefs['eq_'..f]) or 0,-12,12)
        local selected=X.eq_band==i or X.eq_drag==i
        local a=tween('eq-band-'..i,(selected or hover_id=='eq'..i) and 1 or 0)
        local face=mix(bed,C.chrome,.12+.25*a)
        local bx,bw=X.layout.cell(start,area,10,0,i-1)
        cx=math.floor(bx+bw/2+.5)
        X.finished_gradient(bx+2,top-6,bw-4,bottom-top+14,face,mix(C.deep,face,.45))
        local fg=X.legible(face)
        local sy=bottom-(gain+12)/24*(bottom-top)
        local knob=2*math.min(21,math.floor(width*.36))
        for mark=-12,12,3 do
            local cy=mid-mark*(bottom-top)/24
            local tick=mark==0 and rail or math.max(2,math.floor(rail*(mark%6==0 and .72 or .45)))
            local tint=mix(face,fg,mark==0 and .55 or .24)
            if math.abs(cy-sy)>11 then
                rect(cx-8-tick,cy,tick,1,tint)
                rect(cx+8,cy,tick,1,tint)
            end
        end
        bevel(cx-4,top-4,8,bottom-top+8,C.black,C.deep,'compact_inset')
        if gain~=0 then grad(cx-2,math.min(sy,mid),4,math.abs(sy-mid),mix(accent,C.lcd,.35),accent) end
        local light=mix(C.chrome,C.pearl,.32+.34*a)
        local dark=mix(C.panel,C.chrome,.46+.36*a)
        bevel(cx-knob/2,sy-10,knob,20,light,dark,'raised')
        -- Recess the index into the cap and keep its center on the actual gain.
        bevel(cx-knob/2+3,sy-2,knob-6,4,C.black,C.deep,'compact_inset')
        local index_ink=enabled and gain~=0 and (selected and C.lcd or C.pearl) or mix(C.deep,C.chrome,.28)
        rect(cx-knob/2+4,sy-1,knob-8,2,index_ink)
        local readout=selected and C.lcd or enabled and C.jade or muted
        txt(cx,top-19,gain==0 and '0' or string.format('%+d',gain),13,X.readable_ink(readout,bed),5,NUM)
        txt(cx,bottom+21,X.eq_labels[i],13,selected and C.lcd or ink,5,NUM)
        local index=i
        hit('eq'..i,cx-width/2,top-30,width,bottom-top+60,function(_,my)
            X.eq_pointer(index,my)
            X.eq_flush()
        end)
    end
    local auto=prefs.eq_headroom=='yes'
    local state=enabled and 'ON' or 'BYPASS'
    local function readout(rx,rw,key,suffix)
        local first,second,f,g=names(X.translations[key],key)
        local function caption(text)
            if not text or not suffix then return text end
            if type(suffix)=='number' then return text..' '..suffix..' dB' end
            local value
            if prefs.language=='Português' then
                value=key=='Headroom' and suffix=='Auto' and 'Automática' or X.pt_text(suffix)
            else
                value=text:sub(2)==key and suffix or X.translations[suffix]
            end
            return text..' · '..value
        end
        local cy=y+h-68
        local clip={rx,cy-17,rx+rw,cy+17}
        X.label(rx+rw/2,cy-(second and 7 or 0),caption(first),12,C.pearl,5,f,clip)
        if second then X.label(rx+rw/2,cy+7,caption(second),10,C.mute,5,g,clip) end
    end
    local preamp=clamp(tonumber(prefs.eq_preamp) or 0,-18,0)
    local center,cy=left+span/2,y+h-68
    local half=math.min(106,math.floor(span*.20))
    local key=span<500 and 24 or 30
    local function step(id,bx,delta)
        local fg,sink=X.micro_key_face(id,bx,cy-13,key,26,false,'compact')
        local limit=preamp+delta>0 or preamp+delta< -18
        local color=limit and mix(fg,C.chrome,.60) or fg
        local cx=bx+key/2
        rect(cx-5,cy+sink-1,10,2,color)
        if delta>0 then rect(cx-1,cy+sink-5,2,10,color) end
        hit(id,bx,cy-13,key,26,function()
            local current=tonumber(prefs.eq_preamp) or 0
            local value=clamp(current+delta,-18,0)
            if value==current then return end
            prefs.eq_preamp=value;prefs.eq_enabled='yes';dirty=true
            X.eq_schedule_apply()
        end)
    end
    local side=span/2-half
    readout(left,side,state,preset=='Custom' and 'Custom' or nil)
    step('preamp-down',center-half,-1)
    readout(center-half+key,2*(half-key),'Preamp',preamp)
    step('preamp-up',center+half-key,1)
    readout(center+half,side,'Headroom',auto and 'Auto' or 'Manual')
    X.role_soft(left,y+h-47,span,{{enabled and '無効' or '有効',enabled and 'Bypass' or 'Enable',function() prefs.eq_enabled=enabled and 'no' or 'yes';X.eq_flush() end,profile='home_satin'},
        {'ヘッドルーム','Headroom',function() prefs.eq_headroom=prefs.eq_headroom=='yes' and 'no' or 'yes';X.eq_flush() end,profile='home_satin'},
        {'戻る','Back',back,profile='home_satin'}})
end
