-- Playback utilities use the same state, theme and input stack as the Matrix.
local function label(j,e) return X.language_text(j,e) end
local function val(v) if v==nil or v=='' then return '—' end; if type(v)=='boolean' then return v and label('はい','Yes') or label('いいえ','No') end;return tostring(v) end
local function metric(v,fmt) v=tonumber(v);return v and string.format(fmt,v) or '—' end
function X.track_summary(t)
    if not t then return label('なし','None') end
    local a={};for _,v in ipairs({t.lang or 'und',t.codec or '—',t['demux-channels'] or t['demux-channel-count'] or '',t['demux-samplerate'] and tostring(t['demux-samplerate'])..' Hz' or ''}) do if v~='' then a[#a+1]=tostring(v) end end
    if t.external then a[#a+1]=label('外部','External') end
    if t.forced then a[#a+1]=label('強制','Forced') end
    return table.concat(a,' / ')
end
function X.active_track(kind)
    local key=kind=='audio' and 'aid' or kind=='sub' and 'sid' or 'vid'
    local id=gp(key);for _,t in ipairs(mp.get_property_native('track-list') or {}) do if t.type==kind and (tostring(t.id)==id or (id=='auto' and t.selected)) then return t end end
end
local function standalone_audio()
    if X.visualizer_owned or gp('lavfi-complex','')~=''
        or (X.watch_native_guest and X.watch_native_guest()) then return false end
    if X.jam_room then
        local room,opening,watch_opening=X.jam_room()
        if room or opening or watch_opening then return false end
    end
    return true
end
local function current_local_audio_path()
    local p=gp('path','')
    if not idle() and X.media_loaded and p~='' and not p:match('^%a[%w+.-]*://')
        and standalone_audio() then return p end
end
function X.music_audio_off(p)
    return p and X.audio_only and current_local_audio_path()==p and gp('aid')=='no'
end
function X.restore_music_audio(p)
    if not X.music_audio_off(p) then return false end
    if not mp.set_property('file-local-options/aid','auto') or gp('aid')=='no' then
        toast('Could not restore audio track');return false
    end
    dirty=true
    return true
end
function X.audio_track_rows()
    if idle() then
        local rows={}
        if gp('aid')=='no' and standalone_audio() then
            rows[#rows+1]={title=label('音声を有効にする','Restore audio'),raw_title=true,
                sub=label('次の再生から音声トラックを自動選択','Automatically select audio when opening media'),fn=function()
                    if idle() and gp('aid')=='no' and standalone_audio() then setopt('aid','auto');dirty=true end
                end}
        end
        rows[#rows+1]={title=label('音声トラックなし','No audio tracks detected'),raw_title=true,sub='',fn=function() end}
        return rows
    end
    local local_path=current_local_audio_path()
    local rows={{title='Disabled',sub=label('音声なし','No audio'),value=gp('aid')=='no' and 'SELECTED' or '',fn=function()
        if local_path and current_local_audio_path()~=local_path then return end
        local property=local_path and 'file-local-options/aid' or 'aid'
        if setopt(property,'no') then X.return_to_playback_panel() end;dirty=true
    end}}
    for _,t in ipairs(mp.get_property_native('track-list') or {}) do if t.type=='audio' then local id=t.id;rows[#rows+1]={title=t.title or label('音声 '..id,'Audio '..id),raw_title=true,sub=X.track_summary(t),value=(gp('aid')==tostring(id) or (gp('aid')=='auto' and t.selected)) and 'SELECTED' or tostring(id),fn=function() if setopt('aid',id) then X.return_to_playback_panel() end;dirty=true end} end end
    if #rows==1 then rows[#rows+1]={title=label('音声トラックなし','No audio tracks detected'),raw_title=true,sub='',fn=function() end} end
    return rows
end
function X.media_info_rows()
    local r={};local section=label('ファイル','File');local function row(j,e,v) r[#r+1]={title=e,j=j,sub=val(v),section=section,raw_title=false,fn=function() end} end
    if idle() then row('メディアがありません','No media loaded',label('ファイルを開いてください','Open a file to inspect its properties.'));return r end
    local guest,track,position,duration
    if X.watch_media then guest,track,position,duration=X.watch_media() end
    local v=mp.get_property_native('video-params') or {};local a=mp.get_property_native('audio-params') or {};local out=mp.get_property_native('audio-out-params') or {}
    local file=guest and track and track.title or gp('filename',gp('media-title'))
    local p=not guest and gp('path') or nil
    local location=X.soulseek_cache_label and X.soulseek_cache_label(p,file)
    if not guest and X.soulseek_cache_label then
        local _,safe=X.soulseek_cache_label(file)
        file=safe or file
    end
    row('ファイル名','File name',file)
    row('場所','Location',guest and label('一緒に観るルーム','Watch Together room') or location or p)
    row('形式','Container',gp('file-format'))
    if not guest then row('容量','File size',metric(gn('file-size') and gn('file-size')/1048576,'%.2f MiB')) end
    local media_duration=guest and duration or gn('duration')
    row('長さ','Duration',media_duration and media_duration>0 and clock(media_duration) or nil)
    section=label('映像','Video');row('映像解像度','Video resolution',v.w and v.h and (v.w..' x '..v.h));row('映像コーデック','Video codec',gp('video-codec'));row('フレームレート','Source FPS',metric(gn('container-fps'),'%.3f FPS'));row('画素形式','Pixel format',v.pixelformat);row('ビット深度','Bit depth',v['plane-depth'] and tostring(v['plane-depth'])..' bit');row('色域','Color primaries',v.primaries);row('色行列','Color matrix',v.colormatrix);row('伝達特性','Transfer function',v.gamma);local gamma=v.gamma;row('ダイナミックレンジ','Dynamic range',gamma=='pq' and 'HDR (PQ)' or gamma=='hlg' and 'HDR (HLG)' or ({['bt.1886']='SDR (BT.1886)',srgb='SDR (sRGB)',['bt.709']='SDR (BT.709)',gamma22='SDR (gamma 2.2)',gamma28='SDR (gamma 2.8)'})[gamma or '']);row('色範囲','Color range',v.levels);row('映像ビットレート','Video bitrate',metric(gn('video-bitrate') and gn('video-bitrate')/1000000,'%.2f Mbps'))
    section=label('音声','Audio');row('音声コーデック','Audio codec',gp('audio-codec-name'));row('音声形式','Audio format',a.format);row('チャンネル','Channels',a.channels or a['channel-count']);row('サンプルレート','Sample rate',metric(a.samplerate,'%.0f Hz'));row('出力形式','Audio output',out.format and (out.format..' / '..val(out.channels)..' / '..val(out.samplerate)..' Hz') or gp('current-ao'));row('音声ビットレート','Audio bitrate',metric(gn('audio-bitrate') and gn('audio-bitrate')/1000,'%.0f kbps'))
    section=label('描画','Rendering');row('復号','Hardware decoding',gp('hwdec-current'));row('描画','Renderer',gp('current-vo'));row('拡大処理','Upscaling',gp('scale'));row('縮小処理','Downscaling',gp('dscale'));row('色差補間','Chroma scaling',gp('cscale'));row('映像同期','Video sync',gp('video-sync'));row('表示周波数','Display FPS',metric(gn('display-fps'),'%.3f Hz'));row('フレーム落ち','Dropped frames',gn('frame-drop-count'));row('復号フレーム落ち','Decoder dropped frames',gn('decoder-frame-drop-count'));row('音声映像同期','A/V sync',metric(gn('avsync'),'%+.3f s'))
    section=label('処理','Processing')
    if X.processing_status then
        local processing=X.processing_status()
        row('処理状態','Processing state',X.ui_text(X.processing_status_label()))
        row('処理の詳細','Processing details',X.ui_text(processing.reason))
    end
    for _,spec in ipairs({{'glsl-shaders','Shader','シェーダー'},{'vf','Video filter','映像フィルター'},{'af','Audio filter','音声フィルター'}}) do local items=mp.get_property_native(spec[1]) or {};row(spec[3],spec[2]..' count',#items);for i,t in ipairs(items) do local name=type(t)=='table' and ((t.label and t.label..' / ' or '')..val(t.name)) or tostring(t);row(spec[3]..' '..i,spec[2]..' '..i,name) end end
    section=label('トラック','Tracks');for _,t in ipairs(mp.get_property_native('track-list') or {}) do row('トラック '..t.id,'Track '..t.type..' '..t.id,((t.selected or (X.active_track(t.type) or {}).id==t.id) and ('['..label('選択中','Selected')..'] ') or '')..(t.title and t.title..' / ' or '')..X.track_summary(t)) end
    return r
end
function X.draw_media_info()
    local data=X.media_info_rows()
    local count=X.list_capacity()
    local w,h=X.menu_size(980,140+math.min(count,#data)*26,780)
    local x,y=frame(w,h,'メディア情報','MEDIA INFORMATION')
    local top=idle() and 57 or 88
    local visible=math.max(1,math.min(count,#data))
    local rh=X.layout.span(h-top-56,visible,0)
    local capacity=count
    local first={}
    local tabs={}
    local sections={{'ファイル','File'},{'映像','Video'},{'音声','Audio'},{'描画','Rendering'},{'処理','Processing'},{'トラック','Tracks'}}
    for i,row in ipairs(data) do first[row.section]=first[row.section] or i end
    for _,section in ipairs(sections) do
        local index=first[label(section[1],section[2])]
        if index and not idle() then
            tabs[#tabs+1]={name=data[index].section,jump=function()
                sel=index;offset=math.min(index-1,math.max(0,#data-capacity));dirty=true
            end}
        end
    end
    sel=clamp(sel,1,math.max(1,#data))
    offset=clamp(offset,0,math.max(0,#data-capacity))
    if input_mode=='keyboard' then X.scroll_selection(#data,capacity) end
    local cw=w-32
    local body=rh*visible
    X.list_geometry={x=x+10,y=y+top,w=w-20,h=body}
    local current=data[sel] and data[sel].section
    for k,tab in ipairs(tabs) do
        local bx,bw=X.layout.cell(x+12,w-24,#tabs,3,k-1)
        local id='info-section'..k
        local active=tab.name==current
        local a=tween(id,focused(id,false) and 1 or 0)
        local dy=X.press_feedback(id)>.35 and 1 or 0
        local top=mix(C.panel,C.chrome,.52+.21*a)
        local bottom=mix(C.panel,C.chrome,.17+.21*a)
        if active then top,bottom=mix(top,C.jade,.42),mix(bottom,C.jade,.31) end
        bevel(bx,y+51+dy,bw,28-dy,top,bottom,active and 'satin' or 'compact')
        local light,base=X.layout.surface(top,bottom)
        local ink=X.legible(mix(light,base,X.layout.surface_position(.5,28)))
        X.label(bx+bw/2,y+65+dy,tab.name,12,ink,5,EN,{bx+3,y+51,bx+bw-3,y+79},false,true)
        hit(id,bx,y+51,bw,28,tab.jump)
    end
    bevel(x+10,y+top-3,w-20,body+6,C.panel,C.deep,'compact_inset')
    for j=1,capacity do
        local i=offset+j
        local row=data[i]
        if row then
            local bx=x+12
            local by=y+top+(j-1)*rh
            local center=by+rh/2
            local split=bx+math.floor(cw*.37)
            local active=focused('info-row'..i,sel==i)
            local bg=active and mix(C.deep,C.chrome,.43) or mix(C.deep,C.panel,j%2==0 and .47 or .16)
            local ink=X.legible(bg)
            local key=label(row.j,row.title)
            local heading=i>1 and data[i-1].section~=row.section
            if heading then
                bg=mix(bg,C.chrome,.2)
                ink=X.legible(bg)
            end
            rect(bx,by,cw,rh,bg)
            X.label(bx+12,center,key,13,mix(ink,bg,.19),4,EN,{bx+8,by,split-8,by+rh},false,true)
            X.label(split,center,row.sub,14,ink,4,'KAIRO_MEDIA_EN',{split-2,by,bx+cw-7,by+rh},false,true)
            hit('info-row'..i,bx,by,cw,rh,function() sel=i;dirty=true end,i)
        end
    end
    X.scrollbar('scroll-list',x,x+w-10,y+top,body,#data,capacity,offset,function(v)
        offset=v;sel=clamp(sel,offset+1,math.min(#data,offset+capacity))
    end)
    X.role_soft(x+10,y+h-42,math.min(w*.32,176),{{'戻る','Back',back,false,'nav'}})
    if not idle() then
        X.label(x+w-16,y+h-25,data[1].sub,12,C.mute,6,'KAIRO_MEDIA_EN',{x+math.min(w*.32,176)+20,y+h-45,x+w-12,y+h-6},false,true)
    end
end
-- Event-based OSD, independent of the playback dock. Do not announce initial observer values.
X.osd_seen={};X.osd_event=nil
function X.osd_policy()
    if prefs.osd_enabled=='yes' and not idle() then if X.osd_original==nil then local old=gp('osd-level');if old~=nil and mp.set_property('osd-level','0') then X.osd_original=old end end
    else if X.osd_original~=nil then if gp('osd-level')=='0' then mp.set_property('osd-level',X.osd_original) end;X.osd_original=nil end;X.osd_event=nil;dirty=true end
end
function X.osd_emit(j,e,value,progress)
    if prefs.osd_enabled~='yes' or idle() then return end
    X.osd_event={kind=e,title=label(j,e),value=tostring(value or ''),progress=progress,expires=mp.get_time()+clamp(tonumber(prefs.osd_duration) or 1500,500,5000)/1000};dirty=true;if X.wake then X.wake('background') end
end
function X.osd_observe(k,v)
    local prev=X.osd_seen[k];X.osd_seen[k]=v;if prev==nil or prev==v or v==nil or not X.media_loaded or mp.get_time()<(X.osd_ready_at or 0) then return end
    if k=='volume' then X.osd_emit('音量','Volume',metric(v,'%.0f'),clamp((tonumber(v) or 0)/math.max(1,gn('volume-max',100)),0,1))
    elseif k=='mute' then X.osd_emit('消音','Mute',v and label('オン','On') or label('オフ','Off'))
    elseif k=='speed' then X.osd_emit('再生速度','Speed',metric(v,'%.2fx'))
    elseif k=='pause' then X.osd_emit('再生状態','Playback',v and label('一時停止','Paused') or label('再生','Playing'))
    elseif k=='aid' or k=='sid' then X.osd_emit(k=='aid' and '音声' or '字幕',k=='aid' and 'Audio' or 'Subtitles',X.track_summary(X.active_track(k=='aid' and 'audio' or 'sub')))
    elseif k=='chapter' then local n=tonumber(v);local ch=n and (mp.get_property_native('chapter-list') or {})[n+1];if ch then X.osd_emit('チャプター','Chapter',ch.title or tostring(n+1)) end
    elseif k=='audio-delay' or k=='sub-delay' then X.osd_emit(k=='audio-delay' and '音声同期' or '字幕同期',k=='audio-delay' and 'Audio delay' or 'Subtitle delay',metric(v,'%+.3f s')) end
end
function X.capture_media()
    local capture=prefs.capture or 'subtitles'
    if idle() then toast(X.language_text('キャプチャする動画を開いてください','Open a video to take a screenshot'));return end
    mp.command_native_async({'screenshot',capture},function(ok,_,err)
        if not ok then
            toast(X.language_text('画面の保存に失敗しました','Screenshot failed')..' · '..tostring(err or ''))
            return
        end
        local message=X.language_text('画面を保存しました','Screenshot saved')
        if prefs.osd_enabled=='yes' and (mode=='clean' or mode=='panel' or mode=='music') then
            X.osd_emit('画面保存','Screenshot',message)
        else
            toast(message)
        end
    end)
end
function X.notice_outline(x,y,w,h)
    X.mask_osd_images(x-1,y-1,w+2,h+2)
    local function ring(left,top,width,height,stroke,color)
        rect(left,top,width,stroke,color)
        rect(left,top+height-stroke,width,stroke,color)
        rect(left,top+stroke,stroke,height-2*stroke,color)
        rect(left+width-stroke,top+stroke,stroke,height-2*stroke,color)
    end
    ring(x-1,y-1,w+2,h+2,1,mix(C.deep,'101214',.42))
    ring(x,y,w,h,1,mix(C.edge,C.pearl,.26))
end
local function osd_bounds(now)
    local n=X.osd_event;if not n or now>=n.expires or prefs.osd_enabled~='yes' or (mode~='clean' and mode~='panel' and mode~='music') or perf_report then return end
    local w=math.min(258,W-24);local h=n.progress and 64 or 50;local x=(W-w)/2;local y=mode=='panel' and X.playback_header_height()+12 or (mode=='music' and 66 or 14)
    if prefs.osd_position=='Top right' then x=W-w-12 elseif prefs.osd_position=='Bottom center' then y=H-h-14-(mode=='panel' and X.playback_dock_height() or 0) elseif prefs.osd_position=='Center' then y=(H-h)/2 end
    if mode=='music' and X.music_geometry then
        local g=X.music_geometry();local ax,ay,as=g.pad,g.top,g.art
        if prefs.osd_position=='Bottom center' then y=math.max(12,H-h-14-g.dock) end
        local function overlap(a,b) return a<ax+as and a+w>ax and b<ay+as and b+h>ay end
        if overlap(x,y) then
            local right=ax+as+8
            if right+w<=W-12 then x=right else y=math.min(H-h-12,ay+as+8) end
        end
    end
    return x,y,w,h
end
-- Native visuals are composed above the ASS layer. Fall back to the inline
-- bars beneath an intersecting OSD, including its one-pixel outline.
function X.osd_covers_meter(left,middle)
    if notice or not X.osd_event then return false end
    local x,y,w,h=osd_bounds(mp.get_time())
    return x and left<x+w+2 and left+10>x-2 and middle-7<y+h+2 and middle+7>y-2
end
function X.osd_draw(now)
    local x,y,w,h=osd_bounds(now)
    if not x then return end
    local n=X.osd_event
    local opacity=clamp(tonumber(prefs.osd_opacity) or 90,30,100)
    local surface=mix(C.deep,C.chrome,.18)
    X.notice_outline(x,y,w,h)
    rect(x+1,y+1,w-2,h-2,surface,mode=='music' and '00' or X.alpha(opacity))
    local ink=X.legible(surface)
    local icons={Volume='audio',Mute='audio',Audio='audio',Subtitles='subtitle',Chapter='chapters',Seek='ff'};local k=icons[n.kind];if n.kind=='Playback' then k=gb('pause',false) and 'pause' or 'play' end;local left=x+10;if k and X.ui_icon('transport-'..k,x+18,y+12,16,false) then left=x+31 end;txt(left,y+5,n.title,11,ink,7,EN,{x+8,y,x+w-8,y+20},false,true,opacity<65 and C.black or nil);txt(x+w/2,y+30,n.value,15,ink,5,EN,{x+8,y+20,x+w-8,y+45},false,true,opacity<65 and C.black or nil);if n.progress then X.closed_track(x+10,y+h-13,w-20,7,n.progress,false) end
end
