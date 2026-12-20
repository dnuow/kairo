-- Windows exposes CD-DA table-of-contents entries as 44-byte RIFF files.
if package.config:sub(1,1)~='\\' or not mp.add_hook then return end
local ok,ffi=pcall(require,'ffi')
if not ok then return end
pcall(ffi.cdef,'void __stdcall Sleep(unsigned long);')
pcall(ffi.cdef,'unsigned int __stdcall GetDriveTypeA(const char *root);')
local function optical(root) return ffi.C.GetDriveTypeA(root)==5 end
local discs={}
local function u32(s,i)
    local a,b,c,d=s:byte(i,i+3)
    return a+256*(b+256*(c+256*d))
end
local function credits(t)
    local names={}
    for _,v in ipairs(t['artist-credit'] or {}) do
        if type(v)=='table' then names[#names+1]=(v.name or '')..(v.joinphrase or '') end
    end
    if #names>0 then return table.concat(names) end
end
-- Share a single still across all tracks, including when the disc is reopened offline.
local function use_cover(disc)
    local info=utils.file_info(disc.image)
    if not info or info.size<4 or info.size>4194304 then return false end
    local item={path=disc.image,still_image=true,silent_preview=true,preview_shape='music-cover'}
    for _,track in ipairs(disc) do track.cover=item end
    X.info_cache[disc.image]=nil
    X.cache_touch(disc.image,nil,nil,info.size)
    disc.requested=nil
    dirty=true;X.wake()
    return true
end
local function fetch_cover(disc,release)
    if disc[1].cover or disc.requested or prefs.thumbnails~='yes' then return end
    disc.requested=true
    local group=release['release-group'] or {}
    local function request(kind,id)
        if X.quitting or discs[disc.root]~=disc then return end
        if type(id)~='string' or #id~=36 or not id:match('^%x+%-%x+%-%x+%-%x+%-%x+$') then return end
        local tmp=disc.image..'.'..utils.getpid()..'.part'
        local url='https://coverartarchive.org/'..kind..'/'..id..'/front-500'
        mp.command_native_async({name='subprocess',playback_only=false,capture_stderr=true,
            args={'curl.exe','--disable','--create-dirs','-fsSL','--proto','=https','--proto-redir','=https',
                '--max-time','18','--max-filesize','4194304','-o',tmp,'--',url}},function(ok,r)
            local f=ok and r.status==0 and io.open(tmp,'rb')
            local sig=f and f:read(3)
            if f then f:close() end
            local valid=sig=='\255\216\255' or sig=='\137PN'
            if valid and not X.quitting and discs[disc.root]==disc then os.rename(tmp,disc.image) end
            os.remove(tmp)
            if X.quitting or discs[disc.root]~=disc or use_cover(disc) then return end
            if kind=='release' then request('release-group',group.id) end
        end)
    end
    request('release',release.id)
end
local function lookup(disc,attempt)
    attempt=attempt or 1
    -- Send disc ID for metadata and release IDs for artwork. No audio is uploaded.
    local cmd=[[$ErrorActionPreference='Stop';$id=[Convert]::ToBase64String([Security.Cryptography.SHA1]::Create().ComputeHash([Text.Encoding]::ASCII.GetBytes(']]..disc.toc..[['))).Replace('+','.').Replace('/','_').Replace('=','-');[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false);$r=Invoke-WebRequest -UseBasicParsing -TimeoutSec 10 -UserAgent 'KAIRO/]]..KAIRO_VERSION..[[ (https://github.com/dnuow/kairo)' -Uri ('https://musicbrainz.org/ws/2/discid/'+$id+'?inc=artists+recordings+artist-credits+release-groups&fmt=json');[Console]::Write([Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()))]]
    mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,
        args={'powershell.exe','-NoProfile','-NonInteractive','-Command',cmd}},function(success,r)
        if discs[disc.root]~=disc then return end
        if not success or r.status~=0 then
            if attempt<3 and not (r and (r.stderr or ''):find('404',1,true)) then
                mp.add_timeout(3*attempt,function()
                    if discs[disc.root]==disc and not X.quitting then lookup(disc,attempt+1) end
                end)
            else disc.retry_at=mp.get_time()+120 end
            return
        end
        local data=utils.parse_json(r.stdout)
        for _,release in ipairs(data and data.releases or {}) do
            for _,medium in ipairs(release.media or {}) do
                for _,id in ipairs(medium.discs or {}) do
                    if id.id==data.id and #(medium.tracks or {})==#disc then
                        for i,t in ipairs(medium.tracks) do
                            local rec=t.recording or {}
                            disc[i].title=t.title or rec.title or disc[i].title
                            disc[i].artist=credits(t) or credits(rec) or credits(release)
                            disc[i].album=release.title
                        end
                        disc.release={id=release.id,['release-group']={id=(release['release-group'] or {}).id}}
                        fetch_cover(disc,disc.release)
                        X.music_queue_cache=nil;X.music_tag_cache=nil;dirty=true;X.wake()
                        return
                    end
                end
            end
        end
    end)
end
local function scan(root)
    if not optical(root) then return end
    local disc={root=root}
    local offsets={}
    for i=1,99 do
        local file=root..string.format('Track%02d.cda',i)
        local f=io.open(file,'rb')
        if not f then break end
        local s=f:read(44);f:close()
        if not s or #s~=44 or s:sub(1,4)~='RIFF' or s:sub(9,12)~='CDDA' then break end
        local start,len=u32(s,29),u32(s,33)
        if len==0 then break end
        disc[i]={file=file,start=start,len=len,track=tostring(i),title=string.format('Track %02d',i),album='Audio CD'}
        offsets[i]=string.format('%08X',start+150)
    end
    local last=disc[#disc]
    if not last then discs[root]=nil;return end
    disc.toc=string.format('01%02X%08X',#disc,last.start+last.len+150)..table.concat(offsets)..string.rep('0',8*(99-#disc))
    local cached=discs[root]
    if cached and cached.toc==disc.toc then
        if cached[1].cover and not utils.file_info(cached.image) then
            for _,track in ipairs(cached) do track.cover=nil end
        end
        if cached.release and not cached[1].cover then fetch_cover(cached,cached.release) end
        if cached.retry_at and mp.get_time()>=cached.retry_at then
            cached.retry_at=nil;lookup(cached)
        end
        return cached
    end
    discs[root]=disc
    disc.image=utils.join_path(X.cache_dir,'cd-cover-'..X.hash('cd:'..disc.toc)..'.jpg')
    if prefs.thumbnails=='yes' then use_cover(disc) end
    lookup(disc)
    return disc
end
local function identify(file)
    local drive,n=file:lower():match('^([a-z]:)[/\\]track(%d%d)%.cda$')
    if drive then return drive:upper()..'\\',tonumber(n) end
end
function X.cd_tags(file)
    if type(file)~='string' or not file:lower():find(".cda",-4,true) then return end
    local root,i=identify(file)
    return discs[root] and discs[root][i]
end
function X.open_audio_cd()
    for letter=65,90 do
        local disc=scan(string.char(letter)..':\\')
        if disc then
            for i,t in ipairs(disc) do
                local loaded=mp.commandv('loadfile',t.file,i==1 and 'replace' or 'append')
                if i==1 then X.start_selection(loaded) end
            end
            set_mode('music')
            return
        end
    end
    toast('No audio CD found')
end

-- Read just the playing track. The EDL supplies duration before WAV finalization.
local current,serial=nil,0
-- Queue identity stays on the disc. Only the current reader can supply PCM
-- to a host encoder. Never expose a temporary path in the shared queue.
function X.cd_audio_source(file)
    local job=current
    if job and job.ready and not job.failed and X.cd_tags(file)==job.track then
        return job.file,job.finished
    end
end
local pending={}
local function sweep()
    for file in pairs(pending) do
        if os.remove(file) or not utils.file_info(file) then pending[file]=nil end
    end
end
local function cleanup(job)
    if job.timer then job.timer:kill();job.timer=nil end
    if job.id then mp.abort_async_command(job.id) end
    pending[job.file]=true;sweep()
    if next(pending) then mp.add_timeout(.5,sweep);mp.add_timeout(2,sweep) end
end
mp.register_event('shutdown',function()
    if current then cleanup(current);current=nil end
    for i=1,80 do
        if not next(pending) then break end
        sweep()
        if next(pending) then ffi.C.Sleep(25) end
    end
end)
mp.register_event('end-file',sweep)
mp.add_hook('on_unload',50,function()
    local job=current;current=nil
    if job then cleanup(job) end
end)
mp.add_hook('on_load',4,function(hook)
    local root,n=identify(gp('path',''))
    if not root then return end
    local disc=scan(root)
    local t=disc and disc[n]
    if not t then
        if X.activity_log then X.activity_log('Playback','Audio CD unavailable','Track '..n..' | Cannot read disc table','error') end
        toast('Audio CD unavailable');return
    end
    local runtime=read(path('~~/kairo-runtime.json')) or {}
    serial=serial+1
    local file=string.format('%s/kairo-cd-%s-%d-%d.wav',os.getenv('TEMP'),gp('pid','0'),os.time(),serial)
    if utils.file_info(file) then toast('Audio CD buffer unavailable');return end
    local job={file=file,track=t};current=job
    local function log(message,detail,severity)
        if X.activity_log then X.activity_log('Playback',message,'Track '..n..' | '..detail,severity) end
    end
    local duration=string.format('%.6f',t.len/75)
    local deadline=mp.get_time()+30
    local run
    toast('Reading audio CD…')
    hook:defer()
    local function ready()
        local stat=utils.file_info(file)
        if stat and not job.failed and stat.size>=(job.finished and 80 or 176400) then
            job.ready=true
            log('Audio CD ready',job.reader..' | '..math.floor(stat.size/1024)..' KiB buffered')
            local uri=job.finished and file or 'appending://'..file
            mp.set_property('stream-open-filename','edl://%'..#uri..'%'..uri..',0,'..duration)
            mp.set_property('file-local-options/ytdl','no')
        elseif job.finished or mp.get_time()>deadline then
            log('Audio CD read failed',job.reader..(job.finished and ' | No usable audio' or ' | Timed out'),'error')
            mp.set_property('stream-open-filename','memory://')
            toast('Could not read audio CD')
            mp.commandv('stop')
        else return end
        job.timer:kill();job.timer=nil;hook:cont()
    end
    job.timer=mp.add_periodic_timer(.08,ready)
    local helper=path('~~/kairo-modules/system/assets/kairo-jams-peer.exe')
    run=function(native)
        local args
        job.reader=native and 'Windows CD-DA' or 'FFmpeg libcdio'
        job.finished=false;job.failed=false
        deadline=mp.get_time()+30
        log('Reading audio CD',job.reader)
        if native then
            args={helper,'--read-audio-cd',root:sub(1,2),tostring(n),tostring(t.len),file}
        else
            args={runtime.ffmpeg or 'ffmpeg.exe','-nostdin','-loglevel','error','-ss',string.format('%.6f',t.start/75),
                '-f','libcdio','-i',root:sub(1,2),'-af','atrim=end_sample='..(t.len*588)..',apad=pad_len=4410',
                '-t',string.format('%.6f',t.len/75+.1),'-map','0:a:0','-c:a','pcm_s16le','-flush_packets','1','-n',file}
        end
        -- on_load precedes the new playback session. Own this process until
        -- unload rather than letting mpv cancel it with the previous track.
        job.id=mp.command_native_async({name='subprocess',playback_only=false,capture_stderr=true,args=args},
            function(success,r)
                job.id=nil;job.finished=true;job.failed=not success or not r or r.status~=0
                if current~=job then sweep();return end
                if job.failed then
                    local err=r and r.stderr or ''
                    local code=err:match('CD_ERROR=(%d+)')
                    local reason=code and 'Drive error '..code
                        or err:find('Unknown input format',1,true) and 'Missing libcdio'
                        or err:find('Permission denied',1,true) and 'Access denied'
                        or 'Exit '..tostring(r and r.status or 'unavailable')
                    log('Audio CD reader failed',job.reader..' | '..reason,'warn')
                    if native and job.timer then
                        -- Use a new filename even if the first reader left a partial WAV.
                        pending[file]=true;sweep()
                        file=file:gsub('%.wav$','-fallback.wav')
                        job.file=file
                        run(false)
                        return
                    end
                end
                if job.timer then ready()
                elseif job.failed then toast('Audio CD read interrupted');mp.commandv('stop') end
            end)
    end
    run(utils.file_info(helper)~=nil)
end)
