-- A prefetched song can briefly disappear from the two relay slots while
-- mpv switches files. It must be eligible for upload again on the next poll.
local function noop() end
local env=setmetatable({
    X={},mp={observe_property=noop,register_event=noop},
    require=function(name)
        if name=='mp.options' then return {read_options=noop} end
        return require(name)
    end
},{__index=_G})
assert(loadfile('kairo-modules/system/media/jams.lua','t',env))()
local function upvalue(fn,key)
    local i=1
    while true do
        local name,value=debug.getupvalue(fn,i)
        assert(name,'missing '..key)
        if name==key then return value end
        i=i+1
    end
end
local tick=upvalue(upvalue(env.X.jam_start,'join'),'host_tick')
local retain=upvalue(tick,'retain_track_copies')
local host={copy_sent={[1]=true,[2]=true,[3]=true}}
retain(host,2,3)
assert(not host.copy_sent[1] and host.copy_sent[2] and host.copy_sent[3])
retain(host,nil,4)
retain(host,3,4)
assert(not host.copy_sent[3],'guest lost the prefetched copy during the queue gap')
host.copy_sent[3]=true
retain(host,3,4)
assert(host.copy_sent[3],'stable queue should not upload the same song twice')

local function fixture()
    local f={jobs={},now=0,source={is_file=true,size=1000}}
    local function noop() end
    local test_env=setmetatable({
        X={media_kind=function() return 'Music' end},
        mp={
            observe_property=noop,register_event=noop,get_property_native=noop,
            abort_async_command=noop,get_time=function() return f.now end,
            command_native_async=function(spec,cb)
                local job={args=spec.args,complete=cb}
                f.jobs[#f.jobs+1]=job
                return #f.jobs
            end,
        },
        require=function() return {read_options=noop} end,
        absolute=function(p) return p end,path=function(p) return p end,read=function() return {} end,
        os={getenv=noop,remove=function() return true end},
        gn=function(key,default) if key=='duration' then return f.duration or 0 end return default end,
        utils={file_info=function(name)
            if name=='/song.wav' then return f.source end
            if name:match('%.mka$') and f.output_size then return {size=f.output_size} end
        end,parse_json=noop},
    },{__index=_G})
    assert(loadfile('kairo-modules/system/media/jams.lua','t',test_env))()
    local tick=upvalue(upvalue(test_env.X.jam_start,'join'),'host_tick')
    f.share=upvalue(tick,'share_track_copy')
    f.retain=upvalue(tick,'retain_track_copies')
    f.host={transport={},stem='/fixture',url='https://fixture.invalid/room'}
    assert(debug.getupvalue(test_env.X.jam_room,1)=='room')
    debug.setupvalue(test_env.X.jam_room,1,f.host)
    function f:try(path)
        self.share(self.host,1,nil,{[1]=path or '/song.wav'})
    end
    function f:complete(status,stdout)
        self.jobs[#self.jobs].complete(true,{status=status,stdout=stdout or ''})
    end
    return f
end

do
    local f=fixture()
    f:try();f:complete(1)
    assert(not f.host.copy_sent[1] and not f.host.copy_upload,
        'a transient remux failure must not mark the copy sent')
    f:try()
    assert(#f.jobs==1,'retry must not run on every poll')
    f.now=1;f:try()
    assert(#f.jobs==2,'the current copy should retry after backoff')
    f.output_size=128;f:complete(0)
    assert(#f.jobs==3 and not f.host.copy_sent[1],'the relay has not acknowledged the upload yet')
    f:complete(0,'\n200')
    f:try()
    assert(f.host.copy_sent[1] and not f.host.copy_send_retry[1] and #f.jobs==3,
        'an acknowledged copy must not upload again')
end

do
    local f=fixture()
    f.source=nil;f:try()
    f.source={is_file=true,size=1000};f:try()
    assert(#f.jobs==0,'a temporarily unavailable file must respect backoff')
    f.now=1;f:try()
    assert(#f.jobs==1,'a local file should be eligible once it reappears')
end

do
    local f=fixture()
    for _,now in ipairs({0,1,3}) do f.now=now;f:try();f:complete(1) end
    f.now=60;f:try()
    assert(#f.jobs==3,'remux retries must stop after three attempts')
    f.retain(f.host,2,3)
    assert(f.host.copy_send_retry[1]==nil,'evict retry state when the track leaves both slots')
    f:try()
    assert(#f.jobs==4,'a track that returns to a retained slot can be tried again')
end

do
    local f=fixture()
    f:try('https://fixture.invalid/song.wav')
    f.now=60;f:try()
    assert(#f.jobs==0,'a nonlocal source must not be retried in the same slot')
    f.retain(f.host,2,3)
    f.duration=721;f:try()
    f.now=120;f:try()
    assert(#f.jobs==0,'a long current track must not be remuxed repeatedly')
end

do
    local f=fixture()
    f:try();f.output_size=64*1024*1024;f:complete(0)
    f.now=60;f:try()
    assert(#f.jobs==1,'an oversized remux must not upload or retry')
end

do
    local f=fixture()
    f:try();f.output_size=128;f:complete(0);f:complete(0,'\n503')
    f:try()
    assert(#f.jobs==2,'a temporary relay error must back off')
    f.now=1;f:try();f:complete(0);f:complete(0,'\n403')
    f.now=60;f:try()
    assert(#f.jobs==4,'a disallowed upload must not retry')
end

do
    local f=fixture()
    f:try()
    f.retain(f.host,2,3)
    f:complete(1)
    assert(not f.host.copy_upload and not f.host.copy_send_retry[1],
        'a retired subprocess callback must not recreate retry state')
end

print('Jam copy retention and bounded retries passed')
