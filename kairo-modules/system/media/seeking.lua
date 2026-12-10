-- Web ranges are expensive to reopen. Preview a settled drag target, then
-- issue one exact seek when the user releases the timeline.
local pending,last_target

local function identity()
    return tostring(gp('path',''))..'\0'..tostring(gp('stream-open-filename',''))
        ..'\0'..tostring(mp.get_property_native('playlist/'..gn('playlist-pos',-1)..'/id'))
end

local function network_source()
    local file=tostring(gp('path','')):gsub('^ytdl://','')
    local stream=tostring(gp('stream-open-filename',''))
    return file:match('^https?://') or file:match('^kairo%-media://') or stream:match('^https?://')
end

function X.seek_cancel_pending()
    if pending and pending.timer then pending.timer:kill() end
    pending=nil;last_target=nil
end

local function seek(value,exact)
    mp.commandv('seek',string.format('%.6f',value),exact and 'absolute+exact' or 'absolute+keyframes')
    X.last_seek=mp.get_time()
end

function X.seek_target(value,final)
    if type(value)~='number' or value~=value or value==math.huge or value==-math.huge then return end
    if final then X.seek_cancel_pending();seek(value,true);return end
    if prefs.seek_live~='yes' then X.seek_cancel_pending();return end
    if not network_source() then
        X.seek_cancel_pending()
        if mp.get_time()-(X.last_seek or 0)>.12 then seek(value,true) end
        return
    end
    local key=identity()
    if last_target and last_target.key==key and math.abs(last_target.value-value)<.000001 then return end
    if pending and pending.timer then pending.timer:kill() end
    local request={key=key,value=value}
    pending=request;last_target=request
    request.timer=mp.add_timeout(.18,function()
        if pending~=request then return end
        pending=nil
        if identity()==key and prefs.seek_live=='yes' then seek(request.value,false) end
    end)
end

for _,event in ipairs({'start-file','end-file','shutdown'}) do
    mp.register_event(event,X.seek_cancel_pending)
end
