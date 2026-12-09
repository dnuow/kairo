local windows=package.config:sub(1,1)=='\\'
local executable=path('~~/kairo-modules/system/assets/kairo-tray.exe')
local function poll(s)
    local f=io.open(s.mail,'rb');if not f then return end
    f:seek('set',s.offset);local commands=f:read(128) or '';f:close();s.offset=s.offset+#commands
    for i=1,#commands do
        local c=commands:sub(i,i)
        if c=='h' and not X.tray_hidden then
            X.tray_hidden=true;X.abort_thumbnail();X.clear_images();overlay.data='';overlay:update();last_payload=nil
            X.exit_scene=nil;hits={};anim={}
            if X.trim_memory then X.trim_memory(true) else X.cache=nil;X.cover_cache={};X.cover_results={};X.clear_surface_cache();X.clear_measure_cache();layers={};collectgarbage('collect') end
        elseif c=='p' then X.transport_command('cycle pause')
        elseif c=='b' then mp.commandv('playlist-prev','weak')
        elseif c=='n' then mp.commandv('playlist-next','weak')
        elseif c=='q' then X.quitting=true;mp.commandv('quit-watch-later') end
    end
end
function X.tray_start()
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
        s.timer:kill();poll(s);os.remove(mail);X.tray_session=nil
        local failed=not ok or not result or result.status~=0
        X.tray_hidden=false
        if X.quitting then return end
        if failed then
            mp.command_native_async({name='subprocess',args={executable,pid,'--restore'},playback_only=false,capture_stdout=false,capture_stderr=false},function() end)
            toast('Tray unavailable; window restored')
        end
        dirty=true;X.wake()
    end)
    return true
end
function X.tray_bindings()
    if not windows then return end
    if prefs.close_to_tray=='yes' then mp.add_forced_key_binding('CLOSE_WIN','kairo-close-to-tray',X.tray_start)
    else mp.remove_key_binding('kairo-close-to-tray') end
end
if windows then
    mp.observe_property('window-minimized','bool',function(_,v) if v and prefs.minimize_to_tray=='yes' and not X.quitting then X.tray_start() end end)
    X.tray_bindings()
end
