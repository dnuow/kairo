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
        if seek_preview then args[#args+1]='-noaccurate_seek' end
        if not cover then args[#args+1]='-ss';args[#args+1]=tostring(pos) end
        if seek_preview then for _,v in ipairs({'-skip_frame','nokey'}) do args[#args+1]=v end end
        for _,v in ipairs({'-threads','2','-filter_threads','1','-i',item.path,'-map','0:v:0','-frames:v','1','-an','-sn','-vf',ff_vf}) do args[#args+1]=v end
        for _,v in ipairs({'-pix_fmt','bgra','-threads','1','-f','rawvideo',p..'.tmp'}) do args[#args+1]=v end
        local id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true},callback)
        if job then job.id=id end;return id
    end
    local function bundled(callback)
        if job and job.canceled then return end
        local runtime=read(path('~~/kairo-runtime.json'))
        local binary=runtime.mpv or (package.config:sub(1,1)=='\\' and 'mpv.exe' or 'mpv')
        local args={binary,'--no-config','--load-scripts=no','--scripts=','--osc=no','--force-window=no','--vo=lavc','--vd-lavc-threads=2','--ao=null','--audio=no','--sub=no','--idle=no','--keep-open=no','--frames=1'}
        if seek_preview then for _,v in ipairs({'--hr-seek=no','--vd-lavc-skiploopfilter=all','--vd-lavc-fast=yes'}) do args[#args+1]=v end end
        if not cover then args[#args+1]='--start='..(unknown and (tostring(percent)..'%') or tostring(pos)) end
        for _,v in ipairs({'--of=rawvideo','--ovc=rawvideo','--vf=lavfi=['..mpv_vf..'],format=bgra','--o='..p..'.tmp','--',item.path}) do args[#args+1]=v end
        local id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true},callback)
        if job then job.id=id end;return id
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

function X.timeline_sheet_stop()
    local s=X.timeline_sheet
    if not s then return end
    s.canceled=true
    if s.id then pcall(mp.abort_async_command,s.id);s.id=nil end
    if s.tmp then os.remove(s.tmp) end
    if s.path then os.remove(s.path) end
    X.timeline_sheet=nil
end

function X.timeline_sheet_start()
    if X.audio_only or prefs.timeline_preview~='yes' or prefs.thumbnails~='yes' then X.timeline_sheet_stop();return end
    if X.buffering or X.preview_wait then return end
    if X.loading_media or X.media_loaded==false then X.timeline_sheet_stop();return end
    local p=gp('path');if not p or p:match('^%a[%w+.-]*://') then X.timeline_sheet_stop();return end
    if not mp.get_property_native('video-params') then X.timeline_sheet_stop();return end
    local dur=tonumber(gn('duration',0)) or 0
    if not (dur>0 and dur<math.huge) then X.timeline_sheet_stop();return end
    local abs_p=absolute(p)
    local info=utils.file_info(abs_p);if not info then X.timeline_sheet_stop();return end
    local size=tonumber(info.size) or 0
    if not (size>0 and size<math.huge) then X.timeline_sheet_stop();return end
    local base_iv=clamp(tonumber(prefs.timeline_interval) or 10,5,60)
    local iv=math.max(base_iv,math.ceil(dur/240))
    local limit=math.min(240,math.ceil(dur/iv))
    local key=X.hash('sheet-v3|'..abs_p..'|'..tostring(info.size or 0)..'|'..tostring(info.mtime or 0)..'|'..tostring(iv)..'|'..tostring(limit))
    local current=X.timeline_sheet
    -- Hovering before the delayed file-loaded hook must not restart its pass.
    if current and not current.canceled and current.media==abs_p and current.key==key then return end
    X.timeline_sheet_stop()
    sheet_serial=sheet_serial+1
    -- Both files belong to this open, so another player cannot replace/delete them.
    local file=path('~~/kairo-cache/sheet-'..key..'-'..tostring(utils.getpid())..'-'..tostring(sheet_serial)..'.bgra')
    local tmp=file..'.tmp'
    local s={media=abs_p,key=key,path=file,tmp=tmp,interval=iv,duration=dur,limit=limit,w=sheet_w,h=sheet_h,stride=sheet_stride,bytes=sheet_bytes,done=false,canceled=false,count=0}
    X.timeline_sheet=s
    local runtime=read(path('~~/kairo-runtime.json'))
    local binary=type(runtime)=='table' and runtime.ffmpeg
    if type(binary)~='string' or not binary:find('%S') then binary='ffmpeg' end
    local vf=string.format('fps=1/%d:start_time=0:eof_action=pass,scale=w=%d:h=%d:force_original_aspect_ratio=decrease,setsar=1,pad=%d:%d:(%d-iw)/2:(%d-ih)/2,format=bgra',iv,sheet_w,sheet_h,sheet_pad_w,sheet_h,sheet_w,sheet_h)
    local args={binary,'-nostdin','-hide_banner','-loglevel','error','-y','-skip_frame','nokey','-threads',prefs.timeline_threads==1 and '1' or '2','-filter_threads','1','-i',abs_p,'-map','0:V:0','-an','-sn','-vf',vf,'-frames:v',tostring(limit),'-pix_fmt','bgra','-threads','1','-f','rawvideo',s.tmp}
    local function refresh()
        dirty=true
        if X.wake then X.wake('background') end
    end
    s.id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=false,capture_stderr=true},function(ok,res)
        if s.canceled or X.timeline_sheet~=s then os.remove(s.tmp);return end
        s.id=nil
        local fi=utils.file_info(s.tmp)
        if ok and res and res.status==0 and fi and fi.size>=sheet_bytes and fi.size%sheet_bytes==0 and fi.size<=limit*sheet_bytes then
            os.remove(file)
            if os.rename(s.tmp,file) then
                s.done=true;s.count=math.floor(fi.size/sheet_bytes);refresh()
                return
            end
        end
        os.remove(s.tmp)
        s.failed=true;refresh()
    end)
end

function X.preview_buffer_changed(v)
    X.buffering=v==true;dirty=true
    if v then
        if perf then perf.buffer_events=(perf.buffer_events or 0)+1 end
        if X.timeline_sheet and X.timeline_sheet.id then
            X.timeline_sheet_stop()
            X.preview_interruptions=(X.preview_interruptions or 0)+1
        end
        if X.media_loaded and not (X.timeline_sheet and X.timeline_sheet.done) then X.preview_wait={} end
        if X.wake then X.wake('background') end
    elseif X.preview_wait and (X.preview_interruptions or 0)<2 then
        local wait=X.preview_wait
        mp.add_timeout(5,function()
            if X.preview_wait==wait and not X.buffering then X.preview_wait=nil;X.timeline_sheet_start() end
        end)
    end
end

function X.timeline_sheet_frame(abs_p,time)
    local s=X.timeline_sheet
    if not s or s.media~=abs_p or s.failed then return nil end
    -- The endpoint belongs to the final real interval, not a new empty bucket.
    local t=clamp(tonumber(time) or 0,0,math.max(0,s.duration-.000001))
    local idx=math.floor(t/s.interval)
    if s.done then
        if idx>=s.count then return nil end
        return s.path,idx*s.bytes,s.w,s.h,s.stride
    end
    local fi=utils.file_info(s.tmp)
    if not fi or fi.size<s.bytes then return nil end
    local avail=math.floor(fi.size/s.bytes)
    if idx>=avail then return nil end
    return s.tmp,idx*s.bytes,s.w,s.h,s.stride
end

function X.thumb(item,x,y,w,h,shape)
    if prefs.thumbnails~='yes' or not item or not item.path or item.path:match('^%a[%w+.-]*://') then return end
    if not shape and not item.preview_shape and item.preview_time==nil and X.media_kind(item.path)=='Music' then shape='music-cover' end
    if shape then local copy={};for k,v in pairs(item) do copy[k]=v end;copy.preview_shape=shape;item=copy end
    local nw,nh=X.thumb_dims(item)
    local p=X.thumb_path(item)
    X.thumbs[#X.thumbs+1]={item=item,path=p,x=x,y=y+shift,w=w,h=h}
    if not item.silent_preview and not X.thumb_cached(p,nw,nh) then txt(x+w/2,y+h/2,X.failed[p] and 'NO PREVIEW' or 'PREVIEW',8,C.mute,5,EN) end
end
