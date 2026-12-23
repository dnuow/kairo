local windows=package.config:sub(1,1)=='\\'
local executable=path('~~/kairo-modules/system/assets/kairo-tray.exe')
-- The shortcut is the setting. Query it lazily, never on normal playback.
local startup,busy,failed
local function update_startup(toggle)
    if busy or not windows then return end
    local code=[[
$ErrorActionPreference='Stop'
$link=Join-Path ([Environment]::GetFolderPath('Startup')) 'KAIRO - Tray.lnk'
]]
    if toggle then
        if startup==nil then return end
        if startup then
            code=code..[[if(Test-Path -LiteralPath $link){Remove-Item -LiteralPath $link}
]]
        else
            local binary=(read(path('~~/kairo-runtime.json')) or {}).mpv
            if not binary or not utils.file_info(binary) or not utils.file_info(executable) then
                toast(X.ui_text('KAIRO runtime is unavailable'));return
            end
            local config=path('~~/scripts/kairo.lua'):gsub('[/\\]scripts[/\\]kairo%.lua$','')
            local args='--config-dir="'..config..'" --idle=yes --force-window=immediate --window-minimized=yes --script-opts-append=kairo-start-tray=yes'
            code=code..'$bin='..X.psquote(binary)..'\n$argsText='..X.psquote(args)..'\n$icon='..X.psquote(path('~~/kairo.ico'))..'\n'..[[
$shortcut=(New-Object -ComObject WScript.Shell).CreateShortcut($link)
$shortcut.TargetPath=$bin
$shortcut.WorkingDirectory=Split-Path -Parent $bin
$shortcut.Arguments=$argsText
$shortcut.IconLocation=$icon+',0'
$shortcut.WindowStyle=7
$shortcut.Save()
]]
        end
    end
    busy=true
    X.ps(code.."if(Test-Path -LiteralPath $link){'yes'}else{'no'}",function(ok,result)
        busy=false
        local state=result:match('^%s*(%a+)%s*$')
        if ok and (state=='yes' or state=='no') then
            startup=state=='yes';failed=false
        else
            startup=nil;failed=true
            toast(X.ui_text('Could not access the Windows Startup folder'))
        end
        dirty=true;X.wake()
    end)
end
function X.startup_label()
    if startup==nil and not busy and not failed then update_startup(false) end
    if busy then return '...' end
    if failed then return X.ui_text('Retry') end
    return startup and X.language_text('無効にする','Disable') or X.language_text('有効にする','Enable')
end
function X.startup_toggle() update_startup(not failed) end

if windows and mp.get_property_native then
    local opts=mp.get_property_native('script-opts')
    if type(opts)=='table' and opts['kairo-start-tray']=='yes' then
        local tries=0
        local function start_hidden()
            if X.quitting or X.tray_session then return end
            tries=tries+1
            if not mp.get_property_native('window-id') and tries<25 then
                mp.add_timeout(.1,start_hidden)
            elseif not X.tray_start() then mp.set_property_native('window-minimized',false) end
        end
        mp.add_timeout(.15,start_hidden)
    end
end

-- Suspend only the UI. Playback, the room clock and tray commands stay live.
local function suspend_ui()
    X.cancel_drag()
    X.pointer_sample=nil;hover_id=nil
    if X.suspend_card_hover then X.suspend_card_hover() end
    X.abort_thumbnail()
    X.clear_images()
    X.reset_osd_overlay()
    X.exit_scene=nil;hits={};anim={};active_animation=false
    X.timeline_anchor=nil;X.timeline_visual=nil
    X.trim_memory(true)
end
local function poll(s,finishing)
    local f=io.open(s.mail,'rb');if not f then return end
    f:seek('set',s.offset);local commands=f:read(128) or '';f:close();s.offset=s.offset+#commands
    for i=1,#commands do
        local c=commands:sub(i,i)
        if c=='h' and not finishing and not X.tray_hidden then
            s.native_paint_deadline=nil
            X.tray_hidden=true
            s.hidden_at=mp.get_time()
            if not X.window_minimized then suspend_ui()
            elseif X.canvas_live and X.menu_gpu_reset then X.menu_gpu_reset() end
        elseif c=='p' then X.transport_command('cycle pause')
        elseif c=='b' or c=='n' then
            -- The native menu can stay open across a room-role change.
            if X.jam_music_media and X.jam_music_media() then
                -- The room owns guest transport, even when it denies the action.
                X.jam_control(c=='b' and 'previous' or 'next')
            elseif not (X.watch_command and X.watch_command(c=='b' and 'prev' or 'next')) then
                mp.commandv(c=='b' and 'playlist-prev' or 'playlist-next','weak')
            end
        elseif c=='q' then
            if X.quit then X.quit() else X.quitting=true;mp.commandv('quit-watch-later') end
        end
    end
end
function X.tray_start(from_native_minimize)
    if X.tray_session then return true end
    if not windows or not utils.getpid or not utils.file_info(executable) then toast('Windows tray helper is unavailable');return false end
    local pid=tostring(utils.getpid());local mail=path('~~/kairo-tray-'..pid..'-'..tostring(math.floor(mp.get_time()*1000))..'.cmds')
    local f=io.open(mail,'wb');if not f then toast('Could not start tray session');return false end;f:close()
    local s={mail=mail,offset=0};X.tray_session=s
    s.timer=mp.add_periodic_timer(.25,function() if X.tray_session==s then poll(s) end end)
    -- mpv passes these individual UTF-8 arguments to the Windows Unicode API.
    -- Keep localization in Lua so the native menu uses the same language order.
    local labels={
        X.language_text('KAIROを表示','Restore KAIRO'),
        X.language_text('再生／一時停止','Play / pause'),
        X.language_text('前の曲','Previous track'),
        X.language_text('次の曲','Next track'),
        X.language_text('KAIROを終了','Exit KAIRO'),
    }
    local args={executable,pid,mail,path('~~/kairo.ico')}
    for _,label in ipairs(labels) do args[#args+1]=label end
    s.id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=false,capture_stderr=false},function(ok,result)
        if X.tray_session~=s then return end
        s.native_paint_deadline=nil
        s.timer:kill();poll(s,true);os.remove(mail);X.tray_session=nil
        local failed=not ok or not result or result.status~=0
        X.tray_hidden=false
        if X.quitting then return end
        if failed then
            mp.command_native_async({name='subprocess',args={executable,pid,'--restore'},playback_only=false,capture_stdout=false,capture_stderr=false},function() end)
            toast('Tray unavailable; window restored')
        end
        dirty=true;X.wake()
    end)
    if from_native_minimize==true and s.id and X.tray_session==s then
        -- Wait only for this helper to acknowledge hide, at most three polls.
        s.native_paint_deadline=mp.get_time()+.75
    end
    return true
end
function X.tray_bindings()
    if not windows then return end
    if prefs.close_to_tray=='yes' then mp.add_forced_key_binding('CLOSE_WIN','kairo-close-to-tray',X.tray_start)
    else mp.remove_key_binding('kairo-close-to-tray') end
end
if windows then
    mp.observe_property('window-minimized','bool',function(_,v)
        if X.quitting or v==nil or v==(X.window_minimized or false) then return end
        X.window_minimized=v
        if v then
            local native_was_visible=not X.tray_hidden and X.canvas_live~=nil
            if not X.tray_hidden then suspend_ui() end
            if prefs.minimize_to_tray=='yes' then X.tray_start(native_was_visible) end
        elseif not X.tray_session or X.tray_session.native_paint_deadline then
            if X.tray_session then X.tray_session.native_paint_deadline=nil end
            dirty=true;X.wake()
        end
    end)
    X.tray_bindings()
    if mp.register_event then
        mp.register_event('shutdown',function()
            local s=X.tray_session
            if not s then return end
            X.tray_session=nil
            if s.timer then s.timer:kill() end
            if s.id and mp.abort_async_command then mp.abort_async_command(s.id) end
            if s.mail then os.remove(s.mail) end
        end)
    end
end
