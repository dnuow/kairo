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

local helper=path('~~/kairo-modules/r6.1.4-artwork/assets/integrations.ps1')
local lyrics_helper=path('~~/kairo-modules/r6.2.1-music-refinement/assets/lyrics.ps1')
local config=path('~~/'):gsub('[\\/]+$','')
local function discord_id() return '1578656247350038590' end
local function status(k,s) X.integration_states=X.integration_states or {};if X.integration_states[k]~=s then X.integration_states[k]=s;dirty=true end end

function X.integration_status(k)
    if k~='discord' then return X.ui_text('Disabled') end
    if prefs.discord_enabled~='yes' then return X.ui_text('Disabled') end
    local now=mp.get_time();local cache=X.integration_ready_cache or {};X.integration_ready_cache=cache
    if not cache[k] or now-cache[k].time>2 then cache[k]={time=now,ready=discord_id()~=nil} end
    if not cache[k].ready then return X.ui_text('Application identity unavailable') end
    local state=(X.integration_states or {})[k] or 'Waiting for playback';return X.ui_text(state)
end

local function invoke(action,data,cb)
    if package.config:sub(1,1)~='\\' then
        if action=='Lyrics' and type(data)=='table' then
            return mp.command_native_async({name='subprocess',args={'curl','-fsSLG','https://lrclib.net/api/get','--data-urlencode','artist_name='..tostring(data.artist or ''),'--data-urlencode','track_name='..tostring(data.track or ''),'--data-urlencode','album_name='..tostring(data.album or ''),'--data-urlencode','duration='..tostring(data.duration or 0)},playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,res) cb(ok and res and res.status==0,res and res.stdout or '',res and res.stderr or '') end)
        end
        cb(false,'','Unsupported on Linux');return nil
    end
    local cmd="& "..X.psquote(action=='Lyrics' and lyrics_helper or helper).." -Action "..X.psquote(action).." -Root "..X.psquote(config).." -Data "..X.psquote(utils.format_json(data or {}) or '{}')
    return mp.command_native_async({name='subprocess',args={'powershell.exe','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-Command',cmd},playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,res) cb(ok and res and res.status==0,res and res.stdout or '',res and res.stderr or '') end)
end

function X.integration_media_kind()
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
    return (tostring(template or ''):gsub('{([%a_]+)}',function(k) return values[k]~=nil and values[k] or '{'..k..'}' end):gsub('%s+/%s*$',''):gsub('^%s*/%s+',''):gsub('^%s+',''):gsub('%s+$',''))
end

local function public_url(v)
    if type(v)~='string' or #v>256 or not v:match('^https://[^/%s]+/') or v:find('[%c%s]') then return nil end
    return v
end

local artwork_cache={}
local artwork_pending
local artwork_next=0
local artwork_state='Waiting for artwork'
local function artwork_status(s) if artwork_state~=s then artwork_state=s;dirty=true end end

function X.discord_artwork_status()
    if prefs.discord_enabled~='yes' or (prefs.discord_upload_music~='yes' and prefs.discord_upload_video~='yes') then return X.ui_text('Artwork disabled') end
    return X.ui_text(artwork_state)
end

local function upload_allowed(kind)
    return prefs.discord_enabled=='yes' and prefs['discord_'..kind]=='yes' and prefs['discord_upload_'..kind]=='yes'
end

local function litterbox_url(v)
    return type(v)=='string' and #v<=256 and v:match('^https://litter%.catbox%.moe/[%w_-]+%.jpg$') and v or nil
end

function X.cancel_artwork_upload()
    local job=artwork_pending;artwork_pending=nil
    if job and job.id then pcall(mp.abort_async_command,job.id) end
end

function X.discord_local_artwork(kind,p)
    if not upload_allowed(kind) then return nil end
    if type(p)~='string' or p=='' or p:match('^%a[%w+.-]*://') or p=='-' then artwork_status('No local media');return nil end
    p=absolute(p)
    local info=utils.file_info(p);if not info or info.is_file==false then artwork_status('No local media');return nil end
    local item={path=p,duration=gn('duration',0),silent_preview=true,preview_shape=kind=='music' and 'music-cover' or nil}
    if kind=='video' then item.preview_time=math.max(0,item.duration*clamp(tonumber(prefs.thumbnail_position) or 20,0,100)/100) end
    local thumb=X.thumb_path(item);local w,h=X.thumb_dims(item)
    local current=artwork_cache[thumb];local now=os.time()
    if current and current.url and current.expires>now+60 then artwork_status('Artwork ready');return current.url end
    if current and current.retry and current.retry>now then artwork_status('Artwork upload failed');return nil end
    if artwork_pending then artwork_status('Uploading artwork');return nil end
    if (X.integration_states or {}).discord~='Activity accepted' then artwork_status('Waiting for Discord');return nil end
    if not X.thumb_ok(thumb,w,h) then
        if X.failed[thumb] then artwork_status('No local artwork');return nil end
        artwork_status('Waiting for artwork');if not X.busy then X.make_thumb(item,thumb) end;return nil
    end
    if mp.get_time()<artwork_next then return nil end
    artwork_next=mp.get_time()+15
    local job={kind=kind,thumb=thumb};artwork_pending=job;artwork_status('Uploading artwork')
    job.id=invoke('Artwork',{file=thumb,width=w,height=h},function(ok,out)
        if artwork_pending~=job then return end;artwork_pending=nil
        if not upload_allowed(kind) then return end
        local data=ok and utils.parse_json(out) or nil
        local url=type(data)=='table' and litterbox_url(data.url) or nil
        local expires=type(data)=='table' and tonumber(data.expires) or nil
        if url and expires and expires>os.time()+60 and expires<=os.time()+72*3600 then
            artwork_cache[thumb]={url=url,expires=expires};artwork_status('Artwork ready')
        else artwork_cache[thumb]={retry=os.time()+300};artwork_status('Artwork upload failed') end
        local count=0;for k,v in pairs(artwork_cache) do if (v.expires or v.retry or 0)<=os.time() then artwork_cache[k]=nil else count=count+1 end end
        if count>256 then for k in pairs(artwork_cache) do if k~=thumb then artwork_cache[k]=nil;count=count-1;if count<=256 then break end end end end
        X.discord_signature=nil;dirty=true
    end)
    return nil
end

local discord_cover_cache={}
local discord_cover_pending={}
local discord_curl=package.config:sub(1,1)=='\\' and 'curl.exe' or 'curl'

local function discord_cover_store(key,url)
    discord_cover_pending[key]=nil
    if url then
        discord_cover_cache[key]={url=url,time=os.time()}
        X.discord_signature=nil
        if X.discord_worker then X.discord_tick(mp.get_time()) end
    else
        discord_cover_cache[key]={retry=os.time()+600,time=os.time()}
    end
    local count=0;for _ in pairs(discord_cover_cache) do count=count+1 end
    if count>256 then discord_cover_cache={[key]=discord_cover_cache[key]} end
end

local function discord_itunes_fetch(key,term,entity,fallback_term)
    mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,args={discord_curl,'-fsSLG','-m','8','https://itunes.apple.com/search','--data-urlencode','media=music','--data-urlencode','entity='..entity,'--data-urlencode','limit=1','--data-urlencode','term='..term}},function(ok,res)
        local data=ok and res and res.status==0 and utils.parse_json(res.stdout or '')
        local item=type(data)=='table' and type(data.results)=='table' and data.results[1] or nil
        local raw=type(item)=='table' and (item.artworkUrl100 or item.artworkUrl60) or nil
        if type(raw)=='string' and raw~='' then
            local hi=public_url((raw:gsub('100x100bb','600x600bb'):gsub('60x60bb','600x600bb')))
            if hi then discord_cover_store(key,hi);return end
        end
        if fallback_term and fallback_term~='' then
            discord_itunes_fetch(key,fallback_term,'song',nil)
        else
            discord_cover_store(key,nil)
        end
    end)
end

local function discord_cover_lookup(kind,meta,p)
    if type(p)=='string' and p:match('^https?://') then
        local yt_id=p:match('[?&]v=([%w_%-]+)') or p:match('youtu%.be/([%w_%-]+)') or p:match('youtube%.com/shorts/([%w_%-]+)')
        if yt_id and #yt_id==11 then return 'https://i.ytimg.com/vi/'..yt_id..'/hqdefault.jpg' end
        if p:lower():find('soundcloud.com/',1,true) then
            local key='sc:'..p
            local cached=discord_cover_cache[key]
            if cached then
                if cached.url then return cached.url end
                if (cached.retry or 0)>os.time() then return nil end
            end
            if not discord_cover_pending[key] then
                discord_cover_pending[key]=true
                mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,args={discord_curl,'-fsSLG','-m','8','https://soundcloud.com/oembed','--data-urlencode','format=json','--data-urlencode','url='..p}},function(ok,res)
                    local data=ok and res and res.status==0 and utils.parse_json(res.stdout or '')
                    local thumb=type(data)=='table' and type(data.thumbnail_url)=='string' and data.thumbnail_url or nil
                    if thumb and thumb~='' then thumb=public_url(thumb:gsub('%-large%.','-t500x500.')) end
                    discord_cover_store(key,thumb)
                end)
            end
            return nil
        end
    end
    if kind~='music' then return nil end
    local artist=tostring(meta.artist or ''):gsub('^%s+',''):gsub('%s+$','')
    local album=tostring(meta.album or ''):gsub('^%s+',''):gsub('%s+$','')
    local title=tostring(meta.title or ''):gsub('^%s+',''):gsub('%s+$','')
    if artist=='' and album=='' and title=='' then return nil end
    local key='it:'..artist:lower()..'\n'..(album~='' and album:lower() or title:lower())
    local cached=discord_cover_cache[key]
    if cached then
        if cached.url then return cached.url end
        if (cached.retry or 0)>os.time() then return nil end
    end
    if not discord_cover_pending[key] then
        discord_cover_pending[key]=true
        if artist~='' and album~='' then
            local fb=title~='' and (artist..' '..title) or nil
            discord_itunes_fetch(key,artist..' '..album,'album',fb)
        elseif artist~='' and title~='' then
            discord_itunes_fetch(key,artist..' '..title,'song',nil)
        elseif album~='' then
            discord_itunes_fetch(key,album,'album',title~='' and title or nil)
        else
            discord_itunes_fetch(key,title,'song',nil)
        end
    end
    return nil
end

function X.presence_artwork(kind,meta,p)
    local local_image=X.discord_local_artwork(kind,p);if local_image then return local_image end
    if prefs.discord_artwork=='yes' then
        if kind=='music' then
            local url=public_url(meta.cover_url or meta.artwork_url or meta.albumart_url);if url then return url end
            local mb=meta.musicbrainz_albumid or meta.musicbrainz_releaseid
            if mb and #mb==36 and mb:match('^[%x%-]+$') then return 'https://coverartarchive.org/release/'..mb..'/front-250' end
            local looked=discord_cover_lookup(kind,meta,p);if looked then return looked end
        else
            local url=public_url(meta.thumbnail_url or meta.thumbnail);if url then return url end
            local looked=discord_cover_lookup(kind,meta,p);if looked then return looked end
        end
    end
    local fallback=prefs['discord_'..kind..'_image'];if public_url(fallback) then return fallback end
    if type(fallback)=='string' and #fallback<=128 and fallback:match('^[%w_%-]+$') then return fallback end
end

local lyrics_file=path('~~/kairo-lyrics-cache.json')
local lyrics_cache
function X.lrclib_lookup(meta,dur)
    if prefs.lrclib_enabled~='yes' or X.integration_media_kind()~='music' or not meta.title or meta.title=='' or not meta.artist or meta.artist=='' or dur<=0 then return nil end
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
        local text=type(data)=='table' and (data.syncedLyrics or data.plainLyrics) or nil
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
        pipe_close(w);X.discord_worker=nil;X.discord_retry=mp.get_time()+4
        status('discord','Error: IPC write failed')
    end
end

function X.integration_track_start()
    X.discord_signature=nil
end

function X.integration_track_end()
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
    X.cancel_artwork_upload()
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
    if package.config:sub(1,1)~='\\' then
        X.discord_retry=now+30
        status('discord','Windows IPC only')
        return
    end
    local file=path('~~/kairo-discord-'..os.time()..'-'..math.floor(now*1000000)..'.json');local worker={file=file,status=file..'.status'}
    if not write_mailbox(file,utils.format_json({active=false}) or '{"active":false}') then return end
    X.discord_worker=worker;status('discord','Connecting')
    local player_pid=type(utils.getpid)=='function' and tonumber(utils.getpid()) or gn('pid',0)
    local args={'powershell.exe','-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',helper,'-Action','DiscordWorker','-Root',config,'-Mailbox',file,'-ClientId',id,'-PlayerProcessId',tostring(player_pid or 0)}
    worker.id=mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=false,capture_stderr=true},function(ok,res)
        os.remove(file);os.remove(worker.status);if X.discord_worker==worker then X.discord_worker=nil;X.discord_signature=nil;X.discord_retry=mp.get_time()+8;local err=res and (res.stderr or res.error_string) or '';err=tostring(err):gsub('[\r\n]+',' '):sub(1,220);status('discord',err~='' and ('Worker failed: '..err) or 'Worker stopped') end
    end)
end

function X.discord_tick(now)
    if prefs.discord_enabled~='yes' then if X.discord_worker then X.discord_stop() end;return end
    local kind=X.integration_media_kind();if kind~='music' and kind~='video' or prefs['discord_'..tostring(kind)]~='yes' then if X.discord_worker then X.discord_stop() end;status('discord','Waiting for playback');return end
    if not X.discord_worker then X.discord_start(now) end
    local w=X.discord_worker;if not w then return end
    if w.native then
        local ok_poll,err=pipe_poll_frames(w)
        if not ok_poll then
            pipe_close(w);X.discord_worker=nil;X.discord_signature=nil;X.discord_retry=now+5
            status('discord','Error: '..tostring(err or 'IPC closed'))
            return
        end
        if not w.ready and now-(w.started or now)>6 then
            pipe_close(w);X.discord_worker=nil;X.discord_signature=nil;X.discord_retry=now+5
            status('discord','Error: IPC handshake timeout')
            return
        end
    end
    local meta=X.music_tags();local title=kind=='video' and gp('media-title','') or (meta.title or gp('media-title',''));local artist=kind=='music' and (meta.artist or '') or '';local album=kind=='music' and (meta.album or '') or '';local pos=gn('time-pos',0);local dur=gn('duration',0);local paused=gb('pause',false) or gb('paused-for-cache',false)
    local image=X.presence_artwork(kind,meta,gp('path',''));local fields={title=title,artist=artist,album=album,type=kind,status=paused and 'Paused' or kind=='music' and 'Listening' or 'Watching',duration=clock(dur),codec=gp(kind=='music' and 'audio-codec-name' or 'video-codec','')};local details=X.presence_format(prefs['discord_'..kind..'_details'],fields);local state_tpl=prefs['discord_'..kind..'_state'];if kind=='music' and image and album~='' and state_tpl=='{artist} / {album}' and artist~='' then state_tpl='{artist}' end;local state=X.presence_format(state_tpl,fields);local signature=table.concat({kind,gp('path',''),details,state,image or '',tostring(paused),tostring(gn('speed',1))},'\n')
    local predicted=X.discord_position and X.discord_position+(paused and 0 or (now-(X.discord_time or now))*gn('speed',1)) or -100
    if signature~=X.discord_signature or math.abs(pos-predicted)>3 then
        X.discord_signature=signature;X.discord_position=pos;X.discord_time=now
        local function limit(s) local n=0;local out={};for ch in tostring(s):gmatch('[%z\1-\127\194-\244][\128-\191]*') do if n+#ch>124 then break end;n=n+#ch;out[#out+1]=ch end;return table.concat(out) end
        local act={type=kind=='music' and 2 or 3,details=limit(details~='' and details or title~='' and title or (kind=='music' and 'Music' or 'Video')),state=limit(state),instance=false};if image then local ltext=kind=='music' and (album~='' and album or title) or title;if ltext~='' and (ltext==act.details or act.state:find(ltext,1,true)) then ltext=nil end;act.assets={large_image=image,large_text=ltext and limit(ltext) or nil} end
        if #act.details<2 then act.details=act.details..' ' end;if #act.state<2 then act.state=paused and 'Paused' or kind=='music' and 'Listening' or 'Watching' end
        if paused then act.state=limit('Paused / '..act.state) elseif dur>0 then act.timestamps={start=os.time()-math.floor(pos/math.max(.25,gn('speed',1))),['end']=os.time()+math.ceil(math.max(0,dur-pos)/math.max(.25,gn('speed',1)))} end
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
    if key=='discord_upload_music' or key=='discord_upload_video' or key=='discord_music' or key=='discord_video' then
        if artwork_pending and not upload_allowed(artwork_pending.kind) then X.cancel_artwork_upload() end
        X.discord_signature=nil
    end
    if key=='discord_enabled' then
        X.integration_ready_cache=nil
        if prefs.discord_enabled~='yes' then X.discord_stop() else X.discord_retry=nil;X.discord_signature=nil end
    end
end

function X.integration_shutdown() X.discord_stop() end
mp.add_periodic_timer(1,function() if X.quitting then return end;if prefs.discord_enabled=='yes' or X.discord_worker then X.discord_tick(mp.get_time()) end end)
