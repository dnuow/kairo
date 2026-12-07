local inline_search_row={}
X.inline_search_row=inline_search_row
function X.inline_search_begin(is_global)
    if X.editing or X.dialog then return end
    X.inline_search_open=true
    local init_val=is_global and (X.global_query or '') or (X.query or '')
    local ph=is_global and X.language_text('作品・曲・履歴・設定を検索…','Search media, bookmarks, history & settings…') or (mode=='library' and X.language_text('ライブラリを検索…','Search library…') or X.language_text('絞り込み検索…','Type to filter…'))
    X.inline_begin(inline_search_row,init_val,function(v)
        local text=tostring(v or '')
        if is_global then
            X.global_query=text;X.global_search_build(text);sel=1;offset=0;X.invalidate()
        else
            X.query=text;sel=1;offset=0;if text=='' then X.inline_search_open=nil end;X.invalidate()
        end
    end,160,function(v)
        local text=tostring(v or '')
        if is_global then
            X.global_query=text;X.global_search_build(text);sel=1;offset=0;X.invalidate()
        else
            X.query=text;sel=1;offset=0;X.invalidate()
        end
    end,ph,function()
        if is_global then
            X.global_query='';X.global_results={};sel=1;offset=0;X.invalidate()
        else
            X.query='';X.inline_search_open=nil;sel=1;offset=0;X.invalidate()
        end
    end)
    if X.inline_setting then X.settings_search_anchor=nil end
end
function X.draw_inline_search_bar(id,x,y,w,h,tag_text,placeholder,is_global)
    local val=is_global and (X.global_query or '') or (X.query or '')
    local active=X.inline_setting and X.inline_setting.row==inline_search_row
    local has_val=val~=''
    local hot=hover_id==(id..'-input')
    local border=(active or has_val) and mix(C.edge,C.jade,.40) or (hot and mix(C.line,C.edge,.45) or C.line)
    rect(x-1,y-1,w+2,h+2,C.black,'44')
    grad(x,y,w,h,mix(C.deep,C.black,.28),mix(C.panel,C.deep,.74))
    local icon_w=26
    X.vector_glyph('search',x+14,y+h/2,12,(active or has_val) and C.pearl or C.mute)
    local clear_w=has_val and 22 or 0
    local fx=x+icon_w
    local fw=math.max(24,w-icon_w-clear_w-(has_val and 4 or 0))
    if not X.inline_field(inline_search_row,fx,y+1,fw,h-2,true) then
        txt(fx+4,y+h/2,has_val and val or placeholder,11,has_val and C.pearl or C.mute,4,EN,{fx+2,y,fx+fw-4,y+h},false,true)
    end
    rect(x,y,w,1,border)
    rect(x,y+h-1,w,1,active and C.jade or border)
    rect(x,y,1,h,border)
    rect(x+w-1,y,1,h,border)
    hit(id..'-input',x,y,w-clear_w,h,function(px)
        if X.inline_setting and X.inline_setting.row==inline_search_row then
            X.text_field_click(X.inline_setting.geometry,px)
        else
            X.inline_search_begin(is_global)
        end
    end)
    if clear_w>0 then
        local bx,by_c,bw,bh=x+w-clear_w-3,y+3,clear_w,h-6
        local chot=hover_id==(id..'-clear')
        local cfg=X.key_face(bx,by_c,bw,bh,chot and .85 or .14)
        txt(bx+bw/2,by_c+bh/2,'×',11,chot and C.amber or cfg,5,EN,nil,false,true)
        hit(id..'-clear',bx,by_c,bw,bh,function()
            X.settings_search_finish()
            if is_global then X.global_query='';X.global_results={} else X.query='';X.inline_search_open=nil end
            sel=1;offset=0;X.invalidate()
        end)
    end
end
function X.history_remove(item)
    if not item then return end
    for idx=#history,1,-1 do
        if history[idx]==item or (item.path and history[idx].path==item.path) then
            table.remove(history,idx)
            if current==item then current=nil end
            save_history()
            sel=clamp(sel,1,math.max(1,#history))
            if #history==0 then X.history_remove_mode=nil end
            toast(X.language_text('履歴から削除しました','Removed from history'))
            dirty=true
            return
        end
    end
end
function X.playlist_remove(index)
    if index==nil then return end
    mp.commandv('playlist-remove',tostring(index))
    local count=mp.get_property_number('playlist-count',0) or 0
    sel=clamp(sel,1,math.max(1,count))
    if count==0 then X.playlist_remove_mode=nil end
    toast(X.language_text('再生一覧から削除しました','Removed from playlist'))
    dirty=true
end
function X.playlist_clear()
    X.playlist_remove_mode=nil
    local count=mp.get_property_number('playlist-count',0) or 0
    if count==0 then toast(X.language_text('再生一覧は空です','Playlist is already empty'));return end
    mp.commandv('stop')
    sel=1;offset=0
    toast(X.language_text('再生一覧を消去しました','Playlist cleared'))
    dirty=true
end
function get_list()
    if mode=='music-visualizer' then return X.music_visualizer_rows() end
    local a={}; if mode=='language-priority' then return X.language_priority_rows() elseif mode=='language-priority-item' then return X.language_priority_item_rows() elseif mode=='language-priority-input' then return {} elseif mode=='file-browser' then return X.file_browser_rows() elseif mode=='browser-file-actions' then return X.browser_file_actions() elseif mode=='favorites' then return X.favorites_rows() elseif mode=='favorite-actions' then return X.favorite_actions() elseif mode=='favorite-remove' then return X.favorite_remove_rows() elseif mode=='online-media' then return X.online_rows() elseif mode=='online-format' then return X.online_formats() elseif mode=='online-clear' then return X.online_clear_rows() elseif mode=='global-search' then return X.global_search_rows() elseif mode=='guide' then return X.guide_rows() elseif mode=='guide-detail' then return X.guide_detail_rows() elseif mode=='category-reset' then return X.category_reset_rows() elseif mode=='font-presets' then return X.font_preset_rows() elseif mode=='setting-search' then return X.setting_search_rows() elseif mode=='setting-info' then return X.setting_info_rows() elseif mode=='setting-values' then return X.setting_value_rows() elseif mode=='library-actions' then return X.context_rows()
    elseif mode=='metadata-edit' then return X.organization_rows()
    elseif mode=='cleanup' then return X.cleanup_rows()
    elseif mode=='cache' then return X.cache_rows()
    elseif mode=='palette' then return X.palette_rows()
    elseif mode=='palette-presets' then return X.palette_manage_rows()
    elseif mode=='palette-delete' then return X.palette_delete_rows()
    elseif mode=='import-confirm' then return X.import_rows()
    elseif mode=='music-details' then return X.music_details_rows()
    elseif mode=='profiles' then return X.profile_rows()
    elseif mode=='shaders' then return X.shader_rows()
    elseif mode=='bookmarks' then return X.bookmark_rows()
    elseif mode=='bookmark-actions' then return X.bookmark_actions()
    elseif mode=='bookmark-delete' then return X.bookmark_delete_rows()
    elseif mode=='keybind-conflict' then return X.keybind_conflict_rows()
    elseif mode=='media-info' then return X.media_info_rows()
    elseif mode=='audio' then return X.audio_track_rows()
    elseif mode=='library' or mode=='series' then return X.library_rows()
    elseif mode=='subtitles' or mode=='secondary' then return X.subtitle_rows(mode=='secondary')
    elseif mode=='history' then for _,v in ipairs(history) do if X.match((v.title or '')..' '..v.path) then a[#a+1]={title=v.title or v.path,sub=(v.web or v.path:match('^https?://')) and (X.language_text('ウェブ','Web')..'  /  '..(v.date or '')) or (v.date or ''),value=clock(v.pos)..' / '..clock(v.duration),progress=clamp((tonumber(v.pos) or 0)/math.max(1,tonumber(v.duration) or 0),0,1),thumb=not (v.web or v.path:match('^https?://')) and v or nil,history_item=v,fn=function() recent(v) end} end end
    elseif mode=='playlist' then for i,v in ipairs(mp.get_property_native('playlist') or {}) do if X.match((v.title or '')..' '..(v.filename or '')) then local n=i-1; a[#a+1]={title=v.title or v.filename,sub=v.current and 'Now playing' or '',value=string.format('%02d',i),playlist_index=n,fn=function() mp.set_property_number('playlist-pos',n); close_ui() end} end end
    elseif mode=='chapters' then for i,v in ipairs(mp.get_property_native('chapter-list') or {}) do local n=i-1; a[#a+1]={title=v.title or 'Chapter '..i,sub='Chapter',value=clock(v.time),fn=function() mp.set_property_number('chapter',n);if not X.return_to_playback_panel() then close_ui() end end} end
    elseif mode=='devices' then for _,v in ipairs(mp.get_property_native('audio-device-list') or {}) do local n=v.name; a[#a+1]={title=v.description or n,sub=n,value=gp('audio-device')==n and 'SELECTED' or '',fn=function() if setopt('audio-device',n) then stored['audio-device']=n;save_prefs() end;dirty=true end} end end
    return a
end
allowed['audio-device']=true
if stored['audio-device'] then setopt('audio-device',stored['audio-device']) end
list_names={['category-reset']={'カテゴリ初期化','RESET CATEGORY'},['font-presets']={'書体組合せ','TYPOGRAPHY PRESETS'},['palette-color']={'色の編集','EDIT COLOR'},['setting-search']={'設定検索','SETTINGS SEARCH'},['setting-info']={'設定情報','SETTING INFORMATION'},['setting-values']={'値の選択','SELECT VALUE'},['library-actions']={'操作','MEDIA ACTIONS'},['metadata-edit']={'整理','EDIT ORGANIZATION'},cleanup={'索引整理','CLEAN INDEX'},cache={'キャッシュ','PREVIEW CACHE'},palette={'色の編集','CUSTOM PALETTE'},['import-confirm']={'設定読込','CONFIRM IMPORT'},['music-details']={'楽曲情報','MUSIC DETAILS'},profiles={'映像プロファイル','VIDEO PROFILES'},shaders={'シェーダー','SHADER MANAGER'},library={'ライブラリ','MEDIA LIBRARY'},series={'シリーズ','EPISODES'},folders={'フォルダ','LIBRARY FOLDERS'},history={'最近の再生','RECENT MEDIA'},playlist={'再生一覧','PLAYLIST'},chapters={'チャプター','CHAPTERS'},audio={'音声トラック','AUDIO TRACKS'},subtitles={'字幕トラック','SUBTITLE TRACKS'},secondary={'第二字幕','SECONDARY SUBTITLES'},devices={'出力機器','AUDIO DEVICES'}}
list_names['music-visualizer']={'ビジュアライザー','VISUALIZER'}
list_names['bookmarks']={'ブックマーク','BOOKMARKS'};list_names['bookmark-actions']={'操作','BOOKMARK ACTIONS'};list_names['bookmark-delete']={'削除','DELETE BOOKMARK'};list_names['keybind-conflict']={'競合','KEYBIND CONFLICT'}
list_names['palette-presets']={'配色プリセット','COLOR PRESETS'};list_names['palette-delete']={'削除','DELETE PRESET'}
list_names['language-priority']={'字幕の言語優先順位','SUBTITLE LANGUAGE PRIORITY'};list_names['language-priority-item']={'優先順位の変更','CHANGE PRIORITY'};list_names['language-priority-input']={'言語コードを編集','EDIT LANGUAGE CODES'}
list_names['online-input']={'URL 入力','OPEN URL'}
list_names['media-info']={'メディア情報','MEDIA INFORMATION'}
for k,v in pairs({['file-browser']={'ファイルブラウザー','FILE BROWSER'},['browser-file-actions']={'ファイル操作','FILE ACTIONS'},favorites={'お気に入り','FAVORITES'},['favorite-actions']={'お気に入り操作','FAVORITE ACTIONS'},['favorite-remove']={'登録解除','REMOVE FAVORITE'},['online-media']={'オンラインメディア','ONLINE MEDIA'},['online-format']={'画質','STREAMING QUALITY'},['online-clear']={'履歴消去','CLEAR URL HISTORY'},['global-search']={'全体検索','GLOBAL SEARCH'},guide={'操作ガイド','GUIDE'},['guide-detail']={'操作ガイド','GUIDE'}}) do list_names[k]=v end

local function hovered_item_index()
    if input_mode~='mouse' or not hover_id then return nil end
    local n=hover_id:match('^row(%d+)$') or hover_id:match('^librow(%d+)$') or hover_id:match('^libcard(%d+)$') or hover_id:match('^flow(%d+)$') or hover_id:match('^cardact(%d+)$') or hover_id:match('^rowact(%d+)$')
    return n and tonumber(n) or nil
end

local function list_position(total,count)
    if total==0 then return '00 / 00' end
    local first=clamp(offset+1,1,total)
    local last=clamp(offset+count,first,total)
    local h_idx=hovered_item_index()
    local active=(h_idx and h_idx>=1 and h_idx<=total and h_idx) or ((sel>=first and sel<=last) and sel) or first
    local fmt=total>=100 and '%d / %d' or '%02d / %02d'
    if total>count then
        return string.format(fmt..'  ·  %d–%d',active,total,first,last)
    end
    return string.format(fmt,active,total)
end

function X.draw_browser()
    local data=X.library_rows();local b=X.browser
    local w,h=math.min(1060,W-24),X.adaptive_height(508,770);local x,y=frame(w,h,'ライブラリ','MEDIA LIBRARY')
    local side=X.portrait_layout and math.min(148,math.floor(w*.26)) or 176;local rx=x+side+20;local rw=w-side-32
    rect(x+9,y+51,side+2,1,C.black,'58');rect(x+9,y+h-11,side+2,1,C.black,'58');rect(x+9,y+52,1,h-63,C.black,'58');rect(x+10+side,y+52,1,h-63,C.black,'58')
    rect(x+10,y+52,side,h-63,C.deep)
    rect(x+10,y+52,side,1,C.edge)
    X.library_nav_geometry={x=x+10,y=y+58,w=side,h=312}
    for i=X.nav_offset+1,math.min(#X.nav,X.nav_offset+7) do local v=X.nav[i]
        local index=i;local by=y+58+(i-X.nav_offset-1)*44
        local current_nav=(b.view==v[2] or (b.view=='remove' and v[2]=='manage') or (b.view=='root' and v[2]=='manage'))
        local hot=hover_id=='nav'..i or (b.focus=='nav' and b.nav==i)
        local a=tween('nav'..i,hot and 1 or 0)
        rect(x+14,by,side-10,38,current_nav and mix(C.deep,C.chrome,.58) or C.deep)
        if a>.01 then X.hover_coat(x+14,by,side-10,38,C.chrome,mix(C.panel,C.jade,.24),a*.82,C.jade) end
        if current_nav then rect(x+14,by,3,38,C.jade) end
        pair(x+24,by+4,X.translations[v[1]] or v[1],v[1],12,C.pearl,C.mute,7,{x+21,by,x+side+4,by+36})
        hit('nav'..i,x+14,by,side-10,38,function() X.nav_to(index) end)
    end
    X.scrollbar('scroll-library-nav',x+side+4,y+58,304,#X.nav,7,X.nav_offset,function(value) X.nav_offset=value end)
    rect(x+16,y+h-76,side-12,1,C.line)
    local status_str=X.scan_busy and (X.scan_stage=='tags' and X.scan_tag_total and ('TAGS '..tostring(X.scan_tag_done or 0)..' / '..tostring(X.scan_tag_total)) or X.scan_discovered and ('INDEXING '..tostring(X.scan_discovered)..'...') or 'INDEXING...') or (tostring(#X.library.files)..' '..X.language_text('件のメディア','media'))
    txt(x+20,y+h-66,status_str,11,C.jade,7,NUM)

    local view_name=b.view=='remove' and 'Manage library' or b.view
    for _,entry in ipairs(X.nav) do if entry[2]==b.view then view_name=entry[1] end end
    local label=b.folder or b.group or view_name
    if b.season then label=label..' / '..X.ui_text('Season')..' '..b.season end
    if b.album then label=label..' / '..(b.album:match('\n(.*)$') or b.album) end
    local show_lib_search=(b.view~='manage' and b.view~='remove' and b.view~='root')
    local sw=show_lib_search and math.min(270,math.max(150,math.floor(rw*.34))) or 0
    local crumb_w=show_lib_search and (rw-sw-8) or rw
    rect(rx,y+51,crumb_w,26,C.deep);rect(rx,y+51,crumb_w,1,C.line)
    local crumb_label=X.ui_text('Library')..'  /  '..X.ui_text(label)
    local back_pad=#b.stack>0 and 58 or 10
    txt(rx+10,y+64,crumb_label,12,C.pearl,4,'KAIRO_MEDIA_EN',{rx+8,y+51,rx+crumb_w-back_pad,y+77},false,true)
    if #b.stack>0 then txt(rx+crumb_w-10,y+64,'‹ '..X.language_text('上へ','Back'),10,C.jade,6,EN) end
    hit('crumb',rx,y+51,crumb_w,26,function() if #b.stack>0 then X.browser_back() end end)
    if show_lib_search then
        X.draw_inline_search_bar('lib-search',rx+rw-sw,y+51,sw,26,'',X.language_text('ライブラリを検索…','Search library…'),false)
    end

    if b.view=='manage' or b.view=='remove' or b.view=='root' then
        txt(rx+2,y+84,X.ui_text('Library management'),11,C.mute,7,EN)
    else
        local dens_x=rx+rw-232
        local info_right=dens_x-12
        local playable_paths=nil
        if (b.album or b.season or b.folder) and #data>0 then
            playable_paths={}
            for i=1,#data do if data[i].path then playable_paths[#playable_paths+1]=data[i].path end end
            if #playable_paths==0 then playable_paths=nil end
        end
        if playable_paths then
            local qw,pw=74,66
            local qx=dens_x-8-qw;local px=qx-4-pw;local py=y+80
            info_right=px-12
            local phot=hover_id=='lib-play-all'
            local pfg=X.key_face(px,py,pw,21,phot and .88 or .36)
            rect(px,py+20,pw,1,C.jade)
            txt(px+pw/2,py+10,X.language_text('全再生','Play all'),9,pfg,5,EN,{px+2,py,px+pw-2,py+21},false,true)
            hit('lib-play-all',px,py,pw,21,function() X.collection_queue({members=playable_paths},true) end)
            local qhot=hover_id=='lib-queue-all'
            local qfg=X.key_face(qx,py,qw,21,qhot and .85 or .14)
            txt(qx+qw/2,py+10,X.language_text('キュー追加','Queue all'),9,qfg,5,EN,{qx+2,py,qx+qw-2,py+21},false,true)
            hit('lib-queue-all',qx,py,qw,21,function() X.collection_queue({members=playable_paths},false) end)
        elseif b.view=='music' and not b.album then
            local albums_on=prefs.music_library_view~='Tracks'
            local pill_x=dens_x-122;local pill_y=y+80
            info_right=pill_x-12
            rect(pill_x,pill_y,56,21,albums_on and C.chrome or C.deep);rect(pill_x,pill_y+20,56,1,albums_on and C.jade or C.line)
            txt(pill_x+28,pill_y+10,X.language_text('アルバム','Albums'),9,albums_on and C.pearl or C.mute,5,EN)
            hit('music-view-albums',pill_x,pill_y,56,21,function() if prefs.music_library_view~='Albums' then prefs.music_library_view='Albums';sel=1;offset=0;save_prefs();X.invalidate() end end)
            rect(pill_x+58,pill_y,54,21,not albums_on and C.chrome or C.deep);rect(pill_x+58,pill_y+20,54,1,not albums_on and C.jade or C.line)
            txt(pill_x+85,pill_y+10,X.language_text('曲一覧','Tracks'),9,not albums_on and C.pearl or C.mute,5,EN)
            hit('music-view-tracks',pill_x+58,pill_y,54,21,function() if prefs.music_library_view~='Tracks' then prefs.music_library_view='Tracks';sel=1;offset=0;save_prefs();X.invalidate() end end)
        end
        local filter_str=X.query~='' and X.ui_text('Search: '..X.query) or X.ui_text('Filter: '..(prefs.library_filter or 'All'))
        txt(rx+2,y+84,filter_str..(X.scan_busy and ('   ·   '..X.ui_text(X.scan_stage=='tags' and 'Reading music tags' or 'Discovering media files')) or ''),11,C.mute,7,EN,{rx,y+79,info_right,y+102})
        local cols,rows=X.library_grid()
        local dens_label=X.card_view() and (tostring(cols)..'×'..tostring(rows)) or X.ui_text(tostring(X.library_capacity())..(X.coverflow_view() and ' items' or ' rows'))
        rect(dens_x,y+80,76,21,hover_id=='density' and C.chrome or C.deep);rect(dens_x,y+100,76,1,hover_id=='density' and C.jade or C.line)
        txt(dens_x+38,y+90,dens_label..'  ▾',10,C.jade,5,NUM,{dens_x+2,y+80,dens_x+74,y+101})
        hit('density',dens_x,y+80,76,21,X.cycle_library_density)
        rect(rx+rw-148,y+80,148,21,hover_id=='sort' and C.chrome or C.deep);rect(rx+rw-148,y+100,148,1,C.line)
        txt(rx+rw-10,y+90,X.ui_text(prefs.library_sort)..'  ▾',10,C.jade,6,EN,{rx+rw-144,y+80,rx+rw-6,y+101})
        hit('sort',rx+rw-148,y+80,148,21,X.sort)
    end

    sel=clamp(sel,1,math.max(1,#data));X.priority_path=data[sel] and (data[sel].path or data[sel].source)
    local content_top=y+107
    local content_h=h-182
    local cards=X.card_view()
    local step,count=X.library_step(),X.library_capacity()
    local rh=content_h/math.max(1,count)
    offset=math.floor(clamp(offset,0,math.max(0,math.ceil((#data-count)/step)*step))/step)*step
    if input_mode=='keyboard' then X.scroll_selection(#data,count,step) end
    X.library_geometry={x=rx,y=content_top,w=rw+10,h=content_h}
    if cards then X.draw_cards(data,rx,y,rw,h,content_top)
    elseif X.coverflow_view() then X.draw_coverflow(data,rx,y,rw,h,content_top)
    else
        for j=1,count do local i=offset+j;local v=data[i];if v then
            local by=content_top+(j-1)*rh
            local ch=rh-4
            local sel_here=input_mode=='keyboard' and b.focus=='content' and sel==i
            local hot=hover_id=='librow'..i or hover_id=='rowact'..i
            local a=tween('librow'..i,(sel_here or hot) and 1 or 0)
            X.shadow(rx,by,rw,ch,.45)
            grad(rx,by,rw,ch,C.panel,C.deep)
            if a>.01 then X.hover_coat(rx,by,rw,ch,mix(C.chrome,C.lcd,.54),mix(C.panel,C.jade,.26),a*.86,C.jade) end
            rect(rx,by,3,ch,sel_here and C.pearl or (hot and C.lcd or C.jade))
            local mid=mix(C.panel,C.lcd,a*.48)
            local fg=X.legible(mid)
            local muted=fg=='000000' and mix(C.ink,'000000',.35) or C.mute
            local tx=rx+12
            if prefs.library_layout~='Details' and v.thumb and prefs.thumbnails=='yes' then
                local is_sq=v.kind=='Music' or (v.art_key and (v.art_key:match('^album:') or v.art_key:match('^artist:'))) or (v.thumb.path and X.media_kind(v.thumb.path)=='Music')
                local th=math.min(40,ch-8);local tw=math.floor(th*(is_sq and 1 or 16/9))
                rect(tx-1,by+math.floor((ch-th)/2)-1,tw+2,th+2,C.line)
                rect(tx,by+math.floor((ch-th)/2),tw,th,C.black)
                X.thumb(v.thumb,tx,by+math.floor((ch-th)/2),tw,th,is_sq and 'library-square' or nil)
                tx=tx+tw+10
            end
            local right_pad=(v.path or v.members) and 154 or 132
            if prefs.library_layout=='Details' then
                txt(tx,by+math.floor(ch/2),v.title,13,fg,4,'KAIRO_MEDIA_EN',{tx,by,rx+rw*.52,by+ch},sel_here,true)
                txt(rx+rw*.54,by+math.floor(ch/2),v.kind or (v.count and 'Collection' or ''),10,muted,4,EN,{rx+rw*.53,by,rx+rw*.70,by+ch})
                txt(rx+rw*.71,by+math.floor(ch/2),tostring(v.year or ''),10,muted,4,NUM,{rx+rw*.70,by,rx+rw-right_pad,by+ch})
            else
                X.row_text(tx,by,v,fg,muted,rx+rw-right_pad,by+ch,v.path or v.source)
            end
            local val_right=rx+rw-((v.path or v.members) and 34 or 10)
            txt(val_right,by+10,v.value or '',10,fg,9,NUM,{rx+rw-right_pad,by,val_right+2,by+28})
            if v.progress and v.progress>0 then rect(val_right-112,by+32,112,3,C.line);rect(val_right-112,by+32,112*v.progress,3,C.jade) end
            if v.path or v.members then
                local mx_btn,my_btn=rx+rw-26,by+math.floor((ch-20)/2)
                local act_hot=hover_id=='rowact'..i
                if sel_here or hot then
                    local dot_color=X.key_face(mx_btn,my_btn,20,20,act_hot and .85 or .12)
                    X.vector_glyph('dots',mx_btn+10,my_btn+10,12,dot_color)
                    hit('rowact'..i,mx_btn-2,my_btn-2,24,24,function(px,py)
                        sel=i;b.focus='content';X.context_open(v,px or mx_btn,py or (my_btn+20))
                    end)
                end
            end
            hit('librow'..i,rx,by,rw,ch,function() sel=i;b.focus='content';v.fn() end,i);hits[#hits].library_row=v
        end end
    end
    X.scrollbar('scroll-library',rx+rw+4,content_top,content_h-4,math.ceil(#data/step),count/step,offset/step,function(value)
        offset=value*step;sel=clamp(sel,offset+1,math.max(offset+1,math.min(#data,offset+count)))
    end)
    if #data==0 then
        local heading,detail='No media in this view',#X.library.roots==0 and 'Manage library → Add folder' or 'Try another view, clear search or rescan'
        if X.scan_stage=='files' then heading,detail='Discovering media files','Files are being discovered. Please wait.'
        elseif X.scan_stage=='tags' then heading,detail='No media matches the current view','Media will appear before music tag reading finishes.'
        elseif X.scan_problem then heading,detail=X.scan_problem,'Check the library roots and rescan.' end
        txt(rx+rw/2,y+h*.44,heading,18,C.mute,5,EN)
        txt(rx+rw/2,y+h*.44+28,detail,12,C.mute,5,EN)
    end
    local show_actions=b.view~='manage' and b.view~='remove' and b.view~='root' and #data>0
    txt(rx+2,y+h-68,list_position(#data,count)..(show_actions and ('   ·   '..X.language_text('⋯: メニュー','⋯: actions')) or ''),10,C.mute,7,EN,{rx,y+h-72,rx+rw,y+h-48})
    local section=X.nav[b.nav]
    local nested=b.folder or b.group or b.season or b.album or (section and b.view~=section[2])
    local items={
        {'戻る','Back',nested and X.browser_back or back,false,'nav'},
        {'検索','Search',X.search,false,'mode'},
        {'絞込','Filter',X.filter_cycle,false,'mode'},
        {'表示',prefs.library_layout,function() local all={'Cards','List','Details','Cover flow'};local n=1;for i,v in ipairs(all) do if v==prefs.library_layout then n=i end end;prefs.library_layout=all[n%#all+1];offset=0;sel=1;save_prefs();dirty=true end,false,'mode'},
        {'管理','Manage',function() X.nav_to(X.nav_index('manage')) end,false,'utility'}
    }
    if b.view=='manage' or b.view=='remove' or b.view=='root' then
        items={
            {'戻る','Back',X.browser_back,false,'nav'},
            {'フォルダ追加','Add folder',X.add_folder,false,'mode'},
            {'索引更新','Rescan',X.scan,false,'utility'},
            {'選択を実行','Open selected',function() local v=data[sel];if v then v.fn() end end,false,'primary'}
        }
    end
    X.role_soft(X.portrait_layout and x+10 or rx,y+h-44,X.portrait_layout and w-20 or rw,items,36)
    if X.library_popup then X.draw_library_popup() end
end

function draw_list()
    if mode=='file-browser' then X.draw_file_browser();return end
    if mode=='library' then X.draw_browser();return end
    if mode=='media-info' then X.draw_media_info();return end
    if mode=='guide-detail' then X.draw_guide_detail();return end
    if mode=='online-input' then X.draw_url_entry();return end
    if mode=='online-media' and X.draw_online_deck then X.draw_online_deck();return end
    if mode=='playlist' and X.draw_playlist_deck then X.draw_playlist_deck();return end
    if mode=='favorites' and X.draw_favorites_deck then X.draw_favorites_deck();return end
    if mode=='bookmarks' and X.draw_bookmarks_deck then X.draw_bookmarks_deck();return end
    if mode=='history' and X.draw_history_deck then X.draw_history_deck();return end
    if mode=='language-priority-input' then X.draw_language_priority_input();return end
    local data=get_list()
    local wide=(mode=='global-search' or mode=='history' or mode=='favorites' or mode=='bookmarks')
    local w,h=math.min(wide and 860 or 780,W-24),X.adaptive_height(wide and 486 or 458,680)
    local details=mode=='music-details'
    local count=details and X.list_capacity() or 6
    if details then
        w=math.min(w,610)
        h=math.min(h,121+count*math.ceil(27*clamp(tonumber(prefs.text_scale) or 100,80,120)/100))
    end
    local n=list_names[mode]; local x,y=frame(w,h,n[1],n[2])
    local list_can_search=(mode=='history' or mode=='playlist' or mode=='favorites' or mode=='series')
    local list_search_show=list_can_search and (X.inline_search_open or (X.query or '')~='' or (X.inline_setting and X.inline_setting.row==inline_search_row))
    local top=(mode=='setting-search' or mode=='global-search' or list_search_show) and 88 or 53
    local rh=(h-68-top)/count
    if mode=='setting-search' then
        X.settings_search_field(x+12,y+52,w-24,28,true)
    elseif mode=='global-search' then
        X.draw_inline_search_bar('global-search',x+12,y+52,w-24,28,X.language_text('全体検索','SEARCH'),X.language_text('作品・曲・履歴・設定を検索…','Search media, bookmarks, history & settings…'),true)
    elseif list_search_show then
        X.draw_inline_search_bar('list-search',x+12,y+52,w-24,28,X.language_text('検索','SEARCH'),X.language_text('絞り込み検索…','Type to filter…'),false)
    end
    sel=clamp(sel,1,math.max(1,#data));offset=clamp(offset,0,math.max(0,#data-count))
    if input_mode=='keyboard' then X.scroll_selection(#data,count) end
    X.list_geometry={x=x+10,y=y+top,w=w-20,h=h-68-top}
    if #data==0 then
        local empty_en=mode=='setting-search' and ((X.settings_query or '')=='' and 'Type to search settings' or 'No matching settings') or (mode=='global-search' and ((X.global_query or '')=='' and 'Type above to search media, bookmarks, history & settings' or 'No matching results') or 'No items available')
        pair(x+w/2,y+h*.42,'項目がありません',empty_en,16,C.mute,C.mute,8)
    end
    for j=1,count do local i=offset+j; local v=data[i]; if v then
        local by=y+top+(j-1)*rh; local ch=rh-5
        local sel_here=input_mode=='keyboard' and sel==i or sel==i and mode=='setting-values'
        local hot=hover_id=='row'..i
        local a=tween('row'..i,(focused('row'..i,sel==i) or sel_here) and 1 or 0)
        local fg,subfg=X.key_face(x+12,by,w-24,ch,a)
        local tx=x+50
        if not details then txt(x+22,by+9,string.format('%02d',i),10,a>.3 and fg or C.mute,7,NUM) end
        if v.thumb and prefs.thumbnails=='yes' then
            local is_sq=v.thumb.preview_shape=='music-cover' or (v.thumb.path and X.media_kind(v.thumb.path)=='Music')
            local th=math.min(40,ch-6);local tw=math.floor(th*(is_sq and 1 or 16/9))
            rect(x+49,by+math.floor((ch-th)/2)-1,tw+2,th+2,C.line)
            rect(x+50,by+math.floor((ch-th)/2),tw,th,C.black)
            X.thumb(v.thumb,x+50,by+math.floor((ch-th)/2),tw,th,is_sq and 'music-cover' or nil)
            tx=x+60+tw
        end
        if details then
            local split=x+math.min(168,math.floor(w*.38))
            local center=by+ch/2
            txt(x+22,center,v.title,12,subfg,4,EN,{x+20,by,split-8,by+ch})
            txt(split,center,v.sub,13,fg,4,'KAIRO_MEDIA',{split,by,x+w-20,by+ch},false,true)
        elseif mode=='font-presets' then
            txt(tx,by+5,v.title,14,fg,7,EN,{tx,by,x+w-155,by+26},true,true)
            local ui_f,timer_f,tech_f,media_f=v.sub:match('^UI: (.-)  |  Timer: (.-)  |  Tech: (.-)  |  Media: (.*)$')
            if ui_f then txt(tx,by+24,'UI: '..ui_f..'  /  Timer: '..timer_f,9,subfg,7,EN,{tx,by+22,x+w-151,by+38},false,true);txt(tx,by+37,'Tech: '..tech_f..'  /  Media: '..media_f,9,subfg,7,EN,{tx,by+35,x+w-18,by+ch},false,true) end
        else
            X.row_text(tx,by,v,fg,subfg,x+w-162,by+ch,v.raw_title or mode=='history' or mode=='playlist' or mode=='devices')
        end
        if v.palette then X.palette_swatches(x+w-130,by+math.floor((ch-16)/2),16,v.palette) end
        if v.swatch and type(v.value)=='string' and v.value:match('^%x%x%x%x%x%x$') then X.swatch(x+w-128,by+math.floor((ch-18)/2),18,18,v.value,true) end
        if mode=='global-search' and v.value~='' and v.value~='>' then
            local badge_w=math.max(54,#v.value*7+14)
            local bx_tag=x+w-22-badge_w;local by_tag=by+math.floor((ch-20)/2)
            rect(bx_tag,by_tag,badge_w,20,C.deep);rect(bx_tag,by_tag,badge_w,1,C.line)
            txt(bx_tag+badge_w/2,by_tag+10,v.value:upper(),9,C.jade,5,NUM,nil,true,true)
        else
            local rm_on=(mode=='history' and X.history_remove_mode) or (mode=='playlist' and X.playlist_remove_mode)
            local vx_val=rm_on and (x+w-62) or (x+w-22)
            txt(vx_val,by+10,v.value or '',11,fg,9,NUM,{vx_val-134,by,vx_val+6,by+30})
        end
        if v.font_sample then txt(x+w-20,by+ch/2,'0123 / 再生',13,fg,6,'KAIRO_SPECIMEN:'..v.font_sample,{x+w-153,by,x+w-16,by+ch},false,true) end
        if mode=='history' and v.progress then X.recent_progress(X.history_remove_mode and (x+w-188) or (x+w-148),by+ch-11,126,v.progress) elseif v.progress then rect(x+w-148,by+ch-9,126,3,C.line);rect(x+w-148,by+ch-9,126*v.progress,3,C.jade) end
        local rm_row=(mode=='history' and v.history_item and X.history_remove_mode) or (mode=='playlist' and v.playlist_index~=nil and X.playlist_remove_mode)
        if rm_row then
            local rx_del=x+w-52;local ry_del=by+math.floor((ch-20)/2);local bw_del=34
            local bcol=hot and C.amber or C.line
            rect(x+12,by,2,ch,hot and C.amber or mix(C.amber,C.deep,.45))
            rect(rx_del,ry_del,bw_del,20,hot and mix(C.deep,C.amber,.24) or C.deep)
            rect(rx_del,ry_del,bw_del,1,bcol);rect(rx_del,ry_del+19,bw_del,1,bcol)
            rect(rx_del,ry_del,1,20,bcol);rect(rx_del+bw_del-1,ry_del,1,20,bcol)
            txt(rx_del+bw_del/2,ry_del+10,'DEL',9,hot and C.pearl or C.amber,5,NUM,nil,true,true)
        end
        if mode=='history' and v.history_item then
            hit('row'..i,x+12,by,w-24,ch,function() sel=i;if X.history_remove_mode then X.history_remove(v.history_item) else v.fn() end end,i)
        elseif mode=='playlist' and v.playlist_index~=nil then
            hit('row'..i,x+12,by,w-24,ch,function() sel=i;if X.playlist_remove_mode then X.playlist_remove(v.playlist_index) else v.fn() end end,i)
        else
            hit('row'..i,x+12,by,w-24,ch,function() sel=i;v.fn() end,i)
        end
    end end
    X.scrollbar('scroll-list',x+w-9,y+top,h-72-top,#data,count,offset,function(value) offset=value;sel=clamp(sel,offset+1,math.max(offset+1,math.min(#data,offset+count))) end)
    local searchable=mode=='favorites' or mode=='series' or mode=='history' or mode=='playlist' or mode=='setting-values'
    txt(x+14,y+h-61,list_position(#data,count)..(mode=='series' and ('   ·   '..tostring(X.group or '')) or '')..(searchable and ('   ·   '..(X.query~='' and ('Filter: '..X.query) or ('Ctrl+K: '..X.ui_text('Search')))) or ''),10,C.mute,7,NUM,{x+12,y+h-64,x+w-12,y+h-46})
    if mode=='global-search' then
        X.role_soft(x+10,y+h-44,w-20,{{'戻る','Back',back,false,'nav'},{'消去','Clear',function() X.global_query='';X.global_results={};sel=1;offset=0;X.invalidate() end,false,'utility'},{'検索語入力','Search',X.global_search_prompt,false,'primary'}})
    elseif mode=='library-actions' then
        X.role_soft(x+10,y+h-44,w-20,{{'戻る','Back',back,false,'nav'},{'実行','Run selected action',function() local r=data[sel];if r then r.fn() end end,false,'primary'}})
    elseif mode=='history' then
        X.role_soft(x+10,y+h-44,w-20,{{'戻る','Back',function() if X.history_remove_mode then X.history_remove_mode=nil;dirty=true else back() end end,false,'nav'},{'検索','Search',X.search,false,'mode'},{'削除',X.history_remove_mode and 'Done removing' or 'Remove',function() X.history_remove_mode=not X.history_remove_mode;if X.history_remove_mode then toast(X.language_text('削除する項目をクリックしてください','Click an item to remove it from history')) end;dirty=true end,X.history_remove_mode==true,X.history_remove_mode and 'danger' or 'utility'},{'履歴消去','Clear history',function() X.history_remove_mode=nil;X.history_clear_origin='history';set_mode('confirm') end,false,'danger'}})
    elseif mode=='playlist' then
        X.role_soft(x+10,y+h-44,w-20,{{'戻る','Back',function() if X.playlist_remove_mode then X.playlist_remove_mode=nil;dirty=true else back() end end,false,'nav'},{'検索','Search',X.search,false,'mode'},{'削除',X.playlist_remove_mode and 'Done removing' or 'Remove',function() X.playlist_remove_mode=not X.playlist_remove_mode;if X.playlist_remove_mode then toast(X.language_text('削除する項目をクリックしてください','Click an item to remove it from playlist')) end;dirty=true end,X.playlist_remove_mode==true,X.playlist_remove_mode and 'danger' or 'utility'},{'全消去','Clear playlist',X.playlist_clear,false,'danger'}})
    elseif searchable then
        X.role_soft(x+10,y+h-44,w-20,{{'戻る','Back',back,false,'nav'},{'メニュー','Menu',home,false,'nav'},{'検索','Search',X.search,false,'mode'},{'開く','Open',function() local r=data[sel];if r then r.fn() end end,false,'primary'}})
    elseif mode=='palette' then
        X.role_soft(x+10,y+h-44,w-20,{{'戻る','Back',back,false,'nav'},{'適用','Apply',X.palette_apply_current,false,'primary'},{'閉じる','Close',close_ui,false,'utility'}})
    else
        X.role_soft(x+10,y+h-44,w-20,{{'戻る','Back',back,false,'nav'},{'メニュー','Menu',home,false,'nav'},{'閉じる','Close',close_ui,false,'utility'}})
    end
end

function X.file_browser_capacity()
    return math.max(5,math.floor((X.adaptive_height(500,740)-162)/29))
end

function X.file_browser_pinned(dir)
    if not dir or dir=='' then return false end
    local k=X.key(dir)
    for _,p in ipairs(prefs.pinned_folders or {}) do if X.key(p)==k then return true end end
    return false
end

function X.file_browser_toggle_pin()
    local dir=X.file_browser and X.file_browser.dir
    if not dir or dir=='' then toast(X.language_text('先にフォルダを開いてください','Open a folder to pin it'));return end
    prefs.pinned_folders=type(prefs.pinned_folders)=='table' and prefs.pinned_folders or {}
    local k=X.key(dir);local next_pins={};local removed=false
    for _,p in ipairs(prefs.pinned_folders) do
        if X.key(p)==k then removed=true else next_pins[#next_pins+1]=p end
    end
    if not removed then next_pins[#next_pins+1]=dir end
    prefs.pinned_folders=next_pins;save_prefs();dirty=true
    toast(removed and X.language_text('ピン留めを解除しました','Unpinned folder') or X.language_text('サイドバーにピン留めしました','Pinned folder to sidebar'))
end

local function drive_color(hover)
    return mix(mix(C.chrome,C.pearl,.69),'000000',hover)
end

function X.draw_file_browser()
    local data=X.file_browser_rows();local b=X.file_browser
    local w,h=math.min(1060,W-24),X.adaptive_height(500,740);local x,y=frame(w,h,'ファイルブラウザー','FILE BROWSER')
    local side=X.portrait_layout and math.min(156,math.floor(w*.28)) or 192
    local rx=x+side+20;local rw=w-side-34
    local count=X.file_browser_capacity();local top=y+108;local body_h=h-162;local pitch=body_h/count

    rect(x+9,y+51,side+2,1,C.black,'58');rect(x+9,y+h-55,side+2,1,C.black,'58');rect(x+9,y+52,1,h-107,C.black,'58');rect(x+10+side,y+52,1,h-107,C.black,'58')
    rect(x+10,y+52,side,h-107,C.deep);rect(x+10,y+52,side,1,C.edge)
    grad(x+10,y+53,side,24,C.chrome,C.deep)
    txt(x+20,y+60,X.language_text('場所・ピン留め','LOCATIONS & PINS'),10,C.jade,7,EN)
    
    local locations={};local seen={}
    local function add_loc(label,p,kind)
        if p and p~='' and not seen[X.key(p)] then
            seen[X.key(p)]=true;locations[#locations+1]={label=label,path=p,kind=kind or 'folder'}
        end
    end
    for _,p in ipairs(prefs.pinned_folders or {}) do add_loc(X.basename(p),p,'pin') end
    local user_home=os.getenv('USERPROFILE') or os.getenv('HOME');add_loc(X.language_text('ホーム','Home'),user_home,'folder')
    if user_home then
        for _,n in ipairs({'Videos','Music','Downloads','Documents'}) do
            local full=utils.join_path(user_home,n);local info=X.cached_info(full)
            if info and info.is_dir then add_loc(n,full,'folder') end
        end
    end
    for _,p in ipairs(X.system_drives and X.system_drives() or b.roots or {}) do
        if p:gsub('\\','/'):match('^%a:/?$') then add_loc(p:gsub('[\\/]+$',''),p,'drive') end
    end
    for _,p in ipairs(X.library.roots or {}) do add_loc(X.basename(p),p,'folder') end

    local nav_count=math.max(1,math.floor((h-146)/26))
    b.nav_count=nav_count;b.nav_total=#locations;b.nav_x=x+10;b.nav_w=side
    b.nav_offset=clamp(b.nav_offset or 0,0,math.max(0,#locations-nav_count))
    for i=b.nav_offset+1,math.min(#locations,b.nav_offset+nav_count) do
        local v=locations[i];local yy=y+82+(i-b.nav_offset-1)*26
        local selected=b.dir and X.key(b.dir)==X.key(v.path)
        local hot=hover_id=='fileloc'..i
        local ink=C.mute
        if selected or hot then ink=X.key_face(x+14,yy,side-14,24,selected and .82 or .42) end
        X.vector_glyph(v.kind,x+26,yy+12,12,v.kind=='drive' and drive_color(hot and 1 or 0) or mix(v.kind=='pin' and C.amber or C.jade,C.deep,(selected or hot) and .2 or 0))
        txt(x+39,yy+12,v.label,12,ink,4,'KAIRO_MEDIA_EN',{x+38,yy,x+side-2,yy+24},selected,true)
        hit('fileloc'..i,x+14,yy,side-10,24,function() X.file_browser_scan(v.path) end)
    end
    X.scrollbar('scroll-file-locations',x+side+4,y+82,h-146,#locations,nav_count,b.nav_offset,function(v) b.nav_offset=v end)

    rect(rx,y+52,rw,28,C.deep);rect(rx,y+52,rw,1,C.line);rect(rx,y+79,rw,1,C.line)
    local crumbs={{name=X.language_text('ドライブ','Drives'),path=false}}
    if b.dir then
        local dir=b.dir:gsub('\\','/');local base='';local tail=dir
        local drive=dir:match('^%a:');local unc=dir:match('^(//[^/]+/[^/]+)')
        if drive then base=drive..'/';tail=dir:sub(#base+1);crumbs[#crumbs+1]={name=drive,path=base}
        elseif unc then base=unc;tail=dir:sub(#unc+1);crumbs[#crumbs+1]={name=unc,path=unc}
        elseif dir:sub(1,1)=='/' then base='/';tail=dir:sub(2);crumbs[#crumbs+1]={name='/',path=base} end
        for part in tail:gmatch('[^/]+') do base=base:gsub('/+$','')..'/'..part;crumbs[#crumbs+1]={name=part,path=base} end
    end
    local fb_sw=math.min(200,math.max(120,math.floor(rw*.26)))
    local path_btn_w=64+fb_sw+6
    local available=rw-path_btn_w-12;local cursor=rx+6;local first=#crumbs;local total_w=0
    for i=#crumbs,1,-1 do
        local width=math.min(156,math.max(44,math.floor(X.text_width(crumbs[i].name,11,EN,false))+20))
        crumbs[i].width=width
        if total_w+width>available and i<#crumbs then break end
        first=i;total_w=total_w+width
    end
    if first>1 then
        txt(cursor+6,y+66,'‹',13,C.jade,4,EN)
        hit('file-crumb-up',cursor,y+52,18,28,function() X.file_browser_back() end)
        cursor=cursor+18
    end
    for i=first,#crumbs do
        local c=crumbs[i];local width=math.min(c.width,rx+rw-path_btn_w-8-cursor)
        if width>14 then
            local hot=hover_id=='file-crumb'..i
            local ink=C.mute
            if hot or i==#crumbs then ink=X.key_face(cursor,y+55,width-4,22,hot and .62 or .24) end
            txt(cursor+(width-4)/2,y+66,c.name,11,ink,5,EN,{cursor+2,y+55,cursor+width-6,y+77},false,true)
            if i<#crumbs then txt(cursor+width-6,y+66,'/',10,C.line,5,EN) end
            hit('file-crumb'..i,cursor,y+52,width,28,function() X.file_browser_scan(c.path or nil) end)
            cursor=cursor+width
        end
    end
    local pbx=rx+rw-path_btn_w-3
    local path_ink=X.key_face(pbx,y+55,path_btn_w,22,hover_id=='file-path' and .82 or 0)
    txt(pbx+path_btn_w/2,y+66,X.language_text('パス入力','Path…'),11,path_ink,5,EN)
    hit('file-path',pbx,y+52,path_btn_w+3,28,X.file_browser_go)

    local sort_by=b.sort_by or 'name'
    local arrow=b.descending and ' ▾' or ' ▴'
    grad(rx,y+84,rw,21,mix(C.panel,C.chrome,.65),C.deep)
    if not b.dir then
        txt(rx+12,y+94,X.language_text('ドライブとフォルダ','Drives and folders'),13,C.pearl,4,EN)
    else
        txt(rx+32,y+94,X.language_text('名前','NAME')..(sort_by=='name' and arrow or ''),10,sort_by=='name' and C.jade or C.pearl,4,EN)
        hit('file-sort-name',rx,y+84,rw*.66,21,function() if b.sort_by=='name' or not b.sort_by then b.descending=not b.descending else b.sort_by='name';b.descending=false end;b.rows_key=nil;sel=1;offset=0;dirty=true end)
        txt(rx+rw*.68,y+94,X.language_text('種類','TYPE')..(sort_by=='type' and arrow or ''),10,sort_by=='type' and C.jade or C.mute,4,EN)
        hit('file-sort-type',rx+rw*.66,y+84,rw*.17,21,function() if b.sort_by=='type' then b.descending=not b.descending else b.sort_by='type';b.descending=false end;b.rows_key=nil;sel=1;offset=0;dirty=true end)
        txt(rx+rw-10,y+94,X.language_text('サイズ','SIZE')..(sort_by=='size' and arrow or ''),10,sort_by=='size' and C.jade or C.mute,6,EN)
        hit('file-sort-size',rx+rw*.83,y+84,rw*.17,21,function() if b.sort_by=='size' then b.descending=not b.descending else b.sort_by='size';b.descending=true end;b.rows_key=nil;sel=1;offset=0;dirty=true end)
    end

    sel=clamp(sel,1,math.max(1,#data));offset=clamp(offset,0,math.max(0,#data-count))
    if input_mode=='keyboard' then X.scroll_selection(#data,count) end
    X.list_geometry={x=rx,y=top,w=rw,h=body_h}
    if #data==0 then
        pair(rx+rw/2,top+body_h*.40,'メディアが見つかりません',b.error or 'No matching folders or media files',15,C.mute,C.mute,8)
    end
    for j=1,count do local i=offset+j;local v=data[i];if v then
        local yy=top+(j-1)*pitch;local ch=pitch-1
        local hot=hover_id=='row'..i
        local kb=input_mode=='keyboard' and sel==i
        local a=tween('fbrow'..i,(hot or kb) and 1 or 0)
        if not b.dir and v.browser_path then
            local top=mix(mix(C.panel,C.chrome,.22),mix(C.lcd,C.pearl,.16),a*.82)
            local base=mix(C.deep,mix(C.chrome,C.lcd,.66),a*.82)
            local bottom=mix(mix(base,top,.25),C.deep,a*.28)
            local face_y,face_h=yy,ch
            local center_y=math.floor(face_y+face_h/2+.5)
            local text_y=center_y-1
            grad(rx,face_y,rw,face_h,top,bottom)
            local ink=X.legible(mix(top,bottom,.5))
            local muted=X.legible(mix(top,bottom,.75))
            local drive=v.browser_kind=='drive'
            local size=math.min(17,ch-7)
            X.vector_glyph(drive and 'drive' or 'folder',rx+19,center_y,size,drive and drive_color(a) or mix(C.amber,C.deep,a*.20))
            local title=drive and v.title or X.basename(v.browser_path)
            local tx=rx+37
            local edge=rx+rw-23
            local wide=rw>=380
            local path_x=rx+rw*.43
            txt(tx,text_y,title,14,ink,4,'KAIRO_MEDIA_EN',{tx,yy,wide and path_x-10 or edge,yy+ch},false,true)
            if wide then
                local detail=drive and v.type_label or v.browser_path
                txt(path_x,text_y,detail,11,muted,4,'KAIRO_MEDIA_EN',{path_x,yy,edge,yy+ch},false,true)
            end
            txt(rx+rw-12,text_y,'›',16,muted,5,EN,nil,false,true)
        else
            local bg=i%2==0 and mix(C.deep,C.panel,.54) or mix(C.deep,C.panel,.82)
            local fg=X.legible(bg)
            local subfg=mix(fg,bg,.22)
            if a>.01 then
                fg,subfg=X.key_face(rx,yy,rw,ch,a)
            else
                rect(rx,yy,rw,ch,bg)
            end
            local kind=v.browser_kind or 'folder'
            local glyph_kind=kind=='up' and 'up' or kind=='drive' and 'drive' or kind=='audio' and 'audio' or kind=='file' and 'video' or 'folder'
            local glyph_col=kind=='folder' and C.amber or (kind=='drive' and C.pearl or C.jade)
            X.vector_glyph(glyph_kind,rx+16,yy+ch/2,14,kind=='drive' and drive_color(a) or mix(glyph_col,C.deep,a*.20))
            txt(rx+32,yy+ch/2,v.title,13,fg,4,'KAIRO_MEDIA_EN',{rx+30,yy,rx+rw*.66,yy+ch},false,true)
            txt(rx+rw*.68,yy+ch/2,v.type_label or ({file='Video',audio='Audio',folder='Folder',drive='Drive',up='Parent'})[kind] or '',10,subfg,4,EN,{rx+rw*.67,yy,rx+rw*.84,yy+ch},false,true)
            if (kind=='file' or kind=='audio') and v.browser_path then
                local size=v.size_bytes
                if size==nil then local info=X.cached_info(v.browser_path);size=info and info.size or false;v.size_bytes=size end
                if size and size>0 then
                    local label=size>=1073741824 and string.format('%.2f GB',size/1073741824) or size>=1048576 and string.format('%.1f MB',size/1048576) or string.format('%d KB',math.max(1,math.floor(size/1024)))
                    txt(rx+rw-10,yy+ch/2,label,10,subfg,6,NUM)
                end
            end
        end
        hit('row'..i,rx,yy,rw,ch,function() sel=i;v.fn() end,i)
    end end
    X.scrollbar('scroll-list',rx+rw+4,top,body_h,#data,count,offset,function(v) offset=v;sel=clamp(sel,offset+1,math.max(offset+1,math.min(#data,offset+count))) end)
    local pinned=X.file_browser_pinned(b.dir)
    txt(x+14,y+h-51,list_position(#data,count)..(X.query~='' and ('   ·   Filter: '..X.query) or '')..(b.dir and ('   ·   '..b.dir) or ''),10,C.mute,7,'KAIRO_MEDIA_EN',{x+12,y+h-54,x+w-12,y+h-38},false,true)
    X.role_soft(x+10,y+h-38,w-20,{
        {'戻る','Back',back,false,'nav'},
        {'上へ','Up',function() if not X.file_browser_back() then X.file_browser_scan(nil) end end,false,'nav'},
        {'絞込','Filter',X.search,false,'mode'},
        {pinned and 'ピン解除' or 'ピン留め',pinned and 'Unpin folder' or 'Pin folder',X.file_browser_toggle_pin,false,'utility'},
        {'開く','Open',function() local r=data[sel];if r then r.fn() end end,false,'primary'}
    },30)
end
