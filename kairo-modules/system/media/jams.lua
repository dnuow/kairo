local win=package.config:sub(1,1)=='\\'
local prefix='/api/jams'
local option={relay=os.getenv('KAIRO_JAMS_RELAY') or '',track_copies=true,native_music=true}
require('mp.options').read_options(option,'kairo_jams')
local room,timer,opening
local transport_serial,listener_serial,room_serial,copy_serial=0,0,0,0
local invite_prefix='kairo-jam:v1:'
local MAX_QUEUE=120
local COVER_EDGE=144
local COVER_BYTES=COVER_EDGE*COVER_EDGE*4
local MAX_MUSIC_COPY_BYTES=64*1024*1024
local MAX_TRACK_TIME=7*24*60*60*1000
local playback_actions={play=true,pause=true,previous=true,next=true,seek=true}
local PLAYER_OPTS={'--no-config','--no-terminal','--no-video','--force-window=no',
    '--ytdl=no','--tls-verify=yes','--network-timeout=8','--cache=yes',
    '--demuxer-lavf-format=hls','--demuxer-lavf-o=live_start_index=-4,seg_max_retry=3',
    '--cache-secs=6','--demuxer-readahead-secs=6','--cache-pause-initial=yes','--cache-pause-wait=1.5'}
local shared_files={}

local function repaint()
    if mode=='jams' or mode:match('^watch%-') or mode=='music' and room and room.role=='guest' then dirty=true;X.wake('background') end
end

local function room_text(r,j,e,wj,we)
    return X.language_text(r and r.watch and (wj or j) or j,r and r.watch and (we or e) or e)
end

local function shared_label(value)
    if #value<=160 and not value:find('[%c\\"]') then return value end
    local parts,size={},0
    -- Keep a full queue snapshot below Windows' process argument limit.
    -- Account for JSON and command-line escapes and keep UTF-8 characters whole.
    for char in value:gmatch('[%z\1-\127\194-\244][\128-\191]*') do
        if char:match('^[%z\1-\31\127]$') then char=' ' end
        size=size+#char+((char=='"' or char=='\\') and 3 or 0)
        if size>160 then break end
        parts[#parts+1]=char
    end
    return table.concat(parts)
end

local function base_url(value)
    value=tostring(value or ''):match('^%s*(.-)%s*$'):gsub('/+$','')
    if value:match('^https://[A-Za-z0-9][A-Za-z0-9%.%-]*:?%d*$') or value:match('^http://127%.0%.0%.1:%d+$') then
        return value
    end
end

local function token(value)
    return type(value)=='string' and #value>=16 and #value<=64 and value:match('^[%w_%-]+$')
end

local function start_job(args,callback)
    return mp.command_native_async({name='subprocess',args=args,playback_only=false,
        capture_stdout=true,capture_stderr=true,capture_size=131072},function(ok,result)
        callback(ok and result and result.status==0,result and result.stdout or '',result)
    end)
end

local curl_bin
local function resolve_curl()
    if curl_bin then return curl_bin end
    if win then
        local sysroot=os.getenv('SystemRoot')
        if sysroot and sysroot~='' then
            local candidate=sysroot..'\\System32\\curl.exe'
            local info=utils and utils.file_info and utils.file_info(candidate)
            if info and info.is_file then curl_bin=candidate;return curl_bin end
        end
        curl_bin='curl.exe'
    else
        curl_bin='curl'
    end
    return curl_bin
end

local function request(url,method,data,callback,listener,timeout)
    local curl=resolve_curl()
    local args={curl,'--disable','--silent','--globoff','--max-time',tostring(timeout or 5),'--connect-timeout','3',
        '--proto',url:match('^https:') and '=https' or '=http','--request',method,
        '--write-out','\n%{http_code}'}
    if listener then
        args[#args+1]='--header'
        args[#args+1]='X-Kairo-Jam-Listener: '..listener
    end
    if method=='POST' or method=='PUT' then
        args[#args+1]='--header'
        args[#args+1]='Content-Type: '..(method=='PUT' and 'application/octet-stream' or 'application/json')
        args[#args+1]='--data-binary'
        args[#args+1]=method=='PUT' and '@'..data or assert(utils.format_json(data or {}))
    end
    args[#args+1]=url
    return start_job(args,function(ok,output)
        local payload,code=output:match('^(.*)\n(%d%d%d)$')
        callback(ok and tonumber(code) or 0,payload and utils.parse_json(payload) or nil)
    end)
end

local function download(url,file,limit,callback,track_copy)
    local curl=resolve_curl()
    local args={curl,'--disable','--fail','--silent','--max-time',track_copy and '240' or '5',
        '--max-filesize',tostring(limit),'--output',file}
    if type(track_copy)=='number' and track_copy>0 then
        args[#args+1]='--limit-rate';args[#args+1]=tostring(track_copy)..'k'
    end
    args[#args+1]=url
    return start_job(args,callback)
end

local cached_ffmpeg
local function ffmpeg()
    if cached_ffmpeg then return cached_ffmpeg end
    local asset=read(path('~~/kairo-runtime.json'))
    local executable=asset.ffmpeg or (win and 'ffmpeg.exe' or 'ffmpeg')
    if not win then cached_ffmpeg=executable;return executable end
    -- Chocolatey's shim starts another process. mpv can stop the encoder
    -- directly when given the FFmpeg binary instead of the shim.
    local root=os.getenv('ChocolateyInstall')
    if not root then
        local program_data=os.getenv('ProgramData')
        if not program_data then cached_ffmpeg=executable;return executable end
        root=program_data..'/chocolatey'
    end
    root=X.path_slashes(root):gsub('/+$','')
    local resolved=X.path_slashes(executable)
    if not resolved:find('/',1,true) then
        for dir in (os.getenv('PATH') or ''):gmatch('[^;]+') do
            local candidate=X.path_slashes(dir:gsub('^"',''):gsub('"$',''))..'/'..executable
            local file=utils.file_info(candidate)
            if file and file.is_file then resolved=candidate;break end
        end
    end
    if resolved:lower()~=(root..'/bin/ffmpeg.exe'):lower() then cached_ffmpeg=executable;return executable end
    local tools=root..'/lib/ffmpeg/tools'
    for _,dir in ipairs(utils.readdir(tools,'dirs') or {}) do
        local candidate=tools..'/'..dir..'/bin/ffmpeg.exe'
        local file=utils.file_info(candidate)
        if file and file.is_file then cached_ffmpeg=candidate;return candidate end
    end
    cached_ffmpeg=executable
    return executable
end

function X.jam_shared_title(file)
    if X.watch_is_transient and X.watch_is_transient(file) then
        return room and room.state and room.state.track and room.state.track.title or 'Watch Together'
    end
    local entry=file and shared_files[X.key(file)]
    return entry and entry.title
end

local function remove_shared(key)
    local entry=shared_files[key]
    if not entry then return end
    if os.remove(entry.path) or not utils.file_info(entry.path) then shared_files[key]=nil end
end

local function clear_shared(r)
    if not next(shared_files) then return end
    local pl=mp.get_property_native('playlist') or {}
    local playing=not idle() and gn('playlist-pos',-1)+1 or 0
    for i=#pl,1,-1 do
        local key=X.key(pl[i].filename)
        if shared_files[key] and shared_files[key].owner==r and i~=playing then
            mp.commandv('playlist-remove',i-1)
            remove_shared(key)
        end
    end
    local current=gp('path')
    local active=current and X.key(current)
    for key,entry in pairs(shared_files) do
        if entry.owner==r then
            entry.owner=nil
            if key~=active then remove_shared(key) end
        end
    end
end

local function stop_transport(t)
    if not t then return end
    if t.watch then t.watch:kill();t.watch=nil end
    if not t.job then return end
    local marker=io.open(t.stem..'.stop','wb')
    if marker then marker:close()
    else mp.abort_async_command(t.job) end
end

local function stop_opening()
    if not opening then return end
    local attempt=opening
    opening=nil
    stop_transport(attempt.transport)
    repaint()
end

local function open_failed(attempt,j,e,transport_error)
    if opening~=attempt then return end
    stop_opening()
    if attempt.watch and not transport_error and not attempt.web then j='ルームに接続できません';e='Could not connect to the room' end
    X.activity_log(attempt.watch and 'Watch Together' or 'Jams',e)
    toast(X.language_text(j,e))
end

local function valid_ticket(ticket)
    return type(ticket)=='string' and #ticket>=33 and #ticket<=2048 and ticket:match('^endpoint[a-z0-9]+$')
end

local function open_transport(attempt,role,ticket,ready)
    local helper=path('~~/kairo-modules/system/assets/'..
        (win and 'kairo-jams-peer.exe' or 'kairo-jams-peer'))
    if not utils.file_info(helper) then
        if win then
            open_failed(attempt,'kairo-jams-peer.exe がありません。ウイルス対策ソフトの履歴を確認してください','kairo-jams-peer.exe is missing. Check antivirus history.',true)
        else
            open_failed(attempt,'ジャムの通信機能が見つかりません','Jams transport is missing',true)
        end
        return
    end
    transport_serial=transport_serial+1
    local stem=path('~~/.kairo-jam-'..utils.getpid()..'-'..os.time()..'-'..transport_serial)
    local status=stem..'.json'
    local args={helper,role,'--owner',tostring(utils.getpid()),'--status',status}
    if ticket then
        args[#args+1]='--ticket'
        args[#args+1]=ticket
    end
    local deadline=attempt.transport_deadline or mp.get_time()+24
    local t={stem=stem}
    attempt.transport=t
    t.job=start_job(args,function(_,_,result)
        t.job=nil
        if t.watch then t.watch:kill();t.watch=nil end
        os.remove(status);os.remove(stem..'.stop');os.remove(stem..'.route')
        if opening==attempt then
            -- Never put raw helper output or invitation data in the activity log.
            local err=result and result.stderr or ''
            local blocked=win and (err:find('[WinError 225]',1,true) or err:find('[WinError 226]',1,true))
            local locked=win and (err:find('[WinError 32]',1,true) or err:find('[WinError 33]',1,true))
            if blocked then
                open_failed(attempt,'セキュリティソフトが接続をブロックしました。保護の履歴を確認してください','Security software blocked startup. Check protection history.',true)
            elseif err:find('The Iroh transport is missing',1,true) then
                open_failed(attempt,'Iroh の通信機能がありません。インストールを確認してください','Iroh transport is missing. Check the installation.',true)
            elseif locked and not t.ready and not attempt.transport_deadline and mp.get_time()+1<deadline then
                -- Retry one sharing/lock violation before handing off the port. Keep the original deadline.
                attempt.transport_deadline=deadline
                t.watch=mp.add_timeout(.75,function()
                    if opening==attempt and attempt.transport==t and mp.get_time()<deadline then
                        open_transport(attempt,role,ticket,ready)
                    elseif opening==attempt and attempt.transport==t then
                        open_failed(attempt,'通信ヘルパーの起動がタイムアウトしました','Connection helper startup timed out. Try again.',true)
                    end
                end)
            elseif locked then
                open_failed(attempt,'接続ファイルが使用中です。後でもう一度お試しください','Connection file is in use. Try again shortly.',true)
            elseif not result or not result.status or result.status<0 then
                open_failed(attempt,'通信ヘルパーを起動できません。アプリの権限を確認してください','Cannot launch the connection helper. Check app permissions.',true)
            elseif err:find('Iroh did not start',1,true) then
                open_failed(attempt,'Iroh の接続がタイムアウトしました','Iroh connection timed out. Check your network and try again.',true)
            else
                open_failed(attempt,'接続中に通信ヘルパーが終了しました','The connection helper stopped during startup.',true)
            end
        elseif room and room.transport==t then
            local r=room
            X.jam_leave()
            toast(room_text(r,'ジャムの接続が終了しました','Jam connection ended','ルームの接続が終了しました','Room connection ended'))
        end
    end)
    t.watch=mp.add_periodic_timer(.15,function()
        if utils.file_info(status) then
            local data=read(status)
            local port=data.port
            if type(port)=='number' and port==math.floor(port) and port>=1024 and port<=65535
                and (role=='guest' or valid_ticket(data.ticket)) then
                os.remove(status)
                t.watch:kill();t.watch=nil
                t.ready=true
                ready('http://127.0.0.1:'..port,data)
            elseif mp.get_time()>=deadline then
                open_failed(attempt,'通信ヘルパーの状態を読み取れません','Could not read the connection helper status.',true)
            end
        elseif mp.get_time()>=deadline then
            open_failed(attempt,'通信ヘルパーの起動がタイムアウトしました','Connection helper startup timed out. Try again.',true)
        end
    end)
end

function X.jam_cancel() stop_opening() end

local function cleanup_spool(e)
    if e.cleaning then return end
    e.cleaning=true
    local function sweep()
        for _,name in ipairs(utils.readdir(e.dir,'files') or {}) do
            if name:sub(1,#e.stem)==e.stem then os.remove(utils.join_path(e.dir,name)) end
        end
    end
    sweep()
    -- On Windows a stopped encoder or upload can still be releasing files.
    if win then mp.add_timeout(.25,sweep);mp.add_timeout(1,sweep) end
end

local function stop_encoder(r)
    local e=r.encoder
    if not e then return end
    r.encoder=nil
    if e.upload then mp.abort_async_command(e.upload) end
    if e.pcm_upload then mp.abort_async_command(e.pcm_upload) end
    if e.job then mp.abort_async_command(e.job) end
    cleanup_spool(e)
end

-- Probe real frames, not the compiled-in encoder list. Scope the result to
-- this host room so seeks, quality changes and pause/resume never re-probe.
local codecs={'h264_nvenc','h264_qsv','h264_amf'}
local function video_options(args,codec,plan)
    local function add(...)
        for i=1,select('#',...) do args[#args+1]=select(i,...) end
    end
    local cpu=codec=='libx264'
    add('-pix_fmt',(cpu or codec=='h264_nvenc') and 'yuv420p' or 'nv12','-c:v',codec)
    if cpu then
        add('-preset',plan.preset,'-tune','zerolatency','-threads','4','-crf',tostring(plan.crf),
            '-keyint_min','1','-sc_threshold','0')
    else
        -- No frame reordering across HLS boundaries. Keep the existing VBV
        -- and rate limits, including caps negotiated with a slow listener.
        add('-bf','0')
        if codec=='h264_nvenc' then
            -- NVENC CQ and x264 CRF have different rate curves. Matching the
            -- numbers overspends the upload budget on busy high-FPS material.
            add('-preset','p4','-tune','ll','-rc','vbr','-cq',tostring(math.min(26,plan.crf+4)),
                '-b:v','0','-forced-idr','1','-zerolatency','1')
        else
            add('-b:v',math.floor(plan.video_kbps*.7)..'k','-forced_idr','1','-async_depth','1')
            if codec=='h264_qsv' then add('-preset','medium','-look_ahead','0')
            else add('-usage','lowlatency','-quality','balanced','-rc','vbr_peak') end
        end
    end
    add('-maxrate',plan.video_kbps..'k','-bufsize',plan.bufsize_kbps..'k')
end

local function cancel_probe(r)
    local probe=r.video_probe
    if not probe then return end
    r.video_probe=nil
    probe.timer:kill()
    mp.abort_async_command(probe.job)
end

local function probe_encoder(r,index)
    local codec=codecs[index]
    if not codec then
        r.video_codec='libx264';r.next_poll=0
        if X.activity_log then X.activity_log('Watch Together','Using CPU encoding','No hardware encoder passed the frame test') end
        return
    end
    local args={ffmpeg(),'-nostdin','-hide_banner','-loglevel','error','-f','lavfi','-i',
        'color=black:size=320x240:rate=30','-frames:v','3','-an'}
    video_options(args,codec,{crf=18,video_kbps=3000,bufsize_kbps=750})
    for _,v in ipairs({'-g','15','-f','null','-'}) do args[#args+1]=v end
    local probe={}
    r.video_probe=probe
    probe.timer=mp.add_timeout(3,function()
        if r.video_probe~=probe then return end
        cancel_probe(r)
        if room==r and r.watch then probe_encoder(r,index+1) end
    end)
    probe.job=start_job(args,function(ok)
        if room~=r or r.video_probe~=probe then return end
        probe.timer:kill();r.video_probe=nil
        if ok then r.video_codec=codec;r.next_poll=0
        else probe_encoder(r,index+1) end
    end)
end

local function hardware_failure(e,result)
    if not e.codec or e.codec=='libx264' then return false end
    local detail=(result and result.stderr) or ''
    if detail:find(e.codec,1,true) then return true end
    -- Keep bad input, authentication and subtitle errors on their own
    -- recovery paths. Some drivers exit without writing any diagnostic.
    if detail:find('Error opening input',1,true) or detail:find('HTTP error',1,true)
        or detail:find('Parsed_subtitles',1,true) then return false end
    return not e.network or detail=='' or detail:find('Error opening encoder',1,true)
end

local function fallback_encoder(r,e,reason)
    -- Retire this generation before starting CPU output. Never append a
    -- different codec configuration to a partially published playlist.
    stop_encoder(r)
    r.video_codec='libx264';r.seek=true;r.next_poll=0
    if X.activity_log then
        X.activity_log('Watch Together','Switching to CPU encoding',e.codec..' | '..reason..' | libx264','warn')
    end
end

local function remove_temporary_file(file)
    if os.remove(file) or not win then return end
    mp.add_timeout(.4,function()
        if not os.remove(file) and utils.file_info(file) then
            mp.add_timeout(1,function() os.remove(file) end)
        end
    end)
end

local function discard_copy_job(r,key)
    local pending=r[key]
    if not pending then return end
    r[key]=nil
    if pending.job then mp.abort_async_command(pending.job) end
    remove_temporary_file(pending.file)
end

local audio_states={muted='Muted',zero='Volume zero',disabled='Audio track disabled',
    ended='End of stream',buffering='Waiting for data',paused='Decoder paused',
    opening='Opening decoder',advancing='Clock advancing',stalled='Clock stalled'}

local function audio_health(r)
    local now=mp.get_time()
    if r.health_path==r.listener_ready_path and now<(r.health_until or 0) then return r.health_value end
    r.health_path,r.health_until,r.health_value=r.listener_ready_path,now+.5,nil
    local f=r.listener_ready_path and io.open(r.listener_ready_path..'.health','rb')
    if not f then return end
    local state=f:read(16);f:close()
    r.health_value=audio_states[state]
    return r.health_value
end

function X.jam_audio_diagnostics(r)
    if not r.listener then return 'Guest player inactive' end
    local a=r.audio_info
    local n=r.native_audio
    local state=n and (gb('mute',false) and 'Muted' or gn('volume',100)==0 and 'Volume zero' or n.health or 'Opening stream') or audio_health(r)
    if not state or state=='Clock advancing' then
        state=r.listener_ready and 'Clock advancing' or 'Waiting for audio'
    end
    local format=a and r.listener_ready and string.format(' | %s %d Hz %d kbps',a.codec,a.samplerate,a.kbps) or ''
    return (r.audio_source or 'Guest audio')..' | '..state..format..(n and n.output and ' | '..n.output or '')
end

local function stop_listener(r)
    if r.native_watch then return end
    r.music_copy_id=nil;r.music_copy_remote=nil;r.music_direct_url=nil;r.music_direct_track=nil;r.listener_ready=false
    r.audio_info=nil;r.audio_info_at=nil
    if r.listener_ready_path then os.remove(r.listener_ready_path);os.remove(r.listener_ready_path..'.health');r.listener_ready_path=nil end
    if r.listener then
        local listener=r.listener
        r.listener=nil
        if r.native_music then
            local n=r.native_audio
            r.native_audio=nil
            if X.visualizer_restore then X.visualizer_restore() end
            if n and gp('path')==n.url then mp.commandv('stop') end
        else mp.abort_async_command(listener) end
    end
end

local function finish(r,keep_transport,restore)
    if room~=r then return end
    X.activity_log(r.watch and 'Watch Together' or 'Jams','Room closed',r.role)
    room=nil
    if r.role=='guest' and X.update_window_title then X.update_window_title() end
    if timer then timer:kill();timer=nil end
    cancel_probe(r)
    stop_encoder(r)
    if r.role=='host' then
        if r.watch or r.resolving then X.watch_source_cancel() end
        if r.watch then X.watch_sync_stop(r) end
    end
    if X.jam_layout_stop then X.jam_layout_stop(r) end
    if r.feedback_job then mp.abort_async_command(r.feedback_job);r.feedback_job=nil end
    if (r.native_watch or r.native_music) and X.watch_playback_stop then X.watch_playback_stop(r,restore) else stop_listener(r) end
    discard_copy_job(r,'copy_upload')
    discard_copy_job(r,'copy_download')
    for _,file in pairs(r.music_copies or {}) do remove_temporary_file(file) end
    if r.volume_path then os.remove(r.volume_path..'.music');os.remove(r.volume_path..'.starved') end
    if r.offer_job then mp.abort_async_command(r.offer_job) end
    if r.offer_file then os.remove(r.offer_file) end
    if r.offer_cover then os.remove(r.offer_cover) end
    clear_shared(r)
    if r.cover then
        if r.cover.job then mp.abort_async_command(r.cover.job) end
        remove_temporary_file(r.cover.path)
    end
    if r.volume_path then os.remove(r.volume_path);os.remove(r.volume_path..'.control') end
    if r.watch_path then os.remove(r.watch_path) end
    if not keep_transport then stop_transport(r.transport) end
    if mode=='music' then dirty=true;X.wake('background') else repaint() end
end

local function local_audio(p,verify_file)
    if type(p)~='string' or p=='' or p:match('^[%a][%w+.-]*://') or p:match('^[/\\][/\\]') then return end
    p=absolute(p)
    if X.media_kind(p)~='Music' then return end
    if verify_file then
        local info=utils.file_info(p)
        if not info or not info.is_file then return end
    end
    return p
end

local function local_video(p,verify_file)
    if type(p)~='string' or p=='' or p:match('^[%a][%w+.-]*://') or p:match('^[/\\][/\\]') then return end
    p=absolute(p)
    local kind=X.media_kind(p)
    if kind~='Movies' and kind~='Series' then return end
    if verify_file then
        local info=utils.file_info(p)
        if not info or not info.is_file then return end
    end
    return p
end

function X.jam_video_available(verify_file)
    return X.playing_video_track() and (local_video(gp('path'),verify_file)~=nil or X.watch_source_identity(gp('path'))~=nil)
end

local function shared_source(r,p,verify)
    if r.watch then return X.watch_source_identity(p) or local_video(p,verify) end
    if X.cd_tags and X.cd_tags(p) then
        if not verify or X.cd_audio_source(p) then return p end
        return
    end
    if X.watch_source_url(p) then return p end
    local remote=X.media_server_metadata and X.media_server_metadata(p)
    if remote and (remote.kind=='audio' or p==gp('path') and X.audio_only) then return p end
    return local_audio(p,verify)
end

local function playback_snapshot(r)
    local id=mp.get_property_number('playlist/'..gn('playlist-pos',-1)..'/id')
    local source=id and shared_source(r,gp('path'))
    local state='waiting'
    if id and X.media_loaded and not X.loading_media and not r.live_reload then
        local music=X.audio_only or X.watch_source_url(source) and gn('aid',0)>0
        if not source or (r.watch and not X.playing_video_track()) or (not r.watch and not music)
            or gn('speed',1)<.25 or gn('speed',1)>4 then state='unsupported'
        elseif (r.watch and X.watch_sync_paused(r)) or (not r.watch and gb('pause',false)) then state='paused'
        elseif r.watch or not gb('seeking',false) then state='playing' end
    end
    return state,source,id
end

local playlist_observed,playlist_dirty=false,true
local function mark_playlist_dirty() playlist_observed=true;playlist_dirty=true end
if mp and mp.observe_property then
    mp.observe_property('playlist','native',mark_playlist_dirty)
    mp.observe_property('playlist-pos','number',mark_playlist_dirty)
    mp.observe_property('playlist-count','number',mark_playlist_dirty)
end

local function snapshot(r,publishing)
    local pos=gn('playlist-pos',-1)+1
    local count=publishing and gn('playlist-count',0) or 0
    if publishing and playlist_observed and not playlist_dirty then
        local c=r.snap_cache
        if c and c.pos==pos and c.count==count and c.interactive==r.interactive
            and c.watch==r.watch and c.index_rev==(X.index_rev or 0)
            and c.meta_rev==(X.online_meta_rev or 0) and c.playing==X.playing
            and c.audio_only==X.audio_only and c.cd_rev==(X.cd_tags_rev or 0) then
            return c.queue,c.paths,c.indices,c.pl,c.pos
        end
    end
    local first=math.max(1,pos-math.floor(MAX_QUEUE/4))
    -- Only publication needs a window. Guest edits still use one complete
    -- playlist snapshot for revision, indices and insertion bounds.
    local pl
    if count>MAX_QUEUE then
        pl={}
        for i=first,math.min(count,first+MAX_QUEUE-1) do
            local item=mp.get_property_native('playlist/'..(i-1))
            if type(item)~='table' then pl=nil;break end
            pl[i]=item
        end
        if count~=gn('playlist-count',0) or pos~=gn('playlist-pos',-1)+1 then pl=nil end
    end
    if not pl then
        pl=mp.get_property_native('playlist') or {}
        count=#pl
        pos=gn('playlist-pos',-1)+1
        first=math.max(1,pos-math.floor(MAX_QUEUE/4))
    end
    local last=math.min(count,first+MAX_QUEUE-1)
    if r.watch and not pl[pos] then first,last=1,0 end
    local queue,paths,indices={}, {}, {}
    for i=first,last do
        local item=pl[i]
        local p=shared_source(r,item.filename)
        if item.id then
            paths[item.id]=p
            indices[item.id]=i
            local title=p and X.queue_track_title(item) or '—'
            if p and X.watch_source_identity(p) then
                local web=not r.watch and X.watch_source_url(p)
                local name=web and X.online_display(web,item.title,false) or item.title
                title=X.watch_source_title(p,name)
            end
            queue[#queue+1]={id=item.id,title=shared_label(title),
                place=not p and 'unavailable' or i==pos and 'current' or i<pos and 'past' or 'next'}
        end
    end
    local signature=utils.format_json({queue=queue,interactive=r.interactive})
    if signature~=r.queue_signature then
        r.queue_signature=signature
        r.revision=r.revision+1
    end
    if publishing then
        playlist_dirty=false
        r.snap_cache={pos=pos,count=count,interactive=r.interactive,watch=r.watch,
            index_rev=X.index_rev or 0,meta_rev=X.online_meta_rev or 0,playing=X.playing,
            audio_only=X.audio_only,cd_rev=X.cd_tags_rev or 0,
            queue=queue,paths=paths,indices=indices,pl=pl}
    else
        r.snap_cache=nil
    end
    return queue,paths,indices,pl,pos
end

local function apply_guest(r,command)
    if type(command)~='table' or type(command.sequence)~='number' or command.sequence<=r.ack then return end
    r.ack=command.sequence
    if command.action=='local_video' then
        local code=command.video
        if r.watch and r.guest_videos and command.revision==r.revision and type(code)=='string'
            and #code>=70 and #code<=100 and code:match('^KS1%-[%w_-]+$') and not r.video_invite then
            r.video_invite=code;dirty=true;toast('Review guest video')
        end
        return
    end
    if command.action=='youtube' then
        local id=command.video
        if r.watch and r.guest_videos and command.revision==r.revision and type(id)=='string'
            and #id==11 and id:match('^[%w_-]+$') and gn('playlist-count',0)<MAX_QUEUE then
            local url='https://www.youtube.com/watch?v='..id
            mp.commandv('loadfile',url,'append')
            r.next_poll=0
        end
        return
    end
    if r.watch or not r.interactive then return end
    local queue,paths,indices,pl,pos=snapshot(r)
    local i=indices[command.id]
    if not i or command.revision~=r.revision or not shared_source(r,paths[command.id],true) then return end
    local action=command.action
    if playback_actions[action] then
        local status,_,id=playback_snapshot(r)
        if id~=command.id or (status~='playing' and status~='paused') then return end
        if action=='pause' or action=='play' then
            X.transport_command(action=='pause' and 'set pause yes' or 'set pause no')
        elseif action=='seek' then
            local duration=gn('duration',0)
            local position=tonumber(command.position)
            if duration>0 and position and position>=0 and position<=math.floor(duration*1000+.5)
                and not (r.source and r.source.can_seek==false) then
                mp.commandv('seek',tostring(math.min(duration,position/1000)),'absolute','exact')
            end
        else
            local target=pl[pos+(action=='previous' and -1 or 1)]
            if target and shared_source(r,target.filename,true) then
                mp.commandv('playlist-play-index',tostring(pos+(action=='previous' and -2 or 0)))
            end
        end
        r.next_poll=0
    elseif action=='add' and #pl<MAX_QUEUE then
        mp.commandv('loadfile',paths[command.id],'append')
    elseif action=='select' and i~=pos then
        mp.commandv('playlist-play-index',i-1)
    elseif action=='remove' then
        mp.commandv('playlist-remove',i-1)
    elseif action=='move' then
        local target
        if command.before then
            local anchor=indices[command.before]
            if anchor and paths[command.before] then target=anchor-1 end
        elseif queue[#queue] then
            target=indices[queue[#queue].id]
        end
        if target and target~=i and target~=i-1 then mp.commandv('playlist-move',i-1,target) end
    elseif command.action=='up' and i>pos+1 then
        mp.commandv('playlist-move',i-1,i-2)
    elseif command.action=='down' and i>pos and i<#pl then
        mp.commandv('playlist-move',i-1,i+1)
    end
end

local function local_stream_index(kind)
    for _,track in ipairs(X.track_list and X.track_list() or mp.get_property_native('track-list') or {}) do
        if track.type==kind and track.selected and not track.external and not track.image and not track.albumart
            and type(track['ff-index'])=='number' then return track['ff-index'] end
    end
end

-- FFmpeg reads fonts from the same local container. No font attachments
-- are exported to the guest or installed. Only quote ordinary local paths.
local function host_caption(p)
    if prefs.watch_host_fonts~='yes' or not gb('sub-visibility',true) or
        not p:lower():match('%.mkv$') or p:find("['%c]") or p:match('^[/\\][/\\]') or
        not (p:match('^/') or p:match('^%a:[/\\]')) then return end
    local ordinal=0
    for _,t in ipairs(X.track_list and X.track_list() or mp.get_property_native('track-list') or {}) do
        if t.type=='sub' and not t.external then
            if t.id==gn('sid',0) and (t.codec=='ass' or t.codec=='ssa') then
                local file=win and p:gsub('\\','/') or p
                file=file:gsub('\\','\\\\'):gsub(':','\\:')
                return "subtitles=filename='"..file.."':si="..ordinal,gn('sub-delay',0)
            end
            ordinal=ordinal+1
        end
    end
end

-- Decode the selected local stream once. The two outputs share the input
-- (including a growing CD WAV), with no rate conversion or mixing on PCM.
local function pcm_output(e,args,audio_map,cd)
    local rate=cd and 44100 or gn('audio-params/samplerate',0)
    local channels=cd and 2 or gn('audio-params/channel-count',0)
    local sample=cd and 's16' or gp('audio-params/format',''):gsub('p$','')
    local fmt=({s16='s16le',s32='s32le',float='f32le',u8='s16le'})[sample]
    if not fmt or rate<8000 or rate>96000 or (channels~=1 and channels~=2) then return end
    e.pcm=string.format('-%s-%d-%d.pcm',fmt,rate,channels)
    e.pcm_bytes=rate*channels*(fmt=='s16le' and 2 or 4)
    -- Whole seconds of complete samples, with an unpadded final fragment.
    -- Reuse ten slots even when the local relay stops accepting uploads.
    for _,arg in ipairs({'-map',audio_map,'-map_metadata','-1','-c:a','pcm_'..fmt,
        '-af','asetnsamples=n='..rate..':p=0,asetpts=N/SR/TB','-f','segment','-segment_format',fmt,
        '-segment_time','1','-segment_wrap','10','-segment_list_type','m3u8','-segment_list_size','5',
        '-segment_list',utils.join_path(e.dir,e.stem..'pcm.m3u8'),utils.join_path(e.dir,e.stem..'p%02d.raw')}) do
        args[#args+1]=arg
    end
end

local function begin_encoder(r,p,resume)
    if not shared_source(r,p,true) then r.encoder_error=true;return end
    local cd,complete
    if not r.watch and X.cd_tags and X.cd_tags(p) then
        cd,complete=X.cd_audio_source(p)
        if not cd then r.encoder_error=true;return end
    end
    if r.watch and not r.video_codec then
        if not r.video_probe then probe_encoder(r,1) end
        return
    end
    local network=X.watch_source_identity(p)
    if r.resolving or r.encoder_retry_at and mp.get_time()<r.encoder_retry_at then return end
    local source=network and X.watch_source_get(p) or nil
    if network and (not source or r.refresh_source) then
        r.resolving=true
        r.refresh_source=nil
        local track=r.track
        X.watch_source_refresh(p,function(resolved,reason)
            if room~=r or r.path~=p or r.track~=track then return end
            r.resolving=nil
            if resolved then r.source=resolved;r.seek=true;r.next_poll=0
            elseif reason~='unsupported' and (r.encoder_retries or 0)<3 then
                r.encoder_retries=(r.encoder_retries or 0)+1
                r.encoder_retry_at=mp.get_time()+2^r.encoder_retries
                r.refresh_source=true
            else r.encoder_error=true end
            r.next_poll=0
            repaint()
        end)
        return
    end
    local dir=os.getenv(win and 'TEMP' or 'TMPDIR') or (win and path('~~/') or '/tmp')
    -- Each encoder owns just its prefix. Use a literal filename prefix for
    -- cleanup and a separate numeric format for FFmpeg's segment suffix.
    local stem='kairo-jam-'..tostring(utils.getpid())..'-'..r.id..'-'..tostring(r.epoch)..'-'
    local e=resume and r.encoder or {dir=dir,stem=stem,sent={},upload=false,network=network,
        start_position=gn('time-pos',0),clock_offset=10,segment_ends={}}
    local input_start=resume and e.produced_end or e.start_position
    if not input_start then return end
    e.frozen=false;e.finished=false;e.produced_at=mp.get_time();e.measured_end=nil
    r.encoder=e
    r.source=source
    if r.watch then r.source_start=e.start_position;r.clock_offset=e.clock_offset;r.next_poll=0 end
    local speed=string.format('%.3f',clamp(gn('speed',1),.25,4))
    local args={ffmpeg(),'-nostdin','-hide_banner','-loglevel','error','-y'}
    local web_music=not r.watch and X.watch_source_url(p)
    local primary=source and (web_music and source.audio or source.video or source.audio)
    local split_audio=source and source.audio and (source.audio.url~=primary.url
        or source.audio.headers~=primary.headers or source.audio.cookies~=primary.cookies)
    -- Prime three local segments after a seek, then return to the room rate.
    -- Keep live and split network inputs paced after decoding as before.
    local burst=r.watch and not network and not resume and r.seek_epoch==r.epoch and r.seek_epoch~=nil
    local function add_input(value)
        args[#args+1]='-protocol_whitelist';args[#args+1]=network and 'http,https,tcp,tls,crypto,httpproxy' or 'file'
        if network then
            args[#args+1]='-rw_timeout';args[#args+1]='15000000'
            if value.url:match('^https:') then args[#args+1]='-tls_verify';args[#args+1]='1' end
            if value.proxy then args[#args+1]='-http_proxy';args[#args+1]=value.proxy end
            if value.headers~='' then args[#args+1]='-headers';args[#args+1]=value.headers end
            if value.cookies~='' then args[#args+1]='-cookies';args[#args+1]=value.cookies end
        end
        if not r.watch or burst then
            args[#args+1]='-readrate';args[#args+1]=speed
            if not network then args[#args+1]='-readrate_initial_burst';args[#args+1]=burst and '2.25' or '2' end
        end
        if not source or source.can_seek then
            args[#args+1]='-ss';args[#args+1]=string.format('%.3f',input_start)
        end
        if cd and not complete then
            -- Playback can begin before the optical drive has finished.
            -- Follow the same WAV without opening a second CD reader.
            args[#args+1]='-follow';args[#args+1]='1'
            args[#args+1]='-rw_timeout';args[#args+1]='15000000'
        end
        args[#args+1]='-i';args[#args+1]=cd or (network and value.url or p)
    end
    add_input(primary)
    if split_audio then add_input(source.audio) end
    for _,arg in ipairs({'-sn','-dn','-map_metadata','-1'}) do args[#args+1]=arg end
    local video_index=source and source.video_index or not network and local_stream_index('video')
    local audio_index=source and source.audio_index or not network and local_stream_index('audio')
    local video_map=type(video_index)=='number' and '0:'..video_index or '0:V:0'
    local audio_map=type(audio_index)=='number' and (split_audio and '1:' or '0:')..audio_index
        or split_audio and '1:a:0' or '0:a:0?'
    if source and not source.audio then audio_map=nil end
    if r.watch and gp('aid')=='no' then audio_map=nil end
    if r.watch and audio_map then
        args[#args+1]='-map';args[#args+1]=audio_map
        if not burst then args[#args+1]='-af';args[#args+1]='arealtime=speed='..speed end
    end
    local fps=gn('container-fps',0)
    if fps<=0 then fps=gn('estimated-vf-fps',30) end
    local plan=r.watch and X.watch_quality_plan(r,fps)
    -- Keep a longer window and make fewer requests on a stalled guest link.
    e.segment_seconds=r.watch and (network and .5 or plan.constrained and 1 or .75) or 1
    local gop=plan and math.ceil(plan.gop*2*e.segment_seconds)
    -- Pace decoded Watch frames after accurate input seeking has discarded
    -- preroll. Input readrate can otherwise replay that discarded interval.
    local filters=plan and plan.vf
    if r.host_caption and not network then
        local shift=string.format('%.4f',input_start-r.caption_delay)
        filters='setpts=PTS+('..shift..')/TB,'..r.host_caption..',setpts=PTS-('..shift..')/TB,'..filters
        e.caption=true
    end
    if r.watch then
        e.codec=r.video_codec
        for _,v in ipairs({'-map',video_map,'-vf',burst and filters or filters..',realtime=speed='..speed}) do args[#args+1]=v end
        video_options(args,e.codec,plan)
        for _,v in ipairs({'-fps_mode','passthrough','-force_key_frames','expr:gte(t,n_forced*'..e.segment_seconds..')',
            '-g',tostring(gop)}) do args[#args+1]=v end
    else
        args[#args+1]='-map';args[#args+1]=audio_map or '0:a:0';args[#args+1]='-vn'
    end
    if r.watch then
        args[#args+1]='-output_ts_offset';args[#args+1]=tostring(e.clock_offset+input_start-e.start_position)
        args[#args+1]='-hls_segment_options';args[#args+1]='mpegts_copyts=1'
    end
    for _,arg in ipairs({
        '-c:a','aac','-b:a',tostring(plan and plan.audio_kbps or (r.watch and 128 or 320))..'k','-ac','2','-ar','48000',
        '-f','hls','-hls_time',tostring(e.segment_seconds),
        '-hls_list_size','6','-hls_delete_threshold','3',
        '-hls_flags','temp_file+omit_endlist+delete_segments'..(resume and '+append_list' or ''),
        '-hls_segment_filename',utils.join_path(dir,stem..'s%08d.ts'),utils.join_path(dir,stem..'live.m3u8')
    }) do args[#args+1]=arg end
    if r.accept_pcm and not r.watch and not network and audio_map and r.pcm_disabled~=r.epoch then
        pcm_output(e,args,audio_map,cd)
    end
    if X.activity_log then
        X.activity_log(r.watch and 'Watch Together' or 'Jams','Encoder started',
            (cd and 'Audio CD' or network and 'Network' or 'Local')..' | '..(audio_map and 'Audio selected' or r.watch and 'No audio' or 'Default audio')..
            ' | '..math.floor(e.segment_seconds*1000)..' ms segments'..(e.codec and ' | '..e.codec or ''))
    end
    e.job=start_job(args,function(ok,_,result)
        e.job=nil
        if room~=r or r.encoder~=e then cleanup_spool(e)
        elseif e.frozen then return
        elseif not ok and e.pcm then
            r.pcm_disabled=r.epoch
            stop_encoder(r)
            r.next_poll=0
            X.activity_log('Jams','Retrying live audio','PCM unavailable, using AAC','warn')
        elseif not ok and burst and (result and result.stderr or ''):find('readrate_initial_burst',1,true) then
            -- Older FFmpeg builds lack the burst option. Retry this epoch normally.
            r.seek_epoch=nil
            stop_encoder(r)
            r.next_poll=0
        elseif not ok and hardware_failure(e,result) then
            fallback_encoder(r,e,'FFmpeg exit '..tostring(result and result.status or 'unknown'))
        -- A readiness hold must not hide an early network EOF.
        elseif not ok or network and X.media_loaded
            and not (r.watch and X.watch_sync_paused(r) or not r.watch and gb('pause',false))
            and (source.live or gn('duration',0)<=0 or gn('time-pos',0)<gn('duration',0)-1) then
            if X.activity_log then
                X.activity_log(r.watch and 'Watch Together' or 'Jams','Encoder stopped unexpectedly',
                    'Exit '..tostring(result and result.status or 'unknown')..' | '..(e.caption and 'Switching captions'
                    or network and (r.encoder_retries or 0)<3 and 'Retrying source' or 'Check source and FFmpeg'),'error')
            end
            stop_encoder(r)
            if e.caption then
                r.caption_failed=p;r.next_poll=0
                toast(X.language_text('字幕をゲスト側で描画します','Using guest-side subtitles'))
            elseif network and (r.encoder_retries or 0)<3 then
                r.encoder_retries=(r.encoder_retries or 0)+1
                r.encoder_retry_at=mp.get_time()+2^r.encoder_retries
                r.refresh_source=true
                if source.live then r.live_aligned=nil end
                r.next_poll=0
            else r.encoder_error=true end
            repaint()
        else e.finished=true end
    end)
end

local function spool_read(e,name,limit)
    local f=io.open(utils.join_path(e.dir,e.stem..name),'rb')
    if not f then return end
    local data=f:read(limit+1)
    f:close()
    if data and #data<=limit then return data end
end

local upload_next
local function upload_pcm(r,e)
    if not e.pcm or e.pcm_upload then return end
    local list=spool_read(e,'pcm.m3u8',4096)
    local seq=list and tonumber(list:match('#EXT%-X%-MEDIA%-SEQUENCE:(%d+)'))
    if not seq then return end
    for file in list:gmatch('(p%d%d%.raw)[\r\n]') do
        if seq>(e.pcm_sent or -1) then
            local slot=string.format('p%02d.raw',seq%10)
            if file~=slot then return end
            -- A playlist update can race the final flush of a raw segment.
            -- Never publish a partial second unless this is the end of the song.
            local path=utils.join_path(e.dir,e.stem..slot)
            local stat=utils.file_info(path)
            if not stat or stat.size~=e.pcm_bytes and not (e.finished and
                list:match('(p%d%d%.raw)%s+#EXT%-X%-ENDLIST')==slot) then return end
            local dest=r.url..'/audio/'..r.epoch..string.format('/p%08d',seq)..e.pcm
            e.pcm_upload=request(dest,'PUT',path,function(code)
                if room~=r or r.encoder~=e then return end
                e.pcm_upload=nil
                if code==200 then
                    e.pcm_sent=seq;e.pcm_failures=0
                    if e.pcm_deadline then upload_next(r) end
                    upload_pcm(r,e)
                else
                    e.pcm_failures=(e.pcm_failures or 0)+1
                    if e.pcm_failures>=4 then
                        e.pcm=nil
                        X.activity_log('Jams','Switching to AAC','PCM upload failed, HTTP '..code,'warn')
                    end
                end
            end)
            return
        end
        seq=seq+1
    end
end

upload_next=function(r)
    local e=r.encoder
    if not e or e.upload then return end
    local list=spool_read(e,'live.m3u8',4096)
    if not list then return end
    list=list:gsub(e.stem:gsub('(%W)','%%%1'),'')
    -- FFmpeg can round a half-second segment to a zero target duration.
    list=list:gsub('(#EXT%-X%-TARGETDURATION:)(%d+)',function(tag,value)
        return tag..tostring(math.max(1,tonumber(value)))
    end)
    if list==e.sent_list then return end
    local priming=false
    if not e.sent_list and e.job then
        local _,segments=list:gsub('s%d%d%d%d%d%d%d%d%.ts[\r\n]','')
        if segments<(r.watch and 1 or 2) then return end
        -- Transfer the first segment early, but only advertise a playable
        -- window after the second segment arrives or the encoder finishes.
        priming=r.watch and segments==1
    end
    local durations={}
    if r.watch then
        local last_end
        local sequence=tonumber(list:match('#EXT%-X%-MEDIA%-SEQUENCE:(%d+)')) or 0
        local cursor=e.segment_ends[sequence-1] or e.start_position+sequence*(e.segment_seconds or .5)
        for duration,name in list:gmatch('#EXTINF:([%d%.]+),[^\r\n]*[\r\n]+(s%d%d%d%d%d%d%d%d%.ts)') do
            duration=tonumber(duration)
            local number=tonumber(name:match('s(%d+)'))
            durations[name]=duration
            cursor=cursor+duration;e.segment_ends[number]=cursor;last_end=cursor
        end
        if last_end then
            local now=mp.get_time()
            if e.measured_end and last_end>e.measured_end and e.job and not e.frozen then
                if X.watch_quality_sample(r,{kind='encoder',epoch=tostring(r.epoch),at=now,
                    duration=last_end-e.measured_end,elapsed=now-e.produced_at,
                    paused=r.watch_sync and (r.watch_sync.paused or r.watch_sync.held)}) then r.seek=true end
            end
            if last_end~=(e.measured_end or 0) then e.measured_end=last_end;e.produced_at=now end
            e.produced_end=last_end
            for number in pairs(e.segment_ends) do if number<sequence-1 then e.segment_ends[number]=nil end end
        end
    end
    local root=r.url..'/audio/'..r.epoch..'/'
    local function send(name,data,done,bytes)
        local started=mp.get_time()
        e.upload=request(root..name,'PUT',data,function(code)
            e.upload=nil
            if room~=r or r.encoder~=e then return end
            if code==200 then
                if r.watch and durations[name] and X.watch_quality_sample(r,{kind='upload',epoch=tostring(r.epoch),
                    at=mp.get_time(),duration=durations[name],elapsed=mp.get_time()-started,
                    bytes=bytes,segment=name,
                    paused=r.watch_sync and (r.watch_sync.paused or r.watch_sync.held)}) then r.seek=true end
                done()
            end
        end)
    end
    -- Publish a complete window even if the encoder advances during each PUT.
    -- Otherwise a slow uplink can chase new segments indefinitely.
    local segments=list:gmatch('(s%d%d%d%d%d%d%d%d%.ts)[\r\n]')
    local function advance()
        local name=segments()
        while name and e.sent[name] do name=segments() end
        if name then
            local segment=utils.join_path(e.dir,e.stem..name)
            local info=utils.file_info(segment)
            if info then
                send(name,segment,function()
                    e.sent[name]=true
                    if r.watch then advance() else upload_next(r) end
                end,info.size)
            end
            return
        end
        if priming then return end
        -- The first playlist makes the track playable. If PCM is racing
        -- the AAC upload, avoid opening a second decoder a poll later.
        if not e.sent_list and e.pcm and not e.pcm_sent then
            local now=mp.get_time()
            e.pcm_deadline=e.pcm_deadline or now+.5
            if now<e.pcm_deadline then return end
        end
        e.pcm_deadline=nil
        local manifest=utils.join_path(e.dir,e.stem..'upload.m3u8')
        local f=io.open(manifest,'wb')
        if not f then return end
        local written=f:write(list)
        local closed,err=f:close()
        if not written or not closed and err then return end
        send('live.m3u8',manifest,function()
            e.sent_list=list
            if r.watch then
                e.published_end=e.produced_end
                -- At higher playback speeds another host tick can let the HLS
                -- window move past its held frame. Stop at publication instead.
                if e.job and not e.frozen and X.watch_sync_freeze(r) then
                    e.frozen=true;mp.abort_async_command(e.job)
                end
            end
            r.encoder_retries=0;r.encoder_retry_at=nil
            -- Track only files in the current manifest.
            for name in pairs(e.sent) do if not list:find(name,1,true) then e.sent[name]=nil end end
            -- Drain a newer window without waiting for the next room tick.
            if r.watch and not e.frozen and not r.seek then upload_next(r) end
        end)
    end
    advance()
end

local function media_track(r,id,p)
    if not id or not p then return end
    local tags=X.cd_tags and X.cd_tags(p) or X.music_tags()
    local function time(prop)
        return math.floor(clamp(gn(prop,0)*1000,0,MAX_TRACK_TIME)+.5)
    end
    local track={id=id,title=tags.title or X.jam_shared_title(p) or gp('media-title',''),artist=tags.artist or '',album=tags.album or '',
        position=time('time-pos'),duration=time('duration')}
    if not r.watch and X.watch_source_url(p) then
        track.title=X.watch_source_title(p,tags.title or r.source and r.source.title or track.title)
        track.can_seek,track.live=X.watch_source_capabilities()
    end
    if r.watch then
        track.can_seek=gb('seekable',false) and not gb('partially-seekable',false) and track.duration>0
        track.live=false
        if X.watch_source_identity(p) then
            local source=X.watch_source_get(p)
            track.title=X.watch_source_title(p,source and source.title or track.title)
            track.artist='';track.album=''
            track.can_seek,track.live=X.watch_source_capabilities()
        end
    end
    track.title,track.artist,track.album=shared_label(track.title),shared_label(track.artist),shared_label(track.album)
    return track
end

local function set_cover(r,id)
    if r.cover and r.cover.id==id then return r.cover end
    if r.cover then
        if r.cover.job then mp.abort_async_command(r.cover.job) end
        remove_temporary_file(r.cover.path)
    end
    r.cover_serial=(r.cover_serial or 0)+1
    r.cover=id and {id=id,path=r.stem..'-cover-'..id..'-'..r.cover_serial..'.bgra'} or nil
    return r.cover
end

-- Older FFmpeg releases reject the disposition selector. Probe only on
-- those builds and only share a stream explicitly marked as attached art.
local probe_cover_with
local function render_cover(r,cover,source,embedded,args,output,done)
    local owner,field=cover or r,cover and 'job' or 'offer_job'
    local function current()
        return room==r and (not cover or r.cover==cover)
    end
    args[#args+1]='-i';args[#args+1]=source
    args[#args+1]='-map'
    local map=#args+1
    args[map]=embedded and '0:v:disp:attached_pic' or '0:v:0'
    for _,arg in ipairs(output) do args[#args+1]=arg end
    local function probe()
        local executable=win and 'ffprobe.exe' or 'ffprobe'
        local dir=args[1]:match('^(.*[/\\])')
        if dir and utils.file_info(dir..executable) then executable=dir..executable end
        owner[field]=start_job({executable,'-v','error','-protocol_whitelist','file','-select_streams','v',
            '-show_entries','stream=index:stream_disposition=attached_pic','-of','json','-i',source},function(ok,body)
            if not current() then return end
            local info=ok and utils.parse_json(body)
            for _,stream in ipairs(info and info.streams or {}) do
                if stream.disposition and stream.disposition.attached_pic==1 and type(stream.index)=='number' then
                    args[map]='0:'..stream.index
                    owner[field]=start_job(args,done)
                    return
                end
            end
            done(false)
        end)
    end
    if embedded and probe_cover_with==args[1] then probe();return end
    owner[field]=start_job(args,function(ok,_,result)
        if not ok and embedded and current()
            and (result and result.stderr or ''):find('Invalid stream specifier: v:disp:attached_pic',1,true) then
            probe_cover_with=args[1]
            probe()
            return
        end
        done(ok)
    end)
end

local function share_cover(r,track,p)
    local cover=set_cover(r,track and track.id)
    if not cover or cover.sent or cover.failed or cover.job or mp.get_time()<(cover.retry_at or 0)
        or prefs.thumbnails~='yes' then return end
    local function failed(attempts)
        if attempts>=3 then cover.failed=true;remove_temporary_file(cover.path)
        else cover.retry_at=mp.get_time()+math.min(4,2^(attempts-1)) end
    end
    local function upload()
        cover.uploads=(cover.uploads or 0)+1
        cover.job=request(r.url..'/cover/'..cover.id,'PUT',cover.path,function(code)
            cover.job=nil
            if room~=r or r.cover~=cover then remove_temporary_file(cover.path);return end
            if code==200 then cover.sent=true;remove_temporary_file(cover.path)
            else failed(cover.uploads) end
        end)
    end
    if cover.prepared and X.thumb_ok(cover.path,COVER_EDGE,COVER_EDGE) then upload();return end
    local source,embedded
    local web=X.watch_source_url(p)
    local raw
    if X.cd_tags and X.cd_tags(p) then
        local image=X.cd_tags(p).cover
        if not image then return end
        source=image.path
    elseif X.media_server_is_uri and X.media_server_is_uri(p) then
        local item=X.media_server_playback_art(p)
        if not item then return end
        source=X.thumb_path(item)
        local w,h=X.thumb_dims(item)
        if not X.thumb_ok(source,w,h) then
            if not X.busy and (not X.failed[source] or X.cover_ready_to_retry(source)) then item.jam_artwork=true;X.make_thumb(item,source) end
            return
        end
        raw=w..'x'..h
    elseif web then
        local _,art=X.online_display(web,nil,true)
        if not art then return end
        source=art.path
    elseif not cover.checked_embedded then
        -- Reuse Music's cached pixels only with confirmed embedded art or
        -- a named sidecar. Never send an arbitrary nearby image to a room.
        local tags=X.library and X.library.media and X.library.media[X.key(p)]
        local item={path=p,duration=0,preview_shape='music-cover',named_only=true}
        if X.thumb_path and X.thumb_dims and not shared_files[X.key(p)] and (tags and tags.has_art==true or X.cover_source(item)) then
            local cached=X.thumb_path(item)
            local w,h=X.thumb_dims(item)
            if X.thumb_ok(cached,w,h) then source=cached;raw=w..'x'..h end
        end
        if not source then source,embedded=p,true end
    elseif not shared_files[X.key(p)] then
        source=X.cover_source({path=p,named_only=true})
    end
    if not source then cover.failed=true;return end
    cover.renders=(cover.renders or 0)+1
    if cover.renders>3 then cover.failed=true;remove_temporary_file(cover.path);return end
    local edge=tostring(COVER_EDGE)
    local filter='scale='..edge..':'..edge..':force_original_aspect_ratio=decrease,pad='..edge..':'..edge..':(ow-iw)/2:(oh-ih)/2'
    local args={ffmpeg(),'-nostdin','-hide_banner','-loglevel','error',
        '-y','-threads','2','-filter_threads','1','-protocol_whitelist','file'}
    if raw then
        for _,v in ipairs({'-f','rawvideo','-pix_fmt','bgra','-s',raw}) do args[#args+1]=v end
    end
    render_cover(r,cover,source,embedded,args,{'-frames:v','1','-an','-sn','-vf',filter,
        '-pix_fmt','bgra','-threads','1','-f','rawvideo',cover.path},function(ok)
        cover.job=nil
        if room~=r or r.cover~=cover then remove_temporary_file(cover.path);return end
        if not ok or not X.thumb_ok(cover.path,COVER_EDGE,COVER_EDGE) then
            remove_temporary_file(cover.path)
            if embedded then cover.checked_embedded=true;cover.renders=0
            else failed(cover.renders) end
            return
        end
        cover.prepared=true
        upload()
    end)
end

local function receive_cover(r,state)
    local cover=set_cover(r,state.track and state.track.id)
    if not cover or not state.has_cover or cover.ready or cover.job or prefs.thumbnails~='yes' then return end
    cover.job=download(r.url..'/cover/'..cover.id,cover.path,COVER_BYTES,function(ok)
        cover.job=nil
        if room~=r or r.cover~=cover or not ok or not X.thumb_ok(cover.path,COVER_EDGE,COVER_EDGE) then
            remove_temporary_file(cover.path);return
        end
        cover.ready=true
        repaint()
    end)
end

function X.jam_guest_media()
    local r=room
    if not r or r.role~='guest' then return end
    local state=r.state
    local track=state.track
    if not track then
        for _,row in ipairs(state.queue) do if row.place=='current' then track={title=row.title};break end end
    end
    local timestamp=track and track.position and track.position/1000 or nil
    local duration=track and track.duration and track.duration/1000 or nil
    if timestamp and state.status=='playing' and not r.offline and r.listener and r.track_at then
        timestamp=timestamp+clamp(mp.get_time()-r.track_at,0,1)*((state.watch and state.watch.speed or state.audio_speed or 1000)/1000)
    end
    if duration and duration>0 and timestamp then timestamp=math.min(timestamp,duration) end
    return r,track,timestamp,duration
end

function X.jam_music_media()
    if room and room.watch~=true then return X.jam_guest_media() end
end

function X.jam_music_cover()
    local r=room
    local cover=r and r.cover
    if r and r.role=='guest' and not r.watch and cover and cover.ready
        and r.state.track and r.state.track.id==cover.id then return cover.path,COVER_EDGE end
end

function X.jam_draw_cover(r,x,y,size)
    local cover=r.cover
    if not cover or not cover.ready or prefs.thumbnails~='yes' then return false end
    X.icons[#X.icons+1]={file=cover.path,x=x,y=y+shift,size=size,pixels=COVER_EDGE}
    return true
end

local function shared_audio_format(file)
    local f=io.open(file,'rb')
    if not f then return end
    local header=f:read(8) or ''
    f:close()
    if header:sub(1,4)=='\26\69\223\163' then return 'matroska' end
    if header:sub(5,8)=='ftyp' then return 'mov' end
end

local function take_offer(r,id)
    if not token(id) or r.offer_job then return end
    local url=r.url..'/offer/'..id
    local function acknowledge()
        r.offer_job=request(url,'POST',{},function() r.offer_job=nil end)
    end
    if r.offer_seen==id then acknowledge();return end
    local file=r.stem..'-track-'..id..'.mka'
    r.offer_file=file
    local function complete(keep)
        r.offer_file=nil
        if not keep then os.remove(file) end
        if room~=r then return end
        r.offer_seen=id
        acknowledge()
    end
    r.offer_job=download(url,file,MAX_MUSIC_COPY_BYTES,function(ok)
        local format=ok and shared_audio_format(file)
        if not format or room~=r then complete(false);return end
        -- The accepting player reads only a container with an audio stream.
        r.offer_job=start_job({ffmpeg(),'-nostdin','-hide_banner','-loglevel','error','-protocol_whitelist','file',
            '-f',format,'-i',file,'-map','0:a:0','-t','0.1','-f','null','-','-f','ffmetadata','-'},function(valid,metadata)
            if not valid or room~=r or not r.interactive or gn('playlist-count',0)>=MAX_QUEUE then complete(false);return end
            local tags={}
            for key,value in metadata:gmatch('[\r\n]([%w_]+)=([^\r\n]+)') do tags[key:lower()]=value end
            local title=tags.title or tags.description
            if not title or title=='' then title=X.language_text('共有された楽曲','Shared track') end
            local key=X.key(file)
            local invite=tags.kairo_original
            shared_files[key]={path=file,title=title,owner=r,
                original=invite and #invite<=100 and invite:match('^KS1%-[%w_%-]+$')}
            local play=tags.kairo_jam_play=='1'
            local slot=gn('playlist-count',0)
            local current=gn('playlist-pos',-1)
            local insert=play and not idle() and current>=0 and current+1<slot
            local added=mp.commandv('loadfile',file,idle() and 'append-play' or 'append')
            if not added then shared_files[key]=nil
            elseif play then
                -- Keep the previous track in history and the upcoming queue intact.
                if insert and mp.commandv('playlist-move',slot,current+1) then slot=current+1 end
                mp.commandv('playlist-play-index',tostring(slot))
                mp.set_property_bool('pause',false)
                r.next_poll=0
            end
            complete(added)
            if added then toast(X.language_text('ゲストの楽曲を追加しました','Guest track added')) end
        end)
    end,'offer')
end

function X.jam_offer_track(file,play)
    local r=room
    if r and r.watch then return end
    if not r or r.role~='guest' or r.offline or r.offer_job or r.preparing_original or not r.state.interactive or not r.state.can_offer then return end
    local source=local_audio(file,true)
    if not source then toast(X.language_text('ローカルの音声ファイルを選択','Choose a local audio file'));return end
    local staged=r.stem..'-offer.mka'
    local cover=r.stem..'-offer.jpg'
    local function done(ok,too_large,retry)
        os.remove(staged);os.remove(cover)
        if room~=r then return end
        r.offer_job=nil;r.offer_file=nil;r.offer_cover=nil
        if retry then repaint();return end
        toast(ok and X.language_text('楽曲をホストに送りました','Track sent to host')
            or too_large and X.language_text('楽曲が大きすぎます','Track is too large to share')
            or X.language_text('楽曲を送信できませんでした','Could not share track'))
        repaint()
    end
    r.offer_file=staged;r.offer_cover=cover
    local function package_audio(has_cover)
        local args={ffmpeg(),'-nostdin','-hide_banner','-loglevel','error','-y','-protocol_whitelist','file',
            '-i',source,'-map','0:a:0','-vn','-sn','-dn','-map_metadata','0',
            '-metadata','description='..X.basename(source):gsub('%.[^.]+$',''),
            '-metadata','kairo_jam_play='..(play and '1' or '0'),'-c:a','copy'}
        local invite=X.share_offer and X.share_offer(source,r)
        args[#args+1]='-metadata';args[#args+1]='kairo_original='..(invite or '')
        if has_cover then
            for _,arg in ipairs({'-attach',cover,'-metadata:s:t:0','filename=cover.jpg',
                '-metadata:s:t:0','mimetype=image/jpeg'}) do args[#args+1]=arg end
        end
        for _,arg in ipairs({'-f','matroska','-fs',tostring(MAX_MUSIC_COPY_BYTES),staged}) do args[#args+1]=arg end
        r.offer_job=start_job(args,function(ok)
            local info=ok and utils.file_info(staged)
            if room~=r or not info or info.size>=MAX_MUSIC_COPY_BYTES-65536 then done(false,info~=nil);return end
            r.offer_job=request(r.url..'/offer','PUT',staged,function(code)
                if room~=r then done(false);return end
                if code==202 or code==409 then r.state.offer_busy=true end
                if code==403 then r.pending_offers=nil end
                if code==409 then
                    r.pending_offers=r.pending_offers or {}
                    table.insert(r.pending_offers,1,{source=source,play=play})
                end
                done(code==202,false,code==409)
            end,r.listener_id,240)
        end)
    end
    local function extract_cover(file,embedded,callback)
        render_cover(r,nil,file,embedded,{ffmpeg(),'-nostdin','-hide_banner','-loglevel','error','-y',
            '-protocol_whitelist','file'},{'-frames:v','1','-vf','scale=320:320:force_original_aspect_ratio=decrease',
            '-update','1',cover},function(ok)
            if room~=r then return end
            callback(ok and utils.file_info(cover)~=nil)
        end)
    end
    local function prepare_audio()
        if room~=r or r.watch then done(false);return end
        extract_cover(source,true,function(embedded)
            local sidecar=not embedded and X.cover_source({path=source,named_only=true})
            if sidecar then extract_cover(sidecar,false,package_audio)
            else package_audio(embedded) end
        end)
    end
    if X.prepare_jam_original then
        r.preparing_original=true
        X.prepare_jam_original(source,r,function() r.preparing_original=nil;prepare_audio() end)
    else prepare_audio() end
    repaint()
end

function X.jam_queue_tracks(files,play_first)
    local r=room
    if not r or r.watch then return false end
    if r.role=='host' then
        local added=0
        for _,file in ipairs(files) do
            if gn('playlist-count',0)>=MAX_QUEUE then break end
            if shared_source(r,file,true) and mp.commandv('loadfile',file,idle() and 'append-play' or 'append') then added=added+1 end
        end
        if added>0 then
            r.next_poll=0
            toast(X.language_text('ジャムのキューに追加しました','Added to the Jam queue'))
        else toast(X.language_text('ジャムに追加できません','Could not add to the Jam queue')) end
        return true
    end
    if r.offline or not r.state.interactive or not r.state.can_offer then
        toast(X.language_text('ジャムの楽曲追加は利用できません','Adding tracks to this Jam is unavailable'))
        return true
    end
    local queue=r.pending_offers or {}
    local previous=#queue
    for _,file in ipairs(files) do
        if #queue>=16 then break end
        local source=local_audio(file,true)
        if source then queue[#queue+1]={source=source,play=play_first and #queue==previous} end
    end
    r.pending_offers=queue
    if #queue==previous then
        toast(X.language_text('ローカルの音声ファイルを選択','Choose a local audio file'))
    elseif not r.offer_job and not r.preparing_original and not r.state.offer_busy then
        local item=table.remove(queue,1)
        X.jam_offer_track(item.source,item.play)
    else toast(X.language_text('楽曲の送信を待っています','Waiting to send the track')) end
    return true
end

function X.jam_choose_track()
    local r=room
    if not r or r.watch or r.role~='guest' or r.offline or not r.state.interactive or not r.state.can_offer then return end
    X.open_library(false,'music')
end

local function upcoming_track(queue)
    for _,row in ipairs(queue) do if row.place=='next' then return row.id end end
end

-- Match the relay's two retained slots on every state publication. During
-- a skip mpv can expose the new queue index before it exposes the file.
-- In that interval the relay drops the current copy, even if the epoch
-- changes again before its reply arrives.
local function retain_track_copies(r,id,next_id)
    local active=r.copy_upload
    if active and active.id~=id and active.id~=next_id then discard_copy_job(r,'copy_upload') end
    if r.copy_sent then
        for track in pairs(r.copy_sent) do if track~=id and track~=next_id then r.copy_sent[track]=nil end end
    end
    if r.copy_send_retry then
        for track in pairs(r.copy_send_retry) do if track~=id and track~=next_id then r.copy_send_retry[track]=nil end end
    end
end

local function share_track_copy(r,id,next_id,paths)
    if r.watch or not r.transport or not option.track_copies or r.copy_upload then return end
    r.copy_sent=r.copy_sent or {}
    r.copy_send_retry=r.copy_send_retry or {}
    local function eligible(track)
        local retry=track and r.copy_send_retry[track]
        return track and not r.copy_sent[track] and (not retry or mp.get_time()>=retry.at)
    end
    -- Near the end of a song, stage the next local track before a late
    -- current-track copy. Keep one uploader and the two-track memory limit.
    local duration=gn('duration',0)
    local near_end=duration>0 and duration-gn('time-pos',0)<=20
    local chosen=near_end and eligible(next_id) and next_id
        or eligible(id) and id or eligible(next_id) and next_id
    if not chosen then return end
    local function failed(permanent)
        local previous=r.copy_send_retry[chosen]
        local attempts=(previous and previous.attempts or 0)+1
        r.copy_send_retry[chosen]={attempts=attempts,
            at=(permanent or attempts>=3) and math.huge or mp.get_time()+2^(attempts-1)}
    end
    if X.cd_tags and X.cd_tags(paths[chosen]) then failed(true);return end
    local source=local_audio(paths[chosen])
    if not source or chosen==id and duration>720 then failed(true);return end
    local file=utils.file_info(source)
    if not file or not file.is_file then failed(file~=nil);return end
    copy_serial=copy_serial+1
    local staged={id=chosen,file=r.stem..'-send-'..chosen..'-'..copy_serial..'.mka'}
    r.copy_upload=staged
    local function done()
        if r.copy_upload==staged then r.copy_upload=nil end
        remove_temporary_file(staged.file)
    end
    staged.job=start_job({ffmpeg(),'-nostdin','-hide_banner','-loglevel','error','-y','-protocol_whitelist','file',
        '-i',source,'-map',chosen==id and local_stream_index('audio') and '0:'..local_stream_index('audio') or '0:a:0',
        '-vn','-sn','-dn','-map_metadata','-1','-c:a','copy',
        '-f','matroska','-cues_to_front','1','-fs',tostring(MAX_MUSIC_COPY_BYTES),staged.file},function(ok)
        if room~=r or r.copy_upload~=staged then done();return end
        local info=ok and utils.file_info(staged.file)
        local size=info and info.size
        if not size or size<32 then failed(false);done();return end
        if size>=MAX_MUSIC_COPY_BYTES-65536 then failed(true);done();return end
        staged.job=request(r.url..'/track/'..chosen,'PUT',staged.file,function(code)
            if room==r and r.copy_upload==staged then
                if code==200 then
                    r.copy_sent[chosen]=true;r.copy_send_retry[chosen]=nil
                else
                    failed(code~=0 and code~=408 and code~=429 and (code<500 or code>=600))
                end
            end
            done()
        end,nil,240)
    end)
end

-- State polling, live audio, progressive FLAC and the next-track download
-- all traverse the same peer link. A bad path stays on AAC for this song.
local function protect_live_audio(r,now,seconds)
    r.live_until=math.max(r.live_until or 0,now+seconds)
    if r.copy_download then discard_copy_job(r,'copy_download') end
end
local function prefer_live(r,now)
    if r.transport and r.transport.stem and now>=(r.route_check or 0) then
        r.route_check=now+2
        local file=io.open(r.transport.stem..'.route','rb')
        if file then r.music_route=file:read(12);file:close() end
    end
    -- A relay and a long round trip do not by themselves imply low
    -- bandwidth. Let stable international paths use the original codec.
    return now<(r.live_until or 0) or (r.music_rtt or 0)>=.65
end

local function download_track_copy(r,state)
    local track=state.track and state.track.id
    local next_id=upcoming_track(state.queue)
    local announced=state.track_copies
    local active=r.copy_download
    if active and active.id~=track and active.id~=next_id then discard_copy_job(r,'copy_download') end
    r.music_copies=r.music_copies or {}
    r.copy_retry=r.copy_retry or {}
    for id,file in pairs(r.music_copies) do
        if id~=track and id~=next_id then
            if r.music_copy_id==id then stop_listener(r) end
            r.music_copies[id]=nil
            remove_temporary_file(file)
        end
    end
    for id in pairs(r.copy_retry) do if id~=track and id~=next_id then r.copy_retry[id]=nil end end
    if state.status~='paused' and prefer_live(r,mp.get_time()) then
        if r.copy_download then discard_copy_job(r,'copy_download') end
        return
    end
    if r.copy_download or type(announced)~='table' then return end
    -- During a deliberate pause there is no live playback to compete with.
    -- Warm only the next item, never start another player to do so.
    local warming=next_id and not r.offline and (state.status=='paused'
        or track and r.music_copies[track] and not r.listener_ready)
    if not r.listener_ready and not warming then return end
    local function size_for(id)
        local size=id and tonumber(announced[tostring(id)])
        if not size or size<32 or size>MAX_MUSIC_COPY_BYTES or r.music_copies[id]
            or (r.copy_retry[id] or 0)>mp.get_time() then return end
        return size
    end
    -- Fill the next queue slot first if the current song is already streaming.
    local id=next_id and size_for(next_id) and next_id
    if not id and not warming and not r.music_copy_remote and size_for(track) then id=track end
    local size=size_for(id)
    if not size then return end
    copy_serial=copy_serial+1
    local staged={id=id,file=r.stem..'-receive-'..id..'-'..copy_serial..'.mka'}
    -- Reserve bandwidth for the playing song. A paused player or a local
    -- copy needs none of the network, so it can fill the next slot at line rate.
    local rate=0
    if state.status~='paused' and not (r.music_copy_id and not r.music_copy_remote) then
        local relay=r.music_route=='Relayed' or (r.music_rtt or 0)>.25
        rate=relay and 512 or 4096
        if r.native_audio and r.native_audio.loaded then
            local buffered=gn('demuxer-cache-duration')
            if buffered and buffered<.45 then return end
        end
    end
    r.copy_download=staged
    staged.job=download(r.url..'/track/'..id,staged.file,size,function(ok)
        local same=r.copy_download==staged
        if same then r.copy_download=nil end
        local info=ok and utils.file_info(staged.file)
        if room~=r or not same or not info or info.size~=size then
            remove_temporary_file(staged.file)
            if room==r and same then r.copy_retry[id]=mp.get_time()+10 end
            return
        end
        r.music_copies[id]=staged.file
        repaint()
    end,rate)
end

local switch_media
-- Count relay transit toward the Watch interval, retaining a quiet period
-- after each reply. Never overlap requests or accelerate offline retries.
local function next_state_poll(r,sent_at)
    local now=mp.get_time()
    if not r.watch then
        if r.role=='guest' and not r.offline and not r.listener_ready then return now+.20 end
        return now+.45
    end
    if r.offline then return now+.35 end
    return math.max(sent_at+.35,now+.25)
end

local function host_tick(r)
    local status,p,id=playback_snapshot(r)
    -- A newly opened song cannot supply a video epoch. Keep the room and
    -- its invite, but do not undo a deliberate switch while the old song plays.
    if r.watch and id and id~=r.waiting_video_id and status=='unsupported'
        and X.audio_only and gn('aid',0)>0 and not X.playing_video_track()
        and not r.polling and not r.offer_job and not r.resolving and not r.taking_offer then
        local file=gp('path','')
        local remote=X.media_server_metadata and X.media_server_metadata(file)
        if local_audio(file) or X.cd_tags and X.cd_tags(file) or remote and remote.kind=='audio' then
            if switch_media(r,true) then return end
        end
    end
    if not r.watch and status=='waiting' and p==r.path and id==r.track and gb('seeking',false) then return end
    if r.stream_item and (id~=r.stream_item or p~=r.path) then r.stream_item=nil end
    local direct,stream_source,stream_identity,stream_checked
    if not r.stream_item and r.allow_direct and (status=='playing' or status=='paused') then
        direct,stream_source,stream_identity,stream_checked=X.watch_direct_source(p,not r.watch,true)
    end
    local delivery_changed=r.direct_url~=direct
    r.direct_url=direct
    local changed=id~=r.track or p~=r.path
    if changed then
        r.encoder_retries=0;r.encoder_retry_at=nil;r.refresh_source=nil;r.resolving=nil;r.source=nil;r.live_paused=nil;r.live_aligned=nil
    end
    if changed then r.caption_failed=nil end
    r.host_caption=nil
    local source,source_identity
    if direct then
        source_identity=direct
    elseif stream_checked then
        source,source_identity=stream_source,stream_identity
    elseif X.watch_source_identity(p) then
        source,source_identity=X.watch_source_get(p)
    elseif p then
        source_identity='local:'..gp('vid','')..'/'..gp('aid','')
        if r.watch and r.caption_failed~=p and r.original_only~=id then
            r.host_caption,r.caption_delay=host_caption(p)
            if r.host_caption then source_identity=source_identity..r.host_caption..':'..r.caption_delay end
        end
    end
    if source_identity~=r.source_identity then r.resolving=nil end
    if source and source.live and status=='paused' then r.live_paused=true end
    if source and source.live and (r.live_paused or not r.live_aligned) and status=='playing' and not r.live_reload
        and (not r.encoder_retry_at or mp.get_time()>=r.encoder_retry_at) then
        r.live_paused=nil
        r.live_aligned=true
        r.refresh_source=nil
        r.track,r.path=id,p
        r.live_reload={id=id,path=p,view=mode,stack=X.ui_stack}
        stop_encoder(r)
        mp.commandv('playlist-play-index',tostring(gn('playlist-pos',-1)))
        toast(X.language_text('ライブ配信の最新位置に戻ります','Returning to the live edge'))
        status='waiting'
    end
    local speed=clamp(gn('speed',1),.25,4)
    if r.watch and r.seek and (mp.get_time()<(r.seek_ready_at or 0)
        or gb('seeking',false) and mp.get_time()<(r.seek_ready_at or 0)+.6) then return end
    local transition=status~=r.playback
    if (r.watch or direct) and (status=='playing' or status=='paused') and (r.playback=='playing' or r.playback=='paused') then
        transition=false
    end
    local reset=transition or changed or delivery_changed or r.seek or source~=r.source or source_identity~=r.source_identity or speed~=r.playback_speed
    if reset then
        r.track,r.path,r.seek,r.source=id,p,false,source
        r.seek_epoch=r.watch and r.seek_ready_at and r.epoch+1 or nil
        r.seek_ready_at=nil;r.source_identity=source_identity;r.playback_speed=speed
        stop_encoder(r)
        r.encoder_error=false;r.epoch=r.epoch+1
        if r.watch then r.source_start=gn('time-pos',0);X.watch_sync_reset(r) end
    end
    local status_changed=status~=r.playback
    r.playback=status
    if r.watch and source and source.live and status=='paused' then stop_encoder(r) end
    if r.encoder then upload_pcm(r,r.encoder) end
    upload_next(r)
    if r.watch and r.encoder then
        local e=r.encoder
        if e.job and not e.frozen and e.codec and e.codec~='libx264' and not e.measured_end
            and mp.get_time()-e.produced_at>12 and not e.upload and not r.seek then
            fallback_encoder(r,e,'No output after 12 seconds')
            return
        elseif e.job and not e.frozen and X.watch_sync_freeze(r) then
            e.frozen=true;mp.abort_async_command(e.job)
        elseif e.frozen and not e.job and not X.watch_sync_paused(r)
            and not (r.watch_sync and r.watch_sync.held) then
            begin_encoder(r,p,true)
        end
    end
    if r.polling or not reset and not status_changed and mp.get_time()<r.next_poll then return end
    local queue,paths=snapshot(r,true)
    local shared_status=r.encoder_error and 'unsupported' or status=='playing' and (r.resolving or r.refresh_source) and 'buffering' or status
    if r.watch then shared_status=X.watch_sync_status(r,shared_status) end
    local retained=(r.watch or direct) and p and id and (shared_status=='playing' or shared_status=='paused' or shared_status=='buffering')
    r.state={status=shared_status,epoch=(shared_status=='playing' or retained) and tostring(r.epoch) or '',
        revision=r.revision,interactive=not r.watch and r.interactive,playback_controls=not r.watch,
        queue=queue,ack=r.ack,track=media_track(r,id,p),
        media_kind=r.watch and 'video' or nil,
        guest_videos=r.watch and r.guest_videos or nil,
        audio_speed=not r.watch and math.floor(speed*1000+.5) or nil,
        watch=r.watch and X.jam_watch_state() or nil,
        clock=r.watch and X.watch_sync_clock(r,r.source_start) or nil,
        quality=r.watch and not direct and X.watch_quality_state(r) or nil,
        original_offer=p and shared_files[X.key(p)] and shared_files[X.key(p)].original or nil,
        direct_url=direct or nil,
        subtitles=r.watch and X.jam_subtitle_snapshot and X.jam_subtitle_snapshot(r) or nil}
    local current_id=not r.watch and r.state.track and r.state.track.id or nil
    local next_id=not r.watch and upcoming_track(queue) or nil
    retain_track_copies(r,current_id,next_id)
    r.polling=true
    local epoch=r.epoch
    local sent_at=mp.get_time()
    request(r.url..'/state','POST',r.state,function(code,result)
        if room~=r then return end
        r.polling=false
        if code==404 then finish(r);toast(room_text(r,'ジャムが終了しました','Jam ended','ルームが終了しました','Room ended'));return end
        local was_offline=r.offline
        r.offline=code~=200
        r.guest_count=not r.offline and result and result.guest_count or nil
        if r.guest_count and r.logged_guests~=r.guest_count then
            r.logged_guests=r.guest_count
            X.activity_log(r.watch and 'Watch Together' or 'Jams','Guest count changed','Connected guests '..r.guest_count)
        end
        if X.activity_log and (r.offline or was_offline) and r.offline~=was_offline then
            X.activity_log(r.watch and 'Watch Together' or 'Jams',r.offline and 'Reconnecting' or 'Connected',
                r.role..' | '..(code and code>0 and 'HTTP '..code or 'No relay response'),r.offline and 'warn' or 'info')
        end
        r.next_poll=not r.interactive and r.guest_count==0 and mp.get_time()+1.4 or next_state_poll(r,sent_at)
        if r.offline then
            if r.encoder then stop_encoder(r) end
            r.seek=true
        else
            if epoch==r.epoch and r.watch then
                if p and not X.watch_source_identity(p) and X.jam_send_layouts then X.jam_send_layouts(r,p,ffmpeg) end
                local feedback=result and result.watch_feedback
                local original_only=feedback and feedback.original_only==true
                if original_only and r.encoder then stop_encoder(r) end
                if r.original_only and not original_only and r.original_only==id then r.seek=true end
                r.original_only=original_only and id or nil
                X.watch_sync_feedback(r,feedback)
                if not direct and not original_only and type(feedback)=='table' and X.watch_quality_sample(r,{kind='guest',epoch=tostring(r.epoch),
                    at=mp.get_time(),count=feedback.count,ready=feedback.ready,min_buffer_ms=feedback.min_buffer_ms,
                    starved=feedback.starved,delivery_kbps=feedback.delivery_kbps,held=r.watch_sync and r.watch_sync.held==true,
                    paused=X.watch_sync_paused(r)}) then r.seek=true end
            end
            if not direct and epoch==r.epoch and (status=='playing' or r.watch and status=='paused' and not (source and source.live))
                and not r.original_only and not r.encoder and not r.encoder_error and not r.seek then begin_encoder(r,p) end
            if epoch==r.epoch and not r.watch then
                share_cover(r,r.state.track,p)
                if not direct then share_track_copy(r,current_id,next_id,paths) end
            end
            if result and result.offer and not r.watch then take_offer(r,result.offer) end
            local commands=result and type(result.commands)=='table' and result.commands or {}
            -- Collapse consecutive seeks before touching the decoder/encoder.
            local command=commands[1]
            if command and command.action=='seek' then
                for i=2,#commands do
                    local newer=commands[i]
                    if newer.action~='seek' or newer.id~=command.id or newer.revision~=command.revision then break end
                    command=newer
                end
            end
            if command then apply_guest(r,command) end
        end
        repaint()
    end)
end

local function sync_guest_volume()
    local r=room
    if not r or r.native_music or not r.volume_path then return end
    local value=string.format('%.4f %d\n',gn('volume',70),gb('mute',false) and 1 or 0)
    if value==r.volume_value then return end
    local file=io.open(r.volume_path,'wb')
    if file then
        local written=file:write(value)
        if file:close() and written then r.volume_value=value end
    end
end

local function music_position(r)
    local state=r.state
    local position=(state.track.position or 0)/1000
    if state.status=='playing' then
        local age=(state.state_age_ms or 0)/1000+(r.music_rtt or r.state_roundtrip or 0)*.5
        -- Account for time spent opening the decoder after the last reply.
        age=age+clamp(mp.get_time()-(r.track_at or mp.get_time()),0,3)
        position=position+math.min(age,5)*(state.audio_speed or 1000)/1000
    end
    local duration=(state.track.duration or 0)/1000
    return duration>0 and math.min(position,math.max(0,duration-.1)) or position
end

-- Native guests keep the existing transport. Only the consumer changes.
local function align_music(r)
    local n,state=r.native_audio,r.state
    if not n or not n.loaded or not state.track or n.track~=state.track.id then return end
    local pause=state.status=='paused'
    local speed=clamp((state.audio_speed or 1000)/1000,.25,4)
    local now=mp.get_time()
    if n.seekable and gb('seekable',false) and not gb('seeking',false) then
        local changed=n.epoch~=state.epoch
        local target=music_position(r)
        local drift=target-gn('time-pos',target)
        if math.abs(drift)>(changed and .24 or pause and .22 or .90)
            and (changed or not gb('eof-reached',false)) and now>=(n.sync_at or 0) then
            n.sync_at=now+.8
            mp.commandv('seek',tostring(target),'absolute','exact')
        elseif not pause and math.abs(drift)>.12 then
            speed=clamp(speed*(1+clamp(drift*.12,-.04,.04)),.25,4)
        end
        n.epoch=state.epoch
    end
    if math.abs(gn('speed',1)-speed)>.004 then mp.set_property_number('speed',speed) end
    if gb('pause',false)~=pause then mp.set_property_bool('pause',pause) end
end

function X.jam_native_loaded(r)
    local n=r.native_audio
    if room~=r or not n or gp('path')~=n.url then return end
    n.loaded=true;n.since=mp.get_time()
    align_music(r)
end

function X.jam_native_ended(r,event)
    local n=r.native_audio
    if n and event.reason=='error' and (not event.playlist_entry_id or not n.entry or n.entry==event.playlist_entry_id) then
        n.failed=true;r.listener_ready=false
        X.activity_log('Jams','Guest audio load failed',r.audio_source..' | '..tostring(event.error or 'Decoder error'),'warn')
    end
end

local function pcm_format(r,epoch)
    local spec=r.state.live_pcm
    if type(spec)~='table' or r.pcm_failed==epoch or r.hls_epoch==epoch
        or mp.get_time()<(r.live_until or 0) then return end
    local fmt=({s16le='s16le',s32le='s32le',f32le='floatle'})[spec[1]]
    local rate,channels=spec[2],spec[3]
    if fmt and type(rate)=='number' and rate>=8000 and rate<=96000 and rate%1==0
        and (channels==1 or channels==2) then return fmt,tostring(rate),channels==1 and 'mono' or 'stereo' end
end

local function native_listen(r,epoch,copy,direct,remote_format)
    local state=r.state
    local track=state.track and state.track.id
    local format=copy and (remote_format or shared_audio_format(copy))
    if copy and not format then return end
    local push=not copy and not direct and state.live_ts==true and r.hls_epoch~=epoch
    local pcm,rate,channels=pcm_format(r,epoch)
    if not push then pcm=nil end
    local url=copy or direct or r.url..'/audio/'..epoch..(pcm and '/live.pcm' or push and '/live.ts' or '/live.m3u8')
    -- mpv canonicalizes Windows separators before emitting start-file.
    if win and copy and not remote_format then url=url:gsub('/','\\') end
    if not X.room_music_source(r,url) then return end
    local opts={vid='no',aid='auto',sid='no',pause='yes',idle='yes',['keep-open']='yes',
        ['keep-open-pause']='no',['save-position-on-quit']='no',['resume-playback']='no',
        ['loop-file']='no',['loop-playlist']='no',['ab-loop-a']='no',['ab-loop-b']='no',
        ['force-media-title']=state.track and state.track.title or 'Jam',
        ['access-references']=copy and 'no' or 'yes',['sub-auto']='no',['audio-file-auto']='no',
        ['tls-verify']='yes',['network-timeout']='8',ytdl=direct and 'yes' or 'no',
        cache='yes',['cache-secs']='6',['demuxer-readahead-secs']='6',
        ['cache-pause-initial']='yes',['cache-pause-wait']='1.5'}
    if copy or direct then
        opts.start=string.format('%.3f',music_position(r))
        if direct then
            opts['ytdl-format']='bestaudio/best'
            r.music_direct_url=direct;r.music_direct_track=track
        else
            opts['demuxer-lavf-format']=format
            opts['demuxer-lavf-o']=remote_format and 'protocol_whitelist=%8%http,tcp' or 'protocol_whitelist=file'
            if remote_format then opts['cache-secs']='1.5';opts['cache-pause-wait']='0.35'
            else opts.cache='no' end
            r.music_copy_id=track;r.music_copy_remote=remote_format~=nil;r.copy_stall_until=mp.get_time()+6
        end
    elseif pcm then
        opts.demuxer='rawaudio'
        opts['demuxer-rawaudio-format']=pcm
        opts['demuxer-rawaudio-rate']=rate
        opts['demuxer-rawaudio-channels']=channels
        opts['cache-pause-wait']='0.35'
        opts['network-timeout']='12'
    elseif push then
        -- One authenticated, close-delimited TS stream per playback epoch.
        -- No manifest refresh or new round trip for each second of music.
        opts['demuxer-lavf-format']='mpegts'
        opts['demuxer-lavf-o']='probesize=32768,analyzeduration=100000'
        opts['cache-pause-wait']=prefer_live(r,mp.get_time()) and '1.0' or '0.35'
        opts['network-timeout']='12'
    else
        opts['demuxer-lavf-format']='hls'
        opts['demuxer-lavf-o']='live_start_index=-4,seg_max_retry=3'
        if prefer_live(r,mp.get_time()) then
            opts['network-timeout']='15'
            opts['cache-pause-wait']='2.5'
            opts['demuxer-lavf-o']='live_start_index=-6,seg_max_retry=3'
        end
    end
    r.listen_epoch=epoch;r.listener=true;r.listener_ready=false
    r.audio_source=direct and 'Web link' or remote_format and 'Progressive copy' or copy and 'Cached copy' or pcm and 'Lossless PCM' or 'Live stream'
    r.audio_started=mp.get_time();r.audio_logged=nil
    local n={url=url,track=track,push=push,pcm=pcm,since=r.audio_started,seekable=copy~=nil or direct~=nil}
    r.native_audio=n
    if r.recovery_track~=track then r.recovery_track=track;r.recoveries=0 end
    X.activity_log('Jams','Guest player starting',r.audio_source..' | Native playback')
    local result=mp.command_native({name='loadfile',url=url,flags='replace',options=opts})
    n.entry=type(result)=='table' and result.playlist_entry_id or nil
    n.failed=result==nil or result==false
end

local function retry_audio(r)
    stop_listener(r)
    r.listen_epoch=nil;r.retry_listen=0;r.next_poll=0;r.music_direct_failures=0
    r.reconnecting=true
    repaint()
end

function X.jam_reconnect_audio()
    local r=room
    if not r or not r.native_music then return end
    r.recoveries=0;r.remote_retry_id=nil;r.live_until=nil;r.hls_epoch=nil;r.pcm_failed=nil
    X.activity_log('Jams','Reconnecting audio','Requested by guest')
    retry_audio(r)
    toast(X.language_text('音声を再接続中…','Reconnecting audio…'))
end

local function monitor_audio(r)
    local n=r.native_audio
    if not n or not r.listener then return end
    local now=mp.get_time()
    if n.loaded then
        local pos=gn('time-pos')
        if pos and n.pos and pos>n.pos and not gb('seeking',false) then n.progress=now end
        n.pos=pos
    end
    local hz=n.loaded and gn('audio-params/samplerate')
    local ao=hz and gp('current-ao','')
    local output=ao and ao~='' and gn('audio-out-params/samplerate')
    local state=n.failed and 'Load failed' or not n.loaded and 'Opening stream'
        or not X.visualizer_owned and gp('aid')=='no' and 'Audio track disabled'
        or gb('paused-for-cache',false) and 'Waiting for data'
        or gb('pause',false) and 'Decoder paused'
        or not hz and 'Opening decoder' or not output and 'Output unavailable'
        or n.progress and now-n.progress<1.5 and 'Clock advancing' or 'Clock stalled'
    local healthy=state=='Clock advancing'
    r.listener_ready=healthy
    if healthy then
        if not n.info_at or now>=n.info_at then
            n.info_at=now+5
            r.audio_info={codec=gp('audio-codec-name',''):upper(),samplerate=hz,kbps=math.floor(gn('audio-bitrate',0)/1000)}
        end
        n.since=now;n.repaired=nil;r.reconnecting=nil
        if not n.healthy_at then n.healthy_at=now end
        if now-n.healthy_at>15 then r.recoveries=0 end
    else n.healthy_at=nil end
    n.health=state
    n.output=output and (ao..' '..output..' Hz') or nil
    if r.state.status~='playing' or r.offline then n.since=now;return end
    if healthy or n.exhausted then return end
    if n.push and (n.failed or now-n.since>=4) then
        if n.pcm then
            r.pcm_failed=r.listen_epoch
            protect_live_audio(r,now,60)
        else r.hls_epoch=r.listen_epoch end
        X.activity_log('Jams','Retrying live audio',n.pcm and 'Switching to AAC' or 'Switching to HLS','warn')
        retry_audio(r)
        return
    end
    if now-n.since<2 then return end
    if n.loaded and not n.repaired and (state=='Audio track disabled' or state=='Output unavailable') then
        n.repaired=true
        if state=='Audio track disabled' then mp.set_property('aid','auto')
        else mp.commandv('ao-reload') end
        X.activity_log('Jams','Retrying guest audio',state,'warn')
        return
    end
    -- State callbacks can be delayed for longer than the entire stall
    -- threshold. Release the bulky range request on the local timer instead.
    if r.music_copy_remote and (n.failed or now-n.since>=6) then
        protect_live_audio(r,now,60)
        r.remote_retry_id,r.remote_retry_at=r.music_copy_id,math.huge
        X.activity_log('Jams','Switching to live audio',X.jam_audio_diagnostics(r)..' | Progressive copy stalled','warn')
        retry_audio(r)
        return
    end
    local grace=prefer_live(r,now) and (n.loaded and 12 or 18) or (n.loaded and 6 or 12)
    if r.music_copy_id or now-n.since<(n.failed and 2 or grace) then return end
    if (r.recoveries or 0)<2 then
        r.recoveries=(r.recoveries or 0)+1
        X.activity_log('Jams','Reconnecting audio',state..' | Attempt '..r.recoveries,'warn')
        retry_audio(r)
    else
        n.exhausted=true;r.reconnecting=nil
        X.activity_log('Jams','Audio recovery stopped',state..' | Use Reconnect audio','error')
        toast(X.language_text('音声を再接続してください','Audio unavailable. Choose Reconnect audio in Jams.'))
    end
end

local function sync_music_copy(r)
    if r.native_music then align_music(r);return end
    local state=r.state
    local track=state.track
    if not track or (r.music_copy_id or r.music_direct_track)~=track.id then return end
    local speed=(state.audio_speed or 1000)/1000
    local data=utils.format_json({position=music_position(r),speed=speed,
        pause=state.status=='paused',epoch=state.epoch})
    if not data then return end
    local file=io.open(r.volume_path..'.music','wb')
    if not file then return end
    file:write(data)
    file:close()
end

local function listen(r,epoch,copy,direct,remote_format)
    if r.watch then
        X.watch_playback_enter(r);X.watch_playback_update(r,true);return
    end
    stop_listener(r)
    if r.native_music then return native_listen(r,epoch,copy,direct,remote_format) end
    r.child_sequence=nil;r.child_seek_epoch=nil;r.child_seek_target=nil
    os.remove(r.volume_path..'.control');os.remove(r.volume_path..'.starved');os.remove(r.volume_path..'.music')
    local runtime=read(path('~~/kairo-runtime.json'))
    local args={runtime.mpv or (win and 'mpv.exe' or 'mpv')}
    for _,value in ipairs(PLAYER_OPTS) do
        if not ((copy or direct) and value:match('^%-%-demuxer%-lavf')) and not (direct and value=='--ytdl=no') then
            args[#args+1]=value
        end
    end
    args[#args+1]='--audio-device='..gp('audio-device','auto')
    args[#args+1]='--volume-max='..gn('volume-max',100)
    args[#args+1]='--volume='..gn('volume',70)
    args[#args+1]='--mute='..(gb('mute',false) and 'yes' or 'no')
    args[#args+1]='--script='..path('~~/kairo-modules/system/assets/jams-volume.lua')
    args[#args+1]='--script-opts-append=jam_volume-path='..r.volume_path
    r.listener_generation=(r.listener_generation or 0)+1
    local ready_path=r.volume_path..'-'..r.listener_generation..'.ready'
    r.listener_ready_path=ready_path
    args[#args+1]='--script-opts-append=jam_volume-ready_path='..ready_path
    sync_guest_volume()
    local stream=r.url..'/audio/'
    if copy or direct then
        if copy then
            local format=remote_format or shared_audio_format(copy)
            if not format then return end
            args[#args+1]='--demuxer-lavf-format='..format
            if remote_format then
                args[#args+1]='--demuxer-lavf-o=protocol_whitelist=%8%http,tcp'
                args[#args+1]='--cache-secs=1.5'
                args[#args+1]='--cache-pause-wait=0.35'
                r.music_copy_remote=true
            else
                args[#args+1]='--demuxer-lavf-o=protocol_whitelist=file'
                args[#args+1]='--cache=no'
            end
            r.music_copy_id=r.state.track.id
            r.copy_stall_until=mp.get_time()+6
        else
            args[#args+1]='--script-opts-append=ytdl_hook-ytdl_path='..X.watch_resolver_path()
            args[#args+1]='--ytdl=yes'
            args[#args+1]='--ytdl-format=bestaudio/best'
            r.music_direct_url=direct;r.music_direct_track=r.state.track.id
        end
        args[#args+1]='--keep-open=yes'
        args[#args+1]='--pause'
        args[#args+1]='--script-opts-append=jam_volume-copy=yes'
        args[#args+1]='--start='..string.format('%.3f',music_position(r))
        args[#args+1]='--'
        args[#args+1]=copy or direct
        sync_music_copy(r)
    else
        args[#args+1]='--script-opts-append=jam_volume-audio_stream=yes'
        args[#args+1]='--speed='..string.format('%.3f',(r.state.audio_speed or 1000)/1000)
        args[#args+1]='--'
        args[#args+1]=stream..epoch..'/live.m3u8'
    end
    r.listen_epoch=epoch
    r.audio_source=direct and 'Web link' or remote_format and 'Progressive copy' or copy and 'Cached copy' or 'Live stream'
    r.audio_started=mp.get_time()
    r.audio_logged=nil;r.health_until=nil
    X.activity_log('Jams','Guest player starting',r.audio_source..' | Attempt '..r.listener_generation..
        (gb('mute',false) and ' | Muted' or ' | Volume '..math.floor(gn('volume',70))..'%'))
    local job
    job=start_job(args,function(ok,_,result)
        if room~=r or r.listener~=job then return end
        r.listener=nil;r.listener_ready=false;r.audio_info=nil;r.audio_info_at=nil
        if not ok then
            X.activity_log('Jams','Guest player failed',r.audio_source..' | Exit '..tostring(result and result.status or 'unknown')..
                ' | Check audio output and connection','error')
        end
        os.remove(ready_path);os.remove(ready_path..'.health');r.listener_ready_path=nil
        if r.music_copy_id then
            local id=r.music_copy_id
            r.music_copy_id=nil
            local file=r.music_copies and r.music_copies[id]
            if file then remove_temporary_file(file);r.music_copies[id]=nil end
            if remote_format then
                r.remote_retry_id=id
                r.remote_retry_at=mp.get_time()+20
            elseif r.copy_retry then
                r.copy_retry[id]=mp.get_time()+30
            end
            r.music_copy_remote=nil
        end
        if direct then
            r.music_direct_failures=(r.music_direct_failures or 0)+1
            if r.music_direct_failures>=2 then
                toast(X.language_text('共有リンクを再生できません','Could not play the shared link'))
            end
        end
        r.retry_listen=mp.get_time()+1
        repaint()
    end)
    r.listener=job
end

function X.jam_stream_current(r)
    if r~=room or not r.watch or r.role~='host' or not r.direct_url or not r.track then return end
    r.stream_item=r.track
    r.next_poll=0
    repaint()
end

function X.jam_show_video()
    local r=room
    if not r or not r.watch then return end
    mp.set_property_bool('window-minimized',false)
    set_mode('panel')
end

local function guest_feedback(r)
    if not r.native_watch or r.feedback_job then return end
    local now=mp.get_time()
    local due=now>=(r.feedback_at or 0)
    -- Report the first ready frame promptly while the host holds the clock.
    -- Sample locally between reports without sending duplicate network traffic.
    if not due and not (r.awaiting_ready and r.state.clock and r.state.clock.paused==true) then return end
    local value=X.watch_playback_feedback and X.watch_playback_feedback(r)
    if not value or not due and not value.ready then return end
    r.awaiting_ready=not value.ready
    r.feedback_sequence=(r.feedback_sequence or 0)+1
    value.sequence=r.feedback_sequence
    r.feedback_at=now+.65
    r.feedback_job=request(r.url..'/feedback','POST',value,function()
        r.feedback_job=nil
    end,r.listener_id)
end

function X.jam_music_source_rows()
    local r=room
    local site=r and r.pending_music_site
    if not site then return {} end
    return {
        {title=X.language_text('リンクを開く','Open link'),sub=site,fn=function()
            if room~=r or r.pending_music_site~=site then return end
            if not X.watch_approve_site(site) then toast('Site approval could only be saved for this session') end
            r.pending_music_site=nil
            if X.jam_view_joined then X.jam_view_joined(r) end
            r.next_poll=0
        end},
        {title=X.language_text('ルームから退出','Leave room'),fn=function() X.jam_leave() end},
    }
end

local function clear_music_prompt(r)
    if not r.pending_music_site then return end
    r.pending_music_site=nil
    if mode=='watch-source-confirm' and X.jam_view_joined then X.jam_view_joined(r) end
end

local function sync_music_link(r,state,epoch)
    local link,site=X.watch_direct_url(state.direct_url)
    local track=state.track
    if link~=state.direct_url or not track then stop_listener(r);clear_music_prompt(r);return end
    if not X.watch_site_approved(site) then
        stop_listener(r)
        if r.pending_music_site~=site then r.pending_music_site=site;set_mode('watch-source-confirm') end
        return
    end
    clear_music_prompt(r)
    local changed=link~=r.music_direct_url or track.id~=r.music_direct_track
    if changed then r.music_direct_failures=0 end
    if changed or not r.listener and (r.music_direct_failures or 0)<2 and mp.get_time()>r.retry_listen then
        listen(r,epoch,nil,link)
    elseif r.listener then
        r.listen_epoch=epoch
        sync_music_copy(r)
    end
end

local function guest_tick(r)
    if r.native_music then monitor_audio(r) end
    if r.native_watch then X.watch_playback_update(r,false);guest_feedback(r) end
    if r.polling or mp.get_time()<r.next_poll then return end
    r.polling=true
    local sent_at=mp.get_time()
    request(r.url..'/state','GET',nil,function(code,state)
        if room~=r then return end
        r.polling=false
        if code==404 then finish(r);toast(room_text(r,'ジャムが終了しました','Jam ended','ルームが終了しました','Room ended'));return end
        local was_offline=r.offline
        r.offline=code~=200 or type(state)~='table' or type(state.queue)~='table'
        r.next_poll=next_state_poll(r,sent_at)
        if X.activity_log and (r.offline or was_offline) and r.offline~=was_offline then
            X.activity_log(r.watch and 'Watch Together' or 'Jams',r.offline and 'Reconnecting' or 'Connected',
                r.role..' | '..(code and code>0 and 'HTTP '..code or 'No relay response'),r.offline and 'warn' or 'info')
        end
        if r.offline then
            r.offline_since=r.offline_since or mp.get_time()
            if r.watch then X.watch_playback_update(r,false)
            elseif not r.music_direct_url then
                local now=mp.get_time()
                -- Classify once, before the outage itself enables live mode.
                -- Fast LAN sessions can reopen promptly after a disconnect.
                if not was_offline then
                    r.offline_grace=(prefer_live(r,now) or now-sent_at>=.8) and 15 or 1.75
                end
                protect_live_audio(r,now,60)
                if r.music_copy_remote and not r.listener_ready then
                    r.remote_retry_id,r.remote_retry_at=r.music_copy_id,math.huge
                    stop_listener(r)
                elseif not r.music_copy_id and now-r.offline_since>=(r.offline_grace or 1.75) then stop_listener(r) end
            end
            if mp.get_time()-r.offline_since>90 then
                finish(r);toast(room_text(r,'ジャムの接続がタイムアウトしました','Jam connection timed out','ルームの接続がタイムアウトしました','Room connection timed out'));return
            end
        else
            if r.offline_since or not r.state or r.state.epoch~=state.epoch then r.music_rtt=nil end
            if r.remote_retry_id and state.track and state.track.id~=r.remote_retry_id then
                r.remote_retry_id,r.remote_retry_at=nil,nil
            end
            r.offline_since=nil
            r.state=state
            local video=state.media_kind=='video'
            if X.activity_log and (r.last_room_status~=state.status or r.last_room_video~=video) then
                r.last_room_status=state.status;r.last_room_video=video
                X.activity_log(video and 'Watch Together' or 'Jams','Guest playback',
                    tostring(state.status)..' | '..(state.track and 'track present' or 'no track')..
                    ' | '..(state.epoch and state.epoch~='' and 'stream available' or 'no stream'),
                    state.status=='unsupported' and 'warn' or 'info')
            end
            if r.watch and not video then
                if r.feedback_job then mp.abort_async_command(r.feedback_job);r.feedback_job=nil end
                if option.native_music then X.room_playback_enter(r,true)
                else X.watch_playback_stop(r,true) end
                r.watch=false;r.listen_epoch=nil;r.listener_ready=false
                if X.update_window_title then X.update_window_title() end
                X.jam_view_joined(r)
            end
            r.state_roundtrip=mp.get_time()-sent_at
            -- Ignore isolated spikes. Report sustained delays and recovery once per transition.
            local rtt=r.state_roundtrip
            r.slow_polls=rtt>=.8 and (r.slow_polls or 0)+1 or 0
            if X.activity_log and (r.slow_polls==3 and not r.slow_link or r.slow_link and rtt<.5) then
                r.slow_link=r.slow_polls>=3
                X.activity_log(r.watch and 'Watch Together' or 'Jams',
                    r.slow_link and 'Slow room responses' or 'Room response time recovered',
                    string.format('%s | %d ms round trip',r.role,math.floor(1000*rtt)),r.slow_link and 'warn' or 'info')
            end
            if not r.watch then
                -- A delayed poll is not necessarily a clock jump. Bound
                -- the impact of one isolated response on the music clock.
                local rtt=r.state_roundtrip
                -- A slow poll can precede a route change. Renew a short hold
                -- while replies lag so a recovered route can cache the next
                -- song. Decoder failures and outages keep their longer hold.
                if rtt>=.8 or r.slow_link then protect_live_audio(r,mp.get_time(),5) end
                r.music_rtt=r.music_rtt and r.music_rtt*.7+math.min(rtt,r.music_rtt+.35)*.3 or rtt
                if not r.native_music then
                    r.listener_ready=r.listener_ready_path and utils.file_info(r.listener_ready_path)~=nil
                    if r.listener_ready and mp.get_time()>=(r.audio_info_at or 0) then
                        r.audio_info_at=mp.get_time()+5
                        local marker=io.open(r.listener_ready_path,'rb')
                        if marker then
                            local codec,hz,kbps=(marker:read(64) or ''):match('^([%w_.%-]+) (%d+) (%d+)$')
                            marker:close()
                            if codec then r.audio_info={codec=codec,samplerate=tonumber(hz),kbps=tonumber(kbps)} end
                        end
                    end
                end
            end
            if not r.watch and r.listener and state.status=='playing' then
                local now=mp.get_time()
                if r.listener_ready and r.audio_logged~='ready' then
                    r.health_until=nil
                    local delay=math.floor((now-(r.audio_started or now))*1000)
                    X.activity_log('Jams',r.audio_logged and 'Audio resumed' or 'Guest audio advancing',
                        X.jam_audio_diagnostics(r)..' | '..delay..' ms')
                    r.audio_logged='ready'
                elseif not r.listener_ready then
                    if r.audio_logged=='ready' then r.audio_started=now;r.audio_logged='waiting' end
                    if r.audio_logged~='stalled' and now-(r.audio_started or now)>=2 then
                        r.audio_logged='stalled'
                        X.activity_log('Jams','Waiting for guest audio',X.jam_audio_diagnostics(r),'warn')
                    end
                end
            end
            if r.pending_offers and #r.pending_offers>0 and not r.offer_job and not r.preparing_original then
                if not state.interactive or not state.can_offer then
                    r.pending_offers=nil
                    toast(X.language_text('ジャムの楽曲追加は利用できません','Adding tracks to this Jam is unavailable'))
                elseif not state.offer_busy then
                    local item=table.remove(r.pending_offers,1)
                    X.jam_offer_track(item.source,item.play)
                end
            end
            r.track_at=mp.get_time()
            if not r.editing and r.pending_control then
                local command=r.pending_control;r.pending_control=nil
                if state.track and command.id==state.track.id then X.jam_control(command.action,command.seconds) end
            end
            if state.media_kind~='video' and r.listener_ready and state.status=='playing' then r.next_poll=r.track_at+.40 end
            if state.media_kind~='video' and not state.interactive and (state.status=='paused' or state.status=='waiting') then
                r.next_poll=r.track_at+1.1
            end
            local epoch=state.epoch
            local valid_epoch=type(epoch)=='string' and epoch:match('^[1-9]%d*$')
            local playing=state.status=='playing' and valid_epoch
            local retaining=state.status=='buffering' and valid_epoch and r.listen_epoch==epoch and r.listener
            if state.media_kind=='video' then
                if not r.watch then
                    stop_listener(r);r.watch=true
                    if X.update_window_title then X.update_window_title() end
                    if X.jam_view_joined then X.jam_view_joined(r) end
                end
                if not r.native_watch then X.watch_playback_enter(r) end
                X.watch_playback_update(r,true)
                guest_feedback(r)
            elseif state.direct_url and valid_epoch then
                sync_music_link(r,state,epoch)
                receive_cover(r,state)
            else
                clear_music_prompt(r)
                if r.music_direct_url then stop_listener(r) end
                local id=state.track and state.track.id
                local now=mp.get_time()
                local copy=id and r.music_copies and r.music_copies[id]
                local offered=id and state.seekable_copies and state.seekable_copies[tostring(id)]
                local format=offered=='audio/x-matroska' and 'matroska' or offered=='audio/mp4' and 'mov' or nil
                if prefer_live(r,now) or (r.remote_retry_id==id and now<(r.remote_retry_at or 0)) then format=nil end
                if id and r.music_copy_id==id then
                    if r.listener_ready or not playing then r.copy_stall_until=now+6 end
                    if now>=r.copy_stall_until then
                        local failure=X.jam_audio_diagnostics(r)..' | No progress for 6 seconds'
                        local failed_local=not r.music_copy_remote and copy
                        stop_listener(r)
                        if failed_local then
                            r.music_copies[id]=nil
                            remove_temporary_file(failed_local)
                            r.copy_retry[id]=now+30
                            copy=nil
                        end
                        r.remote_retry_id,r.remote_retry_at=id,math.huge
                        protect_live_audio(r,now,60)
                        format=nil
                        X.activity_log('Jams','Switching to live audio',failure,'warn')
                    end
                end
                if r.music_copy_id and r.music_copy_id==id and (playing or state.status=='buffering' or state.status=='paused') then
                    if r.music_copy_remote and copy and r.listen_epoch~=epoch and playing then listen(r,epoch,copy)
                    else
                        r.listen_epoch=epoch
                        sync_music_copy(r)
                    end
                elseif playing or retaining then
                    local stalled=copy and r.listener and utils.file_info(r.volume_path..'.starved')
                    local can_start=not r.listener and now>r.retry_listen
                    local pending_stream=r.listener and not r.listener_ready and (copy or format)
                    local upgrade=r.native_audio and r.native_audio.push and not r.native_audio.pcm
                        and state.live_ts and pcm_format(r,epoch)
                    if stalled or playing and (r.listen_epoch~=epoch or can_start or pending_stream or upgrade) then
                        if copy or not format then listen(r,epoch,copy)
                        else listen(r,epoch,r.url..'/track/'..id,nil,format) end
                    end
                else stop_listener(r) end
                download_track_copy(r,state)
                receive_cover(r,state)
            end
        end
        repaint()
    end,r.listener_id,r.watch and 5 or 7)
end

local function join(r)
    X.activity_log(r.watch and 'Watch Together' or 'Jams',r.role=='host' and (r.watch and 'Room hosted' or 'Jam hosted') or (r.watch and 'Room joined' or 'Jam joined'))
    room_serial=room_serial+1
    local dir=os.getenv(win and 'TEMP' or 'TMPDIR') or (win and path('~~/') or '/tmp')
    r.stem=utils.join_path(dir,'kairo-jam-'..utils.getpid()..'-'..os.time()..'-room-'..room_serial)
    room=r
    if X.share_room_started then X.share_room_started(r) end
    if r.watch and r.role=='host' then X.watch_sync_start(r) end
    if r.watch and r.role=='guest' and X.watch_playback_enter then X.watch_playback_enter(r) end
    if not r.watch and r.role=='guest' and option.native_music and X.room_playback_enter then X.room_playback_enter(r,true) end
    if r.role=='guest' and X.update_window_title then X.update_window_title() end
    if X.jam_view_joined then X.jam_view_joined(r) end
    r.next_poll=0
    local tick=r.role=='host' and host_tick or guest_tick
    timer=mp.add_periodic_timer(.24,function() if room==r then tick(r) end end)
    tick(r)
    repaint()
end

local web_relay='https://relay.wound.jp.net'
function X.jam_web_invite(value)
    local base,id,key=tostring(value):match('^(.-)/api/jams/([%w_-]+)/([%w_-]+)$')
    if base==web_relay and token(id) and token(key) then return web_relay..'/#join='..id..'/'..key end
    return value
end

function X.jam_start_web(watch,previous)
    if previous and (previous~=room or previous.role~='host' or not previous.transport or previous.watch~=watch) then return end
    X.jam_start(web_relay,watch,previous)
end

function X.jam_start(relay,watch,previous)
    if room~=previous or opening then return end
    if watch and not X.jam_video_available(true) then
        toast(X.language_text('動画を開いてください','Open a video first'));return
    end
    local override=relay or option.relay
    local base=base_url(override)
    if override~='' and not base then
        toast(X.language_text('HTTPS リレー URL が必要です','Enter an HTTPS relay URL'));return
    end
    local attempt={watch=watch==true,web=base==web_relay,previous=previous}
    opening=attempt;repaint()
    local function create(local_base,peer)
        request(local_base..prefix..'/rooms','POST',{},function(code,data)
            if code~=201 or type(data)~='table' or not token(data.room) or not token(data.host) or not token(data.guest) then
                local reason=code==429 and 'Too many rooms started. Try again in a minute.'
                    or code==503 and 'Relay full. Try again later.'
                    or base and 'Could not reach the room relay' or 'Could not start Jam'
                open_failed(attempt,'ルームを開始できません',reason);return
            end
            local url=local_base..prefix..'/'..data.room..'/'
            local long=peer and (invite_prefix..peer.ticket..'.'..data.room..'.'..data.guest) or url..data.guest
            local invite=type(data.invite)=='string' and data.invite:match('^KJ2%-[%w_-]+$') and data.invite or long
            if local_base==web_relay and token(data.web) and #data.web==22 then
                invite=web_relay..'/#'..data.web
            end
            local function activate(result)
                if opening~=attempt or room~=previous or previous and previous.watch~=watch or result~=200 then
                    if base then request(url..data.host..'/close','POST',{},function() end) end
                    open_failed(attempt,'ルームを開始できません',result==503 and 'Video rooms are full. Try again later.' or 'Could not start the web room')
                    return
                end
                opening=nil
                if previous then X.jam_leave() end
                join({id=data.room,role='host',url=url..data.host,share_key=data.guest,invite=invite,transport=attempt.transport,
                    interactive=false,revision=0,epoch=0,ack=0,watch=watch,allow_direct=peer~=nil,accept_pcm=data.accept_pcm==true})
                if previous then
                    X.jam_open(watch)
                    toast(X.language_text('ウェブに切替済み。新しい招待をコピーしてください','Web room ready. Copy the new invite.'))
                end
            end
            -- Reserve capacity before ending an existing Iroh session. Video
            -- rooms have a separate limit checked on the first state update.
            if attempt.web and (watch or previous) and opening==attempt then
                request(url..data.host..'/state','POST',{revision=1,epoch='',status='waiting',
                    interactive=false,queue={},media_kind=watch and 'video' or nil},activate)
            else activate(200) end
        end)
    end
    if base then create(base) else open_transport(attempt,'host',nil,create) end
end

function X.jam_join(invite,watch)
    if room or opening then return end
    local text=tostring(invite or ''):match('^%s*(.-)%s*$')
    local addr,room_id,key=text:match('^(.-)/#join=([%w_-]+)/([%w_-]+)$')
    if addr==web_relay then text=web_relay..prefix..'/'..room_id..'/'..key end
    local ticket,id,guest=text:match('^kairo%-jam:v1:([a-z0-9]+)%.([%w_%-]+)%.([%w_%-]+)$')
    local short=text:match('^KJ2%-[%w_-]+$') and #text>=70 and #text<=100
    local base
    local web=text:match('^https://relay%.wound%.jp%.net/#([%w_-]+)$')
    if web and #web==22 then
        base,id,guest=web_relay,'web',web
    elseif not short and not ticket then
        base,id,guest=text:match('^(.-)/api/jams/([%w_%-]+)/([%w_%-]+)$');base=base_url(base)
    end
    local web_link=base==web_relay and id=='web' and web and #web==22
    if not short and not web_link and (not (base or valid_ticket(ticket)) or not token(id) or not token(guest)) then
        toast(X.language_text('招待リンクを確認してください',watch and 'Check the room invite link' or 'Check the Jam invite link'));return
    end
    local attempt={watch=watch==true,web=base==web_relay}
    opening=attempt;repaint()
    listener_serial=listener_serial+1
    local listener=string.format('member-%d-%d-%d',utils.getpid(),os.time(),listener_serial)
    local function connect(local_base,peer)
        if short then
            id,guest=peer.room,peer.guest
            if not token(id) or not token(guest) then
                open_failed(attempt,'ジャムに参加できません','Could not join Jam');return
            end
        end
        local listener_id=peer and token(peer.listener) and peer.listener or listener
        local url=local_base..prefix..'/'..id..'/'..guest
        local deadline=mp.get_time()+((short or ticket) and 20 or 0)
        local function verify()
            if opening~=attempt then return end
            request(url..'/state','GET',nil,function(code,state)
                if opening~=attempt then return end
                if code~=200 or type(state)~='table' or type(state.queue)~='table' then
                    if attempt.web and code==404 then
                        open_failed(attempt,'ルームが終了したか、招待が無効です','The room has ended or the invite is invalid.')
                    elseif attempt.web and code==429 then
                        open_failed(attempt,'しばらくしてから再試行してください','Too many requests. Try again in a minute.')
                    elseif attempt.web then
                        open_failed(attempt,'ウェブルームに接続できません','Could not connect to the web room')
                    elseif code~=404 and mp.get_time()<deadline then mp.add_timeout(.65,verify)
                    else open_failed(attempt,'ジャムに参加できません','Could not join Jam') end
                    return
                end
                opening=nil
                if not idle() and not gb('pause',false) then
                    mp.set_property_bool('pause',true)
                    toast(X.language_text('ローカル再生を一時停止しました','Local playback paused'))
                end
                local volume_path=attempt.transport and (attempt.transport.stem..'.volume')
                    or path('~~/.kairo-jam-'..listener..'.volume')
                join({id=id,role='guest',url=url,transport=attempt.transport,volume_path=volume_path,listener_id=listener_id,
                    retry_listen=0,state=state,watch=state.media_kind=='video'})
            end,listener_id)
        end
        verify()
    end
    if short or ticket then open_transport(attempt,'guest',short and text or ticket,connect) else connect(base) end
end

function X.jam_room() return room,opening~=nil,opening and opening.watch==true end

function X.jam_quality_changed()
    if room and room.role=='host' and room.watch then room.seek=true;room.next_poll=0 end
end

switch_media=function(r,automatic)
    if not r or r.role~='host' then return end
    if r.live_reload or r.offer_job or r.resolving or r.taking_offer then toast('Please wait');return end
    cancel_probe(r)
    stop_encoder(r)
    discard_copy_job(r,'copy_upload')
    if r.watch then
        X.watch_source_cancel()
        if X.jam_layout_stop then X.jam_layout_stop(r) end
        X.watch_sync_stop(r)
    end
    r.video_invite=nil;r.video_generation=(r.video_generation or 0)+1
    r.watch=not r.watch
    r.waiting_video_id=r.watch and X.audio_only and mp.get_property_number('playlist/'..gn('playlist-pos',-1)..'/id') or nil
    r.guest_videos=false;r.interactive=false;r.original_only=nil;r.queue_signature=nil
    r.track=nil;r.path=nil;r.source=nil;r.direct_url=nil;r.stream_item=nil
    if X.share_room_started then X.share_room_started(r) end
    r.next_poll=0;r.seek=true;r.seek_ready_at=nil;r.playback=nil;r.live_paused=nil
    if r.watch then X.watch_sync_start(r) end
    X.activity_log(r.watch and 'Watch Together' or 'Jams','Room mode changed',
        automatic and 'Host opened a music track' or 'Host switched modes')
    if not automatic or mode=='watch-together' then X.jam_open(r.watch) end
    if automatic then toast(X.language_text('音楽ジャムに切り替えました','Switched to music Jam')) end
    repaint()
    return true
end

function X.jam_switch_media()
    return switch_media(room,false)
end

function X.jam_offer_video(r,code)
    if room~=r or not r.watch or not r.state.guest_videos then return end
    request(r.url..'/queue','POST',{action='local_video',video=code,revision=r.state.revision},function(status)
        if room==r then toast(status==202 and 'Sent to host' or 'Queue changed, try again') end
    end)
end
function X.jam_queue_saved(r,file,generation)
    if room==r and r.watch and r.role=='host' and r.guest_videos and generation==r.video_generation
        and gn('playlist-count',0)<MAX_QUEUE then
        mp.commandv('loadfile',file,'append');r.next_poll=0
    end
end
function X.jam_add_video()
    local r=room
    if not r or not r.watch or r.role~='guest' or not r.state.guest_videos then return end
    X.text_input(X.language_text('YouTube リンクを貼り付け','Paste YouTube link'),'',function(value)
        if r~=room or not r.watch or not r.state.guest_videos then return end
        local link=tostring(value or ''):match('^%s*(.-)%s*$'):gsub('^https://www%.','https://'):gsub('^https://m%.','https://')
        local base=link:match('^[^&#]+') or ''
        local id=base:match('^https://youtube%.com/watch%?v=([%w_-]+)$')
            or base:match('^https://youtu%.be/([%w_-]+)%??.*$')
            or base:match('^https://youtube%.com/shorts/([%w_-]+)%??.*$')
        if not id or #id~=11 then toast('Invalid YouTube link');return end
        request(r.url..'/queue','POST',{action='youtube',video=id,revision=r.state.revision},function(code)
            if room~=r then return end
            toast(code==202 and 'Sent to host' or 'Queue changed, try again')
            r.next_poll=0
        end)
    end)
end

function X.jam_toggle_queue()
    if not room or room.watch or room.role~='host' then return end
    room.interactive=not room.interactive
    room.next_poll=0
    repaint()
end

function X.jam_can_control(r)
    return r and not r.watch and r.role=='guest' and not r.offline and r.state.interactive and r.state.playback_controls
        and (r.state.status=='playing' or r.state.status=='paused' or r.state.status=='buffering')
        and r.state.track~=nil
end

function X.jam_control(action,seconds)
    local r=room
    if not X.jam_can_control(r) then return end
    if r.editing then
        r.pending_control={action=action,seconds=seconds,id=r.state.track.id};return
    end
    local state=r.state
    if action=='toggle' then action=state.status=='paused' and 'play' or 'pause' end
    if not playback_actions[action] then return end
    local position
    if action=='seek' then
        if type(seconds)~='number' or not state.track.duration or state.track.duration<=0
            or state.track.can_seek==false or state.track.live==true then return end
        position=math.floor(clamp(seconds*1000,0,state.track.duration)+.5)
    end
    X.jam_queue(action,state.track.id,position)
end

function X.jam_queue(action,id,position,before)
    local r=room
    if not r or r.watch or r.role~='guest' or r.offline or not r.state.interactive or r.editing then return end
    r.editing=true
    request(r.url..'/queue','POST',{action=action,id=id,revision=r.state.revision,position=position,before=before},function(code)
        if room~=r then return end
        r.editing=false
        r.next_poll=0
        if playback_actions[action] then
            if code==409 and not r.pending_control then
                r.pending_control={action=action,seconds=position and position/1000,id=id}
            end
            if code~=202 and code~=409 then toast(X.language_text('再生操作を送信できませんでした','Could not send playback control')) end
        else
            toast(code==202 and X.language_text('キューの変更を送信しました','Queue change sent')
                or X.language_text('キューが変更されました。もう一度お試しください','Queue changed. Try again.'))
        end
        repaint()
    end)
end

function X.jam_leave(restore)
    if not room then return end
    local r=room
    if opening and opening.previous==r then stop_opening() end
    local hosting=r.role=='host'
    finish(r,hosting,restore)
    if hosting then
        request(r.url..'/close','POST',{},function()
            -- Let a listener see the closed room before disconnecting Iroh.
            mp.add_timeout(2,function() stop_transport(r.transport) end)
        end)
    end
end

mp.register_event('seek',function()
    if room and room.role=='host' then
        room.seek=true;room.seek_ready_at=mp.get_time()+(room.watch and .09 or 0)
    end
end)
mp.observe_property('volume','number',sync_guest_volume)
mp.observe_property('mute','bool',sync_guest_volume)
mp.observe_property('pause','bool',function(_,paused)
    if paused==false and room and room.role=='guest' and not room.native_watch and not room.native_music and not idle() then X.jam_leave() end
end)
mp.register_event('start-file',function()
    if room and room.role=='guest' then
        if not (room.native_watch or room.native_music) or not X.watch_playback_start() then X.jam_leave(false) end
    end
    if room and room.role=='host' then room.resolving=nil;room.seek=true end
end)
mp.register_event('file-loaded',function()
    local r=room
    local reload=r and r.live_reload
    if not reload then return end
    mp.add_timeout(0,function()
        if room~=r or r.live_reload~=reload then return end
        r.live_reload=nil;r.seek=true;r.next_poll=0
        local id=mp.get_property_number('playlist/'..gn('playlist-pos',-1)..'/id')
        if id~=reload.id or X.watch_source_identity(gp('path'))~=X.watch_source_identity(reload.path) then return end
        if mode=='clean' or mode=='music' then
            X.ui_stack=reload.stack
            set_mode(reload.view,true)
        end
    end)
end)
mp.register_event('end-file',function()
    -- Ordinary playback has no room files to retire. Avoid materializing
    -- the entire mpv playlist on every track change.
    if not next(shared_files) then return end
    mp.add_timeout(.25,function()
        local pending=false
        for _,entry in pairs(shared_files) do
            if not entry.owner then pending=true;break end
        end
        if not pending then return end
        local current=gp('path')
        local active=not idle() and current and X.key(current)
        local pl=mp.get_property_native('playlist') or {}
        for i=#pl,1,-1 do
            local key=X.key(pl[i].filename)
            if key~=active and shared_files[key] and not shared_files[key].owner then mp.commandv('playlist-remove',i-1) end
        end
        for key,entry in pairs(shared_files) do if not entry.owner and key~=active then remove_shared(key) end end
    end)
end)
mp.register_event('shutdown',function()
    stop_opening()
    X.jam_leave()
    for key in pairs(shared_files) do remove_shared(key) end
end)
