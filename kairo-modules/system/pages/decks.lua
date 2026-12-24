local online_url_row={}
function X.deck_heading(hx,hy,hw,jp,en,badge)
    X.section_face(hx,hy,hw,25)
    local title=jp==en and en or X.language_text(jp,en)
    local count=type(badge)=='number'
    local reserve=badge and badge~='' and math.min(hw*.4,count and 67 or X.text_width(tostring(badge),10,NUM,false)+26) or 10
    X.label(hx+10,hy+12,title,12,C.pearl,4,EN,{hx+8,hy,hx+hw-reserve,hy+25},false,true)
    if badge and badge~='' then
        local draw_badge=count and txt or X.label
        draw_badge(hx+hw-10,hy+12,tostring(badge),10,C.mute,6,NUM,{hx+hw-reserve+4,hy,hx+hw-8,hy+25},false,true,nil,true)
    end
end
-- Measure visible glyphs, not UTF-8 bytes, and reserve a separate toolbar
-- row when translated filters would collide with search/action controls.
-- Clean card surface matching Home's Recent Media (crisp 1px rim, no heavy button bevel).
local function collection_tile(x,y,w,h,a)
    local top=mix(mix(C.panel,C.chrome,.48),C.lcd,a*.57)
    local base=mix(mix(C.panel,C.chrome,.24),C.jade,a*.35)
    X.shadow(x,y,w,h,.45)
    bevel(x,y,w,h,top,base,'satin')
    local ink=X.legible(mix(top,base,.5))
    return ink,mix(ink,base,.2)
end

-- Fade the upper rim into both sides without raising the entire stream panel.
local function stream_rim(x,y,w,h,base,amount)
    local strength=clamp(tonumber(prefs.bevel_strength) or 50,0,100)/50
    local light=mix(base,C.pearl,amount*strength*X.layout.finish().rim)
    local depth=math.min(h,18)
    X.finished_gradient(x,y,w,depth,light,base,8)
    if h>depth then rect(x,y+depth,w,h-depth,base) end
end

local function stream_card(x,y,w,h,a)
    local top,bottom=X.layout.surface(mix(C.panel,C.chrome,.19+a*.23),mix(C.panel,C.deep,.43-a*.29))
    stream_rim(x,y,w,h,mix(C.line,C.chrome,a*.5),.115)
    X.finished_gradient(x+1,y+1,w-2,h-2,top,bottom)
    return X.legible(top),X.legible(bottom)
end

local function history_card(x,y,w,h,a)
    local top,base=X.layout.surface(mix(mix(C.panel,C.chrome,.16),C.lcd,a*.36),mix(C.deep,mix(C.chrome,C.lcd,.66),a*.40))
    -- Seat the card against the panel without a raised button highlight.
    local rim=mix(C.black,C.deep,.42)
    rect(x,y,w,h,rim)
    X.finished_gradient(x+1,y+1,w-2,h-2,top,base)
    return X.legible(mix(top,base,.42)),X.legible(mix(top,base,.72))
end

-- Clean hairline list row matching Settings (flush hover sheen, no harsh outline).
local function deck_row(x,y,w,h,a,active,first)
    if not first then X.divider(x+4,y,w-8) end
    if active then
        X.row_surface(x,y+1,w,h-2,mix(C.chrome,C.jade,.18),mix(C.panel,C.jade,.12))
    end
    if a>.01 then
        X.hover_coat(x,y+1,w,h-2,C.chrome,C.panel,a*.42)
    end
    local blend=active and math.max(.20,a*.42) or a*.42
    local bg=mix(C.panel,C.chrome,blend)
    local fg=X.legible(bg)
    return fg,fg=='000000' and mix(C.ink,'000000',.25) or mix(C.mute,C.pearl,.22)
end

local function filter_tab_layout(tabs,counts,width,reserve,size)
    local entries,total={},0
    for _,tab in ipairs(tabs) do
        local text=X.language_text(tab[2],tab[3])..'  '..tostring(counts[tab[1]])
        local tw=math.max(72,math.ceil(X.text_width(text,size or 12,EN,false))+22)
        entries[#entries+1]={key=tab[1],label=text,width=tw};total=total+tw
    end
    local gaps=math.max(0,#entries-1)*6
    local wrap=total+gaps+reserve>width
    local room=math.max(0,width-(wrap and 0 or reserve)-gaps)
    local ratio=math.min(1,room/math.max(1,total))
    for _,entry in ipairs(entries) do entry.width=math.max(1,math.floor(entry.width*ratio)) end
    return entries,wrap
end
local function online_source_tag(u)
    local low=tostring(u or ''):lower()
    if low:find('youtube.com/',1,true) or low:find('youtu.be/',1,true) then return 'YOUTUBE' end
    if low:find('soundcloud.com/',1,true) then return 'SOUNDCLOUD' end
    if low:find('twitch.tv/',1,true) then return 'TWITCH' end
    if low:find('bandcamp.com',1,true) then return 'BANDCAMP' end
    if low:find('vimeo.com/',1,true) then return 'VIMEO' end
    if low:find('bilibili.com/',1,true) then return 'BILIBILI' end
    return 'WEB'
end
local function online_host(u)
    local authority=tostring(u or ''):match('^https?://([^/%?#]+)')
    return authority and (authority:match('^[A-Za-z0-9.-]+$') or authority:match('^([A-Za-z0-9.-]+):%d+$')) or 'Web media'
end
local function online_recent_context(source,entry,url)
    local function current()
        if mode~='online-media' or (X.online and X.online.history)~=source then return false end
        for _,item in ipairs(source) do
            if (type(item)=='table' and item.url or item)==url then return item==entry end
        end
        return false
    end
    local function playback_allowed()
        local room,opening
        if X.jam_room then room,opening=X.jam_room() end
        return not room and not opening and not (X.context_room_busy and X.context_room_busy())
            and not (X.jam_music_media and X.jam_music_media())
    end
    local function action(j,e,allowed,run)
        local function enabled() return current() and (not allowed or allowed()) end
        return {title=X.language_text(j,e),enabled=enabled,fn=function()
            if enabled() then return run() end
            return false
        end}
    end
    local function provider()
        if not current() then return {} end
        local actions={
            action('配信を再生','Play stream',playback_allowed,function()
                if not X.online_load(url,false) then return false end
                close_ui()
                return true
            end),
            action('再生一覧に追加','Add to queue',playback_allowed,function() return X.online_load(url,true) end),
            action('最近の配信から削除','Remove from Recent Streams',nil,function() return X.online_remove(url) end),
        }
        if X.web_drag_actions then
            for _,extra in ipairs(X.web_drag_actions(url,current) or {}) do
                if type(extra.title)=='string' and type(extra.fn)=='function' then
                    local function available()
                        return current() and extra.enabled~=false
                            and (type(extra.enabled)~='function' or extra.enabled()==true)
                    end
                    actions[#actions+1]={title=extra.title,enabled=available,fn=function()
                        if available() then return extra.fn() end
                        return false
                    end}
                end
            end
        end
        return actions
    end
    return provider,current
end
local online_rows_cache
function X.online_rows()
    local source=(X.online and X.online.history) or {}
    local hist=history or {}
    local c=online_rows_cache
    if c and c.source==source and c.sn==#source and c.s1==source[1] and c.s_last==source[#source]
        and c.hist==hist and c.hn==#hist and c.h1==hist[1] and c.h1_title==(hist[1] and hist[1].title) then
        local same=true
        for i=1,#source do
            local v=source[i]
            if c.items[i]~=v or (type(v)=='table' and c.titles[i]~=v.title) then same=false;break end
        end
        if same then return c.rows end
    end
    local out,seen={},{}
    local played_titles={}
    for _,item in ipairs(hist) do if item.web and item.title~=item.path then played_titles[item.path]=item.title end end
    local function push(url,title,entry)
        if type(url)~='string' or not url:match('^https?://') then return end
        local k=url
        if seen[k] then return end
        seen[k]=true
        local context,current=online_recent_context(source,entry,url)
        out[#out+1]={url=url,fn=function() if X.online_load(url,false) then close_ui() end end,
            title=(type(title)=='string' and title~='' and title) or played_titles[url] or online_host(url),
            tag=online_source_tag(url),context=context,export_valid=current}
    end
    local items,titles={},{}
    for i,v in ipairs(source) do
        items[i]=v
        if type(v)=='table' then titles[i]=v.title;push(v.url,v.title,v) elseif type(v)=='string' then push(v,nil,v) end
    end
    online_rows_cache={source=source,sn=#source,s1=source[1],s_last=source[#source],hist=hist,hn=#hist,h1=hist[1],
        h1_title=hist[1] and hist[1].title,items=items,titles=titles,rows=out}
    return out
end
function X.online_deck_focus()
    if X.editing or X.dialog then return end
    X.collection_focus='online-url-input'
    X.online_deck_text=X.online_deck_text or ''
    X.inline_begin(online_url_row,X.online_deck_text,function(v)
        local u=tostring(v or ''):match('^%s*(.-)%s*$')
        X.online_deck_text=u
        if u~='' then
            local ok=X.online_load(u,false)
            if ok then X.online_deck_text='';close_ui() end
        end
    end,4096,function(v)
        X.online_deck_text=tostring(v or '')
    end,X.language_text('YouTube・SoundCloud・Twitch・配信 URL を入力または貼付け…','Paste a YouTube, SoundCloud, Twitch, Bandcamp or stream URL…'),function()
        X.online_deck_text=''
    end)
    if X.inline_setting then X.settings_search_anchor=nil end
end
local function online_deck_submit(append)
    local raw=(X.inline_setting and X.inline_setting.row==online_url_row and X.inline_setting.text) or X.online_deck_text or ''
    local u=tostring(raw):match('^%s*(.-)%s*$')
    if u=='' then
        local field,previous=X.inline_setting,X.online_deck_text
        X.clipboard_read(function(clip)
            if mode~='online-media' or X.inline_setting~=field or X.online_deck_text~=previous then return end
            local url=tostring(clip or ''):match('^%s*(.-)%s*$')
            if not url:match('^https?://%S+$') then
                if not field then X.online_deck_focus() end
                toast(X.language_text('URL を入力してください','Paste or type a URL first'))
                return
            end
            X.settings_search_finish()
            X.online_deck_text=url
            online_deck_submit(append)
        end)
        return
    end
    X.settings_search_finish()
    local ok=X.online_load(u,append)
    if ok then
        X.online_deck_text=''
        if not append then close_ui() end
    else
        X.online_deck_focus()
    end
end
function X.draw_online_deck()
    local w,h=X.page_size()
    local x,y=frame(w,h,'オンラインメディア','ONLINE MEDIA')
    local px,py,pw=x+12,y+52,w-24
    local qual_lbl=X.ui_text(X.online_format_label())
    local play_w,queue_w,guide_w,upd_w=100,100,64,96
    local target=X.online_quality_width()
    local room=pw-44-target
    if room<play_w+queue_w then
        play_w=math.max(62,math.floor(room/2));queue_w=play_w
    end
    local qual_w=math.max(48,math.min(target,pw-44-play_w-queue_w))
    local wrap=24+play_w+8+queue_w+12+qual_w+10+upd_w+6+guide_w>pw
    local ph=wrap and 136 or 104
    local stream_ink=X.legible(C.panel)
    local stream_left=px+12
    if X.ui_icon('link',px+19,py+13,15,false,stream_ink) then stream_left=px+31 end
    txt(stream_left,py+13,X.language_text('ストリーム URL','STREAM URL'),11,stream_ink,4,EN,nil,false,true)
    local yt_ok=X.online and X.online.bin~=nil
    local yt_lbl=(X.online and X.online.status) or X.language_text('未確認','Not checked')
    txt(px+pw-12,py+13,yt_lbl,9,yt_ok and C.mute or C.amber,6,NUM,{px+140,py+4,px+pw-12,py+22},false,true)
    local ix,iy,iw,ih=px+12,py+26,pw-24,30
    local active=X.inline_setting and X.inline_setting.row==online_url_row
    local val=active and (X.inline_setting.text or '') or (X.online_deck_text or '')
    local has_val=val~=''
    local ihot=focused('online-url-input',false)
    local border=(active or has_val) and mix(C.edge,C.jade,.45) or (ihot and mix(C.line,C.edge,.45) or C.line)
    rect(ix-1,iy-1,iw+2,ih+2,C.black,'44')
    stream_rim(ix,iy,iw,ih,border,.045)
    grad(ix+1,iy+1,iw-2,ih-2,mix(C.deep,C.black,.28),mix(C.panel,C.deep,.74))
    local cw=has_val and 22 or 0
    if not X.inline_field(online_url_row,ix+2,iy+1,iw-4-cw,ih-2,true) then
        txt(ix+10,iy+ih/2,has_val and val or X.language_text('YouTube・SoundCloud・Twitch・配信 URL を入力または貼付け…','Paste a YouTube, SoundCloud, Twitch, Bandcamp or stream URL…'),X.text_field_size(ih-2),has_val and C.pearl or C.mute,4,EN,{ix+8,iy,ix+iw-8-cw,iy+ih},false,true)
    end
    if active then rect(ix,iy+ih-1,iw,1,C.jade) end
    hit('online-url-input',ix,iy,iw-cw,ih,function(mx_p)
        if active then X.text_field_click(X.inline_setting.geometry,mx_p) else X.online_deck_focus() end
    end)
    if cw>0 then
        local bx,by_c,bw,bh=ix+iw-cw-3,iy+4,cw,ih-8
        local cfg,sink=X.micro_key_face('online-url-clear',bx,by_c,bw,bh,false)
        txt(bx+bw/2,by_c+bh/2+sink,'×',11,cfg,5,EN,nil,false,true)
        hit('online-url-clear',bx,by_c,bw,bh,function() X.settings_search_finish();X.online_deck_text='';dirty=true end)
    end
    local by=py+66;local bh=26
    local fg1,play_sink=X.action_key_face('online-play-btn',px+12,by,play_w,bh,false,false,'raised')
    X.icon_button_label('play',px+12,by+play_sink,play_w,bh,X.language_text('再生','Play URL'),fg1,false)
    hit('online-play-btn',px+12,by,play_w,bh,function() online_deck_submit(false) end)
    local qx=px+12+play_w+8
    local fg2,q_sink=X.action_key_face('online-queue-btn',qx,by,queue_w,bh,false,false,'raised')
    -- Only the Queue bitmap sits high against the caption in this toolbar.
    X.icon_button_label('queue',qx,by+q_sink,queue_w,bh,X.language_text('追加','Queue'),fg2,false,nil,1.5)
    hit('online-queue-btn',qx,by,queue_w,bh,function() online_deck_submit(true) end)
    local qual_x=qx+queue_w+12
    local picker=X.dropdown
    if picker then picker.x,picker.y,picker.w,picker.h=qual_x,by,qual_w,bh end
    local qa=tween('online-qual-btn',(picker or focused('online-qual-btn',false)) and 1 or 0)
    -- Match the popup shell, not the highlight of its selected row.
    local inset_x,inset_y,inset_w,inset_h=qual_x+1,by+1,qual_w-2,bh-2
    local face=mix(C.chrome,C.panel,.65)
    local fg3=X.legible(mix(face,C.deep,.42))
    local rim=mix(C.line,C.edge,.28*qa)
    rect(qual_x,by,qual_w,bh,C.black)
    grad(inset_x,inset_y,inset_w,inset_h,face,C.deep,16)
    X.panel_light(inset_x,inset_y,inset_w,8)
    rect(inset_x,inset_y+1,1,inset_h-1,mix(C.edge,C.jade,.24*qa))
    rect(inset_x+inset_w-1,inset_y+1,1,inset_h-1,rim)
    rect(inset_x,inset_y+inset_h-1,inset_w,1,rim)
    X.label(qual_x+16,by+bh/2,qual_lbl,13,fg3,4,EN,{qual_x+7,by,qual_x+qual_w-22,by+bh},false,true)
    X.choice_arrow(qual_x+qual_w-11,by+bh/2,fg3,picker)
    hit('online-qual-btn',qual_x,by,qual_w,bh,function() X.online_quality_menu(qual_x,by,qual_w,bh) end)
    if wrap then by=by+32 end
    local gx=px+pw-12-guide_w
    local fg5,guide_sink=X.action_key_face('online-guide-btn',gx,by,guide_w,bh,false,false,'raised')
    txt(gx+guide_w/2,by+bh/2+guide_sink,X.language_text('ガイド','Guide'),10,fg5,5,EN,nil,false,true)
    hit('online-guide-btn',gx,by,guide_w,bh,function() X.guide_open('online') end)
    local ux=gx-upd_w-6
    local fg4,upd_sink=X.action_key_face('online-upd-btn',ux,by,upd_w,bh,false,false,'raised')
    txt(ux+upd_w/2,by+bh/2+upd_sink,X.language_text('yt-dlp 更新','Update yt-dlp'),10,fg4,5,EN,nil,false,true)
    hit('online-upd-btn',ux,by,upd_w,bh,function() X.online_update() end)
    local items=X.online_rows()
    local ly=py+ph+5
    local lh=h-62-(ly-y)
    -- Give the stream list the same short heading band as Queue and Lyrics.
    local surface=mix(C.panel,C.deep,.50)
    stream_rim(px,ly,pw,lh,C.line,.065)
    rect(px+1,ly+1,pw-2,lh-2,surface)
    -- Seat all three heading layers against the same one-pixel outer rim.
    local band_x,band_w=px+1,pw-2
    grad(band_x,ly+1,band_w,24,mix(C.chrome,C.pearl,.055),mix(C.panel,C.deep,.23))
    local shade=.44*X.bevel_shadow_strength()
    if shade>0 then X.finished_gradient(band_x,ly+25,band_w,5,mix(surface,C.black,shade),surface,5) end
    rect(band_x,ly+25,band_w,1,mix(surface,C.line,.30))
    local clear_label=X.language_text('全消去','Clear all')
    local clw=math.max(56,math.ceil(X.text_width(clear_label,10,EN))+37)
    local clx=px+pw-clw-34
    local cly=ly+5
    local heading=X.language_text('最近のストリーム','RECENT STREAMS')
    X.label(px+12,ly+15,heading,12,X.legible(surface),4,EN,
        {px+10,ly+1,#items>0 and clx-8 or px+pw-34,ly+29},false,true)
    txt(px+pw-12,ly+15,tostring(#items),10,C.mute,6,NUM)
    if #items>0 then
        local cfg,sink=X.micro_key_face('online-clear-hist',clx,cly,clw,19,false,'satin')
        X.icon_button_label('trash',clx,cly+sink,clw,19,clear_label,cfg,false)
        hit('online-clear-hist',clx,cly,clw,19,function() set_mode('online-clear') end)
    end
    local body_y=ly+26;local body_h=math.max(40,lh-26)
    if X.online and X.online.last_error and X.online.last_error~='' then
        local ey=body_y+6
        rect(x+20,ey,w-40,22,mix(C.deep,C.amber,.14))
        rect(x+20,ey,2,22,C.amber)
        txt(x+28,ey+11,X.online.last_error,9,C.amber,4,EN,{x+26,ey,x+w-50,ey+22},false,true)
        local dhot=focused('online-err-dismiss',false)
        txt(x+w-30,ey+11,'×',11,dhot and C.pearl or C.amber,5,EN)
        hit('online-err-dismiss',x+w-42,ey,22,22,function() X.online.last_error=nil;dirty=true end)
        body_y=body_y+30;body_h=math.max(30,body_h-30)
    end
    if #items==0 then
        sel=1;offset=0
        X.list_geometry={x=x+12,y=body_y,w=w-24,h=body_h,mode=mode,count=1}
        X.empty_pane(x+12,body_y,w-24,body_h,'online',
            X.language_text('URL を貼り付けて再生を開始','Paste any stream URL above to start playing'),
            X.language_text('YouTube、SoundCloud、Twitch、Bandcamp、直接配信','YouTube · SoundCloud · Twitch · Bandcamp'))
    else
        local rh=46;local cap=X.layout.capacity(body_h-8,rh)
        X.layout.list(x+12,body_y,w-24,body_h,#items,cap)
        local queue_label=X.language_text('追加','Queue')
        local remove_label=X.language_text('削除','Remove')
        local queue_w=math.max(52,math.ceil(X.text_width(queue_label,10,EN))+37)
        local remove_w=math.max(56,math.ceil(X.text_width(remove_label,10,EN))+37)
        local remove_x=x+w-26-remove_w
        local queue_x=remove_x-6-queue_w
        -- Leave the feature shortcuts visible even on tall history lists.
        local row_icons=X.utility_icons_fit(2*math.min(cap,#items))
        for j=1,cap do local idx=offset+j;local it=items[idx];if it then
            local ry=body_y+4+(j-1)*rh;local ch=rh-4
            local hot=input_mode=='mouse' and not X.dropdown and mx>=x+18 and mx<x+w-18
                and my>=ry+shift and my<ry+shift+ch
            local sel_here=not X.inline_setting and input_mode=='keyboard' and sel==idx
            local a=tween('online-item-'..idx,(hot or sel_here) and 1 or 0)
            local fg,subfg=stream_card(x+18,ry,w-36,ch,a)
            local focus=X.blend_targets and {x=x+18,y=ry+shift,w=w-36,h=ch}
            local title,art=X.online_display(it.url,it.title,true)
            local ix=x+26
            local tx
            if art then
                local th=ch-8
                local tw=art.preview_shape=='music-cover' and th or math.floor(th*16/9)
                local ty=ry+4
                rect(ix,ty,tw,th,C.black)
                X.thumb(art,ix,ty,tw,th)
                tx=ix+tw+10
            else
                local tag_w=math.max(58,#it.tag*7+14)
                local ty=ry+math.floor((ch-20)/2)
                rect(ix,ty,tag_w,20,C.deep)
                rect(ix,ty,tag_w,1,C.line)
                txt(ix+tag_w/2,ry+ch/2,it.tag,8,C.jade,5,NUM,nil,true,true)
                tx=ix+tag_w+8
            end
            local edge=queue_x-10
            X.label(tx,ry+13,title,12,fg,4,'KAIRO_MEDIA_EN',{tx,ry+2,edge,ry+24},false,true)
            local export_hint=X.web_drag_hint and X.web_drag_hint(it.url)
            X.label(tx,ry+30,export_hint and (hot or sel_here or export_hint:find('MiB',1,true)) and export_hint or online_host(it.url),9,subfg,4,NUM,{tx,ry+22,edge,ry+ch-2},false,true)
            local target=hit('online-item-'..idx,x+18,ry,edge+4-(x+18),ch,it.fn,idx)
            if target and X.context_attach then X.context_attach(target,it.context) end
            local canonical=target and X.web_file_drag_key and X.web_file_drag_key(it.url)
            if type(canonical)=='string' then
                target.export_web_source=it.url;target.export_valid=it.export_valid
            end
            hits[#hits].focus_bounds=focus
            local function action(id,bx,bw,text,icon_name,fn)
                local by=ry+math.floor((ch-24)/2)
                local ink,sink=X.micro_key_face(id,bx,by,bw,24,false,'satin')
                X.icon_button_label(icon_name,bx,by+sink,bw,24,text,ink,false,not row_icons,icon_name=='queue' and 1.5 or nil)
                local target=hit(id,bx,by,bw,24,fn,idx)
                if target and X.context_attach then X.context_attach(target,it.context) end
                hits[#hits].focus_bounds=focus
            end
            action('online-item-q-'..idx,queue_x,queue_w,queue_label,'queue',function() X.online_load(it.url,true) end)
            action('online-item-remove-'..idx,remove_x,remove_w,remove_label,'trash',function() X.online_remove(it.url) end)
        end end
        X.scrollbar('scroll-online',x,x+w-10,body_y+4,body_h-8,#items,cap,offset,function(v) offset=v;sel=clamp(sel,offset+1,math.min(#items,offset+cap)) end)
    end
    X.role_soft(x+10,y+h-44,w-20,{
        {'戻る','Back',back,false,'nav'},
        {'Soulseek','Soulseek',X.soulseek_open,false,'nav',icon='soulseek'},
        {'メディアサーバー','Media servers',X.media_servers_open,false,'nav',icon='server'},
        {'一緒に観る','Watch Together',function() X.jam_open(true) end,false,'nav',icon='watch-together'},
        {'ジャム','Jams',X.jam_open,false,'nav',icon='jams'}
    })
    X.draw_choice_dropdown(x,y,w,h)
end

function X.draw_playlist_deck()
    local data=get_list()
    local w,h=X.page_size()
    h=math.max(h,math.min(H-24,550))
    local view=X.playlist_view
    local total=view.count
    if total==0 and not X.full_app_presentation() then h=math.min(h,330) end
    local x,y=frame(w,h,'キュー','QUEUE')
    local cur_pos,cur_title=view.index+1,view.title
    local playing=not idle()
    if total>0 then
        local hero_x,hero_y,hero_w=x+12,y+52,w-24
        stream_rim(hero_x,hero_y,hero_w,49,C.line,.075)
        grad(hero_x+1,hero_y+1,hero_w-2,47,mix(C.panel,C.chrome,.20),mix(C.panel,C.deep,.26))
        local status=playing and cur_title~='' and X.language_text('再生中','Now playing') or X.language_text('キュー','Queue')
        if cur_pos>0 then status=status..'   ·   '..cur_pos..' / '..total end
        X.label(hero_x+14,hero_y+13,status,11,C.jade,4,EN,{hero_x+10,hero_y,hero_x+hero_w*.63,hero_y+24})
        local title=cur_title~='' and cur_title or X.language_text('再生待ち','Ready to play')
        X.label(hero_x+14,hero_y+32,title,15,C.pearl,4,'KAIRO_MEDIA_EN',{hero_x+10,hero_y,hero_x+hero_w-(math.min(165,hero_w*.35)+18),hero_y+49},false,true)
        local save_w=math.min(165,hero_w*.35)
        if playing and X.arm_file_drag then
            hit('queue-current-title',hero_x,hero_y,hero_w-save_w-10,49,function() end)
            hits[#hits].export_index=view.index
        end
        local sx=hero_x+hero_w-save_w-10
        local ink,dy=X.micro_key_face('pl-save',sx,hero_y+10,save_w,29,false,'satin')
        local save_label=X.language_text('プレイリストに保存','Save as playlist')
        local save_icon_dy=save_label=='Save as playlist' and (prefs.font_ui or 'Zen Kaku Gothic New')=='Zen Kaku Gothic New'
            and (prefs.font_weight or 'Original')=='Original' and (X.osd_w or W)>=W*1.08 and 1 or nil
        X.icon_button_label('playlist',sx,hero_y+10+dy,save_w,29,save_label,ink,false,save_w<134,save_icon_dy)
        hit('pl-save',sx,hero_y+10,save_w,29,X.save_queue_as_playlist)
        local bar_y=y+106;local bar_h=30
        local lf=gp('loop-file','no');local lp=gp('loop-playlist','no')
        local loop_active=lf=='inf' or lf=='yes' or lp=='inf' or lp=='yes'
        local loop_lbl=(lf=='inf' or lf=='yes') and X.language_text('リピート: 1曲','Loop: One') or ((lp=='inf' or lp=='yes') and X.language_text('リピート: 全曲','Loop: All') or X.language_text('リピート: なし','Loop: Off'))
        local pills={
            {id='pl-shuffle',label=X.language_text('シャッフル','Shuffle'),w=68,active=false,disabled=total<2,fn=function()
                if gn('playlist-count',0)<2 then
                    toast(X.language_text('シャッフルするには2件以上必要です','Add at least two items to shuffle'));return
                end
                if mp.commandv('playlist-shuffle') then
                    toast(X.language_text('シャッフルしました','Queue shuffled'));X.invalidate()
                else toast(X.language_text('シャッフルできませんでした','Could not shuffle the queue')) end
            end},
            {id='pl-loop',label=loop_lbl,w=82,active=loop_active,fn=function()
                if lf=='inf' or lf=='yes' then mp.set_property('loop-file','no');mp.set_property('loop-playlist','inf')
                elseif lp=='inf' or lp=='yes' then mp.set_property('loop-playlist','no');mp.set_property('loop-file','no')
                else mp.set_property('loop-file','inf');mp.set_property('loop-playlist','no') end;dirty=true
            end},
            {id='pl-search',label=X.language_text('検索','Search'),w=60,active=(X.inline_search_open or (X.query or '')~=''),fn=function() X.search() end},
            {id='pl-rm',label=X.playlist_remove_mode and X.language_text('完了','Done') or X.language_text('削除','Remove'),w=62,active=X.playlist_remove_mode==true,fn=function() X.playlist_remove_mode=not X.playlist_remove_mode;dirty=true end},
            {id='pl-clear',label=X.language_text('消去','Clear'),w=54,active=false,fn=X.playlist_clear},
        }
        local pill_width=0
        for _,pill in ipairs(pills) do
            pill.w=math.max(pill.w,math.ceil(X.text_width(pill.label,11,EN,false))+20)
            pill_width=pill_width+pill.w
        end
        local pill_scale=math.min(1,(w-36-(#pills-1)*5)/pill_width)
        for _,pill in ipairs(pills) do pill.w=math.floor(pill.w*pill_scale) end
        local px_r=x+w-18
        for i=#pills,1,-1 do
            local p=pills[i]
            px_r=px_r-p.w
            local face_id=p.disabled and (p.id..'-disabled') or p.id
            local fg,sink=X.action_key_face(face_id,px_r,bar_y+3,p.w,bar_h-6,false,p.active,'satin')
            if p.disabled then fg=C.mute end
            X.label(px_r+p.w/2,bar_y+bar_h/2+sink,p.label,11,fg,5,EN,{px_r+3,bar_y,px_r+p.w-3,bar_y+bar_h},false,true)
            if not p.disabled then hit(p.id,px_r,bar_y+3,p.w,bar_h-6,p.fn) end
            px_r=px_r-5
        end
        if px_r>x+96 then
            X.label(x+18,bar_y+bar_h/2,X.language_text('再生順','PLAY ORDER')..'   '..#data,12,C.pearl,4,EN,{x+18,bar_y,px_r-4,bar_y+bar_h})
        end
    end
    local show_s=X.inline_search_open or (X.query or '')~='' or (X.inline_setting and X.inline_setting.row==X.inline_search_row)
    local top=total==0 and 82 or (show_s and 174 or 141)
    local body_bottom=h-63
    local body_y=total==0 and 52 or top-4
    stream_rim(x+12,y+body_y,w-24,body_bottom-body_y,C.line,.045)
    rect(x+13,y+body_y+1,w-26,body_bottom-body_y-2,mix(C.panel,C.deep,.40))
    if total==0 then X.deck_heading(x+12,y+body_y,w-24,'再生順','PLAY ORDER','0') end
    if show_s and total>0 then X.draw_inline_search_bar('list-search',x+12,y+140,w-24,28,'',X.language_text('絞り込み検索…','Type to filter…'),false) end
    local text_scale=clamp(tonumber(prefs.text_scale) or 100,80,120)/100
    local count=X.layout.capacity(h-66-top,46*math.max(1,text_scale),1)
    local rh=math.min(72,(h-66-top)/count)
    X.layout.list(x+12,y+top,w-24,h-66-top,#data,count)
    if #data==0 then
        X.empty_pane(x+12,y+top,w-24,body_bottom-top,'playlist',
            total==0 and X.language_text('キューは空です','Queue is empty') or X.language_text('一致する楽曲がありません','No matching tracks'),
            total==0 and X.language_text('ファイルまたは URL を追加してください','Add files or a URL to start your queue') or nil)
    end
    for j=1,count do local i=offset+j;local v=data[i];if v then
        local by=y+top+(j-1)*rh;local ch=rh-4
        local is_cur=v.value=='PLAYING' or (v.playlist_index~=nil and v.playlist_index+1==cur_pos)
        local sel_here=input_mode=='keyboard' and sel==i
        local removing=X.playlist_remove_mode
        local hot=hover_id=='del'..i
        local a=tween('row'..i,(sel_here or hot or (not removing and focused('row'..i,sel==i))) and 1 or 0)
        local fg,subfg=deck_row(x+16,by,w-32,ch,a,is_cur,j==1)
        txt(x+24,by+ch/2,is_cur and '▶' or v.value,10,is_cur and (fg=='000000' and fg or C.jade) or (a>.3 and fg or C.mute),4,NUM)
        local tx=x+48
        local right=x+w-(removing and 64 or (is_cur and playing and 62 or 26))
        tx=X.media_row_preview(v,tx,by,ch,right)
        if not v.detail then
            local detail=X.queue_details(v)
            if v.duration and v.duration>0 then
                detail=detail..(detail~='' and ' · ' or '')..clock(v.duration)
            end
            if detail~='' then v.sub=detail end
        end
        X.row_text(tx,by,v,fg,subfg,right,by+ch,true)
        if X.playlist_remove_mode and v.playlist_index~=nil then
            local rx_del=x+w-54;local ry_del=by+math.floor((ch-20)/2);local bw_del=34
            X.row_glyph('del'..i,'trash',rx_del+bw_del/2,ry_del+10,fg,hot or sel_here)
            hit('del'..i,rx_del,ry_del,bw_del,20,function() sel=i;X.playlist_remove(v.playlist_index) end,i)
            if X.blend_targets then X.row_focus_bounds(#hits,x+16,by,w-32,ch) end
        elseif is_cur and playing then
            txt(x+w-22,by+ch/2,X.language_text('再生中','NOW'),9,fg=='000000' and fg or C.jade,6,EN,nil,false,true)
        end
        if not removing then
            local target=hit('row'..i,x+12,by,w-24,ch,function() sel=i;v.fn() end,i)
            target.export_index=v.playlist_index
            if X.context_attach then X.context_attach(target,function() return X.context_video_queue(v) end) end
        end
    end end
    X.scrollbar('scroll-list',x,x+w-9,y+top,h-66-top,#data,count,offset,function(v) offset=v;sel=clamp(sel,offset+1,math.max(offset+1,math.min(#data,offset+count))) end)
    if total==0 then
        local actions={{'戻る','Back',back,false,'nav'},{'プレイリスト','Playlists',function() set_mode('saved-playlists') end,false,'nav'},{'ファイル追加','Add files',function() open_media('queue') end,false,'primary'},{'URL 追加','Add URL',function() X.online_prompt(true) end,false,'primary',icon='link'}}
        if X.can_restore_sync_queue() then
            table.insert(actions,2,{'キューを復元','Restore queue',function() set_mode('sync-resume') end,false,'primary'})
        end
        X.role_soft(x+10,y+h-44,w-20,actions)
        return
    end
    X.role_soft(x+10,y+h-44,w-20,{{'戻る','Back',function() if X.playlist_remove_mode then X.playlist_remove_mode=nil;dirty=true else back() end end,false,'nav'},{'プレイリスト','Playlists',function() set_mode('saved-playlists') end,false,'nav'},{'ファイル追加','Add files',function() open_media('queue') end,false,'primary'},{'URL 追加','Add URL',function() X.online_prompt(true) end,false,'primary',icon='link'}})
end

local fav_rows_cache
function X.favorites_rows()
    X.fav_filter=X.fav_filter or 'All'
    local all_paths=X.favorite_paths and X.favorite_paths() or {}
    local q=tostring(X.query or ''):lower():match('^%s*(.-)%s*$')
    local hist=history or {}
    local c=fav_rows_cache
    if c and ((#all_paths==0 and c.empty) or (#all_paths>0 and c.paths==all_paths))
        and c.filter==X.fav_filter and c.q==q and c.rev==(X.index_rev or 0)
        and c.meta_rev==(X.online_meta_rev or 0) and c.lang==prefs.language
        and c.fav_meta==(X.library and X.library.favorite_metadata)
        and c.hn==#hist and c.h1==hist[1] then
        return c.rows,c.counts
    end
    local stream_titles=X.saved_stream_titles()
    local counts={All=0,Music=0,Videos=0,Online=0}
    local filtered={}
    for _,p in ipairs(all_paths) do
        local is_web=p:match('^https?://')~=nil
        local meta=X.favorite_saved_metadata(p)
        local kind=X.favorite_kind(p,meta)
        counts.All=counts.All+1;counts[kind]=counts[kind]+1
        local title=X.favorite_display_title(p,meta,stream_titles)
        local sub=is_web and online_source_tag(p) or (kind=='Music' and ((meta.artist or '')..(meta.album and meta.album~='' and (' · '..meta.album) or '')) or X.basename(X.dirname(p)))
        if sub=='' then sub=kind end
        local hay=(title..' '..sub..' '..p):lower()
        if (X.fav_filter=='All' or X.fav_filter==kind) and (q=='' or hay:find(q,1,true)) then
            local item={path=p,title=title,sub=sub,kind=kind,is_web=is_web,thumb=not is_web and {path=p,preview_shape=kind=='Music' and 'music-cover' or nil} or nil}
            item.fn=function()
                if item.is_web then X.online_load(item.path,false);close_ui() else X.play(item.path) end
            end
            filtered[#filtered+1]=item
        end
    end
    fav_rows_cache={paths=all_paths,empty=#all_paths==0,filter=X.fav_filter,q=q,rev=X.index_rev or 0,
        meta_rev=X.online_meta_rev or 0,lang=prefs.language,fav_meta=X.library and X.library.favorite_metadata,
        hn=#hist,h1=hist[1],rows=filtered,counts=counts}
    return filtered,counts
end

function X.draw_favorites_deck()
    local w,h=X.page_size()
    local x,y=frame(w,h,'お気に入り','FAVORITES')
    local filtered,counts=X.favorites_rows()
    local bar_y=y+52;local bar_h=28
    local tabs={{'All','すべて','All'},{'Music','好きな曲',w>=690 and 'Liked songs' or 'Music'},
        {'Videos','お気に入り動画',w>=690 and 'Favorite videos' or 'Videos'},{'Online','オンライン','Online'}}
    local queue_label=X.language_text('全追加','Queue all')
    local play_label=X.language_text('全再生','Play all')
    local qw=math.min(math.floor((w-24)*.32),math.max(78,math.ceil(X.text_width(queue_label,10,EN))+28))
    local pw=math.min(math.floor((w-24)*.32),math.max(72,math.ceil(X.text_width(play_label,10,EN,false))+30))
    local actions_width=#filtered>0 and qw+pw+14 or 0
    local compact=prefs.favorites_view=='Compact'
    local views={'Cards','Compact'}
    local vw=68
    for _,name in ipairs(views) do vw=math.max(vw,math.ceil(X.text_width(X.ui_text(name),11,EN,false))+18) end
    local view_w=vw*2+4
    local in_footer=w-24<view_w+actions_width+118
    local reserve=in_footer and 0 or view_w+14
    local tab_items,wrapped=filter_tab_layout(tabs,counts,w-24,actions_width+118+reserve)
    local function choose_view(name)
        if (prefs.favorites_view or 'Cards')==name then return end
        prefs.favorites_view=name
        save_prefs()
        dirty=true
    end
    local tx=x+12
    for _,tab in ipairs(tab_items) do
        local key,lbl,tw=tab.key,tab.label,tab.width
        local id='fav-tab-'..key
        local act=X.fav_filter==key;local hot=hover_id==id or (input_mode=='keyboard' and X.collection_focus==id)
        local fg=X.selector_face(id,tx,bar_y,tw,bar_h,act,hot)
        X.label(tx+tw/2,bar_y+bar_h/2,lbl,12,fg,5,EN,{tx+4,bar_y,tx+tw-4,bar_y+bar_h},false,true)
        hit(id,tx,bar_y,tw,bar_h,function() X.fav_filter=key;sel=1;offset=0;dirty=true end)
        tx=tx+tw+6
    end
    local controls_y=bar_y+(wrapped and bar_h+6 or 0)
    local controls_left=wrapped and x+12 or tx
    if not in_footer then
        local vx=controls_left+(wrapped and 0 or 8)
        local rail=mix(C.deep,C.panel,.24)
        bevel(vx,controls_y,view_w,bar_h,C.deep,rail,'inset')
        for i,name in ipairs(views) do
            local target=name
            local id='fav-view-'..name
            local bx=vx+2+(i-1)*vw
            local hot=tween(id,(hover_id==id or (input_mode=='keyboard' and X.collection_focus==id)) and 1 or 0)
            local sink=X.press_feedback(id)>.35 and 1 or 0
            local fg=X.legible(rail)
            if compact==(i==2) then
                local top=mix(C.chrome,C.lcd,.42+.14*hot)
                local base=mix(C.panel,C.jade,.36+.12*hot)
                bevel(bx,controls_y+2+sink,vw,bar_h-4-sink,top,base,sink>0 and 'compact_inset' or 'compact')
                fg=X.legible(mix(top,base,.5))
            elseif hot>.01 then
                X.hover_coat(bx,controls_y+2,vw,bar_h-4,C.chrome,C.panel,hot*.55)
            end
            X.label(bx+vw/2,controls_y+bar_h/2+sink,X.ui_text(name),11,fg,5,EN,{bx+3,controls_y,bx+vw-3,controls_y+bar_h},false,true)
            hit(id,bx,controls_y,vw,bar_h,function() choose_view(target) end)
        end
        controls_left=vx+view_w+6
    end
    local rx_r=x+w-12
    local sw=math.min(180,math.max(0,rx_r-controls_left-actions_width-8))
    if sw>=80 then
        rx_r=rx_r-sw
        X.draw_inline_search_bar('fav-search',rx_r,controls_y,sw,bar_h,'',X.language_text('絞り込み…','Filter…'),false,'filter')
        rx_r=rx_r-8
    end
    if #filtered>0 then
        rx_r=rx_r-qw
        local qfg,sink=X.action_key_face('fav-queue-all',rx_r,controls_y,qw,bar_h,false,false,'satin')
        local icon_dy=(prefs.font_ui or 'Zen Kaku Gothic New')=='Zen Kaku Gothic New'
            and (prefs.font_weight or 'Original')=='Original' and ((X.osd_w or W)>=W and 1.5 or 1) or nil
        X.icon_button_label('queue',rx_r,controls_y+sink,qw,bar_h,queue_label,qfg,false,nil,icon_dy)
        hit('fav-queue-all',rx_r,controls_y,qw,bar_h,function()
            local paths={}
            for i,it in ipairs(filtered) do paths[i]=it.path end
            if X.jam_queue_tracks and X.jam_queue_tracks(paths) then return end
            for _,file in ipairs(paths) do mp.commandv('loadfile',file,'append') end
            toast(X.language_text('すべて再生一覧に追加しました','Added favorites to queue'))
        end)
        rx_r=rx_r-6-pw
        local pfg,press=X.action_key_face('fav-play-all',rx_r,controls_y,pw,bar_h,false,false,'satin')
        X.icon_button_label('play',rx_r,controls_y+press,pw,bar_h,play_label,pfg,false)
        hit('fav-play-all',rx_r,controls_y,pw,bar_h,function()
            if X.jam_music_media and X.jam_music_media() then
                local paths={}
                for i,it in ipairs(filtered) do paths[i]=it.path end
                X.jam_queue_tracks(paths,true)
                return
            end
            for i,it in ipairs(filtered) do if i==1 then X.play(it.path) else mp.commandv('loadfile',it.path,'append') end end
            close_ui()
        end)
    end
    local top=88+(wrapped and bar_h+6 or 0);local avail_h=h-62-top
    local cols=w>=700 and 2 or 1
    local pitch=compact and math.max(36,36*(tonumber(prefs.text_scale) or 100)/100) or 68
    local rows=X.layout.capacity(avail_h,pitch,1)
    local cap=cols*rows
    local gap=8;local cw=X.layout.span(w-24,cols,gap);local rh=avail_h/rows
    sel=clamp(sel,1,math.max(1,#filtered))
    local _,lines,scroll_to=X.layout.grid(#filtered,cols,rows)
    X.list_geometry={x=x+12,y=y+top,w=w-24,h=avail_h,mode=mode,count=cap,columns=cols,step=cols,
        scroll=function(dir) scroll_to(math.floor(offset/cols)+dir) end}
    if #filtered==0 then
        X.empty_pane(x+12,y+top,w-24,avail_h,'favorites',
            counts.All==0 and X.language_text('お気に入りがありません','No favorites yet') or X.language_text('一致するお気に入りがありません','No favorites match this filter'),
            counts.All==0 and X.language_text('再生中に星を選ぶと、ここに保存されます。','Select the star during playback to save media here.') or nil)
    end
    for j=1,cap do local idx=offset+j;local it=filtered[idx];if it then
        local cx,cy=X.layout.position(x+12,y+top,j-1,cols,cw+gap,rh);local ch=rh-(compact and 2 or 8)
        local hot=hover_id=='favcard'..idx or hover_id=='favact'..idx
        local sel_here=input_mode=='keyboard' and sel==idx
        local a=tween('favcard'..idx,(hot or sel_here) and 1 or 0)
        local fg,subfg
        if compact then fg,subfg=deck_row(cx,cy,cw,ch,a,false,j<=cols)
        else fg,subfg=collection_tile(cx,cy,cw,ch,a) end
        local title,art=it.title,it.thumb
        if it.is_web then title,art=X.online_display(it.path,title,true) end
        local th=compact and math.min(28,ch-6) or math.min(ch-12,56)
        local tw=it.kind=='Music' and th or math.floor(th*16/9)
        local ax,ay=cx+7,cy+math.floor((ch-th)/2)
        rect(ax,ay,tw,th,C.deep)
        if art and prefs.thumbnails=='yes' then
            local shape=not it.is_web and (it.kind=='Music' and 'library-square' or 'library-frame') or nil
            X.thumb(art,ax,ay,tw,th,shape)
        else X.ui_icon('favorites',ax+tw/2,ay+th/2,20,false,C.pearl) end
        local tx,mid=ax+tw+10,cy+ch/2
        local right=cx+cw-38
        local subtitle=(X.web_drag_status and X.web_drag_status(it.path)) or it.sub
        if compact then
            local detail=subtitle and subtitle~='' and subtitle~=it.kind and right-tx>220
            local split=detail and right-math.min((right-tx)*.36,X.text_width(subtitle,11,EN,false)+12) or right
            X.label(tx,mid,title,13,fg,4,'KAIRO_MEDIA_EN',{tx,cy,split,cy+ch},sel_here,true)
            if detail then X.label(right,mid,subtitle,11,subfg,6,EN,{split+8,cy,right,cy+ch},false,true) end
        else
            X.label(tx,mid-9,title,14,fg,4,'KAIRO_MEDIA_EN',{tx,cy+2,right,mid+2},sel_here,true)
            X.label(tx,mid+10,subtitle,11,subfg,4,EN,{tx,mid+2,right,cy+ch-2},false,true)
        end
        local mx_b,my_b=cx+cw-32,mid-12
        X.row_glyph('favact'..idx,'dots',mx_b+12,my_b+12,fg,hover_id=='favact'..idx)
        local first_hit=X.blend_targets and #hits+1
        hit('favact'..idx,mx_b,my_b,24,24,function() sel=idx;X.favorite_selected=it.path;set_mode('favorite-actions') end)
        local target=hit('favcard'..idx,cx,cy,cw-34,ch,function() sel=idx;it.fn() end,idx)
        target.export_path=it.path
        if X.context_attach then X.context_attach(target,function() return X.context_favorite(it) end) end
        if first_hit then X.row_focus_bounds(first_hit,cx,cy,cw,ch) end
    end end
    X.scrollbar('scroll-fav',x,x+w-9,y+top,avail_h,lines,rows,offset/cols,scroll_to)
    local cur_p=not idle() and gp('path','') or ''
    local soft_items={{'戻る','Back',back,false,'nav'}}
    if X.fav_filter=='Music' or X.fav_filter=='All' then
        local linked=X.liked_playlist_index()
        soft_items[#soft_items+1]={linked and '曲リストを開く' or '好きな曲で作成',
            linked and 'Open liked playlist' or 'Create liked playlist',X.open_liked_playlist,false,'nav',icon='playlist'}
    end
    if cur_p~='' then
        local is_f=X.favorite_current_active and X.favorite_current_active()
        soft_items[#soft_items+1]={'現在メディア',is_f and 'Unfavorite current' or 'Favorite current',function() X.favorite(cur_p);dirty=true end,is_f,'primary',icon=is_f and 'favorite-on' or 'favorite-off'}
    end
    if in_footer then
        local target=compact and 'Cards' or 'Compact'
        soft_items[#soft_items+1]={X.ui_text(target),target,function() choose_view(target) end,false,'mode'}
    end
    X.role_soft(x+10,y+h-44,w-20,soft_items)
end

function X.draw_bookmarks_deck()
    local w,h=X.menu_size(900,500,680)
    local x,y=frame(w,h,'しおり','BOOKMARKS')
    local items,cur_p,scope=X.bookmark_rows()
    local bar_y=y+52;local bar_h=30
    local wrapped=false
    if cur_p~='' then
        local pos_s=clock(gn('time-pos',0))
        local add_lbl='+  '..X.language_text('しおり追加','Add bookmark at')..' '..pos_s
        local current=X.language_text('現在のメディア','Current media')
        local all=X.language_text('すべて','All saved')
        local function width(label,min_w)
            return math.max(min_w,math.ceil(X.text_width(label,12,EN,false))+24)
        end
        local inner=w-28
        local aw=math.min(inner,width(add_lbl,160))
        local sw1,sw2=width(current,112),width(all,90)
        wrapped=aw+sw1+sw2+14>inner
        if wrapped then
            aw=inner
            sw1=math.floor((inner-2)/2)
            sw2=inner-2-sw1
        end
        local bx,by,bh=x+14,bar_y+2,bar_h-4
        local afg,sink=X.action_key_face('bm-add-now',bx,by,aw,bh,false,true,'satin')
        X.label(bx+aw/2,by+bh/2+sink,add_lbl,12,afg,5,EN,{bx+5,by,bx+aw-5,by+bh},false,true)
        hit('bm-add-now',bx,by,aw,bh,function() X.bookmark_prompt() end)
        if wrapped then by=by+bar_h end
        local function scope_button(id,key,label,sx,sw)
            local fg,dy=X.selector_face(id,sx,by,sw,bh,scope==key,focused(id,false))
            X.label(sx+sw/2,by+bh/2+dy,label,12,fg,5,EN,{sx+4,by,sx+sw-4,by+bh},false,true)
            hit(id,sx,by,sw,bh,function() X.bm_scope=key;sel=1;offset=0;dirty=true end)
        end
        local sx2=x+w-14-sw2
        scope_button('bm-scope-cur','current',current,sx2-sw1-2,sw1)
        scope_button('bm-scope-all','all',all,sx2,sw2)
    else
        local caption=tostring(#items)..' '..X.language_text('件のしおり','saved bookmarks')
        local hint=X.language_text('再生中にしおりを追加できます','Play media to add new bookmarks')
        icon(x+28,bar_y+15,'bookmark',C.pearl,C.panel,19)
        local tx=x+46
        local split=tx+math.ceil(X.text_width(caption,13,EN,false))+18
        X.label(tx,bar_y+15,caption,13,C.pearl,4,EN,{tx,bar_y,x+w-22,bar_y+30},false,true)
        if x+w-22-split>X.text_width(hint,11,EN,false) then
            X.label(x+w-22,bar_y+15,hint,11,C.mute,6,EN,{split,bar_y,x+w-22,bar_y+30},false,true)
        end
        X.divider(tx,bar_y+30,w-44)
    end
    local top=wrapped and 120 or 90
    local available=h-66-top
    local count=X.layout.capacity(available,52,1)
    local rh=math.min(72,available/count)
    X.layout.list(x+12,y+top,w-24,available,#items,count)
    if #items==0 then
        X.empty_pane(x+12,y+top,w-24,available,'bookmark',
            X.language_text('しおりがありません','No saved bookmarks yet'),
            cur_p~='' and X.language_text('「しおり追加」で現在の位置を保存します。','Add a bookmark to save your current position.')
                or X.language_text('メディアを開いて位置を保存します。','Open media to save a position.'))
    end
    local cur_dur=cur_p~='' and gn('duration',0) or 0
    for j=1,count do local idx=offset+j;local it=items[idx];if it then
        local by=y+top+(j-1)*rh;local ch=rh-5
        local hot=hover_id=='bmrow'..idx or hover_id=='bmstamp'..idx or focused('bmren'..idx,false) or focused('bmdel'..idx,false)
        local sel_here=input_mode=='keyboard' and sel==idx
        local a=tween('bmrow'..idx,(hot or sel_here) and 1 or 0)
        local fg,subfg=stream_card(x+14,by,w-28,ch,a)
        local tx=x+24
        local title,art=it.title,nil
        if it.stream_url then
            title,art=X.online_display(it.stream_url,title,true)
        elseif not it.path:match('^%a[%w+.-]*://') and prefs.thumbnails=='yes' then
            local music=X.media_kind(it.path)=='Music'
            art={path=it.path,preview_time=not music and it.time or nil,preview_shape=music and 'music-cover' or nil}
        end
        local stamp=clock(it.time)
        local stamp_end=x+w-116
        local right_lim=stamp_end-math.ceil(X.text_width(stamp,11,NUM))-16
        if art and right_lim-tx>=170 then
            local is_sq=art.preview_shape=='music-cover'
            local th=math.min(38,ch-8);local tw=math.floor(th*(is_sq and 1 or 16/9))
            local ty=by+math.floor((ch-th)/2)
            X.shadow(tx-1,ty-1,tw+2,th+2,.7)
            rect(tx-1,ty-1,tw+2,th+2,mix(C.line,C.edge,.22))
            rect(tx,ty,tw,th,C.black)
            X.thumb(art,tx,ty,tw,th)
            tx=tx+tw+10
        end
        local stamp_fg,press=X.micro_key_face('bmstamp'..idx,right_lim+3,by+ch/2-11,stamp_end-right_lim+2,22,false,'framed')
        X.label((right_lim+stamp_end)/2+4,by+ch/2+press,stamp,11,stamp_fg,5,NUM,{right_lim+5,by,stamp_end+3,by+ch},false,true)
        hit('bmstamp'..idx,right_lim+3,by+ch/2-11,stamp_end-right_lim+2,22,function()
            X.bookmark_edit_time(it.path,it.index,it)
        end)
        -- The timestamp button already identifies unnamed bookmarks.
        local bottom=by+ch-((it.is_cur and cur_dur>0) and 9 or 2)
        local mid=(by+2+bottom)/2
        local export_status=X.web_drag_status and X.web_drag_status(it.path)
        if export_status then
            X.label(tx,mid-9,it.name==stamp and title or it.name,13,fg,4,'KAIRO_MEDIA_EN',{tx,by+2,right_lim,mid},sel_here,true)
            X.label(tx,mid+8,export_status,11,subfg,4,EN,{tx,mid,right_lim,bottom},false,true)
        elseif it.name==stamp and title and title~='' then
            X.label(tx,mid,title,13,fg,4,'KAIRO_MEDIA_EN',{tx,by+2,right_lim,bottom},sel_here,true)
        else
            X.label(tx,mid-9,it.name,13,fg,4,'KAIRO_MEDIA_EN',{tx,by+2,right_lim,mid},sel_here,true)
            X.label(tx,mid+8,title,11,subfg,4,'KAIRO_MEDIA_EN',{tx,mid,right_lim,bottom},false,true)
        end
        if it.is_cur and cur_dur>0 then
            local bw_p=math.min(220,math.max(0,right_lim-tx-8))
            local frac=clamp(it.time/cur_dur,0,1)
            rect(tx,by+ch-7,bw_p,2,C.line)
            rect(tx,by+ch-7,bw_p*frac,2,C.jade)
            rect(tx+bw_p*frac-2,by+ch-9,4,6,C.pearl)
        end
        local del_x=x+w-42;local ren_x=del_x-56;local btn_y=by+math.floor((ch-22)/2)
        local rfg,dy=X.micro_key_face('bmren'..idx,ren_x,btn_y,50,22,false,'satin')
        txt(ren_x+25,btn_y+11+dy,X.language_text('名前','Name'),11,rfg,5,EN,nil,false,true)
        local first_hit=X.blend_targets and #hits+1
        hit('bmren'..idx,ren_x,btn_y,50,22,function()
            X.text_input('Bookmark name',it.name==stamp and '' or it.name,function(n) if n~='' and #n<=240 then X.bookmark_modify(it.path,it.index,n:gsub('[\r\n]',' ')) end end)
        end)
        local dfg,sink=X.micro_key_face('bmdel'..idx,del_x,btn_y,24,22,false,'satin')
        X.icon_button_label('trash',del_x,btn_y+sink,24,22,'×',dfg,true)
        hit('bmdel'..idx,del_x,btn_y,24,22,function()
            sel=idx
            X.bookmark_selected={path=it.path,index=it.index,item=it}
            set_mode('bookmark-delete')
        end)
        local target=hit('bmrow'..idx,x+12,by,right_lim-x-9,ch,function()
            sel=idx;it.fn()
        end,idx)
        target.export_path=it.path
        if X.context_attach then X.context_attach(target,it.context) end
        if first_hit then X.row_focus_bounds(first_hit,x+14,by,w-28,ch) end
    end end
    X.scrollbar('scroll-bm',x,x+w-9,y+top,available,#items,count,offset,function(v) offset=v;sel=clamp(sel,offset+1,math.min(#items,offset+count)) end)
    local action=cur_p~='' and {'クイック追加','Quick bookmark',X.bookmark_quick,false,'primary',icon='bookmark-add'}
        or {'ファイル','Open media',function() open_media() end,false,'primary'}
    X.role_soft(x+10,y+h-44,w-20,{{'戻る','Back',back,false,'nav'},action})
end

-- Keep the toolbar's four corners square and all its faces on one baseline.
local function history_toolbar_face(x,y,w,h,top,bottom,rim)
    top,bottom=X.layout.surface(top,bottom)
    rect(x,y,w,h,rim)
    X.finished_gradient(x+1,y+1,w-2,h-2,top,bottom)
    return X.legible(mix(top,bottom,X.layout.surface_position(.5,h)))
end

local function history_toolbar_field(x,y,w,h,rim)
    -- The filter remains recessed, but shares the tabs' rim and corners.
    history_toolbar_face(x,y,w,h,mix(C.deep,C.black,.22),mix(C.deep,C.panel,.40),rim)
end

local function history_toolbar_action(id,x,y,w,h,caption,size,selected,quiet,fn)
    local hot=tween(id,focused(id,false) and 1 or 0)
    local pressed=X.press_feedback(id)>.35
    local rest_top=mix(C.panel,C.chrome,quiet and .29 or .52)
    local rest_bottom=mix(C.deep,C.panel,quiet and .57 or .73)
    if selected or pressed then
        rest_top=mix(rest_top,C.jade,selected and .30 or .12)
        rest_bottom=mix(rest_bottom,C.jade,selected and .32 or .14)
    end
    local rim=mix(C.line,selected and C.jade or C.edge,selected and .42+.24*hot or .20+.46*hot)
    local fg=history_toolbar_face(x,y,w,h,mix(rest_top,C.lcd,.22*hot),mix(rest_bottom,C.chrome,.24*hot),rim)
    X.label(x+w/2,y+h/2,caption,size,fg,5,EN,{x+4,y,x+w-4,y+h},false,true)
    hit(id,x,y,w,h,fn)
end

function X.draw_history_deck()
    local w,h=X.page_size()
    local x,y=frame(w,h,'再生履歴','RECENT MEDIA')
    X.recent_filter=X.recent_filter or 'All'
    local filtered,counts=X.recent_entries(X.recent_filter,X.query)
    local bar_y=y+52;local bar_h=28
    local caption_size=X.text_field_size(bar_h-2)
    local tabs={{'All','すべて','All'},{'Music','音楽','Music'},{'Videos','動画','Videos'},{'Online','オンライン','Online'}}
    local clear_label=X.language_text('消去','Clear')
    local remove_label=X.language_text('削除','Remove')
    local done_label=X.language_text('完了','Done')
    local rm_on=X.history_remove_mode==true
    local clear_w=math.max(58,math.ceil(X.text_width(clear_label,caption_size,EN,false))+20)
    local remove_w=math.max(68,math.ceil(math.max(X.text_width(remove_label,caption_size,EN,false),
        X.text_width(done_label,caption_size,EN,false)))+20)
    local actions_w=counts.All>0 and clear_w+remove_w+14 or 0
    local tab_items,wrapped=filter_tab_layout(tabs,counts,w-24,actions_w+114,caption_size)
    local rail_x=x+12
    local rail_w=4
    for _,tab in ipairs(tab_items) do rail_w=rail_w+tab.width end
    local rail_top,rail_bottom=mix(C.deep,C.black,.19),mix(C.deep,C.panel,.34)
    local rail_fg=history_toolbar_face(rail_x,bar_y,rail_w,bar_h,rail_top,rail_bottom,C.line)
    local tx=rail_x+2
    for _,tab in ipairs(tab_items) do
        local key,lbl,tw=tab.key,tab.label,tab.width
        local id='hist-tab-'..key
        local hot=tween(id,focused(id,false) and 1 or 0)
        local fg=rail_fg
        if X.recent_filter==key then
            local top=mix(C.chrome,C.lcd,.35+.14*hot)
            local bottom=mix(C.panel,C.jade,.31+.12*hot)
            fg=history_toolbar_face(tx,bar_y,tw,bar_h,top,bottom,mix(C.line,C.edge,.46+.38*hot))
        elseif hot>.01 then
            fg=history_toolbar_face(tx,bar_y,tw,bar_h,mix(rail_top,C.chrome,.37*hot),
                mix(rail_bottom,C.chrome,.32*hot),mix(C.line,C.edge,.54*hot))
        end
        X.label(tx+tw/2,bar_y+bar_h/2,lbl,caption_size,fg,5,EN,{tx+4,bar_y,tx+tw-4,bar_y+bar_h},false,true)
        hit(id,tx,bar_y,tw,bar_h,function() X.recent_filter=key;sel=1;offset=0;dirty=true end)
        tx=tx+tw
    end
    local controls_y=bar_y+(wrapped and bar_h+6 or 0)
    local controls_left=wrapped and x+12 or tx+10
    local rx_r=x+w-12
    if counts.All>0 then
        rx_r=rx_r-clear_w
        history_toolbar_action('hist-clear',rx_r,controls_y,clear_w,bar_h,clear_label,caption_size,false,true,
            function() X.history_remove_mode=nil;X.history_clear_origin='history';set_mode('confirm') end)
        rx_r=rx_r-6-remove_w
        history_toolbar_action('hist-rm',rx_r,controls_y,remove_w,bar_h,rm_on and done_label or remove_label,caption_size,rm_on,false,
            function() X.history_remove_mode=not X.history_remove_mode;dirty=true end)
        rx_r=rx_r-8
    end
    local sw=math.min(184,math.max(0,rx_r-controls_left))
    if sw>=80 then
        rx_r=rx_r-sw
        X.draw_inline_search_bar('hist-search',rx_r,controls_y,sw,bar_h,'',X.language_text('絞り込み…','Filter…'),false,'filter',history_toolbar_field)
    end
    local top=88+(wrapped and bar_h+6 or 0)
    local available=h-64-top
    local cols=w>=680 and 2 or 1
    local gap=8
    local rows=X.layout.capacity(available,cols==2 and 64 or 58,1)
    local cap=rows*cols
    local rh=math.min(76,available/rows)
    local cw=X.layout.span(w-24,cols,gap)
    sel=clamp(sel,1,math.max(1,#filtered))
    local count,lines,scroll_to=X.layout.grid(#filtered,cols,rows)
    X.list_geometry={x=x+12,y=y+top,w=w-24,h=available,mode=mode,count=cap,columns=cols,step=cols,
        scroll=function(dir) scroll_to(math.floor(offset/cols)+dir) end}
    if #filtered==0 then
        X.empty_pane(x+12,y+top,w-24,available,'history',
            counts.All==0 and X.language_text('履歴がありません','No recent media yet') or X.language_text('一致する履歴がありません','No recent media matches this filter'))
    end
    for j=1,cap do local idx=offset+j;local entry=filtered[idx];if entry then
        local it=entry.item
        local cx,by=X.layout.position(x+12,y+top,j-1,cols,cw+gap,rh)
        local ch=rh-6
        local hot=hover_id=='hrow'..idx
        local sel_here=input_mode=='keyboard' and sel==idx
        local a=tween('hrow'..idx,(hot or sel_here or (rm_on and hover_id=='del'..idx)) and 1 or 0)
        local fg,subfg=history_card(cx,by,cw,ch,a)
        local ix=cx+10
        local title,art=entry.title,nil
        if entry.is_server then art=X.recent_server_art(it)
        elseif entry.is_web then title,art=X.online_display(it.path,title,true) end
        if (not entry.is_web or art) and prefs.thumbnails=='yes' then
            local is_sq=entry.kind=='Music'
            local lane=cols==2 and 58 or 78
            local th=math.min(cols==2 and 42 or 44,ch-10)
            local tw=is_sq and th or math.min(lane,math.floor(th*16/9))
            if not is_sq then th=math.floor(tw*9/16+.5) end
            local ty=by+math.floor((ch-th)/2)
            local titem=art or (is_sq and {path=it.path,duration=it.duration,preview_shape='music-cover'} or it)
            local start=ix
            ix=start+math.floor((lane-tw)/2)
            rect(ix-1,ty-1,tw+2,th+2,C.line)
            rect(ix,ty,tw,th,C.black)
            X.thumb(titem,ix,ty,tw,th,is_sq and 'music-cover' or nil)
            ix=start+lane+10
        elseif entry.is_web and not entry.is_server then
            local bw_tag=52;local ty=by+math.floor((ch-20)/2)
            rect(ix,ty,bw_tag,20,C.deep);rect(ix,ty,bw_tag,1,C.line)
            txt(ix+bw_tag/2,ty+10,online_source_tag(it.path),8,C.jade,5,NUM,nil,true,true)
            ix=ix+bw_tag+10
        end
        local edge=rm_on and (cx+cw-46) or (cx+cw-10)
        local pad=math.max(5,math.floor((ch-38)/2))
        local bar_y=by+ch-pad-3
        local top_y=by+pad-1
        local split=top_y+math.floor((bar_y-top_y-4)*.55)
        local time_str=clock(it.pos)..' / '..clock(it.duration)
        local time_w=math.ceil(X.text_width(time_str,9,NUM))+8
        X.label(ix,(top_y+split)/2,title,cols==2 and 13 or 15,fg,4,'KAIRO_MEDIA_EN',{ix,top_y,edge,split},sel_here and not rm_on,true)
        local kind_lbl=not entry.kind and X.language_text('ウェブ','WEB') or (entry.kind=='Music' and X.language_text('音楽','AUDIO') or X.language_text('動画','VIDEO'))
        local sub_txt=(X.web_drag_status and X.web_drag_status(it.path)) or kind_lbl..' · '..(entry.is_server and (it.artist or it.album or X.ui_text('Media servers')) or entry.is_web and online_host(it.path) or X.basename(X.dirname(it.path)))
        X.label(ix,(split+bar_y-3)/2,sub_txt,10,subfg,4,EN,{ix,split,edge-time_w,bar_y-3},false,true)
        X.label(edge,(split+bar_y-3)/2,time_str,9,fg,6,NUM,{edge-time_w,split,edge+2,bar_y-3})
        local pw=edge-ix
        if pw>4 then
            bevel(ix-1,bar_y-1,pw+2,5,C.line,C.panel,'compact_inset')
            rect(ix,bar_y,pw,3,mix(C.deep,C.black,.5))
            if entry.progress>0 then rect(ix,bar_y,clamp(math.floor(pw*entry.progress+.5),2,pw),3,C.jade) end
        end
        if rm_on then
            local rx_del=cx+cw-40;local ry_del=by+math.floor((ch-20)/2);local bw_del=32
            X.row_glyph('del'..idx,'trash',rx_del+bw_del/2,ry_del+10,fg,hover_id=='del'..idx or sel_here)
            hit('del'..idx,rx_del,ry_del,bw_del,20,function() sel=idx;X.history_remove(it) end,idx)
            if X.blend_targets then X.row_focus_bounds(#hits,cx,by,cw,ch) end
        else
            local target=hit('hrow'..idx,cx,by,cw,ch,function() sel=idx;recent(it) end,idx)
            target.export_path=it.path
            if X.context_attach then X.context_attach(target,function() return X.context_recent(it) end) end
        end
    end end
    X.scrollbar('scroll-hist',x,x+w-9,y+top,available,lines,rows,offset/cols,scroll_to)
    local soft_items={{'戻る','Back',function() if X.history_remove_mode then X.history_remove_mode=nil;dirty=true else back() end end,false,'nav'}}
    if #filtered>0 then
        soft_items[#soft_items+1]={'最新を再開','Resume latest',function() recent(filtered[1].item) end,false,'primary'}
    end
    if #filtered>0 and not rm_on then
        soft_items[#soft_items+1]={'プレイリストに追加','Add to playlist',function()
            local entry=filtered[sel]
            if entry and entry.item.path then X.pick_playlist({entry.item.path}) end
        end,false,'nav'}
    end
    X.role_soft(x+10,y+h-44,w-20,soft_items)
end

-- Playlist edits replace the items table. Keep only four paths per live list,
-- and refresh after metadata changes without walking long lists every frame.
local cover_sets=setmetatable({},{__mode='k'})
local function playlist_tiles(items)
    local cached=cover_sets[items]
    local now=mp.get_time()
    if cached and (cached.rev~=X.index_rev or now>=cached.expires or cached.failures~=X.failed) then cached=nil end
    if cached and not cached.refresh then return cached end
    local tiles={rev=X.index_rev,expires=cached and cached.expires or now+15,
        failures=X.failed,skip=cached and cached.skip or {}}
    local seen={}
    for _,track in ipairs(items) do
        local p=track.path
        if p and not tiles.skip[p] and not p:find('://',1,true) then
            local key=X.key(p)
            if X.media_kind(p,key)=='Music' then
                local tags=X.library.media[key] or {}
                local override=X.library.overrides[key] or {}
                local album=override.album or tags.album
                local id=key
                if album and album~='' then
                    id=(album..'\n'..(tags.albumartist or override.artist or tags.artist or '')):lower()
                end
                if not seen[id] then
                    seen[id]=true
                    tiles[#tiles+1]=p
                    if #tiles==4 then break end
                end
            end
        end
    end
    cover_sets[items]=tiles
    return tiles
end

local function playlist_mosaic(items,x,y,size)
    if #items<4 then return false end
    local tiles=playlist_tiles(items)
    if #tiles<4 then return false end
    local start=#X.thumbs
    local half=size/2
    local ready=true
    local sources={}
    for i,p in ipairs(tiles) do
        local dx,dy=(i-1)%2,math.floor((i-1)/2)
        local ok=X.thumb({path=p,silent_preview=true},x+dx*half,y+dy*half,half,half,'music-cover')
        local t=X.thumbs[start+i]
        if not ok then ready=false end
        -- Try the next song when a cover is missing or shared by multiple tracks.
        if t and (sources[t.path] or (not ok and X.failed[t.path] and not X.cover_ready_to_retry(t.path))) then
            tiles.skip[p]=true
            tiles.refresh=true
            ready=false
            dirty=true
        end
        if t then sources[t.path]=true end
    end
    if not ready then
        -- Leave pending requests in the normal worker queue. Never display a partial grid.
        for i=#X.thumbs,start+1,-1 do
            if X.thumbs[i].ready then table.remove(X.thumbs,i) end
        end
    end
    return ready
end

function X.draw_playlist_cover(list,x,y,size,editable)
    local custom=list and list.cover
    local first=list and list.items[1]
    local ready=false
    if prefs.thumbnails=='yes' then
        if type(custom)=='string' and X.cached_info(custom) then
            ready=X.thumb({path=custom,still_image=true,silent_preview=true},x,y,size,size,'music-cover')
        elseif first then
            ready=playlist_mosaic(list.items,x,y,size)
            if not ready then ready=X.thumb({path=first.path,silent_preview=true},x,y,size,size,'music-cover') end
        end
    end
    if not ready then icon(x+size/2,y+size/2,'playlist',C.mute,C.deep,math.min(44,size-10)) end
    if editable then hit('pl-cover',x,y,size,size,function() X.playlist_cover_menu(x,y,size) end) end
end
function X.draw_saved_playlists_deck()
    local data=get_list()
    local w,h=X.page_size()
    local x,y=frame(w,h,'プレイリスト','SAVED PLAYLISTS')
    local items={}
    for i=4,#data do items[#items+1]=data[i] end
    local top=54
    local available=h-62-top
    local cols=w>=820 and 3 or (w>=560 and 2 or 1)
    local gap=8
    local rows=X.layout.capacity(available,84,1)
    local cap=rows*cols
    local rh=math.min(104,available/rows)
    local cw=X.layout.span(w-24,cols,gap)
    sel=clamp(sel,4,math.max(4,#data))
    local count,lines,scroll_to=X.layout.grid(#items,cols,rows,3)
    X.list_geometry={x=x+12,y=y+top,w=w-24,h=available,mode=mode,count=cap,columns=cols,step=cols,fixed=3,min_sel=4,
        scroll=function(dir) scroll_to(math.floor(offset/cols)+dir) end}
    if #items==0 then
        X.empty_pane(x+12,y+top,w-24,available,'playlist',
            X.ui_text('No saved playlists'),
            X.language_text('プレイリストを作成するか、M3U ファイルを読み込みます。','Create a playlist or import an M3U file.'))
    end
    for j=1,cap do local idx=offset+j;local v=items[idx];if v then
        local data_idx=idx+3
        local cx,by=X.layout.position(x+12,y+top,j-1,cols,cw+gap,rh)
        local ch=rh-8
        local hot=hover_id=='plcard'..idx
        local sel_here=input_mode=='keyboard' and sel==data_idx
        local a=tween('plcard'..idx,(hot or sel_here) and 1 or 0)
        local fg,subfg=collection_tile(cx,by,cw,ch,a)
        local art_s=math.min(58,ch-16)
        local ax,ay=cx+10,by+math.floor((ch-art_s)/2)
        rect(ax-1,ay-1,art_s+2,art_s+2,C.line)
        rect(ax,ay,art_s,art_s,C.deep)
        X.draw_playlist_cover(v.playlist,ax,ay,art_s)
        local tx=ax+art_s+12
        local right=cx+cw-24
        local n=tonumber(v.sub) or 0
        local count_lbl=tostring(n)..' '..X.language_text('曲',n==1 and 'track' or 'tracks')
        X.label(tx,by+ch*.37,v.title,15,fg,4,'KAIRO_MEDIA_EN',{tx,by+6,right,by+ch*.58},sel_here,true)
        X.label(tx,by+ch*.68,count_lbl,11,fg=='000000' and subfg or C.jade,4,NUM,{tx,by+ch*.52,right,by+ch-6},false,true)
        txt(cx+cw-13,by+ch/2,'›',14,subfg,5,EN)
        local target=hit('plcard'..idx,cx,by,cw,ch,function() sel=data_idx;v.fn() end,data_idx)
        if X.context_attach then X.context_attach(target,v.context) end
    end end
    X.scrollbar('scroll-saved-pl',x,x+w-9,y+top,available,lines,rows,offset/cols,scroll_to)
    local soft_items={{'戻る','Back',back,false,'nav'}}
    if data[1] then soft_items[#soft_items+1]={'新規作成',data[1].title,data[1].fn,false,'primary'} end
    if data[2] then soft_items[#soft_items+1]={'読み込み',data[2].title,data[2].fn,false,'nav'} end
    if data[3] then soft_items[#soft_items+1]={'キュー',data[3].title,data[3].fn,false,'mode'} end
    X.role_soft(x+10,y+h-44,w-20,soft_items)
end

function X.track_drag_update(x,y,scroll)
    local d,g=X.track_drag,X.list_geometry
    if not d then return end
    local target
    if mode=='saved-tracks' and g and g.mode==mode and g.pitch and
        x>=g.x and x<g.x+g.w and y>=g.y and y<g.y+g.h then
        local dir=y<g.y+12 and -1 or y>=g.y+g.h-12 and 1 or 0
        if scroll and dir~=0 and mp.get_time()>=d.next_scroll then
            g.scroll(dir)
            d.next_scroll=mp.get_time()+.16
            dirty=true
        end
        target=math.min(g.total,offset+math.floor((y-g.y)/g.pitch)+1)
    end
    if target~=d.target then
        d.origin=d.position or d.target or d.from
        d.started=mp.get_time()
        d.target=target
        if not target then d.position=d.from end
        dirty=true
    end
end

-- Preview the move without mutating the saved array until release.
local function preview_index(idx,d)
    if not d or not d.target then return idx end
    if idx==d.target then return d.from end
    if idx>=d.from and idx<d.target then return idx+1 end
    if idx<=d.from and idx>d.target then return idx-1 end
    return idx
end

function X.draw_saved_tracks_deck()
    local data=get_list()
    local title,total,playlist=X.playlist_heading()
    local w,h=X.page_size()
    local x,y=frame(w,h,'プレイリスト','PLAYLIST TRACKS')
    local tracks={}
    for i=4,#data do tracks[#tracks+1]=data[i] end
    local top_y=y+54
    local body_h=h-108
    local two_col=w>=640
    local side_w=two_col and math.min(250,math.floor(w*.285)) or (w-24)
    local side_h=two_col and body_h or 118
    local sx,sy=x+12,top_y
    local well=mix(C.panel,C.deep,.42)
    rect(sx,sy,side_w,side_h,C.line)
    rect(sx+1,sy+1,side_w-2,side_h-2,well)
    X.finished_gradient(sx+1,sy+1,side_w-2,math.min(36,side_h-2),mix(well,C.chrome,.27),well)
    local util_actions=X.playlist_deck_actions and X.playlist_deck_actions() or {}
    if two_col then
        local art_s=math.min(156,side_w-36,math.max(82,side_h-210))
        local ax,ay=sx+math.floor((side_w-art_s)/2),sy+14
        rect(ax-1,ay-1,art_s+2,art_s+2,C.line)
        rect(ax,ay,art_s,art_s,C.black)
        X.draw_playlist_cover(playlist,ax,ay,art_s,true)
        local ty=ay+art_s+14
        X.label(sx+side_w/2,ty,title,16,C.pearl,5,'KAIRO_MEDIA_EN',{sx+10,ty-12,sx+side_w-10,ty+12},false,true)
        local cnt_lbl=tostring(total)..' '..X.language_text('曲',total==1 and 'track' or 'tracks')
        if hover_id=='pl-cover' then cnt_lbl=X.language_text("画像変更","Edit cover") end
        X.label(sx+side_w/2,ty+19,cnt_lbl,11,C.jade,5,NUM,{sx+10,ty+10,sx+side_w-10,ty+30},false,true)
        local btn_h=28;local sm_h=24;local btn_gap=6
        local block_h=2*btn_h+btn_gap+10+2*sm_h+btn_gap
        local btn_y=sy+side_h-12-block_h
        local act_icons={'play','queue'}
        for bi=1,2 do
            local act=data[bi]
            if act then
                local by_i=btn_y+(bi-1)*(btn_h+btn_gap)
                local bhot=focused('pl-act-'..bi,false)
                local bfg,sink=X.action_key_face('pl-act-'..bi,sx+12,by_i,side_w-24,btn_h,bhot,false,'satin')
                local icon_dy=bi==2 and (prefs.font_ui or 'Zen Kaku Gothic New')=='Zen Kaku Gothic New'
                    and (prefs.font_weight or 'Original')=='Original' and ((X.osd_w or W)>=W and 1.5 or 1) or nil
                X.icon_button_label(act_icons[bi],sx+16,by_i+sink,side_w-30,btn_h,X.ui_text(act.title),bfg,false,nil,icon_dy)
                hit('pl-act-'..bi,sx+12,by_i,side_w-24,btn_h,act.fn)
            end
        end
        local grid_y=btn_y+2*btn_h+btn_gap+10
        local cell_w=(side_w-24-btn_gap)/2
        for ui,uact in ipairs(util_actions) do
            local col=(ui-1)%2;local row=math.floor((ui-1)/2)
            local ux=sx+12+col*(cell_w+btn_gap);local uy=grid_y+row*(sm_h+btn_gap)
            local ufg,sink=X.micro_key_face('pl-util-'..ui,ux,uy,cell_w,sm_h,false)
            X.label(ux+cell_w/2,uy+sm_h/2+sink,X.language_text(uact[1],uact[2]),10,ufg,5,EN,{ux+4,uy,ux+cell_w-4,uy+sm_h},false,true)
            hit('pl-util-'..ui,ux,uy,cell_w,sm_h,uact[3])
        end
    else
        local art_s=64;local ax,ay=sx+10,sy+10
        rect(ax-1,ay-1,art_s+2,art_s+2,C.line);rect(ax,ay,art_s,art_s,C.black)
        X.draw_playlist_cover(playlist,ax,ay,art_s,true)
        X.label(ax+art_s+12,ay+22,title,16,C.pearl,4,'KAIRO_MEDIA_EN',{ax+art_s+10,ay,sx+side_w-12,ay+36},false,true)
        local cnt_lbl=tostring(total)..' '..X.language_text('曲',total==1 and 'track' or 'tracks')
        if hover_id=='pl-cover' then cnt_lbl=X.language_text("画像変更","Edit cover") end
        X.label(ax+art_s+12,ay+44,cnt_lbl,11,C.jade,4,NUM,{ax+art_s+10,ay+34,sx+side_w-12,ay+56},false,true)
        local bw=(side_w-20-12)/3
        for bi=1,3 do
            local act=data[bi]
            if act then
                local bx_i=sx+10+(bi-1)*(bw+6);local by_i=sy+side_h-34
                local bfg,sink=X.action_key_face('pl-act-'..bi,bx_i,by_i,bw,26,false,false,'satin')
                X.label(bx_i+bw/2,by_i+13+sink,X.ui_text(act.title),11,bfg,5,EN,{bx_i+4,by_i,bx_i+bw-4,by_i+26},false,true)
                hit('pl-act-'..bi,bx_i,by_i,bw,26,act.fn)
            end
        end
    end
    local rx=two_col and (sx+side_w+10) or sx
    local ry=two_col and sy or (sy+side_h+8)
    local rw=two_col and (w-24-side_w-10) or side_w
    local rh_box=two_col and body_h or math.max(80,body_h-side_h-8)
    rect(rx,ry,rw,rh_box,C.line)
    rect(rx+1,ry+1,rw-2,rh_box-2,mix(C.panel,C.deep,.42))
    local drag=X.track_drag
    if drag and not drag.target then
        X.deck_heading(rx+1,ry+1,rw-2,'離してキャンセル','RELEASE TO CANCEL')
    elseif drag then
        X.deck_heading(rx+1,ry+1,rw-2,'曲順を変更','REORDER TRACKS',tostring(total))
    else
        X.deck_heading(rx+1,ry+1,rw-2,'トラック','TRACKS',tostring(total))
    end
    local list_top=ry+28
    local list_h=math.max(40,rh_box-32)
    local count=X.layout.capacity(list_h,44,1)
    local row_h=math.min(52,list_h/count)
    sel=clamp(sel,4,math.max(4,#data))
    offset=clamp(offset,0,math.max(0,#tracks-count))
    if input_mode=='keyboard' then
        local idx_sel=sel-3
        if idx_sel<offset+1 then offset=math.max(0,idx_sel-1) elseif idx_sel>offset+count then offset=idx_sel-count end
    end
    local track_w=rw-8-X.layout.scroll_gutter(#tracks,count,8)
    X.list_geometry={mode=mode,x=rx+4,y=list_top+shift,w=track_w,h=row_h*math.min(count,#tracks),pitch=row_h,total=#tracks,count=count,fixed=3,min_sel=4,
        scroll=function(dir) offset=clamp(offset+dir,0,math.max(0,#tracks-count)) end}
    if #tracks==0 then
        X.empty_pane(rx+6,list_top,rw-12,list_h,'playlist',X.ui_text('Playlist is empty'))
    end
    local covers={}
    local lifted=drag and drag.target
    local lift_y
    if lifted then
        local duration=math.min(.12,X.motion_ms()*.00065)
        local t=duration>0 and drag.started and clamp((mp.get_time()-drag.started)/duration,0,1) or 1
        -- Retarget from the last painted position, including on quick reversals.
        drag.position=lifted+((drag.origin or lifted)-lifted)*(1-t)^3
        if t<1 then active_animation=true end
        local slot=clamp(drag.position-offset,1,math.min(count,#tracks))
        lift_y=list_top+(slot-1)*row_h
    end
    -- Paint the lifted card last so it slides above the surrounding rows.
    local function draw_track(idx,moving)
        local v=tracks[preview_index(idx,drag)]
        if not v then return end
        local j=idx-offset
        local data_idx=idx+3
        local by=moving and lift_y or list_top+(j-1)*row_h
        local ch=row_h
        local landed=X.track_drop and X.track_drop.target==idx
        local hovered=hover_id=='pltr'..idx or hover_id=='plgrip'..idx
            or hover_id=='pl-queue'..idx or hover_id=='pl-trash'..idx
        local hot=not drag and hovered
        local sel_here=input_mode=='keyboard' and sel==data_idx
        local a=tween('pltr'..idx,(hot or sel_here) and 1 or 0)
        local fg,subfg
        if moving then
            local top=mix(C.chrome,C.jade,.52)
            local bottom=mix(C.panel,C.jade,.36)
            bevel(rx+5,by+2,track_w-2,ch-4,top,bottom,'raised')
            fg=X.legible(mix(top,bottom,.42))
            subfg=mix(fg,bottom,.18)
        else
            fg,subfg=deck_row(rx+4,by,track_w,ch,drag and 0 or a,landed,j==1)
        end
        local grip='plgrip'..idx
        local cy=by+ch/2
        local ink=moving and fg or mix(subfg,C.lcd,drag and 0 or a)
        -- The row animates as one surface, but each control keeps its own hit area.
        local focus=X.blend_targets and {x=rx+4,y=by+shift,w=track_w,h=ch}
        for dy=-1,1 do
            for dx=0,1 do rect(rx+14+dx*4,cy+dy*4-1,2,2,ink) end
        end
        if #tracks>1 then
            hit(grip,rx+4,by,26,ch,function()
                X.track_drop=nil
                X.track_drag={from=idx,target=idx,row=v,next_scroll=mp.get_time()+.35}
            end)
            hits[#hits].focus_bounds=focus
        end
        local tx=rx+34
        if rw>=340 then
            txt(rx+44,cy,string.format('%02d',idx),10,moving and fg or C.jade,5,NUM)
            tx=rx+60
        end
        if prefs.thumbnails=='yes' and v.sub and v.sub~='' then
            local th=math.min(30,ch-8)
            local ty=by+math.floor((ch-th)/2)
            rect(tx-1,ty-1,th+2,th+2,C.line);rect(tx,ty,th,th,C.black)
            -- Bitmap overlays sit above ASS. Don't let another cover bleed through.
            if moving or not lift_y or ty+th<=lift_y or ty>=lift_y+ch then
                covers[#covers+1]={path=v.sub,x=tx,y=ty,size=th}
            end
            tx=tx+th+10
        end
        local right=rx+4+track_w-64
        X.label(tx,by+ch*.35,v.title,13,fg,4,'KAIRO_MEDIA_EN',{tx,by+2,right,by+ch*.58},sel_here,true)
        X.label(tx,by+ch*.70,(X.web_drag_status and X.web_drag_status(v.sub)) or X.saved_playlist_track_subtitle(v.sub),9,subfg,4,'KAIRO_MEDIA_EN',{tx,by+ch*.52,right,by+ch-2},false,true)
        local target=hit('pltr'..idx,rx+30,by,right-rx-26,ch,function() sel=data_idx;v.fn() end,data_idx)
        target.export_path=v.sub
        target.focus_bounds=focus
        if X.context_attach then X.context_attach(target,v.context) end
        local function action(kind,left,fn)
            local id='pl-'..kind..idx
            local amt=tween(id,(not drag and hover_id==id) and 1 or 0)
            X.row_glyph(id,kind,left+15,cy,mix(C.mute,C.pearl,amt),hover_id==id)
            hit(id,left,by,30,ch,fn)
            hits[#hits].focus_bounds=focus
        end
        if not drag then
            action('queue',right+4,v.enqueue)
            action('trash',right+34,function() v.move(nil) end)
        end
    end
    for idx=offset+1,math.min(offset+count,#tracks) do
        if idx~=lifted then draw_track(idx,false) end
    end
    if lifted then draw_track(lifted,true) end
    -- Missing-art placeholders use icon slots too. Give the controls priority.
    for _,cover in ipairs(covers) do
        X.thumb({path=cover.path},cover.x,cover.y,cover.size,cover.size,'music-cover')
    end
    X.scrollbar('scroll-saved-tr',rx,rx+rw-7,list_top,list_h,#tracks,count,offset,function(v)
        offset=v;sel=clamp(sel,offset+4,math.max(offset+4,math.min(#data,offset+count+3)))
    end)
    local soft_items={{'戻る','Back',back,false,'nav'},{'ライブラリ','Library',function() X.open_library() end,false,'nav'},{'キュー','Queue',function() set_mode('playlist') end,false,'mode'}}
    X.role_soft(x+10,y+h-44,w-20,soft_items)
    X.draw_choice_dropdown(x,y,w,h)
end
