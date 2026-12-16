menu={
 {'library','ライブラリ','Library','Browse indexed media.',function() X.open_library() end},
 {'bookmark','ブックマーク','Bookmarks','Saved playback positions.',function() X.bookmark_open() end},
 {'playlist','プレイリスト','Playlists','Browse saved playlists.',function() set_mode('saved-playlists') end},
 {'browser','ファイルブラウザー','File browser','Browse drives and folders without indexing.',function() X.file_browser_open() end},
 {'online','オンラインメディア','Online media','Open streams and supported video sites.',function() X.online_open() end},
 {'music','音楽プレーヤー','Music player','Open the dedicated music interface.',function() X.music_open() end},
 {'settings','設定','Settings','Customize video, audio and interface.',function() set_mode('settings') end},
 {'chapter','映像プロファイル','Video profiles','Switch scalers, debanding and neural shaders.',function() set_mode('profiles') end},
 {'favorites','お気に入り','Favorites','Manage favorite media.',function() X.favorites_open() end}
}
function back()
    if mode=='online-subs' and X.sub_back() then return end
    if X.editing or X.dialog then return end
    if X.dropdown then X.dropdown=nil;dirty=true;return end
    if mode=='library' and X.library_popup then X.library_popup=nil;dirty=true;return end
    if mode=='category-reset' then X.reset_all_pending=nil end
    if mode=='language-priority-input' then X.settings_search_finish();X.language_priority_entry=nil end
    if mode=='online-input' and X.url_entry then X.url_cancel();return end
    if mode=='watch-source-confirm' then X.jam_leave();return end
    if mode=='clean' and X.music_visualizer_full then X.music_visualizer_full=nil;set_mode('music');return end
    if mode=='music' and X.music_cover_zoom then X.music_cover_zoom=nil;dirty=true;return end
    if mode=='music' then X.music_back();return end
    if mode=='home' then close_ui();return end
    if mode=='file-browser' and X.file_browser_back() then return end
    if mode=='palette-color' then X.palette_edit=nil end
    if mode=='library' and #X.browser.stack>0 then X.browser_back();return end
    if X.media_servers_back and X.media_servers_back() then return end
    if X.ui_back and X.ui_back() then return end
    if mode=='clean' then if gb('fullscreen',false) then mp.set_property_bool('fullscreen',false) elseif idle() then set_mode('home') end
    elseif mode=='home' then if not idle() then set_mode('clean') end
    elseif mode=='panel' then set_mode('clean')
    elseif mode=='library' then set_mode(idle() and 'home' or 'clean')
    elseif mode=='library-actions' or mode=='cleanup' then X.open_library()
    elseif mode=='metadata-edit' then set_mode('library-actions')
    elseif mode=='music-details' then set_mode('music')
    elseif mode=='palette' or mode=='import-confirm' or mode=='cache' then set_mode('settings')
    elseif mode=='equalizer' then if previous=='settings' then set_mode('settings') elseif X.audio_only then set_mode('music') else set_mode(idle() and 'home' or 'panel') end
    elseif mode=='shaders' then set_mode('profiles')
    elseif mode=='secondary' then set_mode('subtitles')
    elseif mode=='confirm' then local origin=X.history_clear_origin or 'settings';X.history_clear_origin=nil;set_mode(origin)
    else set_mode(idle() and 'home' or 'clean') end
end
function home() X.idle_menu_dismissed=false;set_mode('home') end
function close_ui()
    X.ui_stack={};notice=nil
    if mode=='home' and idle() then X.idle_menu_dismissed=true;set_mode('clean');return end
    if not idle() and X.audio_only and (prefs.music_mode=='yes' or X.music_session) and mode~='music' then set_mode('music');return end
    set_mode(idle() and 'home' or 'clean')
end

local function home_footer(x,y,w)
    local playing=not idle()
    local compact=w<770
    X.role_soft(x,y,w,{
        X.open_audio_cd and {'音楽CD','Audio CD',X.open_audio_cd,false,'nav'} or {'ファイル','Open media',function() open_media() end,false,playing and 'nav' or 'primary'},
        {'検索','Search',X.global_search_open,false,'mode'},
        {'メディア共有','Media Sharing',X.share_open,false,'nav'},
        {idle() and 'メニューを閉じる' or '再生に戻る',idle() and 'Dismiss menu' or compact and 'Resume' or 'Return to playback',close_ui,false,playing and 'primary' or 'nav'},
        {compact and '終了' or 'アプリケーションを終了',compact and 'Exit' or 'Exit to desktop',X.quit,false,'utility'}
    },36,nil,true)
end

-- Home is a view of history. Keep the full list for replay and search.
function X.home_history()
    if prefs.hide_completed_recent~='yes' then return history end
    local visible={}
    local threshold=tonumber(prefs.library_completed) or 95
    local progress=X.library and X.library.progress
    for _,item in ipairs(history) do
        local duration=tonumber(item.duration) or 0
        local finished=item.finished or duration>0 and (tonumber(item.pos) or 0)*100>=duration*threshold
        -- Older entries reset to zero at EOF. Use library progress only
        -- when no newer playback session explicitly cleared the flag.
        if not finished and item.finished==nil and progress and (tonumber(item.pos) or 0)==0 then
            local record=progress[X.key(item.path)]
            finished=record and record.completed
        end
        if not finished then visible[#visible+1]=item end
    end
    return visible
end

function X.recent_progress(x,y,width,progress)
    if width<=2 then return end
    rect(x,y,width,4,mix(C.deep,C.black,.5))
    rect(x,y+4,width,1,mix(C.chrome,C.deep,.55))
    if progress>0 then
        local fill=math.min(width,math.max(2,math.floor(width*progress+.5)))
        grad(x,y,fill,4,mix(C.jade,C.pearl,.32),C.jade)
    end
end

local recent_gap=5
local recent_title_size,recent_detail_size=12,9
function X.recent_layout(width,available,total)
    -- Give each card comfortable breathing room (4 cards in standard 16:9),
    -- and dynamically show more entries as the window grows taller.
    local text=X.text_height(recent_title_size,'KAIRO_MEDIA_EN')+X.text_height(recent_detail_size,NUM)
    local minimum=math.max(52,text+22)
    local capacity=math.max(0,math.floor((available+recent_gap)/minimum))
    local count=math.min(total,capacity)
    local scrolling=total>count and count>0 and prefs.scrollbars~='Hidden'
    local inset=scrolling and 14 or 8
    local pitch=capacity>0 and math.min(minimum+12,(available+recent_gap)/capacity) or minimum
    return count,width-2*inset,pitch,scrolling
end

local function draw_home_matrix()
    -- Stack when both tiles and a recent card fit. Squat windows keep the
    -- recent column alongside the tiles so its filters and footer remain usable.
    local portrait=X.portrait_layout and H>=574
    local w,h=X.menu_size(896,478,850)
    local x,y=frame(w,h,'メインメニュー','MAIN MENU')
    local left=portrait and w or math.floor(w*.615)
    local bx0=x+14;local by0=y+56
    local gap=8
    local tile_w=X.layout.span(left-28,3,gap)
    local tile_h=portrait and math.max(70,math.min(90,(h-344)/3)) or X.layout.span(h-152,3,gap)
    local tile_bottom=math.floor(by0+3*(tile_h+gap)-gap+.5)
    for i,k in ipairs(menu) do
        local column=(i-1)%3
        local row=math.floor((i-1)/3)
        local bx,bw=X.layout.track(bx0,tile_w+gap,gap,column)
        local by,bh=X.layout.track(by0,tile_h+gap,gap,row)
        local a=tween('tile'..i,focused('tile'..i,sel==i) and 1 or 0)
        local press=X.press_feedback('tile'..i)
        local sink=press>.35 and 1 or 0
        local fg,subfg=X.key_face(bx,by,bw,bh,a)
        local idx_col=fg=='000000' and mix(C.ink,'000000',.25) or mix(C.mute,C.jade,.45)
        local etch=fg~='000000' and C.black or nil
        txt(bx+10,by+sink+7,string.format('%02d',i),11,idx_col,7,EN,nil,false,true,nil,true)
        local j,e,f,g=names(k[2],k[3])
        if prefs.language=='Português' and bw<165 then
            local compact={bookmark='Marcadores',playlist='Playlists',browser='Arquivos',music='Música'}
            if compact[k[1]] then j=string.char(1)..compact[k[1]] end
        end
        local clip={bx+8,by+sink+4,bx+bw-8,by+sink+bh-4}
        local center=bx+bw/2
        local icon_y=portrait and (e and .30 or .38) or (e and .31 or .40)
        local label_y=portrait and (e and .66 or .74) or (e and .67 or .76)
        local primary=portrait and math.min(18,math.floor(bw/6),math.floor(bh*.22)) or 16
        local secondary=portrait and math.min(11,math.floor(bw/8),math.floor(bh*.15)) or 10
        icon(center,by+sink+bh*icon_y,k[1],fg,mix(C.chrome,C.lcd,a))
        if e then
            local split=by+sink+math.floor(bh*.76)
            local lower={clip[1],split,clip[3],clip[4]}
            clip[4]=split
            X.label(center,(lower[2]+lower[4])/2,e,secondary,subfg,5,g,lower,false,false,nil,true,nil,etch)
        end
        X.label(center,by+sink+bh*label_y,j,primary,fg,5,f,clip,false,false,nil,true,nil,etch)
        hit('tile'..i,bx,by,bw,bh,function() sel=i;k[5]() end,i)
    end
    local rx=portrait and x+14 or x+left+6
    local rw=portrait and w-28 or w-left-20
    local ry=portrait and tile_bottom+gap+4 or by0
    local rh=(portrait and y+h-82 or tile_bottom)-ry
    rect(rx-1,ry-1,rw+2,1,C.black,'58');rect(rx-1,ry+rh,rw+2,1,C.black,'58');rect(rx-1,ry,1,rh,C.black,'58');rect(rx+rw,ry,1,rh,C.black,'58')
    X.shadow(rx,ry,rw,rh,X.bevel_shadow_strength())
    rect(rx,ry,rw,rh,C.deep)
    grad(rx,ry,rw,36,mix(C.chrome,C.panel,.45),C.deep)
    X.panel_light(rx,ry,rw,16)
    X.row_edges(rx,ry,rw,36,.6)
    rect(rx,ry+36,rw,1,C.line)
    local recent_filter=X.recent_filter=='Online' and 'All' or X.recent_filter or 'All'
    local fy=ry+39;local fh=26
    local body_top=fy+fh+5
    local avail=ry+rh-44-body_top
    local source=X.home_history()
    local filtered=recent_filter~='All' and X.recent_entries(recent_filter,nil,nil,nil,source)
    local total=filtered and #filtered or #source
    local max_cards,card_w,card_step,scrolling=X.recent_layout(rw,avail,total)
    X.recent_offset=clamp(X.recent_offset or 0,0,math.max(0,total-max_cards))
    local entries=filtered or X.recent_entries('All',nil,X.recent_offset+1,X.recent_offset+max_cards,source)
    local dual=prefs.language=='EN / JP' or prefs.language=='JP / EN'
    local heading_y=ry+math.max(1,math.floor((36-X.pair_height(13,dual))/2))
    local reserve=total>0 and X.text_width(tostring(total),11,NUM)+20 or 8
    pair(rx+12,heading_y,'再生履歴','RECENT MEDIA',13,C.pearl,C.mute,7,{rx+10,ry,rx+rw-reserve,ry+35})
    if total>0 then txt(rx+rw-12,ry+12,tostring(total),11,C.jade,9,NUM,nil,false,true) end
    local ftabs={{'All','すべて','All'},{'Music','音楽','Music'},{'Videos','動画','Videos'}}
    local fgw=math.floor((rw-20)/3)
    local rail=mix(C.deep,C.panel,.35)
    bevel(rx+7,fy-1,fgw*3+6,fh+2,mix(rail,C.chrome,.20),rail,'framed')
    for fi,ft in ipairs(ftabs) do
        local fk,fjp,fen=ft[1],ft[2],ft[3]
        local fx=rx+8+(fi-1)*(fgw+2)
        local fact=recent_filter==fk;local fhot=hover_id=='recent-tab-'..fk
        local id='recent-tab-'..fk
        local hover=tween(id,fhot and 1 or 0)
        local sink=X.press_feedback(id)>.35 and 1 or 0
        local ffg=X.legible(rail)
        if fact or sink>0 then
            local top=mix(C.chrome,C.lcd,.44+.14*hover)
            local bottom=mix(C.panel,C.jade,.38+.12*hover)
            bevel(fx+1,fy+1+sink,fgw-2,fh-2-sink,top,bottom,sink>0 and 'inset' or 'raised')
            ffg=X.legible(mix(top,bottom,.5))
        elseif hover>.01 then
            X.hover_coat(fx,fy+1,fgw,fh-2,C.chrome,C.panel,hover*.52)
        end
        X.label(fx+fgw/2,fy+fh/2+sink,X.language_text(fjp,fen),11,ffg,5,EN,{fx+4,fy,fx+fgw-4,fy+fh},false,true)
        hit('recent-tab-'..fk,fx,fy,fgw,fh,function() X.recent_filter=fk;X.recent_offset=0;dirty=true end)
    end
    if total==0 then
        X.empty_pane(rx+6,body_top,rw-12,avail,'history',#history==0 and X.language_text('履歴がありません','No recent media')
            or X.language_text('一致する履歴がありません','No matching recent media'))
    end
    local card_x=rx+(rw-card_w)/2
    X.recent_panel={x=rx,y=ry,w=rw,h=rh,count=max_cards,total=total}
    for slot=1,max_cards do
        local i=X.recent_offset+slot
        local entry=entries[filtered and i or slot]
        local item=entry.item
        local by,ch=X.layout.track(body_top,card_step,recent_gap,slot-1)
        local edge=card_x+card_w
        local hot=hover_id=='recent'..i
        local a=tween('recent'..i,hot and 1 or 0)
        local title,art=entry.title,nil
        if entry.is_server then art=X.recent_server_art(item)
        elseif entry.is_web then title,art=X.online_display(item.path,title,true) end
        -- Keep the rim independent of the face gradient all the way around.
        local top,base=X.layout.surface(mix(mix(C.panel,C.chrome,.22),C.lcd,a*.52),mix(C.deep,mix(C.chrome,C.lcd,.66),a*.52))
        local rim=mix(top,C.pearl,.18*X.layout.finish().rim*X.bevel_shadow_strength())
        top=X.layout.raised_light(top,(tonumber(prefs.bevel_strength) or 50)/50)
        rect(card_x,by,card_w,ch,rim)
        rect(card_x+1,by+ch-1,card_w-2,1,mix(rim,base,.15))
        X.finished_gradient(card_x+1,by+1,card_w-2,ch-2,top,base)
        local fg,subfg=X.legible(mix(top,base,.42)),X.legible(mix(top,base,.72))
        local tx=card_x+8
        local lane=card_w>=260 and 58 or 44
        if prefs.thumbnails=='yes' and (not entry.is_web or art) then
            local is_music=entry.kind=='Music'
            local th=math.min(40,ch-10)
            local tw=is_music and th or math.min(lane,math.floor(th*16/9))
            if not is_music then th=math.floor(tw*9/16+.5) end
            local art_x=card_x+6+math.floor((lane-tw)/2)
            local ty=by+(ch-th)/2
            local titem=art or (is_music and {path=item.path,duration=item.duration,preview_shape='music-cover'} or item)
            grad(art_x-1,ty-1,tw+2,th+2,C.deep,C.line)
            rect(art_x,ty,tw,th,C.black)
            X.thumb(titem,art_x,ty,tw,th,is_music and 'music-cover' or nil)
            tx=card_x+14+lane
        elseif prefs.thumbnails=='yes' then
            icon(card_x+6+lane/2,by+ch/2,'online',subfg,C.deep,28)
            tx=card_x+14+lane
        end
        local pad=math.max(5,math.floor((ch-34)/2))
        local bar=by+ch-pad-3
        local top_pad=by+pad-1
        local split=top_pad+math.floor((bar-top_pad-3)*.54)
        X.label(tx,(top_pad+split)/2,title,recent_title_size,fg,4,'KAIRO_MEDIA_EN',{tx,top_pad,edge-8,split},false,true)
        local tag=entry.is_web and not entry.is_server and X.language_text('ウェブ','WEB') or (entry.kind=='Music' and X.language_text('音楽','AUDIO') or X.language_text('動画','VIDEO'))
        X.label(tx,(split+bar-3)/2,tag..'  ·  '..clock(item.pos)..' / '..clock(item.duration),recent_detail_size,subfg,4,NUM,{tx,split,edge-8,bar-3},false,true)
        local progress_w=edge-8-tx
        if progress_w>2 then
            rect(tx,bar,progress_w,3,mix(C.deep,C.black,.5))
            if entry.progress>0 then rect(tx,bar,clamp(math.floor(progress_w*entry.progress+.5),2,progress_w),3,C.jade) end
        end
        hit('recent'..i,card_x,by,card_w,ch,function() recent(item) end)
    end
    if scrolling then
        local track_h=math.floor(max_cards*card_step+.5)-recent_gap
        X.scrollbar('scroll-recent',rx,rx+rw-9,body_top,track_h,total,max_cards,X.recent_offset,function(v)
            X.recent_offset=clamp(v,0,math.max(0,total-max_cards))
        end)
    end
    button('library',rx+8,ry+rh-38,rw-16,31,'履歴一覧','View history',function() set_mode('history') end,false,nil,1)
    local info=sel
    if input_mode=='mouse' then info=tonumber((hover_id or ''):match('^tile(%d+)$')) or sel end
    local u=X.updater
    local show_upd=u and (u.state=='available' or u.state=='downloading' or u.state=='installing' or u.state=='updated')
    local info_right=show_upd and (x+w-200) or (x+left)
    txt(x+16,y+h-72,menu[info] and menu[info][4] or '',12,C.mute,7,EN,{x+14,y+h-78,info_right,y+h-50})
    if show_upd then
        local bw,bh=176,22;local bx,by=x+w-16-bw,y+h-75
        local uhot=hover_id=='home-update'
        local ucol=u.state=='updated' and C.jade or C.amber
        rect(bx,by,bw,bh,uhot and mix(C.deep,ucol,.26) or C.deep)
        rect(bx,by,bw,1,ucol);rect(bx,by+bh-1,bw,1,ucol);rect(bx,by,1,bh,ucol);rect(bx+bw-1,by,1,bh,ucol)
        local utxt=u.state=='available' and (X.ui_text('Update')..' '..tostring(u.latest or '')) or X.update_status_text()
        txt(bx+bw/2,by+bh/2,utxt,10,uhot and C.pearl or ucol,5,NUM,{bx+4,by,bx+bw-4,by+bh},true,true)
        hit('home-update',bx,by,bw,bh,function() set_mode('update-confirm');sel=3 end)
    end
    home_footer(x+10,y+h-44,w-20)
end

function draw_home()
    return draw_home_matrix()
end
