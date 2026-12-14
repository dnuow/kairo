function X.alpha(opacity)
    return string.format('%02X',math.floor((100-clamp(tonumber(opacity) or 100,0,100))*2.55+.5))
end
function X.motion_ms()
    if prefs.motion_style=='Instant' then return 0 end
    return tonumber(prefs.motion) or 180
end
function X.material(top,bottom)
    if prefs.material=='Matte' then local mid=mix(top,bottom,.5);return mix(mid,top,.15),mix(mid,bottom,.15) end
    if prefs.material=='Glass' then return mix(top,C.pearl,.17),mix(bottom,top,.23) end
    return top,bottom
end
function X.timer_enabled()
    return prefs.timer_visible~='no'
end
function X.timer_colors()
    if prefs.timer_style=='Recessed' then return C.deep,C.panel,C.pearl end
    if prefs.timer_style=='Glass' then return mix(C.lcd,C.pearl,.24),mix(C.lcd,C.chrome,.48),C.ink end
    return C.lcd,mix(C.lcd,C.chrome,.48),C.ink
end
function X.timer_alpha()
    return clamp(tonumber(prefs.panel_opacity) or 100,0,100)
end
function X.swatch(x,y,w,h,c,raw)
    rect(x,y,w,h,C.mute);rect(x+1,y+1,w-2,h-2,raw and "!"..c or c)
end
function X.palette_swatches(x,y,size,theme)
    if theme=='Sync to wallpaper' and not X.wallpaper_colors then return end
    if theme=='Random' and prefs.color_theme~='Random' then return end
    if not theme then for i,c in ipairs({C.bg,C.panel,C.jade,C.pearl}) do X.swatch(x+(i-1)*(size+2),y,size,size,c) end;return end
    local colors=X.palette_colors(theme)
    for i,k in ipairs({'bg','panel','jade','pearl'}) do X.swatch(x+(i-1)*(size+2),y,size,size,colors[k],true) end
end
