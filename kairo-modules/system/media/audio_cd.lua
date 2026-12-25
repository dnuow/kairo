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
    if type(t['artist-credit'])~='table' then return end
    local names={}
    for _,v in ipairs(t['artist-credit']) do
        if type(v)=='table' then names[#names+1]=(v.name or '')..(v.joinphrase or '') end
    end
    if #names>0 then return table.concat(names) end
end
local function disc_log(event,reason)
    if X.activity_log then X.activity_log('Playback',event,reason) end
end
local function text(value)
    if type(value)=='string' and value:find('%S') then return value end
end
local function mbid(value)
    return type(value)=='string' and value:match('^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$')
end
local function cover_name(value)
    return type(value)=='string' and value:gsub('%s+',' '):match('^%s*(.-)%s*$') or ''
end
local function album_name(value)
    -- CD stubs sometimes include the format, e.g. "Album (EP)".
    return (cover_name(value):gsub('%s+%([Ee][Pp]%)$',''):gsub('%s+%([Ll][Pp]%)$','')
        :gsub('%s+%([Cc][Dd]%)$',''):gsub('%s+%([Ss]ingle%)$',''):gsub('%s+%-%s+[Ee][Pp]$',''):gsub('%s+%-%s+[Ss]ingle$',''))
end
local function cover_group(data,artist,album)
    if type(data)~='table' or type(data['release-groups'])~='table' or (tonumber(data.count) or 0)>10 then return end
    local found
    for _,group in ipairs(data['release-groups']) do
        if type(group)=='table' and mbid(group.id) and album_name(group.title):lower()==album:lower()
            and cover_name(credits(group)):lower()==artist:lower() then
            if found and found~=group.id then return end
            found=group.id
        end
    end
    return found
end
local function url_encode(value)
    return (value:gsub('[^%w%-%._~]',function(ch) return string.format('%%%02X',ch:byte()) end))
end
local function catalog_cover(data,artist,album)
    if type(data)~='table' or type(data.results)~='table' then return end
    local found
    for _,item in ipairs(data.results) do
        if type(item)=='table' and cover_name(item.artistName):lower()==artist:lower()
            and album_name(item.collectionName):lower()==album:lower() then
            local url=item.artworkUrl100
            if type(url)=='string' and #url<=2048 and
                url:match('^https://is%d+%-ssl%.mzstatic%.com/image/thumb/[%w%._~%%/%-]+/100x100bb%.jpg$') then
                if found and found~=url then return end
                found=url
            end
        end
    end
    if found then return (found:gsub('/100x100bb%.jpg$','/600x600bb.jpg')) end
end
local function image_file(path)
    local info=utils.file_info(path)
    if not info or info.size<32 or info.size>4194304 then return end
    local f=io.open(path,'rb')
    if not f then return end
    local sig=f:read(8);f:close()
    if sig and (sig:sub(1,3)=='\255\216\255' or sig=='\137PNG\r\n\26\n') then return info end
end
-- Share a single still across all tracks, including when the disc is reopened offline.
local function use_cover(disc)
    local info=image_file(disc.image)
    if not info then return false end
    local item={path=disc.image,still_image=true,silent_preview=true,preview_shape='music-cover'}
    for _,track in ipairs(disc) do track.cover=item end
    X.info_cache[disc.image]=nil
    X.cache_touch(disc.image,nil,nil,info.size)
    disc.requested=nil;disc.cover_retry=nil;disc.cover_attempts=nil
    dirty=true;X.wake()
    return true
end
local function fetch_cover(disc)
    if disc[1].cover or disc.requested or prefs.thumbnails~='yes' or not disc.meta
        or mp.get_time()<(disc.cover_retry or 0) then return end
    if use_cover(disc) then return end
    disc.requested=true
    local release=type(disc.meta.release)=='table' and disc.meta.release or {}
    local group=type(release['release-group'])=='table' and release['release-group'] or {}
    local function active()
        if X.quitting or discs[disc.root]~=disc then return false end
        if prefs.thumbnails~='yes' then disc.requested=nil;return false end
        return true
    end
    local function failed(reason,retry)
        disc.requested=nil
        disc.cover_attempts=(disc.cover_attempts or 0)+1
        local delay=retry and disc.cover_attempts<3 and 5*disc.cover_attempts or 300
        disc.cover_retry=mp.get_time()+delay
        disc_log('Audio CD cover',reason)
        if delay<300 then
            mp.add_timeout(delay+.1,function()
                if active() and gp('path',''):lower():sub(1,2)==disc.root:lower():sub(1,2) then fetch_cover(disc) end
            end)
        end
    end
    local function download(kind,url,next_source)
        if not active() then return end
        local tmp=disc.image..'.'..utils.getpid()..'.part'
        mp.command_native_async({name='subprocess',playback_only=false,capture_stderr=true,
            args={'curl.exe','--disable','--create-dirs','-fsSL','--proto','=https','--proto-redir','=https',
                '--max-time','18','--max-filesize','4194304','-o',tmp,'--',url}},function(ok,r)
            if not active() then os.remove(tmp);return end
            if ok and r and r.status==0 and image_file(tmp) then
                if utils.file_info(disc.image) and not image_file(disc.image) then os.remove(disc.image) end
                os.rename(tmp,disc.image)
            end
            os.remove(tmp)
            if use_cover(disc) then
                disc_log('Audio CD cover',kind)
            else next_source() end
        end)
    end
    local function request(kind,id,next_source)
        if not mbid(id) then next_source();return end
        download(kind,'https://coverartarchive.org/'..kind..'/'..id..'/front-500',next_source)
    end
    -- A cached CD stub may have track names but no release UUID. Only use
    -- album and artist credits, never track filenames or the drive path.
    local album=album_name(disc.meta.album)
    local artist=cover_name(disc.meta.artist or disc.meta.tracks[1].artist)
    local searchable=album~='' and artist~='' and #artist<=256 and #album<=256
    local function unavailable() failed('Artwork unavailable',true) end
    local function catalog()
        if not active() then return end
        if not searchable then unavailable();return end
        local url='https://itunes.apple.com/search?media=music&entity=album&term='
            ..url_encode(artist..' '..album)..'&limit=10'
        mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,
            capture_size=262144,args={'curl.exe','--disable','-fsS','--proto','=https','--max-time','8',
                '--max-filesize','262144','--',url}},function(ok,r)
            if not active() then return end
            local data=ok and r and r.status==0 and utils.parse_json(r.stdout)
            local image=catalog_cover(data,artist,album)
            if image then download('iTunes',image,unavailable)
            elseif data then failed('No unique album cover',true)
            else failed('Album lookup unavailable',true) end
        end)
    end
    local function search()
        if not searchable then
            failed('Missing album or artist',false);return
        end
        local function quote(s) return '"'..s:gsub('(["\\])','\\%1')..'"' end
        local query='releasegroup:'..quote(album)..' AND artist:'..quote(artist)
        local encoded=url_encode(query)
        local url='https://musicbrainz.org/ws/2/release-group/?query='..encoded..'&fmt=json&limit=10'
        -- Space this request apart from the preceding disc lookup.
        mp.add_timeout(1.1,function()
            if not active() then return end
            mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,
                capture_size=524288,args={'curl.exe','--disable','-fsS','--proto','=https','--max-time','12',
                    '--max-filesize','524288','--user-agent','KAIRO/'..KAIRO_VERSION..' (https://github.com/dnuow/kairo)',
                    '--',url}},function(ok,r)
                if not active() then return end
                local data=ok and r and r.status==0 and utils.parse_json(r.stdout)
                local id=cover_group(data,artist,album)
                if not id then catalog();return end
                release['release-group']={id=id}
                disc.meta.release=release
                write(disc.cache,disc.meta)
                request('release-group',id,catalog)
            end)
        end)
    end
    request('release',release.id,function()
        if mbid(group.id) then request('release-group',group.id,catalog)
        else search() end
    end)
end
local function refresh_tags()
    X.cd_tags_rev=(X.cd_tags_rev or 0)+1
    X.music_queue_cache=nil;X.music_tag_cache=nil;dirty=true;X.wake()
end
local function apply_tags(disc,info)
    if type(info)~='table' or info.toc~=disc.toc or type(info.tracks)~='table' or #info.tracks~=#disc then return end
    for _,track in ipairs(info.tracks) do
        if type(track)~='table' or not text(track.title) then return end
    end
    for i,track in ipairs(info.tracks) do
        disc[i].title=track.title
        disc[i].artist=text(track.artist) or disc[i].artist
        disc[i].album=text(info.album) or disc[i].album
    end
    disc.meta=info
    fetch_cover(disc)
    refresh_tags()
    return true
end

-- Prefer an exact pressing. For other pressings require the same track count
-- and near-identical timings throughout, and reject conflicting best matches.
local function match_disc(disc,data)
    if type(data)~='table' then return end
    local best,score,ambiguous
    local function consider(release,tracks,exact)
        if not tracks or #tracks~=#disc or not text(release.title) then return end
        local info={toc=disc.toc,album=release.title,artist=credits(release) or text(release.artist),tracks={}}
        local error_ms,total=0,0
        for i,t in ipairs(tracks) do
            local rec=t.recording or {}
            local title=text(t.title) or text(rec.title)
            if not title then return end
            if not exact then
                local length=tonumber(t.length or rec.length)
                if not length then return end
                local diff=length-math.floor(disc[i].len*1000/75+.5)
                if math.abs(diff)>2000 then return end
                total=total+diff;error_ms=error_ms+math.abs(diff)
            end
            info.tracks[i]={title=title,artist=credits(t) or credits(rec) or text(t.artist)
                or credits(release) or text(release.artist)}
        end
        if not exact and (#disc<2 or math.abs(total)>3000) then return end
        if mbid(release.id) then info.release={id=release.id,['release-group']={id=(release['release-group'] or {}).id}} end
        local rank=exact and -1 or error_ms
        if not best or rank<score then
            best,score,ambiguous=info,rank,false
        elseif rank==score and not exact and (info.album~=best.album or info.tracks[1].artist~=best.tracks[1].artist) then
            ambiguous=true
        end
    end
    for _,release in ipairs(data.releases or {}) do
        for _,medium in ipairs(release.media or {}) do
            local exact=false
            for _,id in ipairs(medium.discs or {}) do
                if disc.id and id.id==disc.id then exact=true end
            end
            consider(release,medium.tracks,exact)
        end
    end
    if disc.id and data.id==disc.id and data.tracks then consider(data,data.tracks,true) end
    if not ambiguous then return best,score==-1 and 'Disc ID' or 'Track timings' end
end

local function lookup(disc,attempt)
    -- Disc ID and track offsets only. No music, filenames or drive information.
    local url='https://musicbrainz.org/ws/2/discid/'..(disc.id or '-')..'?toc='..disc.offsets
        ..'&fmt=json&inc=recordings+artist-credits+release-groups'
    mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_stderr=true,
        capture_size=4194320,args={'curl.exe','--disable','--silent','--proto','=https','--max-time','12',
        '--max-filesize','4194304','--user-agent','KAIRO/'..KAIRO_VERSION..' (https://github.com/dnuow/kairo)',
        '--write-out','%{http_code}','--',url}},function(ok,r)
        if X.quitting or discs[disc.root]~=disc then return end
        local raw=ok and r and r.status==0 and r.stdout or ''
        local code=tonumber(raw:sub(-3)) or 0
        local data=code==200 and utils.parse_json(raw:sub(1,-4))
        local info,source=match_disc(disc,data)
        if apply_tags(disc,info) then
            write(disc.cache,info)
            disc_log('Audio CD metadata',source)
            return
        end
        if attempt<3 and (code==0 or code==429 or code>=500 or code==200 and not data) then
            mp.add_timeout(4*attempt,function()
                if discs[disc.root]==disc and not X.quitting then lookup(disc,attempt+1) end
            end)
        else
            disc.retry_at=mp.get_time()+120
            disc_log('Audio CD metadata', (code==404 or code==200) and 'No reliable match' or 'Lookup unavailable | HTTP '..code)
        end
    end)
end
local function identify_disc(disc)
    if apply_tags(disc,read(disc.cache)) then disc_log('Audio CD metadata','Cached');return end
    local helper=path('~~/kairo-modules/system/assets/kairo-jams-peer.exe')
    if not utils.file_info(helper) then lookup(disc,1);return end
    mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,capture_size=262144,
        args={helper,'--cd-info',disc.root:sub(1,2),disc.toc}},function(ok,r)
        if X.quitting or discs[disc.root]~=disc then return end
        local info=ok and r and r.status==0 and utils.parse_json(r.stdout) or {}
        if text(info.id) and info.id:match('^[%w._%-]+$') then disc.id=info.id end
        if info.titles or info.artists then
            local titles,artists=info.titles or {},info.artists or {}
            for i,t in ipairs(disc) do
                t.title=text(titles[i+1]) or t.title
                t.artist=text(artists[i+1]) or text(artists[1])
                t.album=text(titles[1]) or t.album
            end
            refresh_tags()
            disc_log('Audio CD metadata','CD-TEXT')
        end
        lookup(disc,1)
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
        fetch_cover(cached)
        if cached.retry_at and mp.get_time()>=cached.retry_at then
            cached.retry_at=nil;lookup(cached,1)
        end
        return cached
    end
    discs[root]=disc
    disc.image=utils.join_path(X.cache_dir,'cd-cover-'..X.hash('cd:'..disc.toc)..'.jpg')
    if prefs.thumbnails=='yes' then use_cover(disc) end
    local positions={1,#disc,last.start+last.len+150}
    for _,t in ipairs(disc) do positions[#positions+1]=t.start+150 end
    disc.offsets=table.concat(positions,'+')
    disc.cache=utils.join_path(X.cache_dir,'cd-metadata-'..X.hash('cd:'..disc.toc)..'.json')
    identify_disc(disc)
    return disc
end
local function identify(file)
    local drive,n=file:lower():match('^([a-z]:)[/\\]track(%d%d)%.cda$')
    if drive then return drive:upper()..'\\',tonumber(n) end
end
function X.cd_tags(file)
    if type(file)~='string' or not file:lower():find(".cda",-4,true) then return end
    local root,i=identify(file)
    local disc=discs[root]
    if disc and disc.meta and not disc[1].cover and not disc.requested
        and (not disc.cover_retry or mp.get_time()>=disc.cover_retry)
        and prefs.thumbnails=='yes' then fetch_cover(disc) end
    return disc and disc[i]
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
