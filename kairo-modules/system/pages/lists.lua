local inline_search_row={}
X.inline_search_row=inline_search_row
local function library_search_down(inline)
    local q,g=X.query or '',X.library_geometry
    if mode~='library' or inline.text~=q or not g or g.filter_query~=q or not g.filter_ready
        or not X.cache or #X.cache==0 or X.library_index_loading() then return end
    X.settings_search_finish()
    inline.commit(inline.text)
    X.browser.focus='content';sel=1;offset=0
    return true
end
local function file_browser_search_down(inline)
    if inline.text~=(X.query or '') then return end
    for i,result in ipairs(X.file_browser_rows()) do
        if result.browser_path and result.browser_kind~='up' then
            X.settings_search_finish()
            inline.commit(inline.text)
            sel=i;offset=0
            return true
        end
    end
end
function X.inline_search_begin(is_global)
    if X.editing or X.dialog then return end
    if not is_global then X.inline_search_open=true end
    local init_val=is_global and (X.global_query or '') or (X.query or '')
    local ph=is_global and X.language_text('すべての項目を検索…','Search all sources…') or (mode=='library' and X.language_text('ライブラリを検索…','Search library…') or X.language_text('絞り込み検索…','Type to filter…'))
    local function update(text)
        if is_global then
            X.global_query=text
            X.global_results=X.global_search_build(text)
        else X.query=text end
        sel=1;offset=0;X.invalidate()
    end
    X.inline_begin(inline_search_row,init_val,function(text)
        if is_global then
            input_mode='keyboard';hover_id=nil
        elseif text=='' then X.inline_search_open=nil end
    end,160,update,ph,function()
        if not is_global then update('');X.inline_search_open=nil end
    end)
    if X.inline_setting then
        X.settings_search_anchor=nil
        if mode=='library' and not is_global then X.inline_setting.on_down=library_search_down
        elseif mode=='file-browser' and not is_global then X.inline_setting.on_down=file_browser_search_down end
    end
end
function X.draw_inline_search_bar(id,x,y,w,h,tag_text,placeholder,is_global,icon,draw_face)
    local val=is_global and (X.global_query or '') or (X.query or '')
    local active=X.inline_setting and X.inline_setting.row==inline_search_row
    local has_val=val~=''
    local hot=hover_id==(id..'-input')
    local keyboard_focused=input_mode=='keyboard' and X.collection_focus==(id..'-input')
    local border=keyboard_focused and mix(C.edge,C.jade,.65)
        or (active or has_val) and mix(C.edge,C.jade,.40) or (hot and mix(C.line,C.edge,.45) or C.line)
    if draw_face then draw_face(x,y,w,h,border)
    else
        rect(x-1,y-1,w+2,h+2,C.black,'44')
        grad(x,y,w,h,mix(C.deep,C.black,.28),mix(C.panel,C.deep,.74))
    end
    local icon_w=26
    X.action_glyph(icon or 'search',x+14,y+h/2,12,(active or has_val) and C.pearl or C.mute)
    local clear_w=has_val and 22 or 0
    local fx=x+icon_w
    local fw=math.max(24,w-icon_w-clear_w-(has_val and 4 or 0))
    if not X.inline_field(inline_search_row,fx,y+1,fw,h-2,true) then
        X.label(fx+4,y+h/2,has_val and val or placeholder,X.text_field_size(h-2),has_val and C.pearl or C.mute,4,EN,{fx+2,y,fx+fw-4,y+h},false,true)
    end
    if draw_face then
        if active then rect(x+1,y+h-1,w-2,1,C.jade) end
    else
        rect(x,y,w,1,border)
        rect(x,y+h-1,w,1,active and C.jade or border)
        rect(x,y,1,h,border)
        rect(x+w-1,y,1,h,border)
    end
    hit(id..'-input',x,y,w-clear_w-(has_val and 3 or 0),h,function(px)
        if X.inline_setting and X.inline_setting.row==inline_search_row then
            X.text_field_click(X.inline_setting.geometry,px)
        else
            X.inline_search_begin(is_global)
        end
    end)
    if clear_w>0 then
        local bx,by_c,bw,bh=x+w-clear_w-3,y+3,clear_w,h-6
        local clear_id=id..'-clear'
        if id=='file-filter' or draw_face then
            -- Keep this inline, like the Queue search clear. No resting key face.
            local keyboard_clear=input_mode=='keyboard' and X.collection_focus==clear_id
            local hot=tween(clear_id,focused(clear_id,false) and 1 or 0)
            local down=X.press_feedback(clear_id)>.35
            if hot>0 or down then
                local fill=down and mix(C.deep,C.chrome,.45) or mix(C.deep,C.chrome,hot*.34)
                rect(bx,by_c,bw,bh,fill)
            end
            txt(bx+bw/2,by_c+bh/2+(down and 1 or 0),'×',11,mix(C.mute,C.pearl,.65+hot*.35),5,EN,nil,false,true)
            if keyboard_clear and X.focus_ring then X.focus_ring(bx+1,by_c+1,bw-2,bh-2) end
        else
            local chot=hover_id==clear_id
            local cfg=X.key_face(bx,by_c,bw,bh,tween(clear_id,chot and .85 or .14))
            txt(bx+bw/2,by_c+bh/2,'×',11,cfg,5,EN,nil,false,true)
            if id=='fav-search' and input_mode=='keyboard' and X.collection_focus==clear_id and X.focus_ring then
                X.focus_ring(bx+1,by_c+1,bw-2,bh-2)
            end
        end
        hit(clear_id,bx,by_c,bw,bh,function()
            if is_global then
                if not active then X.inline_search_begin(true) end
                if X.settings_clear_text then X.settings_clear_text() end
                return
            end
            X.settings_search_finish()
            X.query='';X.inline_search_open=nil
            sel=1;offset=0;X.invalidate()
        end)
    end
end
-- Keep the search field stationary as asynchronous results arrive. With an
-- empty query the same list is a keyboard-accessible directory of its sources.
-- Resolve only visible rows. Keep typing/filtering independent of media IO.
function X.media_row_preview(entry,x,y,h,right)
    local file=entry.export_path
    if prefs.thumbnails~='yes' or not file or file=='' or right-x<160 then return x end
    local item=entry.thumb
    if not item then
        if file:match('^%a[%w+.-]*://') then
            if X.library.server_media and X.library.server_media[file] then
                item=X.media_server_library_thumb(file)
            elseif file:match('^https?://') then
                local _,art=X.online_display(file,entry.title,'cached')
                item=art
            end
        else
            local key=X.key(file)
            local rec=X.records_by_key and X.records_by_key[key]
            local progress=X.library.progress and X.library.progress[key]
            local music=X.media_kind(file,key)=='Music'
            item={path=file,duration=(rec and rec.duration) or (progress and progress.duration),
                preview_shape=music and 'music-cover' or nil,library_preview=not music}
            if not music then item.preview_time=entry.preview_time end
            entry.thumb=item
        end
    end
    if not item then return x end
    local square=item.preview_shape=='music-cover'
    local th=math.min(38,math.floor(h-6))
    local tw=square and th or math.floor(th*16/9)
    local ty=y+math.floor((h-th)/2)
    rect(x-1,ty-1,tw+2,th+2,C.line)
    rect(x,ty,tw,th,C.black)
    X.thumb(item,x,ty,tw,th)
    return x+tw+10
end

function X.draw_global_search()
    local rows=X.global_search_rows()
    local browse=not (X.global_query or ''):find('%S')
    local w,h=X.page_size()
    local x,y=frame(w,h,'全体検索','GLOBAL SEARCH',true)
    local left,width=x+12,w-24
    local back_w=math.min(88,math.floor(width*.18))
    local toggle_w=math.min(158,math.floor(width*.35))
    local tx=left+width-back_w-8-toggle_w
    local include=not X.search_skip_library
    X.label(tx+5,y+68,X.language_text('ライブラリ','Library'),13,C.pearl,4,EN,{tx,y+52,tx+toggle_w-72,y+84})
    X.setting_switch('global-library',tx,y+68,toggle_w,32,include,function(value)
        X.search_skip_library=value=='no';sel=1;offset=0
        X.global_results=X.global_search_build(X.global_query or '')
        dirty=true;X.wake()
    end,nil,'global-library')
    X.draw_inline_search_bar('global-search',left,y+52,width-back_w-toggle_w-16,32,'',include and X.language_text('すべての項目を検索…','Search all sources…') or X.language_text('設定とキー割り当てを検索…','Search settings and keybinds…'),true)
    button('global-back',left+width-back_w,y+52,back_w,32,'戻る','Back',back,false)
    local pending=X.search_request~=nil
    X.deck_heading(left,y+93,width,browse and '検索対象' or '検索結果',browse and 'Browse sources' or 'Results',not pending and #rows or nil)
    local top=y+119
    local available=h-131
    bevel(left,top,width,available,C.deep,mix(C.panel,C.deep,.5),'compact_inset')
    local scale=clamp(tonumber(prefs.text_scale) or 100,80,120)/100
    local count=X.layout.capacity(available-8,45*scale)
    local pitch=(available-8)/count
    if not pending then
        sel=clamp(sel,1,math.max(1,#rows))
        offset=clamp(offset,0,math.max(0,#rows-count))
        if input_mode=='keyboard' then X.scroll_selection(#rows,count) end
    end
    X.list_geometry={mode=mode,count=count,x=left,y=top,w=width,h=available}
    if #rows==0 then
        local status=pending and X.language_text('検索中…','Searching…') or X.language_text('一致する項目がありません','No matching results')
        X.empty_pane(left,top,width,available,'search',status)
    end
    local source_icons={'settings','library','favorites','history','playlist','bookmark'}
    local row_width=width-10-X.layout.scroll_gutter(#rows,count,8)
    for j=1,math.min(count,#rows-offset) do
        local idx=offset+j
        local entry=rows[idx]
        local id='row'..idx
        local rx,ry,rw,rh=left+5,top+4+(j-1)*pitch,row_width,pitch-3
        local active=hover_id==id or (not X.inline_setting and not X.collection_focus and input_mode=='keyboard' and idx==sel)
        local a=tween(id,active and 1 or 0)
        local bg=mix(C.deep,C.chrome,.09+.48*a)
        if j>1 then X.divider(rx+8,ry-2,rw-16) end
        if a>.01 then X.hover_coat(rx,ry,rw,rh,C.chrome,C.panel,a*.68) end
        local fg=X.legible(bg)
        local muted=mix(fg,bg,.30)
        local tx,mid=rx+12,ry+rh/2
        local new_source=browse or j==1 or rows[idx-1].value~=entry.value
        local badge=browse and '›' or new_source and X.ui_text(entry.value) or ''
        local right=rx+rw-(browse and 36 or math.min(rw*.28,108))
        if not browse and not pending then tx=X.media_row_preview(entry,tx,ry,rh,right) end
        if tx==rx+12 then
            local glyph=browse and source_icons[idx] or entry.value=='Setting' and 'settings'
                or entry.value=='Bookmark' and 'bookmark' or entry.value=='Queue' and 'playlist' or 'search'
            if new_source then X.ui_icon(glyph,rx+25,mid,math.min(24,rh-6),false,fg) end
            tx=rx+50
        end
        local detail=not browse and entry.sub and entry.sub~=''
        local inline=detail and right-tx>485 and entry.value=='Setting'
        local split=inline and tx+(right-tx)*.68 or right
        X.label(tx,mid+(detail and not inline and -8 or 0),tostring(entry.title or ''),15,fg,4,'KAIRO_MEDIA_EN',{tx,ry,split-5,ry+rh},false,true)
        if detail then
            local dx=inline and split+5 or tx
            X.label(dx,mid+(inline and 0 or 9),entry.sub,inline and 13 or 11,muted,4,'KAIRO_MEDIA_EN',{dx,ry,right-4,ry+rh},false,true)
        end
        X.label(rx+rw-12,mid,badge,12,muted,6,EN,{right,ry,rx+rw-6,ry+rh},false,true)
        hit(id,rx,ry,rw,rh,function() X.settings_search_finish();sel=idx;entry.fn() end,idx)
        hits[#hits].export_path=entry.export_path
        if X.context_attach and entry.export_path and entry.export_path~='' then
            X.context_attach(hits[#hits],function() return X.context_search(entry,idx) end)
        end
    end
    X.scrollbar('global-results-scroll',left,left+width-8,top+4,available-8,#rows,count,offset,function(v)
        offset=v;sel=clamp(sel,v+1,math.min(#rows,v+count))
    end)
end

function X.history_remove(item)
    if not item then return end
    for idx=#history,1,-1 do
        if history[idx]==item or (item.path and history[idx].path==item.path) then
            table.remove(history,idx)
            if current==item then current=nil end
            if save_history() and item.path and item.path:match('^https?://') then X.online_cleanup() end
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
    toast(X.language_text('再生一覧から削除しました','Removed from queue'))
    dirty=true
end
-- Playlist indexes change after move/remove. Bind to the native mpv identity
-- instead of a painted index or path (duplicate tracks are valid).
function X.context_video_queue(row)
    local id,path=row and row.playlist_id,row and row.export_path
    if id==nil or X.context_room_busy() then return {} end
    local function state()
        if mode~='playlist' or X.playlist_remove_mode or X.context_room_busy() then return end
        local list=mp.get_property_native('playlist') or {}
        for i,entry in ipairs(list) do
            if entry.id==id and entry.filename==path then return i,#list,entry.current==true or entry.playing==true end
        end
    end
    local function command(key)
        local i,total,current=state()
        if key=='play' then return i~=nil end
        if key=='remove' then return i~=nil and not current end
        return i~=nil and (X.query or '')=='' and (key=='up' and i>1 or key=='down' and i<total)
    end
    local function action(title,key)
        return {title=title,enabled=function() return command(key) end,fn=function()
            if not command(key) then return end
            local i=state()
            if key=='play' then
                if X.start_selection(mp.commandv('playlist-play-index',tostring(i-1))) then close_ui() end
            elseif key=='remove' then X.playlist_remove(i-1)
            else mp.commandv('playlist-move',tostring(i-1),tostring(key=='up' and i-2 or i+1)) end
            X.playlist_view=nil;dirty=true
        end}
    end
    if not state() then return {} end
    local out={action('Play','play'),action('Move up','up'),action('Move down','down'),action('Remove from queue','remove')}
    X.context_track_actions(out,path,function() return state()~=nil end)
    if X.web_drag_actions then
        for _,entry in ipairs(X.web_drag_actions(path,function() return state()~=nil end)) do
            out[#out+1]=entry
        end
    end
    return out
end
function X.playlist_clear()
    X.playlist_remove_mode=nil
    local count=mp.get_property_number('playlist-count',0) or 0
    if count==0 then toast(X.language_text('再生一覧は空です','Queue is already empty'));return end
    mp.commandv('stop')
    sel=1;offset=0
    toast(X.language_text('再生一覧を消去しました','Queue cleared'))
    dirty=true
end
local activity,query={},''
local function event_text(event)
    local reason,code=event:match('^(.-)( %(HTTP %d%d%d%))$')
    return X.ui_text(reason or event)..(code or '')
end
local activity_filter
local function filtered_activity()
    if query=='' then return activity end
    local key=query:lower()
    local language=prefs and prefs.language
    if activity_filter and activity_filter.key==key and activity_filter.language==language then
        return activity_filter.rows
    end
    local rows={}
    for _,entry in ipairs(activity) do
        local text=entry.time..' '..entry.area..' '..entry.event..' '..X.ui_text(entry.area)..' '..event_text(entry.event)..' '..entry.detail..' '..entry.level
        if text:lower():find(key,1,true) then rows[#rows+1]=entry end
    end
    activity_filter={key=key,language=language,rows=rows}
    return rows
end

local function diagnostics()
    local meters={}
    local function meter(label,value) meters[#meters+1]={label,value} end
    local rows=X.transfer_diagnostics and X.transfer_diagnostics() or {}
    local r=X.jam_room and X.jam_room()
    if r then
        local h=r.watch_health or {}
        local parts={X.ui_text(r.watch and 'Watch Together' or 'Jams'),X.ui_text(r.role)}
        if r.transport and r.transport.stem and mp.get_time()>=(r.route_check or 0) then
            r.route_check=mp.get_time()+1
            local f=io.open(r.transport.stem..'.route','rb')
            local route=f and f:read(12)
            if f then f:close() end
            r.selected_route=(route=='Direct' or route=='Relayed') and route or nil
        end
        if r.selected_route and (r.role=='guest' or r.guest_count==1) then parts[#parts+1]=X.ui_text(r.selected_route) end
        if not r.watch then
            local state=r.state or {}
            if r.role=='host' then meter('Guests',tostring(r.guest_count or 0)) end
            meter('Queue',tostring(#(state.queue or {})))
            meter('Playback',r.offline and 'Reconnecting' or state.status=='paused' and 'Paused'
                or state.status=='playing' and (r.role=='guest' and not r.listener_ready and 'Buffering' or 'Playing') or 'Waiting')
            meter('Interactive',(r.interactive or state.interactive) and 'ON' or 'OFF')
        end
        local feedback=r.watch_sync and r.watch_sync.feedback
        local q=r.watch_quality
        local plan=q and q.applied or r.state and r.state.quality
        local suggested=h.suggest or (q and q.index==1 and q.suggest and mp.get_time()<(q.suggest_until or 0) and q.suggest)
        if r.state_roundtrip then meter('Round trip',string.format('%.0f ms',r.state_roundtrip*1000)) end
        if h.speed and h.speed>0 then meter('Receiving',string.format('%.1f Mbit/s',h.speed*.000008))
        elseif feedback and feedback.delivery_kbps and (r.guest_count or 0)>0 then
            meter('Guest rate',string.format('%.1f Mbit/s',feedback.delivery_kbps/1000))
        end
        if h.buffer then meter('Buffer',string.format('%.1f s',h.buffer))
        elseif feedback and feedback.min_buffer_ms and (r.guest_count or 0)>0 then
            meter('Guest buffer',string.format('%.1f s',feedback.min_buffer_ms/1000))
        end
        if h.drift then meter('Sync',string.format('%+.0f ms',h.drift*1000)) end
        if suggested then meter('Suggested',suggested)
        elseif plan then meter('Quality',plan.profile) end
        -- Use the same readings in the compact view and copied report.
        for _,item in ipairs(meters) do
            parts[#parts+1]=X.ui_text(item[1])..' '..X.ui_text(item[2])
        end
        local detail={}
        if not r.watch and r.role=='guest' and X.jam_audio_diagnostics then
            detail[1]=X.jam_audio_diagnostics(r)
        end
        if r.watch then
            local waiting=r.state and r.state.status=='buffering'
            local stall=h.starved or feedback and feedback.starved and (r.guest_count or 0)>0
            local status=r.offline and 'Reconnecting' or stall and 'Buffer empty' or waiting and 'Building buffer'
                or r.state and r.state.status=='paused' and 'Paused' or h.ready and 'Playing' or nil
            if status then detail[#detail+1]=X.ui_text(status) end
            if plan and tonumber(plan.video_kbps) then
                detail[#detail+1]=X.ui_text(plan.profile)..' · '..plan.video_kbps..' '..X.ui_text('kbps ceiling')
            end
            local caption=r.host_caption and 'Rendered by host' or r.caption_status
            if caption then detail[#detail+1]=X.ui_text(caption) end
            if stall and plan then
                detail[#detail+1]=X.ui_text(plan.mode=='Auto' and 'Auto quality active' or 'Try Auto quality')
            elseif plan and plan.reason=='encoding' then detail[#detail+1]=X.ui_text('Encoder limited') end
        end
        if #parts>4 then table.insert(rows,1,table.concat(parts,'  ·  ',5)) end
        table.insert(rows,1,table.concat(parts,'  ·  ',1,math.min(#parts,4)))
        rows.room_lines=#parts>4 and 2 or 1
        if #detail>0 then table.insert(rows,rows.room_lines+1,table.concat(detail,'   ·   ')) end
    end
    return rows,meters,r
end

local function search_activity()
    X.text_input('Search activity',query,function(text)
        query=text:match('^%s*(.-)%s*$')
        sel=1;offset=0;dirty=true
    end)
end

-- Never copy a diagnostic line containing a path, URL, invite or credentials.
local function safe_event(event)
    local text=tostring(event)
    local lower=text:lower()
    if lower:find('token') or lower:find('password') or lower:find('authorization')
        or lower:find('cookie') or lower:find('api[_ -]?key') or lower:find('kairo%-jam:')
        or text:find('%x+:%x*:') then return '[private details omitted]' end
    if text:find('[/\\]') or text:find('K%u%d%-') or text:find('@') or text:find(' · ',1,true)
        or text:find('%d+%.%d+%.%d+%.%d+') or text:find('[%w_%-]+=') or text:find(string.rep('[%w_%-]',24))
        or text:lower():find('bearer ',1,true) or text:find('%.[%a]%w%w%w?%f[%W]') then
        return '[private details omitted]'
    end
    return text:gsub('[%c]',' ')
end
-- Details are short, local summaries. Never pass raw helper output or media identifiers.
function X.activity_log(area,event,detail,level)
    if type(event)~='string' or event=='' then return end
    detail=detail and safe_event(detail):sub(1,256) or ''
    level=level=='warn' and 'warn' or (level=='error' or event:lower():find('failed')) and 'error' or 'info'
    activity_filter=nil
    local time=os.date('%H:%M:%S')
    local last=activity[1]
    if last and last.area==area and last.original==event and last.detail==detail and last.level==level then
        last.count=last.count+1
        last.event=event..' (x'..last.count..')'
        last.time=time
        if mode=='activity-log' then dirty=true;X.wake('background') end
        return
    end
    table.insert(activity,1,{time=time,first=time,area=area,event=event,original=event,count=1,detail=detail,level=level})
    if #activity>240 then activity[#activity]=nil end
    if mode=='activity-log' then
        if offset>0 and (query=='' or filtered_activity()[1]==activity[1]) then offset=offset+1;sel=sel+1 end
        dirty=true;X.wake('background')
    end
end
X.activity_log('KAIRO','Session started')

local copy_result,copy_until
local function copy_activity()
    local lines={'KAIRO '..(X.build_version and X.build_version() or KAIRO_VERSION)}
    lines[#lines+1]=os.date('%Y-%m-%d %H:%M:%S')..' local time | '..(package.config:sub(1,1)=='\\' and 'Windows' or 'Unix')
    if mp.get_property then
        local ver=mp.get_property('mpv-version',''):match('%d+%.%d+%.?%d*')
        local volume=mp.get_property_number('volume')
        lines[#lines+1]=string.format('mpv %s | Main player volume %s | Mute %s | Main audio track %s',
            ver or 'unknown',volume and math.floor(volume)..'%' or 'unknown',
            mp.get_property_bool('mute',false) and 'on' or 'off',
            mp.get_property('aid')=='no' and 'off' or tostring(mp.get_property_number('aid') or 'unavailable'))
    end
    for _,line in ipairs(diagnostics()) do lines[#lines+1]=line end
    local r=X.jam_room and X.jam_room()
    if r and r.role=='guest' and not r.watch and X.jam_audio_diagnostics then
        local state=X.jam_audio_diagnostics(r)
        local hint
        if state:find('Muted') or state:find('Volume zero') then
            hint='Unmute KAIRO and raise playback volume on the guest PC.'
        elseif state:find('Audio track disabled') then
            hint='No guest audio track selected. Choose Reconnect audio in the Jam.'
        elseif state:find('Clock stalled') then
            hint='Guest decoder stopped advancing. Check buffering and try the next track if recovery fails.'
        elseif state:find('Clock advancing') then
            hint='If still silent, check the output device and the system volume mixer on the guest PC.'
        elseif state:find('Decoder paused') and r.state and r.state.status=='paused' then
            hint='The host paused playback.'
        elseif r.offline or state:find('Waiting for data') then
            hint='Check the route and round trip. Pause other transfers and try again.'
        end
        if hint then lines[#lines+1]='Audio check | '..hint end
    end
    lines[#lines+1]=(query=='' and 'Session' or 'Filtered events')..' | oldest first'
    local activity=filtered_activity()
    for i=#activity,1,-1 do
        local entry=activity[i]
        local stamp=entry.count>1 and entry.first..' - '..entry.time or entry.time
        lines[#lines+1]=stamp..'  ['..safe_event(entry.area)..']  '..entry.level:upper()..'  '..safe_event(entry.event)
        if entry.detail~='' then lines[#lines+1]='    '..entry.detail end
    end
    local value=table.concat(lines,'\n')
    local function done(ok)
        copy_result=ok and 'Activity log copied' or 'Clipboard unavailable'
        if mp.get_time then
            copy_until=mp.get_time()+3
            if mp.add_timeout then mp.add_timeout(3,function() if mode=='activity-log' then dirty=true;X.wake() end end) end
        end
        toast(X.ui_text(copy_result));dirty=true
    end
    X.clipboard_write(value,done)
end

local function watch_track_rows(view)
    local room=X.watch_media and X.watch_media()
    if not room then return end
    local target=({audio='watch-audio',subtitles='watch-subtitles',secondary='watch-secondary'})[view]
    if target then return X.jam_watch_rows(target) end
end

function X.list_length()
    if mode=='media-server-browser' then return #X.media_servers.items end
    local source=mode:match('^soulseek') and X.soulseek_items()
    if source then return #source end
    return #get_list()
end

function get_list(first,last)
    if mode=='online-subs' then return X.sub_rows() end
    if mode:match('^sharing') then return X.sharing_rows() end
    if mode=='activity-log' then return filtered_activity() end
    if mode=='watch-queue' then return X.watch_queue_rows() end
    local watch_tracks=watch_track_rows(mode)
    if watch_tracks then return watch_tracks end
    if mode=='jams' or mode=='watch-together' or mode=='jam-switch' then return X.jam_rows() end
    if mode:match('^soulseek') then return X.soulseek_rows(first,last) end
    if mode:match('^media%-server') then return X.media_server_rows(first,last) end
    if mode=='watch-audio' or mode=='watch-subtitles' or mode=='watch-secondary' then return X.jam_watch_rows(mode) end
    if mode=='watch-source-confirm' then
        local r=X.jam_room()
        if r and not r.watch then return X.jam_music_source_rows() end
        return X.watch_source_confirm_rows()
    end
    if mode=='saved-playlists' or mode=='playlist-picker' or mode=='saved-tracks' or mode=='saved-delete' or mode=='saved-options' then return X.saved_playlist_rows() end
    if mode=='music-queue-clear' then return X.music_queue_clear_rows() end
    local a={}; if mode=='language-priority' then return X.language_priority_rows() elseif mode=='language-priority-input' then return {} elseif mode=='file-browser' then return X.file_browser_rows() elseif mode=='browser-file-actions' then return X.browser_file_actions() elseif mode=='favorites' then return X.favorites_rows() elseif mode=='favorite-actions' then return X.favorite_actions() elseif mode=='favorite-remove' then return X.favorite_remove_rows() elseif mode=='online-media' then return X.online_rows() elseif mode=='online-format' then return X.online_formats() elseif mode=='online-clear' then return X.online_clear_rows() elseif mode=='global-search' then return X.global_search_rows() elseif mode=='guide' then return X.guide_rows() elseif mode=='guide-detail' then return X.guide_detail_rows() elseif mode=='category-reset' then return X.category_reset_rows() elseif mode=='setting-search' then return X.setting_search_rows() elseif mode=='setting-values' then return X.setting_value_rows() elseif mode=='library-actions' then return X.context_rows()
    elseif mode=='tag-editor' then return X.tag_editor_rows()
    elseif mode=='metadata-edit' then return X.organization_rows()
    elseif mode=='cleanup' then return X.cleanup_rows()
    elseif mode=='cache' then return X.cache_rows()
    elseif mode=='palette' then return X.palette_rows()
    elseif mode=='palette-presets' then return X.palette_manage_rows()
    elseif mode=='palette-delete' then return X.palette_delete_rows()
    elseif mode=='import-confirm' then return X.import_rows()
    elseif mode=='sync-confirm' then return X.github_sync_rows()
    elseif mode=='sync-resume' then return X.sync_resume_rows()
    elseif mode=='music-media-options' then
        local rows=X.music_option_rows or {}
        if X.sleep_status then for _,r in ipairs(rows) do if r.sleep_status then r.sub=X.sleep_status() end end end
        return rows
    elseif mode=='sleep-timer' then return X.sleep_rows()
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
    elseif mode=='subtitle-tools' or mode=='secondary-tools' then return X.subtitle_rows(mode=='secondary-tools',true)
    elseif mode=='subtitles' or mode=='secondary' then return X.subtitle_rows(mode=='secondary')
    elseif mode=='history' then
        local entries=X.recent_entries(X.recent_filter,X.query)
        for _,entry in ipairs(entries) do
            local item=entry.item
            a[#a+1]={title=entry.title,history_item=item,fn=function() recent(item) end}
        end
    elseif mode=='playlist' then
        local cache=X.playlist_view
        local index=gn('playlist-pos',-1)
        local count=gn('playlist-count',0)
        if cache and cache.index==index and cache.count==count and cache.rev==X.index_rev
            and cache.q==X.query and cache.language==prefs.language then return cache.rows end
        local title_now=''
        for i,v in ipairs(mp.get_property_native('playlist') or {}) do
            local title=X.queue_track_title(v)
            if v.current then title_now=title end
            if X.query=='' or X.match(title..' '..(v.filename or '')) then
                local n=i-1
                a[#a+1]={title=title,sub=v.playing and X.language_text('再生中','Now playing') or '',
                    value=string.format('%02d',i),playlist_index=n,playlist_id=v.id,export_path=v.filename,duration=v.duration,
                    fn=function() X.start_selection(mp.commandv('playlist-play-index',tostring(n)));close_ui() end}
            end
        end
        X.playlist_view={rows=a,index=index,count=count,rev=X.index_rev,q=X.query,language=prefs.language,title=title_now}
    elseif mode=='chapters' then for i,v in ipairs(mp.get_property_native('chapter-list') or {}) do local n=i-1; a[#a+1]={title=v.title or X.language_text('チャプター '..i,'Chapter '..i),sub='',value=clock(v.time),chapter_index=n,raw_title=true,fn=function() mp.set_property_number('chapter',n);if not X.return_to_playback_panel() then close_ui() end end} end
    elseif mode=='devices' then for _,v in ipairs(mp.get_property_native('audio-device-list') or {}) do local n=v.name; a[#a+1]={title=X.ui_text(v.description or n),sub=n,value=gp('audio-device')==n and 'SELECTED' or '',fn=function() if setopt('audio-device',n) then stored['audio-device']=n;save_prefs() end;dirty=true end} end end
    return a
end
allowed['audio-device']=true
if stored['audio-device'] then setopt('audio-device',stored['audio-device']) end
list_names={['sync-resume']={'キューを復元','RESTORE QUEUE'},['sync-confirm']={'GitHub 同期','GITHUB SYNC'},['saved-delete']={'削除','DELETE PLAYLIST'},['saved-playlists']={'プレイリスト','PLAYLISTS'},['playlist-picker']={'追加先','ADD TO PLAYLIST'},['saved-tracks']={'曲一覧','PLAYLIST TRACKS'},['saved-options']={'プレイリスト設定','PLAYLIST OPTIONS'},['category-reset']={'カテゴリ初期化','RESET CATEGORY'},['palette-color']={'色の編集','EDIT COLOR'},['setting-search']={'設定検索','SETTINGS SEARCH'},['setting-info']={'設定情報','SETTING INFORMATION'},['setting-values']={'値の選択','SELECT VALUE'},['library-actions']={'操作','MEDIA ACTIONS'},['metadata-edit']={'整理','EDIT ORGANIZATION'},cleanup={'索引整理','CLEAN INDEX'},cache={'キャッシュ','PREVIEW CACHE'},palette={'色の編集','CUSTOM PALETTE'},['import-confirm']={'設定読込','CONFIRM IMPORT'},['music-details']={'楽曲情報','MUSIC DETAILS'},profiles={'映像プロファイル','VIDEO PROFILES'},shaders={'シェーダー','SHADER MANAGER'},library={'ライブラリ','MEDIA LIBRARY'},series={'シリーズ','EPISODES'},folders={'フォルダ','LIBRARY FOLDERS'},history={'最近の再生','RECENT MEDIA'},playlist={'再生一覧','PLAYLIST'},chapters={'チャプター','CHAPTERS'},audio={'音声トラック','AUDIO TRACKS'},subtitles={'字幕トラック','SUBTITLE TRACKS'},secondary={'第二字幕','SECONDARY SUBTITLES'},devices={'出力機器','AUDIO DEVICES'}}
list_names['online-subs']={'字幕を検索','FIND SUBTITLES'}
list_names['subtitle-tools']={'字幕設定','SUBTITLE TOOLS'}
list_names['secondary-tools']={'第二字幕設定','SECONDARY SUBTITLE TOOLS'}
list_names['music-media-options']={'メディア操作','MEDIA OPTIONS'}
list_names['sleep-timer']={'スリープタイマー','SLEEP TIMER'}
list_names['music-visualizer']={'ビジュアライザー','VISUALIZER'}
list_names['music-queue-clear']={'再生一覧を消去','Clear queue?'}
list_names['bookmarks']={'ブックマーク','BOOKMARKS'};list_names['bookmark-actions']={'操作','BOOKMARK ACTIONS'};list_names['bookmark-delete']={'削除','DELETE BOOKMARK'};list_names['keybind-conflict']={'競合','KEYBIND CONFLICT'}
list_names['palette-presets']={'配色プリセット','COLOR PRESETS'};list_names['palette-delete']={'削除','DELETE PRESET'}
list_names['language-priority']={'字幕の言語優先順位','SUBTITLE LANGUAGE PRIORITY'};list_names['language-priority-input']={'言語コードを編集','EDIT LANGUAGE CODES'}
list_names['online-input']={'URL 入力','OPEN URL'}
list_names['media-info']={'メディア情報','MEDIA INFORMATION'}
list_names['activity-log']={'操作ログ','Activity log'}
for k,v in pairs({['file-browser']={'ファイルブラウザー','FILE BROWSER'},['browser-file-actions']={'ファイル操作','FILE ACTIONS'},favorites={'お気に入り','FAVORITES'},['favorite-actions']={'お気に入り操作','FAVORITE ACTIONS'},['favorite-remove']={'登録解除','REMOVE FAVORITE'},['online-media']={'オンラインメディア','ONLINE MEDIA'},['online-format']={'画質','STREAMING QUALITY'},['online-clear']={'履歴消去','CLEAR URL HISTORY'},['global-search']={'全体検索','GLOBAL SEARCH'},guide={'操作ガイド','GUIDE'},['guide-detail']={'操作ガイド','GUIDE'}}) do list_names[k]=v end

local function hovered_item_index()
    if input_mode~='mouse' or not hover_id then return nil end
    local n=hover_id:match('^row(%d+)$') or hover_id:match('^librow(%d+)$') or hover_id:match('^libcard(%d+)$') or hover_id:match('^flow(%d+)$') or hover_id:match('^cardact(%d+)$') or hover_id:match('^rowact(%d+)$')
    return n and tonumber(n) or nil
end

local function list_position(total,count)
    if total==0 then return '' end
    local first=clamp(offset+1,1,total)
    local last=clamp(offset+count,first,total)
    local h_idx=hovered_item_index()
    local active=(h_idx and h_idx>=1 and h_idx<=total and h_idx) or ((sel>=first and sel<=last) and sel) or first
    local fmt=total>=100 and '%d / %d' or '%02d / %02d'
    if total>count then
        return string.format(fmt..'  ·  %d–%d',active,total,first,last),active
    end
    return string.format(fmt,active,total),active
end

function X.draw_browser()
    local b=X.browser
    local data=b.view~='servers' and X.library_rows() or nil
    local w,h,side,rw=X.library_area()
    local x,y=frame(w,h,'ライブラリ','MEDIA LIBRARY')
    local rx=x+side+20
    local footer_y=y+h-44
    local side_bottom=footer_y+36
    local side_height=side_bottom-(y+52)
    rect(x+9,y+51,side+2,1,C.black,'58');rect(x+9,side_bottom,side+2,1,C.black,'58');rect(x+9,y+52,1,side_height,C.black,'58');rect(x+10+side,y+52,1,side_height,C.black,'58')
    X.shadow(x+10,y+52,side,side_height,X.bevel_shadow_strength())
    rect(x+10,y+52,side,side_height,C.deep)
    rect(x+10,y+52,side,1,C.edge)
    local nav_top=y+58
    local status_y=y+h-76
    local bilingual=prefs.language=='EN / JP' or prefs.language=='JP / EN'
    local scale=math.max(1,(tonumber(prefs.text_scale) or 100)/100)
    local nav_count=clamp(math.floor((status_y-nav_top)/((bilingual and 32 or 22)*scale)),1,#X.nav)
    local nav_pitch=math.min(44,(status_y-nav_top)/nav_count)
    local nav_height=math.floor(nav_pitch*nav_count)
    local previous=X.library_nav_geometry
    X.library_nav_geometry={x=x+10,y=nav_top,w=side,h=nav_height,count=nav_count}
    X.nav_offset=clamp(X.nav_offset,0,#X.nav-nav_count)
    if not previous or previous.count~=nav_count then X.reveal_library_nav(b.nav or 1) end
    for i=X.nav_offset+1,math.min(#X.nav,X.nav_offset+nav_count) do local v=X.nav[i]
        local index=i
        local by,nav_row_h=X.layout.track(nav_top,nav_pitch,2,i-X.nav_offset-1)
        local current_nav=(b.view==v[2] or (b.view=='remove' and v[2]=='manage') or (b.view=='root' and v[2]=='manage'))
        local hot=hover_id=='nav'..i or (b.focus=='nav' and b.nav==i)
        local a=tween('nav'..i,hot and 1 or 0)
        X.nav_face(x+14,by,side-10,nav_row_h,current_nav,a)
        local ink=(current_nav or hot) and C.pearl or mix(C.pearl,C.mute,.42)
        local bounds={x+21,by,x+side+1,by+nav_row_h}
        if bilingual then
            pair(x+24,by+2,X.translations[v[1]] or v[1],v[1],12,ink,C.mute,7,bounds)
        else
            X.label(x+24,by+nav_row_h/2,X.ui_text(v[1]),14,ink,4,EN,bounds,false,true)
        end
        hit('nav'..i,x+14,by,side-10,nav_row_h,function() X.nav_to(index) end)
    end
    X.scrollbar('scroll-library-nav',x,x+side+4,nav_top,nav_height,#X.nav,nav_count,X.nav_offset,function(value) X.nav_offset=value end,3)
    X.divider(x+16,status_y,side-12)
    local status_str=X.scan_busy and (X.scan_stage=='tags' and X.scan_tag_total and ('TAGS '..tostring(X.scan_tag_done or 0)..' / '..tostring(X.scan_tag_total)) or X.scan_discovered and ('INDEXING '..tostring(X.scan_discovered)..'...') or 'INDEXING...') or (X.ui_text(#X.catalog_files()..' items'))
    X.label(x+22,status_y+16,status_str,11,C.jade,4,NUM,{x+16,status_y,x+side+4,status_y+31})

    if b.view=='servers' then
        X.draw_media_servers({left=rx,width=rw,top=y+51,footer=footer_y})
        return
    end
    X.list_geometry=nil
    local view_name=b.view=='remove' and 'Manage library' or b.view
    for _,entry in ipairs(X.nav) do if entry[2]==b.view then view_name=entry[1] end end
    local location=b.folder and X.soulseek_cache_label and X.soulseek_cache_label(b.folder)
    local label=location or b.folder or b.group or view_name
    if b.season then label=label..' / '..X.ui_text('Season')..' '..b.season end
    if b.album then label=label..' / '..(data[1] and data[1].album or b.album:match('\n(.*)$') or b.album) end
    local show_lib_search=(b.view~='manage' and b.view~='remove' and b.view~='root')
    local split=X.library_split_header()
    local extra=split and 30 or 0
    local album_actions
    local controls=y+80+extra
    local sw=split and rw or (show_lib_search and math.min(270,math.max(150,math.floor(rw*.34))) or 0)
    local crumb_w=(show_lib_search and not split) and (rw-sw-8) or rw
    local nested=#b.stack>0
    local back_w=nested and 62 or 0
    local rail=crumb_w-back_w
    X.section_face(rx,y+51,crumb_w,26)
    local root=X.ui_text('Library')
    local inset=math.ceil(X.text_width(root,13,EN))+27
    local start=rx+11
    if rail>inset+90 then
        txt(start,y+64,root,13,C.mute,4,EN)
        local cx=rx+inset-4
        polygon(cx,X.layout.chevron_label_y(y+64,root..X.ui_text(label)),{-2,-4,-1,-4,3,0,-1,4,-2,4,2,0},C.mute)
        start=cx+10
    end
    X.label(start,y+64,(X.ui_text(label):gsub(' / ','  ›  ')),14,C.pearl,4,'KAIRO_MEDIA_EN',{start-1,y+51,rx+rail-8,y+77},false,true)
    if nested then
        local bx=rx+rail+5
        local a=tween('crumb',hover_id=='crumb' and 1 or 0)
        local ink=mix(C.jade,C.pearl,a)
        if a>.01 then X.hover_coat(rx+1,y+52,crumb_w-2,24,C.chrome,C.panel,a*.38) end
        polygon(bx+12,y+64,{-5,0,0,-5,5,0,4,1,1,-2,1,5,-1,5,-1,-2,-4,1},ink)
        X.label(bx+34,y+64,X.language_text('上へ','Up'),13,ink,5,EN,{bx+18,y+51,rx+crumb_w-2,y+77})
        hit('crumb',rx,y+51,crumb_w,26,X.browser_back)
    end
    if show_lib_search then
        X.draw_inline_search_bar('lib-search',rx+rw-sw,y+51+extra,sw,26,'',X.language_text('ライブラリを検索…','Search library…'),false)
    end

    if b.view=='manage' or b.view=='remove' or b.view=='root' then
        if b.group=='Library health' then
            local report=X.health_check or X.health_report
            local label='Check local files, tags and artwork'
            if X.health_check then
                local ratio=report.count/math.max(1,report.total)
                label=report.count..' / '..report.total
                local start=rx+math.min(150,rw*.45)
                rect(start,y+93,rx+rw-start,3,C.line)
                rect(start,y+93,math.floor((rx+rw-start)*ratio),3,C.jade)
            elseif report then
                label=report.count..' '..X.ui_text('checked')
                if #report.missing+#report.metadata+#report.duplicates+#report.art==0 then
                    label=label..'   ·   '..X.ui_text('No issues found')
                end
            end
            X.label(rx+2,y+94,X.ui_text(label),12,C.pearl,4,EN,{rx,y+77,rx+rw,y+106})
        elseif b.group=='Artwork' and not X.cover_batch and X.cover_result then
            txt(rx+2,y+84,X.ui_text(X.cover_result.message),11,C.mute,7,EN)
        end
    elseif X.mark_count>0 then
        local bw=math.min(100,rw*.24)
        local by=controls-1
        local bx=rx+rw-2*bw-5
        X.label(rx+5,by+11,X.mark_count..' '..X.ui_text('selected'),12,C.pearl,4,EN,{rx,by,bx-4,by+24})
        for i,key in ipairs({'Reload','Clear'}) do
            local sx=bx+(i-1)*(bw+5)
            local id='marks-'..key
            local ink,_,sink=X.button_face(id,sx,by,bw,23,false,nil,.18)
            if i==1 then X.icon_button_label('refresh',sx,by+sink,bw,23,X.ui_text(key),ink,false)
            else X.label(sx+bw/2,by+11+sink,X.ui_text(key),10,ink,5,EN,{sx+1,by,sx+bw-1,by+23}) end
            hit(id,sx,by,bw,23,i==1 and X.reload_marked or X.clear_marks)
        end
    else
        local sort_w=clamp(math.floor(rw*.22),80,126)
        local shuffle_w=(not b.album and prefs.library_sort=='Random') and 25 or 0
        local dens_w=clamp(math.floor(rw*.14),58,84)
        local sort_x=rx+rw-sort_w-(shuffle_w>0 and shuffle_w+4 or 0)
        local dens_x=rx+rw-dens_w-(b.album and 0 or sort_w+5+(shuffle_w>0 and shuffle_w+4 or 0))
        local function toolbar_face(id,bx,bw,active)
            local a=tween(id,(active or focused(id,false)) and 1 or 0)
            local sink=X.press_feedback(id)>.35 and 1 or 0
            local top=mix(C.panel,C.chrome,.56)
            local bottom=mix(C.panel,C.chrome,.26)
            top=mix(top,C.lcd,a*.56)
            bottom=mix(bottom,mix(C.chrome,C.lcd,.50),a*.56)
            local profile='compact'
            bevel(bx,controls+sink,bw,21-sink,top,bottom,(active or sink>0) and 'compact_inset' or profile)
            local ink=X.legible(mix(top,bottom,.5))
            return ink,controls+10+sink
        end
        local info_right=dens_x-12
        local has_playable=false
        if b.album or b.season or b.folder then
            for _,item in ipairs(data) do
                if item.path then has_playable=true;break end
            end
        end
        if has_playable then
            local function queue_collection(play)
                local paths={}
                for _,item in ipairs(data) do
                    if item.path then paths[#paths+1]=item.path end
                end
                X.collection_queue({art_key=b.album and 'album:'..b.album or nil,members=paths},play)
            end
            local function action(id,bx,by,bw,bh,label,play)
                local ink,sink=X.action_key_face(id,bx,by,bw,bh,false,false,'satin')
                local mid=by+math.floor(bh/2)+sink
                local font=bh>24 and 13 or 11
                local width=X.text_width(label,font,EN)
                local tx=bx+bw/2
                local size=math.min(16,bh-5)
                local gap=5
                if width+size+gap+6<=bw then
                    local ix=math.floor(tx-(width+gap)/2+.5)
                    if X.ui_icon(play and 'play' or 'queue',ix,mid,size,ink=='000000',ink) then
                        tx=tx+(size+gap)/2
                    end
                end
                X.label(tx,mid,label,font,ink,5,EN,{bx+2,by,bx+bw-2,by+bh})
                hit(id,bx,by,bw,bh,function() queue_collection(play) end)
            end
            local function actions(ax,ay,aw,ah)
                local pw=math.floor((aw-5)*(b.album and .59 or .5))
                local play=b.album and X.language_text('アルバムを再生','Play album') or X.language_text('全再生','Play all')
                local queue=b.album and X.language_text('キュー追加','Queue') or X.language_text('キュー追加','Queue all')
                action('lib-play-all',ax,ay,pw,ah,play,true)
                action('lib-queue-all',ax+pw+5,ay,aw-pw-5,ah,queue,false)
            end
            if b.album and h-182-extra>=150 and rw>=370 then
                album_actions=actions
            else
                local width=math.min(173,dens_x-rx-5)
                info_right=dens_x-width-17
                actions(dens_x-width-5,controls,width,21)
            end
        elseif b.view=='music' and not b.album then
            local albums_on=prefs.music_library_view~='Tracks'
            local pill_x=dens_x-120;local pill_y=controls
            info_right=pill_x-12
            for i,key in ipairs({'Albums','Tracks'}) do
                local id=i==1 and 'music-view-albums' or 'music-view-tracks'
                local bx=pill_x+(i-1)*60
                local on=albums_on==(i==1)
                local ink,mid=toolbar_face(id,bx,55,on)
                X.label(bx+27,mid,i==1 and X.language_text('アルバム','Albums') or X.language_text('曲一覧','Tracks'),11,ink,5,EN,{bx+1,pill_y,bx+54,pill_y+21})
                hit(id,bx,pill_y,55,21,function()
                    if prefs.music_library_view~=key then prefs.music_library_view=key;sel=1;offset=0;save_prefs();X.invalidate() end
                end)
            end
        end
        local filter_str=X.query~='' and X.ui_text('Search: '..X.query) or X.ui_text('Filter: '..X.library_active_filter())
        if info_right>rx+35 then txt(rx+2,controls+4,filter_str..(X.scan_busy and ('   ·   '..X.ui_text(X.scan_stage=='tags' and 'Reading music tags' or 'Discovering media files')) or ''),11,C.mute,7,EN,{rx,controls-1,info_right,controls+22}) end
        local picker=X.dropdown
        local function selector(id,bx,bw,label,row)
            local opened=picker and picker.row==row
            local ink,mid=toolbar_face(id,bx,bw,opened)
            local left=bx+7
            if bw>=74 and X.text_width(label,11,EN)<=bw-40 then
                for n=0,2 do
                    if id=='sort' then rect(left,mid-4+n*4,11-n*3,1,ink)
                    else
                        for col=0,2 do rect(left+col*4,mid-5+n*4,3,3,ink) end
                    end
                end
                left=left+17
            end
            X.label(left,mid,label,11,ink,4,EN,{left-1,controls,bx+bw-15,controls+21})
            X.choice_arrow(bx+bw-10,mid,ink,opened)
            if opened then picker.x,picker.y,picker.w=bx,controls,bw end
            hit(id,bx,controls,bw,21,function() X.dropdown_open(row,bx,controls,bw,21) end)
        end
        selector('density',dens_x,dens_w,X.library_density_label(),X.library_preview_setting)
        if picker and picker.row==X.library_preview_setting then
            if picker.sw~=X.osd_w or picker.sh~=X.osd_h then
                picker.sizes=picker.sizes or picker.items
                picker.items,picker.sel=X.library_density_options(picker.sizes)
                picker.offset=0
                picker.sw,picker.sh=X.osd_w,X.osd_h
                picker.width_sig=nil
            end
        end
        if not b.album then
            selector('sort',sort_x,sort_w,X.ui_text(prefs.library_sort),X.library_sort_setting)
            if shuffle_w>0 then
                local sx=rx+rw-shuffle_w
                local ink,mid=toolbar_face('sort-shuffle',sx,shuffle_w,false)
                if not (X.ui_icon and X.ui_icon('shuffle',sx+math.floor(shuffle_w/2),mid,14,ink=='000000',ink)) then
                    X.label(sx+shuffle_w/2,mid,'↻',12,ink,5,EN,{sx,controls,sx+shuffle_w,controls+21})
                end
                hit('sort-shuffle',sx,controls,shuffle_w,21,function() X.shuffle_library_order() end)
            end
        end
    end

    local loading=X.library_index_loading()
    if not loading then sel=clamp(sel,1,math.max(1,#data)) end
    X.priority_path=data[sel] and (data[sel].path or data[sel].source)
    local content_top=y+107+extra
    local content_h=h-182-extra
    local cards=X.card_view()
    local step,count=X.library_step(),X.library_capacity()
    local rh=content_h/math.max(1,count)
    if b.view=='manage' then rh=math.min(48,content_h/math.max(1,math.min(count,#data))) end
    if not loading then
        offset=math.floor(clamp(offset,0,math.max(0,math.ceil((#data-count)/step)*step))/step)*step
        if input_mode=='keyboard' then X.scroll_selection(#data,count,step) end
    end
    X.library_geometry={x=rx,y=content_top,w=rw+10,h=content_h,
        filter_query=X.query or '',filter_ready=not loading and data==X.cache and #data>0}
    if b.album then X.draw_album_tracks(data,rx,content_top,rw,content_h,count,album_actions)
    elseif cards then X.draw_cards(data,rx,y,rw,h,content_top)
    elseif X.coverflow_view() then
        offset,count=X.draw_coverflow(data,rx,y,rw,h,content_top)
    else
        for j=1,count do local i=offset+j;local v=data[i];if v then
            local first_hit=X.blend_targets and #hits+1
            local by=content_top+(j-1)*rh
            local compact_row=rh<40 and b.view~='manage' and b.view~='remove' and b.view~='root'
            local ch=rh-(compact_row and 2 or 4)
            local sel_here=input_mode=='keyboard' and b.focus=='content' and sel==i
            local hot=input_mode=='mouse' and (hover_id=='librow'..i or hover_id=='rowact'..i)
            local a=tween('librow'..i,(sel_here or hot) and 1 or 0)
            local managing=b.view=='manage' or b.view=='remove' or b.view=='root'
            if managing then
                X.shadow(rx,by,rw,ch,.45)
                bevel(rx,by,rw,ch,mix(C.panel,C.chrome,.16),C.deep,'compact')
            else
                rect(rx,by,rw,ch,i%2==0 and C.deep or mix(C.deep,C.panel,.46))
            end
            local mid=mix(C.panel,C.jade,a*.21)
            if managing and (sel_here or hot) then
                -- The second line sits on the darker end of the gradient.
                -- Keep both stops light enough for the same foreground.
                mid=mix(C.lcd,C.jade,.52)
                bevel(rx,by,rw,ch,C.lcd,mid,'compact')
            elseif a>.01 and not managing then
                X.hover_coat(rx,by,rw,ch,mix(C.chrome,C.jade,.16),mix(C.panel,C.jade,.22),a*.86,C.jade)
            elseif managing then mid=C.panel end
            local fg=X.legible(mid)
            local muted=fg=='000000' and mix(C.ink,'000000',.35) or C.mute
            if managing then muted=mix(muted,fg,.55) end
            local tx=rx+12
            if v.folder_path then
                icon(tx+13,by+ch/2,'browser',fg,C.panel,math.min(24,ch-5))
                tx=tx+35
            elseif prefs.library_layout~='Details' and v.thumb and prefs.thumbnails=='yes' then
                local is_sq=v.kind=='Music' or (v.art_key and (v.art_key:match('^album:') or v.art_key:match('^artist:'))) or (v.thumb.path and X.media_kind(v.thumb.path)=='Music')
                local th=math.min(40,ch-(compact_row and 6 or 8))
                local slot=math.floor(th*(rw>=540 and 1.5 or 1))
                local tw=is_sq and th or slot
                if not is_sq then th=math.floor(tw*9/16) end
                local start=tx
                tx=start+math.floor((slot-tw)/2)
                rect(tx-1,by+math.floor((ch-th)/2)-1,tw+2,th+2,C.line)
                rect(tx,by+math.floor((ch-th)/2),tw,th,C.black)
                X.thumb(v.thumb,tx,by+math.floor((ch-th)/2),tw,th,is_sq and 'library-square' or nil)
                tx=start+slot+10
            end
            if v.path and X.mark_count>0 then
                X.mark_badge(v,tx,by+ch/2-9);tx=tx+24
            end
            local right_pad=math.min(rw*.31,(v.path or v.members) and 154 or 132)
            if prefs.library_layout=='Details' and b.view~='manage' and not v.folder_path then
                txt(tx,by+math.floor(ch/2),v.title,13,fg,4,'KAIRO_MEDIA_EN',{tx,by,rx+rw*.52,by+ch},sel_here,true)
                txt(rx+rw*.54,by+math.floor(ch/2),v.kind or (v.count and 'Collection' or ''),10,muted,4,EN,{rx+rw*.53,by,rx+rw*.70,by+ch})
                txt(rx+rw*.71,by+math.floor(ch/2),tostring(v.year or ''),10,muted,4,NUM,{rx+rw*.70,by,rx+rw-right_pad,by+ch})
            elseif compact_row then
                -- At this density a second line would fall inside the next row.
                local right=rx+rw-right_pad
                local title_end=rw>=600 and right-(right-tx)*.28 or right
                X.label(tx,by+ch/2,v.title,13,fg,4,'KAIRO_MEDIA_EN',{tx,by,title_end-4,by+ch},sel_here,v.path or v.source)
                if title_end<right then
                    X.label(title_end+4,by+ch/2,v.sub,10,muted,4,EN,{title_end+4,by,right-4,by+ch},false,v.path or v.source)
                end
            else
                X.row_text(tx,by,v,fg,muted,rx+rw-right_pad,by+ch,v.path or v.source)
            end
            if b.group=='Artwork' and (v.title=='Cache album covers' or v.title=='Stop caching covers') then
                local job=X.cover_batch
                if job then
                    v.value=tostring(job.ready+job.failed)..'  '..X.ui_text('processed')
                elseif X.cover_result then
                    v.value=tostring(X.cover_result.count)
                end
            end
            local val_right=rx+rw-((v.path or v.members) and 34 or 10)
            local value=X.library_offline(v) and X.ui_text('Offline') or v.value
            local partial=v.progress and v.progress>0 and v.progress<1 and not v.watched
            txt(val_right,by+ch/2-(partial and 2 or 0),value or '',10,fg,6,NUM,{rx+rw-right_pad,by,val_right+2,by+ch})
            if partial then
                local bar_w=math.min(112,val_right-(rx+rw-right_pad))
                rect(val_right-bar_w,by+ch-4,bar_w,2,C.line)
                rect(val_right-bar_w,by+ch-4,bar_w*v.progress,2,C.jade)
            end
            if v.path or v.members then
                local bh=math.min(20,ch-2)
                local mx_btn,my_btn=rx+rw-26,by+(ch-bh)/2
                local act_hot=hover_id=='rowact'..i
                if sel_here or hot then
                    X.row_glyph('rowact'..i,'dots',mx_btn+10,my_btn+bh/2,fg,act_hot)
                    hit('rowact'..i,mx_btn-2,by,24,ch,function(px,py)
                        sel=i;b.focus='content';X.context_open(v,px or mx_btn,py or (my_btn+20))
                    end)
                end
            end
            hit('librow'..i,rx,by,rw,ch,function() sel=i;b.focus='content';v.fn() end,i);hits[#hits].library_row=v
            if first_hit then X.row_focus_bounds(first_hit,rx,by,rw,ch) end
        end end
    end
    if X.coverflow_view() then
        X.scrollbar('scroll-library',rx,rx+rw+4,content_top,content_h-4,#data,1,sel-1,function(value) sel=value+1 end)
    else
        X.scrollbar('scroll-library',rx,rx+rw+4,content_top,content_h-4,math.ceil(#data/step),count/step,offset/step,function(value)
            offset=value*step;sel=clamp(sel,offset+1,math.max(offset+1,math.min(#data,offset+count)))
        end)
    end
    local first_visit=not loading and not X.scan_busy and not X.scan_problem and #data==0 and #X.library.roots==0
        and #X.catalog_files()==0 and X.query=='' and show_lib_search and not b.album
    if first_visit then
        local cx=rx+rw/2
        local bw=math.min(168,math.floor((rw-24)/2))
        local by=content_top+math.floor(content_h/2)+math.min(54,math.floor(content_h*.23))
        local intro_h=math.min(148,by-content_top-8)
        X.empty_pane(rx,by-intro_h-8,rw,intro_h,'library',
            X.language_text('ライブラリを作成','Build your library'),
            X.language_text('フォルダを追加するか、メディアサーバーに接続します。','Add a folder or connect a media server.'))
        button('library-add-folder',cx-bw-4,by,bw,34,'フォルダ追加','Add folder',X.add_folder,false,nil,1,nil,.28)
        button('library-servers',cx+4,by,bw,34,'メディアサーバー','Media servers',X.media_servers_open,false,nil,nil,nil,nil,'server')
    elseif X.library_soulseek_query(data) then
        local width=math.min(224,rw-24)
        local center=rx+rw/2
        local top=content_top+math.min(44,content_h*.23)
        X.label(center,top,X.ui_text('No matches in this view'),16,C.pearl,5,EN,
            {rx+8,content_top,rx+rw-8,top+16},false,true)
        button('library-find-soulseek',center-width/2,top+27,width,36,'Soulseek で探す','Find on Soulseek',
            X.library_find_soulseek,b.focus=='content' and not X.settings_search_edit,nil,1,nil,.26)
    elseif #data==0 then
        local heading,detail='No media in this view',#X.library.roots==0 and 'Manage library → Add folder' or 'Try another view, clear search or rescan'
        if loading then
            heading=X.language_text('ライブラリを読み込み中…','Loading library…')
            detail=''
        elseif X.scan_stage=='files' then heading,detail='Discovering media files','Files are being discovered. Please wait.'
        elseif X.scan_stage=='tags' then heading,detail='No media matches the current view','Media will appear before music tag reading finishes.'
        elseif X.scan_problem then heading,detail=X.scan_problem,'Check the library roots and rescan.' end
        X.label(rx+rw/2,y+h*.44,heading,18,C.mute,5,EN,{rx+8,y+h*.44-16,rx+rw-8,y+h*.44+20})
        X.label(rx+rw/2,y+h*.44+28,detail,12,C.mute,5,EN,{rx+8,y+h*.44+20,rx+rw-8,y+h*.44+42})
    end
    local position,active=list_position(#data,count)
    local selected=data[active]
    local show_caption=selected and cards and not X.jam_music_media() and rw>380
    if show_caption then
        local pos_w=math.ceil(X.text_width(position,11,NUM,false))+15
        local value=X.ui_text((tostring(selected.value or ''):gsub('%s+>$','')))
        local caption=(selected.title or '')..(value~='' and '   ·   '..value or '')
        X.label(rx+2,y+h-61,caption,12,C.pearl,4,'KAIRO_MEDIA_EN',{rx,y+h-74,rx+rw-pos_w,y+h-48},false,true)
        txt(rx+rw-2,y+h-61,position,11,C.jade,6,NUM)
    else
        txt(rx+2,y+h-61,position,11,C.mute,4,EN,{rx,y+h-74,rx+rw,y+h-48})
    end
    X.sync_mark_key()
    local back_action={'戻る','Back',home,false,'nav'}
    local footer_w=X.portrait_layout and w-20 or rw
    local footer_x=X.portrait_layout and x+10 or rx
    local items
    local function choose_layout()
        local bx,bw=X.layout.cell(footer_x,footer_w,#items,6,3)
        local row=X.library_layout_setting
        X.dropdown_open(row,bx,footer_y,bw,36)
        local picker=X.dropdown
        if not picker then return end
        local choices={}
        for _,item in ipairs(picker.items) do
            local layout=item.value
            if layout~='Cover flow' or X.music_layout_available() then
                choices[#choices+1]=item
                item.selected=layout==X.library_layout()
                if item.selected then picker.sel=#choices end
                item.fn=function()
                    X.dropdown=nil
                    if sel<=offset or sel>offset+count then sel=offset+1 end
                    prefs.library_layout=layout
                    local stride=X.library_step()
                    offset=math.floor((sel-1)/stride)*stride
                    save_prefs();dirty=true;X.wake()
                end
            end
        end
        picker.items,picker.vis=choices,#choices
    end
    items={
        back_action,
        {'検索','Search',X.search,false,'mode',icon='search'},
        {'絞込','Filter',X.filter_cycle,false,'mode',icon='filter'},
        {'表示',X.library_layout(),choose_layout,false,'mode'},
        {'管理','Manage',function() X.nav_to(X.nav_index('manage')) end,false,'utility'},
        {'再読込','Reload page',function() X.reload_page(data,offset+1,count) end,false,'primary',icon='refresh'}
    }
    if b.view=='folders' and (not b.folder or data.folders_only) then
        items[4]={'フォルダ追加','Add folder',X.add_folder,false,'primary'}
    end
    if b.album then
        items[4]={'キュー追加','Add to queue',function()
            local row=data[sel];if row and row.path then X.queue_library_track(row.path) end
        end,false,'mode',icon='queue'}
    end
    if first_visit then
        items={back_action,{'管理','Manage',function() X.nav_to(X.nav_index('manage')) end,false,'utility'}}
    elseif b.view=='manage' then
        items={back_action}
    elseif b.view=='remove' or b.view=='root' then
        items={
            back_action,
            {'フォルダ追加','Add folder',X.add_folder,false,'mode'},
            {'索引更新','Rescan',X.rescan_all,false,'primary',icon='refresh'}
        }
    end
    local previous_screen=X.ui_stack[#X.ui_stack]
    local from_music=previous_screen and previous_screen.mode=='music'
    local guest=X.jam_music_media()
    if guest or from_music or (X.media_loaded and X.audio_only and X.music_session) then
        local music={'再生中','Now Playing',from_music and X.ui_back or X.music_open,false,'nav'}
        if guest then
            music[1],music[2]='ジャムに戻る','Back to Jam'
            local message=X.jam_activity(guest)
            X.label(rx+rw-3,y+h-62,message,11,C.jade,6,EN,{rx+rw*.29,y+h-74,rx+rw,y+h-48},false,true)
        end
        if show_lib_search and not first_visit then items[2]=music else items[#items+1]=music end
    end
    -- Footer buttons sit outside the scroll area. Keep them with the
    -- stationary frame instead of rasterizing them on every wheel event.
    local split=X.plane_split
    local scene=layers
    if split then layers={} end
    X.role_soft(footer_x,footer_y,#items==1 and math.min(160,footer_w) or footer_w,items,36)
    if split then
        local footer=table.concat(layers,'\n')
        layers=scene
        table.insert(layers,split+1,footer)
        X.plane_split=split+1
    end
    if X.library_popup then X.draw_library_popup() end
    X.draw_choice_dropdown(x,y,w,h)
end

-- Local and shared timing controls use the same readout and three actions.
-- The row callbacks own the actual timing units and host permissions.
local function timing_strip(data,first,delay,x,y,w)
    local readout=math.floor(w*.30)
    bevel(x,y,readout,62,C.deep,mix(C.panel,C.deep,.45),'compact_inset')
    X.label(x+readout/2,y+17,X.language_text('字幕の遅延','Subtitle delay'),12,C.mute,5,EN,{x+3,y,x+readout-3,y+29})
    X.label(x+readout/2,y+40,delay,21,C.pearl,5,NUM,{x+3,y+26,x+readout-3,y+60},false,true)
    local amounts={'−0.10 s','0.00 s','+0.10 s'}
    for k=0,2 do
        local i=first+k
        local v,id=data[i],'row'..i
        local bx,bw=X.layout.cell(x+readout+8,w-readout-8,3,5,k)
        local ink,dy
        if k==1 then ink,dy=X.micro_key_face(id,bx,y+6,bw,50,sel==i,'satin')
        else ink,dy=X.action_key_face(id,bx,y+6,bw,50,sel==i,false,'raised') end
        local caption=k==0 and X.language_text('早める','Earlier') or k==1 and X.language_text('リセット','Reset') or X.language_text('遅らせる','Later')
        X.label(bx+bw/2,y+21+dy,caption,13,ink,5,EN,{bx+3,y+6,bx+bw-3,y+30})
        X.label(bx+bw/2,y+41+dy,amounts[k+1],12,ink,5,NUM,{bx+2,y+30,bx+bw-2,y+56},false,true)
        hit(id,bx,y+6,bw,50,function() sel=i;v.fn() end,i)
    end
end

local function draw_subtitle_tools()
    local data=get_list()
    local n=list_names[mode]
    local w,h=X.layout.dialog(588,180+(#data-3)*50)
    local x,y=frame(w,h,n[1],n[2])
    local bx,bw=x+13,w-26
    sel=clamp(sel,1,#data)
    local key=mode=='secondary-tools' and 'secondary-sub-delay' or 'sub-delay'
    timing_strip(data,1,string.format('%+.2f s',gn(key,0)),bx,y+55,bw)
    for i=4,#data do
        local v,id=data[i],'row'..i
        local ry=y+125+(i-4)*50
        local a=tween(id,focused(id,sel==i) and 1 or 0)
        X.divider(bx+2,ry-1,bw-4)
        X.hover_coat(bx,ry+1,bw,47,C.chrome,C.panel,a*.52)
        local bg=mix(C.panel,C.chrome,a*.34)
        local fg=X.legible(bg)
        X.ui_icon(i==4 and 'sub' or i==5 and 'settings' or 'repeat',bx+19,ry+24,22,false,fg)
        X.label(bx+40,ry+16,X.ui_text(v.title),14,fg,4,EN,{bx+38,ry,bx+bw-32,ry+25},false,true)
        X.label(bx+40,ry+35,X.ui_text(v.sub),11,mix(fg,bg,.21),4,EN,{bx+38,ry+24,bx+bw-32,ry+49},false,true)
        txt(bx+bw-12,ry+24,v.value,17,fg,6,EN)
        hit(id,bx,ry,bw,49,function() sel=i;v.fn() end,i)
    end
    X.role_soft(bx,y+h-43,math.min(145,bw),{{'戻る','Back',back}},34)
end

local function room_choice(id,x,y,w,h,active,focus)
    if active then return X.selector_face(id,x,y,w,h,true,focused(id,focus),.15) end
    return X.micro_key_face(id,x,y,w,h,focus,'compact')
end

local function draw_room_subtitles(data)
    -- watch_controls appends visibility, three timing commands and two positions.
    local tracks=#data-6
    local w,h=X.layout.dialog(630,253+math.min(tracks,5)*44)
    local n=list_names[mode]
    local x,y=frame(w,h,n[1],n[2])
    local left,width=x+13,w-26
    local top,height=y+88,h-253
    local count=X.layout.capacity(height,43)
    local pitch=height/count
    sel=clamp(sel,1,#data)
    if input_mode=='keyboard' and sel<=tracks then X.scroll_selection(tracks,count) end
    offset=clamp(offset,0,math.max(0,tracks-count))
    local function scroll(v)
        offset=clamp(v,0,math.max(0,tracks-count))
        if sel<=tracks then sel=clamp(sel,offset+1,offset+count) end
    end
    X.list_geometry={mode=mode,x=left,y=top,w=width,h=height,count=count,scroll=function(d) scroll(offset+d) end}
    local vis=data[tracks+1]
    local vis_id='row'..(tracks+1)
    X.hover_coat(left,y+51,width,30,C.chrome,C.panel,focused(vis_id,sel==tracks+1) and .4 or 0)
    X.label(left+5,y+66,X.ui_text(vis.title),14,C.pearl,4,EN,{left,y+46,left+width-80,y+83})
    X.setting_switch('room-visible',left+width-70,y+66,68,29,vis.sub=='On',function() sel=tracks+1;vis.fn() end,tracks+1,vis_id)
    bevel(left,top-3,width,height+5,C.panel,C.deep,'compact_inset')
    for j=1,math.min(count,tracks-offset) do
        local i=offset+j
        local row,id=data[i],'row'..i
        local by=top+(j-1)*pitch
        local active=row.value=='SELECTED'
        local a=tween(id,focused(id,sel==i) and 1 or 0)
        local bg=mix(active and mix(C.chrome,C.jade,.24) or i==1 and C.panel or C.deep,C.chrome,a*.4)
        local ink=X.legible(bg)
        local rw=width-8-X.layout.scroll_gutter(tracks,count,9)
        rect(left+4,by+1,rw,pitch-3,bg)
        txt(left+24,by+pitch/2,active and '●' or '○',16,ink,5,EN)
        X.row_text(left+42,by,row,ink,mix(ink,bg,.2),left+rw-8,by+pitch-2,row.raw_title)
        hit(id,left+4,by,rw,pitch-2,function() sel=i;row.fn() end,i)
    end
    X.scrollbar('scroll-list',left,left+width-8,top,height,tracks,count,offset,scroll)
    timing_strip(data,tracks+2,data[tracks+2].sub,left,y+h-154,width)
    for k=0,1 do
        local i=tracks+5+k
        local row,id=data[i],'row'..i
        local bx,bw=X.layout.cell(left,width,2,6,k)
        local by=y+h-85
        local fg,dy=room_choice(id,bx,by,bw,32,row.value=='SELECTED',sel==i)
        X.label(bx+bw/2,by+16+dy,X.ui_text(row.title),13,fg,5,EN,{bx+4,by,bx+bw-4,by+32})
        hit(id,bx,by,bw,32,function() sel=i;row.fn() end,i)
    end
    X.role_soft(left,y+h-43,140,{{'戻る','Back',back}},34)
end

local function draw_playlist_delete()
    local rows=get_list()
    local title,total,playlist=X.playlist_heading()
    local w,h=X.layout.dialog(460,192)
    local x,y=frame(w,h,'プレイリストを削除','DELETE PLAYLIST')
    local bx,bw=x+12,w-24
    X.list_geometry=nil
    offset=0
    sel=clamp(sel,1,math.max(1,#rows))
    if not rows[2] then
        button('row1',bx,y+h-49,bw,37,'戻る','Back',back,true,1)
        return
    end
    local tx=bx+88
    rect(bx,y+56,74,74,C.line)
    rect(bx+1,y+57,72,72,C.deep)
    X.draw_playlist_cover(playlist,bx+1,y+57,72)
    X.label(tx,y+73,title,21,C.pearl,4,'KAIRO_MEDIA',{tx,y+54,x+w-18,y+90},false,true)
    local count=tostring(total)..' '..X.language_text('曲',total==1 and 'track' or 'tracks')
    X.label(tx,y+98,count,13,C.jade,4,EN,{tx,y+87,x+w-18,y+109})
    X.label(tx,y+118,X.language_text('メディアファイルは削除されません','Media files will be kept'),
        13,C.pearl,4,EN,{tx,y+108,x+w-18,y+133})
    for i,row in ipairs(rows) do
        local left,width=X.layout.cell(bx,bw,2,8,i-1)
        button('row'..i,left,y+h-49,width,37,i==1 and 'キャンセル' or '削除',row.title,
            function() sel=i;row.fn() end,sel==i,i,nil,nil,nil,i==2 and 'trash' or nil)
    end
end

local function draw_playlist_options()
    local data=get_list()
    local title,total=X.playlist_heading()
    local w,h=X.layout.dialog(470,222)
    local x,y=frame(w,h,'プレイリスト設定','PLAYLIST OPTIONS')
    local bx,bw=x+12,w-24
    X.deck_heading(bx,y+52,bw,title,title,tostring(total)..' '..X.language_text('曲',total==1 and 'track' or 'tracks'))
    local gap=6
    local kw=X.layout.span(bw,2,gap)
    local pitch=math.min(45,(h-123)/2)
    local kh=pitch-gap
    sel=clamp(sel,1,math.max(1,#data))
    X.list_geometry=nil
    for i,row in ipairs(data) do
        local kx=bx+((i-1)%2)*(kw+gap)
        local ky=y+82+math.floor((i-1)/2)*pitch
        local id='row'..i
        local active=tween(id,focused(id,sel==i) and 1 or 0)
        local fg=X.key_face(kx,ky,kw,kh,active*.84)
        X.label(kx+kw/2,ky+kh/2,X.ui_text(row.title),12,fg,5,EN,{kx+4,ky,kx+kw-4,ky+kh},false,true)
        hit(id,kx,ky,kw,kh,function() sel=i;row.fn() end,i)
    end
    X.role_soft(bx,y+h-38,math.min(135,bw),{{'戻る','Back',back,false,'nav'}},29)
end

local function draw_sync_resume()
    local w,h=X.layout.dialog(600,157)
    local x,y=frame(w,h,'キューを復元','RESTORE QUEUE')
    pair(x+16,y+60,'同期前の再生キューを復元できます。','Your queue from before Sync is available.',12,C.pearl,C.mute,7,{x+14,y+53,x+w-14,y+h-53})
    local actions={}
    for i,entry in ipairs(X.sync_resume_rows()) do
        actions[i]={entry.j,entry.title,function() sel=i;entry.fn() end,sel==i,i==2 and 'primary' or nil}
    end
    X.role_soft(x+10,y+h-51,w-20,actions,42,nil,true)
end

local function draw_activity()
    local w,h=X.page_size()
    local x,y=frame(w,h,'操作ログ','Activity log')
    local left,top,width,height=x+13,y+75,w-26,h-125
    local total=#activity
    local activity=filtered_activity()
    local stats,meters,room=diagnostics()
    local start=1
    if room and #meters>0 and width>=#meters*87 and height>=172 then
        local header=room.watch and 'Watch Together' or 'Jams'
        local route=(room.role=='guest' or room.guest_count==1) and room.selected_route
        X.section_face(left,top,width,27)
        X.label(left+12,top+13,X.ui_text(header)..'   ·   '..X.ui_text(room.role or ''),14,C.pearl,4,EN,{left,top,left+width*.68,top+27},false,true)
        if route then X.label(left+width-12,top+13,X.ui_text(route),13,C.jade,6,EN,{left+width*.68,top,left+width,top+27}) end
        rect(left,top+27,width,50,C.deep)
        local span=width/#meters
        for i,item in ipairs(meters) do
            local edge=math.floor(left+(i-1)*span)
            local clip={edge+3,top+27,edge+span-3,top+77}
            if i>1 then rect(edge,top+32,1,39,C.line) end
            X.label(edge+span/2,top+40,X.ui_text(item[1]),12,C.mute,5,EN,clip)
            X.label(edge+span/2,top+61,X.ui_text(item[2]),16,C.pearl,5,EN,clip,false,true)
        end
        top=top+82;height=height-82
        start=stats.room_lines+1
    end
    for i=start,math.min(#stats,start+2,start+math.floor((height-45)/24)-1) do
        rect(left,top,width,23,C.deep)
        X.label(left+10,top+11,stats[i],13,C.pearl,4,EN,{left,top,left+width-6,top+23},false,true)
        top=top+24;height=height-24
    end
    local pitch=height>=190 and 40 or 36
    local count=X.layout.capacity(height-8,pitch)
    local max_offset=math.max(0,#activity-count)
    sel=clamp(sel,1,math.max(1,#activity))
    offset=clamp(offset,0,max_offset)
    if input_mode=='keyboard' and #activity>0 then X.scroll_selection(#activity,count) end
    local caption=query=='' and X.ui_text('This session · newest first') or X.ui_text('Search')..'  ·  '..query
    local feedback=copy_until and mp.get_time()<copy_until and X.ui_text(copy_result)
    X.label(left+2,y+59,caption,12,C.mute,4,EN,{left,y+48,left+width*.64,y+71},false,true)
    X.label(left+width-2,y+59,feedback or tostring(#activity)..' / '..tostring(total),12,C.jade,6,EN,
        {left+width*.64,y+48,left+width,y+71},false,true)
    bevel(left,top,width,height,C.deep,C.line,1)
    if #activity==0 then
        X.label(left+12,top+20,'No matching events',13,C.mute,4,EN,{left,top,left+width,top+40},false,true)
    end
    local message_x=left+math.min(194,math.floor(width*.47))
    local content_w=width-X.layout.scroll_gutter(#activity,count,11)
    for i=1,math.min(count,#activity-offset) do
        local entry=activity[i+offset]
        local ry=top+4+(i-1)*pitch
        local current=input_mode=='keyboard' and not X.collection_focus and i+offset==sel
        if current then rect(left+4,ry,content_w-8,pitch,C.line) end
        if i>1 then X.divider(left+7,ry,content_w-14) end
        txt(left+11,ry+pitch/2,entry.time,12,C.mute,4,NUM,{left+6,ry,left+78,ry+pitch})
        X.label(left+82,ry+pitch/2,X.ui_text(entry.area),12,C.jade,4,EN,{left+80,ry,message_x-7,ry+pitch},false,true)
        local accent=(entry.level=='error' or entry.level=='warn') and C.amber
        if accent then rect(left+4,ry+3,3,pitch-6,accent) end
        local more=entry.detail~=''
        X.label(message_x,ry+pitch*(more and .29 or .5),event_text(entry.event),13,accent or C.pearl,4,EN,{message_x,ry,left+content_w-11,ry+pitch},false,true)
        if more then
            X.label(message_x,ry+pitch*.73,entry.detail,12,C.mute,4,EN,{message_x,ry,left+content_w-11,ry+pitch},false,true)
        end
    end
    X.list_geometry={mode=mode,count=count,x=left,y=top,w=width,h=height,scroll=function(direction)
        offset=clamp(offset+direction,0,max_offset);dirty=true
    end}
    X.scrollbar('activity-scroll',left,left+width-10,top+4,height-8,#activity,count,offset,function(value)
        offset=value;dirty=true
    end,6)
    local buttons={{'戻る','Back',back},{'検索','Search',search_activity},{'ログをコピー','Copy log',copy_activity}}
    if query~='' then
        buttons[4]={'絞り込み解除','Clear filter',function()
            query='';sel=1;offset=0;X.collection_focus=nil;dirty=true
        end}
    end
    if query=='' and room and room.transport and X.share_room then
        buttons[4]={'ルーム共有','Room sharing',function() X.share_room(room) end}
    end
    X.role_soft(left,y+h-42,width,buttons,34)
end

-- Sample palettes as they scroll into view. Theme edits can replace the source
-- tables, so invalidate the samples whenever KAIRO reapplies a palette.
local samples,revision={},nil
local function draw_palette_gallery(data,w,h)
    if revision~=X.palette_revision then samples,revision={},X.palette_revision end
    local x,y=frame(w,h,'配色プリセット','COLOR PRESETS')
    local scale=math.max(1,(tonumber(prefs.text_scale) or 100)/100)
    local left,top,width,height=x+12,y+53,w-28,h-121
    local cols=X.layout.columns(width,243*scale,3)
    local rows=X.layout.capacity(height,89*scale)
    local count,lines,scroll_to=X.layout.grid(#data,cols,rows)
    local pitch=height/rows
    X.list_geometry={mode=mode,count=count,columns=cols,step=cols,x=left,y=top,w=width,h=height,
        scroll=function(direction) scroll_to(offset/cols+direction) end}
    for i=offset+1,math.min(#data,offset+count) do
        local v=data[i]
        local j=i-offset-1
        local bx,bw=X.layout.cell(left,width,cols,6,j%cols)
        local by=top+math.floor(j/cols)*pitch
        local bh=pitch-6
        local id='row'..i
        local a=tween(id,focused(id,sel==i) and 1 or 0)
        local cy=by+bh/2
        local bg=mix(C.panel,C.chrome,.12+a*.32)
        if v.palette then
            local colors=samples[v.palette] or X.palette_colors(v.palette)
            samples[v.palette]=colors
            local base=mix(bg,C.deep,.28)
            if v.active then bg=mix(bg,C.jade,.32) end
            bevel(bx,by,bw,bh,bg,base,'satin')
            local sx,sy,sw=bx+10,by+9,bw-20
            local sh=math.floor((bh-18)*.53)
            rect(sx-1,sy-1,sw+2,sh+2,C.black)
            local stops={0,.17,.34,.50,.80,.91,1}
            for k,key in ipairs({'deep','panel','chrome','jade','lcd','pearl'}) do
                local l=math.floor(sw*stops[k])
                rect(sx+l,sy,math.floor(sw*stops[k+1])-l,sh,'!'..colors[key])
            end
            local mid=(sy+sh+by+bh)/2
            local ink=X.legible(base)
            X.label(sx+2,mid,X.ui_text(v.title),15,ink,4,EN,{sx,sy+sh,bx+bw-(v.active and 78 or 12),by+bh},false,true)
            if v.active then X.label(sx+sw,mid,'✓  '..X.language_text('使用中','Active'),12,ink,6,EN,{sx+sw-64,sy+sh,sx+sw,by+bh}) end
        else
            local ink=X.micro_key_face(id,bx,by,bw,bh,input_mode=='keyboard' and sel==i,'satin')
            local xx=bx+math.min(56,bw*.23)
            local clip={xx,by+2,bx+bw-10,by+bh-2}
            local symbol=i==1 and '+' or v.title=='Random' and '↻' or '◩'
            txt((bx+xx)/2,cy,symbol,26,ink,5,EN)
            X.label(xx,cy-9,X.ui_text(v.title),15,ink,4,EN,clip,false,true)
            X.label(xx,cy+11,X.ui_text(v.sub or ''),12,ink,4,EN,clip,false,true)
        end
        hit(id,bx,by,bw,bh,function() sel=i;v.fn() end,i)
    end
    X.scrollbar('scroll-list',x,x+w-9,top,height-6,lines,rows,offset/cols,scroll_to)
    txt(x+14,y+h-61,list_position(#data,count),10,C.mute,7,EN)
    X.label(x+w-20,y+h-26,X.ui_text('Active palette')..'   ·   '..X.ui_text(prefs.color_theme),12,C.jade,6,EN,
        {x+222,y+h-44,x+w-16,y+h-8},false,true)
    X.role_soft(x+10,y+h-44,205,{{'戻る','Back',back,false,'nav'}})
end

function draw_list()
    if mode=='tag-editor' then X.draw_tag_editor();return end
    if mode=='music-visualizer' then X.draw_visualizers();return end
    if mode=='sharing' then X.draw_sharing();return end
    if mode:match('^sharing%-') then X.draw_shared_files();return end
    if mode=='activity-log' then draw_activity();return end
    if mode=='music-queue-clear' then X.draw_music_queue_clear();return end
    if mode=='watch-source-confirm' then X.draw_shared_site_prompt();return end
    if mode=='jams' or mode=='watch-together' or mode=='jam-switch' then X.draw_jams();return end
    if mode:match('^soulseek') then X.draw_soulseek();return end
    if mode:match('^media%-server') then X.draw_media_servers();return end
    if mode=='global-search' then X.draw_global_search();return end
    if mode=='online-clear' then X.draw_online_clear();return end
    if mode=='saved-delete' then draw_playlist_delete();return end
    if mode=='saved-options' then draw_playlist_options();return end
    if mode=='subtitle-tools' or mode=='secondary-tools' then draw_subtitle_tools();return end
    if mode=='file-browser' then X.draw_file_browser();return end
    if mode=='library' then X.draw_browser();return end
    if mode=='media-info' then X.draw_media_info();return end
    if mode=='music-details' then X.draw_music_details();return end
    if mode=='guide' then X.draw_guide_index();return end
    if mode=='guide-detail' then X.draw_guide_detail();return end
    if mode=='online-input' then X.draw_url_entry();return end
    if mode=='online-media' and X.draw_online_deck then X.draw_online_deck();return end
    if mode=='playlist' and X.draw_playlist_deck then X.draw_playlist_deck();return end
    if mode=='favorites' and X.draw_favorites_deck then X.draw_favorites_deck();return end
    if mode=='bookmarks' and X.draw_bookmarks_deck then X.draw_bookmarks_deck();return end
    if mode=='history' and X.draw_history_deck then X.draw_history_deck();return end
    if mode=='saved-playlists' and X.draw_saved_playlists_deck then X.draw_saved_playlists_deck();return end
    if mode=='saved-tracks' and X.draw_saved_tracks_deck then X.draw_saved_tracks_deck();return end
    if mode=='language-priority' then X.draw_language_priority();return end
    if mode=='language-priority-input' then X.draw_language_priority_input();return end
    if mode=='sync-confirm' then X.draw_sync_confirm();return end
    if mode=='sync-resume' then draw_sync_resume();return end
    local data=get_list()
    local shared_subs=mode=='watch-subtitles' or mode=='watch-secondary'
        or (mode=='subtitles' or mode=='secondary') and X.watch_media and X.watch_media()
    if shared_subs and #data>=7 and data[#data-5].title=='Subtitle visibility' then draw_room_subtitles(data);return end
    local saved=mode=='saved-playlists' or mode=='playlist-picker' or mode:match('^saved%-')
    local wide=(saved or mode=='history' or mode=='favorites' or mode=='bookmarks')
    local w,h=X.layout.dialog(saved and 900 or (wide and 860 or 780),wide and 486 or 458,680)
    if mode=='palette-presets' then
        w,h=X.menu_size(924,494,780)
        return draw_palette_gallery(data,w,h)
    end
    if mode=='saved-playlists' or mode=='saved-tracks' or mode=='playlist-picker' then
        w,h=X.page_size()
    elseif mode=='series' or mode=='folders' or mode=='online-subs' or mode=='palette' or mode=='setting-values' or mode=='shaders' then
        w,h=X.menu_size(780,458,680)
    end
    local search_view=mode=='setting-search'
    local sleep=mode=='sleep-timer'
    local item_actions=sleep or mode=='music-media-options' or mode=='library-actions' or mode=='browser-file-actions' or mode=='favorite-actions'
    local appearance=mode=='palette'
    local tracks=mode=='audio' or mode=='subtitles' or mode=='secondary'
    local watch_guest=tracks and X.watch_media and X.watch_media()
    local chapters=mode=='chapters'
    local active_chapter=chapters and gn('chapter',-1)
    local room_tracks=mode=='watch-audio' or mode=='watch-subtitles' or mode=='watch-secondary'
    local choices=room_tracks or mode=='devices'
    local results=mode=='online-subs' or mode=='watch-queue'
    local picker=chapters or tracks or choices
    if chapters then
        w=math.min(w,630)
        h=math.min(h,151+math.max(2,math.min(#data,6))*45)
    elseif tracks then
        w=math.min(w,mode=='audio' and 590 or 720)
        h=math.min(h,167+math.max(1,math.min(#data,6))*52)
    end
    local count=mode=='setting-search' and X.list_capacity() or 6
    if search_view then h=math.min(h,156+math.max(1,math.min(#data,count))*34) end
    if choices or results then
        local pitch=56*math.max(1,(tonumber(prefs.text_scale) or 100)/100)
        local reserved=162
        local target=results and 718 or 648
        w,h=X.menu_size(target,458,680)
        count=X.layout.capacity(h-reserved,pitch)
        if not X.full_app_presentation() then
            count=math.min(count,math.max(2,#data))
            h=math.min(h,reserved+count*pitch)
        end
    end
    if sleep or mode=='music-media-options' then w=math.min(w,480) end
    if item_actions then h=math.min(h,155+math.max(1,math.min(#data,count))*46) end
    if (mode=='saved-playlists' or mode=='saved-tracks') and #data==3 then h=math.min(h,243) end
    if X.full_app_presentation() and not (item_actions or picker
        or mode=='favorite-remove' or mode=='bookmark-delete' or mode=='import-confirm' or mode=='category-reset') then
        w,h=W,H
    end
    local adding=mode=='playlist-picker'
    if adding then
        w=math.min(w,640)
        h=math.min(h,187+math.max(2,#data-1)*58)
    end
    local nested=appearance or mode=='setting-values'
    local dynamic_list=nested or mode=='series' or mode=='folders'
    if dynamic_list then
        count=X.layout.capacity(h-121,54*math.max(1,(tonumber(prefs.text_scale) or 100)/100))
    end
    if mode=='shaders' then
        count=clamp(math.floor((h-121)/(44*math.max(1,(tonumber(prefs.text_scale) or 100)/100))),4,14)
    end
    local n=list_names[mode]; local x,y=frame(w,h,n[1],n[2])
    local list_can_search=(mode=='history' or mode=='playlist' or mode=='favorites' or mode=='series')
    local list_search_show=list_can_search and (X.inline_search_open or (X.query or '')~='' or (X.inline_setting and X.inline_setting.row==inline_search_row))
    local top=(mode=='setting-search' or list_search_show) and 88 or 53
    local toolbar=saved and (mode=='saved-playlists' or mode=='saved-tracks' or mode=='playlist-picker')
    local actions=toolbar and (mode=='playlist-picker' and 1 or 3) or 0
    if choices or results then
        top=94
        local heading=mode=='devices' and X.language_text('出力デバイス','Output device')
            or mode=='online-subs' and X.language_text('検索結果','Results')
            or mode=='watch-queue' and X.language_text('再生一覧','Queue')
            or X.language_text('音声トラック','Audio track')
        X.deck_heading(x+12,y+53,w-24,heading,heading,#data)
        bevel(x+12,y+84,w-24,h-142,C.panel,C.deep,'compact_inset')
    elseif picker then
        top=83
        bevel(x+12,y+52,w-24,h-117,C.panel,C.deep,'compact_inset')
        local heading=chapters and X.language_text('チャプター','Chapter') or X.language_text('トラック','Tracks')
        if watch_guest then heading=X.ui_text('Host controls playback') end
        txt(x+27,y+67,heading,12,C.pearl,4,EN)
        local status=chapters and X.language_text('開始時刻','Start time') or X.language_text('状態','Status')
        txt(x+w-30,y+67,status,12,C.mute,6,EN)
        X.divider(x+21,y+80,w-42)
    end
    if sleep then
        top=81
        X.deck_heading(x+12,y+53,w-24,'再生を一時停止','Pause playback',X.sleep_status())
    elseif item_actions then
        local target=mode=='library-actions' and X.context or nil
        local name=mode=='music-media-options' and X.music_option_title or target and (target.title or target.path) or (mode=='browser-file-actions' and X.browser_file or X.favorite_selected)
        top=81
        X.deck_heading(x+12,y+53,w-24,'対象','SELECTED MEDIA')
        if name then
            txt(x+w-25,y+65,mode=='music-media-options' and name or X.basename(name),11,C.pearl,6,'KAIRO_MEDIA_EN',{x+w*.3,y+53,x+w-20,y+78},false,true)
        end
    end
    if saved then
        local title,total=X.playlist_heading()
        local bx,bw=x+12,w-24
        top=toolbar and 119 or 81
        local deck_height=h-top-(adding and 36 or 42)
        bevel(bx,y+top-24,bw,deck_height,mix(C.panel,C.deep,.28),C.deep,adding and 'inset' or 1)
        X.deck_heading(bx,y+top-24,bw,title,title,tostring(total))
    end
    local rh=(h-68-top)/((chapters or tracks or search_view or item_actions) and math.max(1,math.min(#data,count)) or count)
    if mode=='setting-search' then
        X.settings_search_field(x+12,y+52,w-24,28,true)
    elseif list_search_show then
        X.draw_inline_search_bar('list-search',x+12,y+52,w-24,28,X.language_text('検索','SEARCH'),X.language_text('絞り込み検索…','Type to filter…'),false)
    end
    sel=clamp(sel,1,math.max(1,#data))
    if toolbar then
        count=X.layout.capacity(h-68-top,58,1)
        offset=clamp(offset,actions,math.max(actions,#data-count))
        if input_mode=='keyboard' and sel>actions then
            if sel<offset+1 then offset=sel-1 elseif sel>offset+count then offset=sel-count end
        end
        offset=clamp(offset,actions,math.max(actions,#data-count))
        rh=math.min(58,(h-68-top)/count)
    else
        offset=clamp(offset,0,math.max(0,#data-count))
        if input_mode=='keyboard' then X.scroll_selection(#data,count) end
    end
    X.list_geometry={x=x+10,y=y+top,w=w-20,h=h-68-top,mode=mode,count=(mode=='shaders' or dynamic_list or toolbar or choices or results) and count or nil}
    if toolbar then
        local bx,by,bw=x+12,y+52,w-24
        local button_w=(bw-16-(actions-1)*6)/actions
        if adding then
            button_w=math.min(160,math.floor(bw*.43))
            X.label(bx+button_w+20,by+18,X.playlist_selection_label(),13,C.pearl,4,'KAIRO_MEDIA_EN',
                {bx+button_w+20,by,bx+bw-6,by+36},false,true)
        else bevel(bx,by,bw,36,mix(C.panel,C.deep,.25),C.deep,1) end
        for i=1,actions do
            local v=data[i]
            local xx=bx+8+(i-1)*(button_w+6)
            local hot=focused('saved-action'..i,input_mode=='keyboard' and sel==i)
            local fg=X.key_face(xx,by+5,button_w,26,tween('saved-action'..i,hot and .85 or (i==1 and .22 or 0)))
            local caption=X.ui_text(v.title)
            local dual=prefs.language=='EN / JP' or prefs.language=='JP / EN'
            if dual and X.text_width(caption,11,EN)>button_w-8 and X.translations[v.title] then
                pair(xx+button_w/2,by+5,X.translations[v.title],v.title,11,fg,fg,8,{xx+3,by+4,xx+button_w-3,by+32})
            else
                X.label(xx+button_w/2,by+18,caption,11,fg,5,EN,{xx+3,by,xx+button_w-3,by+36},false,true)
            end
            hit('saved-action'..i,xx,by+5,button_w,26,function() sel=i;v.fn() end,i)
        end
        if #data==actions then
            local tracks_view=mode=='saved-tracks'
            X.empty_pane(x+12,y+top,w-24,h-top-68,'playlist',
                X.ui_text(tracks_view and 'Playlist is empty' or 'No saved playlists'),
                not tracks_view and mode=='saved-playlists' and X.language_text('プレイリストを作成するか、M3U ファイルを読み込みます。','Create a playlist or import an M3U file.') or nil)
        end
    end
    if #data==0 and chapters then
        X.empty_pane(x+12,y+top,w-24,h-top-68,'chapter',X.language_text('チャプターがありません','This video has no chapters'))
    elseif #data==0 and mode=='folders' then
        X.empty_pane(x+12,y+top,w-24,h-top-68,'browser',X.language_text('フォルダがありません','No folders yet'),
            X.language_text('ライブラリにフォルダを追加してください。','Add a folder in the Library.'))
    elseif #data==0 then
        local empty_en=mode=='setting-search' and ((X.settings_query or '')=='' and 'Type to search settings' or 'No matching settings') or 'No items available'
        pair(x+w/2,search_view and y+101 or y+h*.42,'項目がありません',empty_en,16,C.mute,C.mute,8,{x+20,y+80,x+w-20,y+h-54})
    end
    local disabled,spacer
    if tracks or room_tracks then
        local shown=math.min(count,#data-offset)
        for j=1,shown do
            local row=data[offset+j]
            if not row.raw_title and row.title=='Disabled' then disabled=j;break end
        end
        if disabled and shown>1 then
            spacer=math.min(9,math.max(0,math.floor((rh-36)*.6)))
            rh=rh-spacer*((disabled>1 and 1 or 0)+(disabled<shown and 1 or 0))/shown
        end
    end
    for j=1,count do local i=offset+j; local v=data[i]; if v then
        local by=y+top+(j-1)*rh; local ch=rh-5
        if spacer then
            if disabled>1 and j>=disabled then by=by+spacer end
            if j>disabled then by=by+spacer end
        end
        local sel_here=input_mode=='keyboard' and sel==i or sel==i and mode=='setting-values'
        local hot=hover_id=='row'..i
        local a=tween('row'..i,(focused('row'..i,sel==i) or sel_here) and 1 or 0)
        local fg,subfg
        if mode=='shaders' then
            if j>1 then X.divider(x+20,by-3,w-40) end
            if a>.01 then X.hover_coat(x+12,by,w-24,ch,C.chrome,C.panel,a*.65) end
            fg,subfg=C.pearl,C.mute
        elseif mode=='tag-editor' and not v.fn then
            if j>1 then X.divider(x+20,by-3,w-40) end
            fg,subfg=C.mute,C.mute
        elseif picker or results or search_view or item_actions then
            local selected=chapters and v.chapter_index==active_chapter or v.value=='SELECTED'
            local base=results and mix(C.deep,C.panel,.35) or C.deep
            local bg=mix(base,C.chrome,a*.5+(selected and .22 or 0))
            if selected then
                bg=mix(bg,C.jade,.28)
                bevel(x+17,by,w-39,ch,mix(bg,C.chrome,.14),bg,'compact')
            elseif j==disabled then
                bg=mix(C.panel,C.chrome,.15+.28*a)
                bevel(x+17,by,w-39,ch,bg,mix(bg,C.deep,.28),'compact_inset')
            elseif picker or results then
                if j>1 and j-1~=disabled then X.divider(x+24,by-3,w-53) end
                rect(x+17,by,w-39,ch,bg)
            else rect(x+17,by,w-39,ch,bg) end
            fg=X.legible and X.legible(bg) or C.pearl;subfg=mix(fg,bg,.24)
        else
            if adding then
                if j>1 then X.divider(x+20,by-3,w-40) end
                if a>.01 then X.hover_coat(x+14,by,w-28,ch,C.chrome,C.panel,a*.7) end
                fg,subfg=C.pearl,C.mute
            else fg,subfg=X.key_face(x+12,by,w-24,ch,a) end
        end
        local tx=x+50
        if not saved and not picker and not results and not search_view and not item_actions and not appearance then txt(x+22,by+9,string.format('%02d',i),10,a>.3 and fg or C.mute,7,NUM) end
        if v.thumb and prefs.thumbnails=='yes' then
            local is_sq=v.thumb.preview_shape=='music-cover' or (v.thumb.path and X.media_kind(v.thumb.path)=='Music')
            local th=math.min(40,ch-6);local tw=math.floor(th*(is_sq and 1 or 16/9))
            rect(x+49,by+math.floor((ch-th)/2)-1,tw+2,th+2,C.line)
            rect(x+50,by+math.floor((ch-th)/2),tw,th,C.black)
            X.thumb(v.thumb,x+50,by+math.floor((ch-th)/2),tw,th,is_sq and 'music-cover' or nil)
            tx=x+60+tw
        end
        if adding and v.playlist then
            local side=math.min(42,ch-6)
            X.draw_playlist_cover(v.playlist,x+22,by+(ch-side)/2,side)
            local left=x+34+side
            local n=tonumber(v.sub) or 0
            X.label(left,by+ch/2-8,v.title,15,fg,4,'KAIRO_MEDIA_EN',{left,by,x+w-50,by+ch/2+1},false,true)
            X.label(left,by+ch/2+9,n..' '..X.language_text('曲',n==1 and 'track' or 'tracks'),12,subfg,4,EN,{left,by+ch/2+1,x+w-50,by+ch},false,true)
            txt(x+w-32,by+ch/2,'+',20,C.jade,5,NUM)
        elseif saved then
            local collection=v.kind=='collection'
            local track_row=v.kind=='track'
            local label=(collection or track_row) and v.title or X.ui_text(v.title)
            local left=x+26
            X.label(left,by+ch*(track_row and .33 or .5),label,14,fg,4,track_row and 'KAIRO_MEDIA_EN' or EN,{left,by,x+w-74,by+ch},false,true)
            if collection then
                txt(x+w-40,by+ch/2,v.sub,11,subfg,6,NUM)
            elseif track_row then
                txt(left,by+ch*.73,X.basename(v.path or v.sub),10,subfg,4,'KAIRO_MEDIA_EN',{left,by,x+w-52,by+ch},false,true)
            end
            txt(x+w-22,by+ch/2,'›',12,subfg,5,EN)
        elseif search_view or item_actions then
            local left=x+26
            local right=x+w-24
            X.label(left,by+ch*((v.sub and v.sub~='') and .32 or .5),X.ui_text(v.title),12,fg,4,EN,{left,by,right,by+ch},false,true)
            X.label(left,by+ch*.72,X.ui_text(v.sub or ''),10,subfg,4,EN,{left,by,right,by+ch},false,true)
        elseif results then
            local now=v.value=='SELECTED'
            local value=now and X.ui_text('Now playing') or v.value or ''
            local reserve=value~='' and math.min(w*.32,X.text_width(value,12,EN)+22) or 0
            local glyph=mode=='online-subs' and 'sub' or now and 'play' or 'chapter'
            X.ui_icon(glyph,x+43,by+ch/2,24,false,fg)
            X.row_text(x+69,by,v,fg,subfg,x+w-32-reserve,by+ch,true)
            if reserve>0 then X.label(x+w-30,by+ch/2,value,12,fg,6,EN,{x+w-30-reserve,by,x+w-26,by+ch}) end
        elseif picker then
            local left=x+61
            local selected=chapters and v.chapter_index==active_chapter or v.value=='SELECTED'
            local mid=by+ch/2
            local mark=chapters and (selected and '▶' or string.format('%02d',i)) or (selected and '●' or '○')
            if choices and selected and v.title~='Disabled' then
                X.ui_icon('audio',x+39,mid,22,false,fg)
            elseif chapters and selected and X.ui_icon then
                X.ui_icon('play',x+38,mid,18,fg=='000000',fg)
            else txt(x+38,mid,mark,chapters and 13 or 16,selected and fg or subfg,5,EN) end
            local detail=(tracks or choices) and v.sub and v.sub~='' and ch>=30
            local status=chapters and (v.value or '') or (selected and X.ui_text('SELECTED') or '')
            local right=x+w-(status~='' and 116 or 32)
            X.label(left,mid-(detail and 8 or 0),(v.raw_title or mode=='devices') and v.title or X.ui_text(v.title),15,fg,4,EN,{left,by,right,by+ch},false,true)
            if detail then X.label(left,mid+9,X.ui_text(v.sub),11,subfg,4,EN,{left,by,right,by+ch},false,true) end
            if status~='' then X.label(x+w-30,mid,status,12,fg,6,chapters and NUM or EN,{right+4,by,x+w-26,by+ch}) end
        elseif mode=='palette' and v.swatch then
            local side=math.min(28,math.floor(ch-8))
            X.swatch(x+24,by+math.floor((ch-side)/2),side,side,v.value,true)
            X.label(x+64,by+ch/2,X.ui_text(v.title),14,fg,4,EN,{x+64,by,x+w-134,by+ch},false,true)
        else
            X.row_text(tx,by,v,fg,subfg,x+w-162,by+ch,v.raw_title or mode=='history' or mode=='playlist' or mode=='devices')
        end
        if v.palette then X.palette_swatches(x+w-130,by+math.floor((ch-19)/2),19,v.palette) end
        if mode~='palette' and v.swatch and type(v.value)=='string' and v.value:match('^%x%x%x%x%x%x$') then X.swatch(x+w-128,by+math.floor((ch-18)/2),18,18,v.value,true) end
        local rm_on=(mode=='history' and X.history_remove_mode) or (mode=='playlist' and X.playlist_remove_mode)
        local vx_val=rm_on and (x+w-62) or (x+w-22)
        if mode=='shaders' then
            local enabled=v.value=='ON'
            local disabled=v.value=='UNAVAILABLE'
            local width=disabled and 112 or 72
            local height=math.min(24,ch-2)
            local bx,cy=x+w-22-width,by+ch/2
            local ink=X.selector_face('shader-state'..i,bx,cy-height/2,width,height,enabled,hot or sel_here)
            X.label(bx+width/2,cy,X.ui_text(v.value or ''),11,disabled and C.mute or ink,5,EN,{bx+3,by,bx+width-3,by+ch})
        elseif appearance then
            txt(vx_val,by+ch/2,v.value or '',11,fg,6,NUM,{vx_val-134,by,vx_val+6,by+ch})
        elseif not picker and not results then
            txt(vx_val,by+10,v.value or '',11,fg,9,NUM,{vx_val-134,by,vx_val+6,by+30})
        end
        if v.font_sample then txt(x+w-20,by+ch/2,'0123 / 再生',13,fg,6,'KAIRO_SPECIMEN:'..v.font_sample,{x+w-153,by,x+w-16,by+ch},false,true) end
        if mode=='history' and v.progress then X.recent_progress(X.history_remove_mode and (x+w-188) or (x+w-148),by+ch-11,126,v.progress) elseif v.progress then rect(x+w-148,by+ch-9,126,3,C.line);rect(x+w-148,by+ch-9,126*v.progress,3,C.jade) end
        local rm_row=(mode=='history' and v.history_item and X.history_remove_mode) or (mode=='playlist' and v.playlist_index~=nil and X.playlist_remove_mode)
        if rm_row then
            local rx_del=x+w-52;local ry_del=by+math.floor((ch-20)/2);local bw_del=34
            X.row_glyph('row'..i,'trash',rx_del+bw_del/2,ry_del+10,fg,hot)
        end
        if mode=='history' and v.history_item then
            hit('row'..i,x+12,by,w-24,ch,function() sel=i;if X.history_remove_mode then X.history_remove(v.history_item) else v.fn() end end,i)
        elseif mode=='tag-editor' and not v.fn then
            -- Status and read-only preview rows have no clickable control.
        elseif mode=='playlist' and v.playlist_index~=nil then
            hit('row'..i,x+12,by,w-24,ch,function() sel=i;if X.playlist_remove_mode then X.playlist_remove(v.playlist_index) else v.fn() end end,i)
        else
            hit('row'..i,x+12,by,w-24,ch,function() sel=i;v.fn() end,i)
            if mode=='series' and hits then hits[#hits].library_row=v end
        end
        if X.context_attach and type(v.context)=='function' then X.context_attach(hits[#hits],v.context)
        elseif X.context_attach and mode=='playlist' and v.playlist_id~=nil and not X.playlist_remove_mode then
            X.context_attach(hits[#hits],function() return X.context_video_queue(v) end)
        elseif X.context_attach and mode=='history' and v.history_item and not X.history_remove_mode then
            X.context_attach(hits[#hits],function() return X.context_recent(v.history_item) end)
        end
    end end
    local function scroll_to(value)
        offset=value+actions
        sel=clamp(sel,offset+1,math.max(offset+1,math.min(#data,offset+count)))
    end
    X.list_geometry.scroll=function(direction)
        scroll_to(clamp(offset-actions+direction,0,math.max(0,#data-actions-count)))
    end
    X.scrollbar('scroll-list',x,x+w-9,y+top,h-72-top,#data-actions,count,offset-actions,scroll_to)
    local searchable=mode=='favorites' or mode=='series' or mode=='history' or mode=='playlist' or mode=='setting-values'
    if not adding and not choices and not results and (not toolbar or #data>actions) then txt(x+14,y+h-61,list_position(#data,count)..(mode=='series' and ('   ·   '..tostring(X.group or '')) or '')..(searchable and ('   ·   '..(X.query~='' and (X.language_text('絞り込み','Filter')..': '..X.query) or ('Ctrl+K: '..X.ui_text('Search')))) or ''),10,C.mute,7,NUM,{x+12,y+h-64,x+w-12,y+h-46}) end
    local buttons={{'戻る','Back',back,false,'nav'}}
    local function add(jp,en,fn,role)
        buttons[#buttons+1]={jp,en,fn,false,role}
    end
    if mode=='online-subs' then
        X.sub_buttons(add)
    elseif mode=='shaders' then
        local enabled=data.enabled
        if #enabled>0 then
            local caption=X.ui_text('Active shader')..'  ·  '..#enabled
            add(caption,caption,function()
                local target=enabled[1]
                for _,i in ipairs(enabled) do if i>sel then target=i;break end end
                sel=target
                offset=clamp(target-math.ceil(count/2),0,math.max(0,#data-count))
                X.collection_focus=nil;dirty=true
            end,'nav')
        end
        add('シェーダー一覧を更新','Refresh shader list',X.refresh_shaders,'mode')
        buttons[#buttons].profile='framed'
    elseif mode=='folders' then
        add('フォルダ追加','Add folder',X.add_folder,'primary')
    elseif mode=='setting-search' and data[sel] then
        add('設定を開く','Open setting',function() local row=get_list()[sel];if row then row.fn() end end,'primary')
    elseif mode=='audio' and not idle() and not watch_guest then
        add('音声を追加','Add audio track',function() open_media('audio') end,'primary')
    elseif watch_guest and (mode=='subtitles' or mode=='secondary') then
        if mode=='subtitles' then
            add('第二字幕','Secondary subtitles',function() set_mode('secondary') end,'mode')
        else
            add('主字幕','Primary subtitles',function() set_mode('subtitles') end,'mode')
        end
    elseif (mode=='subtitles' or mode=='secondary') and not idle() then
        local tools=mode=='secondary' and 'secondary-tools' or 'subtitle-tools'
        add('字幕設定','Subtitle tools',function() set_mode(tools) end,'mode')
        add('字幕を追加','Load external subtitle',function() open_media('sub') end,'primary')
        add('字幕を検索','Find subtitles',X.sub_open,'mode')
    elseif mode=='palette' then
        add('適用','Apply',X.palette_apply_current,'primary')
        X.label(x+w-20,y+h-26,X.ui_text(X.palette_target or 'Custom'),12,C.jade,6,EN,
            {x+432,y+h-44,x+w-16,y+h-8},false,true)
    elseif mode=='series' or mode=='setting-values' then
        add('検索','Search',X.search,'mode')
    end
    if (choices or results) and #buttons==1 and #data>count then
        X.label(x+w-17,y+h-26,list_position(#data,count),12,C.mute,6,NUM)
    end
    X.role_soft(x+10,y+h-44,(mode=='shaders' or (picker or results) and #buttons>1) and w-20 or math.min(w-20,#buttons*205),buttons)
end

local function file_browser_filter_height()
    local active=X.inline_setting and X.inline_setting.row==inline_search_row
    return (active or X.inline_search_open or (X.query or '')~='') and 32 or 0
end
function X.file_browser_capacity()
    local _,h=X.page_size()
    return X.layout.capacity(h-162-file_browser_filter_height(),29,5)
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

local file_art={drive='drive',folder='file',pin='bookmark',audio='music',video='chapter'}
local location_art={Videos='chapter',Music='music',Downloads='transfers',Documents='library'}
local function browser_icon(kind,x,y,size,ink,art,compact)
    local name=art or file_art[kind]
    if (not compact or kind=='drive') and name and X.ui_icon(name,x,y,size,ink=='000000',ink) then return end
    -- Drives and the parent arrow stay sharp even when all image slots are used.
    local light=ink=='000000'
    local rim=light and C.deep or C.pearl
    local steel=mix(rim,C.chrome,.46)
    if kind=='drive' then
        local half=math.floor(size*.44)
        polygon(x,y,{-half,-1,-half+3,-6,half-3,-6,half,-1},steel)
        rect(x-half+3,y-6,2*half-6,1,rim)
        bevel(x-half,y-1,2*half,7,steel,C.deep,1)
        rect(x-half+2,y+1,half,1,C.black)
        rect(x+half-4,y+2,2,2,C.jade)
    elseif kind=='audio' then
        polygon(x,y,{-8,-2,-7,-4,-4,-7,-2,-8,2,-8,4,-7,7,-4,8,-2,8,2,7,4,4,7,2,8,-2,8,-4,7,-7,4,-8,2},steel)
        polygon(x,y,{-7,-3,-3,-7,0,0,7,3,3,7,0,0},rim)
        rect(x-2,y-2,4,4,C.deep)
        rect(x-1,y-1,2,2,C.jade)
    elseif kind=='folder' or kind=='pin' then
        polygon(x,y,{-8,-6,-2,-6,0,-4,7,-4,7,6,-8,6},rim)
        bevel(x-7,y-2,15,9,steel,C.chrome,1)
    elseif kind=='video' then
        bevel(x-8,y-6,16,12,steel,C.deep,1)
        polygon(x,y,{-2,-4,4,0,-2,4},C.pearl)
    elseif kind=='up' then
        polygon(x,y,{-7,0,-1,-6,5,0,1,0,1,3,7,3,7,6,-3,6,-3,0},steel)
        polygon(x,y,{-7,-1,-1,-7,5,-1,1,-1,1,2,7,2,7,4,-2,4,-2,-1},rim)
    else
        X.vector_glyph(kind,x,y,size-3,light and C.deep or C.jade)
    end
end

local function browser_display_name(p,fallback)
    if X.soulseek_cache_label then
        local _,name=X.soulseek_cache_label(p)
        if name then return name end
    end
    return fallback
end
function X.draw_file_browser()
    local data=X.file_browser_rows();local b=X.file_browser
    local w,h=X.page_size();local x,y=frame(w,h,'ファイルブラウザー','FILE BROWSER')
    local side,rw=X.layout.sidebar(w,X.portrait_layout and math.min(156,math.floor(w*.28)) or 192,34)
    local rx=x+side+20
    local count=X.file_browser_capacity()
    local search_y=b.dir and 108 or 84
    local filter_height=file_browser_filter_height()
    local list_y=search_y+filter_height
    local top,body_h=y+list_y,h-list_y-54
    local pitch=body_h/count

    rect(x+9,y+51,side+2,1,C.black,'58');rect(x+9,y+h-55,side+2,1,C.black,'58');rect(x+9,y+52,1,h-107,C.black,'58');rect(x+10+side,y+52,1,h-107,C.black,'58')
    rect(x+10,y+52,side,h-107,C.deep);rect(x+10,y+52,side,1,C.edge)
    X.section_face(x+10,y+52,side,26)
    txt(x+21,y+65,X.language_text('場所・ピン留め','Locations & pins'),13,C.pearl,4,EN)

    local pins=prefs.pinned_folders or {}
    local lib_roots=(X.library and X.library.roots) or {}
    local drives=X.system_drives and X.system_drives() or b.roots or {}
    local loc_cache=b.locations_cache
    local slsk_dir=X.soulseek and X.soulseek.cache_dir or ''
    local locations
    if loc_cache and loc_cache.lang==prefs.language and loc_cache.pins==pins and loc_cache.pn==#pins
        and loc_cache.roots==lib_roots and loc_cache.rn==#lib_roots
        and loc_cache.drives==drives and loc_cache.dn==#drives and loc_cache.slsk==slsk_dir then
        locations=loc_cache.items
    else
        locations={};local seen={}
        local function add_loc(label,p,kind,art)
            if p and p~='' and not seen[X.key(p)] then
                seen[X.key(p)]=true;locations[#locations+1]={label=browser_display_name(p,label),path=p,kind=kind or 'folder',art=art}
            end
        end
        for _,p in ipairs(pins) do add_loc(X.basename(p),p,'pin') end
        local user_home=os.getenv('USERPROFILE') or os.getenv('HOME');add_loc(X.language_text('ホーム','Home'),user_home,'folder')
        if user_home then
            for _,n in ipairs({'Videos','Music','Downloads','Documents'}) do
                local full=utils.join_path(user_home,n);local info=X.cached_info(full)
                if info and info.is_dir then add_loc(X.ui_text(n),full,'folder',location_art[n]) end
            end
        end
        for _,p in ipairs(drives) do
            if p:gsub('\\','/'):match('^%a:/?$') then add_loc(p:gsub('[\\/]+$',''),p,'drive') end
        end
        for _,p in ipairs(lib_roots) do add_loc(X.basename(p),p,'folder') end
        b.locations_cache={lang=prefs.language,pins=pins,pn=#pins,roots=lib_roots,rn=#lib_roots,drives=drives,dn=#drives,slsk=slsk_dir,items=locations}
    end

    local nav_count=math.max(1,math.floor((h-146)/26))
    -- Share bitmap slots with the file pane. Keep sidebar spacing stable
    -- across pages and avoid stretching rows on tall portrait displays.
    while nav_count>1 and (h-146)/(nav_count-1)<=34 and not X.utility_icons_fit(nav_count+count,0) do
        nav_count=nav_count-1
    end
    local nav_pitch=math.floor((h-146)/nav_count)
    b.nav_count=nav_count;b.nav_total=#locations;b.nav_x=x+10;b.nav_w=side
    b.nav_y=y+82;b.nav_h=nav_count*nav_pitch
    b.nav_offset=clamp(b.nav_offset or 0,0,math.max(0,#locations-nav_count))
    for i=b.nav_offset+1,math.min(#locations,b.nav_offset+nav_count) do
        local v=locations[i];local yy=y+82+(i-b.nav_offset-1)*nav_pitch
        local selected=b.dir and X.key(b.dir)==X.key(v.path)
        local id='fileloc'..i
        local hot=focused(id,false) and (input_mode~='keyboard' or X.collection_focus_key==v.path)
        X.nav_face(x+14,yy,side-10,nav_pitch-2,selected,hot and 1 or 0)
        local ink=(selected or hot) and C.pearl or mix(C.pearl,C.mute,.32)
        browser_icon(v.kind,x+28,yy+nav_pitch/2-1,18,ink,v.art)
        X.label(x+42,yy+nav_pitch/2-1,v.label,13,ink,4,'KAIRO_MEDIA_EN',{x+41,yy,x+side-2,yy+nav_pitch-2},false,true)
        hit(id,x+14,yy,side-10,nav_pitch-2,function() X.file_browser_scan(v.path) end)
        hits[#hits].focus_key=v.path
    end
    X.scrollbar('scroll-file-locations',x,x+side+4,y+82,h-146,#locations,nav_count,b.nav_offset,function(v) b.nav_offset=v end)

    local path_btn_w=rw>=440 and 82 or 66
    X.section_face(rx,y+52,rw,28)
    if not b.dir then
        X.label(rx+12,y+66,X.language_text('ドライブとフォルダ','Drives and folders'),13,C.pearl,4,EN,{rx+2,y+52,rx+rw-path_btn_w-4,y+80})
    else
        local cc=b.crumbs_cache
        local crumbs,managed
        if cc and cc.dir==b.dir and cc.lang==prefs.language and cc.slsk==slsk_dir then
            crumbs,managed=cc.crumbs,cc.managed
        else
            crumbs={{name=X.language_text('ドライブ','Drives'),path=false}}
            local dir=b.dir:gsub('\\','/');local base='';local tail=dir
            local drive=dir:match('^%a:');local unc=dir:match('^(//[^/]+/[^/]+)')
            if drive then base=drive..'/';tail=dir:sub(#base+1);crumbs[#crumbs+1]={name=drive,path=base}
            elseif unc then base=unc;tail=dir:sub(#unc+1);crumbs[#crumbs+1]={name=unc,path=unc}
            elseif dir:sub(1,1)=='/' then base='/';tail=dir:sub(2);crumbs[#crumbs+1]={name='/',path=base} end
            for part in tail:gmatch('[^/]+') do base=base:gsub('/+$','')..'/'..part;crumbs[#crumbs+1]={name=part,path=base} end
            managed=X.soulseek_cache_label and X.soulseek_cache_label(b.dir)
            if managed then
                -- Don't reconstruct the private parent directory in breadcrumbs.
                local visible={crumbs[1]}
                for i=2,#crumbs do
                    local c=crumbs[i]
                    local _,safe=X.soulseek_cache_label(c.path)
                    if safe then c.name=safe;visible[#visible+1]=c end
                end
                crumbs=visible
            end
            b.crumbs_cache={dir=b.dir,lang=prefs.language,slsk=slsk_dir,crumbs=crumbs,managed=managed}
        end
        local edge=rx+rw-path_btn_w-12
        local cursor=rx+8
        local first,total_w=#crumbs,0
        for i=#crumbs,1,-1 do
            local width=clamp(math.ceil(X.text_width(crumbs[i].name,13,EN))+28,44,192)
            crumbs[i].width=width
            if i<#crumbs and total_w+width+(i>1 and 30 or 0)>edge-cursor then break end
            first=i;total_w=total_w+width
        end
        if first>1 or managed then
            local a=tween('file-crumb-up',focused('file-crumb-up',false) and 1 or 0)
            X.hover_coat(cursor,y+54,25,24,C.chrome,C.panel,a*.45)
            polygon(cursor+12,y+66,{2,-5,0,-5,-5,0,0,5,2,5,-3,0},a>.1 and C.jade or C.pearl)
            hit('file-crumb-up',cursor,y+52,25,28,X.file_browser_back)
            cursor=cursor+30
        end
        for i=first,#crumbs do
            local c=crumbs[i];local width=math.min(c.width,edge-cursor)
            if width>14 then
                local id='file-crumb'..i
                local current=i==#crumbs
                local key=c.path or 'file-browser-roots'
                local hot=focused(id,false) and (input_mode~='keyboard' or X.collection_focus_key==key)
                local a=tween(id,hot and 1 or 0)
                local span=current and width or width-10
                X.hover_coat(cursor,y+54,span,24,C.chrome,C.panel,a*.5)
                local ink=current and C.jade or (a>.1 and C.pearl or C.mute)
                X.label(cursor+span/2,y+66,c.name,13,ink,5,'KAIRO_MEDIA_EN',{cursor+2,y+54,cursor+span-2,y+78},false,true)
                if not current then
                    polygon(cursor+width-5,X.layout.chevron_label_y(y+66,c.name),{-2,-4,-1,-4,3,0,-1,4,-2,4,2,0},C.mute)
                end
                hit(id,cursor,y+52,width,28,function() X.file_browser_scan(c.path or nil) end)
                hits[#hits].focus_key=key
                cursor=cursor+width
            end
        end
    end
    local pbx=rx+rw-path_btn_w
    local path_hover=tween('file-path',focused('file-path',false) and 1 or 0)
    X.hover_coat(pbx,y+53,path_btn_w-1,26,C.chrome,C.panel,path_hover*.55)
    local path_ink=mix(C.jade,C.pearl,path_hover)
    local path_y=y+66+(X.press_feedback('file-path')>.35 and 1 or 0)
    X.label(rx+rw-11,path_y,X.language_text('パス入力','Path…'),13,path_ink,6,EN,{pbx+1,y+52,rx+rw-2,y+80})
    hit('file-path',pbx,y+52,path_btn_w,28,X.file_browser_go)

    if b.dir then
        X.section_face(rx,y+84,rw,21)
        local function column(key,title,start,width,inset,right)
            local id='file-sort-'..key
            local active=(b.sort_by or 'name')==key
            local a=tween(id,focused(id,false) and 1 or 0)
            X.hover_coat(start+1,y+85,width-2,19,C.chrome,C.panel,a*.55)
            local ink=active and C.jade or mix(C.mute,C.pearl,a)
            local mid=y+94
            local tx=right and start+width-10 or start+inset
            X.label(tx,mid,title,12,ink,right and 6 or 4,EN,{start+2,y+84,start+width-2,y+105})
            if active then
                local ax=right and tx-X.text_width(title,12,EN)-8 or tx+X.text_width(title,12,EN)+8
                if ax>start+4 and ax<start+width-4 then
                    local d=b.descending and 1 or -1
                    polygon(ax,mid,{-3,-2*d,3,-2*d,0,2*d},ink)
                end
            end
            hit(id,start,y+84,width,21,function()
                if (b.sort_by or 'name')==key then b.descending=not b.descending
                else b.sort_by=key;b.descending=key=='size' end
                b.rows_key=nil;sel=1;offset=0;dirty=true
            end)
        end
        column('name',X.language_text('名前','Name'),rx,rw*.66-3,32)
        column('type',X.language_text('種類','Type'),rx+rw*.66,rw*.17-3,rw*.02)
        column('size',X.language_text('サイズ','Size'),rx+rw*.83,rw*.17,0,true)
    end

    if filter_height>0 then
        X.draw_inline_search_bar('file-filter',rx,y+search_y+1,rw,27,'',
            X.language_text('一覧を絞り込む…','Filter this list…'),false)
    end
    X.layout.list(rx,top,rw,body_h,#data,count)
    -- Keep a single style across the pane, including the last partial page.
    local bitmap_rows=0
    for i=offset+1,math.min(offset+count,#data) do
        local kind=data[i].browser_kind
        if kind~='up' then bitmap_rows=bitmap_rows+1 end
    end
    local compact_icons=not X.utility_icons_fit(bitmap_rows,0)
    -- A single recessed tray for the whole listing, including empty space.
    local tray=mix(C.deep,C.panel,.32)
    rect(rx,top,rw,body_h,tray)
    grad(rx,top,rw,5,mix(tray,C.black,.26),tray,5)
    if #data==0 then
        X.empty_pane(rx,top,rw,body_h,'browser',b.error or X.language_text('メディアが見つかりません','No matching folders or media files'))
    elseif (X.query or '')~='' and #data==1 and data[1].browser_kind=='up' and body_h>pitch then
        X.empty_pane(rx,top+pitch,rw,body_h-pitch,'browser',X.language_text('一致する項目がありません','No matching folders or media files'))
    end
    for j=1,count do local i=offset+j;local v=data[i];if v then
        local yy=top+(j-1)*pitch;local ch=pitch-1
        local hot=hover_id=='row'..i
        local kb=input_mode=='keyboard' and not X.collection_focus and sel==i
        local a=tween('fbrow'..i,(hot or kb) and 1 or 0)
        local drive=v.browser_kind=='drive'
        local group=j>1 and not b.dir and data[i-1].browser_kind~=v.browser_kind
        if group then
            X.divider(rx+3,yy-1,rw-6)
        end
        if j%2==0 then rect(rx+1,yy,rw-2,pitch,C.chrome,'EA') end
        local ink,muted=C.pearl,C.mute
        if a>.01 then
            local hi,lo=mix(C.panel,C.jade,.26),mix(C.panel,C.jade,.16)
            X.hover_coat(rx+2,yy+1,rw-4,ch-1,hi,lo,a,nil,tray,not b.dir)
            ink=X.legible(mix(tray,mix(hi,lo,.5),a))
            muted=mix(C.mute,ink,a*.68)
        end
        if not b.dir and v.browser_path then
            local center_y=math.floor(yy+ch/2+.5)
            local text_y=center_y-1
            local size=math.min(20,ch-4)
            local original=X.basename(v.browser_path)
            local title=drive and v.title or browser_display_name(v.browser_path,original)
            browser_icon(drive and 'drive' or 'folder',rx+19,center_y,size,ink,location_art[title],compact_icons)
            local tx=rx+37
            local edge=rx+rw-10
            local wide=rw>=380
            local path_x=rx+rw*.43
            txt(tx,text_y,title,14,ink,4,'KAIRO_MEDIA_EN',{tx,yy,wide and path_x-10 or edge,yy+ch},false,true)
            if wide and not drive then
                local label=X.soulseek_cache_label and X.soulseek_cache_label(v.browser_path,title)
                txt(path_x,text_y,label and (label==title and '' or label) or v.browser_path,11,muted,4,'KAIRO_MEDIA_EN',{path_x,yy,edge,yy+ch},false,true)
            end
        else
            local fg,subfg=ink,muted
            local kind=v.browser_kind or 'folder'
            local glyph_kind=kind=='up' and 'up' or kind=='drive' and 'drive' or kind=='audio' and 'audio' or kind=='file' and 'video' or 'folder'
            browser_icon(glyph_kind,rx+16,yy+ch/2,math.min(19,ch-3),fg,nil,compact_icons)
            X.label(rx+32,yy+ch/2,v.title,14,fg,4,'KAIRO_MEDIA_EN',{rx+30,yy,rx+rw*.66,yy+ch},false,true)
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
        local target=hit('row'..i,rx,yy,rw,ch,function() sel=i;v.fn() end,i)
        if X.context_attach and v.browser_path then X.context_attach(target,function() return X.context_browser_item(v) end) end
        if v.browser_kind=='file' or v.browser_kind=='audio' then hits[#hits].export_path=v.browser_path end
    end end
    X.scrollbar('scroll-list',rx,rx+rw+4,top,body_h,#data,count,offset,function(v) offset=v;sel=clamp(sel,offset+1,math.max(offset+1,math.min(#data,offset+count))) end)
    local pinned=X.file_browser_pinned(b.dir)
    local directory=(X.soulseek_cache_label and X.soulseek_cache_label(b.dir)) or b.dir
    txt(x+14,y+h-51,list_position(#data,count)..(X.query~='' and ('   ·   '..X.ui_text('Filter')..': '..X.query) or '')..(directory and ('   ·   '..directory) or ''),10,C.mute,7,'KAIRO_MEDIA_EN',{x+12,y+h-54,x+w-12,y+h-38},false,true)
    X.role_soft(x+10,y+h-38,w-20,{
        {'戻る','Back',back,false,'nav'},
        {'上へ','Up',function() if not X.file_browser_back() then X.file_browser_scan(nil) end end,false,'nav'},
        {'絞込','Filter',X.search,false,'mode'},
        {pinned and 'ピン解除' or 'ピン留め',pinned and 'Unpin folder' or 'Pin folder',X.file_browser_toggle_pin,false,'utility'}
    },30)
end
