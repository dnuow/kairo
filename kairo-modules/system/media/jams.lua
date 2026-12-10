local win=package.config:sub(1,1)=='\\'
local prefix='/api/jams'
local option={relay=os.getenv('KAIRO_JAMS_RELAY') or ''}
require('mp.options').read_options(option,'kairo_jams')
local room,timer,opening
local transport_serial=0
local invite_prefix='kairo-jam:v1:'
local MAX_QUEUE=120
local PLAYER_OPTS={'--no-config','--no-terminal','--no-video','--force-window=no',
    '--ytdl=no','--tls-verify=yes','--network-timeout=8','--cache=yes',
    '--demuxer-lavf-format=hls','--demuxer-lavf-o=live_start_index=-2',
    '--cache-secs=2','--demuxer-readahead-secs=2'}

local function repaint()
    if mode=='jams' or mode=='jam-track' then dirty=true;X.wake('background') end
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
        callback(ok and result and result.status==0,result and result.stdout or '')
    end)
end

local function request(url,method,data,callback)
    local curl=win and 'curl.exe' or 'curl'
    local args={curl,'--disable','--silent','--globoff','--max-time','5','--connect-timeout','3',
        '--proto',url:match('^https:') and '=https' or '=http','--request',method,
        '--write-out','\n%{http_code}'}
    if method=='POST' or method=='PUT' then
        args[#args+1]='--header'
        args[#args+1]='Content-Type: '..(method=='PUT' and 'application/octet-stream' or 'application/json')
        args[#args+1]='--data-binary'
        args[#args+1]=method=='PUT' and '@'..data or assert(utils.format_json(data or {}))
    end
    args[#args+1]=url
    start_job(args,function(ok,output)
        local payload,code=output:match('^(.*)\n(%d%d%d)$')
        callback(ok and tonumber(code) or 0,payload and utils.parse_json(payload) or nil)
    end)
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

local function open_failed(attempt,j,e)
    if opening~=attempt then return end
    stop_opening()
    toast(X.language_text(j,e))
end

local function valid_ticket(ticket)
    return type(ticket)=='string' and #ticket>=33 and #ticket<=2048 and ticket:match('^endpoint[a-z0-9]+$')
end

local function open_transport(attempt,role,ticket,ready)
    local helper=path('~~/kairo-modules/system/assets/'..
        (win and 'kairo-jams-peer.exe' or 'kairo-jams-peer'))
    if not utils.file_info(helper) then
        open_failed(attempt,'ジャムの通信機能が見つかりません','Jams transport is missing')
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
    local t={stem=stem}
    attempt.transport=t
    t.job=start_job(args,function()
        t.job=nil
        if t.watch then t.watch:kill();t.watch=nil end
        os.remove(status);os.remove(stem..'.stop')
        if opening==attempt then
            open_failed(attempt,'ジャムの接続を開始できません','Could not start the Jam connection')
        elseif room and room.transport==t then
            X.jam_leave()
            toast(X.language_text('ジャムの接続が終了しました','Jam connection ended'))
        end
    end)
    local deadline=mp.get_time()+24
    t.watch=mp.add_periodic_timer(.15,function()
        if utils.file_info(status) then
            local data=read(status)
            os.remove(status)
            t.watch:kill();t.watch=nil
            local port=data.port
            if type(port)=='number' and port==math.floor(port) and port>=1024 and port<=65535
                and (role=='guest' or valid_ticket(data.ticket)) then
                ready('http://127.0.0.1:'..port,data.ticket)
            else open_failed(attempt,'ジャムの接続を開始できません','Could not start the Jam connection') end
        elseif mp.get_time()>=deadline then
            open_failed(attempt,'ジャムの接続を開始できません','Could not start the Jam connection')
        end
    end)
end

function X.jam_cancel() stop_opening() end

local function cleanup_spool(e)
    for _,name in ipairs(utils.readdir(e.dir,'files') or {}) do
        if name:sub(1,#e.stem)==e.stem then os.remove(utils.join_path(e.dir,name)) end
    end
end

local function stop_encoder(r)
    local e=r.encoder
    if not e then return end
    r.encoder=nil
    if e.job then mp.abort_async_command(e.job) else cleanup_spool(e) end
end

local function stop_listener(r)
    if r.listener then
        local listener=r.listener
        r.listener=nil
        mp.abort_async_command(listener)
    end
end

local function finish(r,keep_transport)
    if room~=r then return end
    room=nil
    if timer then timer:kill();timer=nil end
    stop_encoder(r)
    stop_listener(r)
    if not keep_transport then stop_transport(r.transport) end
    repaint()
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

local function snapshot(r)
    local pl=mp.get_property_native('playlist') or {}
    local pos=gn('playlist-pos',-1)+1
    local first=math.max(1,pos-math.floor(MAX_QUEUE/4))
    local queue,paths,indices={}, {}, {}
    for i=first,math.min(#pl,first+MAX_QUEUE-1) do
        local item=pl[i]
        local p=local_audio(item.filename)
        if item.id then
            paths[item.id]=p
            indices[item.id]=i
            queue[#queue+1]={id=item.id,title=p and X.queue_track_title(item) or '—',
                place=not p and 'unavailable' or i==pos and 'current' or i<pos and 'past' or 'next'}
        end
    end
    local current=pl[pos]
    local audio=current and local_audio(gp('path'),true)
    local state='waiting'
    if current and X.media_loaded then
        if not audio or not X.audio_only or gn('speed',1)~=1 then state='unsupported'
        elseif gb('pause',false) then state='paused'
        elseif not gb('seeking',false) then state='playing' end
    end
    local signature=utils.format_json({queue=queue,interactive=r.interactive})
    if signature~=r.queue_signature then
        r.queue_signature=signature
        r.revision=r.revision+1
    end
    return state,audio,current and current.id,queue,paths,indices,pl,pos
end

local function apply_guest(r,command)
    if type(command)~='table' or type(command.sequence)~='number' or command.sequence<=r.ack then return end
    r.ack=command.sequence
    local _,_,_,_,paths,indices,pl,pos=snapshot(r)
    local i=indices[command.id]
    if not r.interactive or not i or command.revision~=r.revision or not local_audio(paths[command.id],true) then return end
    if command.action=='add' and #pl<MAX_QUEUE then
        mp.commandv('loadfile',paths[command.id],'append')
    elseif command.action=='up' and i>pos+1 then
        mp.commandv('playlist-move',i-1,i-2)
    elseif command.action=='down' and i>pos and i<#pl then
        mp.commandv('playlist-move',i-1,i+1)
    end
end

local function begin_encoder(r,p)
    local asset=read(path('~~/kairo-runtime.json'))
    local dir=os.getenv(win and 'TEMP' or 'TMPDIR') or (win and path('~~/') or '/tmp')
    -- Each encoder owns just its prefix. Use a literal filename prefix for
    -- cleanup and a separate numeric format for FFmpeg's segment suffix.
    local stem='kairo-jam-'..tostring(utils.getpid())..'-'..r.id..'-'..tostring(r.epoch)..'-'
    local e={dir=dir,stem=stem,sent={},upload=false}
    r.encoder=e
    local args={asset.ffmpeg or (win and 'ffmpeg.exe' or 'ffmpeg'),'-nostdin','-hide_banner','-loglevel','error','-y',
        '-protocol_whitelist','file','-re','-ss',string.format('%.3f',gn('time-pos',0)),
        '-i',p,'-map','0:a:0','-vn','-sn','-dn','-map_metadata','-1',
        '-c:a','aac','-b:a','128k','-ac','2','-ar','48000','-f','hls','-hls_time','1',
        '-hls_list_size','4','-hls_flags','temp_file+omit_endlist+delete_segments',
        '-hls_segment_filename',utils.join_path(dir,stem..'s%08d.ts'),utils.join_path(dir,stem..'live.m3u8')}
    e.job=start_job(args,function(ok)
        e.job=nil
        if room~=r or r.encoder~=e then cleanup_spool(e)
        elseif not ok then
            r.encoder_error=true
            stop_encoder(r)
            repaint()
        end
    end)
end

local function spool_read(e,name,limit)
    local f=io.open(utils.join_path(e.dir,e.stem..name),'rb')
    if not f then return end
    local data=f:read(limit+1)
    f:close()
    if data and #data<=limit then return data end
end

local function upload_next(r)
    local e=r.encoder
    if not e or e.upload then return end
    local list=spool_read(e,'live.m3u8',4096)
    if not list then return end
    list=list:gsub(e.stem:gsub('(%W)','%%%1'),'')
    if list==e.sent_list then return end
    local root=r.url..'/audio/'..r.epoch..'/'
    local function send(name,data,done)
        e.upload=true
        request(root..name,'PUT',data,function(code)
            e.upload=false
            if room~=r or r.encoder~=e then return end
            if code==200 then done() end
        end)
    end
    for name in list:gmatch('(s%d%d%d%d%d%d%d%d%.ts)[\r\n]') do
        if not e.sent[name] then
            local segment=utils.join_path(e.dir,e.stem..name)
            if utils.file_info(segment) then send(name,segment,function() e.sent[name]=true;upload_next(r) end) end
            return
        end
    end
    local manifest=utils.join_path(e.dir,e.stem..'upload.m3u8')
    local f=io.open(manifest,'wb')
    if not f then return end
    local written=f:write(list)
    f:close()
    if not written then return end
    send('live.m3u8',manifest,function()
        e.sent_list=list
        -- Track only files in the current manifest.
        for name in pairs(e.sent) do if not list:find(name,1,true) then e.sent[name]=nil end end
    end)
end

local function host_tick(r)
    local status,p,id,queue=snapshot(r)
    local reset=status~=r.playback or id~=r.track or p~=r.path or r.seek
    if reset then
        r.track,r.path,r.playback,r.seek=id,p,status,false
        stop_encoder(r)
        r.encoder_error=false
        r.epoch=r.epoch+1
    end
    r.state={status=r.encoder_error and 'unsupported' or status,epoch=status=='playing' and tostring(r.epoch) or '',
        revision=r.revision,interactive=r.interactive,queue=queue,ack=r.ack}
    upload_next(r)
    if r.polling or mp.get_time()<r.next_poll then return end
    r.polling=true
    local epoch=r.epoch
    request(r.url..'/state','POST',r.state,function(code,result)
        if room~=r then return end
        r.polling=false
        r.next_poll=mp.get_time()+.65
        if code==404 then finish(r);toast(X.language_text('ジャムが終了しました','Jam ended'));return end
        r.offline=code~=200
        if r.offline then
            if r.encoder then stop_encoder(r) end
            r.seek=true
        else
            if epoch==r.epoch and status=='playing' and not r.encoder and not r.encoder_error and not r.seek then begin_encoder(r,p) end
            local command=result and type(result.commands)=='table' and result.commands[1]
            if command then apply_guest(r,command) end
        end
        repaint()
    end)
end

local function listen(r,epoch)
    stop_listener(r)
    local runtime=read(path('~~/kairo-runtime.json'))
    local args={runtime.mpv or (win and 'mpv.exe' or 'mpv')}
    for _,value in ipairs(PLAYER_OPTS) do args[#args+1]=value end
    args[#args+1]='--audio-device='..gp('audio-device','auto')
    args[#args+1]='--volume='..r.volume
    args[#args+1]='--'
    args[#args+1]=r.url..'/audio/'..epoch..'/live.m3u8'
    r.listen_epoch=epoch
    local job
    job=start_job(args,function()
        if room~=r or r.listener~=job then return end
        r.listener=nil
        r.retry_listen=mp.get_time()+1
        repaint()
    end)
    r.listener=job
end

local function guest_tick(r)
    if r.polling or mp.get_time()<r.next_poll then return end
    r.polling=true
    request(r.url..'/state','GET',nil,function(code,state)
        if room~=r then return end
        r.polling=false
        r.next_poll=mp.get_time()+.65
        if code==404 then finish(r);toast(X.language_text('ジャムが終了しました','Jam ended'));return end
        r.offline=code~=200 or type(state)~='table' or type(state.queue)~='table'
        if r.offline then
            stop_listener(r)
            r.offline_since=r.offline_since or mp.get_time()
            if mp.get_time()-r.offline_since>90 then
                finish(r);toast(X.language_text('ジャムの接続がタイムアウトしました','Jam connection timed out'));return
            end
        else
            r.offline_since=nil
            r.state=state
            local epoch=state.epoch
            if state.status=='playing' and type(epoch)=='string' and epoch:match('^[1-9]%d*$') then
                if r.listen_epoch~=epoch or not r.listener and mp.get_time()>r.retry_listen then listen(r,epoch) end
            else stop_listener(r) end
        end
        repaint()
    end)
end

local function join(r)
    room=r
    r.next_poll=0
    local tick=r.role=='host' and host_tick or guest_tick
    timer=mp.add_periodic_timer(.24,function() if room==r then tick(r) end end)
    tick(r)
    repaint()
end

function X.jam_start(relay)
    if room or opening then return end
    local override=relay or option.relay
    local base=base_url(override)
    if override~='' and not base then
        toast(X.language_text('HTTPS リレー URL が必要です','Enter an HTTPS relay URL'));return
    end
    local attempt={}
    opening=attempt;repaint()
    local function create(local_base,ticket)
        request(local_base..prefix..'/rooms','POST',{},function(code,data)
            if opening~=attempt then return end
            if code~=201 or type(data)~='table' or not token(data.room) or not token(data.host) or not token(data.guest) then
                open_failed(attempt,'ジャムを開始できません','Could not start Jam');return
            end
            local url=local_base..prefix..'/'..data.room..'/'
            local invite=ticket and (invite_prefix..ticket..'.'..data.room..'.'..data.guest) or url..data.guest
            opening=nil
            join({id=data.room,role='host',url=url..data.host,invite=invite,transport=attempt.transport,
                interactive=false,revision=0,epoch=0,ack=0})
        end)
    end
    if base then create(base) else open_transport(attempt,'host',nil,create) end
end

function X.jam_join(invite)
    if room or opening then return end
    local text=tostring(invite or ''):match('^%s*(.-)%s*$')
    local ticket,id,guest=text:match('^kairo%-jam:v1:([a-z0-9]+)%.([%w_%-]+)%.([%w_%-]+)$')
    local base
    if not ticket then base,id,guest=text:match('^(.-)/api/jams/([%w_%-]+)/([%w_%-]+)$');base=base_url(base) end
    if not (base or valid_ticket(ticket)) or not token(id) or not token(guest) then
        toast(X.language_text('招待リンクを確認してください','Check the Jam invite link'));return
    end
    local attempt={}
    opening=attempt;repaint()
    local function connect(local_base)
        local url=local_base..prefix..'/'..id..'/'..guest
        local deadline=mp.get_time()+(ticket and 20 or 0)
        local function verify()
            if opening~=attempt then return end
            request(url..'/state','GET',nil,function(code,state)
                if opening~=attempt then return end
                if code~=200 or type(state)~='table' or type(state.queue)~='table' then
                    if code~=404 and mp.get_time()<deadline then mp.add_timeout(.65,verify)
                    else open_failed(attempt,'ジャムに参加できません','Could not join Jam') end
                    return
                end
                opening=nil
                if not idle() and not gb('pause',false) then
                    mp.set_property_bool('pause',true)
                    toast(X.language_text('ローカル再生を一時停止しました','Local playback paused'))
                end
                join({id=id,role='guest',url=url,transport=attempt.transport,volume=gn('volume',70),
                    retry_listen=0,state=state})
            end)
        end
        verify()
    end
    if ticket then open_transport(attempt,'guest',ticket,connect) else connect(base) end
end

function X.jam_room() return room,opening~=nil end

function X.jam_toggle_queue()
    if not room or room.role~='host' then return end
    room.interactive=not room.interactive
    room.next_poll=0
    repaint()
end

function X.jam_queue(action,id)
    local r=room
    if not r or r.role~='guest' or r.offline or not r.state.interactive or r.editing then return end
    r.editing=true
    request(r.url..'/queue','POST',{action=action,id=id,revision=r.state.revision},function(code)
        if room~=r then return end
        r.editing=false
        r.next_poll=0
        toast(code==202 and X.language_text('キューの変更を送信しました','Queue change sent')
            or X.language_text('キューが変更されました。もう一度お試しください','Queue changed. Try again.'))
        repaint()
    end)
end

function X.jam_leave()
    if not room then return end
    local r=room
    local hosting=r.role=='host'
    finish(r,hosting)
    if hosting then
        request(r.url..'/close','POST',{},function()
            -- Let a listener see the closed room before disconnecting Iroh.
            mp.add_timeout(2,function() stop_transport(r.transport) end)
        end)
    end
end

mp.register_event('seek',function() if room and room.role=='host' then room.seek=true end end)
mp.observe_property('pause','bool',function(_,paused)
    if paused==false and room and room.role=='guest' and not idle() then X.jam_leave() end
end)
mp.register_event('start-file',function()
    if room and room.role=='guest' then X.jam_leave() end
end)
mp.register_event('shutdown',function()
    stop_opening()
    X.jam_leave()
end)
