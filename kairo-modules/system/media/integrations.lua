local ok_ffi,ffi=pcall(require,'ffi')
local use_ffi=ok_ffi and jit and jit.os=='Windows' and not rawget(_G,'__KAIRO_MOCK')
local kernel32
if use_ffi then
    pcall(ffi.cdef,[[
        void* CreateFileA(const char *lpFileName, uint32_t dwDesiredAccess, uint32_t dwShareMode, void *lpSecurityAttributes, uint32_t dwCreationDisposition, uint32_t dwFlagsAndAttributes, void *hTemplateFile);
        int ReadFile(void *hFile, void *lpBuffer, uint32_t nNumberOfBytesToRead, uint32_t *lpNumberOfBytesRead, void *lpOverlapped);
        int WriteFile(void *hFile, const void *lpBuffer, uint32_t nNumberOfBytesToWrite, uint32_t *lpNumberOfBytesWritten, void *lpOverlapped);
        int PeekNamedPipe(void *hNamedPipe, void *lpBuffer, uint32_t nBufferSize, uint32_t *lpBytesRead, uint32_t *lpTotalBytesAvail, uint32_t *lpBytesLeftThisMessage);
        int CloseHandle(void *hObject);
        uint32_t GetCurrentProcessId(void);
    ]])
    local ok,lib=pcall(ffi.load,'kernel32')
    if ok then kernel32=lib else use_ffi=false end
end

local function discord_id() return '1578656247350038590' end
local function status(k,s) X.integration_states=X.integration_states or {};if X.integration_states[k]~=s then X.integration_states[k]=s;dirty=true end end

function X.integration_status(k)
    if k~='discord' then return X.ui_text('Disabled') end
    if prefs.discord_enabled~='yes' then return X.ui_text('Disabled') end
    local now=mp.get_time();local cache=X.integration_ready_cache or {};X.integration_ready_cache=cache
    if not cache[k] or now-cache[k].time>2 then cache[k]={time=now,ready=discord_id()~=nil} end
    if not cache[k].ready then return X.ui_text('Application identity unavailable') end
    local state=(X.integration_states or {})[k] or 'Waiting for playback'
    local reply=state:match('^Error: Discord rejected request: (.*)$')
    if reply then return X.ui_text('Error: Discord rejected request')..': '..reply end
    return X.ui_text(state)
end

local function invoke(action,data,cb)
    local cbin=package.config:sub(1,1)=='\\' and 'curl.exe' or 'curl'
    if action=='Lyrics' and type(data)=='table' then
        return mp.command_native_async({name='subprocess',args={cbin,'-fsSLG','-m','10','https://lrclib.net/api/get','--data-urlencode','artist_name='..tostring(data.artist or ''),'--data-urlencode','track_name='..tostring(data.track or ''),'--data-urlencode','album_name='..tostring(data.album or ''),'--data-urlencode','duration='..tostring(data.duration or 0)},playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,res) cb(ok and res and res.status==0,res and res.stdout or '',res and res.stderr or '') end)
    end
    cb(false,'','Unsupported action');return nil
end

-- Guest audio runs in a separate player. Only expose host metadata after
-- this listener has decoded audio, and never use the source URL as an artwork key.
local guest_serial=0
function X.integration_guest()
    if not X.jam_music_media then return end
    local r,t,pos,dur=X.jam_music_media()
    if not r then return end
    local state=r.state
    if not t or not t.id or state.status=='waiting' then
        r.integration_id=nil
        return {}
    end
    local playing=state.status=='playing' and not r.offline and r.listener
        and r.listener_ready and r.listen_epoch==state.epoch
    if r.integration_id~=t.id then
        r.integration_id=nil
        if not playing then return {} end
        guest_serial=guest_serial+1
        r.integration_id=t.id
        r.integration_key='jam://track/'..guest_serial
    end
    return {path=r.integration_key,codec=r.audio_info and r.audio_info.codec or '',paused=not playing,pos=pos or 0,duration=dur or 0,
        speed=math.max(.25,(state.audio_speed or 1000)/1000),
        meta={title=t.title or '',artist=t.artist or '',album=t.album or ''}}
end

function X.integration_media_kind()
    local guest=X.integration_guest()
    if guest then return guest.path and 'music' or nil end
    if idle() then return nil end
    local audio,video=false,false
    for _,t in ipairs(mp.get_property_native('track-list') or {}) do
        if t.type=='audio' then audio=true end
        if t.type=='video' and not t.image and not t.albumart then video=true end
    end
    if video then return 'video' end
    if not audio then return nil end
    local p=gp('path',''):lower():gsub('[?#].*$','')
    if p:match('%.mkv$') or p:match('%.mp4$') or p:match('%.webm$') or p:match('%.avi$') or p:match('%.mov$') or p:match('%.m4v$') or p:match('%.ts$') then return 'video' end
    if p:match('^https?://[^/]*youtube%.com/') or p:match('^https?://youtu%.be/') then return 'video' end
    local t=X.music_tags();local genre=(t.genre or ''):lower();local media=(t.media_type or t.mediatype or ''):lower()
    if genre:find('podcast',1,true) or genre:find('audiobook',1,true) or media:find('podcast',1,true) or media:find('audiobook',1,true) then return 'other' end
    return 'music'
end

function X.presence_format(template,meta)
    local values={title=meta.title or '',artist=meta.artist or '',album=meta.album or '',type=meta.type or '',status=meta.status or '',duration=meta.duration or '',codec=meta.codec or ''}
    if template=='{artist} / {album}' or template=='{artist} · {album}' then
        if not tostring(values.artist):find('%S') then template='{album}'
        elseif not tostring(values.album):find('%S') then template='{artist}' end
    end
    return (tostring(template or ''):gsub('{([%a_]+)}',function(k) return values[k]~=nil and values[k] or '{'..k..'}' end):gsub('%s+/%s*$',''):gsub('^%s*/%s+',''):gsub('^%s+',''):gsub('%s+$',''))
end

local function public_url(v)
    if type(v)~='string' then return nil end
    v=v:match('^%s*(.-)%s*$')
    if #v>256 or not v:match('^https://[^/%s]+/') or v:find('[%c%s]') then return nil end
    return v
end

local artwork_cache={}
local artwork_content_cache={}
local artwork_pending
local artwork_next=0
local artwork_serial=0
local artwork_generation=0
local artwork_hours=24
local artwork_state='Waiting for artwork'
local function artwork_status(s) if artwork_state~=s then artwork_state=s;dirty=true end end

local function upload_allowed(kind)
    if prefs.discord_enabled~='yes' or prefs['discord_'..tostring(kind)]~='yes' then return false end
    if kind=='music' then return prefs.discord_music_cover_upload=='Follow RPC' end
    return kind=='video' and prefs.discord_video_thumbnail_upload=='Follow RPC'
end

local function upload_disabled()
    local thumb=X.thumb_job
    local kind=artwork_pending and artwork_pending.kind or thumb and thumb.item and thumb.item.discord_artwork
    return kind and not upload_allowed(kind)
end

local function media_path(p)
    if type(p)~='string' or p=='' or p=='-' then return nil end
    return p:match('^%a[%w+.-]*://') and p or absolute(p)
end

local function current_media(kind,p)
    local guest=X.integration_guest()
    if guest then return kind=='music' and guest.path==p end
    return not idle() and not X.loading_media and X.media_loaded~=false
        and media_path(gp('path',''))==p and X.integration_media_kind()==kind
end

local function discord_ready()
    local w=X.discord_worker
    return w and w.ready and (X.integration_states or {}).discord=='Activity accepted'
end

function X.discord_artwork_status()
    if prefs.discord_enabled~='yes' then return X.ui_text('Disabled') end
    local guest=X.integration_guest()
    if (guest and not guest.path) or (not guest and (idle() or X.loading_media or X.media_loaded==false)) then return X.ui_text('Waiting for playback') end
    if not discord_ready() then return X.ui_text('Waiting for Discord') end
    local reason,http=artwork_state:match('^(.-) %(HTTP (%d%d%d)%)$')
    if http then return X.ui_text(reason)..' (HTTP '..http..')' end
    return X.ui_text(artwork_state)
end

local function litterbox_url(v)
    return type(v)=='string' and #v<=256 and v:match('^https://litter%.catbox%.moe/[%w_-]+%.jpg$') and v or nil
end

local function artwork_stamp(thumb,w,h)
    local info=utils.file_info(thumb)
    if not info or info.size~=w*h*4 then return nil end
    return table.concat({w,h,info.size,tostring(info.mtime or '')},':')
end

local function upload_current(job)
    return artwork_pending==job and not job.canceled and job.generation==artwork_generation
        and upload_allowed(job.kind) and discord_ready() and current_media(job.kind,job.path)
        and (job.shared and X.jam_music_cover()==job.thumb or not job.shared and X.thumb_path(job.item)==job.thumb)
        and artwork_stamp(job.thumb,job.w,job.h)==job.stamp
end

local function cleanup_upload(job) if job and job.jpg then os.remove(job.jpg) end end

function X.cancel_artwork_upload()
    local job=artwork_pending;artwork_pending=nil
    if job then
        job.canceled=true
        if job.id then pcall(mp.abort_async_command,job.id);job.id=nil end
        cleanup_upload(job)
    end
    if X.thumb_job and X.thumb_job.item and X.thumb_job.item.discord_artwork and X.abort_thumbnail then X.abort_thumbnail() end
end

local function prune_artwork(cache,keep)
    local now,count=os.time(),0
    for k,v in pairs(cache) do
        if (v.until_time or v.expires or v.retry or 0)<=now then cache[k]=nil else count=count+1 end
    end
    if count>256 then
        for k in pairs(cache) do
            if k~=keep then cache[k]=nil;count=count-1;if count<=256 then break end end
        end
    end
end

local function finish_upload(job,url,failure,cached)
    cleanup_upload(job)
    if not upload_current(job) then
        if artwork_pending==job then artwork_pending=nil end
        return
    end
    artwork_pending=nil
    local entry
    if url then
        entry=cached or {url=url,expires=os.time()+artwork_hours*3600}
        artwork_status('Using uploaded artwork')
    else
        entry={retry=cached and cached.retry or os.time()+(job.retry_delay or 300),failure=failure}
        artwork_status(failure or 'Artwork upload failed')
    end
    artwork_cache[job.thumb]={url=entry.url,expires=entry.expires,retry=entry.retry,failure=entry.failure,
        stamp=job.stamp,content=job.content}
    prune_artwork(artwork_cache,job.thumb)
    if job.content then
        artwork_content_cache[job.content]=entry
        prune_artwork(artwork_content_cache,job.content)
    end
    X.discord_signature=nil;dirty=true
    if X.discord_worker and X.discord_tick then X.discord_tick(mp.get_time()) end
end

local function upload_command(job,args,done)
    local token={};job.command=token;job.id=nil
    local id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,res)
        if job.command~=token then return end
        job.command=nil;job.id=nil
        if not upload_current(job) then
            cleanup_upload(job)
            if artwork_pending==job then artwork_pending=nil end
            return
        end
        done(ok,res)
    end)
    -- Also works with synchronous test callbacks: never replace a child curl ID
    -- with the completed encoder's ID.
    if job.command==token then job.id=id end
end

-- Never pass an arbitrary response URL to curl or Discord. The API supplies
-- a landing page and that page supplies a short-lived JPEG link.
local function backup_art(job,file,prior)
    local curl=package.config:sub(1,1)=='\\' and 'curl.exe' or 'curl'
    local sink=package.config:sub(1,1)=='\\' and 'NUL' or '/dev/null'
    local function failed() finish_upload(job,nil,'Backup artwork unavailable') end
    local function resolve(id,until_time)
        local page='https://tmpfiles.org/'..id..'/cover.jpg'
        upload_command(job,{curl,'--disable','-fsS','-m','8','--max-filesize','32768',page},function(ok,res)
            local stamp,key=(ok and res and res.status==0 and res.stdout or ''):match(
                'href="https://tmpfiles%.org/dl/(%d+)%.(%x+)/'..id:gsub('%-','%%-')..'/cover%.jpg"')
            if not key or #key>96 or #stamp>11 or tonumber(stamp)<=os.time()+60 then failed();return end
            local url='https://tmpfiles.org/dl/'..stamp..'.'..key..'/'..id..'/cover.jpg'
            local image=utils.file_info(job.jpg)
            if not image then failed();return end
            upload_command(job,{curl,'--disable','-fsS','-m','8','--max-filesize','524288','-o',sink,
                '-w','%{http_code} %{content_type} %{size_download}',url},function(success,response)
                local size=success and response and response.status==0 and response.stdout:match('^200 image/jpeg (%d+)%s*$')
                if not size or tonumber(size)~=image.size then failed();return end
                finish_upload(job,url,nil,{url=url,backup=id,until_time=until_time,expires=math.min(until_time,tonumber(stamp))})
            end)
        end)
    end
    artwork_status('Checking backup artwork')
    if prior then resolve(prior.backup,prior.until_time);return end
    upload_command(job,{curl,'--disable','-fsS','-m','15','--max-filesize','8192','-F','expire=86400',
        '-F','file=@'..file..';filename=cover.jpg;type=image/jpeg','https://tmpfiles.org/api/v1/upload'},function(ok,res)
        local result=ok and res and res.status==0 and utils.parse_json(res.stdout or '')
        local url=type(result)=='table' and result.status=='success' and type(result.data)=='table' and result.data.url
        local id=type(url)=='string' and url:match('^https://tmpfiles%.org/([%w_-]+)/cover%.jpg$')
        if not id or #id>64 then failed();return end
        resolve(id,os.time()+86340)
    end)
end

local function begin_artwork_upload(job)
    if not upload_current(job) then X.cancel_artwork_upload();return end
    if mp.get_time()<artwork_next then
        job.prepared=true;artwork_status('Waiting for artwork');return
    end
    job.prepared=nil;job.uploading=true;artwork_next=mp.get_time()+15
    local curl=package.config:sub(1,1)=='\\' and 'curl.exe' or 'curl'
    artwork_status('Uploading artwork')
    -- curl treats commas and semicolons as multipart syntax, even in a local path.
    local file=job.jpg
    if file:find('[,;"]') then file='"'..file:gsub('([\\"])','\\%1')..'"' end
    upload_command(job,{curl,'--disable','-fsS','--connect-timeout','7','-m','15','--retry','1',
        '--retry-delay','2','--retry-connrefused','--retry-max-time','20','-w','\n%{http_code}',
        '-F','reqtype=fileupload','-F','time='..artwork_hours..'h','-F','fileToUpload=@'..file,
        'https://litterbox.catbox.moe/resources/internals/api.php'},function(ok,result)
        local code=result and result.status
        local body=tostring(result and result.stdout or '')
        local http=body:match('\n(%d%d%d)%s*$')
        if http then body=body:gsub('\n%d%d%d%s*$','') end
        local url=ok and code==0 and (not http or http=='200') and litterbox_url(body:match('^%s*(.-)%s*$')) or nil
        local reason='Artwork upload failed'
        if code==28 then reason='Artwork upload timed out'
        elseif code==6 or code==7 then reason='Artwork service unreachable'
        elseif code==35 or code==60 then reason='Artwork secure connection failed'
        elseif code==26 then reason='Cannot read the cover image'
        elseif http=='429' then reason='Artwork service rate limited'
        elseif http and http:match('^5') then reason='Artwork service unavailable'
        elseif code==22 then reason='Artwork service rejected the upload'
        elseif code==0 and not url then reason='Invalid artwork service response' end
        if not url then
            if http and http:match('^[45]') then
                reason=reason..' (HTTP '..http..')'
                if X.activity_log then X.activity_log('Discord',reason) end
            end
            -- A transient 412 can report a missing multipart file. Reuse the
            -- prepared JPEG once, honoring the normal upload spacing.
            if http=='412' and not job.retried and utils.file_info(job.jpg) then
                job.retried=true;job.uploading=nil;job.prepared=true
                artwork_next=math.max(artwork_next,mp.get_time()+2)
                artwork_status('Waiting for artwork')
                return
            end
            if http=='412' then job.retry_delay=120 end
            if prefs.discord_tmpfiles=='yes' and code~=26 and utils.file_info(job.jpg) then
                backup_art(job,file);return
            end
            finish_upload(job,nil,reason);return
        end
        -- The upload API and image server can fail independently. Validate the
        -- small JPEG once before caching its URL for the whole album.
        local image=utils.file_info(job.jpg)
        if not image then finish_upload(job,nil,'Cannot read the cover image');return end
        local sink=package.config:sub(1,1)=='\\' and 'NUL' or '/dev/null'
        upload_command(job,{curl,'--disable','-fsS','-m','8','--max-filesize','524288','-o',sink,
            '-w','%{http_code} %{content_type} %{size_download}',url},function(success,response)
            local size=response and tostring(response.stdout or ''):match('^200 image/jpeg (%d+)%s*$')
            local valid=success and response.status==0 and size and tonumber(size)==image.size
            if not valid and prefs.discord_tmpfiles=='yes' then backup_art(job,file);return end
            finish_upload(job,valid and url or nil,'Artwork link unavailable')
        end)
    end)
end

local function start_upload(job,w,h)
    local runtime=read(path('~~/kairo-runtime.json')) or {}
    local ff=type(runtime)=='table' and type(runtime.ffmpeg)=='string' and runtime.ffmpeg:find('%S') and runtime.ffmpeg
        or (package.config:sub(1,1)=='\\' and 'ffmpeg.exe' or 'ffmpeg')
    artwork_status('Preparing artwork')
    -- Hash the exact cached pixels in the existing encoder, with no Lua image
    -- copy or extra process. Track paths and album labels do not define identity.
    upload_command(job,{ff,'-nostdin','-v','error','-y','-f','rawvideo','-pix_fmt','bgra','-s',w..'x'..h,
        '-i',job.thumb,'-map','0:v:0','-c:v','copy','-frames:v','1','-f','hash','-hash','sha256','pipe:1',
        '-map','0:v:0','-frames:v','1','-threads','1','-q:v','4',job.jpg},function(ok,res)
        local info=utils.file_info(job.jpg)
        local digest=res and type(res.stdout)=='string' and res.stdout:match('^%s*SHA256=(%x+)%s*$')
        if not (ok and res and res.status==0 and info and (tonumber(info.size) or 0)>0 and digest and #digest==64) then
            finish_upload(job,nil,'Artwork encoding failed');return
        end
        job.content=job.kind..':'..w..'x'..h..':bgra:'..digest:lower()
        local cached=artwork_content_cache[job.content]
        if cached and cached.url and cached.expires>os.time()+60 then finish_upload(job,cached.url,nil,cached);return end
        if cached and cached.retry and cached.retry>os.time() then finish_upload(job,nil,cached.failure,cached);return end
        if cached and cached.backup and cached.until_time>os.time()+60 and prefs.discord_tmpfiles=='yes' then
            backup_art(job,nil,cached);return
        end
        begin_artwork_upload(job)
    end)
end

function X.discord_local_artwork(kind,p)
    if not upload_allowed(kind) then return nil end
    p=media_path(p)
    local shared=kind=='music' and p and p:match('^jam://')
    local server=kind=='music' and X.media_server_is_uri and X.media_server_is_uri(p)
    if not p or not shared and not server and p:match('^%a[%w+.-]*://') then return nil,'No local media' end
    if not current_media(kind,p) then return nil,'Waiting for playback' end
    local item,thumb,w,h
    if server then
        item=X.media_server_playback_art(p)
        if not item then return nil,'No server cover available' end
        item.discord_artwork=kind
        thumb=X.thumb_path(item);w,h=X.thumb_dims(item)
    elseif shared then
        if X.jam_music_cover then thumb,w=X.jam_music_cover() end
        if not thumb then return nil,'No local media' end
        h=w
    else
        local info=utils.file_info(p)
        if not info or info.is_file==false then return nil,'No local media' end
        item={path=p,duration=gn('duration',0),silent_preview=true,preview_shape=kind=='music' and 'music-cover' or nil,discord_artwork=kind}
        if kind=='video' then item.preview_time=math.max(0,item.duration*clamp(tonumber(prefs.thumbnail_position) or 20,0,100)/100) end
        thumb=X.thumb_path(item)
        w,h=X.thumb_dims(item)
    end
    local stamp=artwork_stamp(thumb,w,h)
    if artwork_pending and (artwork_pending.thumb~=thumb or artwork_pending.path~=p or artwork_pending.kind~=kind or artwork_pending.stamp~=stamp) then X.cancel_artwork_upload() end
    local current=artwork_cache[thumb];local now=os.time()
    if current and stamp and current.stamp~=stamp then artwork_cache[thumb]=nil;current=nil end
    if current and current.url and current.expires>now+60 then return current.url,'Using uploaded artwork' end
    if current and current.retry and current.retry>now then return nil,current.failure or 'Artwork upload failed' end
    if artwork_pending then
        if artwork_pending.prepared then begin_artwork_upload(artwork_pending) end
        return nil,artwork_state
    end
    if not discord_ready() then return nil,'Waiting for Discord' end
    if not X.thumb_ok(thumb,w,h) then
        if shared then return nil,'No local artwork' end
        if X.failed[thumb] then
            if not server then return nil,'No local artwork' end
            if not X.cover_ready_to_retry(thumb) then
                if type((X.cover_retry or {})[thumb])=='number' then return nil,'Waiting to retry server cover' end
                return nil,'Could not load server cover'
            end
        end
        if not X.busy then X.make_thumb(item,thumb) end
        return nil,'Waiting for artwork'
    end
    if not stamp then return nil,'No local artwork' end
    artwork_serial=artwork_serial+1
    local pid=utils.getpid and utils.getpid() or 0
    local job={kind=kind,path=p,item=item,shared=shared,thumb=thumb,w=w,h=h,stamp=stamp,generation=artwork_generation,
        jpg=path('~~/kairo-cache/discord-art-'..pid..'-'..os.time()..'-'..artwork_serial..'.jpg')}
    artwork_pending=job
    start_upload(job,w,h)
    return nil,artwork_state
end

local discord_cover_cache={}
local discord_cover_pending
local discord_curl=package.config:sub(1,1)=='\\' and 'curl.exe' or 'curl'

local function cancel_public_artwork()
    local job=discord_cover_pending;discord_cover_pending=nil
    if job then job.canceled=true;if job.id then pcall(mp.abort_async_command,job.id);job.id=nil end end
end

local function public_current(job)
    return discord_cover_pending==job and not job.canceled and job.generation==artwork_generation
        and prefs.discord_enabled=='yes' and prefs.discord_artwork=='yes' and prefs['discord_'..job.kind]=='yes'
        and discord_ready() and current_media(job.kind,job.path)
end

local function discord_cover_store(job,url)
    if not public_current(job) then
        if discord_cover_pending==job then discord_cover_pending=nil end
        return
    end
    discord_cover_pending=nil
    if url then discord_cover_cache[job.key]={url=url,time=os.time()}
    else discord_cover_cache[job.key]={retry=os.time()+600,time=os.time(),failure=job.failed and 'Public artwork lookup failed' or 'Public artwork not found'} end
    local count=0;for _ in pairs(discord_cover_cache) do count=count+1 end
    if count>256 then discord_cover_cache={[job.key]=discord_cover_cache[job.key]} end
    X.discord_signature=nil;dirty=true
    if X.discord_worker and X.discord_tick then X.discord_tick(mp.get_time()) end
end

local function public_command(job,args,done)
    local token={};job.command=token;job.id=nil
    local id=mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,args=args},function(ok,res)
        if job.command~=token then return end
        job.command=nil;job.id=nil
        if not public_current(job) then
            if discord_cover_pending==job then discord_cover_pending=nil end
            return
        end
        local body=ok and res and res.status==0 and tostring(res.stdout or '') or nil
        local data=body and #body<=262144 and utils.parse_json(body) or nil
        if type(data)~='table' then job.failed=true end
        done(type(data)=='table' and data or nil)
    end)
    if job.command==token then job.id=id end
end

local function music_key(value)
    local s=tostring(value or '')
    s=X.search_text_key and X.search_text_key(s) or s:lower()
    return s:gsub('[%s%p]','')
end

local function matching_release(item,meta,entity)
    if type(item)~='table' then return false end
    if meta.artist~='' and music_key(item.artistName)~=music_key(meta.artist) then return false end
    if meta.album~='' and music_key(item.collectionName)~=music_key(meta.album) then return false end
    if entity=='song' and meta.title~='' and music_key(item.trackName)~=music_key(meta.title) then return false end
    return true
end

local function discord_itunes_fetch(job,term,entity,fallback_term)
    public_command(job,{discord_curl,'-fsSLG','-m','8','https://itunes.apple.com/search','--data-urlencode','media=music',
        '--data-urlencode','entity='..entity,'--data-urlencode','limit=5','--data-urlencode','term='..term},function(data)
        local results=data and type(data.results)=='table' and data.results or {}
        for index=1,math.min(5,#results) do
            local item=results[index]
            if matching_release(item,job.meta,entity) then
                for _,field in ipairs({'artworkUrl100','artworkUrl60'}) do
                    local raw=item[field]
                    local hi=type(raw)=='string' and public_url((raw:gsub('100x100bb','600x600bb'):gsub('60x60bb','600x600bb'))) or nil
                    if hi then discord_cover_store(job,hi);return end
                end
            end
        end
        if fallback_term and fallback_term~='' then discord_itunes_fetch(job,fallback_term,'song',nil)
        else discord_cover_store(job,nil) end
    end)
end

local function discord_cover_lookup(kind,meta,p)
    local web=type(p)=='string' and p:gsub('^ytdl://','') or ''
    local host,rest=web:match('^https?://([^/]+)(/.*)$');host=host and host:lower()
    if host=='youtube.com' or host=='www.youtube.com' or host=='m.youtube.com' or host=='music.youtube.com' or host=='youtu.be' then
        local yt_id=host=='youtu.be' and rest:match('^/([%w_%-]+)') or rest:match('[?&]v=([%w_%-]+)') or rest:match('^/shorts/([%w_%-]+)')
        if yt_id and #yt_id==11 then cancel_public_artwork();return 'https://i.ytimg.com/vi/'..yt_id..'/hqdefault.jpg','Using public artwork' end
    end
    local soundcloud=host and (host=='soundcloud.com' or host:match('%.soundcloud%.com$'))
    if kind~='music' and not soundcloud then return nil end
    local clean={}
    for _,k in ipairs({'artist','album','title'}) do clean[k]=tostring(meta[k] or ''):match('^%s*(.-)%s*$') end
    if not soundcloud and clean.artist=='' and clean.album=='' and clean.title=='' then return nil,'Public artwork not found' end
    local key=soundcloud and 'sc:'..web or 'it:'..clean.artist:lower()..'\n'..(clean.album~='' and clean.album:lower() or clean.title:lower())
    if discord_cover_pending and discord_cover_pending.key~=key then cancel_public_artwork() end
    local cached=discord_cover_cache[key]
    if cached then
        if cached.url then return cached.url,'Using public artwork' end
        if (cached.retry or 0)>os.time() then return nil,cached.failure end
    end
    local normalized=media_path(p)
    if prefs.discord_enabled~='yes' or prefs['discord_'..kind]~='yes' or not normalized or not discord_ready() or not current_media(kind,normalized) then return nil,'Waiting for Discord' end
    if not discord_cover_pending then
        local job={key=key,kind=kind,path=normalized,meta=clean,generation=artwork_generation}
        discord_cover_pending=job
        if soundcloud then
            public_command(job,{discord_curl,'-fsSLG','-m','8','https://soundcloud.com/oembed','--data-urlencode','format=json','--data-urlencode','url='..web},function(data)
                local thumb=data and type(data.thumbnail_url)=='string' and public_url(data.thumbnail_url:gsub('%-large%.','-t500x500.')) or nil
                discord_cover_store(job,thumb)
            end)
        elseif clean.artist~='' and clean.album~='' then
            discord_itunes_fetch(job,clean.artist..' '..clean.album,'album',clean.title~='' and clean.artist..' '..clean.title or nil)
        elseif clean.artist~='' and clean.title~='' then discord_itunes_fetch(job,clean.artist..' '..clean.title,'song',nil)
        elseif clean.album~='' then discord_itunes_fetch(job,clean.album,'album',clean.title~='' and clean.title or nil)
        else discord_itunes_fetch(job,clean.title,'song',nil) end
    end
    return nil,'Looking for public artwork'
end

function X.presence_artwork(kind,meta,p)
    if upload_disabled() then X.cancel_artwork_upload() end
    local local_image,local_state=X.discord_local_artwork(kind,p)
    if local_image then cancel_public_artwork();artwork_status('Using uploaded artwork');return local_image end
    if local_state=='Checking backup artwork' or local_state=='Waiting for artwork' or local_state=='Preparing artwork' or local_state=='Uploading artwork'
        or local_state=='Waiting for Discord' or local_state=='Waiting for playback' then
        cancel_public_artwork();artwork_status(local_state);return nil
    end
    local image,public_state
    if prefs.discord_artwork=='yes' then
        local fields=kind=='music' and {'cover_url','artwork_url','albumart_url'} or {'thumbnail_url','thumbnail'}
        for _,field in ipairs(fields) do image=public_url(meta[field]);if image then break end end
        if not image and kind=='music' and X.online_presence_artwork and not p:match('^jam://') then
            image=X.online_presence_artwork(p)
        end
        if not image and kind=='music' then
            for _,field in ipairs({'musicbrainz_albumid','musicbrainz_releaseid'}) do
                local mb=meta[field]
                if type(mb)=='string' and mb:match('^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$') then image='https://coverartarchive.org/release/'..mb..'/front-250';break end
            end
        end
        if image then cancel_public_artwork();public_state='Using public artwork'
        else image,public_state=discord_cover_lookup(kind,meta,p) end
    else cancel_public_artwork() end
    if local_state=='No local media' then local_state=nil end
    if image then artwork_status(public_state or 'Using public artwork');return image end
    local fallback=prefs['discord_'..kind..'_image']
    local fallback_url=public_url(fallback)
    if fallback_url then artwork_status(local_state or public_state or 'Using fallback artwork');return fallback_url end
    if type(fallback)=='string' and #fallback<=128 and fallback:match('^[%w_%-]+$') then artwork_status(local_state or public_state or 'Using fallback artwork');return fallback end
    artwork_status(local_state or public_state or 'Artwork disabled')
end

local lyrics_file=path('~~/kairo-lyrics-cache.json')
local lyrics_cache
function X.lrclib_lookup(meta,dur,shared)
    if prefs.lrclib_enabled~='yes' or (not shared and X.integration_media_kind()~='music')
        or not meta.title or meta.title=='' or not meta.artist or meta.artist=='' or dur<=0 then return nil end
    local key=table.concat({meta.artist,meta.title,meta.album or '',tostring(math.floor(dur+.5))},'\n')
    if not lyrics_cache then lyrics_cache=read(lyrics_file) end
    local entry=lyrics_cache[key];local now=os.time()
    if type(entry)=='table' then
        if type(entry.text)=='string' and #entry.text>0 then return entry.text end
        if tonumber(entry.retry or 0)>now then return nil end
    end
    if X.lrclib_pending then return nil end
    X.lrclib_pending=key
    invoke('Lyrics',{artist=meta.artist,track=meta.title,album=meta.album or '',duration=math.floor(dur+.5)},function(ok,out)
        X.lrclib_pending=nil
        local data=ok and utils.parse_json(out) or nil
        local synced=type(data)=='table' and type(data.syncedLyrics)=='string' and data.syncedLyrics~='' and data.syncedLyrics or nil
        local text=synced or (type(data)=='table' and data.plainLyrics or nil)
        if type(text)=='string' and #text>0 and #text<=262144 then lyrics_cache[key]={text=text,time=os.time()}
        else lyrics_cache[key]={retry=os.time()+(ok and 86400 or 300),time=os.time()} end
        local keys={};for k,v in pairs(lyrics_cache) do keys[#keys+1]={k=k,t=type(v)=='table' and tonumber(v.time) or 0} end
        table.sort(keys,function(a,b) return (a.t or 0)>(b.t or 0) end);for i=151,#keys do lyrics_cache[keys[i].k]=nil end
        write(lyrics_file,lyrics_cache);dirty=true;if X.wake then X.wake('background') end
    end)
    return nil
end

local ipc_seq=0
local function pipe_valid(h)
    return h~=nil and tonumber(ffi.cast('intptr_t',h))~=-1 and tonumber(ffi.cast('intptr_t',h))~=0
end

local function pipe_close(w)
    if w and w.pipe and pipe_valid(w.pipe) then
        kernel32.CloseHandle(w.pipe)
        w.pipe=nil
    end
end

local function pipe_send_json(h,op,json)
    if not pipe_valid(h) or type(json)~='string' then return false end
    local len=#json
    local buf=ffi.new('uint8_t[?]',8+len)
    local header=ffi.cast('int32_t*',buf)
    header[0]=op;header[1]=len
    ffi.copy(buf+8,json,len)
    local written=ffi.new('uint32_t[1]',0)
    local ok=kernel32.WriteFile(h,buf,8+len,written,nil)
    return ok~=0 and written[0]==8+len
end

local function pipe_poll_frames(w)
    if not w or not pipe_valid(w.pipe) then return false end
    local avail=ffi.new('uint32_t[1]',0)
    for _=1,8 do
        if kernel32.PeekNamedPipe(w.pipe,nil,0,nil,avail,nil)==0 then
            return false,'IPC closed'
        end
        if avail[0]<8 then return true end
        local peek_hdr=ffi.new('int32_t[2]')
        local got=ffi.new('uint32_t[1]',0)
        if kernel32.PeekNamedPipe(w.pipe,peek_hdr,8,got,avail,nil)==0 or got[0]<8 then return true end
        local op,len=peek_hdr[0],peek_hdr[1]
        if len<0 or len>1048576 then return false,'IPC frame length' end
        if avail[0]<8+len then return true end
        local raw=ffi.new('uint8_t[?]',8+len)
        if kernel32.ReadFile(w.pipe,raw,8+len,got,nil)==0 or got[0]<8+len then return false,'IPC closed' end
        local body_str=len>0 and ffi.string(raw+8,len) or '{}'
        local body=utils.parse_json(body_str)
        if op==2 then return false,'IPC closed' end
        if op==3 then
            pipe_send_json(w.pipe,4,body_str)
        elseif type(body)=='table' then
            if body.evt=='ERROR' then
                local msg=type(body.data)=='table' and tostring(body.data.message or '') or 'Rejected'
                return false,'Discord rejected request: '..msg
            elseif not w.ready and body.evt=='READY' then
                w.ready=true;w.last_sent=nil
                status('discord','Connected - waiting for activity')
            elseif w.pending_nonce and body.nonce==w.pending_nonce then
                w.pending_nonce=nil
                status('discord',w.pending_active and 'Activity accepted' or 'Connected - idle')
            end
        end
    end
    return true
end

local function pipe_set_activity(w,act)
    if not w or not w.ready or not pipe_valid(w.pipe) then return end
    ipc_seq=ipc_seq+1
    local nonce='kairo-'..tostring(os.time())..'-'..tostring(ipc_seq)
    local pid=w.pid or 0
    local json
    if act then
        json=utils.format_json({cmd='SET_ACTIVITY',args={pid=pid,activity=act},nonce=nonce})
    else
        json=string.format('{"cmd":"SET_ACTIVITY","args":{"pid":%d,"activity":null},"nonce":"%s"}',pid,nonce)
    end
    if json and pipe_send_json(w.pipe,1,json) then
        w.pending_nonce=nonce
        w.pending_active=act~=nil
        w.sent_any=true
    else
        X.cancel_artwork_upload();cancel_public_artwork();pipe_close(w);X.discord_worker=nil;X.discord_retry=mp.get_time()+4
        status('discord','Error: IPC write failed')
    end
end

function X.integration_track_start()
    artwork_generation=artwork_generation+1;X.cancel_artwork_upload();cancel_public_artwork();artwork_status('Waiting for artwork')
    X.discord_signature=nil
end

function X.integration_track_end()
    artwork_generation=artwork_generation+1;X.cancel_artwork_upload();cancel_public_artwork();artwork_status('Waiting for artwork')
    X.discord_signature=nil
    if X.discord_worker then X.discord_publish(nil) end
end

local function write_mailbox(p,s) local f=io.open(p,'wb');if not f then return false end;f:write(s);f:close();return true end

function X.discord_publish(activity)
    local w=X.discord_worker;if not w then return end
    if w.native then
        w.desired=activity
        w.has_desired=true
        if w.ready then
            local key=activity and (utils.format_json(activity) or '') or 'NULL'
            if key~=w.last_sent then
                w.last_sent=key
                pipe_set_activity(w,activity)
            end
        end
        return
    end
    local data={active=activity~=nil};if activity then data.activity=activity end
    local payload=utils.format_json(data);if payload then write_mailbox(w.file,payload) end
end

function X.discord_stop()
    artwork_generation=artwork_generation+1;X.cancel_artwork_upload();cancel_public_artwork()
    local w=X.discord_worker;X.discord_worker=nil;X.discord_signature=nil
    if w then
        if w.native then
            if w.ready and w.sent_any and pipe_valid(w.pipe) then
                pcall(pipe_set_activity,w,nil)
            end
            pipe_close(w)
        else
            os.remove(w.file);os.remove(w.status)
        end
    end
end

function X.discord_start(now)
    if X.discord_worker or now<(X.discord_retry or 0) then return end
    local id=discord_id();if not id then status('discord','Application identity unavailable');return end
    if use_ffi and kernel32 then
        local handle=nil
        for i=0,9 do
            local candidate=kernel32.CreateFileA('\\\\.\\pipe\\discord-ipc-'..tostring(i),0xC0000000,0,nil,3,0,nil)
            if pipe_valid(candidate) then handle=candidate;break end
        end
        if not handle then
            X.discord_retry=now+6
            status('discord','Error: Discord desktop IPC pipe not found (0-9)')
            return
        end
        local pid=type(utils.getpid)=='function' and tonumber(utils.getpid()) or tonumber(kernel32.GetCurrentProcessId()) or 0
        local w={native=true,pipe=handle,pid=pid,ready=false,started=now}
        local hello=string.format('{"v":1,"client_id":"%s"}',id)
        if not pipe_send_json(handle,0,hello) then
            pipe_close(w);X.discord_retry=now+6
            status('discord','Error: Discord handshake failed')
            return
        end
        X.discord_worker=w;status('discord','Connecting')
        mp.add_timeout(.25,function() if X.discord_worker==w then X.discord_tick(mp.get_time()) end end)
        return
    end
    X.discord_retry=now+30
    status('discord','Native Windows IPC required')
end

function X.discord_tick(now)
    if prefs.discord_enabled~='yes' then if X.discord_worker or artwork_pending or discord_cover_pending then X.discord_stop() end;return end
    local kind=X.integration_media_kind();if kind~='music' and kind~='video' or prefs['discord_'..tostring(kind)]~='yes' then if X.discord_worker or artwork_pending or discord_cover_pending then X.discord_stop() end;status('discord','Waiting for playback');return end
    if not X.discord_worker then X.discord_start(now) end
    local w=X.discord_worker;if not w then return end
    if w.native then
        local ok_poll,err=pipe_poll_frames(w)
        if not ok_poll then
            X.cancel_artwork_upload();cancel_public_artwork();pipe_close(w);X.discord_worker=nil;X.discord_signature=nil;X.discord_retry=now+5
            status('discord','Error: '..tostring(err or 'IPC closed'))
            return
        end
        if not w.ready and now-(w.started or now)>6 then
            X.cancel_artwork_upload();cancel_public_artwork();pipe_close(w);X.discord_worker=nil;X.discord_signature=nil;X.discord_retry=now+5
            status('discord','Error: IPC handshake timeout')
            return
        end
    end
    local guest=X.integration_guest()
    local path=guest and guest.path or gp('path','')
    local speed=guest and guest.speed or gn('speed',1)
    local meta=guest and guest.meta or X.music_tags()
    local title=kind=='video' and gp('media-title','') or (meta.title or gp('media-title',''))
    local artist=kind=='music' and (meta.artist or '') or ''
    local album=kind=='music' and (meta.album or '') or ''
    local pos=guest and guest.pos or gn('time-pos',0)
    local dur=guest and guest.duration or gn('duration',0)
    local paused=guest and guest.paused or (not guest and (gb('pause',false) or gb('paused-for-cache',false)))
    local image=X.presence_artwork(kind,meta,path)
    local fields={title=title,artist=artist,album=album,type=kind,
        status=paused and 'Paused' or kind=='music' and 'Listening' or 'Watching',duration=clock(dur),
        codec=guest and guest.codec or gp(kind=='music' and 'audio-codec-name' or 'video-codec','')}
    local details=X.presence_format(prefs['discord_'..kind..'_details'],fields)
    local state=X.presence_format(prefs['discord_'..kind..'_state'],fields)
    local signature=table.concat({kind,path,details,state,image or '',tostring(paused),tostring(speed)},'\n')
    local predicted=X.discord_position and X.discord_position+(paused and 0 or (now-(X.discord_time or now))*speed) or -100
    if signature~=X.discord_signature or math.abs(pos-predicted)>3 then
        X.discord_signature=signature;X.discord_position=pos;X.discord_time=now
        local function limit(s) local n=0;local out={};for ch in tostring(s):gmatch('[%z\1-\127\194-\244][\128-\191]*') do if n+#ch>124 then break end;n=n+#ch;out[#out+1]=ch end;return table.concat(out) end
        local act={type=kind=='music' and 2 or 3,details=limit(details~='' and details or title~='' and title or (kind=='music' and 'Music' or 'Video')),state=limit(state),instance=false};if image then local ltext=kind=='music' and (album~='' and album or title) or title;if ltext~='' and (ltext==act.details or act.state:find(ltext,1,true)) then ltext=nil end;ltext=ltext and limit(ltext) or nil;if ltext and #ltext<2 then ltext=nil end;act.assets={large_image=image,large_text=ltext} end
        if #act.details<2 then act.details=act.details..' ' end;if #act.state<2 then act.state=paused and 'Paused' or kind=='music' and 'Listening' or 'Watching' end
        if paused then act.state=limit('Paused / '..act.state) elseif dur>0 then act.timestamps={start=os.time()-math.floor(pos/math.max(.25,speed)),['end']=os.time()+math.ceil(math.max(0,dur-pos)/math.max(.25,speed))} end
        X.discord_activity=act
    end
    X.discord_publish(X.discord_activity)
    if w.native then
        pipe_poll_frames(w)
    else
        local f=io.open(w.status,'rb');if f then local s=f:read('*a');f:close();if s and s~='' then status('discord',s:gsub('[\r\n]+',' '):sub(1,240)) end end
    end
end

function X.integration_changed(key)
    if key=='discord_tmpfiles' then
        X.cancel_artwork_upload()
        artwork_cache={};artwork_content_cache={};X.discord_signature=nil
    end
    if key=='discord_music_cover_upload' or key=='discord_video_thumbnail_upload' or key=='discord_music' or key=='discord_video' or key=='discord_artwork' then
        if upload_disabled() then X.cancel_artwork_upload() end
        if discord_cover_pending and (prefs.discord_artwork~='yes' or prefs['discord_'..discord_cover_pending.kind]~='yes') then cancel_public_artwork() end
        X.discord_signature=nil
    end
    if key=='discord_enabled' then
        X.integration_ready_cache=nil
        if prefs.discord_enabled~='yes' then X.discord_stop() else X.discord_retry=nil;X.discord_signature=nil end
    end
end

function X.integration_shutdown() X.discord_stop() end
mp.add_periodic_timer(1,function() if X.quitting then return end;if prefs.discord_enabled=='yes' or X.discord_worker then X.discord_tick(mp.get_time()) end end)
