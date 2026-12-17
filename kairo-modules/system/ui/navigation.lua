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
    if X.wake then X.wake() end
    if X.dropdown then X.dropdown=nil;dirty=true;return end
    if mode=='text-entry' then X.text_entry_cancel();return end
    if mode=='online-input' then X.url_cancel();return end
    if mode=='soulseek-sign-in' then back();return end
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
