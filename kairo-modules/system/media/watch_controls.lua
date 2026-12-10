local numeric={speed={250,4000},aid={0,1000000},sid={0,1000000},secondary_sid={0,1000000},
    sub_delay={-300000,300000},secondary_sub_delay={-300000,300000},sub_pos={0,150},secondary_sub_pos={0,150}}
local booleans={sub_visibility=true,secondary_sub_visibility=true}
local properties={speed='speed',aid='aid',sid='sid',secondary_sid='secondary-sid',
    sub_delay='sub-delay',secondary_sub_delay='secondary-sub-delay',sub_visibility='sub-visibility',
    secondary_sub_visibility='secondary-sub-visibility',sub_pos='sub-pos',secondary_sub_pos='secondary-sub-pos'}
local tracks={aid='audio_tracks',sid='subtitle_tracks',secondary_sid='subtitle_tracks'}

local function bounded(value,low,high,default)
    value=tonumber(value)
    if not value or value~=value then return default end
    return math.max(low,math.min(high,math.floor(value+.5)))
end

local function clean(value,fallback,limit)
    if type(value)~='string' or value=='' or value:find('%c') or value:find('://',1,true)
        or value:match('^[/\\]') or value:match('^%a:[/\\]') then return fallback end
    local offset,finish=1,0
    local bound=math.min(#value,limit or 160)
    while offset<=bound do
        local byte=value:byte(offset)
        local size=byte<128 and 1 or byte>=194 and byte<=223 and 2
            or byte>=224 and byte<=239 and 3 or byte>=240 and byte<=244 and 4
        if not size then return fallback end
        if offset+size-1>bound then break end
        for at=offset+1,offset+size-1 do
            local continuation=value:byte(at)
            if continuation<128 or continuation>191 then return fallback end
        end
        local second=value:byte(offset+1)
        if size==3 and (byte==224 and second<160 or byte==237 and second>=160)
            or size==4 and (byte==240 and second<144 or byte==244 and second>=144) then return fallback end
        finish=offset+size-1;offset=finish+1
    end
    return finish>0 and value:sub(1,finish) or fallback
end

local function catalog(kind)
    local result={}
    local selected={[gn(kind=='audio' and 'aid' or 'sid',-1)]=true}
    if kind=='sub' then selected[gn('secondary-sid',-1)]=true end
    for _,track in ipairs(mp.get_property_native('track-list') or {}) do
        local id=tonumber(track.id)
        if track.type==kind and id and id>0 and id<=1000000 and id%1==0 and (#result<64 or selected[id]) then
            if #result>=64 then
                for index=#result,1,-1 do
                    if not selected[result[index].id] then table.remove(result,index);break end
                end
            end
            result[#result+1]={id=id,title=clean(track.title,(kind=='audio' and 'Audio ' or 'Subtitle ')..id),
                lang=clean(track.lang,'',32),codec=clean(track.codec,'',32)}
        end
    end
    return result
end

function X.jam_watch_state()
    local state={audio_tracks=catalog('audio'),subtitle_tracks=catalog('sub')}
    for key,property in pairs(properties) do
        if booleans[key] then state[key]=gb(property,true)
        else
            local value=gn(property,key=='speed' and 1 or key=='sub_pos' and 100 or 0)
            if key=='speed' or key:match('_delay$') then value=value*1000 end
            state[key]=bounded(value,numeric[key][1],numeric[key][2],0)
        end
    end
    for key,list in pairs(tracks) do
        local found=false
        for _,track in ipairs(state[list]) do if track.id==state[key] then found=true;break end end
        if not found then state[key]=0 end
    end
    if state.sid>0 and state.secondary_sid==state.sid then state.secondary_sid=0 end
    return state
end

function X.jam_watch_validate(settings,state)
    if type(settings)~='table' or type(state)~='table' or type(state.sid)~='number'
        or type(state.secondary_sid)~='number' then return end
    local result,count={},0
    for key,value in pairs(settings) do
        count=count+1
        local bounds=numeric[key]
        if booleans[key] then
            if type(value)~='boolean' then return end
        elseif not bounds or type(value)~='number' or value~=value or value%1~=0
            or value<bounds[1] or value>bounds[2] then return end
        if tracks[key] and value~=0 then
            local found=false
            for _,track in ipairs(state[tracks[key]] or {}) do if track.id==value then found=true;break end end
            if not found then return end
        end
        result[key]=value
    end
    if count==0 or count>11 then return end
    local primary=result.sid==nil and state.sid or result.sid
    local secondary=result.secondary_sid==nil and state.secondary_sid or result.secondary_sid
    if primary>0 and primary==secondary then
        if result.sid~=nil and result.secondary_sid==nil then result.secondary_sid=0 else return end
    end
    return result
end

function X.jam_watch_apply(settings)
    local patch=X.jam_watch_validate(settings,X.jam_watch_state())
    if not patch then return false end
    -- Clear the secondary selection before changing the primary to that track.
    if patch.secondary_sid==0 then mp.set_property('secondary-sid','no') end
    for _,key in ipairs({'aid','sid','secondary_sid','speed','sub_delay','secondary_sub_delay',
        'sub_visibility','secondary_sub_visibility','sub_pos','secondary_sub_pos'}) do
        local value=patch[key]
        if value~=nil then
            if tracks[key] then mp.set_property(properties[key],value==0 and 'no' or tostring(value))
            elseif booleans[key] then mp.set_property_bool(properties[key],value)
            else
                if key=='speed' or key:match('_delay$') then value=value/1000 end
                mp.set_property_number(properties[key],value)
            end
        end
    end
    return true
end

function X.jam_watch_change(settings)
    local r=X.jam_room and X.jam_room()
    if not r or not r.watch then return false end
    if r.role=='host' then
        local applied=X.jam_watch_apply(settings)
        if applied then r.next_poll=0;dirty=true end
        return applied
    end
    if not X.jam_can_control(r) or not r.state.watch then return false end
    local patch=X.jam_watch_validate(settings,r.state.watch)
    if not patch then return false end
    return X.jam_settings(patch)
end

function X.jam_watch_view()
    local r=X.jam_room and X.jam_room()
    if not r or not r.watch then return end
    return r,r.role=='host' and X.jam_watch_state() or r.state and r.state.watch
end

function X.jam_watch_rows(view)
    local r,state=X.jam_watch_view()
    if not state then return {} end
    local enabled=r.role=='host' or X.jam_can_control(r)
    local rows={}
    local function add(title,sub,fn,value)
        rows[#rows+1]={title=title,sub=sub or '',value=value or '',fn=fn or function() end}
    end
    local function change(patch)
        if enabled then X.jam_watch_change(patch)
        else toast(X.ui_text('Host controls playback')) end
    end
    if view=='watch-controls' then
        add('Playback speed',string.format('%.2fx',state.speed/1000),function() set_mode('watch-speed') end,'›')
        local function title(key,list)
            for _,track in ipairs(state[list] or {}) do if track.id==state[key] then return track.title end end
            return X.ui_text('Disabled')
        end
        add('Audio track',title('aid','audio_tracks'),function() set_mode('watch-audio') end,'›')
        add('Primary subtitles',title('sid','subtitle_tracks'),function() set_mode('watch-subtitles') end,'›')
        add('Secondary subtitles',title('secondary_sid','subtitle_tracks'),function() set_mode('watch-secondary') end,'›')
        if not enabled then add('Host controls playback','The host can enable Guest controls') end
        return rows
    end
    if view=='watch-speed' then
        for _,value in ipairs({250,500,750,1000,1250,1500,1750,2000,2500,3000,4000}) do
            local speed=value
            add(string.format('%.2fx',speed/1000),'',function() change({speed=speed}) end,state.speed==speed and 'SELECTED' or '')
        end
        return rows
    end
    local secondary=view=='watch-secondary'
    local key=view=='watch-audio' and 'aid' or secondary and 'secondary_sid' or 'sid'
    local list=key=='aid' and 'audio_tracks' or 'subtitle_tracks'
    add('Disabled','',function() change({[key]=0}) end,state[key]==0 and 'SELECTED' or '')
    for _,track in ipairs(state[list] or {}) do
        local id=track.id
        add(track.title,table.concat({track.lang or '',track.codec or ''},' · '),function()
            change({[key]=id})
        end,state[key]==id and 'SELECTED' or tostring(id))
        rows[#rows].raw_title=true
    end
    if key=='aid' then return rows end
    local visible=secondary and 'secondary_sub_visibility' or 'sub_visibility'
    local delay=secondary and 'secondary_sub_delay' or 'sub_delay'
    local position=secondary and 'secondary_sub_pos' or 'sub_pos'
    add('Subtitle visibility',state[visible] and 'On' or 'Off',function() change({[visible]=not state[visible]}) end)
    for _,entry in ipairs({{'Delay earlier',-100},{'Reset delay',0},{'Delay later',100}}) do
        local title,delta=entry[1],entry[2]
        add(title,string.format('%+.2f s',state[delay]/1000),function()
            change({[delay]=delta==0 and 0 or bounded(state[delay]+delta,-300000,300000,0)})
        end)
    end
    for _,entry in ipairs({{'Subtitles at top',0},{'Subtitles at bottom',100}}) do
        local title,value=entry[1],entry[2]
        add(title,'',function() change({[position]=value}) end,state[position]==value and 'SELECTED' or '')
    end
    return rows
end

function X.jam_watch_child_commands(r)
    if not r.watch or r.role~='guest' or not r.volume_path then return end
    local file=io.open(r.volume_path..'.control','rb')
    if not file then return end
    local text=file:read(16385);file:close()
    if not text or #text>16384 then return end
    local data=utils.parse_json(text)
    if type(data)~='table' or type(data.commands)~='table' or #data.commands>16 then return end
    if r.child_seek_epoch~=(r.state or {}).epoch then
        r.child_seek_epoch=(r.state or {}).epoch;r.child_seek_target=nil
    end
    for _,command in ipairs(data.commands) do
        if type(command)=='table' and type(command.sequence)=='number' and command.sequence%1==0
            and command.sequence>=1 and command.sequence<9007199254740992
            and command.sequence>(r.child_sequence or 0) then
            r.child_sequence=command.sequence
            local playback=command.action=='play' or command.action=='pause' or command.action=='toggle'
            if (playback or tostring(command.epoch)==tostring((r.state or {}).epoch)) and X.jam_can_control(r)
                and command.track_id==r.state.track.id then
                if playback then X.jam_control(command.action)
                elseif command.action=='seek' and type(command.position)=='number' and command.position==command.position then
                    r.child_seek_target=command.position/1000
                    X.jam_control('seek',r.child_seek_target)
                elseif command.action=='seek-relative' and type(command.seconds)=='number' and math.abs(command.seconds)<=600 then
                    local _,_,position=X.jam_guest_media()
                    if position then
                        r.child_seek_target=math.max(0,(r.child_seek_target or position)+command.seconds)
                        X.jam_control('seek',r.child_seek_target)
                    end
                elseif command.action=='settings' then X.jam_watch_change(command.settings) end
            end
        end
    end
end

for _,property in pairs(properties) do
    mp.observe_property(property,'native',function()
        local r=X.jam_room and X.jam_room()
        if r and r.watch and r.role=='host' then r.next_poll=0;dirty=true end
    end)
end
