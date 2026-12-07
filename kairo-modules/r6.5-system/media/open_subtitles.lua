local function open_dialog(kind)
    local sub,aud,url=kind=='sub',kind=='audio',kind=='url'
    if url then return table.concat({
        'Add-Type -AssemblyName Microsoft.VisualBasic',
        '[Console]::OutputEncoding=New-Object System.Text.UTF8Encoding($false)',
        "[Console]::WriteLine([Microsoft.VisualBasic.Interaction]::InputBox("..X.psquote(X.ui_text('URL (requires yt-dlp for supported streaming sites)'))..","..X.psquote(X.ui_text('KAIRO / Open URL'))..",''))"
    },'\n'),sub,url end
    local filter=sub and 'Subtitle files|*.ass;*.srt;*.vtt;*.ssa;*.sub;*.sup;*.idx;*.lrc;*.ttml|All files|*.*' or (aud and 'Audio files|*.mp3;*.flac;*.wav;*.m4a;*.ogg;*.opus;*.aac;*.ac3;*.dts;*.eac3;*.mka;*.wma;*.aiff;*.alac|All files|*.*' or 'Media files|*.mkv;*.mp4;*.webm;*.avi;*.mov;*.m4v;*.ts;*.m2ts;*.mpg;*.mpeg;*.wmv;*.flv;*.ogv;*.mp3;*.flac;*.wav;*.m4a;*.ogg;*.opus;*.aac;*.wma;*.aiff;*.alac|All files|*.*')
    local title=sub and 'KAIRO / Open subtitle' or (aud and 'KAIRO / Open audio track' or 'KAIRO / Open file')
    return X.dialog_script(title,filter,false),sub,url
end
local is_windows=package.config:sub(1,1)=='\\'
dialog=false
open_media=function(kind)
    if kind=='url' and X.online_prompt then X.online_prompt(false);return end
    if dialog or X.dialog then toast('Another dialog is already open');return end
    local sub,aud=kind=='sub',kind=='audio'
    if (sub or aud) and idle() then toast(aud and 'Open media before adding an audio track' or 'Open media before adding a subtitle');return end
    local function apply_selected(p)
        if not p or p=='' then return end
        if sub then local loaded=mp.commandv('sub-add',p,'select');if loaded then mp.set_property('sub-visibility','yes') end
        elseif aud then mp.commandv('audio-add',p,'select')
        else X.return_library=false;update_current();save_history();pending=nil;mp.commandv('loadfile',p,'replace') end
    end
    if not is_windows then
        dialog=true
        local title=sub and 'KAIRO / Open subtitle' or (aud and 'KAIRO / Open audio track' or 'KAIRO / Open file')
        X.file_dialog(title,'',false,function(p)
            dialog=false
            apply_selected(p)
            dirty=true
        end)
        return
    end
    dialog=true;X.dialog=true
    local ps=open_dialog(kind)
    mp.command_native_async({name='subprocess',args={'powershell.exe','-NoProfile','-STA','-Command',ps},playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,res)
        dialog=false;X.dialog=false;local success=ok and res and res.status==0;local p=success and res.stdout or ''; p=p:gsub('[\r\n]+$','')
        if p~='' then apply_selected(p)
        elseif not success then mp.msg.error('Open media dialog failed: '..tostring(res and (res.stderr or res.error_string) or 'subprocess unavailable'));toast('File dialog could not be opened') end
        dirty=true
    end)
end
recent=function(item)
    if not item then return end;X.return_library=false; update_current(); save_history()
    local resume={path=item.path,pos=prefs.resume=='yes' and (tonumber(item.pos) or 0) or 0}
    if item.path:match('^https?://') then if X.online_load(item.path,false) then pending=resume end else pending=resume;mp.commandv('loadfile',item.path,'replace') end
end
function X.subtitle_rows(secondary)
    local rows={};local key=secondary and 'secondary-sid' or 'sid'
    local function row(title,sub,fn,value) rows[#rows+1]={title=title,sub=sub,fn=fn,value=value or ''} end
    local tracks={}
    for _,v in ipairs(mp.get_property_native('track-list') or {}) do if v.type=='sub' then tracks[#tracks+1]=v end end
    row('Automatic','Use mpv language and default-track preferences',function()
        if setopt(key,'auto') then if not secondary then setopt('sub-visibility','yes');X.return_to_playback_panel() end end;dirty=true
    end,gp(key)=='auto' and 'SELECTED' or '')
    row('Disabled','Disable '..(secondary and 'secondary' or 'primary')..' subtitles',function() if setopt(key,'no') and not secondary then X.return_to_playback_panel() end;dirty=true end,gp(key)=='no' and 'SELECTED' or '')
    for _,v in ipairs(tracks) do
        local id=v.id
        local detail=X.track_summary(v)..' / '..X.ui_text(v.external and 'External' or 'Embedded')
        local title=v.title or v['external-filename'] and X.basename(v['external-filename']) or 'Subtitle '..id
        row(title,detail,function()
            if secondary and tostring(id)==gp('sid') then toast('Choose a different track for secondary subtitles');return end
            if not secondary and tostring(id)==gp('secondary-sid') then setopt('secondary-sid','no') end
            if setopt(key,id) then setopt('sub-visibility','yes');if not secondary then X.return_to_playback_panel() end end;dirty=true
        end,gp(key)==tostring(id) and 'SELECTED' or tostring(id));rows[#rows].raw_title=v.title~=nil or v['external-filename']~=nil
    end
    if #tracks==0 then row('No subtitle tracks detected',idle() and 'Open media, or load an external subtitle while playing' or 'This file has no detected subtitle tracks',function() toast('Use Load external subtitle to add a track') end) end
    row('Load external subtitle','ASS, SRT, VTT, SSA, SUB, SUP and other mpv formats',function()
        if idle() then toast('Open media before adding a subtitle');return end;open_media('sub')
    end,'+')
    row('Reload selected subtitle','Reload a selected external subtitle from disk',function()
        local selected=gp(key)
        for _,v in ipairs(tracks) do if tostring(v.id)==selected and v.external then
            if secondary then toast('Select it as primary before reloading');return end
            mp.commandv('sub-reload',tostring(v.id));dirty=true;return
        end end
        toast('Select an external subtitle first')
    end)
    if not secondary then
        row('Secondary subtitles','Choose a second track for bilingual playback',function() set_mode('secondary') end,'>')
        row('Delay −0.1 s','Current: '..string.format('%.2f s',gn('sub-delay',0)),function() mp.commandv('add','sub-delay','-0.1');dirty=true end)
        row('Delay +0.1 s','Current: '..string.format('%.2f s',gn('sub-delay',0)),function() mp.commandv('add','sub-delay','0.1');dirty=true end)
        row('Reset subtitle delay','Restore synchronization to 0.00 s',function() setopt('sub-delay',0);dirty=true end)
        row('Subtitle settings','Font, scale, position, languages and ASS styling',function() X.open_settings('Subtitles') end,'>')
    end
    return rows
end

