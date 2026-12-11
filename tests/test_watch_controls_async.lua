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
        local name=debug.getupvalue(env.X.jam_room,index)
        if not name then break end
        if name=='room' then debug.setupvalue(env.X.jam_room,index,f.room);attached=true;break end
    end
    assert(attached,'Could not attach the isolated room fixture')
    f.X,f.env=env.X,env
    function f:reply(index,status)
        self.calls[index].callback(true,{status=0,stdout='\n'..status})
    end
    return f
end

do
    local f=fixture()
    assert(not f.X.jam_can_control(f.room), 'Watch guests must ignore legacy interactive state')
    f.X.jam_control('pause')
    f.X.jam_control('seek',15)
    f.X.jam_queue('pause',1)
    assert(#f.calls==0, 'A Watch guest sent a playback request')
    f.room.role='host'
    f.room.interactive=false
    f.X.jam_toggle_queue()
    assert(not f.room.interactive, 'A Watch host enabled guest controls')
end

for _,track in ipairs({1,2}) do
    local f=fixture()
    f.room.watch=false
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
    f.X.media_kind=function(path)
        return watch and path~=playlist[2].filename and 'Movies' or 'Music'
    end
    f.X.watch_source_identity=function() return nil end
    f.X.watch_source_url=function() return nil end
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

print('Watch is host-controlled, Music Jams preserve newer actions, bounded video navigation and idle queue privacy')
