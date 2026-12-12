X = nil
current,pending,notice,notice_until=nil,nil,nil,0
dirty=true
function toast(s) notice=s; notice_until=mp.get_time()+2.2;dirty=true;if X and X.wake then X.wake('background') end end
local last_history_json
function save_history()
    local encoded=utils.format_json(history);if encoded==last_history_json then return true end
    if write(hp,history,encoded) then last_history_json=encoded;return true end
    toast('History could not be saved');return false
end
function update_current()
    if current then current.pos=gn('time-pos',current.pos or 0); current.duration=gn('duration',current.duration or 0) end
    if X and X.capture_progress then X.capture_progress() end
end
function trim_history()
    local removed_web=false
    while #history>clamp(tonumber(prefs.history_limit) or 40,10,100) do
        local item=table.remove(history)
        if item.path and item.path:match('^https?://') then removed_web=true end
    end
    if removed_web then X.online_cleanup() end
end
function remember()
    if prefs.history~='yes' then current=nil; return end
    local p=gp('path'); if not p then return end; p=absolute(p):gsub('^ytdl://','')
    if X.jam_shared_title and X.jam_shared_title(p) then current=nil;return end
    local server=X.media_server_is_uri and X.media_server_is_uri(p)
    local web=server or p:match('^https?://[^%s]+$')~=nil
    if p:match('^%a[%w+.-]*://') and not web then current=nil; return end
    if web and p:match('^https?://[^/]*@') then current=nil;return end
    local item
    for i=#history,1,-1 do if history[i].path==p then item=table.remove(history,i); break end end
    item=item or {pos=0}; item.path=p; item.web=web or nil; item.title=gp('media-title',p); item.duration=gn('duration',0); item.date=os.date('%Y.%m.%d  %H:%M'); item.pos=gn('time-pos',item.pos or 0)
    if web then item.audio=X.audio_only==true end
    if server then
        local meta=X.media_server_metadata(p)
        item.server=true;item.title=meta.title;item.artist=meta.artist;item.album=meta.album
    end
    table.insert(history,1,item); current=item; trim_history(); X.defer_playback_save()
end
mode,previous='home','home'
sel,offset,category=1,0,1
W,H=960,540
layers,hits={},{}
mx,my=-100,-100
lastmx,lastmy=-100,-100
hover_id=nil
input_mode="keyboard"
opened=mp.get_time(); last_input=opened; last_frame=opened
motion,shift=1,0
anim={}; active_animation=false
render, set_mode, activate, open_media, recent, draw_settings, draw_panel, perf_report, ui_timer, tick = nil,nil,nil,nil,nil,nil,nil,nil,nil,nil
