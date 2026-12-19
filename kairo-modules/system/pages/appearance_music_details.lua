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
    local file=gp('path','')
    local tags=X.music_tags()
    local media=X.cd_tags and X.cd_tags(file) or X.media_server_metadata and X.media_server_metadata(file) or {}
    local rows={}
    local function field(label,...)
        local value
        for i=1,select('#',...) do
            local candidate=select(i,...)
            if candidate and tostring(candidate):find('%S') then value=tostring(candidate);break end
        end
        rows[#rows+1]={title=label,sub=value or '—',fn=function() end}
    end
    local title=(X.tag_editor_live_title and X.tag_editor_live_title()) or gp('media-title','')
    field('Title',tags.title,not title:find('://',1,true) and title,not file:find('://',1,true) and gp('filename/no-ext',''))
    field('Artist',tags.artist,tags.album_artist,tags.albumartist)
    field('Album',tags.album)
    field('Year / date',tags.date,tags.year)
    field('Track number',tags.track,tags.tracknumber,media.track)
    field('Disc number',tags.disc,tags.discnumber,media.disc)
    field('Genre',tags.genre)
    field('Composer',tags.composer)
    return rows
end

local function playback_format(guest,duration)
    local parts={}
    if not guest then
        local codec=gp('audio-codec-name','')
        if codec~='' then parts[#parts+1]=codec:upper() end
        local rate=gn('audio-params/samplerate',0)
        if rate>0 then parts[#parts+1]=('%g kHz'):format(rate/1000) end
        local channels=gp('audio-params/hr-channels','')
        if channels~='' then parts[#parts+1]=channels end
    end
    if duration and duration>0 then parts[#parts+1]=clock(duration) end
    return table.concat(parts,'  ·  ')
end

function X.draw_music_details()
    local guest,track,_,duration=X.jam_music_media()
    local loaded=guest and track~=nil or not guest and not idle() and X.audio_only
    local w,h=X.layout.dialog(750,loaded and 384 or 272,loaded and 620 or 310)
    local x,y=frame(w,h,'楽曲情報','MUSIC DETAILS')
    local left,top,width=x+16,y+56,w-32
    local footer=y+h-48
    local height=footer-top-12
    if not loaded then
        X.empty_pane(left,top,width,height,'music',X.language_text('楽曲を選択','Choose a track'))
        local actions={{'戻る','Back',back}}
        if not guest then actions[2]={'ファイル','Open media',function() open_media() end,icon='file'} end
        soft(left,footer,width,actions)
        return
    end
    local rows=X.music_details_rows()
    local info={}
    for i=3,#rows do
        if rows[i].sub~='—' and rows[i].title~='Duration' then info[#info+1]=rows[i] end
    end
    local stacked=width<490 and height>=350
    local size=math.floor(stacked and math.min(width*.68,height*.42,212) or math.min(width*.36,height))
    local ax=stacked and math.floor(x+(w-size)/2) or left
    local ay=stacked and top or top+math.floor((height-size)/2)
    -- Leave a one-unit gutter around the native bitmap for fractional scaling.
    rect(ax-2,ay-2,size+4,1,C.edge);rect(ax-2,ay+size+1,size+4,1,C.edge)
    rect(ax-2,ay-1,1,size+2,C.edge);rect(ax+size+1,ay-1,1,size+2,C.edge)
    rect(ax,ay,size,size,C.deep)
    if not X.draw_music_art(guest,not guest and gp('path') or nil,ax,ay,size) then
        icon(ax+size/2,ay+size/2,'music',C.chrome,C.deep,math.min(80,size*.48))
    end
    local tx=stacked and left or left+size+20
    local tw=left+width-tx
    local ty=stacked and top+size+12 or top
    local available=footer-12-ty
    local head=math.min(86,math.max(58,available-#info*27))
    local pitch=math.min(33,(available-head)/math.max(1,#info))
    ty=ty+math.floor((available-head-pitch*#info)/2)
    local status=guest and X.jam_status_text(guest) or gb('pause',false) and X.language_text('一時停止','PAUSED') or X.language_text('再生中','NOW PLAYING')
    local function line(text,center,sz,color,font,lo,hi)
        X.label(tx,ty+head*center,text,sz,color,4,font,{tx,ty+head*lo,tx+tw,ty+head*hi},false,true)
    end
    line(status,.12,11,C.jade,EN,0,.25)
    line(rows[1].sub=='—' and X.ui_text('Music') or rows[1].sub,.46,math.min(23,head*.29),C.pearl,'KAIRO_MEDIA',.25,.67)
    line(rows[2].sub=='—' and X.language_text('不明なアーティスト','Unknown artist') or rows[2].sub,.81,15,C.pearl,'KAIRO_MEDIA',.67,1)
    local split=tx+math.min(122,tw*.36)
    for i,row in ipairs(info) do
        local ry=ty+head+(i-1)*pitch
        if i==1 then X.divider(tx,ry,tw) end
        X.label(tx,ry+pitch/2,X.ui_text(row.title),12,C.mute,4,EN,{tx,ry,split-6,ry+pitch},false,true)
        X.label(split,ry+pitch/2,row.sub,14,C.pearl,4,'KAIRO_MEDIA',{split,ry,tx+tw,ry+pitch},false,true)
    end
    local bw=math.min(164,math.floor(width*.32))
    soft(left,footer,bw,{{'戻る','Back',back}})
    local summary=playback_format(guest,guest and duration or (not guest and gn('duration',0)))
    X.label(left+width,footer+18,summary,13,C.jade,6,EN,{left+bw+10,footer,left+width,footer+36},false,true)
end
