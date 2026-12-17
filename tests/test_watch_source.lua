local module='kairo-modules/system/media/watch_source.lua'

local function check(value,message)
    assert(value,message)
end

local function fixture()
    local f={props={},jsons={},jobs={},timers={},events={},serial=0,reads={}}
    local env=setmetatable({X={}}, {__index=_G})
    env.mp={
        get_property_native=function(key) f.reads[key]=(f.reads[key] or 0)+1;return f.props[key] end,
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
    f.X=env.X;f.prefs={};env.prefs=f.prefs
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
    function f:media_request(spec,callback)
        return env.mp.command_native_async(spec,function(ok,result)
            callback(ok and env.utils.parse_json(result.stdout) or nil)
        end)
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

do
    local f=fixture()
    local page='https://soundcloud.com/artist/track'
    local initial='https://audio.example/track.mp3?token=initial'
    local refreshed='https://audio.example/track.mp3?token=refreshed'
    local function info(url)
        return {id='soundcloud-track',webpage_url=page,title='SoundCloud track',
            format_id='http_mp3_128',url=url,acodec='mp3',vcodec='none'}
    end
    f:open(page,initial,info(initial),{{type='audio',id=1,selected=true,['ff-index']=0}})
    local source=assert(f.X.watch_source_get(page))
    check(source.audio.url==initial and not source.video,'SoundCloud must resolve as audio without a video input')
    local result
    f.X.watch_source_refresh(page,function(value) result=value end)
    f:reply(f.serial,info(refreshed))
    check(result and result.audio.url==refreshed and result.audio_index==0,'Refreshing SoundCloud lost its audio source')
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
    {url='https://private.example/audio.m4a'},
    {url='https://PRIVATE.example:443/audio.m4a'},
    {url='https://other.example/audio.m4a'},
    {url='https://private.example:8443/audio.m4a'},
    {url='http://private.example/audio.m4a'},
    {url='http://private.example:443/audio.m4a'},
}) do
    local f=fixture()
    local original='kairo-media://fixture/opaque'
    local video='http://127.0.0.1:49152/private-token/root'
    local routed='http://127.0.0.1:49152/private-token/audio-route'
    local resolved={url=video,title='Server video',headers={}}
    f.X.media_server_is_uri=function(value) return value==original end
    f.X.media_server_metadata=function(value) if value==original then return {title='Server video'} end end
    f.X.media_server_active=function(value)
        if value==original then return {uri=original,proxy_job=123,source=resolved} end
    end
    f.X.media_server_resolve=function(value,callback) check(value==original);callback(resolved) end
    f.X.media_server_proxy_input=function(value,url,callback)
        check(value==original,'External audio must register against the original saved-source identity')
        return f:media_request({action='proxy-register',url=url},callback)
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
    check(f.X.watch_source_get(original)==nil,'External server audio was exposed before proxy registration')
    local source
    f.X.watch_source_refresh(original,function(value) source=value end)
    check(source==nil and f.jobs[1].spec.url==case.url,'The selected external audio URL was not registered asynchronously')
    f:reply(1,{url=routed,headers={}})
    check(source and source.audio.url==routed,'External server audio did not use its opaque proxy route')
    for _,value in ipairs({'Bearer server-private','tunnel-private','access-private','session=server-private'}) do
        check(not source.audio.headers:find(value,1,true),'Saved credentials reached an encoder HTTP input: '..case.url)
    end
    check(not source.audio.headers:find('inherited-private',1,true),'External audio inherited unrelated file-local headers')
    check(source.audio.cookies=='','External server audio inherited an ambient cookie file')
    check(f.X.watch_source_get(original)==source,'The registered source was not cached')
    f.X.watch_source_refresh(original,function(value) source=value end)
    check(source and source.audio.url==routed and f.serial==1,'Refreshing the same source repeated sidecar registration')
end

do
    local f=fixture()
    local original='kairo-media://fixture/opaque'
    local video='http://127.0.0.1:49152/private-token/root'
    f.X.media_server_is_uri=function(value) return value==original end
    f.X.media_server_resolve=function(_,callback) callback({url=video,title='Video',headers={}}) end
    f.X.media_server_proxy_input=function(_,url,callback) return f:media_request({url=url},callback) end
    f:open(original,video,nil,{{type='video',id=1,selected=true},
        {type='audio',id=2,selected=true,external=true,['external-filename']='https://private.example/first.m4a'}})
    local callbacks=0
    f.X.watch_source_refresh(original,function() callbacks=callbacks+1 end)
    f.props['track-list'][2]['external-filename']='https://private.example/second.m4a'
    check(f.X.watch_source_get(original)==nil and f.jobs[1].aborted,'Changing external audio did not cancel its registration')
    f:reply(1,{url='http://127.0.0.1:49152/private-token/stale',headers={}})
    check(callbacks==0,'A stale registration changed the selected source')
    f.X.watch_source_refresh(original,function() callbacks=callbacks+1 end)
    check(f.jobs[2].spec.url=='https://private.example/second.m4a','The replacement sidecar was not registered')
    f.timers[#f.timers].callback()
    check(callbacks==1 and f.jobs[2].aborted,'Sidecar registration timeout did not stop its helper')
    f:reply(2,{url='http://127.0.0.1:49152/private-token/late',headers={}})
    check(callbacks==1,'A timed-out registration invoked its callback twice')
end

for _,live in ipairs({true,false}) do
    local f=fixture()
    local url='https://media.example/index.m3u8'
    f:open(url,url,nil,{{type='video',id=1,selected=true,['ff-index']=0},
        {type='audio',id=1,selected=true,['ff-index']=1}})
    f.props['file-format']='hls'
    f.props.duration=5
    f.props.seekable=true
    f.props['partially-seekable']=false
    f.props['file-local-options/http-header-fields']={'Authorization: Bearer manifest-private'}
    f.X.media_server_request=function(data,callback) return f:media_request(data,callback) end
    check(f.X.watch_source_get(url)==nil,'An ambiguous HLS window was advertised before inspection')
    check(not f.X.watch_source_capabilities(),'A finite live window advertised seeking while inspection was pending')
    local source
    f.X.watch_source_refresh(url,function(value) source=value end)
    check(f.jobs[1].spec.action=='inspect-media' and f.jobs[1].spec.url==url,'HLS classification did not inspect the selected input')
    check(f.jobs[1].spec.headers.Authorization=='Bearer manifest-private','Manifest inspection lost its input authorization')
    f:reply(1,{ok=true,is_hls=true,is_live=live})
    check(source and source.live==live and source.can_seek==not live,'HLS classification ignored ENDLIST/VOD status')
    local can_seek,is_live=f.X.watch_source_capabilities()
    check(can_seek==not live and is_live==live,'Room capabilities disagree with the inspected HLS playlist')
    check(f.X.watch_source_get(url)==source and f.serial==1,'Reading the same HLS source repeated its inspection')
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

do
    local f=fixture()
    local allow=f.X.watch_site_approved
    f.prefs.watch_trust_sites='Popular video links'
    for _,url in ipairs({'https://youtu.be/a-b','https://www.youtube.com/watch?v=abc','https://vimeo.com/123','https://www.twitch.tv/videos/123'}) do
        local _,site=f.X.watch_direct_url(url)
        assert(allow(site,url) and not allow(site))
    end
    assert(not allow('www.youtube.com','https://www.youtube.com/redirect?q=other'))
    assert(not allow('youtu.be.example.org','https://youtu.be.example.org/abc'))
    f.prefs.watch_trust_sites='Ask for new sites'
    assert(not allow('youtu.be','https://youtu.be/abc'))
    f.prefs.watch_trust_sites='Trust all sites'
    assert(allow('video.example.org','https://video.example.org/play'))
    assert(not allow('video.example.org'))
    assert(not allow('localhost','https://localhost/test'))
    assert(not allow('example.org','https://example.org/play?token=private'))
end

-- A host tick may try a shareable webpage before falling back to its
-- existing stream. Reuse only the stack-local result of this exact read.
do
    local page='https://watch.fixture.invalid/watch'
    local stream='https://media.fixture.invalid/video.mp4'
    local f=fixture()
    local info={id='synthetic',webpage_url=page,title='Mock',extractor='generic',
        formats={{format_id='mock',url=stream,vcodec='h264',acodec='aac'}}}
    local tracks={
        {type='video',id=1,selected=true,['ff-index']=0},
        {type='audio',id=2,selected=true,['ff-index']=2},
        {type='audio',id=99,selected=true,albumart=true,['ff-index']=99},
    }
    f:open(page,stream,info,tracks)
    f.props['file-local-options/http-header-fields']={'X-Synthetic: first'}
    local expected=assert(f.X.watch_source_get(page))
    f.reads={}
    for _=1,250 do
        local direct,source,record,handled=f.X.watch_direct_source(page,false,true)
        assert(not direct and handled and record and source==expected)
    end
    assert(f.reads['track-list']==250 and f.reads['user-data/mpv/ytdl/json-subprocess-result']==250,
        'Stable direct/fallback decisions must read each native property only once per tick')

    -- A new selected track on the same page invalidates the existing
    -- record before either decision, so fallback uses the new context.
    tracks[2]={type='audio',id=3,selected=true,['ff-index']=8}
    f.props['file-local-options/http-header-fields']={'X-Synthetic: next'}
    local direct,source,record,handled=f.X.watch_direct_source(page,false,true)
    assert(not direct and handled and record and source and source~=expected)
    assert(source.audio_index==8 and source.video.headers:find('X-Synthetic: next',1,true))
    assert(source==f.X.watch_source_get(page),'Fallback must equal the ordinary validated stream')

    -- A failed extractor must not leave prior metadata in the fallback
    -- or trigger a second native read to discover the same failure.
    f.props['user-data/mpv/ytdl/json-subprocess-result']={status=1,stdout='initial'}
    f.props['stream-open-filename']=''
    f.reads={}
    direct,source,record,handled=f.X.watch_direct_source(page,false,true)
    assert(not direct and not source and handled and record and not record.info)
    assert(f.reads['track-list']==1 and f.reads['user-data/mpv/ytdl/json-subprocess-result']==1)

    f.X.watch_source_cancel()
    info.extractor='fixture'
    f.props['user-data/mpv/ytdl/json-subprocess-result']={status=0,stdout='initial'}
    f.props['stream-open-filename']=stream
    f.props['file-local-options/http-header-fields']={'X-Synthetic: reconnect'}
    local url,site=f.X.watch_direct_source(page,false)
    assert(url==page and site=='watch.fixture.invalid','Legacy direct-call return values changed')
    direct,source,record,handled=f.X.watch_direct_source(page,false,true)
    assert(direct==page and not source and not handled,'Direct webpages must remain primary')
    assert(f.X.watch_source_get(page).video.headers:find('X-Synthetic: reconnect',1,true))

    -- Local video never consumes the stream fallback, so the host can
    -- still apply its existing local source/caption handling.
    direct,source,record,handled=f.X.watch_direct_source('/mock/local.mkv',false,true)
    assert(not direct and not source and not record and not handled)
end
