panel_pinned=false
function X.seek_at(x,final)
    local s=X.seek_geometry;if not s or s.duration<=0 then return end
    if X.watch_media and X.watch_media() then
        if final then X.watch_command() end
        return
    end
    local knob=s.knob or 0
    local value=clamp((x-s.x-knob/2)/math.max(1,s.w-knob),0,1)*s.duration
    X.seek_preview=value;dirty=true
    if s.jam then
        if final then X.jam_control('seek',value) end
        return
    end
    X.seek_target(value,final)
end
local cache_state_sample
local function native_prop(k)
    if X.obs_prop then return X.obs_prop(k,nil,mp.get_property_native) end
    return mp.get_property_native(k)
end
function X.timeline_thumb(time,x,y)
    if prefs.timeline_preview~='yes' or prefs.thumbnails~='yes' then return end
    local abs_p=X.timeline_media_key(gp('path'))
    if not abs_p or not native_prop('video-params') or X.audio_only then return end
    if X.timeline_sheet_start and (not X.timeline_sheet or X.timeline_sheet.media~=abs_p) then X.timeline_sheet_start() end
    if not X.timeline_sheet and abs_p:match('^https?://') then return end
    local sf,soff,sw0,sh0,sstr
    if X.timeline_sheet_frame then sf,soff,sw0,sh0,sstr=X.timeline_sheet_frame(abs_p,time) end
    if sf then
        X.timeline_hover_leave()
        X.thumbs[#X.thumbs+1]={item={path=abs_p,preview_time=time},path=sf,offset=soff,nw=sw0,nh=sh0,stride=sstr,direct=true,x=x,y=y+shift,w=144,h=81}
        rect(x-2,y-2,148,85,C.edge)
        return
    end
    rect(x-2,y-2,148,85,C.edge)
    local pending=X.timeline_hover_request(abs_p,time)
    txt(x+72,y+40,pending and 'LOADING' or 'NO PREVIEW',9,C.mute,5,EN)
end

local function transport_glyph(kind,cx,cy,col)
    local function r(dx,dy,w,h) rect(cx+dx,cy+dy,w,h,col) end
    local function tri(dx,pts) polygon(cx+dx,cy,pts,col) end
    if kind=='prev' then
        r(-11,-8,2,16); tri(-1,{-7,0,4,-8,4,8})
    elseif kind=='favorite' then
        local pts={};for i=0,9 do local a=-math.pi/2+i*math.pi/5;local r0=i%2==0 and 9 or 4;pts[#pts+1]=math.cos(a)*r0;pts[#pts+1]=math.sin(a)*r0 end;polygon(cx,cy,pts,col)
    elseif kind=='rew' then
        tri(-6,{-7,0,4,-8,4,8}); tri(5,{-7,0,4,-8,4,8})
    elseif kind=='play' then
        tri(1,{-7,-9,8,0,-7,9})
    elseif kind=='pause' then
        r(-6,-9,4,18); r(3,-9,4,18)
    elseif kind=='ff' then
        tri(-5,{4,0,-7,-8,-7,8}); tri(6,{4,0,-7,-8,-7,8})
    elseif kind=='next' then
        tri(-2,{4,0,-7,-8,-7,8}); r(9,-8,2,16)
    elseif kind=='subtitle' then
        r(-11,-8,22,2);r(-11,6,22,2);r(-11,-6,2,12);r(9,-6,2,12);r(-7,0,6,2);r(2,0,5,2);r(-7,3,14,2)
    elseif kind=='audio' then
        r(-11,-4,5,8);tri(-3,{-3,-4,5,-9,5,9,-3,4});r(5,-6,2,12);r(9,-9,2,18)
    elseif kind=='chapters' then
        for i=0,2 do r(-10,-7+i*7,3,3);r(-4,-7+i*7,14,2) end
    elseif kind=='windowed' then
        for _,dx in ipairs({-10,4}) do for _,dy in ipairs({-9,3}) do
            r(dx,dy+(dy<0 and 4 or 0),6,2)
            r(dx+(dx<0 and 4 or 0),dy,2,6)
        end end
    elseif kind=='fullscreen' then
        for _,dx in ipairs({-10,4}) do for _,dy in ipairs({-9,3}) do r(dx,dy,6,2);r(dx+(dx>0 and 4 or 0),dy,2,6) end end
    elseif kind=='info' then
        txt(cx,cy,'i',18,col,5,EN,nil,true)
    elseif kind=='bookmark' or kind=='bookmark-add' then
        polygon(cx,cy,{-7,-9,7,-9,7,9,0,4,-7,9},col)
        if kind=='bookmark-add' then rect(cx-1,cy-6,2,8,C.deep);rect(cx-4,cy-3,8,2,C.deep) end
    elseif kind=='exit' then
        r(-9,-9,2,18);r(-9,-9,12,2);r(-9,7,12,2);r(-3,-1,13,2);tri(6,{0,-6,6,0,0,6})
    elseif kind=='close' then
        r(-7,-7,14,14)
    end
end

function X.transport_button(id,x,y,w,h,kind,fn)
    local favorite=kind=='favorite' and X.favorite_current_active()
    local fg,_,sink=X.button_face(id,x,y,w,h,false,nil,nil,nil,fn and .32 or 0)
    if not fn then fg=C.mute end
    local icon_name=kind=='favorite' and (favorite and 'favorite-on' or 'favorite-off')
        or kind=='close' and 'transport-stop' or 'transport-'..kind
    local cx,cy=x+w/2,y+h/2+sink
    local size=X.control_icon_size(w,h,icon_name)
    if not X.ui_icon(icon_name,cx,cy,size,fg=='000000',fg) then
        transport_glyph(kind,cx,cy,fg)
    end
    if fn then hit(id,x,y,w,h,fn) end
end


local function header_button(id,x,y,w,h,j,e,fn,glyph,label_width)
    local fg,sub,sink=X.button_face(id,x,y,w,h,false,100)
    local first,second,face,other=names(j,e)
    local clip={x+3,y,x+w-3,y+h}
    local cx=x+w/2
    if glyph and label_width+29<=w and X.ui_icon(glyph,cx-(label_width+5)/2,y+h/2+sink,16,fg=='000000',fg) then
        cx=cx+10.5
    end
    if second and h>=20 then X.label(cx,y+h*.32+sink,first,11,fg,5,face,clip);X.label(cx,y+h*.76+sink,second,9,sub,5,other,clip)
    else X.label(cx,y+h/2+sink,first,11,fg,5,face,clip) end
    if fn then hit(id,x,y,w,h,fn) end
end

draw_panel=function()
    local h=X.playback_dock_height();local y=H-h
    local obs=X.obs_prop
    local duration,pos=gn('duration',0),X.timeline_position();local paused=obs and obs('pause',false,gb) or gb('pause',false)
    local guest,track,watch_pos,watch_duration
    if X.watch_media then guest,track,watch_pos,watch_duration=X.watch_media() end
    X.panel_hit_guest=guest and true or false
    local room=X.jam_room and X.jam_room()
    local watching=room and room.watch
    if guest then
        duration,pos=watch_duration or 0,watch_pos or 0
        paused=(guest.state or {}).status=='paused'
    elseif watching and room.role=='host' and X.watch_sync_paused then
        paused=X.watch_sync_paused(room)
    end
    local seekable=duration>0 and not guest
    local gap=8
    local narrow=X.narrow_playback;local lw=clamp(math.floor(W*.148+.5),narrow and 90 or 118,155);local lh=h-(narrow and 54 or 16)
    local show=X.timer_enabled();local opacity=clamp(tonumber(prefs.panel_opacity) or 100,0,100)
    local function panel_part(x0,y0,w0,h0)
        if h0<=0 or w0<=0 then return end
        X.playback_surface(x0,y0,w0,h0,C.panel,C.deep,opacity)
    end
    -- The header is a separate surface, using the exact same opacity as the dock.
    local old_shift=shift;shift=-old_shift
    local header_h=X.playback_header_height()
    X.playback_surface(0,0,W,header_h,C.panel,C.deep,opacity)
    rect(0,header_h-1,W,1,C.edge,X.alpha(opacity))
    local bw=math.min(108,math.max(52,math.floor((W-196)/4)));local bx=W-8-4*bw-18
    local title_right=bx-8
    if watching or X.jam_video_available() then
        local j,e=watching and 'ルーム' or '一緒に観る',watching and 'Room' or 'Watch Together'
        local first,second,face,other=names(j,e)
        local label_width=math.max(X.text_width(first,11,face),second and X.text_width(second,9,other) or 0)
        local ww=math.max(bw,math.ceil(label_width)+18)
        if bx-ww>=90 then ww=math.max(ww,math.ceil(label_width)+34) end
        ww=math.min(ww,bx-78)
        local wx=bx-6-ww
        header_button('panel-watch-together',wx,4,ww,header_h-8,j,e,function() X.jam_open(true) end,'watch-together',label_width)
        title_right=wx-8
    end
    local unavailable=guest and guest.state and guest.state.status=='unsupported'
    local missing=unavailable and X.language_text('ホストに動画または音楽ジャムへの切替を依頼してください','Ask the host to open a video or switch to a music Jam')
        or X.language_text('動画を待っています','Waiting for video')
    X.label(14,header_h/2,guest and (unavailable and missing or track and track.title or missing) or (X.tag_editor_live_title and X.tag_editor_live_title()) or gp('media-title','KAIRO'),15,C.pearl,4,'KAIRO_MEDIA',{12,0,title_right,header_h},false,true,opacity<60 and C.black or nil)
    header_button('panel-playlist',bx,4,bw,header_h-8,'キュー','Queue',function() set_mode(guest and 'watch-queue' or 'playlist') end)
    header_button('panel-bookmarks',bx+bw+6,4,bw,header_h-8,'しおり','Bookmarks',X.bookmark_open)
    header_button('panel-settings',bx+2*(bw+6),4,bw,header_h-8,'設定','Settings',function() set_mode('settings') end)
    header_button('panel-top-menu',bx+3*(bw+6),4,bw,header_h-8,'メニュー','Menu',home)
    shift=old_shift
    if show then
        X.playback_backing(y,h,9,y+8,lw,lh,opacity)
        local a,b,fg=X.timer_colors();local ta=X.timer_alpha()
        X.playback_surface(9,y+8,lw,lh,a,b,ta);rect(9,y+8,lw,1,C.pearl,X.alpha(ta))
        if ta<65 then fg=C.pearl end
        local outline=ta<65 and C.black or nil
        local status=names(paused and '一時停止' or '再生',paused and 'PAUSE' or 'PLAY')
        X.label(17,y+12,status,10,fg,7,EN,{15,y+10,9+lw-6,y+8+lh*.35},false,false,outline)
        X.timer_text(9+lw/2,y+8+lh*.49,clock(X.drag and X.seek_preview or pos),25,fg,5,{9,y+8,9+lw,y+8+lh},outline,lw-12)
        X.timer_text(9+lw-7,y+8+lh-5,'/ '..clock(duration),10,fg,3,nil,outline)
    else panel_part(0,y,W,h) end
    rect(0,y,W,1,C.edge,X.alpha(opacity))
    local tx=show and 9+lw+gap or 15;local tw=W-tx-15
    local outline=opacity<60 and C.black or nil
    local sy=y+(narrow and 16 or 24);local value=X.drag and X.seek_preview or pos
    if not show then X.timer_text(tx,y+5,clock(pos)..' / '..clock(duration),10,C.pearl,7,nil,outline) end
    local progress=clamp(value/math.max(1,duration),0,1)
    X.closed_track(tx,sy,tw,9,0,false)
    local cache={}
    if not guest then
        local now=X.frame_time or (mp and mp.get_time and mp.get_time())
        if not now or not cache_state_sample or cache_state_sample.path~=X.playing or now-cache_state_sample.at>=.25 then
            local val=mp.get_property_native('demuxer-cache-state') or {}
            if now then cache_state_sample={path=X.playing,at=now,value=val} end
            cache=val
        else
            cache=cache_state_sample.value
        end
    end
    for _,r in ipairs(cache['seekable-ranges'] or {}) do
        if duration>0 then
            local a=clamp((r.start or 0)/duration,0,1);local b=clamp((r['end'] or 0)/duration,0,1)
            rect(tx+2+(tw-4)*a,sy+2,(tw-4)*math.max(0,b-a),5,C.chrome)
        end
    end
    X.track_fill(tx,sy,tw,9,progress)
    local chapters
    if not guest and prefs.timeline_chapters=='yes' and duration>0 then
        chapters=native_prop('chapter-list') or {}
        for _,c in ipairs(chapters) do rect(tx+2+(tw-5)*clamp((c.time or 0)/duration,0,1),sy+2,1,5,C.mute) end
    end
    if not guest and prefs.timeline_bookmarks~='no' and duration>0 then for _,b in ipairs(X.bookmark_markers()) do rect(tx+2+(tw-5)*clamp(b.time/duration,0,1),sy+2,2,5,C.amber) end end
    if not guest and duration>0 then
        local la=native_prop('ab-loop-a')
        local lb=native_prop('ab-loop-b')
        if type(la)=='number' then
            local ax=tx+2+(tw-4)*clamp(la/duration,0,1)
            if type(lb)=='number' and lb>la then
                local bx=tx+2+(tw-4)*clamp(lb/duration,0,1)
                rect(ax,sy+1,math.max(2,bx-ax),7,C.jade,'44')
                rect(bx,sy-2,2,13,C.jade)
            end
            rect(ax,sy-2,2,13,C.jade)
        end
    end
    X.track_thumb(tx,sy,tw,9,progress)
    X.seek_geometry=seekable and {x=tx,w=tw,y=sy+shift,duration=duration} or nil
    if seekable then hit('seek',tx-5,sy-10,tw+10,26,function(x) X.seek_at(x,true) end) end
    if duration>0 and (X.drag or (mx>=tx-5 and mx<=tx+tw+5 and my>=sy+shift-10 and my<=sy+shift+16)) then
        local time=X.drag and X.seek_preview or clamp((mx-tx)/tw,0,1)*duration
        local px=clamp(mx-72,12,math.max(12,W-156))
        local py=y-132
        if not guest and prefs.timeline_preview=='yes' and prefs.thumbnails=='yes' then X.timeline_thumb(time,px,py) end
        local chapter=''
        if not guest then
            chapters=chapters or native_prop('chapter-list') or {}
            for _,c in ipairs(chapters) do if (c.time or 0)<=time then chapter=c.title or '' end end
        end
        X.playback_surface(px-3,y-44,150,40,C.chrome,C.deep,math.max(70,opacity))
        X.timer_text(px+72,y-31,string.format('%s.%03d',clock(time),math.floor((time%1)*1000)),11,C.pearl,5)
        if chapter~='' then X.label(px+72,y-15,chapter,10,C.mute,5,EN,{px,y-24,px+144,y-4},false,true) end
    else X.timeline_hover_leave() end

    -- One compact row: stacked volume/speed sliders, transport, contextual actions.
    local bottom_y=y+math.max(44,math.floor(h*.49));local bh=math.min(32,h-8-(bottom_y-y))
    local btn_w=math.min(34,math.max(22,math.floor((W-580)/12)));local space=4
    local actions_w=X.layout.extent(btn_w,8,space);local cluster_w=X.layout.extent(btn_w,5,space)
    local action_x=W-15-actions_w
    local cluster_x=math.floor((W-cluster_w)/2)
    local left_w=math.min(190,math.max(90,cluster_x-tx-16))
    if narrow then
        bottom_y=H-39;bh=31;btn_w=math.min(36,math.max(20,math.floor((W-75)/13)));space=3
        cluster_w=X.layout.extent(btn_w,5,space);actions_w=X.layout.extent(btn_w,8,space)
        cluster_x=9;action_x=W-9-actions_w
        X.panel_controls(tx,y+43,math.min(300,W-tx-20),true)
    else X.panel_controls(tx,bottom_y,left_w,true) end
    local step=tonumber(prefs.seek) or 5
    local controllable=not guest
    local function relative_seek(seconds)
        mp.commandv('seek',tostring(seconds),'relative','exact')
    end
    local function advance(direction)
        if watching then mp.commandv(direction<0 and 'playlist-prev' or 'playlist-next','force')
        else mp.commandv('add','chapter',direction) end
    end
    local buttons={{'prev','prev',controllable and function() advance(-1) end},
        {'rew','rew',seekable and function() relative_seek(-step) end},
        {'play',paused and 'play' or 'pause',controllable and function() X.transport_command('cycle pause') end},
        {'ff','ff',seekable and function() relative_seek(step) end},
        {'next','next',controllable and function() advance(1) end}}
    for i,b in ipairs(buttons) do X.transport_button('transport-'..b[1],cluster_x+(i-1)*(btn_w+space),bottom_y,btn_w,bh,b[2],b[3]) end
    local actions={{'audio','audio',function() set_mode('audio') end},{'subtitles','subtitle',function() set_mode('subtitles') end},{'chapters','chapters',not guest and function() set_mode('chapters') end},{'fullscreen',(obs and obs('fullscreen',false,gb) or gb('fullscreen',false)) and 'windowed' or 'fullscreen',function() X.toggle_fullscreen() end},{'info','info',function() set_mode('media-info') end},{'bookmark-add','bookmark-add',not guest and X.bookmark_quick},{'favorite','favorite',not guest and X.favorite_current},{'close','close',guest and X.jam_leave or X.close_media}}
    for i,b in ipairs(actions) do X.transport_button('panel-'..b[1],action_x+(i-1)*(btn_w+space),bottom_y,btn_w,bh,b[2],b[3]) end
    local hint
    local action_focus=hover_id or (input_mode=='keyboard' and X.collection_focus)
    if action_focus then
        local hints={['panel-bookmark-add']={'しおり追加','Add quick bookmark'},['panel-info']={'メディア情報','Media information'},['panel-audio']={'音声','Audio tracks'},['panel-subtitles']={'字幕','Subtitles'},['panel-chapters']={'チャプター','Chapters'},['panel-fullscreen']={'全画面','Fullscreen / Windowed'},['panel-favorite']={'お気に入り',X.favorite_current_active() and 'Remove favorite' or 'Add favorite'},['panel-close']={'再生終了','Close media'},['transport-prev']={'前のチャプター','Previous chapter'},['transport-next']={'次のチャプター','Next chapter'},['transport-rew']={'早戻し','-'..step..' s'},['transport-ff']={'早送り','+'..step..' s'},['transport-play']={paused and '再生' or '一時停止',paused and 'Play' or 'Pause'}}
        if watching then
            hints['transport-prev']={'前の動画','Previous video'}
            hints['transport-next']={'次の動画','Next video'}
        end
        if guest then hints['panel-close']={'ルームから退出','Leave room'} end
        hint=hints[action_focus]
    end
    local info_clip={tx+math.min(110,tw*.42),y,W-12,sy}
    if hint then X.label(W-15,y+4,X.language_text(hint[1],hint[2]),10,C.pearl,9,EN,info_clip,false,true,outline)
    elseif guest then
        local status=guest.offline and X.language_text('再接続中…','Reconnecting…')
            or X.language_text('ホストが再生を操作','Host controls playback')
        txt(W-15,y+5,status,10,C.pearl,9,EN,nil,false,false,outline)
    elseif watching and room.waiting_for_guest then
        txt(W-15,y+5,X.language_text('ゲストの準備待ち…','Waiting for guest…'),10,C.pearl,9,EN,nil,false,false,outline)
    elseif obs and obs('mute',false,gb) or gb('mute',false) then
        X.label(W-15,y+4,X.language_text('消音','Muted'),10,C.amber,9,EN,info_clip,false,true,outline)
    elseif duration>0 and not narrow then
        X.label(W-15,y+4,'−'..clock(math.max(0,duration-value)),10,C.mute,9,NUM,info_clip,false,true,outline)
    end
end
