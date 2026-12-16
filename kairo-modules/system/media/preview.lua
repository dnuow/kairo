local ok_ffi,ffi=pcall(require,'ffi')
local use_ffi=ok_ffi and jit and jit.os=='Windows' and not rawget(_G,'__KAIRO_MOCK')
local winmm
if use_ffi then
    pcall(ffi.cdef,[[
        int PlaySoundA(const void *pszSound, void *hmod, uint32_t fdwSound);
    ]])
    local ok,lib=pcall(ffi.load,'winmm')
    if ok then winmm=lib else use_ffi=false end
end

local ffi_samples,ffi_gain=nil,-1
local function build_wav(name,level)
    local p=path('~~/kairo-modules/r5.8.6-resize/assets/sounds/'..name)
    local f=io.open(p,'rb');if not f then return nil end
    local raw=f:read('*a');f:close()
    if not raw or #raw<44 then return nil end
    local pos=raw:find('data',13,true)
    if not pos or pos+7>#raw then return nil end
    local fmt=raw:byte(21)+(raw:byte(22) or 0)*256
    local bits=raw:byte(35)+(raw:byte(36) or 0)*256
    if fmt~=1 or bits~=16 then return nil end
    local start=pos+8
    local n=#raw
    local buf=ffi.new('uint8_t[?]',n)
    ffi.copy(buf,raw,n)
    local scale=clamp(level,0,100)/100
    for i=start-1,n-2,2 do
        local v=buf[i]+buf[i+1]*256
        if v>=32768 then v=v-65536 end
        local s=math.floor(v*scale+.5)
        if s>32767 then s=32767 elseif s<-32768 then s=-32768 end
        if s<0 then s=s+65536 end
        buf[i]=s%256
        buf[i+1]=math.floor(s/256)
    end
    return buf
end

local function helper_stop()
    local worker=X.sound_worker;X.sound_worker=nil
    if worker and worker.id then pcall(mp.abort_async_command,worker.id) end
end
local function helper_sound()
    if prefs.sounds~='yes' or X.sound_worker then return end
    local gain=math.floor(clamp(tonumber(prefs.sound_volume) or 100,0,100)+.5)
    if gain<=0 then return end
    local now=mp.get_time();if now-X.last_sound<.045 or now<(X.sound_retry_after or 0) then return end
    local worker={};X.sound_worker=worker;X.last_sound=now
    local sample=path('~~/kairo-modules/r5.8.6-resize/assets/sounds/'..(prefs.sound_style=='Soft' and 'soft.wav' or 'crystal.wav'))
    local args
    if package.config:sub(1,1)=='\\' then
        local binary=path('~~/kairo-modules/system/assets/kairo-sound.exe')
        args={binary,sample,tostring(gain)}
    else
        args={'sh','-c','if command -v pw-play >/dev/null 2>&1; then exec pw-play "$1"; elif command -v paplay >/dev/null 2>&1; then exec paplay "$1"; elif command -v aplay >/dev/null 2>&1; then exec aplay -q "$1"; else exit 1; fi','_',sample}
    end
    worker.id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=false,capture_stderr=false},function(ok,result)
        if X.sound_worker==worker then X.sound_worker=nil;if not ok or not result or result.status~=0 then X.sound_retry_after=mp.get_time()+5 end end
    end)
end
function X.sound_stop()
    if winmm then pcall(function() winmm.PlaySoundA(nil,nil,0) end) end
    ffi_samples=nil;ffi_gain=-1
    helper_stop()
end
function X.sound_start() end
function X.sound()
    local gain=math.floor(clamp(tonumber(prefs.sound_volume) or 100,0,100)+.5)
    if prefs.sounds~='yes' or gain<=0 then return end
    local now=mp.get_time();if now-X.last_sound<.045 then return end
    if use_ffi and winmm then
        if not ffi_samples or gain~=ffi_gain then
            local c=build_wav('crystal.wav',gain);local s=build_wav('soft.wav',gain)
            if c and s then
                pcall(function() winmm.PlaySoundA(nil,nil,0) end)
                ffi_samples={crystal=c,soft=s};ffi_gain=gain
            else use_ffi=false end
        end
        if use_ffi and ffi_samples then
            local buf=prefs.sound_style=='Soft' and ffi_samples.soft or ffi_samples.crystal
            local ok,result=pcall(function() return winmm.PlaySoundA(buf,nil,7) end)
            if ok and result~=0 then X.last_sound=now;return end
            pcall(function() winmm.PlaySoundA(nil,nil,0) end)
            use_ffi=false;ffi_samples=nil;ffi_gain=-1
        end
    end
    helper_sound()
end

function X.hash(s)
    local h,k=5381,2166136261;for i=1,#s do local b=s:byte(i);h=(h*33+b)%4294967296;k=(k*131+b)%4294967296 end
    return string.format('%08x%08x',h,k)
end

function X.thumb_dims(item)
    local shape=item and item.preview_shape
    if shape=='library-frame' then return 512,288 end
    if shape=='library-poster' then return 256,384 elseif shape=='library-square' then return 384,384 end
    if shape=='music-cover' then return 320,320 elseif shape=='poster' then return 112,168 elseif shape=='square' then return 144,144 end
    return 160,90
end

function X.thumb_ok(p,w,h) local info=utils.file_info(p);return info and info.size==(w or 160)*(h or 90)*4 end
function X.thumb_cached(p,w,h) local info=X.cached_info(p);return info and info.size==(w or 160)*(h or 90)*4 or false end

function X.library_frame_percent(item)
    if item.library_percent then return item.library_percent end
    local saved=X.preview_seeks and X.preview_seeks[X.key(item.path)];if type(saved)=='number' and saved>=15 and saved<=85 then return saved end
    local seed=tonumber(X.hash(item.path):sub(1,8),16) or 0
    return 18+seed%65
end
function X.thumbnail_process(item,p,done,job)
    local still=item.still_image or item.stream_art_key
    local cover=still or item.preview_shape=='music-cover' or item.art_key and item.art_key:match('^album:')
    local library_frame=item.library_preview and item.preview_time==nil and not cover
    local percent=library_frame and X.library_frame_percent(item)
    local unknown=library_frame and (tonumber(item.duration) or 0)<=0
    local pos=cover and 0 or item.preview_time or math.max(0,(tonumber(item.duration) or 0)*(tonumber(prefs.thumbnail_position) or 20)/100)
    if percent then pos=(tonumber(item.duration) or 0)*percent/100 end
    local w,h=X.thumb_dims(item)
    local base_vf=string.format("scale=w='max(1,round(min(%d,%d*dar)))':h='max(1,round(min(%d,%d/dar)))',setsar=1,pad=%d:%d:(ow-iw)/2:(oh-ih)/2",w,h,h,w,w,h)
    local ff_vf=library_frame and ('thumbnail=n=16,'..base_vf) or base_vf
    local mpv_vf=library_frame and ('thumbnail=n=12,'..base_vf) or base_vf
    local seek_preview=item.preview_time~=nil and not cover
    local function ffmpeg(callback)
        local runtime=read(path('~~/kairo-runtime.json'));local binary=runtime.ffmpeg or 'ffmpeg';local args={binary,'-nostdin','-hide_banner','-loglevel','error','-y'}
        if item.server_cover then args[#args+1]='-protocol_whitelist';args[#args+1]='file' end
        if seek_preview then args[#args+1]='-noaccurate_seek' end
        if not cover then args[#args+1]='-ss';args[#args+1]=tostring(pos) end
        if seek_preview then for _,v in ipairs({'-skip_frame','nokey'}) do args[#args+1]=v end end
        for _,v in ipairs({'-threads','2','-filter_threads','1','-i',item.path,'-map','0:v:0','-frames:v','1','-an','-sn','-vf',ff_vf}) do args[#args+1]=v end
        for _,v in ipairs({'-pix_fmt','bgra','-threads','1','-f','rawvideo',p..'.tmp'}) do args[#args+1]=v end
        local id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true},callback)
        if job then job.id=id end;return id
    end
    local function bundled(callback,fast)
        if job and job.canceled then return end
        local runtime=read(path('~~/kairo-runtime.json'))
        local binary=runtime.mpv or (package.config:sub(1,1)=='\\' and 'mpv.exe' or 'mpv')
        local args={binary,'--no-config','--load-scripts=no','--scripts=','--osc=no','--force-window=no','--vo=lavc','--vd-lavc-threads=2','--ao=null','--audio=no','--sub=no','--idle=no','--keep-open=no','--frames=1'}
        -- Library artwork can sample a nearby keyframe. Keep the multi-frame
        -- filter and avoid buffering playback or looking for external files.
        if fast then
            for _,v in ipairs({'--hr-seek=no','--demuxer-readahead-secs=0','--cache=no','--autoload-files=no','--sub-auto=no','--audio-file-auto=no'}) do args[#args+1]=v end
        end
        if seek_preview then for _,v in ipairs({'--hr-seek=no','--vd-lavc-skiploopfilter=all','--vd-lavc-fast=yes'}) do args[#args+1]=v end end
        if not cover then args[#args+1]='--start='..(unknown and (tostring(percent)..'%') or tostring(pos)) end
        for _,v in ipairs({'--of=rawvideo','--ovc=rawvideo','--vf=lavfi=['..mpv_vf..'],format=bgra','--o='..p..'.tmp','--',item.path}) do args[#args+1]=v end
        local id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true},callback)
        if job then job.id=id end;return id
    end
    if library_frame and not item.path:find('://',1,true) and (unknown or prefs.thumbnail_engine=='Bundled mpv' or X.use_bundled_thumbs) then
        return bundled(function(ok,res)
            if job and job.canceled then return done(ok,res) end
            if ok and res and res.status==0 and X.thumb_ok(p..'.tmp',w,h) then return done(ok,res) end
            os.remove(p..'.tmp')
            bundled(done)
        end,true)
    end
    if unknown then return bundled(done) end
    if cover and prefs.thumbnail_engine=='Auto' then return ffmpeg(function(ok,res) if ok and res and res.status==0 and X.thumb_ok(p..'.tmp',w,h) then done(ok,res) else bundled(done) end end) end
    if prefs.thumbnail_engine=='Bundled mpv' or X.use_bundled_thumbs then return bundled(done)
    else return ffmpeg(function(ok,result)
        if prefs.thumbnail_engine=='Auto' and (not ok or result and (result.status==-1 or result.error_string=='init')) then
            X.use_bundled_thumbs=true;bundled(done)
        else done(ok,result) end
    end) end
end

function X.fit_preview(t,sw,sh)
    local bw,bh=t.w*sw/W,t.h*sh/H
    local nw,nh=t.nw or select(1,X.thumb_dims(t.item)),t.nh or select(2,X.thumb_dims(t.item))
    local factor=math.min(bw/nw,bh/nh)
    local dw,dh=math.max(1,math.floor(nw*factor+.5)),math.max(1,math.floor(nh*factor+.5))
    return math.floor(t.x*sw/W+(bw-dw)/2+.5),math.floor(t.y*sh/H+(bh-dh)/2+.5),dw,dh
end

local sheet_w,sheet_h,sheet_pad_w=228,128,256
local sheet_stride=sheet_pad_w*4
local sheet_bytes=sheet_stride*sheet_h
local sheet_serial=0
local sheet_windows=package.config:sub(1,1)=='\\'
local sheet_cleanup={}
local sheet_process_token
local web_probe
local stop_preview_proxy

local function remove_sheet_file(file)
    local removed=os.remove(file) or not utils.file_info(file)
    if sheet_windows then sheet_cleanup[file]=not removed or nil end
end

function X.timeline_sheet_shutdown()
    X.timeline_sheet_stop()
    if not sheet_windows or not next(sheet_cleanup) then return end
    local files={}
    for file in pairs(sheet_cleanup) do files[#files+1]=X.psquote(file) end
    -- FFmpeg may still own the output handle when Lua shuts down. A detached
    -- process waits for this mpv instance, then retries deleting our files.
    local cleanup=([[
        $files=@(%s)
        try {
            $owner=[Diagnostics.Process]::GetProcessById(%d)
            try { $null=$owner.WaitForExit(5000) } finally { $owner.Dispose() }
        } catch {}
        $deadline=[DateTime]::UtcNow.AddSeconds(3)
        do {
            $remaining=@()
            foreach ($file in $files) {
                try { [IO.File]::Delete($file) } catch { $remaining += $file }
            }
            if (!$remaining.Count) { break }
            $files=$remaining
            Start-Sleep -Milliseconds 100
        } while ([DateTime]::UtcNow -lt $deadline)
    ]]):format(table.concat(files,','),utils.getpid())
    mp.command_native({name='subprocess',args={'powershell.exe','-NoProfile','-NonInteractive',
        '-WindowStyle','Hidden','-Command',cleanup},detach=true,playback_only=false})
end

local function wake_preview()
    dirty=true
    if X.wake then X.wake('background') end
end

function X.timeline_hover_clear()
    local s=X.timeline_sheet
    if not s then return end
    if s.hover_index then s.failed_index=nil end
    s.hover_index=nil
    if s.hover_timer then s.hover_timer:kill();s.hover_timer=nil end
end

local function stop_hover_worker(s)
    X.timeline_hover_clear()
    local worker=s.hover_worker
    if not worker then return end
    s.hover_worker=nil
    if worker.deadline then worker.deadline:kill() end
    pcall(mp.abort_async_command,worker.id)
end

function X.timeline_hover_leave()
    local s=X.timeline_sheet
    if s and s.on_demand then
        stop_hover_worker(s)
        stop_preview_proxy(s)
        s.failed_index=nil
    else X.timeline_hover_clear() end
end

function X.timeline_sheet_stop()
    local s=X.timeline_sheet
    if not s then return end
    s.canceled=true
    stop_hover_worker(s)
    stop_preview_proxy(s)
    for _,file in pairs(s.hover_files) do remove_sheet_file(file) end
    for _,part in ipairs(s.parts or {}) do remove_sheet_file(part.file) end
    local running=s.id
    if running then pcall(mp.abort_async_command,running);s.id=nil end
    remove_sheet_file(s.tmp)
    -- Even an absent output may still be created before the abort settles.
    if sheet_windows and running then sheet_cleanup[s.tmp]=true end
    remove_sheet_file(s.path)
    X.timeline_sheet=nil
end

local function http_preview_url(url)
    if type(url)~='string' or #url>8192 or url:find('[%c%s]') then return end
    local authority=url:match('^https?://([^/?#]+)')
    if authority and not authority:find('@',1,true) then return url end
end

local function web_preview_source()
    if not gb('seekable',false) or gb('partially-seekable',false) then return end
    local live=tostring(gp('metadata/by-key/is_live','')):lower()
    if live=='true' or live=='yes' or live=='1' then return end
    -- Reuse the input mpv already resolved, including its per-rendition
    -- authorization. A preview must never launch another page extraction.
    if X.watch_source_get then
        local source,record=X.watch_source_get(gp('path',''))
        source=source or record and record.probe_source
        if source and not source.live and source.can_seek and source.video
            and http_preview_url(source.video.url) then return source.video.url,source.video end
        -- A server's existing loopback proxy is independently safe to reuse,
        -- even while a separate audio track is being registered for sharing.
        if not (X.media_server_is_uri and X.media_server_is_uri(gp('path',''))) then return end
    end
    local target=gp('stream-open-filename','')
    if http_preview_url(target) then return target end
    if type(target)~='string' or not target:match('^edl://') then return end
    -- The ytdl hook may wrap separate video and audio in an EDL. Only use a
    -- single video rendition mpv actually opened, never individual segments.
    local result=mp.get_property_native('user-data/mpv/ytdl/json-subprocess-result')
    if type(result)~='table' or result.status~=0 or type(result.stdout)~='string' or #result.stdout>4*1024*1024 then return end
    local info=utils.parse_json(result.stdout)
    if type(info)~='table' or info.is_live or info.live_status=='is_live' or info.live_status=='is_upcoming' then return end
    local formats=type(info.requested_formats)=='table' and info.requested_formats or {info}
    for _,format in ipairs(formats) do
        if type(format)=='table' and type(format.vcodec)=='string' and format.vcodec~='none'
            and not format.has_drm and not (type(format.fragments)=='table' and #format.fragments>0)
            and http_preview_url(format.url)
            and target:find('%'..#format.url..'%'..format.url,1,true) then
            return format.url
        end
    end
end

function X.timeline_media_key(value)
    local original=type(value)=='string' and value:gsub('^ytdl://','')
    if not original or original=='' then return end
    if X.media_server_is_uri and X.media_server_is_uri(original) then return original end
    if original:match('^%a[%w+.-]*://') then return http_preview_url(original) end
    return absolute(original)
end

local function start_scan(s)
    local first=s.first or 0
    local limit=s.limit-first
    local vf=string.format('fps=1/%d:start_time=0:eof_action=pass,',s.interval)..s.filter
    local args={s.binary,'-nostdin','-hide_banner','-loglevel','error','-y','-skip_frame','nokey','-threads',prefs.timeline_threads==1 and '1' or '2','-filter_threads','1','-i',s.input,'-map','0:V:0','-an','-sn','-vf',vf,'-frames:v',tostring(limit),'-pix_fmt','bgra','-threads','1','-f','rawvideo',s.tmp}
    if first>0 then
        table.insert(args,7,tostring(first*s.interval))
        table.insert(args,7,'-ss')
    end
    local tmp=s.tmp
    s.id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=false,capture_stderr=true},function(ok,res)
        if s.canceled or X.timeline_sheet~=s then remove_sheet_file(tmp);return end
        s.id=nil
        local fi=utils.file_info(tmp)
        if s.interrupted then
            -- FFmpeg can be stopped mid-frame. Only expose complete frames.
            local n=math.min(limit,math.floor((fi and fi.size or 0)/sheet_bytes))
            if n>0 then
                s.parts=s.parts or {}
                s.parts[#s.parts+1]={file=tmp,first=first}
                s.first=first+n
            else remove_sheet_file(tmp) end
            s.tmp=s.path..'.'..s.retries..'.tmp'
            s.interrupted=nil
            if n==limit then s.done=true;s.count=s.limit;s.waiting=nil end
            wake_preview()
            return
        end
        if ok and res and res.status==0 and fi and fi.size>=sheet_bytes and fi.size%sheet_bytes==0 and fi.size<=limit*sheet_bytes then
            os.remove(s.path)
            if os.rename(tmp,s.path) then
                s.done=true;s.count=first+math.floor(fi.size/sheet_bytes);wake_preview()
                return
            end
        end
        remove_sheet_file(tmp)
        s.decoder_missing=not ok or (res and (res.status==-1 or res.error_string=='init'))
        s.failed=true;wake_preview()
    end)
end

local function yield_scan(s)
    s.sample=nil
    if not s.id or s.interrupted then return end
    s.retries=(s.retries or 0)+1
    s.interrupted=true
    s.waiting=math.min(60,5*2^math.min(4,s.retries-1))
    mp.abort_async_command(s.id)
end

-- Reuse the player clock. Watch only active adaptive scans and their cooldown.
function X.preview_tick(number)
    number=number or gn
    local s=X.timeline_sheet
    if not s or not s.adaptive or s.interrupted or not (s.id or s.waiting) then return end
    if X.buffering or gb('seeking',false) or X.loading_media then s.sample=nil;return end
    local now=mp.get_time()
    local a=s.sample
    if a and now-a.at<1 then return end
    local pos=number('time-pos')
    local speed=number('speed',1)
    local drops=number('frame-drop-count',0)
    local paused=gb('pause',false)
    if not pos then s.sample=nil;return end
    local b={at=now,pos=pos,speed=speed,drops=drops,paused=paused,bad=0,stable=0}
    s.sample=b
    if not a or a.speed~=speed or a.paused~=paused or pos<a.pos or drops<a.drops then return end
    local dt=now-a.at
    local fps=number('container-fps',0)*speed
    local hz=number('display-fps',0)
    local target=hz>0 and math.min(fps,hz) or fps
    local lost=drops-a.drops-(fps-target)*dt
    if not paused and (pos-a.pos<dt*speed*.75 or lost>=math.max(3,target*dt*.12)) then
        b.bad=a.bad+1
        if b.bad>=2 then yield_scan(s) end
    elseif s.waiting then
        b.stable=a.stable+math.min(dt,2)
        if b.stable>=s.waiting then s.waiting=nil;s.sample=nil;start_scan(s) end
    end
end

function X.timeline_sheet_start()
    if X.quitting then return end
    if X.audio_only or prefs.timeline_preview~='yes' or prefs.thumbnails~='yes'
        or X.watch_native_guest and X.watch_native_guest() then X.timeline_sheet_stop();return end
    if X.buffering then return end
    if X.loading_media or X.media_loaded==false then X.timeline_sheet_stop();return end
    local media=X.timeline_media_key(gp('path'))
    if not media or not mp.get_property_native('video-params') then X.timeline_sheet_stop();return end
    -- A live stream can return both the default and a property error.
    local dur=gn('duration',0) or 0
    if not (dur>0 and dur<math.huge) then X.timeline_sheet_stop();return end
    local network=http_preview_url(media)~=nil or X.media_server_is_uri and X.media_server_is_uri(media) or false
    local current=X.timeline_sheet
    local base_iv=clamp(tonumber(prefs.timeline_interval) or 10,5,60)
    local input,info,descriptor
    if network then
        if current and current.media==media and current.network and current.interval==base_iv and current.duration==dur then return end
        if web_probe and web_probe.media==media and mp.get_time()<web_probe.retry_at then return end
        input,descriptor=web_preview_source()
        if not input then
            X.timeline_sheet_stop()
            web_probe={media=media,retry_at=mp.get_time()+1}
            return
        end
        web_probe=nil
    else
        info=utils.file_info(media)
        local size=info and tonumber(info.size) or 0
        if not (size>0 and size<math.huge) then X.timeline_sheet_stop();return end
        input=media
    end
    local iv=network and base_iv or math.max(base_iv,math.ceil(dur/240))
    local limit=math.min(240,math.ceil(dur/iv))
    local key=X.hash(table.concat({'sheet-v3',media,info and info.size or 0,info and info.mtime or 0,iv,limit},'|'))
    -- Hovering before the delayed file-loaded hook must not restart its pass.
    if current and not current.canceled and current.media==media and current.key==key then return end
    X.timeline_sheet_stop()
    sheet_serial=sheet_serial+1
    -- Both files belong to this open, so another player cannot replace/delete them.
    sheet_process_token=sheet_process_token or ('%d-%d'):format(os.time(),math.floor(mp.get_time()*1000)%1000000)
    local file=path('~~/kairo-cache/sheet-'..key..'-'..utils.getpid()..'-'..sheet_process_token..'-'..sheet_serial..'.bgra')
    local tmp=file..'.tmp'
    local s={media=media,input=input,network=network,key=key,path=file,tmp=tmp,interval=iv,duration=dur,limit=limit,w=sheet_w,h=sheet_h,stride=sheet_stride,bytes=sheet_bytes,done=false,canceled=false,count=0,
        hover_files={},hover_order={},hover_failed={}}
    s.on_demand=network or prefs.preview_mode=='On-demand'
    s.adaptive=not s.on_demand and prefs.preview_mode~='Background'
    X.timeline_sheet=s
    local runtime=read(path('~~/kairo-runtime.json'))
    local binary=type(runtime)=='table' and runtime.ffmpeg
    if type(binary)~='string' or not binary:find('%S') then binary='ffmpeg' end
    s.binary=binary
    s.filter=string.format('scale=w=%d:h=%d:force_original_aspect_ratio=decrease,setsar=1,pad=%d:%d:(%d-iw)/2:(%d-ih)/2,format=bgra',
        sheet_w,sheet_h,sheet_pad_w,sheet_h,sheet_w,sheet_h)
    if network then
        local agent=gp('user-agent','')
        if descriptor then
            local headers,needed={},descriptor.proxy~=nil or (descriptor.cookies or '')~=''
            for line in (descriptor.headers or ''):gmatch('[^\r\n]+') do
                local name,value=line:match('^([^:]+):%s*(.*)$')
                if name then
                    headers[name]=value
                    if name:lower()=='user-agent' then agent=value else needed=true end
                end
            end
            if needed then s.proxy_source={url=input,headers=headers,cookies=descriptor.cookies,proxy=descriptor.proxy} end
        end
        if type(agent)=='string' and #agent<=512 and not agent:find('%c') then s.user_agent=agent end
        return
    end
    if s.on_demand then return end
    start_scan(s)
end

function X.preview_buffer_changed(v)
    X.buffering=v==true;dirty=true
    local s=X.timeline_sheet
    if v then
        if perf then perf.buffer_events=(perf.buffer_events or 0)+1 end
        if s then
            stop_hover_worker(s)
            stop_preview_proxy(s)
            if s.adaptive then yield_scan(s) end
        end
        if X.wake then X.wake('background') end
    elseif not s and X.media_loaded then X.timeline_sheet_start() end
end

local function preview_index(s,time)
    -- The endpoint belongs to the final real interval.
    return math.floor(clamp(tonumber(time) or 0,0,math.max(0,s.duration-.000001))/s.interval)
end

local function sheet_slice(s,idx)
    local first=s.first or 0
    if idx<first then
        for i=#s.parts,1,-1 do
            local part=s.parts[i]
            if idx>=part.first then return part.file,(idx-part.first)*s.bytes end
        end
    end
    if s.on_demand or s.failed or s.waiting then return end
    if s.done then
        if idx<s.count then return s.path,(idx-first)*s.bytes end
        return
    end
    local fi=utils.file_info(s.tmp)
    if fi and fi.size>=(idx-first+1)*s.bytes then return s.tmp,(idx-first)*s.bytes end
end

function X.timeline_sheet_frame(abs_p,time)
    local s=X.timeline_sheet
    if not s or s.media~=abs_p then return end
    local idx=preview_index(s,time)
    local file,offset=sheet_slice(s,idx)
    if not file then file,offset=s.hover_files[idx],0 end
    if file then return file,offset,s.w,s.h,s.stride end
end

local start_hover_frame

local function remove_preview_proxy_state(proxy,retries)
    local removed=os.remove(proxy.state_path) or not utils.file_info(proxy.state_path)
    local temporary=os.remove(proxy.state_path..'.tmp') or not utils.file_info(proxy.state_path..'.tmp')
    if (not removed or not temporary) and retries>0 and not X.quitting then
        mp.add_timeout(.05,function() remove_preview_proxy_state(proxy,retries-1) end)
    end
end

stop_preview_proxy=function(s)
    local proxy=s.preview_proxy
    if not proxy then return end
    s.preview_proxy=nil
    if proxy.timer then proxy.timer:kill();proxy.timer=nil end
    remove_preview_proxy_state(proxy,10)
    local job=proxy.job;proxy.job=nil
    if job then pcall(mp.abort_async_command,job) end
end

local function preview_proxy(s)
    local existing=s.preview_proxy
    if existing then return existing.url end
    local owner=utils.getpid and tonumber(utils.getpid())
    if not X.media_server_request or not owner or owner<=0 then
        s.retry_after=mp.get_time()+3;return
    end
    s.proxy_serial=(s.proxy_serial or 0)+1
    local proxy={state_path=s.path..'.proxy-'..s.proxy_serial..'.json',deadline=mp.get_time()+4}
    s.preview_proxy=proxy
    remove_preview_proxy_state(proxy,0)
    local function failed()
        if s.preview_proxy~=proxy then remove_preview_proxy_state(proxy,10);return end
        local index=s.hover_index
        stop_hover_worker(s);stop_preview_proxy(s)
        s.failed_index=index;s.retry_after=mp.get_time()+3;wake_preview()
    end
    local request={action='proxy-session',owner=owner,state_path=proxy.state_path}
    for key,value in pairs(s.proxy_source) do request[key]=value end
    local job=X.media_server_request(request,function() failed() end)
    if s.preview_proxy~=proxy then return end
    proxy.job=job
    if not job then failed();return end
    local function ready()
        proxy.timer=nil
        if s.preview_proxy~=proxy or X.timeline_sheet~=s or s.canceled then return end
        local file=io.open(proxy.state_path,'rb')
        if file then
            local raw=file:read(8193);file:close()
            local data=raw and #raw<=8192 and utils.parse_json(raw)
            local port,token
            if type(data)=='table' and data.ok==true and type(data.url)=='string'
                and type(data.headers)=='table' and next(data.headers)==nil then
                port,token=data.url:match('^http://127%.0%.0%.1:(%d+)/([%w_-]+)/root$')
            end
            port=tonumber(port)
            if not port or port<1024 or port>65535 or not token or #token<24 then failed();return end
            proxy.url=data.url
            if s.hover_index~=nil then start_hover_frame(s,s.hover_index) end
        elseif mp.get_time()>=proxy.deadline then failed()
        else proxy.timer=mp.add_timeout(.05,ready) end
    end
    proxy.timer=mp.add_timeout(.05,ready)
end

start_hover_frame=function(s,idx)
    if X.timeline_sheet~=s or s.hover_index~=idx or s.hover_worker
        or X.buffering or s.decoder_missing then return end
    if sheet_slice(s,idx) then wake_preview();return end
    local input=s.input
    if s.proxy_source then input=preview_proxy(s);if not input then return end end
    -- Input-side seeking jumps to the requested interval instead of waiting
    -- for the background scan to work its way through a long video.
    s.hover_serial=(s.hover_serial or 0)+1
    local worker={path=s.path..'.hover-'..s.hover_serial}
    local target=string.format('%.6f',idx*s.interval)
    local args={s.binary,'-nostdin','-hide_banner','-loglevel','error','-y','-ss',target}
    if s.network then
        for _,arg in ipairs({'-protocol_whitelist','http,https,tcp,tls,crypto,httpproxy','-rw_timeout','3000000',
            '-probesize','1048576','-analyzeduration','1500000'}) do args[#args+1]=arg end
        if input:match('^https://') then args[#args+1]='-tls_verify';args[#args+1]='1' end
        if not s.proxy_source and s.user_agent and s.user_agent~='' then
            args[#args+1]='-user_agent';args[#args+1]=s.user_agent
        end
    end
    for _,arg in ipairs({'-threads','1','-filter_threads','1','-i',input,'-map','0:V:0','-an','-sn',
        '-vf',s.filter,'-frames:v','1','-pix_fmt','bgra','-threads','1','-f','rawvideo','pipe:1'}) do args[#args+1]=arg end
    s.hover_worker=worker
    worker.id=mp.command_native_async({name='subprocess',args=args,playback_only=false,
        capture_stdout=true,capture_stderr=true,capture_size=s.bytes+4096},function(ok,result)
        if s.hover_worker~=worker then return end
        s.hover_worker=nil
        if worker.deadline then worker.deadline:kill() end
        local frame=ok and result and result.status==0 and result.stdout
        local saved=false
        if type(frame)=='string' and #frame==s.bytes then
            local file=io.open(worker.path,'wb')
            if file then
                local written=file:write(frame)
                saved=file:close() and written
            end
        end
        if saved then
            s.hover_files[idx]=worker.path
            local order=s.hover_order
            order[#order+1]=idx
            if #order>12 then
                local expired=table.remove(order,1)
                remove_sheet_file(s.hover_files[expired])
                s.hover_files[expired]=nil
            end
        else
            remove_sheet_file(worker.path)
            if s.on_demand then
                s.failed_index=idx
                s.retry_after=mp.get_time()+3
            else s.hover_failed[idx]=true end
        end
        wake_preview()
    end)
    worker.deadline=mp.add_timeout(4,function()
        if s.hover_worker~=worker then return end
        stop_hover_worker(s)
        if s.on_demand then
            s.failed_index=idx
            s.retry_after=mp.get_time()+3
        else s.hover_failed[idx]=true end
        wake_preview()
    end)
end

function X.timeline_hover_request(abs_p,time)
    local s=X.timeline_sheet
    if not s or s.media~=abs_p or s.decoder_missing or X.buffering then return false end
    local idx=preview_index(s,time)
    if s.hover_index~=idx then
        if s.on_demand then stop_hover_worker(s) else X.timeline_hover_clear() end
        s.hover_index=idx
    end
    if s.on_demand and (s.failed_index==idx or mp.get_time()<(s.retry_after or 0)) then return false end
    if s.hover_failed[idx] then return not s.done and not s.failed end
    if not s.hover_worker and not s.hover_timer then
        s.hover_timer=mp.add_timeout(s.on_demand and .20 or .10,function()
            s.hover_timer=nil
            start_hover_frame(s,idx)
        end)
    end
    return true
end

function X.thumb(item,x,y,w,h,shape)
    if prefs.thumbnails~='yes' or not item or not item.path or item.path:match('^%a[%w+.-]*://') then return end
    if not shape and not item.preview_shape and item.preview_time==nil and X.media_kind(item.path)=='Music' then shape='music-cover' end
    if shape then local copy={};for k,v in pairs(item) do copy[k]=v end;copy.preview_shape=shape;item=copy end
    local nw,nh=X.thumb_dims(item)
    if X.wait_album and X.wait_album(item) then return false end
    local p=X.thumb_path(item)
    local ready=X.thumb_cached(p,nw,nh)
    X.thumbs[#X.thumbs+1]={item=item,path=p,x=x,y=y+shift,w=w,h=h,nw=nw,nh=nh,ready=ready}
    if not item.silent_preview and not ready then
        if w<100 and h>=18 then
            local size=math.min(26,math.floor(math.min(w,h)*.54))
            if X.failed[p] then
                icon(x+w/2,y+h/2,item.preview_shape=='music-cover' and 'music' or 'chapter',C.mute,C.deep,size)
            else
                txt(x+w/2,y+h/2,'…',14,C.mute,5,EN,{x,y,x+w,y+h},false,true)
            end
        else
            X.label(x+w/2,y+h/2,X.failed[p] and 'NO PREVIEW' or 'PREVIEW',10,C.mute,5,EN,{x+2,y,x+w-2,y+h})
        end
    end
    return ready
end
