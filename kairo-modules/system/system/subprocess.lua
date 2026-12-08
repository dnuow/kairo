function X.psquote(v) return "'"..tostring(v):gsub("'","''").."'" end
function X.ps(code,callback)
    return mp.command_native_async({name='subprocess',args={'powershell.exe','-NoProfile','-STA','-Command',code},playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,res)
        callback(ok and res and res.status==0, res and res.stdout or '',res and (res.stderr or res.error_string) or 'subprocess unavailable')
    end)
end
function X.open_url(url)
    if type(url)~='string' or url=='' then return end
    local is_win=package.config:sub(1,1)=='\\'
    local args=is_win and {'rundll32.exe','url.dll,FileProtocolHandler',url} or {'xdg-open',url}
    mp.command_native_async({name='subprocess',args=args,playback_only=false},function() end)
end
function X.open_folder(p,select_file)
    if type(p)~='string' or p=='' then return end
    local is_win=package.config:sub(1,1)=='\\'
    local info=utils.file_info(p)
    if is_win then
        local unc=p:match('^\\\\') or p:match('^//')
        local target=p:gsub('/','\\'):gsub('\\+','\\'):gsub('\\+$','')
        if unc then target='\\'..target end
        if target:match('^[A-Za-z]:$') then target=target..'\\' end
        local args=(select_file and info and not info.is_dir) and {'explorer.exe','/select,',target} or {'explorer.exe',target}
        mp.command_native_async({name='subprocess',args=args,playback_only=false},function() end)
    else
        local dir=(info and info.is_dir) and p or (X.dirname and X.dirname(p) or p:gsub('/[^/]+$',''))
        mp.command_native_async({name='subprocess',args={'xdg-open',dir},playback_only=false},function() end)
    end
end
