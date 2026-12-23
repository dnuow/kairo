local function file_filter(label,extensions)
    local patterns={}
    for ext in pairs(extensions) do patterns[#patterns+1]='*.'..ext end
    table.sort(patterns)
    return label..'|'..table.concat(patterns,';')..'|All files|*.*'
end

dialog=false
open_media=function(kind)
    if kind=='url' and X.online_prompt then X.online_prompt(false);return end
    if kind=='queue' and X.jam_music_media and X.jam_music_media() then X.jam_choose_track();return end
    if dialog or X.dialog then toast('Another dialog is already open');return end
    local sub,aud=kind=='sub',kind=='audio'
    if (sub or aud) and idle() then toast(aud and 'Open media before adding an audio track' or 'Open media before adding a subtitle');return end
    local filter=sub and 'Subtitle files|*.ass;*.srt;*.vtt;*.ssa;*.sub;*.sup;*.idx;*.lrc;*.ttml|All files|*.*'
        or (aud and file_filter('Audio files',X.audio_extensions) or file_filter('Media files',X.media_extensions))
    local title=sub and 'KAIRO / Open subtitle' or (aud and 'KAIRO / Open audio track' or 'KAIRO / Open file')
    dialog=true
    X.file_dialog(title,filter,false,function(p)
        dialog=false
        if p and p~='' then
            if sub then local loaded=mp.commandv('sub-add',p,'select');if loaded then mp.set_property('sub-visibility','yes') end
            elseif aud then mp.commandv('audio-add',p,'select')
            elseif kind=='queue' then
                if not X.jam_queue_tracks or not X.jam_queue_tracks({p}) then mp.commandv('loadfile',p,'append-play') end
            else X.return_library=false;update_current();X.defer_playback_save();pending=nil;X.start_selection(mp.commandv('loadfile',p,'replace')) end
        end
        dirty=true
    end)
end
function X.return_if_current(p)
    if not X.media_loaded or X.loading_media or idle() then return false end
    local playing=gp('path','')
    local function identity(value)
        local resolved=absolute(value):gsub('^ytdl://','')
        if resolved:match('^%a[%w+.-]*://') then return resolved end
        return X.key(resolved)
    end
    if playing=='' or identity(playing)~=identity(p) then return false end
    X.start_selection(true)
    close_ui()
    return true
end
recent=function(item,force_reload)
    if not item or not force_reload and X.return_if_current(item.path) then return end
    X.return_library=false;update_current();X.defer_playback_save()
    local resume={path=item.path,pos=prefs.resume=='yes' and (tonumber(item.pos) or 0) or 0}
    if item.path:match('^https?://') then if X.online_load(item.path,false) then pending=resume end else pending=resume;X.start_selection(mp.commandv('loadfile',item.path,'replace')) end
end
function X.subtitle_rows(secondary,utilities)
    local rows={};local key=secondary and 'secondary-sid' or 'sid'
    local function row(title,sub,fn,value) rows[#rows+1]={title=title,sub=sub,fn=fn,value=value or ''} end
    local tracks={}
    for _,v in ipairs(mp.get_property_native('track-list') or {}) do if v.type=='sub' then tracks[#tracks+1]=v end end
    row('Automatic','Use mpv language and default-track preferences',function()
        if setopt(key,'auto') then if not secondary then setopt('sub-visibility','yes');X.return_to_playback_panel() end end;dirty=true
    end,gp(key)=='auto' and 'SELECTED' or '')
    row('Disabled','Disable '..(secondary and 'secondary' or 'primary')..' subtitles',function() if setopt(key,'no') and not secondary then X.return_to_playback_panel() end;dirty=true end,gp(key)=='no' and 'SELECTED' or '')
    local active_primary=tostring(gp('current-tracks/sub/id',''))
    for _,v in ipairs(tracks) do
        local id=v.id
        local detail=X.track_summary(v)..(v.external and '' or ' / '..X.ui_text('Embedded'))
        local title=v.title or v['external-filename'] and X.basename(v['external-filename']) or 'Subtitle '..id
        row(title,detail,function()
            local is_primary=tostring(id)==gp('sid') or (gp('sid')=='auto' and (tostring(id)==active_primary or v.selected and v['main-selection']==0))
            if secondary and is_primary then toast('Choose a different track for secondary subtitles');return end
            if not secondary and tostring(id)==gp('secondary-sid') then setopt('secondary-sid','no') end
            if setopt(key,id) then
                setopt(secondary and 'secondary-sub-visibility' or 'sub-visibility','yes')
                if not secondary then X.return_to_playback_panel() end
            end;dirty=true
        end,(gp(key)==tostring(id) or (not secondary and gp(key)=='auto' and v.selected)) and 'SELECTED' or tostring(id));rows[#rows].raw_title=true
    end
    if #tracks==0 then row('No subtitle tracks detected',idle() and 'Open media, or load an external subtitle while playing' or 'This file has no detected subtitle tracks',function() toast('Use Load external subtitle to add a track') end) end
    if not utilities then return rows end
    rows={}
    local delay=secondary and 'secondary-sub-delay' or 'sub-delay'
    for _,control in ipairs({
        {'字幕を早める','Delay earlier','−0.1 s',-.1},
        {'リセット','Reset','0.00 s',0},
        {'字幕を遅らせる','Delay later','+0.1 s',.1}
    }) do
        local delta=control[4]
        row(control[2],control[3],function()
            if delta==0 then mp.set_property_number(delay,0)
            else mp.commandv('add',delay,tostring(delta)) end
            dirty=true
        end)
        rows[#rows].jp=control[1]
    end
    local selected=gp(key)
    if not secondary then
        row('Secondary subtitles','Choose a second track for bilingual playback',function() set_mode('secondary') end,'›')
        row('Subtitle settings','Font, scale, position and language preferences',function() X.open_settings('Subtitles') end,'›')
        for _,v in ipairs(tracks) do
            if (tostring(v.id)==selected or (selected=='auto' and v.selected)) and v.external then
                local id=v.id
                row('Reload selected subtitle',v.title or X.basename(v['external-filename'] or ''),function()
                    mp.commandv('sub-reload',tostring(id));dirty=true
                end)
                break
            end
        end
    end
    return rows
end

