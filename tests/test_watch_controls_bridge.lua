local bridge=arg and arg[1] or 'kairo-modules/system/assets/jams-volume.lua'

local function fixture()
    local f={props={['time-pos']=2,['eof-reached']=false},pending={},observers={},events={},timers={},
        files={},json={},serial=0,now=1}
    local utils={}
    function utils.format_json(value)
        f.serial=f.serial+1
        local key='json-'..f.serial
        f.json[key]=value
        return key
    end
    function utils.parse_json(value) return f.json[value] end
    local function set(key,value)
        if f.props[key]~=value then f.props[key]=value;f.pending[key]=true end
    end
    local env=setmetatable({}, {__index=_G})
    env.require=function(name)
        if name=='mp.utils' then return utils end
        assert(name=='mp.options')
        return {read_options=function(options)
            options.path='fixture';options.stream='http://fixture/audio/'
        end}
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
        get_property_number=function(key,default) return tonumber(f.props[key]) or default end,
        get_property_bool=function(key,default) if f.props[key]==nil then return default end;return f.props[key] end,
        get_property=function(key,default) if f.props[key]==nil then return default end;return tostring(f.props[key]) end,
        set_property_native=set,set_property_number=set,set_property_bool=set,
        add_periodic_timer=function(_,callback) f.timers[#f.timers+1]=callback end,
        register_event=function(name,callback) f.events[name]=callback end,
        observe_property=function(name,_,callback) f.observers[name]=callback end,
        register_script_message=function() end,add_forced_key_binding=function() end,
        commandv=function(command,name,payload)
            if command=='script-message' and name=='kairo-watch-subtitles' then
                assert(payload==f.files['fixture.watch'],'Subtitle bridge must forward the original Watch state')
            end
        end,osd_message=function(message) f.message=message end,
    }
    local chunk
    if setfenv then chunk=assert(loadfile(bridge));setfenv(chunk,env)
    else chunk=assert(loadfile(bridge,'t',env)) end
    chunk()
    f.shared={epoch='7',paused=false,speed=1.5,interactive=true,can_seek=true,track_id=4,
        watch={speed=1500,sub_delay=1250,secondary_sub_delay=-500,sub_visibility=true,
            secondary_sub_visibility=true,sub_pos=100,secondary_sub_pos=0}}
    function f:tick()
        self.files['fixture.watch']=utils.format_json(self.shared)
        self.timers[2]()
    end
    function f:dispatch()
        -- mpv coalesces property notifications before delivering their current values.
        for _=1,20 do
            local pending=self.pending
            self.pending={}
            if next(pending)==nil then return end
            for key in pairs(pending) do
                if self.observers[key] then self.observers[key](key,self.props[key]) end
            end
        end
        error('Shared state created an observer feedback loop')
    end
    function f:commands()
        local data=utils.parse_json(self.files['fixture.control'])
        return data and data.commands or {}
    end
    f.set=set
    f:tick();f.events['file-loaded']();f:dispatch()
    assert(#f:commands()==0,'Initial host state produced guest commands')
    return f
end

for _,change in ipairs({
    {property='speed',value=1.75,restored=1.5,setting='speed',wire=1750},
    {property='sub-delay',value=.25,restored=0,setting='sub_delay',wire=1500},
    {property='secondary-sub-delay',value=-.25,restored=0,setting='secondary_sub_delay',wire=-750},
    {property='pause',value=true,restored=false,action='pause'},
}) do
    local f=fixture()
    f.set(change.property,change.value)
    f:tick()
    assert(f.props[change.property]==change.value,
        'An unchanged room poll erased native '..change.property..' before its observer ran')
    assert(#f:commands()==0,'Polling fabricated a native edit before notification delivery')
    f:dispatch()
    local commands=f:commands()
    assert(#commands==1,'A native edit must send exactly one command')
    local command=commands[1]
    assert(command.track_id==4 and command.epoch=='7','Native control lost its current track identity')
    if change.setting then
        assert(command.action=='settings' and command.settings[change.setting]==change.wire,
            'Native setting was not sent with the expected value')
    else assert(command.action==change.action,'Native pause did not reach the host') end
    assert(f.props[change.property]==change.restored,'The observer did not restore authoritative playback')
    f:tick();f:dispatch()
    assert(#f:commands()==1,'Restoring authoritative playback created a feedback command')
    if change.setting then
        f.shared.watch[change.setting]=change.wire
        if change.setting=='speed' then f.shared.speed=change.value end
    else f.shared.paused=true end
    f:tick();f:dispatch()
    assert(#f:commands()==1,'Applying the host acknowledgment created a feedback command')
    assert(f.props[change.property]==(change.setting and change.setting:match('_delay$') and 0 or change.value),
        'The host acknowledgment did not apply its native setting')
end

do
    local f=fixture()
    f.shared.speed=2;f.shared.watch.speed=2000;f.shared.paused=true
    f:tick();f:dispatch()
    assert(f.props.speed==2 and f.props.pause==true and #f:commands()==0,
        'A changed host state must apply without guest feedback')
    f.set('speed',1);f.set('pause',false);f.set('sub-delay',.5)
    f.events['file-loaded']();f:dispatch()
    assert(f.props.speed==2 and f.props.pause==true and f.props['sub-delay']==0 and #f:commands()==0,
        'Loading media did not force the existing authoritative settings back onto the player')
end

do
    local f=fixture()
    f.shared.interactive=false;f:tick()
    f.set('speed',2);f:tick();f:dispatch()
    assert(#f:commands()==0 and f.props.speed==1.5 and f.message=='Host controls playback',
        'Deferred native input bypassed host-only controls or failed to restore playback')
end

print('Watch bridge preserves native edits until observers run and avoids state feedback')
