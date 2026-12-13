-- Run from the repository root: lua tests/test_timeline_preview.lua
-- Real sheet/render/settings code; subprocesses, files and drawing are fixtures.
local checks=0
local function check(value,message) checks=checks+1;assert(value,message) end
local function load_module(name,env)
    local file='kairo-modules/system/'..name..'.lua'
    local chunk
    if setfenv then chunk=assert(loadfile(file));setfenv(chunk,env)
    else chunk=assert(loadfile(file,'t',env)) end
    return chunk()
end
local bytes=256*128*4
local function fixture(options)
    options=options or {}
    local f={jobs={},aborts={},files={},removed={},locked={},cleanup={},labels={},timers={},wakes=0,path='/video/fixture.mp4',
        duration=options.duration or 40,video=true,runtime=options.runtime or {},props={},now=10.7,json={}}
    f.files[f.path]={size=40000000,mtime=123,is_file=true}
    local env=setmetatable({X={thumbs={}},prefs={timeline_preview='yes',thumbnails='yes',timeline_interval=10},
        C={edge='333333',mute='888888'},shift=0,EN='test',dirty=false,
        path=function(p) return p:gsub('^~~/',options.windows and "C:/KAIRO's profile/" or '/config/') end,
        package=setmetatable({config=options.windows and '\\' or '/'},{__index=package}),
        absolute=function(p) return p end,
        gp=function(key,default) if key=='path' then return f.path end;return f.props[key] or default end,
        gb=function(key,default) if f.props[key]==nil then return default end;return f.props[key] end,
        gn=function(key,default) if key=='duration' then return f.duration end;return f.props[key] or default end,
        clamp=function(value,lo,hi) return math.max(lo,math.min(hi,value)) end,
        read=function() return f.runtime end,
        rect=function() end,
        txt=function(_,_,text) f.labels[#f.labels+1]=text end,
        io={open=function(p,mode)
            if mode=='rb' then
                local file=f.files[p]
                if not file then return end
                return {read=function() return file.data end,close=function() return true end}
            end
            assert(mode=='wb')
            return {write=function(_,data) f.files[p]={size=#data,is_file=true};return true end,
                close=function() return true end}
        end},
        os={time=function() return 15000 end,
            remove=function(p)
                if f.locked[p] then return nil,'busy' end
                f.files[p]=nil;f.removed[#f.removed+1]=p;return true
            end,
            rename=function(from,to)
                if f.rename_fails then return nil,'fixture failure' end
                f.files[to]=f.files[from];f.files[from]=nil;return f.files[to]~=nil
            end},
        utils={file_info=function(p) return f.files[p] end,getpid=function() return options.pid or 42 end,
        parse_json=function(raw) return f.json[raw] or f.web_formats end},
        mp={get_time=function() return f.now end,
            command_native=function(spec) f.cleanup[#f.cleanup+1]=spec;return {status=0} end,
            get_property_native=function(key)
        if key=='video-params' and f.video then return {w=320,h=180} end
        return f.props[key]
    end,
            add_timeout=function(delay,callback)
                local timer={delay=delay,callback=callback,kill=function(self) self.cancelled=true end}
                f.timers[#f.timers+1]=timer
                return timer
            end,
            command_native_async=function(spec,callback)
                local id=#f.jobs+1;f.jobs[id]={spec=spec,callback=callback};return id
            end,
            abort_async_command=function(id) f.aborts[#f.aborts+1]=id end},
    },{__index=_G})
    f.env=env
    env.X.psquote=function(text) return "'"..text:gsub("'","''").."'" end
    env.X.wake=function(reason) f.wakes=f.wakes+1;f.wake_reason=reason end
    -- Timeline previews do not contend with the Library artwork queue.
    env.X.thumb_path=function() error('hover must not use the Library thumbnail queue') end
    env.X.cached_info=function() error('hover must not use the legacy thumbnail cache') end
    load_module('media/preview',env)
    load_module('pages/playback',env)
    load_module('settings/features',env)
    function f.start() env.X.timeline_sheet_start();return env.X.timeline_sheet end
    function f.partial(count,tail)
        local s=assert(env.X.timeline_sheet);f.files[s.tmp]={size=count*bytes+(tail or 0),is_file=true}
    end
    function f.complete(count,status,tail)
        local s=assert(env.X.timeline_sheet);local id=assert(s.id)
        if count then f.partial(count,tail) end
        f.jobs[id].callback(true,{status=status or 0});return s
    end
    function f.hover(time)
        env.X.thumbs={};f.labels={};env.X.timeline_thumb(time,10,20)
        return env.X.thumbs,f.labels[#f.labels]
    end
    function f.frame(time) return env.X.timeline_sheet_frame(f.path,time) end
    function f.fire(delay)
        for _,timer in ipairs(f.timers) do
            if timer.delay==delay and not timer.cancelled then
                timer.cancelled=true
                timer.callback()
                return true
            end
        end
        return false
    end
    function f.target_complete(id,status,size)
        local job=f.jobs[id]
        local s=env.X.timeline_sheet
        local target=s and s.hover_worker and s.hover_worker.id==id and s.hover_worker.path
        job.callback(true,{status=status or 0,stdout=string.rep('\0',size or bytes)})
        return target
    end
    return f
end
local function option(args,key)
    for i,value in ipairs(args) do if value==key then return args[i+1] end end
end

-- The selected policy applies equally to camera, network and local paths.
for _,media in ipairs({'E:/DCIM/100MEDIA/DJI_0001.MP4',[[D:\dcim\DJI\clip.mov]],'//camera/card/movie.mp4'}) do
    local f=fixture()
    f.files[media]=f.files[f.path];f.path=media
    check(f.start().adaptive and #f.jobs==1,'camera folders default to adaptive')
    f=fixture()
    f.files[media]=f.files[f.path];f.path=media
    f.env.prefs.preview_mode='On-demand'
    local s=f.start()
    check(s.on_demand and not s.network and #f.jobs==0,'no background camera reads')
    f.hover(4);f.hover(13)
    check(f.fire(.20) and #f.jobs==1,'only render the settled hover')
    local args=f.jobs[1].spec.args
    check(option(args,'-ss')=='10.000000' and option(args,'-frames:v')=='1'
        and option(args,'-i')==media and not option(args,'-rw_timeout'),'single local seek')
    f.target_complete(1,0)
    check(f.frame(13)~=nil and #f.hover(13)==1,'camera hover is cached')
    f.hover(25);check(f.fire(.20),'second hover')
    f.env.X.timeline_hover_leave()
    check(f.aborts[1]==2,'cancel the reader on pointer leave')
    f.env.X.preview_buffer_changed(true);f.env.X.preview_buffer_changed(false)
    check(not f.env.X.preview_wait and #f.jobs==2,'buffer recovery does not restart a scan')
end

-- Attached artwork supplies video-params on audio files; it needs no seek sheet.
do
    local f=fixture()
    f.env.X.audio_only=true
    check(not f.start() and #f.jobs==0,'cover art does not start a video preview worker')
end

-- A partial sheet may serve only a frame that has actually been written.
do
    local f=fixture();local s=f.start()
    check(#f.jobs==1 and s.id==1,'one background pass starts')
    check(f.frame(0)==nil,'empty sheet has no frame')
    f.partial(2,bytes-1)
    local p,offset,w,h,stride=f.frame(10)
    check(p==s.tmp and offset==bytes and w==228 and h==128 and stride==1024,'complete partial frame uses its own offset')
    check(f.frame(29)==nil and f.frame(39)==nil,'unwritten requested frames do not repeat the last available frame')
    check(select(2,f.frame(-1))==0,'negative hover time stays at the first interval')
    check(f.env.X.timeline_sheet_frame('/other.mp4',0)==nil,'a different media path cannot reuse the sheet')
    local thumbs,label=f.hover(29)
    check(#thumbs==0 and label=='LOADING','pending unavailable frame draws only a loading placeholder')
    for _=1,10 do f.start();f.hover(29) end
    check(#f.jobs==1 and #f.aborts==0,'hover and delayed file-loaded starts are idempotent')
    f.complete(4)
    p,offset=f.frame(40)
    check(p==s.path and offset==3*bytes,'exact duration selects the last real interval')
    check(select(2,f.frame(100))==3*bytes,'beyond-end hover cannot read past the sheet')
    thumbs,label=f.hover(25)
    check(#thumbs==1 and thumbs[1].direct and thumbs[1].offset==2*bytes and label==nil,'completed hover uses a direct sheet slice')
    check(f.wakes==1 and f.wake_reason=='background' and f.env.dirty,'completion wakes the existing render scheduler')
    f.start()
    check(#f.jobs==1,'completed same-media sheet is not regenerated')
end

-- Sparse/short successful sheets must not impersonate later timestamps.
do
    local f=fixture()
    f.env.X.media_loaded=true
    local get=f.env.gn
    f.env.gn=function(_,default) return default,'property unavailable' end
    f.env.X.preview_buffer_changed(false)
    check(not f.env.X.timeline_sheet and #f.jobs==0,'unavailable duration after buffering does not crash the player')
    f.env.gn=get
    f.env.X.watch_native_guest=function() return true end
    check(not f.start() and #f.jobs==0,'room playback must not start another stream reader')
end

do
    local f=fixture({duration=30});local s=f.start();f.complete(1)
    check(s.done and not s.failed and s.count==1,'a complete sparse frame remains usable')
    check(select(2,f.frame(0))==0 and f.frame(10)==nil and f.frame(29)==nil,'short completed sheet returns only available intervals')
    local thumbs,label=f.hover(29)
    check(#thumbs==0 and label=='LOADING','short completed sheet can seek to an uncovered interval')
    for _=1,10 do f.start();f.hover(29) end
    check(#f.jobs==1,'stationary re-rendering does not bypass the debounce')
end
do
    local f=fixture({duration=18});f.start();f.complete(2)
    check(select(2,f.frame(0))==0 and select(2,f.frame(12))==bytes and select(2,f.frame(18))==bytes,
        '18-second two-keyframe fixture spans both ten-second intervals')
end

-- Decoder failure, malformed output and installation failure remain bounded.
for _,case in ipairs({{count=0},{count=1,tail=1},{count=5},{count=1,status=1},{count=4,rename=true}}) do
    local f=fixture();local s=f.start();f.rename_fails=case.rename;f.complete(case.count,case.status,case.tail)
    check(s.failed and not s.done and s.id==nil,'invalid/failed output marks one failed pass')
    check(f.files[s.tmp]==nil and f.frame(0)==nil,'failed temporary output is deleted and never displayed')
    local thumbs,label=f.hover(30);f.start()
    check(#thumbs==0 and label=='LOADING' and #f.jobs==1,'failed background output still allows a debounced targeted seek')
    check(f.wakes==1,'failure refreshes the placeholder')
end
do
    local f=fixture();local s=f.start()
    f.jobs[1].callback(false,{status=-1,error_string='init'})
    local thumbs,label=f.hover(20)
    check(s.failed and #f.jobs==1 and #thumbs==0 and label=='NO PREVIEW','missing FFmpeg does not launch a fallback decoder')
end

-- Sheets belong to an open; no leftover file is reused as a completed cache.
for _,count in ipairs({1,4,5}) do
    local f=fixture();local old=f.start();f.env.X.timeline_sheet_stop()
    f.files[old.path]={size=count*bytes,is_file=true};local s=f.start()
    check(not s.done and s.id==2 and s.path~=old.path,'every open generates its own fresh sheet regardless of leftover output')
end
do
    local a=fixture({pid=100});local b=fixture({pid=200});b.files=a.files
    local sa=a.start();local sb=b.start()
    check(sa.key==sb.key and sa.path~=sb.path and sa.tmp~=sb.tmp,'two player instances cannot share final or temporary sheet paths')
    a.complete(4);b.complete(4);a.env.X.timeline_sheet_stop()
    check(b.files[sb.path] and b.env.X.timeline_sheet==sb and b.frame(20)==sb.path,'closing one player cannot delete the other completed sheet')
end

-- Settings own cancellation, not visibility; stale completion is harmless.
for _,key in ipairs({'timeline_preview','thumbnails'}) do
    local f=fixture();local old=f.start();f.partial(1)
    f.env.prefs[key]='no';f.env.X.feature_changed(key)
    check(f.env.X.timeline_sheet==nil and old.canceled and f.aborts[1]==1,'turning '..key..' off immediately aborts the pass')
    check(f.files[old.tmp]==nil and f.files[old.path]==nil,'turning '..key..' off deletes temporary sheets')
    f.env.prefs[key]='yes';f.env.X.feature_changed(key)
    local new=f.env.X.timeline_sheet;f.partial(2)
    check(#f.jobs==2 and new.id==2 and old.tmp~=new.tmp,'re-enable owns one fresh pass and a unique temp file')
    f.jobs[1].callback(true,{status=0})
    check(f.files[new.tmp] and f.env.X.timeline_sheet==new and new.id==2,'old aborted callback cannot delete or complete the new pass')
    f.env.X.feature_changed(key)
    check(#f.jobs==2,'repeated enabled notification does not duplicate the pass')
end
do
    local f=fixture();local old=f.start()
    f.env.prefs.timeline_interval=5;f.env.X.feature_changed('timeline_interval')
    check(old.canceled and #f.aborts==1 and #f.jobs==2 and f.env.X.timeline_sheet.interval==5,'interval change replaces exactly one pass')
    local current=f.env.X.timeline_sheet
    f.path='/video/next.mp4';f.files[f.path]={size=20000,mtime=123,is_file=true};f.start()
    check(current.canceled and #f.aborts==2 and #f.jobs==3,'media change replaces the owned background pass')
    local final=f.env.X.timeline_sheet;f.partial(1);f.env.X.timeline_sheet_stop();f.env.X.timeline_sheet_stop()
    check(#f.aborts==3 and f.env.X.timeline_sheet==nil and f.files[final.tmp]==nil and f.files[final.path]==nil,'close cleanup is idempotent')
end
do
    local f=fixture();local X=f.env.X
    local delayed_start=X.timeline_sheet_start
    f.hover(5);local first=X.timeline_sheet;delayed_start()
    check(#f.jobs==1 and first.id==1,'early first-file hover and its delayed file-loaded hook share one pass')
    X.timeline_sheet_stop()
    f.path='/video/second.mp4';f.files[f.path]={size=50000000,mtime=124,is_file=true}
    f.hover(20);local second=X.timeline_sheet;delayed_start()
    check(#f.jobs==2 and second.id==2 and second.media==f.path,'fresh second-file hover and delayed hook share one new pass')
    f.partial(1);f.jobs[1].callback(true,{status=0})
    check(X.timeline_sheet==second and f.files[second.tmp] and not second.done,'first-file completion cannot overwrite the second file')
    X.timeline_sheet_stop();f.path='/video/fixture.mp4';f.hover(5);local reopened=X.timeline_sheet
    check(#f.jobs==3 and reopened.tmp~=first.tmp,'reopening the first file owns a new unique temporary sheet')
    f.partial(2);f.jobs[2].callback(true,{status=0});delayed_start()
    check(X.timeline_sheet==reopened and f.files[reopened.tmp] and #f.jobs==3,'old second-file completion and delayed hooks cannot damage or duplicate reopened work')
end
do
    local f=fixture();local X=f.env.X;local first=f.start()
    local delayed_start=X.timeline_sheet_start
    f.path='/video/loading-next.mp4';f.files[f.path]={size=4000000,mtime=125,is_file=true}
    X.loading_media=100;X.media_loaded=false
    delayed_start()
    check(#f.jobs==1 and first.canceled and X.timeline_sheet==nil,'stale delayed callback cannot use old duration/video metadata while the next file loads')
    for _=1,5 do f.hover(20);delayed_start() end
    check(#f.jobs==1,'hover and delayed callbacks launch nothing during the new file load')
    X.loading_media=nil;X.media_loaded=true;f.duration=18
    delayed_start();f.hover(12);delayed_start()
    check(#f.jobs==2 and X.timeline_sheet.media==f.path and X.timeline_sheet.duration==18 and X.timeline_sheet.limit==2,
        'the fully loaded next file starts exactly one pass with its own metadata')
end
for _,state in ipairs({{loading_media=100,media_loaded=true},{media_loaded=false}}) do
    local f=fixture();for key,value in pairs(state) do f.env.X[key]=value end
    f.start()
    check(#f.jobs==0 and f.env.X.timeline_sheet==nil,'either loading or explicitly not-loaded state independently blocks a pass')
end

-- Background command arguments retain the bounded keyframe-only scan.
do
    local f=fixture({duration=7200,runtime={ffmpeg='C:/Program Files/KAIRO/ffmpeg.exe'}});local s=f.start()
    local args=f.jobs[1].spec.args
    check(args[1]=='C:/Program Files/KAIRO/ffmpeg.exe','configured binary path is one structured argument')
    check(option(args,'-skip_frame')=='nokey' and option(args,'-map')=='0:V:0','sheet decodes only keyframes from moving video, excluding attached art')
    check(option(args,'-threads')=='2' and option(args,'-filter_threads')=='1','original two decoder threads and one filter thread')
    check(option(args,'-readrate')==nil and option(args,'-re')==nil and s.readrate==nil,'input scan has no read-rate limit')
    check(s.interval==30 and s.limit==240 and option(args,'-frames:v')=='240','long files have an explicit240-frame output limit')
    check(option(args,'-vf'):find('fps=1/30:start_time=0:eof_action=pass,',1,true)==1,'FPS keeps the final sparse keyframe interval')
    check(args[#args]==s.tmp and f.jobs[1].spec.playback_only==false,'one owned temporary sheet is the only output')
end

do
    local f=fixture({duration=100});f.files[f.path].size=100*16*1024*1024
    local s=f.start();local args=f.jobs[1].spec.args
    check(s.readrate==nil and option(args,'-readrate')==nil,'high bitrate does not impose a rate limit')
end
for _,runtime in ipairs({{}, {ffmpeg=''}, {ffmpeg='   '}, {ffmpeg=false}, {ffmpeg=12}, 'malformed'}) do
    local f=fixture({runtime=runtime});f.start()
    check(f.jobs[1].spec.args[1]=='ffmpeg','missing/empty/non-string runtime FFmpeg falls back to PATH')
end

-- Ineligible files do not spawn work and stop a previously active pass.
for _,change in ipairs({function(f) f.path='https://example.invalid/video.mp4' end,
    function(f) f.video=false end,function(f) f.duration=0 end,
    function(f) f.files[f.path]=nil end,function(f) f.duration=math.huge end,
    function(f) f.duration=0/0 end,function(f) f.files[f.path].size=0 end,
    function(f) f.files[f.path].size=math.huge end}) do
    local f=fixture();local old=f.start();change(f);f.start()
    check(#f.jobs==1 and f.env.X.timeline_sheet==nil and old.canceled,'ineligible media stops the current pass without replacement')
end

do
    local f=fixture()
    local X=f.env.X
    X.media_loaded=true
    f.env.prefs.timeline_threads=1
    local s=f.start()
    local function tick(n,advance)
        for i=1,n do
            f.now=f.now+1
            f.props['time-pos']=(f.props['time-pos'] or 0)+(advance or 1)
            X.preview_tick()
        end
    end
    check(table.concat(f.jobs[1].spec.args,' '):find('-threads 1 -filter_threads',1,true),'configured decoder threads')
    tick(2,.1);tick(1)
    check(not s.waiting,'a spike is ignored')
    tick(2,.1)
    check(s.waiting==5 and #f.aborts==1,'sustained pressure yields')
    local part=s.tmp
    f.complete(1,1,10)
    check(f.frame(0)==part and not f.frame(11),'only complete frames survive an interrupt')
    tick(5);check(#f.jobs==1,'wait for stable playback')
    tick(1);check(option(f.jobs[2].spec.args,'-ss')=='10','resume at the first missing frame')
    X.preview_buffer_changed(true)
    f.complete(1,1)
    tick(15);check(#f.jobs==2 and s.waiting==10,'buffering holds the retry')
    X.preview_buffer_changed(false);tick(11)
    check(option(f.jobs[3].spec.args,'-ss')=='20','backoff resumes after recovery')
    f.complete(2)
    local file,offset=f.frame(31)
    check(file==s.path and offset==bytes and f.frame(12)==s.parts[2].file and f.frame(2)==part,'all partial segments resolve')
    f.env.prefs.preview_mode='Background'
    X.feature_changed('preview_mode')
    check(not f.files[part] and #f.jobs==4,'mode change cleans up segments')
    tick(5,.1)
    check(#f.aborts==2,'background mode continues during frame pressure')
    f.env.prefs.preview_mode='On-demand'
    X.feature_changed('preview_mode')
    check(X.timeline_sheet.on_demand and #f.jobs==4,'on-demand never scans')
end

-- A stable hover at the end bypasses an unfinished scan, without disturbing it.
do
    local f=fixture({duration=7200});local s=f.start()
    f.partial(2)
    for _,time in ipairs({7000,7010,7100,7199,7200}) do f.hover(time) end
    check(#f.jobs==1 and f.fire(.10),'the latest hover is debounced')
    local args=f.jobs[2].spec.args
    check(option(args,'-ss')=='7170.000000' and option(args,'-frames:v')=='1','late hover seeks directly to the final interval')
    check(args[7]=='-ss' and option(args,'-threads')=='1' and option(args,'-map')=='0:V:0',
        'input-side seek uses a single decoder thread and skips attached artwork')
    f.hover(4500);f.hover(4200)
    check(#f.jobs==2 and not f.fire(.10),'rapid retargeting keeps just one extra worker')
    local late=f.target_complete(2)
    check(f.frame(7199)==late and not f.frame(4200) and s.id==1,'targeted frame does not overwrite or wait for the background scan')
    local thumbs=f.hover(7200)
    check(#thumbs==1 and thumbs[1].path==late,'same interval reuses the frame')
    f.hover(4200);f.env.X.timeline_hover_clear()
    check(not f.fire(.10),'leaving the timeline cancels an unstarted seek')
    f.hover(4200);f.fire(.10)
    local failed=f.target_complete(3,0,bytes-1)
    check(not f.files[failed] and not f.frame(4200),'partial output is never displayed')
    f.hover(4200)
    check(not f.fire(.10) and #f.jobs==3,'failed interval does not restart every paint')
    f.env.X.timeline_sheet_stop()
    check(not f.files[late] and f.aborts[1]==1,'ending playback cleans the extra frame and the scan')
end

do
    local f=fixture();local s=f.start();f.complete(1)
    f.hover(25);f.fire(.10)
    local old=s.hover_worker.path
    f.env.X.media_loaded=true
    f.env.X.preview_buffer_changed(true)
    check(f.aborts[1]==2 and not s.hover_worker and f.env.X.timeline_sheet==s,'buffering cancels the seek and preserves the finished scan')
    local _,label=f.hover(25)
    check(label=='NO PREVIEW' and not f.fire(.10),'no targeted seek during buffering')
    f.env.X.preview_buffer_changed(false)
    f.hover(25);f.fire(.10)
    local next_file=s.hover_worker.path
    f.target_complete(2)
    check(old~=next_file and not f.files[old] and s.hover_worker,'old callback cannot delete a restarted request')
    check(f.fire(4),'a slow seek reaches a bounded deadline')
    check(f.aborts[2]==3 and not s.hover_worker,'timed-out seek is stopped')
end

-- A cancelled subprocess can still have the output open when Windows exits.
do
    local f=fixture({windows=true,pid=301})
    local s=f.start();f.partial(1)
    f.locked[s.tmp]=true
    f.env.X.timeline_sheet_stop()
    check(f.files[s.tmp] and #f.aborts==1 and #f.cleanup==0,'locked output survives the first unlink until shutdown')
    f.env.X.timeline_sheet_shutdown()
    local command=f.cleanup[1]
    local script=option(command.args,'-Command')
    check(command.detach and not command.playback_only,'cleanup is detached so it outlives the player')
    check(script:find(f.env.X.psquote(s.tmp),1,true) and script:find('GetProcessById(301)',1,true),
        'cleanup uses the literal owned path and its process ID')
    check(not script:find(s.path.."'",1,true),'the detached helper only gets paths still needing cleanup')
end

do
    local f=fixture({windows=true});local s=f.start()
    f.env.X.timeline_sheet_shutdown()
    check(#f.cleanup==1,'a scan stopped before creating output still arms cleanup')
    check(option(f.cleanup[1].args,'-Command'):find(f.env.X.psquote(s.tmp),1,true),
        'the helper covers an output created after the first unlink')
end

do
    local f=fixture({windows=true});local s=f.start();f.partial(1)
    f.locked[s.tmp]=true;f.env.X.timeline_sheet_stop()
    f.locked[s.tmp]=nil;f.jobs[1].callback(false,{status=-1})
    f.env.X.timeline_sheet_shutdown()
    check(not f.files[s.tmp] and #f.cleanup==0,'worker settlement clears the file and avoids starting a helper')
    local next_sheet=f.start();f.complete(4)
    f.env.X.timeline_sheet_shutdown()
    check(not f.files[next_sheet.path] and #f.cleanup==0,'completed sheets are removed immediately')
end
do
    local f=fixture({duration=600});local X=f.env.X
    f.path='https://example.invalid/video.mp4'
    f.props.seekable=true
    f.props['stream-open-filename']=f.path
    local s=f.start()
    check(s and s.network and #f.jobs==0,'web video starts no background scan')
    local _,label=f.hover(595)
    check(label=='LOADING' and not f.fire(.10) and f.fire(.20),'web hover uses a longer debounce')
    local args=f.jobs[1].spec.args
    check(option(args,'-ss')=='590.000000' and option(args,'-i')==f.path,'late hover seeks to an interval')
    check(option(args,'-rw_timeout')=='3000000','the worker bounds network reads')
    local file=f.target_complete(1)
    check(select(1,f.frame(599))==file and #f.jobs==1,'hover frame is cached for its interval')
    f.hover(450);f.fire(.20)
    X.timeline_hover_leave()
    check(f.aborts[1]==2 and not s.hover_worker,'leaving the timeline cancels the network request')
    f.target_complete(2)
    check(not f.frame(450),'a late callback after leaving the timeline is ignored')
    f.hover(450);f.fire(.20);f.target_complete(3,1)
    _,label=f.hover(450)
    check(label=='NO PREVIEW' and not f.fire(.20),'a failed seek does not restart on every paint')
    f.now=f.now+4;X.timeline_hover_leave();f.hover(450)
    check(f.fire(.20),'a new hover can retry after the cooldown')
    X.preview_buffer_changed(true)
    check(f.aborts[2]==4 and not s.hover_worker,'buffering cancels the preview worker')
    X.preview_buffer_changed(false);f.hover(500)
    check(f.fire(.20),'network previews resume when buffering clears')
end
do
    local f=fixture({duration=600})
    f.path='https://example.invalid/video.mp4'
    f.props.seekable=true
    f.props['stream-open-filename']=f.path
    local s=f.start()
    f.hover(20);f.fire(.20)
    f.hover(590)
    check(f.aborts[1]==1 and not s.hover_worker,'jumping to a remote interval cancels the old request')
    check(f.fire(.20) and option(f.jobs[2].spec.args,'-ss')=='590.000000','the new interval needs only its debounce')
    f.target_complete(1)
    check(not f.frame(20) and s.hover_worker,'the cancelled response cannot replace the current request')
    f.target_complete(2)
    check(f.frame(590),'the replacement request supplies the visible frame')
end
do
    local f=fixture({duration=600})
    f.path='kairo-media://saved-server/item-id'
    f.env.X.media_server_is_uri=function(value) return value==f.path end
    f.props.seekable=true
    local proxy='http://127.0.0.1:4567/temporary-session/root'
    f.props['stream-open-filename']=proxy
    local s=f.start()
    check(s and s.network and s.media==f.path and s.input==proxy,'Server previews keep the saved identity and reuse the active playback proxy')
    f.hover(595);check(f.fire(.20),'Server previews use the bounded web hover path')
    local args=f.jobs[1].spec.args
    check(option(args,'-i')==proxy and option(args,'-headers')==nil and option(args,'-cookies')==nil,
        'Authenticated server preview requests use the existing proxy without exporting credentials')
    f.target_complete(1)
    check(f.frame(595),'A server item receives a correctly keyed hover frame')
end
do
    local f=fixture()
    f.path='https://example.invalid/watch?id=1'
    local video='https://cdn.example.invalid/selected.mp4'
    local audio='https://cdn.example.invalid/selected.m4a'
    local function encoded(url) return '%'..#url..'%'..url end
    f.props.seekable=true
    f.props['stream-open-filename']='edl://!new_stream;'..encoded(audio)..';!new_stream;'..encoded(video)
    f.props['user-data/mpv/ytdl/json-subprocess-result']={status=0,stdout='controlled extractor metadata'}
    f.web_formats={requested_formats={{url=audio,vcodec='none'},{url=video,vcodec='h264'}}}
    local s=f.start()
    check(s and s.input==video,'split A/V uses the video rendition from the current EDL')
    f.env.X.timeline_sheet_stop()
    f.web_formats.requested_formats[2].url='https://cdn.example.invalid/stale.mp4'
    check(not f.start(),'stale extractor metadata is not used')
    f.web_formats.requested_formats[2].url=video
    f.web_formats.requested_formats[2].fragments={{}}
    check(not f.start(),'a fragmented rendition is not sampled as an independent stream')
end

for _,props in ipairs({{seekable=false},{seekable=true,['partially-seekable']=true},
    {seekable=true,['metadata/by-key/is_live']='true'}}) do
    local f=fixture()
    f.path='https://example.invalid/live.m3u8'
    f.props=props;f.props['stream-open-filename']=f.path
    check(not f.start() and #f.jobs==0,'live, partially seekable and unseekable media start no worker')
end

local function private_web_fixture(descriptor)
    local f=fixture({duration=600})
    f.path='https://page.example/watch/1'
    f.props.seekable=true
    f.props['stream-open-filename']=descriptor.url
    f.env.X.watch_source_get=function() return {video=descriptor,can_seek=true,live=false} end
    f.env.X.media_server_request=function(request,callback)
        local id=#f.jobs+1
        f.jobs[id]={spec=request,callback=callback}
        return id
    end
    function f.proxy_ready(data)
        local proxy=assert(f.env.X.timeline_sheet.preview_proxy)
        f.files[proxy.state_path]={data='proxy-ready'};f.json['proxy-ready']=data
        check(f.fire(.05),'The proxy has a bounded readiness poll')
    end
    return f
end

-- Private headers and scoped cookies stay inside an owned loopback session.
do
    local source={url='https://video.example/selected.mp4?key=private-query',
        headers='Authorization: Bearer private-token\r\nReferer: https://page.example/watch/1\r\nUser-Agent: selected-client\r\n',
        cookies='session=private-cookie; domain=video.example; path=/; secure;\n'}
    local f=private_web_fixture(source);local X=f.env.X;local s=f.start()
    check(s and #f.jobs==0,'Opening an authenticated video creates no idle preview helper')
    f.hover(15);check(f.fire(.20),'Private previews retain the stable-hover debounce')
    check(#f.jobs==1 and not s.hover_worker,'FFmpeg waits for an authenticated proxy')
    local request=f.jobs[1].spec
    check(request.action=='proxy-session' and request.url==source.url and request.owner==42,
        'The helper reuses the selected opened rendition and this player owner')
    check(request.headers.Authorization=='Bearer private-token' and request.cookies==source.cookies,
        'Required origin headers and scoped cookies reach only the private helper request')
    local loopback='http://127.0.0.1:4567/opaque-preview-session-123456789/root'
    f.proxy_ready({ok=true,url=loopback,headers={}})
    local args=f.jobs[2].spec.args
    check(option(args,'-i')==loopback and not table.concat(args,' '):find('private-',1,true)
        and option(args,'-headers')==nil and option(args,'-cookies')==nil,
        'The FFmpeg command sees only an opaque loopback address')
    f.target_complete(2);check(f.frame(15),'An authenticated hover publishes a frame')
    f.hover(95);f.fire(.20)
    check(#f.jobs==3 and option(f.jobs[3].spec.args,'-i')==loopback,
        'Moving across the timeline reuses one helper and never re-extracts the page')
    f.target_complete(3)
    local old_proxy=s.preview_proxy
    X.timeline_hover_leave()
    check(not s.preview_proxy and f.aborts[#f.aborts]==1 and not f.files[old_proxy.state_path],
        'Leaving the timeline closes the helper and deletes readiness state')
    f.hover(195);f.fire(.20)
    local next_proxy=s.preview_proxy
    check(next_proxy and next_proxy.state_path~=old_proxy.state_path,'A later hover owns a new unique session')
    f.jobs[1].callback(nil,'late helper exit')
    check(s.preview_proxy==next_proxy,'An old helper exit cannot cancel the new session')
    X.timeline_sheet_stop()
    check(not s.preview_proxy and f.aborts[#f.aborts]==4,'File close cancels a helper that is still starting')
end

-- User-Agent alone needs no helper; cookies and explicit proxies do.
do
    local f=private_web_fixture({url='https://video.example/public.mp4',headers='User-Agent: rendition-client\r\n',cookies=''})
    f.start();f.hover(25);f.fire(.20)
    check(#f.jobs==1 and f.jobs[1].spec.name=='subprocess' and option(f.jobs[1].spec.args,'-user_agent')=='rendition-client',
        'Public playback keeps the lightweight direct path with its selected user agent')
end
for _,dependency in ipairs({{cookies='a=b; domain=video.example; path=/;\n'}, {proxy='http://127.0.0.1:8888'}}) do
    dependency.url='https://video.example/selected.mp4';dependency.headers=''
    local f=private_web_fixture(dependency);local s=f.start();f.hover(25);f.fire(.20)
    check(#f.jobs==1 and f.jobs[1].spec.action=='proxy-session','Cookie/proxy dependent inputs use the helper')
    f.now=f.now+4.1;f.fire(.05)
    check(not s.preview_proxy and not s.hover_worker and f.aborts[1]==1,
        'An unready helper has a bounded deadline and no unauthenticated fallback')
    f.hover(25)
    check(#f.jobs==1,'A failed private preview cannot create an immediate retry loop')
end
for _,invalid in ipairs({{ok=true,url='https://other.example/root',headers={}},
    {ok=true,url='http://127.0.0.1:4567/opaque-preview-session-123456789/root',headers={Authorization='leak'}}}) do
    local f=private_web_fixture({url='https://video.example/selected.mp4',headers='Authorization: private\r\n',cookies=''})
    local s=f.start();f.hover(25);f.fire(.20);f.proxy_ready(invalid)
    check(not s.preview_proxy and #f.jobs==1 and f.aborts[1]==1,
        'Unexpected proxy addresses or exported headers never start a decoder')
end
do
    local f=private_web_fixture({url='https://video.example/selected.mp4',headers='Authorization: private\r\n',cookies=''})
    local s=f.start();f.hover(25);f.fire(.20)
    f.env.X.preview_buffer_changed(true)
    check(not s.preview_proxy and f.aborts[1]==1,'Playback buffering cancels a pending authenticated preview')
end
print('Timeline preview: '..checks..' checks passed')
