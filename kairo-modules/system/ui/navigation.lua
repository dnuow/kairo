settings_focus='categories'; settings_row=1
X.ui_stack={}
function X.ui_capture()
    return {mode=mode,pinned=mode=='panel' and panel_pinned,sel=sel,offset=offset,category=category,row=settings_row,focus=settings_focus,cat_offset=X.category_offset,query=X.query,settings_query=X.settings_query,global_query=mode=='global-search' and X.global_query,detail=X.setting_detail,input=input_mode,nav_offset=X.nav_offset,browser=mode=='library' and X.snapshot() or nil}
end
function X.ui_transition(target,restoring,forward)
    if restoring or mode==target then return end
    if target=='clean' or target=='home' or target=='panel' then X.ui_stack={};return end
    local top=X.ui_stack[#X.ui_stack]
    if top and top.mode==target and not forward then table.remove(X.ui_stack);return end
    if mode=='soulseek-sign-in' then return end
    if mode=='clean' and idle() then return end
    if X.close_target and target==X.close_target then X.ui_stack={};return end
    X.ui_stack[#X.ui_stack+1]=X.ui_capture()
    if #X.ui_stack>32 then table.remove(X.ui_stack,1) end
end
function X.ui_back()
    local state=table.remove(X.ui_stack)
    if not state then return false end
    set_mode(state.mode,true)
    if state.mode=='panel' then panel_pinned=state.pinned==true end
    sel=state.sel;offset=state.offset;category=state.category
    settings_row=state.row;settings_focus=state.focus;X.category_offset=state.cat_offset
    X.query=state.query or '';X.settings_query=state.settings_query;X.setting_detail=state.detail;X.nav_offset=state.nav_offset or X.nav_offset;input_mode=state.input or 'keyboard'
    if state.mode=='global-search' then
        X.global_query=state.global_query or ''
        X.global_results=X.global_search_build(X.global_query)
    end
    if state.browser then X.restore(state.browser) end
    X.invalidate();dirty=true;return true
end
function X.mouse_back()
    if X.context_close and X.context_close() then return end
    if X.wake then X.wake() end
    if X.dropdown then X.dropdown=nil;dirty=true;return end
    if mode=='text-entry' then X.text_entry_cancel();return end
    if mode=='online-input' then X.url_cancel();return end
    if mode=='soulseek-sign-in' then back();return end
    if mode=='language-priority-input' then if X.settings_search_finish then X.settings_search_finish() end;back();return end
    if mode=='soulseek' and X.soulseek_cancel_search_edit() then return end
    if mode=='media-server-browser' and X.media_servers_back() then return end
    local inline=X.inline_setting
    if inline then
        local cancel=(mode=='library' or mode=='history') and inline.row==X.inline_search_row and inline.on_cancel
        X.settings_search_finish()
        if cancel then cancel() end
        return
    end
    if X.settings_search_edit then X.settings_search_finish() end
    if perf_report then perf_report=nil;dirty=true;return end
    if mode=='music' then X.music_back();return end
    if mode=='clean' and X.music_visualizer_full then X.music_visualizer_full=nil;set_mode('music');return end
    if mode=='clean' then set_mode('home')
    elseif mode=='home' and idle() then return
    else back() end
end


function X.return_to_playback_panel()
    local state=X.ui_stack[#X.ui_stack]
    if state and state.mode=='panel' then return X.ui_back() end
    return false
end


-- Context actions are lazily built for the actual hit target; they are not
-- aliases for the left-click command, and opening the popup never runs one.
function X.context_attach(target,provider)
    if target and type(provider)=='function' then
        target.context_provider=provider
        target.context_page=mode
    end
    return target
end

local function context_available(action)
    if not action or type(action.fn)~='function' then return false end
    if type(action.enabled)=='function' then
        local ok,available=pcall(action.enabled)
        return ok and available==true
    end
    return action.enabled~=false
end

function X.context_close()
    local p=X.context_popup
    if not p then return false end
    X.context_popup=nil
    if p.page==mode then input_mode=p.previous_input end
    hover_id=nil;dirty=true
    if X.wake then X.wake() end
    return true
end

local function open_pointer_menu(x,y,rows)
    if type(rows)~='table' then return false end
    local buttons={}
    for _,row in ipairs(rows) do
        if #buttons>=16 then break end
        if type(row)=='table' and type(row.title)=='string' and row.title~='' and type(row.fn)=='function' then
            buttons[#buttons+1]=row
        end
    end
    if #buttons==0 then return false end
    local selected=1
    for i,row in ipairs(buttons) do if context_available(row) then selected=i;break end end
    X.context_popup={x=x,y=y,page=mode,rows=buttons,sel=selected,offset=0,previous_input=input_mode}
    input_mode='mouse';hover_id=nil;dirty=true
    X.wake()
    return true
end

function X.context_activate(index)
    local p=X.context_popup
    if not p then return false end
    if p.page~=mode then X.context_close();return true end
    local row=p.rows[index or p.sel]
    if not context_available(row) then return true end
    X.context_close()
    X.sound()
    row.fn()
    return true
end

function X.context_move(direction)
    local p=X.context_popup
    if not p then return false end
    if p.page~=mode then X.context_close();return true end
    if direction=='up' or direction=='down' then
        local step=direction=='up' and -1 or 1
        local i=p.sel+step
        while p.rows[i] and not context_available(p.rows[i]) do i=i+step end
        if p.rows[i] then p.sel=i end
        input_mode='keyboard';hover_id=nil;dirty=true
    end
    return true
end

function X.context_room_busy()
    if X.jam_room then
        local room,opening=X.jam_room()
        if room or opening then return true end
    end
    return (X.watch_native_guest and X.watch_native_guest()) or false
end

local function local_context_path(path)
    return type(path)=='string' and path~='' and not path:match('^%a[%w+.-]*://')
end

-- Shared by pointer menus only. Keep queue identity, history and search
-- validity checks supplied by the originating view, including after indexing.
function X.context_track_actions(rows,path,current)
    local file=local_context_path(path)
    if not file and not (path and X.media_server_is_uri and X.media_server_is_uri(path)) then return end
    if X.watch_is_transient and X.watch_is_transient(path) then return end
    local target=absolute(path)
    local page=mode
    local function live() return page==mode and current() end
    local function local_control() return live() and not X.context_room_busy() end
    if X.track_has_album(target) then
        local function album_action(title,play)
            local enabled=play==nil and live or local_control
            rows[#rows+1]={title=title,enabled=enabled,fn=function()
                if not enabled() then return end
                X.index_records(function()
                    if not enabled() or X.context_popup then return end
                    local album=X.library_album_for_track(target)
                    if not album then return end
                    if play==nil then X.open_track_album(album.album_key)
                    else X.collection_queue(album,play) end
                end)
            end}
        end
        album_action('Open album')
        album_action('Play album',true)
        album_action('Queue album',false)
    end
    local favorite=X.is_favorite(target)
    rows[#rows+1]={title=favorite and 'Remove from favorites' or 'Add to favorites',enabled=live,
        fn=function() if live() and X.is_favorite(target)==favorite then X.favorite(target) end end}
    if file then
        if local_control() and X.tag_editor_action then
            local entry=X.tag_editor_action(target,local_control)
            if entry then rows[#rows+1]=entry end
        end
        rows[#rows+1]={title='Open in folder',enabled=live,
            fn=function() if live() then X.reveal_in_folder(target) end end}
    end
end

function X.context_recent(item)
    if type(item)~='table' or type(item.path)~='string' or item.path=='' then return {} end
    local path=item.path
    local function exists()
        for _,live in ipairs(history) do if live.path==path then return live end end
    end
    local function can_play() return not X.context_room_busy() and exists()~=nil end
    local out={{title=(tonumber(item.pos) or 0)>0 and 'Resume' or 'Play',enabled=can_play,
        fn=function() local current=exists();if current and not X.context_room_busy() then recent(current) end end}}
    if local_context_path(path) then
        out[#out+1]={title='Add to queue',enabled=can_play,
            fn=function() if can_play() then X.queue_library_track(path) end end}
    end
    local function current() return exists()~=nil end
    X.context_track_actions(out,path,current)
    if not local_context_path(path) and X.web_drag_actions then
        for _,action in ipairs(X.web_drag_actions(path,function() return exists()~=nil end)) do
            out[#out+1]=action
        end
    end
    out[#out+1]={title='Remove from history',enabled=current,
        fn=function() local item=exists();if item then X.history_remove(item) end end}
    return out
end

function X.context_browser_item(row)
    local path=row.browser_path
    if not local_context_path(path) then return {} end
    local browser=X.file_browser
    if not browser then return {} end
    local token=browser.token
    local function current() return mode=='file-browser' and browser==X.file_browser and token==browser.token end
    if row.browser_kind=='folder' or row.browser_kind=='drive' then
        return {{title='Browse folder',enabled=current,fn=function() if current() then X.file_browser_scan(path) end end},
            {title='Open folder on disk',enabled=current,fn=function() if current() then X.open_folder(path) end end}}
    end
    if row.browser_kind~='file' and row.browser_kind~='audio' then return {} end
    local function can_play() return current() and not X.context_room_busy() end
    local out={{title='Play',enabled=can_play,fn=function() if can_play() then X.play(path) end end},
        {title='Add to queue',enabled=can_play,fn=function() if can_play() then X.queue_library_track(path) end end}}
    X.context_track_actions(out,path,current)
    return out
end

local function file_actions(rows,path,current)
    X.context_track_actions(rows,path,current)
    if not local_context_path(path) and X.web_drag_actions then
        for _,action in ipairs(X.web_drag_actions(path,current)) do rows[#rows+1]=action end
    end
    return rows
end

function X.context_search(entry,index)
    local path=entry.export_path
    local function current() return mode=='global-search' and X.global_results and X.global_results[index]==entry end
    local function available() return current() and not X.context_room_busy() end
    local actions={{title=entry.value=='Bookmark' and 'Open' or 'Play',enabled=available,
        fn=function() if available() then X.settings_search_finish();sel=index;entry.fn() end end}}
    if entry.value~='Queue' and local_context_path(path) then
        actions[#actions+1]={title='Add to queue',enabled=available,
            fn=function() if available() then X.queue_library_track(path) end end}
    end
    return file_actions(actions,path,current)
end

function X.context_playback(expected)
    local path=gp('path')
    if expected and expected~=path or idle() or not X.media_loaded or type(path)~='string' or path=='' then return {} end
    local function current() return X.media_loaded and not idle() and gp('path')==path end
    local function local_control() return current() and not X.context_room_busy() end
    return file_actions({
        {title=gb('pause',false) and 'Resume' or 'Pause',enabled=local_control,
            fn=function() if local_control() then X.transport_command('cycle pause') end end},
        {title='Media information',enabled=current,fn=function() if current() then set_mode('media-info') end end},
        {title='Add bookmark',enabled=local_control,fn=function() if local_control() then X.bookmark_quick() end end},
        {title='Sleep timer',enabled=local_control,fn=function() if local_control() then X.sleep_open() end end},
    },path,current)
end

function X.mouse_context(force_menu)
    if X.context_close() then return true end
    if X.library_popup then X.library_popup=nil;dirty=true;X.wake();return true end
    if X.dropdown then X.dropdown=nil;dirty=true;X.wake();return true end
    local field=X.settings_search_edit and X.inline_setting and X.inline_setting.row
    local searching=field and (field==X.inline_search_row or field==X.music_queue_search_row)
    if X.editing or X.dialog or ((X.inline_setting or X.settings_search_edit) and not searching) or perf_report
        or X.drag or X.export_drag or X.track_drag or X.music_queue_drag or X.scroll_drag
        or X.control_drag or X.eq_drag or X.palette_drag then return false end
    local mouse=mp.get_property_native('mouse-pos')
    local sw,sh=mp.get_osd_size()
    if not mouse or mouse.hover==false or not mouse.x or not mouse.y or not sh or not sw or sw<=0 or sh<=0
        or sw~=X.osd_w or sh~=X.osd_h or not W or not H then return false end
    local x,y=mouse.x*W/sw,mouse.y*H/sh
    if x<0 or y<0 or x>=W or y>=H or X.context_frame_page~=mode then return false end
    local target=X.pointer_target(x,y)
    if mode=='library' and target and target.library_row then
        local row=target.library_row
        if row.path or row.members or row.folder_path then
            if searching then X.settings_search_finish() end
            X.context_open(row,x,y);return true
        end
    end
    -- Only the opt-in legacy mode navigates back. Library item actions and
    -- open popups keep their own behavior; modal and stale-frame guards above
    -- apply to both modes.
    if prefs.right_click_back=='yes' and force_menu~=true then
        if searching then return false end
        X.mouse_back();return true
    end
    if mode=='series' and target and target.library_row then
        local row=target.library_row
        if (row.path or row.members or row.folder_path) and not X.context_room_busy() then
            X.context=row
            return open_pointer_menu(x,y,X.context_rows(true))
        end
    end
    if target and target.context_provider and target.context_page==mode then
        local ok,rows=pcall(target.context_provider)
        if ok and open_pointer_menu(x,y,rows) and searching then X.settings_search_finish() end
        return true
    end
    if (mode=='jams' or mode=='watch-together' or mode=='music') and X.jam_room and X.room_overview_context_actions then
        local r=X.jam_room()
        if r and (mode~='music' or not r.watch) then
            return open_pointer_menu(x,y,X.room_overview_context_actions(r,mode))
        end
    end
    -- The visible video canvas is a media target, but menu whitespace is not.
    if not target and (mode=='clean' or mode=='panel') and not X.music_visualizer_full then
        return open_pointer_menu(x,y,X.context_playback())
    end
    return false
end

function X.context_click(x,y)
    local p=X.context_popup
    if not p then return false end
    local h=X.pointer_target(x,y)
    if h and h.context_popup==p then h.fn()
    else X.context_close() end
    return true
end

function X.draw_context_popup()
    local p=X.context_popup
    if not p then return end
    if p.page~=mode or W<96 or H<72 then X.context_close();return end
    local rows=p.rows
    local scale=clamp((tonumber(prefs.text_scale) or 100)/100,.8,2)
    local pitch,head=math.floor(28*scale+.5),math.floor(28*scale+.5)
    local view=math.max(1,math.min(#rows,math.floor((H-18-head-6)/pitch)))
    local w=math.min(math.floor(268*scale),W-16)
    local h=head+view*pitch+6
    local x,y=X.layout.anchor(p.x,p.y+4,w,h,p.y-4,8,8,W-8,H-8)
    if p.sel<=p.offset then p.offset=p.sel-1 end
    if p.sel>p.offset+view then p.offset=p.sel-view end
    p.offset=clamp(p.offset,0,math.max(0,#rows-view))
    X.popup_image_bounds={x-1,y-1,x+w+3,y+h+4}
    rect(x+3,y+4,w,h,C.black,'38')
    rect(x,y,w,h,C.edge)
    rect(x+1,y+1,w-2,h-2,C.deep)
    grad(x+1,y+1,w-2,head-2,mix(C.chrome,C.panel,.48),C.deep)
    X.optical_sheen(x+1,y+1,w-2,head-2,.7)
    rect(x+10,y+head-2,w-20,1,mix(C.line,C.edge,.32))
    X.label(x+12,y+head/2,X.ui_text((mode=='settings' or mode=='setting-search') and 'Settings' or 'Media actions'),9,mix(C.mute,C.pearl,.16),4,EN,{x+8,y+2,x+w-8,y+head-3},false,true)
    hits={}
    for j=1,view do
        local i=p.offset+j
        local r=rows[i]
        local bx,by=x+4,y+head+2+(j-1)*pitch
        local id='pointer-context-'..i
        local enabled=context_available(r)
        local hot=enabled and (hover_id==id or input_mode=='keyboard' and p.sel==i)
        if hot then X.row_surface(bx,by,w-8,pitch-2,mix(C.chrome,C.lcd,.48),mix(C.panel,C.jade,.28)) end
        local fg=not enabled and C.mute or hot and X.legible(mix(C.chrome,C.lcd,.42)) or C.pearl
        X.label(bx+10,by+(pitch-2)/2,X.ui_text(r.title),11,fg,4,EN,{bx+8,by,x+w-10,by+pitch-2},false,true)
        hit(id,bx,by,w-8,pitch-2,function() X.context_activate(i) end).context_popup=p
    end
    hit('pointer-context-dismiss',0,0,W,H,X.context_close).context_popup=p
end
