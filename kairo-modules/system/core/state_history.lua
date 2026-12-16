X = nil
current,pending,notice,notice_until=nil,nil,nil,0
dirty=true
function toast(s) notice=s; notice_until=mp.get_time()+2.2;dirty=true;if X and X.wake then X.wake('background') end end
-- An idle second window must not rewrite history just because its Lua
-- hash order differs. Track the local encoding from startup onward.
-- Missing history still needs its first successful write.
local last_history_json=utils and utils.file_info and hp and utils.file_info(hp) and utils.format_json(history)
local history_error
function save_history()
    local encoded=utils.format_json(history)
    if encoded and encoded==last_history_json then return true end
    local ok,reason=write(hp,history,encoded)
    if ok then last_history_json=encoded;history_error=nil;return true end
    -- Keep retrying autosaves, but notify once per failure until recovery.
    reason=reason or 'Save failed'
    if reason~=history_error then
        history_error=reason
        toast(reason=='File changed in another session' and 'History changed in another window. Reopen KAIRO to reload it.' or 'History could not be saved')
    end
    return false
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
local record_recent
-- Only advancing playback counts. Clamp by wall time so jumping forward or
-- resuming at a saved position cannot qualify a new history entry.
local function sample_history(pos)
    local item=X.history_candidate
    if not item then return end
    if prefs.history~='yes' then X.history_candidate=nil;return end
    if gb('pause',false) or gb('paused-for-cache',false) or gb('seeking',false) then item.at=nil;return end
    local now=mp.get_time()
    local speed=math.max(.01,gn('speed',1))
    if not item.at or pos<item.pos or pos-item.pos>(now-item.at+.3)*speed then
        item.base,item.start,item.origin=item.played,now,pos
    else
        -- Compare totals for the continuous segment, allowing for timestamp jitter.
        item.played=item.base+math.min(now-item.start,(pos-item.origin)/speed)
    end
    item.at,item.pos=now,pos
    if item.played<clamp(tonumber(prefs.history_delay) or 30,0,300) then return end
    X.history_candidate=nil
    if absolute(gp('path','')):gsub('^ytdl://','')~=item.path then return end
    record_recent(item.path,item.web,item.server)
end
function remember()
    X.history_candidate=nil
    current=nil
    if prefs.history~='yes' then current=nil; return end
    local p=gp('path'); if not p then return end; p=absolute(p):gsub('^ytdl://','')
    if X.jam_shared_title and X.jam_shared_title(p) then current=nil;return end
    local server=X.media_server_is_uri and X.media_server_is_uri(p)
    local web=server or p:match('^https?://[^%s]+$')~=nil
    if p:match('^%a[%w+.-]*://') and not web then current=nil; return end
    if web and p:match('^https?://[^/]*@') then current=nil;return end
    local delay=clamp(tonumber(prefs.history_delay) or 30,0,300)
    if delay>0 then
        X.history_candidate={path=p,played=0,sample=sample_history,web=web,server=server}
        return
    end
    record_recent(p,web,server)
end
record_recent=function(p,web,server)
    local item
    for i=#history,1,-1 do if history[i].path==p then item=table.remove(history,i); break end end
    item=item or {pos=0}; item.finished=false; item.path=p; item.web=web or nil; item.title=gp('media-title',p); item.duration=gn('duration',0); item.date=os.date('%Y.%m.%d  %H:%M'); item.pos=gn('time-pos',item.pos or 0)
    if web then item.audio=X.audio_only==true end
    if server then
        local meta=X.media_server_metadata(p)
        item.server=true;item.title=meta.title;item.artist=meta.artist;item.album=meta.album
        if meta.cover then item.cover=meta.cover;item.cover_scope=meta.cover_scope end
    end
    table.insert(history,1,item); current=item; trim_history(); X.defer_playback_save()
    dirty=true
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
