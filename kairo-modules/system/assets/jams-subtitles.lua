local utils=require 'mp.utils'
local state,roles,expected,applying,loaded
roles={};expected={}

local function time(value)
    value=math.max(0,math.floor(value+.5))
    local hours=math.floor(value/3600000)
    local minutes=math.floor(value/60000)%60
    local seconds=math.floor(value/1000)%60
    return string.format('%02d:%02d:%02d.%03d',hours,minutes,seconds,value%1000)
end

local function document(role,track,offset)
    local lines={'WEBVTT','','NOTE '..role,''}
    local count=0
    for _,cue in ipairs(track.cues or {}) do
        local start,finish=tonumber(cue.start),tonumber(cue['end'])
        if start and finish and finish>start and type(cue.text)=='string' then
            start,finish=start+offset,finish+offset
            if finish>0 then
                local text=cue.text:gsub('&','&amp;'):gsub('<','&lt;'):gsub('>','&gt;')
                    :gsub('\r',''):gsub('\n\n+','\n')
                lines[#lines+1]=time(start)..' --> '..time(finish)
                lines[#lines+1]=text
                lines[#lines+1]=''
                count=count+1
            end
        end
    end
    return count>0 and table.concat(lines,'\n')..'\n' or nil
end

local function remove(role)
    local entry=roles[role]
    roles[role]=nil
    if entry and entry.id then mp.commandv('sub-remove',tostring(entry.id));return true end
    return false
end

local function load(role,track,offset)
    if type(track)~='table' then return remove(role) end
    local text=document(role,track,offset)
    if not text then return remove(role) end
    local previous=roles[role]
    if previous and previous.text==text and previous.host_id==track.id then return false end
    local uri='memory://'..text
    -- The listener forces HLS for its video input; this external file is WebVTT.
    local format=mp.get_property('demuxer-lavf-format','')
    mp.set_property('demuxer-lavf-format','webvtt')
    local ok=mp.commandv('sub-add',uri,'auto',track.title or 'Subtitles',track.lang or '')
    mp.set_property('demuxer-lavf-format',format)
    if not ok then return end
    local id
    for _,item in ipairs(mp.get_property_native('track-list') or {}) do
        if item.type=='sub' and item.external and item['external-filename']==uri then id=item.id end
    end
    if not id then return end
    roles[role]={id=id,host_id=track.id,text=text}
    if previous and previous.id and previous.id~=id then mp.commandv('sub-remove',tostring(previous.id)) end
    return true
end

local function select(name,value,force)
    if force or expected[name]~=value then
        expected[name]=value
        mp.set_property(name,value)
    end
end

local function apply()
    if not state or not loaded then return end
    local path=mp.get_property('path','')
    local epoch=path:match('/audio/([1-9]%d*)/live%.m3u8')
    if not epoch then return end
    local subtitles=state.subtitles
    if type(subtitles)~='table' then
        applying=true
        local primary=remove('primary')
        local secondary=remove('secondary')
        select('sid','no',primary or secondary)
        select('secondary-sid','no',primary or secondary)
        applying=false
        return
    end
    if not state.paused and tostring(state.epoch)~=epoch then return end
    local start=mp.get_property_number('demuxer-start-time')
    if not start then return end
    local source_start=tonumber(state.source_start) or 0
    local clock_offset=tonumber(state.clock_offset) or 10
    local offset=(clock_offset-start-source_start)*1000
    local watch=state.watch or {}
    -- Apply shared delays before WebVTT's nonnegative timestamp clamp, so a
    -- delayed cue already visible at a seek stays visible in the new stream.
    applying=true
    local primary=load('primary',subtitles.primary,offset+(tonumber(watch.sub_delay) or 0))
    local secondary=load('secondary',subtitles.secondary,offset+(tonumber(watch.secondary_sub_delay) or 0))
    select('sid',roles.primary and tostring(roles.primary.id) or 'no',primary or secondary)
    select('secondary-sid',roles.secondary and tostring(roles.secondary.id) or 'no',primary or secondary)
    applying=false
end

mp.register_script_message('kairo-watch-subtitles',function(value)
    if type(value)~='string' or #value>98304 then return end
    local parsed=utils.parse_json(value)
    if type(parsed)~='table' then return end
    state=parsed
    apply()
end)
for _,name in ipairs({'sid','secondary-sid'}) do
    mp.observe_property(name,'native',function()
        if applying or not loaded or not state or not expected[name] then return end
        local value=mp.get_property(name,'no')
        if value==expected[name] then return end
        local host_id=value=='no' and 0 or nil
        for _,entry in pairs(roles) do
            if tostring(entry.id)==value then host_id=entry.host_id end
        end
        if host_id and state.interactive then
            mp.commandv('script-message','kairo-watch-subtitle-control',name:gsub('-','_'),tostring(host_id))
        end
        mp.set_property(name,expected[name])
    end)
end
mp.register_event('start-file',function() loaded=false;roles={};expected={} end)
mp.register_event('file-loaded',function() loaded=true;roles={};expected={};apply() end)
mp.register_event('end-file',function() loaded=false;roles={};expected={} end)
