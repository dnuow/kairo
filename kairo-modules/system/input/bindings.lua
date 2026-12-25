local actions={}
local function bind(k,f)
    actions[k]=function(...)
        if perf then perf.input_at=mp.get_time() end
        X.wake();return f(...)
    end
    mp.add_key_binding(nil,k,actions[k])
end
mp.add_key_binding("F9","ui-performance",perf_toggle)
mp.add_key_binding('Ctrl+l','library',function()
    if mode=='file-browser' then X.file_browser_go() else X.open_library() end
end)
bind('search',X.search)
function X.settings_history_keys()
    local active=mode=='settings' or mode=='setting-search' or mode=='palette' or mode=='palette-presets' or mode=='setting-values'
    if active==X.settings_history_active then return end;X.settings_history_active=active
    if active then
        mp.add_key_binding('Ctrl+z','settings-undo',function() if not X.editing and not X.dialog and not X.settings_search_edit then X.setting_undo(false) end end)
        mp.add_key_binding('Ctrl+y','settings-redo',function() if not X.editing and not X.dialog and not X.settings_search_edit then X.setting_undo(true) end end)
        mp.add_key_binding('Ctrl+Shift+z','settings-redo-alt',function() if not X.editing and not X.dialog and not X.settings_search_edit then X.setting_undo(true) end end)
    else for _,id in ipairs({'settings-undo','settings-redo','settings-redo-alt'}) do mp.remove_key_binding(id) end end
end
mp.add_key_binding('Ctrl+f','settings-search',function()
    if X.editing or X.dialog or perf_report or X.context_popup or X.dropdown or X.library_popup then return end
    if mode=='font-preview' then X.font_search()
    elseif mode=='settings' or mode=='setting-search' then X.begin_settings_search()
    elseif mode=='soulseek' then X.soulseek_search_prompt() end
end)
mp.add_key_binding('Ctrl+k','global-search',function() if not X.editing and not X.dialog and not X.settings_search_edit then X.global_search_open() end end)
mp.add_key_binding('Ctrl+Shift+r','reset-category',function() if mode=='settings' and not X.editing and not X.dialog then X.request_category_reset() end end)
mp.add_key_binding('F4','setting-information',function() if mode=='settings' then local r=cats[category].rows[settings_row];if r then X.setting_info(r) end elseif mode=='setting-search' then local r=X.setting_search_rows()[sel];if r then X.setting_info(r.spec) end end end)
mp.add_key_binding('Ctrl+Shift+f','clear-search',X.clear_active_search)
bind('menu',function() if mode=='library' then X.context_open() elseif mode=='home' then close_ui() else home() end end)
bind('history',function() set_mode('history') end);mp.add_key_binding('Ctrl+,','settings',function() X.wake();set_mode('settings') end);bind('help',function() X.guide_open() end);bind('open',function() open_media() end);bind('url',function() X.online_prompt(false) end)
for _,v in ipairs({'playlist','subtitles','audio'}) do local m=v;bind(m,function() set_mode(m) end) end
bind('panel',function() if X.context_move and X.context_move('down') then return end;if X.editing or X.dialog or perf_report or X.dropdown or X.library_popup then return end;input_mode='keyboard';hover_id=nil;if X.collection_tab(1) then return elseif mode=='global-search' then X.global_search_prompt() elseif mode=='online-media' then X.online_deck_focus() elseif mode=='setting-search' then X.settings_search_focus() elseif mode=='settings' then settings_focus=settings_focus=='rows' and 'categories' or 'rows';dirty=true elseif mode=='library' then X.browser.focus=X.browser.focus=='nav' and 'content' or 'nav';dirty=true elseif mode=='music' then X.music_focus_queue() elseif idle() then home() elseif mode=='panel' then set_mode('clean') else set_mode('panel');panel_pinned=true end end)
mp.add_key_binding('Shift+TAB','collection-actions-back',function() if X.context_move and X.context_move('up') then return end;if X.editing or X.dialog or perf_report or X.dropdown or X.library_popup then return end;if X.collection_tab(-1) then X.wake() end end)
local function focus_playback_actions(step)
    if mode=='panel' then X.wake();X.playback_focus_tab(step) end
end
mp.add_key_binding('Ctrl+TAB','playback-focus-next',function() focus_playback_actions(1) end)
mp.add_key_binding('Ctrl+Shift+TAB','playback-focus-previous',function() focus_playback_actions(-1) end)
bind('back',function()
    if X.context_close and X.context_close() then return end
    if X.cancel_file_drag and X.cancel_file_drag() then return end
    if X.editing or X.dialog or (mode=='soulseek' and X.soulseek_cancel_search_edit()) then return end
    if perf_report then perf_report=nil;dirty=true else back() end
end)
bind('enter',function() if X.editing or X.dialog then return end;if perf_report then perf_report=nil;dirty=true else input_mode='keyboard';hover_id=nil;activate() end end)
for _,v in ipairs({'left','right','up','down'}) do local d=v;bind(d,function() if not perf_report and not X.editing and not X.dialog then move(d) end end) end
bind('wheel-up',function() X.wheel(-1) end);bind('wheel-down',function() X.wheel(1) end)
bind('fullscreen',function() X.toggle_fullscreen() end)
bind('capture',X.capture_media)
mp.add_key_binding('Ctrl+r','record-clip',function() if not X.editing and not X.dialog and not X.settings_search_edit then X.wake();X.record_toggle() end end)
mp.add_key_binding('l','ab-loop',function() if not X.editing and not X.dialog and not X.settings_search_edit then X.wake();X.ab_loop_toggle() end end)
mp.add_key_binding('Ctrl+i','media-info',function() if not X.editing and not X.dialog and not X.settings_search_edit then X.wake();set_mode('media-info') end end)
mp.add_key_binding('Ctrl+b','compare-processing',X.compare_toggle)
mp.add_key_binding('Ctrl+e','equalizer',function() set_mode('equalizer') end)
mp.add_key_binding('Ctrl+Shift+p','profiles',function() set_mode('profiles') end)
mp.add_key_binding('Ctrl+m','music',X.music_open)
for _,binding in ipairs({{'Ctrl+DEL','clear'},{'Alt+UP','up'},{'Alt+DOWN','down'}}) do
    local action=binding[2]
    mp.add_key_binding(binding[1],'music-queue-'..action,function() X.music_queue_edit(action) end)
end
function X.open_matrix()
    X.text_entry=nil
    X.music_visualizer_full=nil
    perf_report=nil
    home()
    input_mode='keyboard';hover_id=nil
    sel=1;offset=0;X.home_last_sel=1
    dirty=true
end
bind('home-key',X.open_matrix)

-- Use the same navigation, room permissions and focus handling as the keyboard.
-- Ordinary bindings leave explicit input.conf overrides in control.
local function pad(key,action,edit_key,repeatable)
    mp.add_key_binding('GAMEPAD_'..key,'gamepad-'..key,function()
        if X.dialog or X.editing then return end
        if X.settings_search_edit or X.inline_setting then
            -- Inline fields own temporary forced bindings, including Esc cleanup.
            if edit_key then mp.commandv('keypress',edit_key) end
            return
        end
        if (X.dropdown or X.library_popup or perf_report) and not edit_key then return end
        input_mode='keyboard';hover_id=nil;last_input=mp.get_time()
        action()
    end,repeatable and {repeatable=true} or nil)
end
for _,dir in ipairs({'up','down','left','right'}) do
    pad('DPAD_'..dir:upper(),actions[dir],dir:upper(),true)
    pad('LEFT_STICK_'..dir:upper(),actions[dir],dir:upper(),true)
end
pad('ACTION_DOWN',actions.enter,'ENTER')
pad('ACTION_RIGHT',actions.back,'ESC')
pad('BACK',actions.back,'ESC')
pad('ACTION_UP',actions.panel)
pad('ACTION_LEFT',function()
    if mode=='library' then actions.menu()
    elseif mode=='home' then X.wake();X.share_open()
    elseif mode=='clean' or mode=='panel' or mode=='music' then actions.fullscreen() end
end)
local function pad_home()
    if mode=='home' then actions.back() else actions['home-key']() end
end
pad('START',pad_home)
pad('MENU',pad_home)
pad('LEFT_SHOULDER',function() X.wake();X.collection_tab(-1) end)
pad('RIGHT_SHOULDER',function() X.wake();X.collection_tab(1) end)
bind('end-key',function() if X.editing or X.dialog or perf_report or X.context_popup or X.dropdown or X.library_popup then return end;input_mode='keyboard';hover_id=nil;if mode=='settings' then if settings_focus=='categories' then X.settings_category(#cats,'categories') else settings_row=#cats[category].rows;rowpage(cats[category].rows) end;dirty=true elseif list_names[mode] then local g=X.list_geometry;local total=math.max(1,X.list_length());sel=math.max(g and g.mode==mode and g.min_sel or 1,total);X.scroll_selection(total,X.list_capacity(),X.list_step());dirty=true elseif mode=='home' then sel=#menu;dirty=true elseif mode=='clean' or mode=='panel' or mode=='music' or (type(mode)=='string' and mode:match('^watch%-')) then local room,_,_,duration=X.watch_media();if room then X.watch_command('seek',duration or 0) else mp.commandv('seek','100','absolute-percent') end end end)
local flow_hold
local function stop_flow_hold()
    if flow_hold then flow_hold:kill();flow_hold=nil end
end
local function repeat_flow(id)
    local function step()
        if mode~='library' or not X.coverflow_view() or X.dropdown or X.dialog or X.tray_hidden then stop_flow_hold();return end
        local p=mp.get_property_native('mouse-pos')
        local sw,sh=mp.get_osd_size()
        local b=p and p.x and p.y and sw and sw>0 and sh>0 and X.pointer_target(p.x*W/sw,p.y*H/sh)
        if not b or b.id~=id then stop_flow_hold();return end
        b.fn();dirty=true;X.wake()
        flow_hold=mp.add_timeout(.135,step)
    end
    flow_hold=mp.add_timeout(.36,step)
end
mp.add_key_binding(nil,'click',function(e)
    stop_flow_hold()
    X.wake()
    e=e or {event='press'};last_input=mp.get_time()
    local p=mp.get_property_native('mouse-pos');local sw,sh=mp.get_osd_size()
    if X.export_drag and (e.event=='up' or e.canceled) then
        local d=X.export_drag;X.export_drag=nil
        if not e.canceled and d.mode==mode and p and p.hover~=false and p.x and p.y
            and sw and sw>0 and sh and sh>0 and math.abs(p.x-d.x)<6 and math.abs(p.y-d.y)<6 then
            local x,y=p.x*W/sw,p.y*H/sh
            local target=X.pointer_target(x,y)
            if target and target.id==d.button.id then
                if not X.settings_search_edit then X.sound() end
                d.button.fn(x,y)
            end
        end
        dirty=true;return
    end
    if X.track_drag and (e.event=='up' or e.canceled) then
        local d=X.track_drag
        if not e.canceled and p and p.hover~=false and p.x and p.y and sw and sh and sw>0 and sh>0 then
            X.track_drag_update(p.x*W/sw,p.y*H/sh,false)
            if d.target and d.target~=d.from and d.row.move(d.target) then
                X.track_drop=d
                mp.add_timeout(.65,function()
                    if X.track_drop==d then X.track_drop=nil;dirty=true;X.wake() end
                end)
            end
        end
        X.track_drag=nil;dirty=true;return
    end
    if X.music_queue_drag and (e.event=='up' or e.canceled) then
        if not e.canceled and p and p.x and p.y and sw and sh and sw>0 and sh>0 then X.music_queue_drop(p.x*W/sw,p.y*H/sh)
        else X.music_queue_drag=nil end
        dirty=true;return
    end
    if X.palette_drag and (e.event=='up' or e.canceled) then if not e.canceled and p and p.x and p.y and sw and sh and sw>0 and sh>0 then X.palette_pointer(X.palette_drag,p.x*W/sw,p.y*H/sh) end;X.palette_drag=nil;dirty=true;return end
    if X.control_drag and (e.event=='up' or e.canceled) then if not e.canceled and p and p.x and sw and sw>0 then X.control_set(X.control_drag,p.x*W/sw) end;X.control_drag=nil;save_prefs();dirty=true;return end
    if X.eq_drag and (e.event=='up' or e.canceled) then if not e.canceled and p and p.y and sh and sh>0 then X.eq_pointer(X.eq_drag,p.y*H/sh) end;X.eq_drag=nil;X.eq_flush();dirty=true;return end
    if X.scroll_drag and (e.event=='up' or e.canceled) then if not e.canceled and p and p.y and sh and sh>0 then X.scroll_drag_to(p.y*H/sh) end;X.scroll_drag=nil;dirty=true;return end
    if X.drag and (e.event=='up' or e.canceled) then
        if p and p.x and sw and sw>0 and not e.canceled then X.seek_at(p.x*W/sw,true) end
        if e.canceled then
            if X.seek_cancel_pending then X.seek_cancel_pending() end
        end
        X.drag=nil;X.seek_preview=nil;dirty=true;return
    end
    if e.event~='down' and e.event~='press' then return end
    if not p or not p.x or not sw or sw<=0 or not sh or sh<=0 then return end
    if e.canceled or X.editing or X.dialog then return end
    if sw~=X.osd_w or sh~=X.osd_h then X.resize_check(sw,sh,mp.get_time());render(mp.get_time(),sw,sh);return end
    local x,y=p.x*W/sw,p.y*H/sh
    if X.context_click and X.context_click(x,y) then return end
    input_mode='mouse';hover_id=nil;X.collection_focus=nil
    local b=X.pointer_target(x,y)
    if b then
        hover_id=b.id;X.pressed_control={id=b.id,mode=mode,time=mp.get_time()};if b.index and (list_names[mode] or mode=='home') then sel=b.index end
        if e.event=='down' and (b.id=='flow-prev' or b.id=='flow-next') then repeat_flow(b.id) end
        if e.event=='down' and X.arm_file_drag and X.arm_file_drag(b,p) then dirty=true;return end
        if mode=='palette-color' and (b.id=='palette-sv' or b.id=='palette-hue') and e.event=='down' then X.palette_drag=b.id;X.palette_pointer(b.id,x,y)
        elseif (b.id=='volume-control' or b.id=='speed-control') and e.event=='down' then X.control_drag=b.id;X.control_set(b.id,x)
        elseif mode=='equalizer' and b.id:match('^eq(%d+)$') and e.event=='down' then
            local band=tonumber(b.id:match('^eq(%d+)$'))
            X.eq_drag=band;X.eq_pointer(band,y)
        elseif X.scrollbars[b.id] and e.event=='down' then
            local g=X.scrollbars[b.id]
            if g.total>g.count and g.h>g.thumb then
                local top=g.y+(g.h-g.thumb)*g.position/(g.total-g.count)
                X.scroll_drag=g;g.anchor=y>=top and y<=top+g.thumb and y-top or g.thumb/2;X.scroll_drag_to(y)
            end
        elseif b.id=='seek' and e.event=='down' and X.seek_geometry and X.seek_geometry.duration>0 then X.drag=true;X.seek_at(x,false)
        elseif b.id:match('^plgrip%d+$') or b.id:match('^music%-track%d+%-drag$') then if e.event=='down' then b.fn(x,y) end
        else if not X.settings_search_edit then X.sound() end;b.fn(x,y) end
        dirty=true;return
    end
    if not perf_report and mode=='clean' and not idle() then set_mode('panel');panel_pinned=true end
    dirty=true
end,{complex=true})
mp.add_key_binding('Alt+LEFT','library-back',function() if X.context_close then X.context_close() end;X.dropdown=nil;X.library_popup=nil;X.scroll_drag=nil;if mode=='library' then X.browser_back() else back() end end)
mp.add_key_binding('Ctrl+d','favorite',function() if X.settings_search_edit or X.editing or X.dialog then return end;if mode=='library' then local v=X.library_rows()[sel];X.favorite(v and v.path) else X.favorite_current() end end)
mp.add_key_binding('Ctrl+Shift+l','manage-library',function() X.open_library();X.nav_to(X.nav_index('manage')) end)
mp.add_key_binding('Ctrl+w','close-media',X.close_media)
mp.add_key_binding('MBTN_BACK','mouse-back-nav',X.mouse_back)
-- Older packaged input.conf points the physical right button at mouse-back.
-- Keep that alias contextual and leave the actual Back mouse button alone.
mp.add_key_binding(nil,'mouse-back',X.mouse_context)
-- mpv's default side button and horizontal wheel navigate the playing file.
-- A menu consumes those gestures so browsing cannot skip or seek behind it.
for _,binding in ipairs({
    {'MBTN_FORWARD','mouse-forward','playlist-next'},
    {'WHEEL_LEFT','wheel-left','seek','-10'},
    {'WHEEL_RIGHT','wheel-right','seek','10'},
}) do
    mp.add_key_binding(binding[1],binding[2],function()
        if mode=='clean' or mode=='panel' or mode=='music' then
            if binding[4] then if not (X.watch_command and X.watch_command('seek-relative',tonumber(binding[4]))) then mp.commandv(binding[3],binding[4]) end
            elseif not (X.watch_command and X.watch_command('next')) then mp.commandv(binding[3]) end
        end
    end)
end
function X.sync_mark_key()
    local active=mode=='library' and X.mark_count>0 and X.browser.focus=='content' and not X.library_popup and not X.inline_setting and not X.editing and not X.dialog
    if (active==true)==(X.mark_key_bound==true) then return end
    X.mark_key_bound=active
    if active then
        mp.add_forced_key_binding('SPACE','mark-library-file',function()
            if mode~='library' or X.inline_setting or X.editing or X.dialog then return end
            local row=X.library_rows()[sel]
            if row and row.path then X.toggle_reload_mark(row.path);X.sync_mark_key() end
        end)
    else
        mp.remove_key_binding('mark-library-file')
    end
end
function X.update_library_right_binding()
    X.sync_mark_key()
    if X.library_right_bound then
        X.library_right_bound=false
        mp.remove_key_binding('library-ignore-right')
    end
end
mp.add_key_binding('MBTN_RIGHT','right-context',X.mouse_context)
mp.add_key_binding('Alt+MBTN_RIGHT','right-actions',function() X.mouse_context(true) end)
mp.add_key_binding(nil,'right-back',X.mouse_context)
mp.add_key_binding(nil,'double-click',function()
    if mode~='clean' and mode~='panel' then return end
    if mode=='panel' then
        local p=mp.get_property_native('mouse-pos');local sw,sh=mp.get_osd_size()
        if p and p.x and p.y and sw and sh and sw>0 and sh>0 then
            local x,y=p.x*W/sw,p.y*H/sh
            if X.playback_pointer_zone and X.playback_pointer_zone(x,y) then return end
            if X.pointer_target(x,y) then return end
        end
    end
    X.toggle_fullscreen()
end)
mp.add_key_binding('PGUP','page-up',function() if X.editing or X.dialog or perf_report or X.context_popup or X.dropdown or X.library_popup then return end;input_mode='keyboard';hover_id=nil;if mode=='font-preview' then X.font_page(-1) elseif mode=='settings' then if settings_focus=='categories' then X.settings_category(category-X.settings_capacity(true),'categories') else settings_row=math.max(1,settings_row-X.settings_capacity());rowpage(cats[category].rows) end;dirty=true elseif list_names[mode] then local g=X.list_geometry;local min_sel=g and g.mode==mode and g.min_sel or 1;local count=X.list_capacity();sel=math.max(min_sel,sel-count);X.scroll_selection(math.max(min_sel,X.list_length()),count,X.list_step());dirty=true elseif (mode=='clean' or mode=='panel' or mode=='music' or (type(mode)=='string' and mode:match('^watch%-'))) and not (X.watch_command and X.watch_command('chapter',-1)) then mp.commandv('add','chapter','-1') end end)
mp.add_key_binding('PGDWN','page-down',function() if X.editing or X.dialog or perf_report or X.context_popup or X.dropdown or X.library_popup then return end;input_mode='keyboard';hover_id=nil;if mode=='font-preview' then X.font_page(1) elseif mode=='settings' then if settings_focus=='categories' then X.settings_category(category+X.settings_capacity(true),'categories') else settings_row=math.min(#cats[category].rows,settings_row+X.settings_capacity());rowpage(cats[category].rows) end;dirty=true elseif list_names[mode] then local g=X.list_geometry;local min_sel=g and g.mode==mode and g.min_sel or 1;local count=X.list_capacity();local total=math.max(min_sel,X.list_length());sel=math.min(total,math.max(min_sel,sel+count));X.scroll_selection(total,count,X.list_step());dirty=true elseif (mode=='clean' or mode=='panel' or mode=='music' or (type(mode)=='string' and mode:match('^watch%-'))) and not (X.watch_command and X.watch_command('chapter',1)) then mp.commandv('add','chapter','1') end end)

mp.add_key_binding("Ctrl+Shift+b","bookmarks",function() if not X.editing and not X.dialog and not X.settings_search_edit and not perf_report then X.bookmark_open() end end)
mp.add_key_binding('DEL','history-remove-item',function()
    if X.context_popup or X.dropdown or X.library_popup or perf_report or X.editing or X.dialog or X.settings_search_edit then return end
    if mode=='music' then X.music_queue_edit('remove');return end
    local row=get_list(sel,sel)[sel]
    if mode=='online-media' and row then X.online_remove(row.url)
    elseif mode=='history' and row and row.history_item then X.history_remove(row.history_item)
    elseif mode=='playlist' and row and row.playlist_index~=nil then X.playlist_remove(row.playlist_index) end
end)
mp.add_key_binding("Ctrl+Alt+b","add-bookmark",function() if not X.editing and not X.dialog and not X.settings_search_edit and not X.context_popup and not X.dropdown and not perf_report then X.bookmark_prompt() end end)
