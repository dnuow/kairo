local function load_module(name,env)
    local chunk
    if setfenv then chunk=assert(loadfile(name));setfenv(chunk,env)
    else chunk=assert(loadfile(name,'t',env)) end
    chunk()
end

local function fixture()
    local f={calls={},encoded={}}
    local env=setmetatable({X={},mode='home'}, {__index=_G})
    env.clamp=function(value,minimum,maximum) return math.max(minimum,math.min(maximum,value)) end
    env.require=function(name)
        assert(name=='mp.options')
        return {read_options=function() end}
    end
    env.utils={
        format_json=function(value)
            local key='request-'..(#f.encoded+1)
            f.encoded[#f.encoded+1]=value
            return key
        end,
        parse_json=function() return {} end,
    }
    env.mp={
        register_event=function() end,
        observe_property=function() end,
        command_native_async=function(spec,callback)
            f.calls[#f.calls+1]={spec=spec,callback=callback}
            return #f.calls
        end,
    }
    load_module('kairo-modules/system/media/watch_controls.lua',env)
    load_module('kairo-modules/system/media/jams.lua',env)
    f.room={role='guest',watch=true,url='http://127.0.0.1:1234/api/jams/fixture',state={
        interactive=true,playback_controls=true,status='playing',revision=1,track={id=1},
        watch={speed=1000,sid=0,secondary_sid=0,audio_tracks={},subtitle_tracks={}}}}
    local attached=false
    for index=1,32 do
        local name=debug.getupvalue(env.X.jam_settings,index)
        if not name then break end
        if name=='room' then debug.setupvalue(env.X.jam_settings,index,f.room);attached=true;break end
    end
    assert(attached,'Could not attach the isolated room fixture')
    f.X,f.env=env.X,env
    function f:reply(index,status)
        self.calls[index].callback(true,{status=0,stdout='\n'..status})
    end
    return f
end

for _,status in ipairs({202,409}) do
    local f=fixture()
    assert(f.X.jam_settings({speed=1250}))
    assert(f.encoded[1].id==1 and f.encoded[1].settings.speed==1250)
    f.room.state.track.id=2
    assert(f.X.jam_settings({speed=1500}))
    assert(#f.calls==1,'A second settings request bypassed the in-flight request')
    f:reply(1,status)
    assert(f.room.pending_settings and f.room.pending_settings.speed==1500
        and f.room.pending_settings_track==2,
        'An old-track response discarded the settings queued for the new track')
    assert(not f.room.settings_job and f.room.next_poll==0,
        'The old request must release its slot and request fresh room state')
end

for _,track in ipairs({1,2}) do
    local f=fixture()
    f.X.jam_control('pause')
    assert(f.encoded[1].id==1 and f.encoded[1].action=='pause')
    f.room.state.track.id=track
    f.X.jam_control('play')
    assert(#f.calls==1,'A second playback request bypassed the in-flight request')
    f:reply(1,409)
    assert(f.room.pending_control and f.room.pending_control.action=='play'
        and f.room.pending_control.id==track,
        'Retrying an old command overwrote the user\'s newer playback action')
    assert(not f.room.editing and f.room.next_poll==0,
        'The conflicted request must release its slot and request fresh room state')
end

for _,transition in ipairs({
    {epoch='',status='paused',action='toggle',sent='play'},
    {epoch='9',status='playing',action='pause',sent='pause'},
}) do
    local f=fixture()
    f.room.volume_path='fixture'
    f.room.state.epoch=transition.epoch
    f.room.state.status=transition.status
    f.room.state.track.duration=60000
    f.room.state.track.can_seek=true
    local command={sequence=1,epoch='7',track_id=1,action=transition.action}
    f.env.io={open=function()
        return {read=function() return 'child-control' end,close=function() end}
    end}
    f.env.utils.parse_json=function(value)
        return value=='child-control' and {commands={command}} or {}
    end
    f.X.jam_watch_child_commands(f.room)
    assert(#f.calls==1 and f.encoded[1].action==transition.sent and f.encoded[1].id==1,
        'A current-track playback intent was lost when the stream epoch changed')
    f:reply(1,202)
    f.X.jam_watch_child_commands(f.room)
    assert(#f.calls==1,'Reading the same child command twice repeated a playback action')
    command={sequence=2,epoch='7',track_id=2,action=transition.action}
    f.X.jam_watch_child_commands(f.room)
    assert(#f.calls==1,'An old-track playback command escaped the track identity guard')
    command={sequence=3,epoch='7',track_id=1,action='seek',position=5000}
    f.X.jam_watch_child_commands(f.room)
    assert(#f.calls==1,'A stale-epoch seek escaped its source-time guard')
    command={sequence=4,epoch='7',track_id=1,action='settings',settings={speed=1250}}
    f.X.jam_watch_child_commands(f.room)
    assert(#f.calls==1,'Stale-epoch track settings were applied to the new stream')
    command={sequence=5,epoch=transition.epoch,track_id=1,action='seek',position=5000}
    f.X.jam_watch_child_commands(f.room)
    assert(#f.calls==2 and f.encoded[2].action=='seek' and f.encoded[2].position==5000,
        'A valid current-epoch seek did not reach playback control')
    f:reply(2,202)
    command={sequence=6,epoch=transition.epoch,track_id=1,action='settings',settings={speed=1250}}
    f.X.jam_watch_child_commands(f.room)
    assert(#f.calls==3 and f.encoded[3].action=='settings' and f.encoded[3].settings.speed==1250,
        'Valid current-epoch settings did not reach the host')
end

local function upvalue(fn,wanted)
    for index=1,64 do
        local name,value=debug.getupvalue(fn,index)
        if not name then break end
        if name==wanted then return value end
    end
    error('Missing fixture upvalue: '..wanted)
end

for _,watch in ipairs({true,false}) do
    local f=fixture()
    local playlist={}
    for index=1,5 do
        playlist[index]={id=100+index,filename='/private/item-'..index,title='Private item '..index}
    end
    local position=2
    local titled={}
    f.env.mp.get_property_native=function(name)
        assert(name=='playlist');return playlist
    end
    f.env.gn=function(name)
        assert(name=='playlist-pos');return position
    end
    f.env.absolute=function(value) return value end
    f.X.media_kind=function(path)
        return watch and path~=playlist[2].filename and 'Movies' or 'Music'
    end
    f.X.watch_source_identity=function() return nil end
    f.X.queue_track_title=function(item)
        titled[#titled+1]=item.id;return item.title
    end
    local snapshot=upvalue(upvalue(upvalue(f.X.jam_start,'join'),'host_tick'),'snapshot')
    local room={watch=watch,interactive=true,revision=0}
    local queue,paths,indices,pl,pos=snapshot(room)
    assert(pl==playlist and pos==3,'Snapshot changed the original playlist or current index')
    assert(paths[103]==playlist[3].filename and indices[103]==3,
        'Current-item controls lost their original path or playlist index')
    if watch then
        assert(#queue==5 and queue[1].place=='past' and queue[3].id==103
            and queue[3].place=='current' and queue[5].place=='next',
            'Watch must preserve the ordered video queue for shared previous/next controls')
        assert(paths[101]==playlist[1].filename and indices[101]==1
            and paths[105]==playlist[5].filename and indices[105]==5,
            'Shared video navigation must retain the original host playlist indices')
        assert(queue[2].id==102 and queue[2].place=='unavailable' and queue[2].title=='—'
            and not paths[102] and indices[102]==2 and #titled==4,
            'Non-video queue entries must keep their position without publishing their titles or enabling playback')
        for _,row in ipairs(queue) do
            assert(row.filename==nil and row.path==nil,'Published video queue rows must never contain source paths')
        end
    else
        assert(#queue==5 and #titled==5,'Music Jams lost its shared queue')
        assert(queue[1].id==101 and queue[1].place=='past' and queue[3].place=='current'
            and queue[5].place=='next' and paths[105]==playlist[5].filename and indices[105]==5,
            'Music Jams queue ordering or control indices changed')
    end
    position=-1
    queue,paths,indices,pl,pos=snapshot(room)
    assert(pl==playlist and pos==0,'Idle snapshot changed the original playlist or sentinel index')
    if watch then
        assert(#queue==0 and next(paths)==nil and next(indices)==nil,
            'Idle Watch shared a queued item without a current entry')
    else
        assert(#queue==5 and queue[1].place=='next' and indices[103]==3,
            'Idle Music Jams lost the available queue')
    end
    if watch then
        for index=6,250 do
            playlist[index]={id=100+index,filename='/private/item-'..index,title='Private item '..index}
        end
        position=150;titled={}
        queue,paths,indices,pl,pos=snapshot(room)
        assert(#queue==120 and #titled==120 and pos==151,
            'A large Watch queue must remain bounded and retain the selected video')
        assert(paths[250]==playlist[150].filename and indices[250]==150
            and paths[251]==playlist[151].filename and indices[251]==151
            and paths[252]==playlist[152].filename and indices[252]==152,
            'The bounded window must retain the current video and both adjacent controls')
        assert(not paths[101] and not indices[350],
            'Entries outside the published Watch window must not be inspected for sharing')
    end
end

print('Watch controls preserve newer actions, bounded video navigation and idle queue privacy')
