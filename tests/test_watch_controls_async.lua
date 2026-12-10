local function load_module(name,env)
    local chunk
    if setfenv then chunk=assert(loadfile(name));setfenv(chunk,env)
    else chunk=assert(loadfile(name,'t',env)) end
    chunk()
end

local function fixture()
    local f={calls={},encoded={}}
    local env=setmetatable({X={},mode='home'}, {__index=_G})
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
    f.X.media_kind=function() return watch and 'Movies' or 'Music' end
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
        assert(#queue==1 and queue[1].id==103 and queue[1].place=='current',
            'Watch shared entries outside the current playlist item')
        assert(#titled==1 and titled[1]==103 and not paths[101] and not indices[105],
            'Watch inspected or exposed unrelated queued media')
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
end

print('Watch controls preserve newer actions and share only the current playlist item')
