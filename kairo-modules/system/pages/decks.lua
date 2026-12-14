local online_url_row={}
function X.deck_heading(hx,hy,hw,jp,en,badge)
    bevel(hx,hy,hw,25,mix(C.panel,C.chrome,.26),C.deep,1)
    rect(hx,hy,hw,1,C.edge)
    local title=jp==en and en or X.language_text(jp,en)
    local count=type(badge)=='number'
    local reserve=badge and badge~='' and math.min(hw*.4,count and 67 or X.text_width(tostring(badge),10,NUM,false)+26) or 10
    X.label(hx+10,hy+12,title,10,C.jade,4,EN,{hx+8,hy,hx+hw-reserve,hy+25},true,true)
    if badge and badge~='' then
        local draw_badge=count and txt or X.label
        draw_badge(hx+hw-10,hy+12,tostring(badge),10,C.mute,6,NUM,{hx+hw-reserve+4,hy,hx+hw-8,hy+25},false,true,nil,true)
    end
end
-- Measure visible glyphs, not UTF-8 bytes, and reserve a separate toolbar
-- row when translated filters would collide with search/action controls.
local function filter_tab_layout(tabs,counts,width,reserve)
    local entries,total={},0
    for _,tab in ipairs(tabs) do
        local text=X.language_text(tab[2],tab[3])..'  '..tostring(counts[tab[1]])
        local tw=math.max(66,math.ceil(X.text_width(text,9,EN,false))+20)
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
    return tostring(u or ''):match('^https?://([^/%?#]+)') or tostring(u or '')
end
function X.online_rows()
    local out,seen={},{}
    local played_titles={}
    for _,item in ipairs(history or {}) do if item.web and item.title~=item.path then played_titles[item.path]=item.title end end
    local function push(url,title)
        if type(url)~='string' or not url:match('^https?://') then return end
        local k=url
        if seen[k] then return end
        seen[k]=true
        out[#out+1]={url=url,fn=function() if X.online_load(url,false) then close_ui() end end,title=(type(title)=='string' and title~='' and title) or played_titles[url] or online_host(url),tag=online_source_tag(url)}
    end
    for _,v in ipairs((X.online and X.online.history) or {}) do
        if type(v)=='table' then push(v.url,v.title) elseif type(v)=='string' then push(v,nil) end
    end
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
        if X.clipboard_read then
            X.clipboard_read(function(clip)
                local cu=tostring(clip or ''):match('^%s*(.-)%s*$')
                if cu:match('^https?://') then
                    X.online_deck_text=cu
                    local ok=X.online_load(cu,append)
                    if ok then X.online_deck_text='';if not append then close_ui() end end
                else
                    X.online_deck_focus()
                    toast(X.language_text('URL を入力してください','Paste or type a URL first'))
                end
            end)
        else
            X.online_deck_focus()
        end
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
    local w,h=X.menu_size(900,504,680)
    local x,y=frame(w,h,'オンラインメディア','ONLINE MEDIA')
    local px,py,pw=x+12,y+52,w-24
    local qual_lbl=X.ui_text(X.online_format_label())
    local qual_w=math.min(184,math.max(118,math.ceil(X.text_width(qual_lbl,10,EN,false))+34))
    local play_w,queue_w,guide_w,upd_w=108,92,64,96
    local wrap=24+play_w+8+queue_w+12+qual_w+10+upd_w+6+guide_w>pw
    local ph=wrap and 136 or 104
    X.shadow(px,py,pw,ph,.55)
    bevel(px,py,pw,ph,mix(C.panel,C.deep,.25),C.deep,1)
    if X.optical_sheen then X.optical_sheen(px+1,py+1,pw-2,24,.38) end
    rect(px,py,pw,2,C.jade)
    local stream_left=px+12
    if X.ui_icon('link',px+19,py+13,15,false,C.pearl) then stream_left=px+31 end
    txt(stream_left,py+13,X.language_text('ストリーム URL','STREAM URL'),9,C.jade,4,EN,nil,false,true)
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
    grad(ix,iy,iw,ih,mix(C.deep,C.black,.28),mix(C.panel,C.deep,.74))
    local cw=has_val and 22 or 0
    if not X.inline_field(online_url_row,ix+2,iy+1,iw-4-cw,ih-2,true) then
        txt(ix+10,iy+ih/2,has_val and val or X.language_text('YouTube・SoundCloud・Twitch・配信 URL を入力または貼付け…','Paste a YouTube, SoundCloud, Twitch, Bandcamp or stream URL…'),X.text_field_size(ih-2),has_val and C.pearl or C.mute,4,EN,{ix+8,iy,ix+iw-8-cw,iy+ih},false,true)
    end
    rect(ix,iy,iw,1,border);rect(ix,iy+ih-1,iw,1,active and C.jade or border);rect(ix,iy,1,ih,border);rect(ix+iw-1,iy,1,ih,border)
    hit('online-url-input',ix,iy,iw-cw,ih,function(mx_p)
        if active then X.text_field_click(X.inline_setting.geometry,mx_p) else X.online_deck_focus() end
    end)
    if cw>0 then
        local bx,by_c,bw,bh=ix+iw-cw-3,iy+4,cw,ih-8
        local chot=focused('online-url-clear',false)
        local cfg=X.key_face(bx,by_c,bw,bh,tween('online-url-clear',chot and .85 or .14))
        txt(bx+bw/2,by_c+bh/2,'×',11,cfg,5,EN,nil,false,true)
        hit('online-url-clear',bx,by_c,bw,bh,function() X.settings_search_finish();X.online_deck_text='';dirty=true end)
    end
    local by=py+66;local bh=26
    local ph1=focused('online-play-btn',false);local fg1=X.key_face(px+12,by,play_w,bh,ph1 and .92 or .34)
    rect(px+12,by+bh-1,play_w,1,C.jade)
    X.icon_button_label('play',px+12,by,play_w,bh,X.language_text('再生','Play URL'),fg1,false)
    hit('online-play-btn',px+12,by,play_w,bh,function() online_deck_submit(false) end)
    local qx=px+12+play_w+8
    local fg2,_,q_sink=X.button_face('online-queue-btn',qx,by,queue_w,bh,false,nil,.16)
    X.icon_button_label('queue',qx,by+q_sink,queue_w,bh,X.language_text('追加','Queue'),fg2,false)
    hit('online-queue-btn',qx,by,queue_w,bh,function() online_deck_submit(true) end)
    local qual_x=qx+queue_w+12
    local ph3=focused('online-qual-btn',false);local fg3=X.key_face(qual_x,by,qual_w,bh,ph3 and .86 or .14)
    txt(qual_x+qual_w/2,by+bh/2,qual_lbl..'  ▾',10,fg3,5,EN,{qual_x+4,by,qual_x+qual_w-4,by+bh},false,true)
    hit('online-qual-btn',qual_x,by,qual_w,bh,function() if X.online_cycle_format then X.online_cycle_format() else set_mode('online-format') end end)
    if wrap then by=by+32 end
    local gx=px+pw-12-guide_w
    local ph5=focused('online-guide-btn',false);local fg5=X.key_face(gx,by,guide_w,bh,ph5 and .86 or .12)
    txt(gx+guide_w/2,by+bh/2,X.language_text('ガイド','Guide'),10,fg5,5,EN,nil,false,true)
    hit('online-guide-btn',gx,by,guide_w,bh,function() X.guide_open('online') end)
    local ux=gx-upd_w-6
    local ph4=focused('online-upd-btn',false);local fg4=X.key_face(ux,by,upd_w,bh,ph4 and .86 or .12)
    txt(ux+upd_w/2,by+bh/2,X.language_text('yt-dlp 更新','Update yt-dlp'),10,fg4,5,EN,nil,false,true)
    hit('online-upd-btn',ux,by,upd_w,bh,function() X.online_update() end)
    local items=X.online_rows()
    local ly=py+ph+12
    local lh=h-62-(ly-y)
    X.deck_heading(x+12,ly,w-24,'最近のストリーム','RECENT STREAMS',tostring(#items))
    if #items>0 then
        local clear_label=X.language_text('全消去','Clear all')
        local clw=math.max(56,math.ceil(X.text_width(clear_label,10,EN))+28);local clx=x+w-12-clw-34;local cly=ly+3
        local cfg,_,sink=X.button_face('online-clear-hist',clx,cly,clw,19,false,nil,.16)
        X.icon_button_label('trash',clx,cly+sink,clw,19,clear_label,cfg,false)
        hit('online-clear-hist',clx,cly,clw,19,function() set_mode('online-clear') end)
    end
    local body_y=ly+26;local body_h=math.max(40,lh-26)
    bevel(x+12,body_y,w-24,body_h,mix(C.panel,C.deep,.28),C.deep,1)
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
        local rh=46;local cap=math.max(1,math.floor((body_h-8)/rh))
        sel=clamp(sel,1,#items);offset=clamp(offset,0,math.max(0,#items-cap))
        if input_mode=='keyboard' then X.scroll_selection(#items,cap) end
        X.list_geometry={x=x+12,y=body_y,w=w-24,h=body_h,mode=mode,count=cap}
        local queue_label=X.language_text('追加','Queue')
        local remove_label=X.language_text('削除','Remove')
        local queue_w=math.max(52,math.ceil(X.text_width(queue_label,10,EN))+28)
        local remove_w=math.max(56,math.ceil(X.text_width(remove_label,10,EN))+28)
        local remove_x=x+w-26-remove_w
        local queue_x=remove_x-6-queue_w
        -- Leave the feature shortcuts visible even on tall history lists.
        local row_icons=X.utility_icons_fit(2*math.min(cap,#items))
        for j=1,cap do local idx=offset+j;local it=items[idx];if it then
            local ry=body_y+4+(j-1)*rh;local ch=rh-4
            local hot=hover_id=='online-item-'..idx or hover_id=='online-item-q-'..idx
            local sel_here=not X.inline_setting and input_mode=='keyboard' and sel==idx
            local a=tween('online-item-'..idx,(hot or sel_here) and 1 or 0)
            local fg,subfg=X.key_face(x+18,ry,w-36,ch,a*.85)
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
            X.label(tx,ry+30,it.url,9,subfg,4,NUM,{tx,ry+22,edge,ry+ch-2},false,true)
            hit('online-item-'..idx,x+18,ry,queue_x-6-(x+18),ch,it.fn,idx)
            local function action(id,bx,bw,text,icon_name,fn)
                local by=ry+math.floor((ch-24)/2)
                local ink,_,sink=X.button_face(id,bx,by,bw,24,false,nil,.18)
                X.icon_button_label(icon_name,bx,by+sink,bw,24,text,ink,false,not row_icons)
                hit(id,bx,by,bw,24,fn,idx)
            end
            action('online-item-q-'..idx,queue_x,queue_w,queue_label,'queue',function() X.online_load(it.url,true) end)
            action('online-item-remove-'..idx,remove_x,remove_w,remove_label,'trash',function() X.online_remove(it.url) end)
        end end
        X.scrollbar('scroll-online',x,x+w-10,body_y+4,body_h-8,#items,cap,offset,function(v) offset=v;sel=clamp(sel,offset+1,math.min(#items,offset+cap)) end)
    end
    X.role_soft(x+10,y+h-44,w-20,{
        {'戻る','Back',back,false,'nav'},
        {'Soulseek','Soulseek',X.soulseek_open,false,'nav'},
        {'メディアサーバー','Media servers',X.media_servers_open,false,'nav',icon='server'},
        {'一緒に観る','Watch Together',function() X.jam_open(true) end,false,'nav',icon='watch-together'},
        {'ジャム','Jams',X.jam_open,false,'nav',icon='jams'}
    })
end

function X.draw_playlist_deck()
    local data=get_list()
    local w,h=X.menu_size(900,550,710)
    local view=X.playlist_view
    local total=view.count
    if total==0 and not X.full_app_presentation() then h=math.min(h,330) end
    local x,y=frame(w,h,'キュー','QUEUE')
    local cur_pos,cur_title=view.index+1,view.title
    if total>0 then
        local hero_x,hero_y,hero_w=x+12,y+52,w-24
        bevel(hero_x,hero_y,hero_w,49,mix(C.panel,C.chrome,.35),C.deep,1)
        local status=cur_title~='' and X.language_text('再生中','Now playing') or X.language_text('キュー','Queue')
        txt(hero_x+14,hero_y+13,status,10,C.mute,4,EN)
        local title=cur_title~='' and cur_title or X.language_text('再生待ち','Ready to play')
        txt(hero_x+14,hero_y+32,title,15,C.pearl,4,'KAIRO_MEDIA_EN',{hero_x+10,hero_y,hero_x+hero_w-(math.min(165,hero_w*.35)+18),hero_y+49},false,true)
        local save_w=math.min(165,hero_w*.35)
        button('pl-save',hero_x+hero_w-save_w-8,hero_y+6,save_w,37,
            'プレイリストに保存','Save as playlist',X.save_queue_as_playlist)
        local bar_y=y+106;local bar_h=30
        local lf=gp('loop-file','no');local lp=gp('loop-playlist','no')
        local loop_active=lf=='inf' or lf=='yes' or lp=='inf' or lp=='yes'
        local loop_lbl=(lf=='inf' or lf=='yes') and X.language_text('リピート: 1曲','Loop: One') or ((lp=='inf' or lp=='yes') and X.language_text('リピート: 全曲','Loop: All') or X.language_text('リピート: なし','Loop: Off'))
        local pills={
            {id='pl-shuffle',label=X.language_text('シャッフル','Shuffle'),w=68,active=false,fn=function() if total>1 then mp.commandv('playlist-shuffle');toast(X.language_text('シャッフルしました','Queue shuffled'));X.invalidate() end end},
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
            pill.w=math.max(pill.w,math.ceil(X.text_width(pill.label,9,EN,false))+14)
            pill_width=pill_width+pill.w
        end
        local pill_scale=math.min(1,(w-36-(#pills-1)*5)/pill_width)
        for _,pill in ipairs(pills) do pill.w=math.floor(pill.w*pill_scale) end
        local px_r=x+w-18
        for i=#pills,1,-1 do
            local p=pills[i]
            px_r=px_r-p.w
            local hot=focused(p.id,false)
            local fg=X.key_face(px_r,bar_y+4,p.w,bar_h-8,tween(p.id,hot and .88 or (p.active and .45 or .14)))

            X.label(px_r+p.w/2,bar_y+bar_h/2,p.label,9,fg,5,EN,{px_r+3,bar_y,px_r+p.w-3,bar_y+bar_h},false,true)
            hit(p.id,px_r,bar_y+3,p.w,bar_h-6,p.fn)
            px_r=px_r-5
        end
    end
    local show_s=X.inline_search_open or (X.query or '')~='' or (X.inline_setting and X.inline_setting.row==X.inline_search_row)
    local heading_y=total==0 and 52 or (show_s and 174 or 141)
    local top=heading_y+28
    local body_bottom=h-63
    bevel(x+12,y+heading_y,w-24,body_bottom-heading_y,mix(C.panel,C.deep,.28),C.deep,1)
    X.deck_heading(x+12,y+heading_y,w-24,'再生順','PLAY ORDER',tostring(#data))
    if show_s and total>0 then X.draw_inline_search_bar('list-search',x+12,y+140,w-24,28,'',X.language_text('絞り込み検索…','Type to filter…'),false) end
    local text_scale=clamp(tonumber(prefs.text_scale) or 100,80,120)/100
    local count=math.max(1,math.min(7,math.floor((h-66-top)/(46*math.max(1,text_scale)))))
    local rh=math.min(72,(h-66-top)/count)
    sel=clamp(sel,1,math.max(1,#data));offset=clamp(offset,0,math.max(0,#data-count))
    if input_mode=='keyboard' then X.scroll_selection(#data,count) end
    X.list_geometry={x=x+12,y=y+top,w=w-24,h=h-66-top,mode=mode,count=count}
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
        local a=tween('row'..i,not removing and (focused('row'..i,sel==i) or sel_here) and 1 or 0)
        local fg,subfg=X.key_face(x+12,by,w-24,ch,is_cur and math.max(a,.32) or a)
        if is_cur then rect(x+12,by,3,ch,C.jade) end
        txt(x+24,by+ch/2,is_cur and '▶' or string.format('%02d',i),10,is_cur and (fg=='000000' and fg or C.jade) or (a>.3 and fg or C.mute),4,NUM)
        local tx=x+48
        if v.thumb and prefs.thumbnails=='yes' then
            local is_sq=v.thumb.preview_shape=='music-cover' or (v.thumb.path and X.media_kind(v.thumb.path)=='Music')
            local th=math.min(36,ch-6);local tw=math.floor(th*(is_sq and 1 or 16/9))
            rect(tx-1,by+math.floor((ch-th)/2)-1,tw+2,th+2,C.line)
            rect(tx,by+math.floor((ch-th)/2),tw,th,C.black)
            X.thumb(v.thumb,tx,by+math.floor((ch-th)/2),tw,th,is_sq and 'music-cover' or nil)
            tx=tx+tw+10
        end
        X.row_text(tx,by,v,fg,subfg,x+w-(X.playlist_remove_mode and 80 or 110),by+ch,true)
        if X.playlist_remove_mode and v.playlist_index~=nil then
            local rx_del=x+w-54;local ry_del=by+math.floor((ch-20)/2);local bw_del=34
            X.draw_remove_button(rx_del,ry_del,bw_del,hot or sel_here)
            hit('del'..i,rx_del,ry_del,bw_del,20,function() sel=i;X.playlist_remove(v.playlist_index) end,i)
        elseif is_cur then
            txt(x+w-22,by+ch/2,X.language_text('再生中','NOW'),9,fg=='000000' and fg or C.jade,6,EN,nil,false,true)
        end
        if not removing then hit('row'..i,x+12,by,w-24,ch,function() sel=i;v.fn() end,i) end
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

function X.favorites_rows()
    X.fav_filter=X.fav_filter or 'All'
    local all_paths=X.favorite_paths and X.favorite_paths() or {}
    local stream_titles=X.saved_stream_titles()
    local counts={All=0,Music=0,Videos=0,Online=0}
    local filtered={}
    local q=tostring(X.query or ''):lower():match('^%s*(.-)%s*$')
    for _,p in ipairs(all_paths) do
        local is_web=p:match('^https?://')~=nil
        local meta=X.favorite_saved_metadata(p)
        local kind=is_web and 'Online' or ((meta.kind=='music' or X.media_kind(p)=='Music') and 'Music' or 'Videos')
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
    return filtered,counts
end

function X.draw_favorites_deck()
    local w,h=X.menu_size(940,516,690)
    local x,y=frame(w,h,'お気に入り','FAVORITES')
    local filtered,counts=X.favorites_rows()
    local bar_y=y+52;local bar_h=28
    local tabs={{'All','すべて','All'},{'Music','音楽','Music'},{'Videos','動画','Videos'},{'Online','オンライン','Online'}}
    local queue_label=X.language_text('全追加','Queue all')
    local play_label=X.language_text('全再生','Play all')
    local qw=math.min(math.floor((w-24)*.32),math.max(78,math.ceil(X.text_width(queue_label,10,EN))+28))
    local pw=math.min(math.floor((w-24)*.32),math.max(72,math.ceil(X.text_width(play_label,10,EN,false))+30))
    local actions_width=#filtered>0 and qw+pw+14 or 0
    local tab_items,wrapped=filter_tab_layout(tabs,counts,w-24,actions_width+118)
    local tx=x+12
    for _,tab in ipairs(tab_items) do
        local key,lbl,tw=tab.key,tab.label,tab.width
        local act=X.fav_filter==key;local hot=hover_id=='fav-tab-'..key
        local fg=X.key_face(tx,bar_y,tw,bar_h,tween('fav-tab-'..key,hot and .88 or (act and .45 or .14)))
        if act then rect(tx,bar_y+bar_h-1,tw,1,C.jade) end
        X.label(tx+tw/2,bar_y+bar_h/2,lbl,9,act and C.pearl or fg,5,EN,{tx+4,bar_y,tx+tw-4,bar_y+bar_h},false,true)
        hit('fav-tab-'..key,tx,bar_y,tw,bar_h,function() X.fav_filter=key;sel=1;offset=0;dirty=true end)
        tx=tx+tw+6
    end
    local controls_y=bar_y+(wrapped and bar_h+6 or 0)
    local controls_left=wrapped and x+12 or tx
    local rx_r=x+w-12
    local sw=math.min(180,math.max(0,rx_r-controls_left-actions_width-8))
    if sw>=80 then
        rx_r=rx_r-sw
        X.draw_inline_search_bar('fav-search',rx_r,controls_y,sw,bar_h,'',X.language_text('絞り込み…','Filter…'),false,'filter')
        rx_r=rx_r-8
    end
    if #filtered>0 then
        rx_r=rx_r-qw
        local qfg,_,sink=X.button_face('fav-queue-all',rx_r,controls_y,qw,bar_h,false,nil,.16)
        X.icon_button_label('queue',rx_r,controls_y+sink,qw,bar_h,queue_label,qfg,false)
        hit('fav-queue-all',rx_r,controls_y,qw,bar_h,function()
            local paths={}
            for i,it in ipairs(filtered) do paths[i]=it.path end
            if X.jam_queue_tracks and X.jam_queue_tracks(paths) then return end
            for _,file in ipairs(paths) do mp.commandv('loadfile',file,'append') end
            toast(X.language_text('すべて再生一覧に追加しました','Added favorites to queue'))
        end)
        rx_r=rx_r-6-pw
        local phot=hover_id=='fav-play-all';local pfg=X.key_face(rx_r,controls_y,pw,bar_h,tween('fav-play-all',phot and .90 or .30))
        rect(rx_r,controls_y+bar_h-1,pw,1,C.jade)
        X.icon_button_label('play',rx_r,controls_y,pw,bar_h,play_label,pfg,false)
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
    local cols=w>=760 and 4 or 3;local rows=2;local cap=cols*rows
    local gap=8;local cw=(w-24-(cols-1)*gap)/cols;local rh=avail_h/rows
    sel=clamp(sel,1,math.max(1,#filtered));offset=clamp(offset,0,math.max(0,#filtered-cap))
    X.list_geometry={x=x+12,y=y+top,w=w-24,h=avail_h,mode=mode,count=cap,columns=cols}
    if #filtered==0 then
        X.empty_pane(x+12,y+top,w-24,avail_h,'favorites',
            counts.All==0 and X.language_text('お気に入りがありません','No favorites yet') or X.language_text('一致するお気に入りがありません','No favorites match this filter'),
            counts.All==0 and X.language_text('再生中に星を選ぶと、ここに保存されます。','Select the star during playback to save media here.') or nil)
    end
    for j=1,cap do local idx=offset+j;local it=filtered[idx];if it then
        local cx=x+12+((j-1)%cols)*(cw+gap);local cy=y+top+math.floor((j-1)/cols)*rh;local ch=rh-8
        local hot=hover_id=='favcard'..idx or hover_id=='favact'..idx
        local sel_here=input_mode=='keyboard' and sel==idx
        local a=tween('favcard'..idx,(hot or sel_here) and 1 or 0)
        X.shadow(cx,cy,cw,ch,.60)
        rect(cx-1,cy-1,cw+2,ch+2,C.black,'50')
        grad(cx,cy,cw,ch,C.panel,C.deep)
        local hi_top,hi_bottom=mix(C.chrome,C.lcd,.54),mix(C.panel,C.jade,.26)
        if a>.01 then X.hover_coat(cx,cy,cw,ch,hi_top,hi_bottom,a*.86,C.jade) end
        rect(cx,cy,cw,2,sel_here and C.pearl or (hot and C.lcd or C.jade))
        local pad=7;local th=math.max(28,ch-48)
        local caption=clamp((pad+th+22)/ch,0,1)
        local fg=X.legible(mix(mix(C.panel,C.deep,caption),mix(hi_top,hi_bottom,caption),a*.86))
        local subfg=fg=='000000' and fg or mix(fg,C.mute,.45)
        local title,art=it.title,it.thumb
        if it.is_web then title,art=X.online_display(it.path,title,true) end
        if it.is_web and not art then
            rect(cx+pad,cy+pad,cw-pad*2,th,C.deep)
            rect(cx+pad,cy+pad,cw-pad*2,1,C.line)
            txt(cx+cw/2,cy+pad+th/2,it.sub,11,C.jade,5,NUM,nil,true,true)
        else
            local ratio=art and art.preview_shape=='music-cover' and 1 or 16/9
            local dw=math.min(cw-pad*2,th*ratio);local dh=dw/ratio
            local dx=cx+(cw-dw)/2;local dy=cy+pad+(th-dh)/2
            rect(dx-1,dy-1,dw+2,dh+2,C.line);rect(dx,dy,dw,dh,C.black)
            if art and prefs.thumbnails=='yes' then
                local shape=not it.is_web and (it.kind=='Music' and 'library-square' or 'library-frame') or nil
                X.thumb(art,dx,dy,dw,dh,shape)
            end
        end
        X.label(cx+pad+2,cy+th+12,title,12,fg,7,'KAIRO_MEDIA_EN',{cx+pad,cy+th+8,cx+cw-28,cy+th+28},sel_here,true)
        txt(cx+pad+2,cy+ch-18,it.sub,9,subfg,7,EN,{cx+pad,cy+ch-21,cx+cw-28,cy+ch-4},false,true)
        if hot or sel_here then
            local mx_b,my_b=cx+cw-25,cy+th+11
            local ahot=hover_id=='favact'..idx
            local dc=X.key_face(mx_b,my_b,19,19,tween('favact'..idx,ahot and .85 or .16))
            X.action_glyph('dots',mx_b+9,my_b+9,11,dc)
            hit('favact'..idx,mx_b-2,my_b-2,23,23,function() sel=idx;X.favorite_selected=it.path;set_mode('favorite-actions') end)
        end
        hit('favcard'..idx,cx,cy,cw,ch,function() sel=idx;it.fn() end,idx)
    end end
    X.scrollbar('scroll-fav',x,x+w-9,y+top,avail_h,#filtered,cap,offset,function(v) offset=v;sel=clamp(sel,offset+1,math.min(#filtered,offset+cap)) end)
    local cur_p=not idle() and gp('path','') or ''
    local soft_items={{'戻る','Back',back,false,'nav'}}
    if cur_p~='' then
        local is_f=X.favorite_current_active and X.favorite_current_active()
        soft_items[#soft_items+1]={'現在メディア',is_f and 'Unfavorite current' or 'Favorite current',function() X.favorite(cur_p);dirty=true end,is_f,'primary',icon=is_f and 'favorite-on' or 'favorite-off'}
    end
    X.role_soft(x+10,y+h-44,w-20,soft_items)
end

function X.draw_bookmarks_deck()
    local w,h=X.menu_size(900,500,680)
    local x,y=frame(w,h,'しおり','BOOKMARKS')
    local items,cur_p,scope=X.bookmark_rows()
    local bar_y=y+52;local bar_h=30
    local wrapped=cur_p~='' and w<470
    bevel(x+12,bar_y,w-24,wrapped and bar_h*2 or bar_h,mix(C.panel,C.deep,.30),C.deep,1)
    if cur_p~='' then
        local pos_s=clock(gn('time-pos',0))
        local add_lbl='+  '..X.language_text('しおり追加','Add bookmark at')..' '..pos_s
        local aw=math.min(220,math.max(150,math.ceil(X.text_width(add_lbl,10,EN,false))+20))
        local ahot=focused('bm-add-now',false);local afg=X.key_face(x+18,bar_y+3,aw,bar_h-6,tween('bm-add-now',ahot and .92 or .34))
        rect(x+18,bar_y+bar_h-4,aw,1,C.jade)
        X.label(x+18+aw/2,bar_y+bar_h/2,add_lbl,10,afg,5,EN,{x+21,bar_y,x+18+aw-3,bar_y+bar_h},false,true)
        hit('bm-add-now',x+18,bar_y+3,aw,bar_h-6,function() X.bookmark_prompt() end)
        if wrapped then bar_y=bar_y+bar_h end
        local sw1,sw2=106,86
        local sx2=x+w-18-sw2;local sx1=sx2-sw1-6
        local h1=focused('bm-scope-cur',false);local f1=X.key_face(sx1,bar_y+4,sw1,bar_h-8,h1 and .86 or (scope=='current' and .45 or .14))
        if scope=='current' then rect(sx1,bar_y+bar_h-5,sw1,1,C.jade) end
        X.label(sx1+sw1/2,bar_y+bar_h/2,X.language_text('現在のメディア','Current media'),9,X.bm_scope=='current' and C.pearl or f1,5,EN,{sx1+3,bar_y,sx1+sw1-3,bar_y+bar_h},false,true)
        hit('bm-scope-cur',sx1,bar_y+3,sw1,bar_h-6,function() X.bm_scope='current';sel=1;offset=0;dirty=true end)
        local h2=focused('bm-scope-all',false);local f2=X.key_face(sx2,bar_y+4,sw2,bar_h-8,h2 and .86 or (scope=='all' and .45 or .14))
        if scope=='all' then rect(sx2,bar_y+bar_h-5,sw2,1,C.jade) end
        X.label(sx2+sw2/2,bar_y+bar_h/2,X.language_text('すべて','All saved'),9,X.bm_scope=='all' and C.pearl or f2,5,EN,{sx2+3,bar_y,sx2+sw2-3,bar_y+bar_h},false,true)
        hit('bm-scope-all',sx2,bar_y+3,sw2,bar_h-6,function() X.bm_scope='all';sel=1;offset=0;dirty=true end)
    else
        txt(x+22,bar_y+bar_h/2,tostring(#items)..' '..X.language_text('件のしおり','saved bookmarks')..'   ·   '..X.language_text('再生中にしおりを追加できます','Play media to add new bookmarks'),10,C.mute,4,EN,{x+20,bar_y,x+w-20,bar_y+bar_h},false,true)
    end
    local top=wrapped and 120 or 90
    local available=h-66-top
    local count=clamp(math.floor(available/52),1,6)
    local rh=math.min(72,available/count)
    sel=clamp(sel,1,math.max(1,#items));offset=clamp(offset,0,math.max(0,#items-count))
    if input_mode=='keyboard' then X.scroll_selection(#items,count) end
    X.list_geometry={x=x+12,y=y+top,w=w-24,h=available,mode=mode,count=count}
    if #items==0 then
        X.empty_pane(x+12,y+top,w-24,available,'bookmark',
            X.language_text('しおりがありません','No saved bookmarks yet'),
            cur_p~='' and X.language_text('「しおり追加」で現在の位置を保存します。','Add a bookmark to save your current position.')
                or X.language_text('メディアを開いて位置を保存します。','Open media to save a position.'))
    end
    local cur_dur=cur_p~='' and gn('duration',0) or 0
    for j=1,count do local idx=offset+j;local it=items[idx];if it then
        local by=y+top+(j-1)*rh;local ch=rh-5
        local hot=hover_id=='bmrow'..idx or focused('bmren'..idx,false) or focused('bmdel'..idx,false)
        local sel_here=input_mode=='keyboard' and sel==idx
        local a=tween('bmrow'..idx,(hot or sel_here) and 1 or 0)
        local fg,subfg=X.key_face(x+12,by,w-24,ch,a)
        local tx=x+22
        local title,art=it.title,nil
        if it.stream_url then
            title,art=X.online_display(it.stream_url,title,true)
        elseif not it.path:match('^%a[%w+.-]*://') and prefs.thumbnails=='yes' then
            local music=X.media_kind(it.path)=='Music'
            art={path=it.path,preview_time=not music and it.time or nil,preview_shape=music and 'music-cover' or nil}
        end
        if art then
            local is_sq=art.preview_shape=='music-cover'
            local th=math.min(38,ch-8);local tw=math.floor(th*(is_sq and 1 or 16/9))
            rect(tx-1,by+math.floor((ch-th)/2)-1,tw+2,th+2,C.line)
            rect(tx,by+math.floor((ch-th)/2),tw,th,C.black)
            X.thumb(art,tx,by+math.floor((ch-th)/2),tw,th)
            tx=tx+tw+10
        end
        local right_lim=x+w-116
        txt(tx,by+7,it.name,13,fg,7,'KAIRO_MEDIA_EN',{tx,by+2,right_lim,by+25},sel_here,true)
        X.label(tx,by+25,title,10,subfg,7,'KAIRO_MEDIA_EN',{tx,by+22,right_lim,by+ch-9},false,true)
        if it.is_cur and cur_dur>0 then
            local bw_p=math.min(220,math.max(60,right_lim-tx-8))
            local frac=clamp(it.time/cur_dur,0,1)
            rect(tx,by+ch-7,bw_p,2,C.line)
            rect(tx,by+ch-7,bw_p*frac,2,C.jade)
            rect(tx+bw_p*frac-2,by+ch-9,4,6,C.pearl)
        end
        local del_x=x+w-42;local ren_x=del_x-56;local btn_y=by+math.floor((ch-22)/2)
        local rhot=focused('bmren'..idx,false);local rfg=X.key_face(ren_x,btn_y,50,22,tween('bmren'..idx,rhot and .88 or .16))
        txt(ren_x+25,btn_y+11,X.language_text('名前','Edit'),9,rfg,5,EN,nil,false,true)
        hit('bmren'..idx,ren_x,btn_y,50,22,function()
            X.text_input('Bookmark name',it.name,function(n) if n~='' and #n<=240 then X.bookmark_modify(it.path,it.index,n:gsub('[\r\n]',' ')) end end)
        end)
        local dfg,_,sink=X.button_face('bmdel'..idx,del_x,btn_y,24,22,false,nil,.14)
        X.icon_button_label('trash',del_x,btn_y+sink,24,22,'×',dfg,true)
        hit('bmdel'..idx,del_x,btn_y,24,22,function()
            sel=idx
            X.bookmark_selected={path=it.path,index=it.index,item=it}
            set_mode('bookmark-delete')
        end)
        hit('bmrow'..idx,x+12,by,ren_x-x-16,ch,function()
            sel=idx;it.fn()
        end,idx)
    end end
    X.scrollbar('scroll-bm',x,x+w-9,y+top,available,#items,count,offset,function(v) offset=v;sel=clamp(sel,offset+1,math.min(#items,offset+count)) end)
    local action=cur_p~='' and {'クイック追加','Quick bookmark',X.bookmark_quick,false,'primary',icon='bookmark-add'}
        or {'ファイル','Open media',function() open_media() end,false,'primary'}
    X.role_soft(x+10,y+h-44,w-20,{{'戻る','Back',back,false,'nav'},action})
end

function X.draw_history_deck()
    local w,h=X.menu_size(920,508,680)
    local x,y=frame(w,h,'再生履歴','RECENT MEDIA')
    X.recent_filter=X.recent_filter or 'All'
    local filtered,counts=X.recent_entries(X.recent_filter,X.query)
    local bar_y=y+52;local bar_h=28
    local tabs={{'All','すべて','All'},{'Music','音楽','Music'},{'Videos','動画','Videos'},{'Online','オンライン','Online'}}
    local clear_label=X.language_text('消去','Clear')
    local rm_on=X.history_remove_mode==true
    local remove_label=rm_on and X.language_text('完了','Done') or X.language_text('削除','Remove')
    local clw=math.max(54,math.ceil(X.text_width(clear_label,9,EN,false))+18)
    local rmw=math.max(64,math.ceil(X.text_width(remove_label,9,EN,false))+18)
    local tab_items,wrapped=filter_tab_layout(tabs,counts,w-24,clw+rmw+134)
    local tx=x+12
    for _,tab in ipairs(tab_items) do
        local key,lbl,tw=tab.key,tab.label,tab.width
        local act=X.recent_filter==key;local hot=hover_id=='hist-tab-'..key
        local fg=X.key_face(tx,bar_y,tw,bar_h,tween('hist-tab-'..key,hot and .88 or (act and .45 or .14)))
        if act then rect(tx,bar_y+bar_h-1,tw,1,C.jade) end
        X.label(tx+tw/2,bar_y+bar_h/2,lbl,9,act and C.pearl or fg,5,EN,{tx+4,bar_y,tx+tw-4,bar_y+bar_h},false,true)
        hit('hist-tab-'..key,tx,bar_y,tw,bar_h,function() X.recent_filter=key;sel=1;offset=0;dirty=true end)
        tx=tx+tw+6
    end
    local controls_y=bar_y+(wrapped and bar_h+6 or 0)
    local controls_left=wrapped and x+12 or tx
    local rx_r=x+w-12
    if counts.All>0 then
        rx_r=rx_r-clw
        local chot=hover_id=='hist-clear';local cfg=X.key_face(rx_r,controls_y,clw,bar_h,tween('hist-clear',chot and .88 or .14))
        X.label(rx_r+clw/2,controls_y+bar_h/2,clear_label,9,cfg,5,EN,{rx_r+4,controls_y,rx_r+clw-4,controls_y+bar_h},false,true)
        hit('hist-clear',rx_r,controls_y,clw,bar_h,function() X.history_remove_mode=nil;X.history_clear_origin='history';set_mode('confirm') end)
        rx_r=rx_r-6-rmw
        local rhot=hover_id=='hist-rm';local rfg=X.key_face(rx_r,controls_y,rmw,bar_h,tween('hist-rm',rhot and .88 or (rm_on and .45 or .14)))
        X.label(rx_r+rmw/2,controls_y+bar_h/2,remove_label,9,rfg,5,EN,{rx_r+4,controls_y,rx_r+rmw-4,controls_y+bar_h},false,true)
        hit('hist-rm',rx_r,controls_y,rmw,bar_h,function() X.history_remove_mode=not X.history_remove_mode;dirty=true end)
        rx_r=rx_r-8
    end
    local sw=math.min(184,math.max(0,rx_r-controls_left))
    if sw>=80 then
        rx_r=rx_r-sw
        X.draw_inline_search_bar('hist-search',rx_r,controls_y,sw,bar_h,'',X.language_text('絞り込み…','Filter…'),false,'filter')
    end
    local top=88+(wrapped and bar_h+6 or 0);local count=6;local rh=(h-64-top)/count
    sel=clamp(sel,1,math.max(1,#filtered));offset=clamp(offset,0,math.max(0,#filtered-count))
    if input_mode=='keyboard' then X.scroll_selection(#filtered,count) end
    X.list_geometry={x=x+12,y=y+top,w=w-24,h=h-64-top}
    if #filtered==0 then
        X.empty_pane(x+12,y+top,w-24,h-64-top,'history',
            counts.All==0 and X.language_text('履歴がありません','No recent media yet') or X.language_text('一致する履歴がありません','No recent media matches this filter'))
    end
    for j=1,count do local idx=offset+j;local entry=filtered[idx];if entry then
        local it=entry.item
        local by=y+top+(j-1)*rh;local ch=rh-5
        local hot=hover_id=='hrow'..idx
        local sel_here=input_mode=='keyboard' and sel==idx
        local a=tween('hrow'..idx,not rm_on and (hot or sel_here) and 1 or 0)
        local fg,subfg=X.key_face(x+12,by,w-24,ch,a)
        if not rm_on and (hot or sel_here) then rect(x+12,by,2,ch,C.jade) end
        local ix=x+22
        local title,art=entry.title,nil
        if entry.is_server then art=X.recent_server_art(it)
        elseif entry.is_web then title,art=X.online_display(it.path,title,true) end
        if (not entry.is_web or art) and prefs.thumbnails=='yes' then
            local is_sq=entry.kind=='Music'
            local th=math.min(44,ch-8);local tw=math.floor(th*(is_sq and 1 or 16/9))
            local ty=by+math.floor((ch-th)/2)
            local titem=art or (is_sq and {path=it.path,duration=it.duration,preview_shape='music-cover'} or it)
            rect(ix-1,ty-1,tw+2,th+2,C.line)
            rect(ix,ty,tw,th,C.black)
            X.thumb(titem,ix,ty,tw,th,is_sq and 'music-cover' or nil)
            ix=ix+tw+12
        elseif entry.is_web and not entry.is_server then
            local bw_tag=56;local ty=by+math.floor((ch-22)/2)
            rect(ix,ty,bw_tag,22,C.deep);rect(ix,ty,bw_tag,1,C.line)
            txt(ix+bw_tag/2,ty+11,online_source_tag(it.path),8,C.jade,5,NUM,nil,true,true)
            ix=ix+bw_tag+12
        end
        local right_pad=rm_on and 210 or 168
        txt(ix,by+7,title,13,fg,7,'KAIRO_MEDIA_EN',{ix,by+2,x+w-right_pad,by+26},sel_here and not rm_on,true)
        local kind_lbl=not entry.kind and X.language_text('ウェブ','WEB') or (entry.kind=='Music' and X.language_text('音楽','AUDIO') or X.language_text('動画','VIDEO'))
        local sub_txt=kind_lbl..'   ·   '..(entry.is_server and (it.artist or it.album or X.ui_text('Media servers')) or entry.is_web and online_host(it.path) or X.basename(X.dirname(it.path)))
        txt(ix,by+27,sub_txt,9,subfg,7,EN,{ix,by+24,x+w-right_pad,by+ch-4},false,true)
        local right_x=rm_on and (x+w-62) or (x+w-22)
        txt(right_x,by+11,clock(it.pos)..' / '..clock(it.duration),10,fg,9,NUM,{right_x-138,by+4,right_x+4,by+28})
        X.recent_progress(right_x-126,by+ch-13,126,entry.progress)
        if rm_on then
            local rx_del=x+w-52;local ry_del=by+math.floor((ch-20)/2);local bw_del=34
            X.draw_remove_button(rx_del,ry_del,bw_del,hover_id=='del'..idx or sel_here)
            hit('del'..idx,rx_del,ry_del,bw_del,20,function() sel=idx;X.history_remove(it) end,idx)
        else
            hit('hrow'..idx,x+12,by,w-24,ch,function() sel=idx;recent(it) end,idx)
        end
    end end
    X.scrollbar('scroll-hist',x,x+w-9,y+top,h-64-top,#filtered,count,offset,function(v) offset=v;sel=clamp(sel,offset+1,math.min(#filtered,offset+count)) end)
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
