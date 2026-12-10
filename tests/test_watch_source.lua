local module='kairo-modules/system/media/watch_source.lua'

local function check(value,message)
    assert(value,message)
end

local function fixture()
    local f={props={},jsons={},jobs={},timers={},events={},serial=0}
    local env=setmetatable({X={}}, {__index=_G})
    env.mp={
        get_property_native=function(key) return f.props[key] end,
        get_property_number=function(key,default) return tonumber(f.props[key]) or default end,
        get_property_bool=function(key,default)
            if f.props[key]==nil then return default end
            return f.props[key]
        end,
        command_native_async=function(spec,callback)
            f.serial=f.serial+1
            f.jobs[f.serial]={spec=spec,callback=callback}
            return f.serial
        end,
        abort_async_command=function(id) f.jobs[id].aborted=true end,
        add_timeout=function(_,callback)
            local timer={callback=callback,kill=function(self) self.killed=true end}
            f.timers[#f.timers+1]=timer
            return timer
        end,
        register_event=function(name,callback) f.events[name]=callback end,
    }
    env.utils={
        parse_json=function(value) return f.jsons[value] end,
        file_info=function() return nil end,
        join_path=function(a,b) return a..'/'..b end,
    }
    env.gp=function(key,default)
        if f.props[key]==nil then return default end
        return f.props[key]
    end
    env.gn=env.mp.get_property_number
    env.gb=env.mp.get_property_bool
    env.path=function(value) return value end
    env.read=function() return {} end
    env.X.dirname=function(value) return value:match('(.+)/') end
    local chunk
    if setfenv then chunk=assert(loadfile(module));setfenv(chunk,env)
    else chunk=assert(loadfile(module,'t',env)) end
    chunk()
    f.X=env.X
    function f:open(original,stream,info,tracks)
        self.X.watch_source_cancel()
        self.props={path=original,['playlist-pos']=0,['playlist/0/id']=1,
            seekable=true,['partially-seekable']=false,duration=60,
            ['stream-open-filename']=stream,['track-list']=tracks}
        if info then
            self.jsons.initial=info
            self.props['user-data/mpv/ytdl/json-subprocess-result']={status=0,stdout='initial'}
        end
    end
    function f:reply(id,info)
        self.jsons.reply=info
        self.jobs[id].callback(true,{status=0,stdout='reply'})
    end
    return f
end

local function quote(value) return '%'..#value..'%'..value end
local function edl(kind,url)
    return '!new_stream;!delay_open,media_type='..kind..';'..quote(url)
end

do
    local X=fixture().X
    check(X.watch_source_url('ytdl://https://media.example/video')=='https://media.example/video','Web prefixes are normalized')
    for _,url in ipairs({'file:///tmp/media','data:text/plain,video','ftp://media.example/video',
        'https://user:password@media.example/video','https://media.example/video\r\nHeader: value'}) do
        check(X.watch_source_url(url)==nil,'Unsupported or credential-bearing source URL accepted')
    end
end

for _,requested_key in ipairs({'requested_formats','requested_downloads'}) do
    local f=fixture()
    local page='https://pages.example/watch/1'
    local v1,v2='https://video.example/first.mp4','https://video.example/selected.mp4'
    local a1,a2='https://audio.example/first.m4a','https://audio.example/selected.m4a'
    local formats={
        {format_id='v1',url=v1,vcodec='h264',acodec='none',http_headers={Cookie='video_session=private'}},
        {format_id='a1',url=a1,vcodec='none',acodec='aac'},
        {format_id='v2',url=v2,vcodec='h264',acodec='none',http_headers={Authorization='video-token'}},
        {format_id='a2',url=a2,vcodec='none',acodec='aac',http_headers={Authorization='audio-token',['User-Agent']='audio-client'}},
    }
    local info={id='1',webpage_url=page,title='Example video',formats=formats,http_headers={['User-Agent']='page-client'}}
    info[requested_key]={formats[1],formats[2]}
    local stream='edl://'..edl('video',v1)..';'..edl('video',v2)..';'..edl('audio',a1)..';'..edl('audio',a2)
    f:open(page,stream,info,{{type='video',id=2,selected=true},{type='audio',id=2,selected=true}})
    f.props['file-local-options/http-header-fields']={'Cookie: video_session=private'}
    f.props['option-info/http-header-fields/set-locally']=true
    f.props['option-info/http-header-fields/set-from-commandline']=false
    local source=assert(f.X.watch_source_get(page))
    check(source.video.url==v2 and source.audio.url==a2,'The selected EDL tracks must override the initial format request')
    check(source.video.headers:find('Authorization: video-token',1,true),'Selected video headers lost')
    check(source.audio.headers:find('Authorization: audio-token',1,true),'Selected audio headers lost')
    check(source.audio.headers:find('User-Agent: audio-client',1,true),'Per-input user agent lost')
    check(not source.audio.headers:find('video-token',1,true),'Video authorization copied to another audio origin')
    check(not source.audio.headers:find('video_session',1,true),'Inherited video cookie copied to another audio origin')
end

do
    local f=fixture()
    local page='https://pages.example/watch/muxed'
    local initial='https://video.example/movie.mp4?token=initial'
    local function info(url)
        return {id='muxed',webpage_url=page,title='Movie',formats={
            {format_id='muxed',url=url,vcodec='h264',acodec='aac'}}}
    end
    f:open(page,initial,info(initial),{{type='video',id=1,selected=true,['ff-index']=0},
        {type='audio',id=2,selected=true,['ff-index']=2}})
    local source=assert(f.X.watch_source_get(page))
    check(source.audio_index==2,'Initial muxed source must retain the selected audio stream')
    for _,suffix in ipairs({'first','second'}) do
        local result
        f.X.watch_source_refresh(page,function(value) result=value end)
        local refreshed='https://video.example/movie.mp4?token='..suffix
        f:reply(f.serial,info(refreshed))
        check(result and result.video.url==refreshed,'Refreshed media URL was not used')
        check(result.video_index==0 and result.audio_index==2,'Repeated refresh lost the selected muxed streams')
    end
end

do
    local f=fixture()
    local page='https://pages.example/watch/external'
    local video='https://video.example/video.mp4'
    local audio='https://audio.example/external.m4a'
    f:open(page,video,{id='external',webpage_url=page,formats={
        {format_id='video',url=video,vcodec='h264',acodec='aac',http_headers={Authorization='video-private'}}}},
        {{type='video',id=1,selected=true,['ff-index']=0},
            {type='audio',id=2,selected=true,external=true,['external-filename']=audio}})
    local source=assert(f.X.watch_source_get(page))
    check(source.audio.url==audio,'Selected external audio was not retained')
    check(not source.audio.headers:find('video-private',1,true),'External audio inherited video authorization')
end

for _,case in ipairs({
    {url='https://private.example/audio.m4a',trusted=true},
    {url='https://PRIVATE.example:443/audio.m4a',trusted=true},
    {url='https://other.example/audio.m4a',trusted=false},
    {url='https://private.example:8443/audio.m4a',trusted=false},
    {url='http://private.example/audio.m4a',trusted=false},
    {url='http://private.example:443/audio.m4a',trusted=false},
}) do
    local f=fixture()
    local original='kairo-media://fixture/opaque'
    local video='https://private.example/video.mp4'
    local headers={Authorization='Bearer server-private',['X-Tunnel-Token']='tunnel-private',
        ['CF-Access-Client-Secret']='access-private',Cookie='session=server-private'}
    f.X.media_server_is_uri=function(value) return value==original end
    f.X.media_server_metadata=function(value) if value==original then return {title='Server video'} end end
    f.X.media_server_active=function(value)
        if value==original then return {uri=original,source={title='Server video',headers=headers}} end
    end
    f:open(original,video,nil,{{type='video',id=1,selected=true,['ff-index']=0},
        {type='audio',id=2,selected=true,external=true,['external-filename']=case.url}})
    f.props['file-local-options/http-header-fields']={'Authorization: Bearer server-private',
        'X-Tunnel-Token: tunnel-private','CF-Access-Client-Secret: access-private',
        'Cookie: session=server-private','X-Unrelated: inherited-private'}
    f.props['option-info/http-header-fields/set-locally']=true
    f.props['option-info/http-header-fields/set-from-commandline']=false
    f.props.cookies=true
    f.props['cookies-file']='memory://other.example\tFALSE\t/\tFALSE\t0\tambient\tambient-private\n'
    local source=assert(f.X.watch_source_get(original))
    check(source.audio.url==case.url,'Server playback lost the selected external audio')
    for _,value in ipairs({'Bearer server-private','tunnel-private','access-private','session=server-private'}) do
        local included=source.audio.headers:find(value,1,true)~=nil
        check(included==case.trusted,'Server credentials crossed an external-audio origin: '..case.url)
    end
    check(not source.audio.headers:find('inherited-private',1,true),'External audio inherited unrelated file-local headers')
    check(source.audio.cookies=='','External server audio inherited an ambient cookie file')
end

do
    local f=fixture()
    local page='https://pages.example/watch/pending'
    local stream='edl://'..edl('video','https://video.example/pending.mp4')
    f:open(page,stream,nil,{{type='video',id=1,selected=true}})
    local source,first=f.X.watch_source_get(page)
    check(source==nil and first~=nil,'An unresolved source still needs a stable identity')
    local callbacks=0
    f.X.watch_source_refresh(page,function() callbacks=callbacks+1 end)
    local old_job=f.serial
    f.props['track-list']={{type='video',id=2,selected=true}}
    local next_source,second=f.X.watch_source_get(page)
    check(next_source==nil and second~=first,'Changed unresolved selection reused its source identity')
    check(f.jobs[old_job].aborted,'Changing selection must cancel the old resolver')
    f:reply(old_job,{id='pending',url='https://video.example/stale.mp4',vcodec='h264',acodec='none'})
    check(callbacks==0,'A canceled resolver callback changed the active source')
    f.X.watch_source_refresh(page,function() callbacks=callbacks+1 end)
    check(f.serial>old_job,'The replacement unresolved source could not start a resolver')
    local new_job=f.serial
    f.timers[#f.timers].callback()
    check(callbacks==1 and f.jobs[new_job].aborted,'Resolver deadline did not finish and cancel its job')
    f:reply(new_job,{id='pending',url='https://video.example/late.mp4',vcodec='h264',acodec='none'})
    check(callbacks==1,'A late resolver response ran its callback twice')
end

do
    local f=fixture()
    local original='https://old.example/watch'
    local old='https://media.example/old.mp4'
    local stale={id='old',webpage_url=original,title='Old video',formats={
        {url=old,vcodec='h264',acodec='aac',http_headers={Authorization='old-private'}}}}
    local current='https://current.example/direct?token=private'
    f:open(current,current,stale,{{type='video',id=1,selected=true,['ff-index']=0}})
    f.props['media-title']=current
    local source=assert(f.X.watch_source_get(current))
    check(source.info_id==nil and not source.video.headers:find('old-private',1,true),'Unrelated hook metadata was reused')
    check(source.title=='current.example','A signed URL escaped into the shared title')
    check(source.can_seek and not source.live,'Seekable VOD capability changed')
    f.props.seekable=false
    source=assert(f.X.watch_source_get(current))
    check(source.live and not source.can_seek,'A nonseekable live source advertised seeking')
    f.props.seekable=true
    f.props['metadata/by-key/is_live']='true'
    source=assert(f.X.watch_source_get(current))
    check(source.live and not source.can_seek,'Live metadata with a positive duration advertised seeking')
end

do
    local f=fixture()
    local url='https://media.example/video.mp4'
    f:open(url,url,{id='invalid',url=url,vcodec='h264',acodec='aac',
        http_headers={Authorization='bad\r\nInjected: value'}},{{type='video',id=1,selected=true}})
    check(f.X.watch_source_get(url)==nil,'Header line injection was accepted')
end

print('Watch source selection, private headers, repeated refresh, cancellation, live capabilities and URL guards passed')
