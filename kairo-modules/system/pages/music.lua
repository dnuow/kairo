function X.music_back()
    local top=X.ui_stack and X.ui_stack[#X.ui_stack]
    if top and top.mode~='clean' and top.mode~='panel' and top.mode~='music' and top.mode~='music-visualizer' then if X.ui_back() then return end end
    home()
end
function X.music_geometry()
    local pad=12;local top=58;local dock=math.floor(math.min(122,math.max(112,H*.18))+.5);local bottom=H-dock-10
    local vertical=W/H<1.30;local body=math.max(80,bottom-top);local left=vertical and W-2*pad or math.floor((W-3*pad)*.49)
    local art=math.floor(math.min(vertical and left*.40 or left*.46,body*.52,260));local infoh=math.max(art,vertical and 112 or 126)
    local qx=vertical and pad or pad+left+pad;local qy=vertical and top+infoh+12 or top;local qw=vertical and left or W-qx-pad
    local tabs_y=vertical and qy or nil
    if vertical then qy=qy+32 end
    local available=bottom-qy
    local lyricH=vertical and clamp(math.floor(available*.28),60,154) or math.max(32,bottom-top-infoh-12)
    local ly=vertical and bottom-lyricH or top+infoh+12
    local visualizer_bottom=bottom
    local vh=math.min(180,math.floor(qw/4),math.floor(available*.38),visualizer_bottom-qy-25-8-64)
    local vis=vh>=32 and prefs.visualizer~='Off' and X.visualizer_owned~=nil and not idle()
    local vy=visualizer_bottom-vh
    local qe=vis and vy-25-8 or bottom
    if vertical then ly=qy;lyricH=qe-qy end
    local viewport=vis and {x=qx+1,y=vy+1,w=qw-2,h=vh-2}
    return {tabs_y=tabs_y,pad=pad,top=top,bottom=bottom,dock=dock,left=left,art=art,infoh=infoh,qx=qx,qy=qy,qw=qw,qe=qe,
        ly=ly,lh=lyricH,viewport=viewport,vx=qx,vy=vy,vw=qw,vh=vh}
end
function X.music_tags()
    local now=mp.get_time();local p=gp('path','');local cache=X.music_tag_cache
    if cache and cache.path==p and now-cache.at<.5 then return cache.tags end
    local t={};for k,v in pairs(mp.get_property_native('metadata') or {}) do t[tostring(k):lower()]=tostring(v) end
    X.music_tag_cache={path=p,at=now,tags=t};return t
end
local function utf8_codes(s)
    local a={};local i=1
    while i<=#s do
        local b=s:byte(i);local n,v,min=1,b,0
        if b>=194 and b<=223 then n,v,min=2,b-192,128 elseif b>=224 and b<=239 then n,v,min=3,b-224,2048 elseif b>=240 and b<=244 then n,v,min=4,b-240,65536 elseif b>=128 then return nil end
        if i+n-1>#s then return nil end
        for j=1,n-1 do local c=s:byte(i+j);if c<128 or c>191 then return nil end;v=v*64+c-128 end
        if v<min or v>1114111 or (v>=55296 and v<=57343) then return nil end
        a[#a+1]=v;i=i+n
    end
    return a
end
local function utf8_char(v)
    if v<128 then return string.char(v) elseif v<2048 then return string.char(192+math.floor(v/64),128+v%64) elseif v<65536 then return string.char(224+math.floor(v/4096),128+math.floor(v/64)%64,128+v%64) end
    return string.char(240+math.floor(v/262144),128+math.floor(v/4096)%64,128+math.floor(v/64)%64,128+v%64)
end
local win1252={[8364]=128,[8218]=130,[402]=131,[8222]=132,[8230]=133,[8224]=134,[8225]=135,[710]=136,[8240]=137,[352]=138,[8249]=139,[338]=140,[381]=142,[8216]=145,[8217]=146,[8220]=147,[8221]=148,[8226]=149,[8211]=150,[8212]=151,[732]=152,[8482]=153,[353]=154,[8250]=155,[339]=156,[382]=158,[376]=159}
function X.normalize_lyrics(s)
    s=tostring(s or '')
    if s:sub(1,2)=='\255\254' or s:sub(1,2)=='\254\255' then
        local le=s:byte(1)==255;local a={};local i=3
        local function unit(k) local x,y=s:byte(k,k+1);return le and x+y*256 or x*256+y end
        while i+1<=#s do local v=unit(i);i=i+2;if v>=55296 and v<=56319 and i+1<=#s then local l=unit(i);if l>=56320 and l<=57343 then v=65536+(v-55296)*1024+l-56320;i=i+2 end end;if v>=55296 and v<=57343 then v=65533 end;a[#a+1]=utf8_char(v) end
        s=table.concat(a)
    end
    s=s:gsub('^\239\187\191','')
    local c=utf8_codes(s);if not c then return s end
    local a={};local suspicious=false
    for _,v in ipairs(c) do local b=v<=255 and v or win1252[v];if not b then return s end;a[#a+1]=string.char(b);if v==227 or v==228 or v==229 or v==230 or v==231 or v==232 or v==233 then suspicious=true end end
    if suspicious then local candidate=table.concat(a);local decoded=utf8_codes(candidate);if decoded then for _,v in ipairs(decoded) do if (v>=12352 and v<=12543) or (v>=13312 and v<=40959) then return candidate end end end end
    return s
end
function X.parse_lrc(s)
    s=X.normalize_lyrics(s)
    local timed,plain={},{};local delay=tonumber(s:match('%[offset:([%+%-]?%d+)%]')) or 0
    for line in s:gmatch('[^\r\n]+') do
        local text=line:gsub('^\239\187\191',''):gsub('%[%d+:%d+%.?%d*%]','');local found=false
        for m,sec in line:gmatch('%[(%d+):(%d+%.?%d*)%]') do timed[#timed+1]={time=math.max(0,tonumber(m)*60+tonumber(sec)+delay/1000),text=text};found=true end
        if not found and not line:match('^%[%a+:') and text~='' then plain[#plain+1]={text=text} end
    end
    table.sort(timed,function(a,b)return a.time<b.time end);return #timed>0 and timed or plain,#timed>0
end
function X.music_lyrics(p)
    if X.lyric_path~=p then
        X.lyric_path=p;X.lyric_lines={};X.lyric_timed=false;X.lyric_scroll=0;X.lyric_manual=false;X.music_lyric_geometry=nil;X.remote_lyric_text=nil
        if p and not p:match('^%a[%w+.-]*://') then
            local stem=p:gsub('%.[^%.\\/]+$','');for _,ext in ipairs({'.lrc','.txt'}) do
                local f=io.open(stem..ext,'rb');if f then local s=f:read(262144) or '';f:close();X.lyric_lines,X.lyric_timed=X.parse_lrc(s);if #X.lyric_lines>0 then break end end
            end
        end
    end
    if #(X.lyric_lines or {})>0 then return X.lyric_lines,X.lyric_timed end
    local text=p and X.lrclib_lookup and X.lrclib_lookup(X.music_tags(),gn('duration',0))
    if text then if X.remote_lyric_text~=text then X.remote_lyric_text=text;X.remote_lyric_lines,X.remote_lyric_timed=X.parse_lrc(text) end;return X.remote_lyric_lines,X.remote_lyric_timed end
    return {},false
end
function X.music_queue_data()
    local now=mp.get_time();local index=gn('playlist-pos',-1);local count=gn('playlist-count',-1);local q=tostring(X.query or '')
    if not X.music_queue_cache or now-X.music_queue_cache.time>.5 or X.music_queue_cache.index~=index or X.music_queue_cache.count~=count or X.music_queue_cache.q~=q then
        local raw=mp.get_property_native('playlist') or {}
        local rows={}
        for i=1,#raw do
            local v=raw[i]
            local title=X.queue_track_title(v)
            if q=='' or X.match(title..' '..(v.filename or '')) then
                rows[#rows+1]={title=title,filename=v.filename,duration=v.duration,current=v.current,real_index=i-1,display_index=i}
            end
        end
        X.music_queue_cache={time=now,index=index,count=count,q=q,rows=rows}
    end
    return X.music_queue_cache.rows,index
end
function X.select_music_pane(pane)
    if X.inline_setting then X.settings_search_finish() end
    X.music_pane=pane
    X.music_queue_focus=pane=='queue'
    dirty=true
end
function X.music_focus_queue()
    if X.music_geometry().tabs_y then
        X.select_music_pane((X.music_pane or 'queue')=='queue' and 'lyrics' or 'queue')
        return
    end
    X.music_queue_focus=not X.music_queue_focus;local a,i=X.music_queue_data();X.music_queue_selected=clamp(i+1,1,math.max(1,#a));dirty=true
end
function X.music_queue_key(delta)
    local a,i=X.music_queue_data();local g=X.music_queue_geometry;if not g or #a==0 then return end
    local n=clamp((X.music_queue_selected or i+1)+delta,1,#a);X.music_queue_selected=n
    local o=X.music_queue_offset or 0;if n<=o then o=n-1 elseif n>o+g.count then o=n-g.count end;X.music_queue_offset=clamp(o,0,math.max(0,#a-g.count));dirty=true
end
function X.music_queue_activate()
    local a=X.music_queue_data();local n=X.music_queue_selected or 0;if a[n] then mp.set_property_number('playlist-pos',a[n].real_index or (n-1));dirty=true end
end
function X.music_queue_scroll(delta)
    local g=X.music_queue_geometry;if not g then return end
    X.music_queue_offset=clamp((X.music_queue_offset or 0)+delta,0,math.max(0,g.total-g.count));dirty=true
end
local queue_search_row={}
function X.music_queue_search_begin()
    if X.editing or X.dialog then return end
    X.music_queue_searching=true
    X.inline_begin(queue_search_row,X.query or '',function(v)
        X.query=tostring(v or '');X.music_queue_offset=0;X.music_queue_cache=nil
        if X.query=='' then X.music_queue_searching=nil end
        dirty=true
    end,120,function(v)
        X.query=tostring(v or '');X.music_queue_offset=0;X.music_queue_cache=nil;dirty=true
    end,X.language_text('再生一覧を検索…','Search queue…'),function()
        X.query='';X.music_queue_searching=nil;X.music_queue_offset=0;X.music_queue_cache=nil;dirty=true
    end)
    if X.inline_setting then X.settings_search_anchor=nil end
end
function X.music_lyric_set(offset)
    local g=X.music_lyric_geometry
    if not g or g.total<=g.count then return end
    X.lyric_scroll=clamp(math.floor(offset),0,math.max(0,g.total-g.count));X.lyric_manual=g.timed;dirty=true
end
function X.music_lyric_scroll(delta)
    local g=X.music_lyric_geometry
    if g then
        local offset=(X.lyric_manual or not g.timed) and (X.lyric_scroll or 0) or g.first-1
        X.music_lyric_set(offset+delta)
    end
end
function X.music_lyric_follow()
    X.lyric_manual=false;dirty=true
end
local function heading(x,y,w,j,e,detail)
    bevel(x,y,w,25,C.chrome,C.deep,0)
    local reserve=detail and math.min(w*.4,X.text_width(tostring(detail),10,NUM,false)+20) or 8
    X.label(x+10,y+6,X.language_text(j,e),12,C.pearl,7,EN,{x+8,y,x+w-reserve,y+25},false,true)
    if detail then X.label(x+w-9,y+7,detail,10,C.mute,9,NUM,{x+w-reserve,y,x+w-7,y+25},false,true) end
end
local function pane_body(x,y,w,h,transparent)
    if h<=2 then return end
    X.shadow(x,y,w,h,X.bevel_shadow_strength())
    if not transparent then
        local top,bottom=X.material(mix(C.panel,C.deep,.22),C.deep)
        grad(x+1,y+1,w-2,h-2,top,bottom)
    end
    rect(x,y,w,1,C.edge)
    rect(x,y+h-1,w,1,C.line)
    rect(x,y+1,1,h-2,C.line)
    rect(x+w-1,y+1,1,h-2,C.line)
end
local function music_button(id,x,y,w,h,j,e,fn,selected)
    button(id,x,y,w,h,j,e,fn,selected)
end
local function icon_button(id,x,y,w,h,k,j,e,fn,selected)
    local a=tween(id,(hover_id==id or selected) and 1 or 0)
    local sink=X.press_feedback(id)>.35 and 1 or 0
    local fg=X.key_face(x,y+sink,w,h,a)
    if not X.ui_icon(k,x+w/2,y+h/2+sink,math.min(w,h)*.62,a>.5,fg) then X.label(x+w/2,y+h/2+sink,X.language_text(j,e),10,fg,5,EN,{x,y,x+w,y+h}) end
    hit(id,x,y,w,h,fn)
end
local function music_slider(x,y,w,h,value,thumb)
    if w<12 then return end
    local knob=math.min(11,math.floor(w*.25))
    local at=math.floor((w-knob)*clamp(value,0,1)+.5)
    local center=math.floor(h/2)
    grad(x,y+center-2,w,5,C.deep,C.chrome)
    if at>0 then grad(x,y+center-1,at+knob/2,3,C.lcd,C.jade) end
    if thumb then grad(x+at,y-1,knob,h+2,mix(C.lcd,C.pearl,.15),mix(C.jade,C.chrome,.62)) end
end
function X.music_media_options(p,title,ready)
    if not ready then
        X.index_records(function()
            if mode=='music' and absolute(gp('path',''))==p then X.music_media_options(p,title,true) end
        end)
        return
    end
    local album=X.library_album_for_track(p)
    local rows={}
    if album and #album.members>1 then
        rows[#rows+1]={title='Play album',sub=album.title,fn=function()
            back()
            X.collection_queue(album,true)
        end}
        rows[#rows+1]={title='Queue album',sub=album.title,fn=function()
            back()
            X.collection_queue(album,false)
        end}
    end
    rows[#rows+1]={title='Open containing folder',sub='',fn=function() X.reveal_in_folder(p) end}
    X.music_option_rows=rows
    X.music_option_title=title
    set_mode('music-media-options')
end

function X.draw_music()
    local g=X.music_geometry();local p=g.pad;local tags=X.music_tags();local loaded=not idle() and X.audio_only
    local title=loaded and (tags.title or gp('media-title','')) or X.language_text('楽曲を選択','Choose a track')
    local artist=loaded and (tags.artist or X.language_text('不明なアーティスト','Unknown artist')) or ''
    local album=loaded and (tags.album or '') or '';local pos,dur=loaded and X.timeline_position() or 0,loaded and gn('duration',0) or 0;local paused=gb('pause',false)
    local viewport=g.viewport
    if viewport then
        local x,y,w,h=viewport.x,viewport.y,viewport.w,viewport.h
        rect(0,0,W,y,C.bg)
        rect(0,y,x,h,C.bg)
        rect(x+w,y,W-x-w,h,C.bg)
        rect(0,y+h,W,H-y-h,C.bg)
    else rect(0,0,W,H,C.bg) end
    grad(0,0,W,48,C.chrome,C.deep)
    txt(16,5,'K A I R O',22,C.pearl,7,THIN,nil,false,false,C.pearl,nil,.35);txt(18,30,X.language_text('音楽','MUSIC SYSTEM'),9,C.mute,7,EN,nil,false,false,C.mute,nil,.20)
    if W>=800 and X.header_clock then X.header_clock(0,3,W) end
    local bw=math.min(100,(W-180)/3);music_button('music-menu',W-p-bw,8,bw,32,'メニュー','Menu',home);music_button('music-settings',W-p-bw*2-5,8,bw,32,'設定','Settings',function() X.open_settings('Music') end)
    local ax,ay=p,g.top;local as=g.art
    bevel(ax,ay,g.left,g.infoh,mix(C.panel,C.chrome,.40),C.deep,1)
    local inset=math.max(4,math.floor(as*.045))
    local cover_size=as-inset*2
    bevel(ax+inset-2,ay+inset-2,cover_size+4,cover_size+4,C.deep,C.chrome,1)
    grad(ax+inset,ay+inset,cover_size,cover_size,C.deep,C.panel)
    local file=loaded and gp('path') or nil
    local cover,cover_item=false,nil
    if file and prefs.thumbnails=='yes' then
        local is_web=file:match('^%a[%w+.-]*://') or file:match('^ytdl://')
        if is_web then
            local _,art=X.online_display(file:gsub('^ytdl://',''),nil,true)
            if art then art.preview_shape='music-cover';cover_item=art end
        else
            cover_item={path=absolute(file),duration=0,silent_preview=true,preview_shape='music-cover'}
        end
        if cover_item then
            cover=X.thumb_cached(X.thumb_path(cover_item),320,320);X.thumb(cover_item,ax+inset,ay+inset,cover_size,cover_size)
        end
    end
    if cover_item then
        if hover_id=='music-cover' then rect(ax+inset-1,ay+inset-1,cover_size+2,1,C.jade);rect(ax+inset-1,ay+inset+cover_size,cover_size+2,1,C.jade);rect(ax+inset-1,ay+inset-1,1,cover_size+2,C.jade);rect(ax+inset+cover_size,ay+inset-1,1,cover_size+2,C.jade) end
        hit('music-cover',ax+inset,ay+inset,cover_size,cover_size,function() X.music_cover_zoom=not X.music_cover_zoom;dirty=true end)
    end
    if not cover and not X.ui_icon('music',ax+as/2,ay+as/2,cover_size*.76,false,C.mute) then txt(ax+as/2,ay+as/2,'K A I R O',14,C.mute,5,THIN) end
    local tx=ax+as+14;local right=p+g.left;local clip={tx,ay,right-9,ay+g.infoh};local tw=right-tx-9
    txt(tx,ay+7,loaded and (paused and X.language_text('一時停止','PAUSED') or X.language_text('再生中','NOW PLAYING')) or X.language_text('音楽','MUSIC'),10,C.jade,7,EN,clip)
    txt(tx,ay+23,title,math.min(23,math.max(13,tw/13)),C.pearl,7,'KAIRO_MEDIA',clip,false,true)
    txt(tx,ay+51,artist,14,C.pearl,7,'KAIRO_MEDIA',clip,false,true)
    if album~='' then
        local album_hot=hover_id=='music-current-album'
        txt(tx,ay+72,album..'  ›',12,album_hot and C.jade or C.mute,7,'KAIRO_MEDIA',clip,false,true)
        hit('music-current-album',tx,ay+69,math.max(0,clip[3]-tx),21,function()
            local current_path=gp('path','')
            if current_path~='' then
                X.index_records(function()
                    if mode~='music' or gp('path','')~=current_path then return end
                    local record=X.records_by_key[X.key(absolute(current_path))]
                    if record and record.kind=='Music' then
                        X.open_library()
                        X.nav_to(X.nav_index('albums'))
                        X.route('albums',nil,nil,nil,record.album_key)
                    else X.open_library();X.nav_to(X.nav_index('albums')) end
                end)
                return
            end
            X.open_library()
            X.nav_to(X.nav_index('albums'))
        end)
    end
    local ap=mp.get_property_native('audio-params') or {};local bitrate=gn('audio-bitrate',0)
    if not loaded then txt(tx,ay+56,X.language_text('ファイルを開くかアルバムを選択','Open media or browse Albums'),11,C.mute,7,EN,clip,false,true) end
    if loaded then txt(tx,ay+94,(gp('audio-codec-name','') or ''):upper()..'  /  '..(ap.samplerate and string.format('%.1f kHz',ap.samplerate/1000) or '—')..(bitrate>0 and ('  /  '..math.floor(bitrate/1000)..' kbps') or ''),10,C.mute,7,NUM,clip,false,true) end
    local current_path=loaded and gp('path','') or ''
    local has_media_options=current_path~='' and not current_path:match('^%a[%w+.-]*://')
    local wide_actions=g.infoh>=140 and tw>=(has_media_options and 198 or 74)
    local function media_options() X.music_media_options(absolute(current_path),title) end
    if wide_actions then
        local by=ay+g.infoh-34
        local count=has_media_options and 3 or 2
        local ww=(tw-6*(count-1))/count
        music_button('music-albums',tx,by,ww,28,'アルバム','Albums',function() X.open_library();X.nav_to(X.nav_index('albums')) end)
        music_button('music-details',tx+ww+6,by,ww,28,'楽曲情報','Details',function() set_mode('music-details') end)
        if has_media_options then
            music_button('music-media-options',tx+2*(ww+6),by,ww,28,'メディア操作','Media options',media_options)
        end
    end
    if g.tabs_y then
        local width=(g.qw-5)/2
        local pane=X.music_pane or 'queue'
        music_button('pane-queue',g.qx,g.tabs_y,width,28,'再生一覧','Queue',function() X.select_music_pane('queue') end,pane=='queue')
        music_button('pane-lyrics',g.qx+width+5,g.tabs_y,width,28,'歌詞','Lyrics',function() X.select_music_pane('lyrics') end,pane=='lyrics')
    end
    if not g.tabs_y or X.music_pane~='lyrics' then
        local rows,index=X.music_queue_data();local qh=g.qe-g.qy;heading(g.qx,g.qy,g.qw,'再生一覧','QUEUE',(X.music_queue_focus and 'TAB  /  ' or '')..tostring(#rows))
        local q_editing=X.inline_setting and X.inline_setting.row==queue_search_row
        local q_active=type(X.query)=='string' and X.query~=''
        local q_open=q_editing or q_active or X.music_queue_searching
        local qbw=66;local qbx=g.qx+g.qw-qbw-42;local qby=g.qy+3
        if qbx>g.qx+74 then
            local qhot=hover_id=='music-queue-search'
            local qa=tween('music-queue-search',(qhot or q_open) and 1 or 0)
            local qfg=X.key_face(qbx,qby,qbw,19,qhot and .85 or (q_open and .48 or qa*.35))
            if q_open then rect(qbx,qby+18,qbw,1,C.jade) end
            txt(qbx+qbw/2,qby+9,q_open and X.ui_text('Clear') or X.ui_text('Search'),9,qfg,5,EN,{qbx+3,qby,qbx+qbw-3,qby+19},false,true)
            hit('music-queue-search',qbx,qby,qbw,19,function() if q_open then X.settings_search_finish();X.query='';X.music_queue_searching=nil;X.music_queue_offset=0;X.music_queue_cache=nil;dirty=true else X.music_queue_search_begin() end end)
        end
        pane_body(g.qx,g.qy+25,g.qw,qh-25)
        local q_top=g.qy+27
        if q_open and qh>=92 then
            local sx0,sy0,sw0,sh0=g.qx+6,g.qy+29,g.qw-12,24
            local border=(q_editing or q_active) and mix(C.edge,C.jade,.40) or C.line
            rect(sx0-1,sy0-1,sw0+2,sh0+2,C.black,'44')
            grad(sx0,sy0,sw0,sh0,mix(C.deep,C.black,.28),mix(C.panel,C.deep,.74))
            X.vector_glyph('search',sx0+13,sy0+sh0/2,11,(q_editing or q_active) and C.pearl or C.mute)
            local cw=q_active and 20 or 0
            local fx,fw=sx0+25,math.max(24,sw0-25-cw-(cw>0 and 4 or 0))
            if not X.inline_field(queue_search_row,fx,sy0+1,fw,sh0-2,true) then
                txt(fx+4,sy0+sh0/2,q_active and X.query or X.language_text('再生一覧を検索…','Search queue…'),X.text_field_size(sh0-2),q_active and C.pearl or C.mute,4,EN,{fx+2,sy0,fx+fw-4,sy0+sh0},false,true)
            end
            rect(sx0,sy0,sw0,1,border)
            rect(sx0,sy0+sh0-1,sw0,1,q_editing and C.jade or border)
            rect(sx0,sy0,1,sh0,border)
            rect(sx0+sw0-1,sy0,1,sh0,border)
            hit('music-queue-input',sx0,sy0,sw0-cw,sh0,function(px) if X.inline_setting and X.inline_setting.row==queue_search_row then X.text_field_click(X.inline_setting.geometry,px) else X.music_queue_search_begin() end end)
            if cw>0 then
                local bx,by_c,bw,bh=sx0+sw0-cw-3,sy0+3,cw,sh0-6
                local chot=hover_id=='music-queue-clear'
                local cfg=X.key_face(bx,by_c,bw,bh,chot and .85 or .14)
                txt(bx+bw/2,by_c+bh/2,'×',11,chot and C.amber or cfg,5,EN,nil,false,true)
                hit('music-queue-clear',bx,by_c,bw,bh,function() X.settings_search_finish();X.query='';X.music_queue_searching=nil;X.music_queue_offset=0;X.music_queue_cache=nil;dirty=true end)
            end
            q_top=sy0+sh0+5
        end
        local q_body_h=math.max(1,g.qe-q_top-3)
        local rowh=math.max(24,math.floor(28*clamp(tonumber(prefs.text_scale) or 100,80,120)/100));local cap=math.max(0,math.floor(q_body_h/rowh));local actual=index+1
        if X.music_queue_last~=index then X.music_queue_offset=math.max(0,actual-cap+1);X.music_queue_last=index end
        local off=clamp(X.music_queue_offset or 0,0,math.max(0,#rows-cap));X.music_queue_offset=off
        X.music_queue_geometry={x=g.qx,y=g.qy,w=g.qw,h=qh,count=cap,total=#rows}
        for j=1,cap do local i=off+j;local v=rows[i];if v then local y=q_top+(j-1)*rowh;local real_i=v.real_index or (i-1);local active=real_i==index or v.current;local hot=hover_id=='music-track'..i or X.music_queue_focus and X.music_queue_selected==i
            local ink,muted=X.key_face(g.qx+4,y,g.qw-15,rowh-3,hot and .84 or active and .44 or 0)
            txt(g.qx+9,y+6,string.format('%02d',v.display_index or i),10,muted,7,EN);local name=v.title or X.basename(v.filename or '')
            local duration=tonumber(v.duration);local endpad=duration and 54 or 17;txt(g.qx+34,y+6,name,12,ink,7,'KAIRO_MEDIA',{g.qx+32,y,g.qx+g.qw-endpad,y+rowh-2},false,true);if duration then txt(g.qx+g.qw-17,y+6,clock(duration),10,muted,9,NUM) end
            hit('music-track'..i,g.qx+2,y,g.qw-12,rowh-2,function() mp.set_property_number('playlist-pos',real_i);dirty=true end)
        end end
        if cap>0 then X.scrollbar('scroll-music-queue',g.qx+g.qw-6,q_top,q_body_h,#rows,cap,off,function(v) X.music_queue_offset=v end) end
        if #rows==0 then txt(g.qx+g.qw/2,g.qy+25+math.max(1,qh-25)/2,X.language_text('再生一覧は空です','Queue is empty'),12,C.mute,5,EN) end
    else
        X.music_queue_geometry=nil
    end
    if not g.tabs_y or X.music_pane=='lyrics' then
        local lx,ly,lw,lh=p,g.ly,g.left,g.lh
        local lines,timed=X.music_lyrics(file)
        local header=(not g.tabs_y or (timed and X.lyric_manual)) and 25 or 0
        if header>0 then heading(lx,ly,lw,'歌詞','LYRICS') end
        local body_y,body_h=ly+header,lh-header
        pane_body(lx,body_y,lw,body_h)
        local pitch=math.max(23,math.floor(27*clamp(tonumber(prefs.text_scale) or 100,80,120)/100));local n=math.max(0,math.floor((body_h-5)/pitch));local active=0
        if timed then local lo,hi=1,#lines;while lo<=hi do local mid=math.floor((lo+hi)/2);if lines[mid].time<=pos then active=mid;lo=mid+1 else hi=mid-1 end end end
        local first=timed and not X.lyric_manual and clamp(active-math.floor(n/2),1,math.max(1,#lines-n+1)) or clamp(1+(X.lyric_scroll or 0),1,math.max(1,#lines-n+1))
        X.music_lyric_geometry={x=lx,y=ly,w=lw,h=lh,total=#lines,count=n,timed=timed,first=first}
        if timed and X.lyric_manual then
            local fw=math.min(115,lw*.36)
            music_button('music-lyric-follow',lx+lw-fw-5,ly+3,fw,19,'同期に戻る','Follow',X.music_lyric_follow)
        end
        if #lines==0 then
            local message=file and file~='' and X.language_text('歌詞がありません','No lyrics available')
                or X.language_text('曲を再生すると歌詞が表示されます','Play a track to see its lyrics')
            X.label(lx+12,body_y+math.min(18,body_h/2),message,12,C.mute,4,EN,{lx+10,body_y,lx+lw-12,ly+lh},false,true)
        end
        for j=1,n do local i=first+j-1;local v=lines[i];if v then local y=body_y+3+(j-1)*pitch;local fg=i==active and C.pearl or C.mute;if i==active then fg=X.key_face(lx+4,y,lw-16,pitch-2,.52) end
            txt(lx+lw/2,y+pitch/2,v.text,i==active and 16 or 13,fg,5,'KAIRO_MEDIA',{lx+7,y,lx+lw-16,y+pitch},i==active,true)
            if timed then hit('music-lyric'..i,lx+5,y,lw-20,pitch,function() X.music_lyric_follow();mp.commandv('seek',tostring(v.time),'absolute','exact') end) end
        end end
        if body_h>28 then X.scrollbar('scroll-music-lyrics',lx+lw-6,body_y+3,body_h-6,#lines,n,first-1,X.music_lyric_set) end
    else
        X.music_lyric_geometry=nil
    end
    if viewport then
        heading(g.vx,g.vy-25,g.vw,'ビジュアライザー','VISUALIZER',X.ui_text(prefs.visualizer))
        pane_body(g.vx,g.vy,g.vw,g.vh,true)
    end
    local bottom=H-g.dock;rect(0,bottom,W,g.dock,C.deep);grad(0,bottom,W,30,C.panel,C.deep)
    local sx,sw=p+72,W-p*2-144;local sy=bottom+15;local shown=X.drag and X.seek_preview or pos
    X.timer_text(p,sy+1,clock(shown),13,C.pearl,4);X.timer_text(W-p,sy+1,clock(dur),13,C.pearl,6)
    music_slider(sx,sy,sw,9,dur>0 and clamp(shown/dur,0,1) or 0,dur>0);X.seek_geometry={x=sx,w=sw,y=sy,duration=dur};hit('seek',sx,sy-5,sw,19,function(px) if dur>0 then X.seek_at(px,true) end end)
    local by=bottom+g.dock-27;local cy=bottom+34;local size=math.min(36,by-cy-7,(W-40)/12);local center=W/2;local gap=5
    local transport_left=center-2*size-1.5*gap
    local transport_step=size+gap
    icon_button('music-prev',transport_left,cy,size,size,'transport-prev','前へ','Prev',function() mp.commandv('playlist-prev','weak') end)
    icon_button('music-play',transport_left+transport_step,cy,size,size,loaded and not paused and 'transport-pause' or 'transport-play','再生','Play',function()
        if not idle() then X.transport_command('cycle pause')
        elseif gn('playlist-count',0)>0 then mp.commandv('playlist-play-index',tostring(math.max(0,gn('playlist-pos',-1)))) end
    end)
    X.transport_button('music-stop',transport_left+2*transport_step,cy,size,size,'close',function()
        if not idle() then X.close_media('music') end
    end)
    icon_button('music-next',transport_left+3*transport_step,cy,size,size,'transport-next','次へ','Next',function() mp.commandv('playlist-next','weak') end)
    local repeatlabel=gp('loop-file','no')=='inf' and 'Repeat 1' or gp('loop-playlist','no')=='inf' and 'Repeat all' or 'Repeat off'
    icon_button('music-repeat',p,cy,size,size,repeatlabel=='Repeat 1' and 'repeat-one' or 'repeat',repeatlabel=='Repeat 1' and '1曲リピート' or repeatlabel=='Repeat all' and '全曲リピート' or 'リピートなし',repeatlabel,X.music_repeat,repeatlabel~='Repeat off')
    icon_button('music-shuffle',p+size+gap,cy,size,size,'shuffle','シャッフル','Shuffle',X.music_shuffle)
    local favorite=X.favorite_current_active()
    icon_button('music-favorite',p+2*(size+gap),cy,size,size,favorite and 'favorite-on' or 'favorite-off',favorite and '登録解除' or 'お気に入り',favorite and 'Unfavorite' or 'Favorite',X.favorite_current,favorite)
    local vx=W-p-math.min(148,W*.25);local vw=W-p-vx;local volume=gn('volume',70);local maximum=math.max(1,gn('volume-max',100));X.control_geometry={}
    local labelw=math.min(63,vw*.48);local railx=vx+labelw;local railw=math.max(10,vw-labelw);local step=math.max(13,math.min(16,size/2));local speed=gn('speed',1)
    local function slider(id,y,label,property,value,min,max)
        txt(vx,y,label,10,C.pearl,7,NUM,nil,false,true);music_slider(railx,y+2,railw,8,(value-min)/(max-min),true)
        X.control_geometry[id]={x=railx,w=railw,min=min,max=max,property=property,y=y,h=step};hit(id,railx,y,railw,step,function(px) X.control_set(id,px) end)
    end
    slider('volume-control',cy+1,'VOL '..math.floor(volume+.5),'volume',volume,0,maximum)
    slider('speed-control',cy+1+step,string.format('SPD %.2fx',speed),'speed',speed,.25,3)
    local footer={
        {'開く','Open media',function() open_media() end},
        {'再生一覧','Queue',function() set_mode('playlist') end},
        {'可視化','Visualizer',function() set_mode('music-visualizer') end}
    }
    if not wide_actions then
        footer[#footer+1]={'アルバム','Albums',function() X.open_library();X.nav_to(X.nav_index('albums')) end}
        footer[#footer+1]={'楽曲情報','Details',function() set_mode('music-details') end}
        if has_media_options then footer[#footer+1]={'メディア操作','Media options',media_options} end
    end
    local bw2=(W-2*p-4*(#footer-1))/#footer
    local hint=hover_id=='music-stop' and X.language_text('停止','Stop') or hover_id=='music-repeat' and X.ui_text(repeatlabel) or hover_id=='music-shuffle' and X.language_text('再生一覧をシャッフル','Shuffle queue') or hover_id=='music-favorite' and X.language_text(favorite and 'お気に入りを解除' or 'お気に入りに追加',favorite and 'Remove from favorites' or 'Add to favorites')
    if hint then txt(p+3*(size+gap)+8,cy+size/2,hint,10,C.mute,4,EN,{p+3*(size+gap)+8,cy,transport_left-4,cy+size},false,true) end
    for i,v in ipairs(footer) do music_button('music-action'..i,p+(i-1)*(bw2+4),by,bw2,24,v[1],v[2],v[3]) end
    if X.music_cover_zoom and cover_item then
        X.thumbs={};X.icons={};hits={}
        rect(0,0,W,H,C.black,'28')
        local big=math.floor(math.min(W-80,H-130,540))
        local bx=math.floor((W-big)/2);local by=math.floor((H-big-48)/2)
        rect(bx-6,by-6,big+12,big+12,C.black,'54')
        bevel(bx-4,by-4,big+8,big+8,C.chrome,C.deep,1)
        rect(bx-1,by-1,big+2,big+2,C.jade)
        rect(bx,by,big,big,C.black)
        X.thumb(cover_item,bx,by,big,big)
        txt(W/2,by+big+16,title,16,C.pearl,8,'KAIRO_MEDIA',{24,by+big+10,W-24,by+big+36},true,true)
        txt(W/2,by+big+38,artist..(album~='' and ('  ·  '..album) or ''),12,C.mute,8,'KAIRO_MEDIA',{24,by+big+34,W-24,by+big+56},false,true)
        hit('music-cover-close',0,0,W,H,function() X.music_cover_zoom=nil;dirty=true end)
    elseif X.music_cover_zoom and not cover_item then
        X.music_cover_zoom=nil
    end
end

function X.music_visualizer_rows()
    local rows={}
    for _,name in ipairs({'Off','Spectrum','Waveform','Spectrogram'}) do local kind=name;rows[#rows+1]={title=kind,value=prefs.visualizer==kind and 'ACTIVE' or '',fn=function() prefs.visualizer=kind;save_prefs();set_mode('music');X.visualizer_apply() end} end
    rows[#rows+1]={title='Fullscreen visualizer',sub='Return with right click or Esc',value='>',fn=function() if idle() or not X.visualizer_owned then toast('Play music and enable a visualizer first');return end;X.music_visualizer_full=true;set_mode('clean') end}
    return rows
end
