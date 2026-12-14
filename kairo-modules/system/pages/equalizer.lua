function X.eq_pointer(band,my)
    local g=X.eq_geometry;if not g or not band then return end
    local top,bottom=g.top,g.bottom
    if not top or not bottom or bottom<=top then return end
    X.eq_band=clamp(band,1,10)
    local val=clamp((bottom-(my-shift))/(bottom-top)*24-12,-12,12)
    X.eq_set_band(X.eq_band,val,false)
end
function X.draw_equalizer()
    local w,h=X.menu_size(900,472);local x,y=frame(w,h,'イコライザー','TEN-BAND EQUALIZER')
    local enabled=prefs.eq_enabled=='yes'
    txt(x+20,y+58,enabled and 'ON' or 'BYPASS',14,enabled and C.jade or C.mute,7,EN)
    txt(x+w-20,y+58,X.ui_text(prefs.eq_preset or 'Custom')..'  /  '..X.language_text('ヘッドルーム','Headroom')..' '..X.ui_text(prefs.eq_headroom=='yes' and 'Auto' or 'Manual'),12,C.mute,9,EN)
    local top,bottom=y+110,y+h-138
    local mid=(top+bottom)/2
    local width=X.layout.span(w-50,10,0)
    X.eq_geometry={x=x+25,y=top-28,w=w-50,h=bottom-top+62,top=top,bottom=bottom}
    for i,f in ipairs(X.eq_freqs) do
        local cx=x+25+(i-.5)*width
        local gain=clamp(tonumber(prefs['eq_'..f]) or 0,-12,12)
        local selected=X.eq_band==i
        local hovered=hover_id=='eq'..i or X.eq_drag==i
        if selected or hovered then rect(cx-width/2+3,top-28,width-6,bottom-top+62,selected and C.deep or mix(C.panel,C.deep,.55)) end
        if selected then X.panel_light(cx-width/2+3,top-28,width-6,10) end
        rect(cx-2,top,4,bottom-top,C.line)
        rect(cx-14,mid,28,1,C.chrome)
        local sy=bottom-(gain+12)/24*(bottom-top)
        if gain~=0 then
            local fy=math.min(sy,mid);local fh=math.max(1,math.abs(sy-mid))
            rect(cx-2,fy,4,fh,enabled and C.jade or C.chrome)
        end
        bevel(cx-16,sy-6,32,12,(selected or hovered) and C.lcd or C.chrome,C.deep,1)
        txt(cx,top-16,string.format('%+.0f',gain),12,(selected or hovered) and C.lcd or C.mute,5,NUM)
        txt(cx,bottom+20,X.eq_labels[i],12,(selected or hovered) and C.pearl or C.mute,5,NUM)
        local index=i
        hit('eq'..i,cx-width/2+3,top-28,width-6,bottom-top+62,function(_,my)
            X.eq_pointer(index,my)
            X.eq_flush()
        end)
    end
    X.label(x+20,y+h-90,'← → band   ↑ ↓ gain   Drag / Wheel: adjust   Enter: bypass   •   Gains persist; your other audio filters stay in place.',11,C.mute,7,EN,{x+20,y+h-94,x+w-20,y+h-72})
    X.label(x+20,y+h-69,X.language_text('プリアンプ','Preamp')..' '..tostring(prefs.eq_preamp)..' dB  /  '..X.ui_text('Automatic headroom')..' '..X.ui_text(prefs.eq_headroom=='yes' and 'ON' or 'OFF'),11,C.mute,7,EN,{x+20,y+h-72,x+w-20,y+h-48})
    soft(x+8,y+h-45,w-16,{{'有効',enabled and 'Bypass' or 'Enable',function() prefs.eq_enabled=enabled and 'no' or 'yes';X.eq_flush() end},
        {'音色','Preset',function()
            local index=1;for i,n in ipairs(X.eq_names) do if prefs.eq_preset==n then index=i end end
            X.eq_preset(X.eq_names[index%5+1])
        end},{'初期値','Flat',function() X.eq_preset('Flat') end},
        {'余裕','Headroom',function() prefs.eq_headroom=prefs.eq_headroom=='yes' and 'no' or 'yes';X.eq_flush() end},
        {'戻る','Back',back}})
end
