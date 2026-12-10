local function load_module(name,env)
    local chunk
    if setfenv then chunk=assert(loadfile(name));setfenv(chunk,env)
    else chunk=assert(loadfile(name,'t',env)) end
    chunk()
end

local function controls_fixture()
    local f={props={speed=1,aid=2,sid=1,['secondary-sid']=3,['sub-delay']=.2,
        ['secondary-sub-delay']=-.4,['sub-visibility']=true,['secondary-sub-visibility']=true,
        ['sub-pos']=100,['secondary-sub-pos']=0,
        ['track-list']={{type='audio',id=2,title='Main',lang='eng',codec='aac'},
            {type='audio',id=5,title='https://private.invalid/key',lang='eng'},
            {type='sub',id=1,title='English',lang='eng',codec='ass'},
            {type='sub',id=3,title='Japanese',lang='jpn',codec='subrip'}}},calls={},sent={}}
    local env=setmetatable({X={}}, {__index=_G})
    env.mp={get_property_native=function(key) return f.props[key] end,
        set_property=function(key,value)
            f.calls[#f.calls+1]={key,value};f.props[key]=tonumber(value) or value
        end,
        set_property_bool=function(key,value) f.props[key]=value end,
        set_property_number=function(key,value) f.props[key]=value end,
        observe_property=function() end}
    env.gn=function(key,default) return tonumber(f.props[key]) or default end
    env.gb=function(key,default) if f.props[key]==nil then return default end;return f.props[key] end
    env.X.jam_room=function() return f.room end
    env.X.jam_can_control=function(r) return r and r.state and r.state.interactive end
    env.X.jam_settings=function(patch) f.sent[#f.sent+1]=patch;return true end
    env.X.jam_control=function(action,value) f.sent[#f.sent+1]={action=action,value=value} end
    env.X.jam_guest_media=function() return f.room,{},20 end
    env.X.ui_text=function(value) return value end
    env.toast=function(value) f.toast=value end
    env.set_mode=function(value) f.mode=value end
    env.utils={parse_json=function() return f.mailbox end}
    env.io={open=function() return {read=function() return 'mailbox' end,close=function() end} end}
    load_module('kairo-modules/system/media/watch_controls.lua',env)
    f.X=env.X
    f.room={watch=true,role='host'}
    return f
end

do
    local f=controls_fixture()
    local state=f.X.jam_watch_state()
    assert(state.speed==1000 and state.aid==2 and state.sid==1 and state.secondary_sid==3)
    assert(state.sub_delay==200 and state.secondary_sub_delay==-400)
    assert(state.audio_tracks[2].title=='Audio 5','Private stream labels must not enter room controls')
    f.props['track-list'][1].title=string.rep('音',54)
    assert(f.X.jam_watch_state().audio_tracks[1].title==string.rep('音',53),'Track titles must end on UTF-8 boundaries')
    f.props['track-list'][1].title='Bad '..string.char(233)..' text'
    assert(f.X.jam_watch_state().audio_tracks[1].title=='Audio 2','Invalid UTF-8 must not reach room JSON')
    for _,patch in ipairs({{}, {speed=249}, {speed=4001}, {speed=1/0}, {aid=6}, {sid=3,secondary_sid=3},
        {secondary_sid=1}, {sub_visibility=1}, {sub_delay=300001}, {sub_pos=-1}, {unknown=true}}) do
        assert(f.X.jam_watch_validate(patch,state)==nil,'Invalid settings were accepted')
    end
    assert(f.X.jam_watch_validate({speed=1000},{})==nil,'Absent remote state must be safe')
    local patch=f.X.jam_watch_validate({sid=3},state)
    assert(patch.sid==3 and patch.secondary_sid==0,'Moving the secondary track to primary must clear the duplicate')
    assert(f.X.jam_watch_change({sid=3,speed=1500,secondary_sub_delay=-750}))
    assert(f.calls[1][1]=='secondary-sid' and f.calls[1][2]=='no','Clear the secondary track before changing primary')
    assert(f.props.sid==3 and f.props.speed==1.5 and f.props['secondary-sub-delay']==-.75)
    f.room={watch=true,role='guest',state={watch=state,interactive=false}}
    assert(not f.X.jam_watch_change({speed=1250}) and #f.sent==0,'Host-only guest setting escaped')
    local rows=f.X.jam_watch_rows('watch-speed')
    rows[2].fn()
    assert(f.toast=='Host controls playback' and #f.sent==0)
    f.room.state.interactive=true
    assert(f.X.jam_watch_change({sub_visibility=false,secondary_sub_delay=300}))
    assert(#f.sent==1 and f.sent[1].sub_visibility==false and f.sent[1].secondary_sub_delay==300)
end

do
    local f=controls_fixture()
    f.room={watch=true,role='guest',volume_path='fixture',state={epoch='7',interactive=true,
        track={id=4},watch=f.X.jam_watch_state()}}
    f.mailbox={commands={
        {sequence=1,epoch='6',track_id=4,action='seek-relative',seconds=5},
        {sequence=2,epoch='7',track_id=9,action='pause'},
        {sequence=3,epoch='7',track_id=4,action='seek-relative',seconds=5},
        {sequence=4,epoch='7',track_id=4,action='seek-relative',seconds=5},
        {sequence=5,epoch='7',track_id=4,action='settings',settings={speed=1250}}}}
    f.X.jam_watch_child_commands(f.room)
    assert(#f.sent==3 and f.sent[1].value==25 and f.sent[2].value==30 and f.sent[3].speed==1250,
        'Ordered child changes must retain relative seeks and reject stale track/epoch messages')
    f.X.jam_watch_child_commands(f.room)
    assert(#f.sent==3,'Repeated mailbox data must not replay commands')
    f.room.state.interactive=false
    f.mailbox={commands={{sequence=6,epoch='7',track_id=4,action='play'}}}
    f.X.jam_watch_child_commands(f.room)
    assert(#f.sent==3,'Host-only child control escaped')
end

do
    local f=controls_fixture()
    local catalog=f.props['track-list']
    for id=6,75 do catalog[#catalog+1]={type='audio',id=id,title='Audio '..id} end
    f.props.aid=75
    local state=f.X.jam_watch_state()
    assert(#state.audio_tracks==64 and state.aid==75,'Bounded catalogs must retain the selected track')
    assert(state.audio_tracks[#state.audio_tracks].id==75)
end

local function child_fixture()
    local f={now=1,props={['time-pos']=2,['demuxer-start-time']=12,['eof-reached']=false},
        events={},observers={},keys={},timers={},files={},json={},counter=0,messages={}}
    local util={}
    util.format_json=function(value)
        f.counter=f.counter+1
        local key='json'..f.counter;f.json[key]=value;return key
    end
    util.parse_json=function(value) return f.json[value] end
    local env=setmetatable({}, {__index=_G})
    env.require=function(name)
        if name=='mp.utils' then return util end
        if name=='mp.options' then return {read_options=function(opts) opts.path='fixture';opts.stream='http://fixture/audio/' end} end
        error(name)
    end
    env.io={open=function(path,mode)
        if mode=='rb' then
            if not f.files[path] then return end
            return {read=function() return f.files[path] end,close=function() return true end}
        end
        return {write=function(_,value) f.files[path]=value;return true end,close=function() return true end}
    end}
    env.mp={
        get_time=function() return f.now end,
        get_property_native=function(key) return f.props[key] end,
        set_property_native=function(key,value) f.props[key]=value end,
        set_property_number=function(key,value) f.props[key]=value end,
        set_property_bool=function(key,value) f.props[key]=value end,
        get_property_number=function(key,default) return tonumber(f.props[key]) or default end,
        get_property_bool=function(key,default) if f.props[key]==nil then return default end;return f.props[key] end,
        add_periodic_timer=function(_,callback) f.timers[#f.timers+1]=callback end,
        register_event=function(name,callback) f.events[name]=callback end,
        observe_property=function(name,_,callback) f.observers[name]=callback end,
        register_script_message=function(name,callback) f.messages[name]=callback end,
        add_forced_key_binding=function(key,_,callback) f.keys[key]=callback end,
        commandv=function(...) f.command={...} end,
        osd_message=function(value) f.toast=value end}
    load_module('kairo-modules/system/assets/jams-volume.lua',env)
    function f:state(value)
        self.files['fixture.watch']=util.format_json(value)
        self.timers[2]()
    end
    function f:control()
        local data=util.parse_json(self.files['fixture.control'])
        return data and data.commands[#data.commands],data and data.commands
    end
    return f
end

do
    local f=child_fixture()
    local state={epoch='7',paused=false,speed=1.5,interactive=true,can_seek=true,track_id=4,
        source_start=30,clock_offset=10,watch={sub_delay=200,secondary_sub_delay=-400,
        sub_visibility=true,secondary_sub_visibility=false,sub_pos=100,secondary_sub_pos=0}}
    f:state(state);f.events['file-loaded']();f.now=2
    assert(f.props.speed==1.5 and f.props['sub-delay']==0 and f.props['secondary-sub-delay']==0)
    assert(f.props['secondary-sub-visibility']==false)
    f.observers.speed('speed',1.5);f.observers.pause('pause',false)
    assert(not f:control(),'Applying shared state must not create feedback commands')
    f.observers.speed('speed',1.75)
    assert(f:control().settings.speed==1750 and f.props.speed==1.5)
    f.keys[']']();f.keys[']']()
    assert(f:control().settings.speed==2250,'Rapid speed changes must accumulate before host acknowledgment')
    f.observers['sub-delay']('sub-delay',.1)
    assert(f:control().settings.sub_delay==300,'Native subtitle timing is a delta against the room delay')
    f.keys.SPACE();assert(f:control().action=='toggle')
    f.events.seek();assert(f:control().position==34000,'Native seek must map the HLS clock back to source time')
    state.paused=true;f:state(state);f.props['eof-reached']=true
    f.observers.pause('pause',false)
    assert(f:control().action=='play','A retained EOF must still allow native Play to reach the host')
    state.paused=false;f.props['eof-reached']=false
    state.interactive=false;f:state(state)
    local _,before=f:control();local count=#before
    f.observers.pause('pause',true);f.keys[']']()
    local _,after=f:control()
    assert(#after==count and f.props.pause==false and f.toast=='Host controls playback')
    f.events.seek();assert(f.command[1]=='seek','Denied local seeks must restore shared playback')
end

print('Watch controls: host, guest, child bridge and permissions passed')
