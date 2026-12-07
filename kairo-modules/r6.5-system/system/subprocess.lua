function X.psquote(v) return "'"..tostring(v):gsub("'","''").."'" end
function X.ps(code,callback)
    return mp.command_native_async({name='subprocess',args={'powershell.exe','-NoProfile','-STA','-Command',code},playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,res)
        callback(ok and res and res.status==0, res and res.stdout or '',res and (res.stderr or res.error_string) or 'subprocess unavailable')
    end)
end
