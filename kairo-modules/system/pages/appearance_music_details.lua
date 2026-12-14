function X.draw_theme_preview(x,y,w,h)
    rect(x,y,w,h,C.deep);rect(x,y,w,1,C.edge)
    local f=math.min(1,math.max(.6,(h-8)/315))
    local function py(v) return y+v*f end
    pair(x+10,py(9),'プレビュー','LIVE PREVIEW',13*f,C.pearl,C.mute)
    local bx,by=x+12,py(61)
    bevel(bx,by,w-24,108*f,C.chrome,C.deep,1)
    local icon_y=by+35*f
    local size=math.min(tonumber(prefs.icon_size) or 40,36*f)
    if not X.ui_icon('music',x+w/2,icon_y,size,false,C.jade) then
        icon(x+w/2,icon_y,'music',C.jade,C.chrome,size)
    end
    pair(x+w/2,by+64*f,'音楽','Music',14*f,C.pearl,C.mute,8,{bx,by,bx+w-24,by+108*f})
    if X.timer_enabled() then
        local a,b,fg=X.timer_colors();local opacity=X.timer_alpha()
        X.playback_surface(x+12,py(187),w-24,47*f,a,b,opacity)
        rect(x+12,py(187),w-24,1,C.pearl,X.alpha(opacity))
        X.timer_text(x+w/2,py(210),'06:43',24*f,opacity<65 and C.pearl or fg,5,{x+12,py(187),x+w-12,py(234)},opacity<65 and C.black or nil,w-36)
    else
        rect(x+12,py(187),w-24,47*f,C.panel)
        txt(x+w/2,py(210),X.language_text('時間表示なし','Timer hidden'),12*f,C.mute,5,EN)
    end
    X.palette_swatches(x+12,py(251),18*f)
    txt(x+12,py(278),prefs.color_theme=='Sync to wallpaper' and X.ui_text(prefs.color_theme) or prefs.color_theme,12*f,C.jade,7,EN,{x+10,py(276),x+w-10,py(298)})
    txt(x+12,py(298),prefs.icon_style,10*f,C.mute,7,EN,{x+10,py(292),x+w-10,y+h-4})
end
function X.music_details_rows()
    local guest,track,_,duration=X.jam_music_media()
    if guest then
        track=track or {}
        local rows={}
        for _,spec in ipairs({{'title','Title'},{'artist','Artist'},{'album','Album'}}) do
            rows[#rows+1]={title=spec[2],sub=track[spec[1]] or '—',fn=function() end}
        end
        rows[#rows+1]={title='Duration',sub=duration and duration>0 and clock(duration) or '—',fn=function() end}
        return rows
    end
    local raw=mp.get_property_native('metadata') or {}
    local tags={};for k,v in pairs(raw) do tags[tostring(k):lower()]=tostring(v) end
    local rows={}
    for _,spec in ipairs({{'title','Title'},{'artist','Artist'},{'album','Album'},{'date','Year / date'},{'track','Track number'},{'disc','Disc number'},{'genre','Genre'},{'composer','Composer'}}) do
        local value=tags[spec[1]] or (spec[1]=='date' and tags.year) or '—'
        rows[#rows+1]={title=spec[2],sub=value,fn=function() end}
    end
    return rows
end

