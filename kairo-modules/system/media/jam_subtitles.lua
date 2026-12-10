-- Share decoded text cues, never subtitle paths or media-server addresses.
local banks,owner,identity,timer,pending={},nil,nil,nil,nil
local MAX_TIME=7*24*60*60*1000
local MAX_CUES,MAX_TEXT,ROLE_BYTES=24,2048,6144

local function clipped(value,limit)
    if type(value)~='string' then return '' end
    if #value<=limit then return value end
    local end_at=limit
    while end_at>0 and value:byte(end_at+1) and value:byte(end_at+1)>=128
        and value:byte(end_at+1)<192 do end_at=end_at-1 end
    return value:sub(1,end_at)
end

local function title(value,fallback)
    if type(value)~='string' or value=='' or value:find('[%c/\\?#]') then return fallback end
    return clipped(value,160)
end

local function language(value)
    return type(value)=='string' and #value<=32 and value:match('^[%w_%-]+$') and value or ''
end

local function selected(role)
    local name=role=='primary' and 'sid' or 'secondary-sid'
    local id=mp.get_property_number(name)
    if not id or id<=0 then return end
    for _,track in ipairs(mp.get_property_native('track-list') or {}) do
        if track.type=='sub' and track.id==id then return track end
    end
end

local function clear()
    banks={};owner=nil;identity=nil
    if timer then timer:kill();timer=nil end
    if pending then pending:kill();pending=nil end
end

local function capture()
    local room=X.jam_room and X.jam_room()
    if not room or room.role~='host' or not room.watch then clear();return end
    local path=mp.get_property('path','')
    local file=path..'\n'..tostring(mp.get_property_number('playlist/'..mp.get_property_number('playlist-pos',-1)..'/id'))
    if owner~=room or identity~=file then banks={};owner=room;identity=file end
    local position=mp.get_property_number('time-pos',0)*1000
    for _,role in ipairs({'primary','secondary'}) do
        local prefix=role=='primary' and '' or 'secondary-'
        local track=selected(role)
        if not track then banks[role]=nil
        else
            local key=tostring(track.id)..'\n'..tostring(track['external-filename'])..'\n'..tostring(track.title)
            local bank=banks[role]
            if not bank or bank.key~=key then
                bank={key=key,id=track.id,title=title(track.title,role=='primary' and 'Subtitles' or 'Secondary subtitles'),
                    lang=language(track.lang),cues={}}
                banks[role]=bank
            end
            local delay=mp.get_property_number(prefix..'sub-delay',0)*1000
            local text=mp.get_property(prefix..'sub-text',''):gsub('\r\n','\n'):gsub('\r','\n')
                :gsub('[%z\1-\8\11\12\14-\31\127]','')
            text=clipped(text,MAX_TEXT)
            local start=mp.get_property_number(prefix..'sub-start')
            local finish=mp.get_property_number(prefix..'sub-end')
            if text~='' and start then
                start=math.floor(start*1000+.5)
                finish=finish and math.floor(finish*1000+.5) or math.floor(position-delay+1000)
                if start>=-300000 and finish>start and finish<=MAX_TIME+300000 then
                    local previous=bank.cues[#bank.cues]
                    if previous and previous.start==start and previous.text==text then previous['end']=finish
                    else bank.cues[#bank.cues+1]={start=start,['end']=finish,text=text} end
                end
            end
            local kept={}
            for _,cue in ipairs(bank.cues) do
                if cue['end']+delay>=position-30000 and cue.start+delay<=position+30000 then kept[#kept+1]=cue end
            end
            while #kept>MAX_CUES do table.remove(kept,1) end
            bank.cues=kept
        end
    end
end

local function changed()
    if pending or not owner then return end
    pending=mp.add_timeout(0,function() pending=nil;capture() end)
end

function X.jam_subtitle_snapshot(room)
    if not room or not room.watch or room.role~='host' then return end
    capture()
    if not timer then timer=mp.add_periodic_timer(.1,capture) end
    local result={epoch=tostring(room.epoch or 0)}
    local any=false
    for _,role in ipairs({'primary','secondary'}) do
        local bank=banks[role]
        if bank then
            local cues,bytes={},0
            for i=#bank.cues,1,-1 do
                local cue=bank.cues[i]
                if bytes+#cue.text>ROLE_BYTES then break end
                table.insert(cues,1,{start=cue.start,['end']=cue['end'],text=cue.text})
                bytes=bytes+#cue.text
            end
            result[role]={id=bank.id,title=bank.title,lang=bank.lang,cues=cues}
            any=true
        end
    end
    return any and result or nil
end

for _,role in ipairs({'','secondary-'}) do
    for _,property in ipairs({'sub-text','sub-start','sub-end'}) do
        mp.observe_property(role..property,'native',changed)
    end
end
mp.register_event('start-file',clear)
mp.register_event('shutdown',clear)
