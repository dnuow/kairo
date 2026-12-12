local function load_module(name,env)
    local chunk
    if setfenv then chunk=assert(loadfile(name));setfenv(chunk,env)
    else chunk=assert(loadfile(name,'t',env)) end
    chunk()
end

local function upvalue(fn,wanted,replacement)
    for i=1,64 do
        local name,value=debug.getupvalue(fn,i)
        if not name then break end
        if name==wanted then
            if replacement~=nil then debug.setupvalue(fn,i,replacement) end
            return value
        end
    end
    error('Missing fixture upvalue: '..wanted)
end

local function options(args,key)
    local values={}
    for i,value in ipairs(args) do if value==key then values[#values+1]=args[i+1] end end
    return values
end

local function fixture(image)
    local f={calls={},files={},removed={},now=10,source='/media/track.m4a'}
    f.files[f.source]={is_file=true,size=1000}
    if image then f.files['/media/'..image]={is_file=true,size=100} end
    local env=setmetatable({X={library={artwork={}},cover_cache={}},mode='music',
        prefs={library_covers='yes',thumbnails='yes'}},{__index=_G})
    env.require=function(name)
        assert(name=='mp.options');return {read_options=function() end}
    end
    env.os=setmetatable({remove=function(file)
        f.removed[file]=true;f.files[file]=nil;return true
    end},{__index=os})
    env.path=function(value) return value end
    env.absolute=function(value) return value end
    env.read=function() return {ffmpeg='ffmpeg'} end
    env.toast=function() end
    env.utils={getpid=function() return 42 end,join_path=function(a,b) return a..'/'..b end,
        file_info=function(file) return f.files[file] end,
        readdir=function(dir)
            local entries={}
            for file in pairs(f.files) do
                if file:match('^(.*)/[^/]+$')==dir then entries[#entries+1]=file:match('[^/]+$') end
            end
            table.sort(entries);return entries
        end,parse_json=function() return {} end,format_json=function() return '{}' end}
    env.mp={get_time=function() return f.now end,register_event=function() end,
        observe_property=function() end,abort_async_command=function() end,
        command_native_async=function(spec,callback)
            f.calls[#f.calls+1]={spec=spec,callback=callback};return #f.calls
        end}
    local X=env.X
    X.key=function(file) return file end
    X.dirname=function(file) return file:match('^(.*)/[^/]+$') or '' end
    X.basename=function(file) return file:match('[^/]+$') end
    X.cached_info=env.utils.file_info
    X.media_kind=function() return 'Music' end
    X.metadata=function() return 'Collection',nil,1 end
    X.tags=function() return {artist='Artist',album='Album'} end
    X.watch_source_url=function() end
    X.path_slashes=function(value) return value:gsub('\\','/') end
    X.language_text=function(_,english) return english end
    X.wake=function() end
    X.thumb_ok=function(file,w,h) return f.files[file] and f.files[file].size==w*h*4 end
    load_module('kairo-modules/system/media/artwork.lua',env)
    load_module('kairo-modules/system/media/jams.lua',env)
    f.room={role='host',stem='/tmp/jam',url='https://fixture.invalid/room',
        state={interactive=true,can_offer=true}}
    upvalue(X.jam_room,'room',f.room)
    local join=upvalue(X.jam_start,'join')
    local tick=upvalue(join,'host_tick')
    f.share=upvalue(tick,'share_cover')
    local guest=upvalue(join,'guest_tick')
    f.receive=upvalue(guest,'receive_cover')
    f.feedback=upvalue(guest,'guest_feedback')
    f.X=X;f.env=env
    function f:complete(index,ok,stdout)
        local call=assert(self.calls[index]);local args=call.spec.args
        local output=args[#args]
        if ok and args[1]=='ffmpeg' and output~='-' then
            self.files[output]={is_file=true,size=output:match('%.bgra$') and 144*144*4 or 1000}
        end
        call.callback(ok,{status=ok and 0 or 1,stdout=stdout or ''})
    end
    function f:offer()
        self.room.role='guest';self.X.jam_offer_track(self.source)
    end
    return f
end

local function startup(missing,windows)
    local f=fixture()
    local attempt={}
    local start=upvalue(f.X.jam_start,'open_transport')
    upvalue(f.X.jam_start,'opening',attempt)
    upvalue(start,'win',windows~=false)
    f.env.utils.file_info=function() if not missing then return {is_file=true} end end
    f.env.mp.add_timeout=function(_,tick)
        f.retry=tick
        return {kill=function() f.cancelled=true end}
    end
    f.env.mp.add_periodic_timer=function(_,tick)
        f.poll=tick
        return {kill=function() f.stopped=true end}
    end
    f.env.io={open=function() return {close=function() end} end}
    f.X.activity_log=function(_,message) f.message=message end
    start(attempt,'host',nil,function(base) f.base=base end)
    return f
end

do
    local f=startup(true,false)
    assert(f.message=='Jams transport is missing' and #f.calls==0)
    f=startup(true,true)
    assert(f.message=="kairo-jams-peer.exe is missing. Check antivirus history." and #f.calls==0)
    f=startup()
    f.poll()
    assert(not f.stopped and not f.message and not f.base)
    f.env.read=function() return {port=5000,ticket='endpoint'..string.rep('a',40)} end
    f.poll()
    assert(f.stopped and f.base=='http://127.0.0.1:5000')
    f=startup();f.now=f.now+25;f.poll()
    assert(f.stopped and f.message=='Could not read the connection helper status.')
    f=startup();f.calls[1].callback(true,{status=1,stderr='Iroh did not start: private data'})
    assert(f.message=='Iroh connection timed out. Check your network and try again.')
    for _,code in ipairs({225,226}) do
        f=startup();f.calls[1].callback(true,{status=1,stderr='[WinError '..code..'] private data'})
        assert(not f.retry and f.message=='Security software blocked startup. Check protection history.')
    end
    f=startup();f.calls[1].callback(true,{status=1,stderr='The Iroh transport is missing'})
    assert(not f.retry and f.message=='Iroh transport is missing. Check the installation.')
    f=startup();f.calls[1].callback(true,{status=1,stderr='[WinError 5]'})
    assert(not f.retry and f.message)
    f=startup();f.calls[1].callback(true,{status=1,stderr='[WinError 32]'})
    f.now=f.now+25;f.retry()
    assert(#f.calls==1 and f.message=='Connection helper startup timed out. Try again.')
    local lock={status=1,stderr='[WinError 32] private data'}
    f=startup();f.calls[1].callback(true,lock)
    f.X.jam_cancel();assert(f.cancelled);f.retry();assert(#f.calls==1)
    f=startup();f.calls[1].callback(true,lock);f.retry()
    f.calls[2].callback(true,{status=1,stderr='[WinError 33]'})
    assert(#f.calls==2 and f.message=='Connection file is in use. Try again shortly.')
    f=startup();f.calls[1].callback(true,lock);f.retry()
    f.env.read=function() return {port=5000,ticket='endpoint'..string.rep('a',40)} end
    f.poll();assert(f.base and not f.message)
    f.retry=nil;f.calls[2].callback(true,lock);assert(not f.retry)
    f=startup();f.calls[1].callback(false,nil)
    assert(f.message=='Cannot launch the connection helper. Check app permissions.')
end

do
    local f=fixture()
    local guest={native_watch=true,state={clock={paused=true}},url='http://localhost'}
    local ready=false
    f.X.watch_playback_feedback=function() return {ready=ready} end
    local sent={}
    upvalue(f.feedback,'request',function(_,_,data) sent[#sent+1]=data end)
    f.feedback(guest)
    f.now=f.now+.1;f.feedback(guest)
    assert(#sent==1 and not sent[1].ready,'Do not repeatedly post the same buffering state')
    ready=true;f.feedback(guest)
    assert(#sent==2 and sent[2].ready and sent[2].sequence==2,'Report the first ready frame without waiting for the next heartbeat')
    f.now=f.now+.1;f.feedback(guest)
    assert(#sent==2,'Return to regular feedback after resume')
end

-- Embedded album art must win over both an arbitrary image and a named sidecar,
-- including when a previous library lookup cached the neighboring image.
for _,image in ipairs({'discord-avatar.png','cover.png'}) do
    local f=fixture(image)
    assert(f.X.cover_source({path=f.source})==(image=='cover.png' and '/media/'..image or nil))
    f.share(f.room,{id=1},f.source)
    assert(options(f.calls[1].spec.args,'-i')[1]==f.source,
        'Jam shared a neighboring image before trying the song embedded artwork')
    f:complete(1,true)
    assert(#f.calls==2 and options(f.calls[2].spec.args,'--request')[1]=='PUT',
        'Successful embedded artwork must be uploaded without a sidecar render')
    f:complete(2,true,'\n200')
    assert(f.room.cover.sent,'Embedded artwork upload must complete')
end

do
    local f=fixture('discord-avatar.png')
    f.X.cover_source({path=f.source})
    f.share(f.room,{id=1},f.source);f:complete(1,false)
    assert(#f.calls==1 and not f.room.cover.sent,
        'A song without artwork must not share an unrelated image from its folder or cache')
end

do
    local f=fixture('cover.png')
    f.share(f.room,{id=1},f.source);f:complete(1,false)
    f.share(f.room,{id=1},f.source)
    assert(options(f.calls[2].spec.args,'-i')[1]=='/media/cover.png',
        'A recognized album sidecar remains available after embedded extraction fails')
    f:complete(2,true);f:complete(3,true,'\n200')
    assert(f.room.cover.sent,'Named sidecar fallback must still reach guests')
end

do
    local f=fixture('cover.png')
    local shared=upvalue(f.X.jam_shared_title,'shared_files')
    shared[f.source]={path=f.source,title='Received track',owner=f.room}
    f.share(f.room,{id=1},f.source);f:complete(1,false)
    assert(#f.calls==1,'Received tracks must never borrow artwork from their temporary folder')
end

do
    local f=fixture('cover.png')
    f.share(f.room,{id=1},f.source)
    f.room.cover={id=2,path='/tmp/replacement.bgra'}
    f:complete(1,false)
    assert(#f.calls==1,'A stale track callback must not start a fallback render or upload')
end

do
    local f=fixture()
    f.share(f.room,{id=1},f.source);f:complete(1,true);f:complete(2,true,'\n503')
    f.now=f.now+5;f.share(f.room,{id=1},f.source)
    assert(#f.calls==3 and options(f.calls[3].spec.args,'--request')[1]=='PUT',
        'A transient upload failure must retry the prepared artwork without extracting again')
end

do
    local f=fixture('discord-avatar.png')
    local web='https://fixture.invalid/music'
    f.X.watch_source_url=function() return web end
    f.X.online_display=function() return {},{path='/cache/stream-art.jpg'} end
    f.share(f.room,{id=1},web)
    assert(options(f.calls[1].spec.args,'-i')[1]=='/cache/stream-art.jpg',
        'Web songs must keep their resolved online artwork')
    f:complete(1,true);f:complete(2,true,'\n200')
    assert(f.room.cover.sent,'Online artwork must still be shared')
end

for _,image in ipairs({'discord-avatar.png','cover.png'}) do
    local f=fixture(image);f:offer()
    assert(options(f.calls[1].spec.args,'-map')[1]=='0:v:disp:attached_pic',
        'Guest uploads must check the source embedded artwork before choosing a sidecar')
    f:complete(1,true)
    local inputs=options(f.calls[2].spec.args,'-i')
    assert(#inputs==1 and inputs[1]==f.source,
        'A guest upload with embedded artwork must not replace it with a nearby image')
    assert(options(f.calls[2].spec.args,'-attach')[1]==f.calls[1].spec.args[#f.calls[1].spec.args],
        'The remuxed guest upload must attach its extracted cover')
    assert(options(f.calls[2].spec.args,'-c:a')[1]=='copy','Guest audio packets must be copied')
    f:complete(2,true);f:complete(3,true,'\n202')
    assert(not f.room.offer_job and not f.room.offer_file,'Completed uploads must clear their temporary state')
end

do
    local f=fixture('discord-avatar.png');f:offer();f:complete(1,false)
    local args=f.calls[2].spec.args
    assert(#options(args,'-i')==1 and #options(args,'-map')==1,
        'Missing artwork must allow an audio-only upload without the unrelated avatar')
    f:complete(2,true);f:complete(3,true,'\n202')
    assert(not f.room.offer_job,'Audio-only uploads must still complete')
end

do
    local f=fixture('cover.png');f:offer();f:complete(1,false)
    assert(options(f.calls[2].spec.args,'-i')[1]=='/media/cover.png',
        'Guest uploads without embedded art must retain recognized album sidecars')
end

do
    local f=fixture('cover.png');f:offer()
    upvalue(f.X.jam_room,'room',{})
    f:complete(1,true)
    assert(#f.calls==1,'A canceled offer must not start encoding after the artwork probe returns')
end

do
    local f=fixture('discord-avatar.png');f.room.role='guest'
    f.X.cover_source({path=f.source})
    f.receive(f.room,{track={id=1},has_cover=true})
    local downloaded=f.room.cover.path
    assert(options(f.calls[1].spec.args,'--output')[1]==downloaded,
        'The guest cover must come from its track-specific download')
    f.files[downloaded]={size=144*144*4};f:complete(1,true)
    assert(f.room.cover.ready,'A complete downloaded cover must become available')
    f.env.W=760;f.env.H=657;f.env.shift=0
    f.X.osd_w=760;f.X.osd_h=657
    f.env.mp.get_osd_size=function() return 760,657 end
    local overlays={}
    f.env.mp.commandv=function(...)
        overlays[#overlays+1]={...};return true
    end
    load_module('kairo-modules/system/themes/icons.lua',f.env)
    assert(f.X.jam_draw_cover(f.room,52,90,256))
    f.X.sync_icons(false)
    assert(overlays[1][1]=='overlay-add' and overlays[1][5]==downloaded,
        'The actual guest overlay renderer must use downloaded pixels, never a local artwork cache')
    assert(overlays[1][7]=='bgra' and overlays[1][8]=='144' and overlays[1][9]=='144',
        'The guest must decode the downloaded cover using its actual pixel format and dimensions')
    f.receive(f.room,{track={id=2},has_cover=false})
    assert(f.room.cover.path~=downloaded,'A new track must have a distinct cover identity')
    f.X.icons={}
    assert(not f.X.jam_draw_cover(f.room,52,90,256),'Missing new artwork must not retain the previous image')
    f.X.sync_icons(false)
    assert(overlays[2][1]=='overlay-remove','The old artwork overlay must be removed while new artwork is unavailable')
end

do
    local f=fixture();f.room.role='guest'
    f.receive(f.room,{track={id=1},has_cover=true})
    local old=f.room.cover
    f.receive(f.room,{track={id=2},has_cover=true})
    f.files[old.path]={size=144*144*4};f:complete(1,true)
    assert(not f.room.cover.ready and f.removed[old.path],
        'A late download for the previous track must not replace the current cover')
    f.files[f.room.cover.path]={size=123};f:complete(2,true)
    assert(not f.room.cover.ready,'A malformed downloaded image must not be displayed')
end

print('Jam artwork provenance, upload, fallback, guest rendering and cancellation checks passed')
