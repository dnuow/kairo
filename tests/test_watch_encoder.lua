local function load_module(name,env)
    local chunk
    if setfenv then chunk=assert(loadfile(name));setfenv(chunk,env)
    else chunk=assert(loadfile(name,'t',env)) end
    chunk()
end

local function upvalue(fn,wanted,replacement)
    for index=1,64 do
        local name,value=debug.getupvalue(fn,index)
        if not name then break end
        if name==wanted then
            if replacement~=nil then debug.setupvalue(fn,index,replacement) end
            return value
        end
    end
    error('Missing fixture upvalue: '..wanted)
end

local function fixture()
    local source_url='https://fixture.invalid/watch'
    local f={now=10,calls={},observers={},refreshes=0,props={pause=false,['time-pos']=3.523,
        duration=90,speed=1,['container-fps']=24,aid='1',path=source_url,
        playlist={{id=7,filename=source_url},{id=8,filename='/media/next.mkv'}},['playlist-pos']=0}}
    local env=setmetatable({X={media_loaded=true},mode='panel'},{__index=_G})
    env.require=function(name)
        assert(name=='mp.options');return {read_options=function() end}
    end
    env.clamp=function(value,low,high) return math.max(low,math.min(high,value)) end
    env.gp=function(name,default) return f.props[name] or default end
    env.gn=function(name,default) return tonumber(f.props[name]) or default end
    env.gb=function(name,default) if f.props[name]==nil then return default end;return f.props[name] end
    env.path=function(value) return value end
    env.read=function() return {ffmpeg='/fixture/ffmpeg'} end
    env.utils={getpid=function() return 42 end,join_path=function(a,b) return a..'/'..b end,
        readdir=function() return {} end,file_info=function() end}
    env.mp={get_time=function() return f.now end,
        get_property_native=function(name) return f.props[name] end,
        register_event=function() end,
        observe_property=function(name,_,callback)
            f.observers[name]=f.observers[name] or {}
            table.insert(f.observers[name],callback)
        end,
        set_property_bool=function(name,value)
            f.props[name]=value
            for _,callback in ipairs(f.observers[name] or {}) do callback(name,value) end
        end,
        command_native_async=function(spec,callback)
            f.calls[#f.calls+1]={spec=spec,callback=callback};return #f.calls
        end,
        abort_async_command=function() end,
        add_timeout=function() return {kill=function() end} end}
    local X=env.X
    f.source={video={url=source_url,headers='',cookies=''},can_seek=true,live=false}
    X.path_slashes=function(value) return value:gsub('\\','/') end
    X.watch_source_identity=function(value) return value==source_url and value end
    X.watch_source_get=function() return f.source end
    X.watch_source_refresh=function(value,callback)
        assert(value==source_url);f.refreshes=f.refreshes+1;callback(f.source)
    end
    X.watch_quality_plan=function()
        return {vf='null',preset='veryfast',crf=18,gop=12,video_kbps=48000,bufsize_kbps=12000,audio_kbps=192}
    end
    load_module('kairo-modules/system/media/watch_sync.lua',env)
    load_module('kairo-modules/system/media/jams.lua',env)
    f.room={role='host',watch=true,id='fixture',epoch=1,track=7,path=source_url,guest_count=1}
    upvalue(X.jam_room,'room',f.room)
    local tick=upvalue(upvalue(X.jam_start,'join'),'host_tick')
    f.begin=upvalue(tick,'begin_encoder')
    f.upload=upvalue(tick,'upload_next')
    f.env=env
    X.watch_sync_start(f.room)
    X.watch_sync_reset(f.room)
    assert(f.props.pause and f.room.watch_sync.held and not X.watch_sync_paused(f.room))
    f.begin(f.room,source_url)
    f.encoder=f.room.encoder
    assert(f.encoder and #f.calls==1)
    function f:complete()
        self.calls[1].callback(true,{status=0,stdout='',stderr=''})
    end
    f.X=X
    return f
end

do
    local f=fixture();local playlist=f.props.playlist
    f:complete()
    assert(not f.room.encoder and f.room.refresh_source and f.room.encoder_retries==1,
        'A clean early network EOF during a readiness hold must refresh the source')
    assert(f.props.pause and not f.X.watch_sync_paused(f.room),
        'Recovery must preserve the temporary hold and requested Play state')
    assert(f.props.playlist==playlist and #playlist==2 and f.props['playlist-pos']==0
        and f.props.path==playlist[1].filename,'Encoder recovery must not replace the host playlist')
    f.now=f.room.encoder_retry_at+.01
    f.begin(f.room,f.room.path)
    assert(f.refreshes==1 and f.room.seek and not f.room.resolving,
        'The bounded retry must invoke source refresh and request a replacement stream')
end

do
    local f=fixture()
    f.X.watch_sync_transport('set pause yes')
    f:complete()
    assert(f.X.watch_sync_paused(f.room) and f.props.pause and f.encoder.finished
        and f.room.encoder==f.encoder and not f.room.refresh_source,
        'A requested pause must not become an automatic recovery or resume')
end

do
    local f=fixture();f.encoder.frozen=true
    f:complete()
    assert(f.room.encoder==f.encoder and f.encoder.frozen and not f.encoder.finished
        and not f.room.refresh_source and not f.room.encoder_error,
        'An intentionally frozen encoder must retain its buffer without source refresh')
end

do
    local f=fixture();local replacement={job=2}
    f.room.encoder=replacement
    f:complete()
    assert(f.room.encoder==replacement and not f.room.refresh_source,
        'Completion of an old encoder must not disturb its replacement')
end

do
    local f=fixture();f.props['time-pos']=89.5
    f:complete()
    assert(f.encoder.finished and f.room.encoder==f.encoder and not f.room.refresh_source,
        'Normal end-of-source completion must not restart the stream')
end

for _,case in ipairs({{watch=true,target=0,want=1},{watch=true,target=1,want=1},
    {watch=true,target=2,want=2},{watch=false,target=0,want=0}}) do
    local f=fixture();local e=f.encoder
    f.room.watch=case.watch;f.room.url='https://fixture.invalid/host'
    e.sent={['s00000000.ts']=true,['s00000001.ts']=true,['s00000002.ts']=true}
    local manifest='#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:'..case.target
        ..'\n#EXT-X-MEDIA-SEQUENCE:0\n#EXTINF:0.500000,\ns00000000.ts\n'
        ..'#EXTINF:0.500000,\ns00000001.ts\n#EXTINF:0.500000,\ns00000002.ts\n'
    upvalue(f.upload,'spool_read',function(_,name)
        assert(name=='live.m3u8');return manifest
    end)
    local published,finish,requests
    requests=0
    f.env.io={open=function(name,mode)
        assert(name:sub(-11)=='upload.m3u8' and mode=='wb')
        return {write=function(_,value) published=value;return true end,close=function() end}
    end}
    upvalue(f.upload,'request',function(url,method,file,callback)
        assert(url==f.room.url..'/audio/1/live.m3u8' and method=='PUT'
            and file:sub(-11)=='upload.m3u8')
        requests=requests+1;finish=callback;return requests
    end)
    f.upload(f.room)
    assert(requests==1 and published:match('#EXT%-X%-TARGETDURATION:(%d+)')==tostring(case.want),
        'Published Watch target duration must be positive without changing Music or larger values')
    assert(published:gsub('#EXT%-X%-TARGETDURATION:%d+','TARGET')
        ==manifest:gsub('#EXT%-X%-TARGETDURATION:%d+','TARGET'),
        'Target normalization must preserve segment durations, sequence and the bounded window')
    finish(200)
    assert(e.sent_list==published and (not case.watch or e.published_end==e.start_position+1.5),
        'Publication must retain the normalized manifest and actual media clock')
    f.upload(f.room)
    assert(requests==1,'An unchanged normalized manifest must not be uploaded repeatedly')
end

print('Watch encoder: held EOF recovery, requested pause, frozen buffers, ownership and manifest publication passed')
