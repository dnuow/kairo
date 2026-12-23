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

local function fixture(auto)
    local source_url='https://fixture.invalid/watch'
    local f={now=10,calls={},aborted={},observers={},refreshes=0,props={pause=false,['time-pos']=3.523,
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
        abort_async_command=function(job) f.aborted[#f.aborted+1]=job end,
        add_timeout=function(_,fn) return {kill=function() end,fire=fn} end}
    local X=env.X
    f.source={video={url=source_url,headers='',cookies=''},can_seek=true,live=false}
    X.path_slashes=function(value) return value:gsub('\\','/') end
    X.watch_source_identity=function(value) return value==source_url and value end
    X.watch_source_url=function() return nil end
    X.watch_source_get=function() return f.source end
    X.watch_source_refresh=function(value,callback)
        assert(value==source_url);f.refreshes=f.refreshes+1;callback(f.source)
    end
    X.watch_quality_plan=function()
        return {vf='null',preset='veryfast',crf=18,gop=12,video_kbps=48000,bufsize_kbps=12000,audio_kbps=192}
    end
    load_module('kairo-modules/system/media/watch_sync.lua',env)
    load_module('kairo-modules/system/media/jams.lua',env)
    f.room={video_codec=not auto and 'libx264' or nil,role='host',watch=true,id='fixture',epoch=1,track=7,path=source_url,guest_count=1}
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
    assert((f.encoder or auto and f.room.video_probe) and #f.calls==1)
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

local function options(args,key)
    local found={}
    for i,value in ipairs(args) do if value==key then found[#found+1]=args[i+1] end end
    return found
end

-- The capability check must encode disposable frames, never stream a URL
-- (or its credentials) through every candidate to discover a missing GPU.
for target,codec in ipairs({'h264_nvenc','h264_qsv','h264_amf','libx264'}) do
    local f=fixture(true)
    for i=1,math.min(3,target) do
        local probe=f.calls[i]
        local args=probe.spec.args
        assert(options(args,'-i')[1]:match('^color=') and options(args,'-frames:v')[1]=='3')
        f.begin(f.room,f.room.path)
        assert(#f.calls==i and not f.room.encoder,'Concurrent probes')
        probe.callback(true,{status=i==target and 0 or 1})
    end
    assert(f.room.video_codec==codec and not f.room.video_probe)
    f.begin(f.room,f.room.path)
    local job=f.calls[#f.calls]
    local args=job.spec.args
    assert(options(args,'-c:v')[1]==codec and options(args,'-maxrate')[1]=='48000k'
        and options(args,'-bufsize')[1]=='12000k' and options(args,'-g')[1]=='12')
    if target<4 then
        assert(options(args,'-bf')[1]=='0' and options(args,'-pix_fmt')[1]==(target==1 and 'yuv420p' or 'nv12'))
        assert(options(args,target==1 and '-forced-idr' or '-forced_idr')[1]=='1')
        job.callback(true,{status=1,stderr='['..codec..'] Device failed'})
        assert(f.room.seek and not f.room.encoder and not f.room.refresh_source and not f.room.encoder_error)
        f.room.epoch=f.room.epoch+1;f.room.seek=false
        f.begin(f.room,f.room.path)
        local cpu=f.calls[#f.calls].spec.args
        assert(options(cpu,'-c:v')[1]=='libx264' and options(cpu,'-crf')[1]=='18')
        assert(options(cpu,'-hls_segment_filename')[1]~=options(args,'-hls_segment_filename')[1])
        assert(options(cpu,'-vf')[1]==options(args,'-vf')[1])
    end
end

do
    local f=fixture(true)
    local first=f.calls[1]
    f.room.video_probe.timer.fire()
    assert(f.aborted[1]==1 and #f.calls==2)
    first.callback(true,{status=0})
    assert(not f.room.video_codec and f.room.video_probe.job==2)
    upvalue(f.X.jam_room,'room',{})
    f.calls[2].callback(true,{status=0})
    assert(not f.room.video_codec and #f.calls==2)
end

do
    local f=fixture(true)
    f:complete();f.begin(f.room,f.room.path)
    f.calls[2].callback(true,{status=1,stderr='Error opening input: HTTP 403'})
    assert(f.room.refresh_source and f.room.video_codec=='h264_nvenc',
        'A network input failure must not disable the video encoder')
end

do
    local f=fixture();local args=f.calls[1].spec.args
    assert(#options(args,'-readrate')==0 and #options(args,'-af')==0,
        'Video-only Watch must not pace discarded input preroll or add an unmapped audio filter')
    assert(options(args,'-vf')[1]=='null,realtime=speed=1.000'
        and options(args,'-ss')[1]=='3.523',
        'Watch must retain accurate source seeking and pace decoded frames after its existing video filters')
    assert(options(args,'-hls_time')[1]=='0.5' and options(args,'-hls_list_size')[1]=='6',
        'Frame pacing must retain the established segment duration and bounded media window')
    f.props.speed=1.25;f.source.audio=f.source.video
    local plan=f.X.watch_quality_plan
    f.X.watch_quality_plan=function(...)
        local value=plan(...);value.vf='fps=30,null';return value
    end
    f.begin(f.room,f.room.path)
    args=f.calls[#f.calls].spec.args
    assert(options(args,'-vf')[1]=='fps=30,null,realtime=speed=1.250'
        and options(args,'-af')[1]=='arealtime=speed=1.250' and #options(args,'-readrate')==0,
        'Economy frame selection must precede pacing and audio/video must use the same shared speed')
    for _,arg in ipairs(args) do
        assert(not arg:find('setpts',1,true) and not arg:find('atempo',1,true),
            'Wall-clock pacing must not rewrite source timestamps or audio tempo')
    end
    f.props.aid='no';f.begin(f.room,f.room.path)
    assert(#options(f.calls[#f.calls].spec.args,'-af')==0,
        'Disabled Watch audio must not install an audio pacing filter')
end

do
    local f=fixture();f.props.speed=1.25
    f.source.video.headers='X-Fixture-Video: 1\r\n'
    f.source.audio={url='https://fixture.invalid/audio',headers='X-Fixture-Audio: 1\r\n',cookies=''}
    f.source.audio_index=0;f.source.video_index=1
    f.begin(f.room,f.room.path)
    local args=f.calls[#f.calls].spec.args
    assert(#options(args,'-i')==2 and #options(args,'-ss')==2 and #options(args,'-readrate')==0,
        'Split Watch inputs must both seek accurately without input preroll pacing')
    local headers=options(args,'-headers');local maps=options(args,'-map')
    assert(headers[1]=='X-Fixture-Video: 1\r\n' and headers[2]=='X-Fixture-Audio: 1\r\n'
        and maps[1]=='1:0' and maps[2]=='0:1',
        'Output pacing must retain per-input credentials and selected audio/video stream mapping')
    assert(options(args,'-vf')[1]=='null,realtime=speed=1.250'
        and options(args,'-af')[1]=='arealtime=speed=1.250',
        'Split outputs must share the same pacing speed without changing their clocks')
end

do
    local f=fixture();f.room.watch=false;f.room.path='/fixture/music.flac';f.props.speed=1.25
    f.env.absolute=function(value) return value end
    f.X.media_kind=function() return 'Music' end
    f.env.utils.file_info=function() return {is_file=true} end
    f.begin(f.room,f.room.path)
    local args=f.calls[#f.calls].spec.args
    assert(options(args,'-readrate')[1]=='1.250' and #options(args,'-vf')==0 and #options(args,'-af')==0,
        'Music Jams must retain its existing input pacing and audio path')
end

for _,case in ipairs({{watch=true,target=0,want=1},{watch=true,target=1,want=1},
    {watch=true,target=2,want=2},{watch=false,target=0,want=1},
    {watch=false,target=1,want=1,pcm='ready'},{watch=false,target=1,want=1,pcm='late'}}) do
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
    if case.pcm then
        e.pcm='-s16le-44100-2.pcm'
        f.upload(f.room)
        f.now=f.now+.24;f.upload(f.room)
        assert(requests==0,'AAC must not start separately while the first PCM upload retries')
        if case.pcm=='ready' then e.pcm_sent=0 else f.now=f.now+.27 end
    end
    f.upload(f.room)
    assert(requests==1 and published:match('#EXT%-X%-TARGETDURATION:(%d+)')==tostring(case.want),
        'Published Watch and Music target durations must be positive without changing larger values')
    assert(published:gsub('#EXT%-X%-TARGETDURATION:%d+','TARGET')
        ==manifest:gsub('#EXT%-X%-TARGETDURATION:%d+','TARGET'),
        'Target normalization must preserve segment durations, sequence and the bounded window')
    finish(200)
    assert(e.sent_list==published and (not case.watch or e.published_end==e.start_position+1.5),
        'Publication must retain the normalized manifest and actual media clock')
    f.upload(f.room)
    assert(requests==1,'An unchanged normalized manifest must not be uploaded repeatedly')
end

do
    local f=fixture();local e=f.encoder
    f.room.url='https://fixture.invalid/host'
    e.sent={['s00000001.ts']=true,['s00000002.ts']=true}
    local manifest='#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:0\n'
        ..'#EXTINF:0.500000,\ns00000000.ts\n#EXTINF:0.500000,\ns00000001.ts\n'
        ..'#EXTINF:0.500000,\ns00000002.ts\n'
    upvalue(f.upload,'spool_read',function() return manifest end)
    f.env.utils.file_info=function(name)
        assert(name:sub(-12)=='s00000000.ts');return {is_file=true,size=117500}
    end
    f.env.io={open=function()
        return {write=function() return true end,close=function() end}
    end}
    local requests,samples={},{}
    f.X.watch_quality_sample=function(_,sample) samples[#samples+1]=sample;return false end
    upvalue(f.upload,'request',function(url,method,file,callback)
        assert(method=='PUT');requests[#requests+1]={url=url,file=file,finish=callback};return #requests
    end)
    f.upload(f.room);f.now=10.1;requests[1].finish(503)
    assert(#samples==0 and not e.sent['s00000000.ts'],
        'A failed segment upload must not be measured as successfully offered media')
    f.upload(f.room);f.now=10.3;requests[2].finish(200)
    assert(#samples==1 and samples[1].kind=='upload' and samples[1].bytes==117500
        and samples[1].segment=='s00000000.ts' and samples[1].duration==.5
        and samples[1].epoch=='1' and samples[1].paused==true,
        'A successful TS upload must report its actual bytes and media duration even during a display hold')
    assert(e.sent['s00000000.ts'] and #requests==3 and requests[3].url:sub(-9)=='live.m3u8',
        'Successful media publication must continue through the existing bounded manifest path')
    requests[3].finish(200);f.upload(f.room)
    assert(#samples==1 and #requests==3,
        'A manifest and an already uploaded segment must not add duplicate demand samples')
end

do
    local f=fixture();f.env.prefs={watch_quality='Auto'}
    load_module('kairo-modules/system/media/watch_quality.lua',f.env)
    f.X.watch_quality_plan(f.room,24)
    f.room.watch_quality.index=2;f.room.watch_quality.cap=966
    f.source.audio=f.source.video;f.begin(f.room,f.room.path)
    local args=f.calls[#f.calls].spec.args
    assert(options(args,'-maxrate')[1]=='966k' and options(args,'-bufsize')[1]=='241k'
        and options(args,'-b:a')[1]=='192k',
        'The real Watch encoder must apply its measured video budget and bounded VBV while retaining profile audio')
end

for _,case in ipairs({'held','short','playing','frozen','replaced','retired','music'}) do
    local f=fixture();local e=f.encoder
    f.room.url='https://fixture.invalid/host'
    if case=='music' then f.room.watch=false end
    if case=='playing' then f.room.watch_sync.held=false;f.props.pause=false end
    if case=='frozen' then e.frozen=true end
    local manifest='#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXT-X-MEDIA-SEQUENCE:0\n'
    for i=0,(case=='short' and 3 or 4) do
        local name=string.format('s%08d.ts',i)
        e.sent[name]=true;manifest=manifest..'#EXTINF:0.500000,\n'..name..'\n'
    end
    upvalue(f.upload,'spool_read',function() return manifest end)
    f.env.io={open=function()
        return {write=function() return true end,close=function() end}
    end}
    local finish
    upvalue(f.upload,'request',function(_,_,_,callback) finish=callback;return 2 end)
    f.upload(f.room)
    assert(#f.aborted==0,'Production alone cannot freeze an encoder before manifest publication')
    finish(503)
    assert(#f.aborted==0,'A failed manifest upload must retain the running encoder')
    f.upload(f.room)
    if case=='replaced' then f.room.encoder={job=3}
    elseif case=='retired' then upvalue(f.X.jam_room,'room',{}) end
    finish(200)
    if case=='held' then
        assert(#f.aborted==1 and f.aborted[1]==e.job and e.frozen and e.published_end==e.start_position+2.5,
            'Successful publication must freeze a full held buffer immediately instead of waiting for the next host tick')
        f:complete()
        assert(not f.room.refresh_source and f.room.encoder==e and e.frozen,
            'An immediate publication freeze must retain the same encoder session when its job completes')
    else
        assert(#f.aborted==0,'Publication may stop only the current active held Watch encoder: '..case)
    end
end

print('Watch encoder: held EOF recovery, requested pause, frozen buffers, ownership and manifest publication passed')
