function X.cancel_drag()
    X.drag=nil;X.seek_preview=nil;X.scroll_drag=nil;X.control_drag=nil;X.palette_drag=nil;X.eq_drag=nil
    X.export_drag=nil;X.music_queue_drag=nil;X.track_drag=nil;X.track_drop=nil
    dirty=true
end
function X.clear_images()
    if X.clear_queue_meter then X.clear_queue_meter() end
    if X.menu_gpu_reset then X.menu_gpu_reset() end
    for _,images in ipairs({X.shown,X.icon_shown}) do
        for id in pairs(images) do mp.commandv('overlay-remove',tostring(id));images[id]=nil end
    end
    X.icons={};X.thumbs={}
end
local function playback_mode(m)
    return m=='clean' or m=='panel' or m=='music' or m:match('^watch%-')~=nil
end

local function menu_pause_observed()
    -- Watch invalidations, including an explicit set to the same pause value.
    -- A typed observer can hide play-then-pause commands coalesced by mpv.
    if X.menu_pause_ready or not gb('pause',false) then X.cancel_menu_pause()
    else X.menu_pause_ready=true end
end

function X.transport_command(command)
    if command~='cycle pause' and command~='set pause yes' and command~='set pause no'
        and command~='frame-step' and command~='frame-back-step' then return false end
    local guest=X.jam_guest_media and X.jam_guest_media()
    if guest then
        local action=({['cycle pause']='toggle',['set pause yes']='pause',['set pause no']='play'})[command]
        if action then X.jam_control(action) end
        return true
    end
    if X.watch_sync_transport and X.watch_sync_transport(command) then return true end
    X.cancel_menu_pause()
    mp.command(command)
    return true
end
mp.register_script_message('kairo-transport',X.transport_command)

-- Only explicit Play/Open commands should release an inherited pause.
-- Queue appends, session restoration and room loads have their own policy.
function X.start_selection(ok)
    if not ok or (X.watch_native_guest and X.watch_native_guest()) then return ok end
    X.cancel_menu_pause()
    if gb('pause',false) then mp.set_property_bool('pause',false) end
    return ok
end

function X.cancel_menu_pause()
    if X.menu_pause_timer then X.menu_pause_timer:kill();X.menu_pause_timer=nil end
    if X.menu_paused_path then
        X.menu_paused_path=nil;X.menu_pause_ready=nil
        mp.unobserve_property(menu_pause_observed)
    end
end

-- Only a crossing between playback and menus may acquire or release a pause.
-- start-file and end-file discard ownership even when the same path is reloaded.
function X.menu_pause_transition(from,to)
    if X.watch_native_guest and X.watch_native_guest() then X.cancel_menu_pause();return end
    if playback_mode(from)==playback_mode(to) then return end
    local owner=X.menu_paused_path
    X.cancel_menu_pause()
    if prefs.pause_video_in_menus~='yes' or not X.media_loaded or idle() or gb('eof-reached',false) then return end
    local file=gp('path')
    if not file then return end
    if playback_mode(to) then
        if owner==file and gb('pause',false) and X.playing_video_track() then mp.set_property_bool('pause',false) end
    elseif not gb('pause',false) and X.playing_video_track() then
        -- Let the menu-opening input finish before claiming the pause. A macro
        -- can open Matrix and issue its own pause within the same command batch.
        X.menu_pause_timer=mp.add_timeout(0,function()
            X.menu_pause_timer=nil
            if playback_mode(mode) or X.quitting or prefs.pause_video_in_menus~='yes'
                or not X.media_loaded or idle() or gb('eof-reached',false) or gp('path')~=file
                or gb('pause',false) or not X.playing_video_track() then return end
            if mp.set_property_bool('pause',true) then
                X.menu_paused_path=file
                mp.observe_property('pause','none',menu_pause_observed)
            end
        end)
    end
end

set_mode=function(m,restoring,forward)
    if X.quitting then return end
    if (m~='setting-search' or X.inline_setting) and X.settings_search_finish then X.settings_search_finish() end
    if m=='panel' and not idle() and X.audio_only and (prefs.music_mode=='yes' or X.music_session) then m='music' end
    if m==mode and X.mode_initialized and not restoring then dirty=true;return end
    X.mode_initialized=true
    if m~=mode then
        if mode=='music' and X.clear_queue_meter then X.clear_queue_meter() end
        if X.clear_blends then X.clear_blends() end
        if X.media_servers_leave then X.media_servers_leave(m) end
        if mode=='soulseek-sign-in' then X.soulseek.sign_in=nil end
        if mode=='soulseek-connection' and m~='soulseek-sign-in' then X.soulseek.requested_share=nil end
        if mode=='soulseek-share' then X.soulseek.share_selection=nil end
        if mode=='global-search' then X.search_request=nil;X.search_queue=nil end
        if mode=='playlist' then X.playlist_view=nil end
        if mode=='music' then X.music_queue_cache=nil;X.music_queue_last=nil end
        if X.release_playlist_rows then X.release_playlist_rows() end
        X.exit_scene=nil
        local scene=X.last_scene;local ms=X.motion_ms()
        if m=='clean' and ms>0 and scene and scene.mode==mode and not X.resize_until and not perf_report then
            X.exit_scene={scene=scene,duration=ms/1000}
        elseif m=='clean' then X.clear_images() end
        -- On page changes the normal image sync replaces or retires the
        -- previous slots with the new layout, without a blank interim frame.
        if X.thumb_job and (m=='clean' or mode=='library' or (mode=='panel' and X.thumb_job.item and X.thumb_job.item.preview_time~=nil)) then X.abort_thumbnail() end
    end
    if X.context_close then X.context_close() end;X.context_frame_page=nil
    X.library_popup=nil;X.dropdown=nil;X.history_remove_mode=nil;X.playlist_remove_mode=nil;X.music_cover_zoom=nil;X.inline_search_open=nil
    X.cancel_drag()
    if m~='clean' and X.window_drag_original==nil then
        X.window_drag_original=gb('window-dragging',true)
        mp.set_property_bool('window-dragging',false)
    elseif m=='clean' and X.window_drag_original~=nil then
        mp.set_property_bool('window-dragging',X.window_drag_original);X.window_drag_original=nil
    end
    X.menu_pause_transition(mode,m)
    X.ui_transition(m,restoring,forward)
    if mode=='settings' then X.remember_settings_tab();X.settings_store();X.last_settings_focus=settings_focus end
    X.scroll_drag=nil;X.control_drag=nil;X.list_geometry=nil
    if m~='panel' and m~='music' then X.control_geometry=nil;X.seek_geometry=nil end
    if mode=='library' and m~='library' then X.browser.saved=X.snapshot();X.library_viewed_at=mp.get_time() end
    if mode~=m then previous=mode;if not (mode=='library' and m=='series') and not (mode=='series' and m=='library') then X.query='' end end
    if mode=='home' and m~='home' then X.home_last_sel=sel end
    local keep_home_sel=(m=='home' and X.home_last_sel) or nil
    X.collection_focus=nil;X.collection_focus_key=nil
    if mode=='music' and X.music_entry_layer then X.music_entry_layer(0) end
    X.open_pending=m~=mode and m~='clean' and m~='music' and X.motion_ms()>0
    X.music_fade_start=nil
    X.music_entering=m=='music' and mode~='music' and X.motion_ms()>0
    mode=m;if X.watch_keybindings then X.watch_keybindings() end;if X.update_library_right_binding then X.update_library_right_binding() end;X.invalidate();sel=keep_home_sel or 1;offset=0;opened=mp.get_time();last_input=opened;anim={};hits={};hover_id=nil;dirty=true
    if m=='clean' then collectgarbage('step',160) end
    if m=='settings' and not X.settings_tab_initialized then
        X.settings_tab_initialized=true
        for i,c in ipairs(cats) do
            if c.e==prefs.last_settings_tab then category=i;X.category_offset=math.max(0,i-X.settings_capacity(true));break end
        end
    end
    if m=='settings' and cats[category].e=='Typography' then X.scan_fonts(false) end
    if m=='settings' then local s=X.settings_positions[category] or {row=1,offset=0};settings_row=s.row;offset=s.offset;settings_focus=X.last_settings_focus or 'rows' end
    if m~='panel' then panel_pinned=false;X.drag=nil end
    if X.settings_history_keys then X.settings_history_keys() end
    X.apply_video_margins(m)
    if m~='panel' and X.timeline_hover_leave then X.timeline_hover_leave() end
    if m=='profiles' then X.profile_open() end
    if m=='music-visualizer' then X.visualizer_open() end
    if m=='music' then X.music_session=true;X.visualizer_apply() end
    mp.set_property('cursor-autohide',(m=='clean') and '1500' or 'no')
    if X.exit_scene and X.wake then X.wake() end
end
local collection_modes={['tag-editor']=true,home=true,profiles=true,shaders=true,playlist=true,['saved-playlists']=true,bookmarks=true,['online-media']=true,jams=true,['watch-together']=true,['watch-queue']=true,['watch-audio']=true,['watch-subtitles']=true,['watch-secondary']=true,['jam-switch']=true,['activity-log']=true,
    soulseek=true,['soulseek-folder']=true,['soulseek-downloads']=true,['soulseek-transfer']=true,
    ['soulseek-cancel-download']=true,['soulseek-share']=true,['soulseek-connection']=true,['soulseek-sign-out']=true,
    ['file-browser']=true}
local function same_collection_target(target)
    return target.id==X.collection_focus
        and (target.focus_key==nil or target.focus_key==X.collection_focus_key)
end
function X.collection_tab(step)
    if mode=='soulseek-sign-in' then X.soulseek_sign_in_tab(step);return true end
    if mode=='media-server-edit' then X.media_server_editor_tab(step);return true end
    local sharing=mode:match('^sharing')
    local saved_tracks=mode=='saved-tracks'
    local favorites=mode=='favorites'
    if mode~='global-search' and not saved_tracks and not favorites and not collection_modes[mode] and not sharing and not mode:match('^media%-server')
        and not (mode=='library' and X.browser.view=='servers') then return false end
    if X.editing or X.dialog or X.inline_setting or X.dropdown
        or (saved_tracks and X.track_drag) then return true end
    local actions={}
    for _,target in ipairs(hits) do
        local id=target.id
        if saved_tracks or favorites then
            -- Keep per-row actions out of the toolbar Tab order.
            local control=id:match('^soft%d+$')
                or (saved_tracks and (id:match('^pl%-act%-%d+$') or id:match('^pl%-util%-%d+$')))
                or (favorites and (id:match('^fav%-tab%-') or id:match('^fav%-view%-')
                    or id=='fav-search-input' or id=='fav-search-clear' or id=='fav-queue-all' or id=='fav-play-all'))
            if control and target.fn and target.x and target.y and (target.w or 0)>0 and (target.h or 0)>0
                and target.x<W and target.y<H and target.x+target.w>0 and target.y+target.h>0 then
                actions[#actions+1]=target
            end
        else
            local recent=mode=='home' and (id=='library' or id:match('^recent%-tab%-') or id:match('^recent%d+$'))
            local file=mode=='file-browser'
            local file_control=file and (id=='file-path' or id=='file-filter-input' or id=='file-filter-clear'
                or id:match('^fileloc%d+$') or id:match('^file%-crumb') or id:match('^file%-sort%-'))
            local visible=(recent or file) and target.fn and target.x and target.y
                and (target.w or 0)>0 and (target.h or 0)>0
                and target.x<W and target.y<H and target.x+target.w>0 and target.y+target.h>0
            if (recent or file_control) and visible then actions[#actions+1]=target end
            local online_action=mode=='online-media' and id:match('^online%-')
                and (not id:match('^online%-item%-') or id=='online-item-q-'..sel or id=='online-item-remove-'..sel)
            local global_header=mode=='global-search' and (id=='global-search-input' or id=='global-library' or id=='global-back')
                and target.fn and target.w>0 and target.h>0
            local folder_action=sharing and (id=='share-open' or id=='share-destination')
            if (mode=='tag-editor' and id=='tag-change-'..sel) or global_header or folder_action or id:match('^media%-action%-') or id==('media-row-edit-'..sel) or id==('media-row-queue-'..sel)
                or online_action or id:match('^soft%d+$') or id:match('^pl%-') or id:match('^saved%-action%d+$')
                or id:match('^bm%-') or id:match('^soulseek%-action%-') or id==('soulseek-row-action'..sel)
                or id=='bmren'..sel or id=='bmdel'..sel or (mode=='jams' or mode=='watch-together') and id:match('^jam%-') then
                -- At the drive list there is no folder to pin.
                if not file or (visible and (id~='soft4' or X.file_browser and X.file_browser.dir)) then
                    actions[#actions+1]=target
                end
            end
        end
    end
    table.sort(actions,function(a,b) return a.y==b.y and a.x<b.x or a.y<b.y end)
    local index=0
    for i,target in ipairs(actions) do if same_collection_target(target) then index=i;break end end
    local target=actions[(index+step)%(#actions+1)]
    X.collection_focus=target and target.id or nil
    X.collection_focus_key=target and target.focus_key or nil
    input_mode='keyboard';hover_id=nil;dirty=true
    return true
end
local dock_actions={
    ['panel-watch-together']=true,['panel-playlist']=true,['panel-bookmarks']=true,
    ['panel-settings']=true,['panel-top-menu']=true,['transport-prev']=true,
    ['transport-rew']=true,['transport-play']=true,['transport-ff']=true,['transport-next']=true,
    ['panel-audio']=true,['panel-subtitles']=true,['panel-chapters']=true,
    ['panel-fullscreen']=true,['panel-info']=true,['panel-bookmark-add']=true,
    ['panel-favorite']=true,['panel-close']=true,
}

local function dock_hits_valid()
    if mode~='panel' or X.editing or X.dialog or X.inline_setting or X.settings_search_edit
        or X.dropdown or X.library_popup or X.resize_until or perf_report then return false end
    local guest=X.watch_media and X.watch_media()
    return (guest and true or false)==X.panel_hit_guest
end

function X.playback_focus_tab(step)
    if not dock_hits_valid() then return end
    local actions={}
    for _,target in ipairs(hits) do
        if dock_actions[target.id] and target.fn then actions[#actions+1]=target end
    end
    if #actions==0 then return end
    table.sort(actions,function(a,b)
        return a.y==b.y and a.x<b.x or a.y<b.y
    end)
    local index=step<0 and 1 or 0
    for i,target in ipairs(actions) do if target.id==X.collection_focus then index=i;break end end
    X.collection_focus=actions[(index+step-1)%#actions+1].id
    input_mode='keyboard';hover_id=nil;dirty=true
end

local function activate_dock_focus()
    -- Do not invoke a hit that is being replaced by a resize or state change.
    if dirty or not dock_hits_valid() then return end
    for _,target in ipairs(hits) do
        if target.id==X.collection_focus and dock_actions[target.id] and target.fn then
            X.sound();target.fn();return
        end
    end
    X.collection_focus=nil;dirty=true
end

activate=function()
    if X.context_activate and X.context_activate() then return end
    if X.dropdown then
        local items=X.dropdown.items or {}
        local idx=clamp(X.dropdown.sel or 1,1,math.max(1,#items))
        local it=items[idx];X.dropdown=nil;dirty=true
        if it and it.fn then X.sound();it.fn() end
        return
    end
    if X.library_popup then
        local rows=X.library_popup.rows or {}
        local idx=clamp(X.library_popup.sel or 1,1,math.max(1,#rows))
        local r=rows[idx];X.library_popup=nil;dirty=true
        if r and r.fn then r.fn() end
        return
    end
    if mode=='panel' and X.collection_focus then
        activate_dock_focus();return
    end
    -- A confirming key press must not acknowledge or re-trigger an in-progress update.
    if mode=='update-confirm' and sel==3 and X.update_primary_busy() then return end
    X.sound()
    if X.collection_focus then
        for _,target in ipairs(hits) do if same_collection_target(target) then target.fn();return end end
        X.collection_focus=nil;X.collection_focus_key=nil
        return
    end
    if mode=='music' and X.music_queue_focus then X.music_queue_activate()
    elseif mode=='music' and X.jam_music_media() then
        if X.jam_can_control(X.jam_room()) then X.jam_control('toggle') else X.jam_open() end
    elseif mode=='equalizer' then prefs.eq_enabled=prefs.eq_enabled=='yes' and 'no' or 'yes';X.apply_eq();save_prefs()
    elseif mode=='profiles' then X.profile_activate()
    elseif mode=='music-visualizer' then X.visualizer_select(sel)
    elseif mode=='home' then
        X.home_last_sel=sel
        if menu[sel] then menu[sel][5]() end
    elseif mode=='settings' then if settings_focus=='categories' then select_cat(category) else local r=cats[category].rows[settings_row];if r then X.setting_select(r) end end
    elseif mode=='font-preview' then X.apply_font()
    elseif mode=='setting-info' then back()
    elseif mode=='palette-color' then X.palette_commit()
    elseif mode=='library' and X.browser.focus=='nav' then X.nav_to(X.browser.nav)
    elseif mode=='library' and X.library_find_soulseek() then return
    elseif mode=='online-input' then X.url_focus()
    elseif mode=='guide-detail' then X.guide_turn(1)
    elseif (mode=='history' and X.history_remove_mode) or (mode=='playlist' and X.playlist_remove_mode) then
        for _,target in ipairs(hits) do
            if target.id=='del'..sel then target.fn();break end
        end
    elseif mode=='soulseek' and X.list_length()==0 and X.soulseek.configured then X.soulseek_search_prompt()
    elseif list_names[mode] then local r=get_list(sel,sel)[sel];if r and r.fn then r.fn() end
    elseif mode=='confirm' then if sel==2 then clear_history() else back() end
    elseif mode=='update-confirm' then if sel==3 then X.update_install() elseif sel==2 and X.open_release_page then X.open_release_page() else back() end
    else X.transport_command('cycle pause') end
end
function move(dir)
    if X.context_move and X.context_move(dir) then return end
    input_mode='keyboard';hover_id=nil
    if X.dropdown then
        local d=X.dropdown;local items=d.items or {};local vis=d.vis or math.min(#items,8)
        if #items>0 and (dir=='up' or dir=='down') then
            d.sel=clamp((d.sel or 1)+(dir=='up' and -1 or 1),1,#items)
            if d.sel<=d.offset then d.offset=d.sel-1 elseif d.sel>d.offset+vis then d.offset=d.sel-vis end
            dirty=true
        else
            X.dropdown=nil;dirty=true
        end
        return
    end
    if X.library_popup then
        local popup=X.library_popup
        local count=#(popup.rows or {})
        if count==0 then X.library_popup=nil;dirty=true;return end
        local cols=X.library_popup_columns(count)
        local i=clamp(popup.sel or 1,1,count)
        local col=(i-1)%cols
        if dir=='up' and i>cols then i=i-cols
        elseif dir=='down' and math.floor((i-1)/cols)<math.floor((count-1)/cols) then i=math.min(i+cols,count)
        elseif dir=='left' and col>0 then i=i-1
        elseif dir=='right' and col+1<cols and i<count then i=i+1 end
        popup.sel=i;dirty=true
        return
    end
    if mode=='sharing-settings' and X.sharing_grid and not X.collection_focus then
        -- Move to the nearest row center across five permissions and three download controls.
        if (dir=='left' and sel>5) or (dir=='right' and sel<=5) then
            sel=dir=='left' and math.floor((sel-5.5)*5/3)+1 or math.floor((sel-.5)*3/5)+6
            last_input=mp.get_time();dirty=true;X.sound();return
        end
    end
    -- The wide lobby cards are side by side. Portrait still uses up/down.
    if not X.collection_focus and mode=='sharing' and not X.portrait_layout
        and ((dir=='right' and sel==1) or (dir=='left' and sel==2)) then
        sel=3-sel;last_input=mp.get_time();dirty=true;X.sound();return
    end
    if not X.collection_focus and (mode=='activity-log' or mode:match('^sharing'))
        and (dir=='left' or dir=='right') then
        X.collection_tab(dir=='left' and -1 or 1);return
    end
    if X.collection_focus and mode~='panel' then
        if dir=='left' or dir=='right' then X.collection_tab(dir=='left' and -1 or 1);return end
        X.collection_focus=nil
    end
    if mode~='clean' and mode~='panel' then X.sound() end
    last_input=mp.get_time();dirty=true
    if mode=='equalizer' then
        if dir=='left' or dir=='right' then X.eq_band=clamp(X.eq_band+(dir=='left' and -1 or 1),1,10)
        else X.eq_adjust(X.eq_band,dir=='up' and 1 or -1) end
    elseif mode=='profiles' then X.profile_move(dir)
    elseif mode=='music-visualizer' then X.visualizer_move(dir)
    elseif mode=='guide-detail' then X.guide_turn((dir=='up' or dir=='left') and -1 or 1)
    elseif mode=='palette-color' then X.palette_adjust(dir)
    elseif mode=='home' then
        local d=({left=-1,right=1,up=-3,down=3})[dir];sel=(sel-1+d)%#menu+1
        X.home_last_sel=sel
    elseif mode=='global-search' and dir=='up' and sel==1 then X.global_search_prompt()
    elseif mode=='setting-search' then local rows=X.setting_search_rows();local count=X.settings_capacity();local d=({left=-count,right=count,up=-1,down=1})[dir];sel=clamp(sel+d,1,math.max(1,#rows));X.scroll_selection(#rows,count)
    elseif mode=='font-preview' then X.font_direction(dir)
    elseif mode=='setting-info' then X.info_turn((dir=='left' or dir=='up') and -1 or 1)
    elseif mode=='settings' then local rows=cats[category].rows
        if settings_focus=='categories' then
            if dir=='up' or dir=='down' then X.settings_category(clamp(category+(dir=='up' and -1 or 1),1,#cats),'categories')
            elseif dir=='right' then settings_focus='rows';rowpage(rows) else back() end
        elseif dir=='up' or dir=='down' then settings_row=clamp(settings_row+(dir=='up' and -1 or 1),1,#rows);rowpage(rows)
        else local r=rows[settings_row];if r and r.k then change(r,dir=='left' and -1 or 1) elseif dir=='left' then settings_focus='categories' end end
    elseif mode=='library' then
        local b=X.browser
        if b.focus=='nav' then
            if dir=='up' then b.nav=math.max(1,b.nav-1) elseif dir=='down' then b.nav=math.min(#X.nav,b.nav+1) elseif dir=='right' then X.nav_to(b.nav) else X.browser_back() end
            X.reveal_library_nav(b.nav)
        elseif b.view=='servers' then
            if dir=='left' then b.focus='nav'
            elseif dir=='right' then activate()
            else
                local rows=#X.library_rows()
                sel=clamp(sel+(dir=='up' and -1 or 1),1,math.max(1,rows))
                X.scroll_selection(rows,X.list_geometry and X.list_geometry.count or 1)
            end
        elseif X.coverflow_view() then
            if dir=='up' then b.focus='nav' elseif dir=='down' then activate() else local n=#X.library_rows();sel=clamp(sel+(dir=='left' and -1 or 1),1,math.max(1,n));X.scroll_selection(n,X.library_capacity(),1) end
        elseif X.card_view() then
            local count=#X.library_rows();local cols=X.library_step();local delta=({left=-1,right=1,up=-cols,down=cols})[dir]
            if dir=='left' and (sel-1)%cols==0 then b.focus='nav' else sel=clamp(sel+delta,1,math.max(1,count));X.scroll_selection(math.max(1,count),X.list_capacity(),X.list_step()) end
        elseif dir=='left' then b.focus='nav'
        elseif dir=='right' then activate()
        else local data=X.library_rows();sel=clamp(sel+(dir=='up' and -1 or 1),1,math.max(1,#data));X.scroll_selection(math.max(1,#data),X.list_capacity(),X.list_step()) end
    elseif mode=='confirm' or mode=='online-clear' then sel=3-sel
    elseif mode=='sync-confirm' and (dir=='left' or dir=='right') then sel=dir=='left' and 1 or 2
    elseif mode=='sync-resume' then sel=clamp(sel+((dir=='left' or dir=='up') and -1 or 1),1,3)
    elseif mode=='update-confirm' then
        local last=X.update_primary_busy() and 2 or 3
        sel=clamp((sel or last)+(dir=='left' and -1 or dir=='right' and 1 or 0),1,last)
    elseif mode=='saved-options' then
        if dir=='left' and sel%2==0 then sel=sel-1
        elseif dir=='right' and sel%2==1 then sel=sel+1
        elseif dir=='up' and sel>2 then sel=sel-2
        elseif dir=='down' and sel<=2 then sel=sel+2 end
    elseif list_names[mode] and X.list_geometry and X.list_geometry.mode==mode and X.list_geometry.columns then
        local g=X.list_geometry
        local min_sel=g.min_sel or 1
        local total=math.max(min_sel,X.list_length())
        local cols=g.columns
        local delta=({left=-1,right=1,up=-cols,down=cols})[dir]
        sel=clamp(sel+delta,min_sel,total)
        X.scroll_selection(total,g.count,X.list_step())
    elseif mode=='language-priority' then X.language_priority_move(dir)
    elseif list_names[mode] then
        local g=X.list_geometry
        local min_sel=g and g.mode==mode and g.min_sel or 1
        local total=math.max(min_sel,X.list_length())
        local count=X.list_capacity()
        local delta=({left=-count,right=count,up=-1,down=1})[dir]
        sel=clamp(sel+delta,min_sel,total)
        X.scroll_selection(total,count,X.list_step())
    elseif mode=='music' and (dir=='up' or dir=='down') and X.music_lyrics_focused() then
        X.music_lyric_scroll(dir=='up' and -1 or 1)
    elseif mode=='music' and X.music_queue_focus and (dir=='up' or dir=='down') then X.music_queue_key(dir=='up' and -1 or 1)
    elseif mode=='music' and X.jam_music_media() then
        if dir=='up' or dir=='down' then mp.commandv('add','volume',tostring((dir=='down' and -1 or 1)*(tonumber(prefs.volume_step) or 2))) end
    elseif mode=='clean' or mode=='panel' or mode=='music' then if dir=='left' or dir=='right' then local seconds=(dir=='left' and -1 or 1)*(tonumber(prefs.seek) or 5);if not (X.watch_command and X.watch_command('seek-relative',seconds)) then mp.commandv('seek',tostring(seconds)) end else mp.commandv('add','volume',tostring((dir=='down' and -1 or 1)*(tonumber(prefs.volume_step) or 2))) end end
end
