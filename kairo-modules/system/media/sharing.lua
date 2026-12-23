-- Only local UI actions write the helper's control file. The network endpoint
-- exposes opaque IDs, basenames and verified media blocks, never these paths.
local win=package.config:sub(1,1)=='\\'
local settings_path=path('~~/kairo-sharing.json')
local options=read(settings_path) or {}
local outgoing,incoming,view,serial,poll,reconnect
local sessions={}
local pending_imports={}
local cached_rows
local function refresh()
    cached_rows=nil
    dirty=true
    if X.wake then X.wake('background') end
end
local function ui(text)
    return X.ui_text and X.ui_text(text) or text
end
-- Expand after localization so both halves of a bilingual label get the value.
local function metric(template,value)
    return (ui(template):gsub('%%s',tostring(value)))
end
local function storage(required,free)
    return metric('%s needed',required)..'  ·  '..metric('%s free',free)
end
local function size(n)
    n=tonumber(n) or 0
    if n>=1073741824 then return string.format('%.2f GiB',n/1073741824) end
    if n>=1048576 then return string.format('%.1f MiB',n/1048576) end
    return string.format('%.0f KiB',n/1024)
end
X.share_size=size

-- An active receiver already measures free bytes. On the idle sharing
-- screen request one asynchronous sample per destination every 30 seconds.
local space_cache={}
local function folder_space(folder)
    if not folder or not mp.get_time then return end
    local now=mp.get_time()
    if space_cache.folder==folder and now<space_cache.expires then return space_cache.value and metric('%s free',space_cache.value) end
    local sample={folder=folder,expires=now+30}
    space_cache=sample
    local function finish(bytes)
        if space_cache~=sample or X.quitting or not bytes then return end
        sample.value=size(bytes)
        if mode:match('^sharing') then refresh() end
    end
    if win then
        local drive=folder:match('^(%a:)[/\\]')
        if drive then
            X.ps("[IO.DriveInfo]::new('"..drive.."').AvailableFreeSpace",function(ok,out)
                if ok then finish(tonumber(out)) end
            end)
        end
    elseif folder:sub(1,1)=='/' then
        mp.command_native_async({name='subprocess',args={'df','-Pk',folder},capture_stdout=true,
            capture_stderr=true,playback_only=false},function(ok,res)
                if not ok or not res or res.status~=0 then return end
                local kb=tonumber((res.stdout or ''):match('%s(%d+)%s+%d+%%'))
                if kb then finish(kb*1024) end
            end)
    end
end
function X.sharing_active()
    return next(sessions)~=nil
end
function X.transfer_diagnostics()
    local lines={}
    for _,s in pairs(sessions) do
        local data=s.data or {}
        local speed=tonumber(data.speed) or 0
        for _,job in ipairs(data.jobs or {}) do
            local meter=s.meters and s.meters[job.id]
            if job.status=='Downloading' and data.message~='Reconnecting' and not (meter and meter.stalled) then
                speed=speed+(job.speed or 0)
            end
        end
        local latency=tonumber(data.latency)
        if not s.room or (data.count or 0)>0 or speed>0 or next(data.jobs or {}) then
            local parts={ui(s.host and 'Upload' or 'Download')}
            local route=data.route or (s.room and s.room.selected_route)
            if route then parts[#parts+1]=ui(route) end
            if latency then parts[#parts+1]=latency..' ms' end
            parts[#parts+1]=size(speed)..'/s'
            if s.host then parts[#parts+1]=metric('%s sent',size(data.sent)) end
            lines[#lines+1]=table.concat(parts,'  ·  ')
        end
    end
    return lines
end
local function summary(count,total)
    return metric(count==1 and '%s file' or '%s files',count)..'  ·  '..size(total)
end
local function send(s)
    if not s or not s.stem then return end
    s.config.limit=options.limit or 0;s.config.current=s.current
    if not s.host and not s.room then s.config.destination=options.folder end
    local p=s.stem..'.share'
    local f=io.open(p..'.new','wb')
    local data=utils.format_json(s.config)
    local ok=f and data and f:write(data)
    if f then ok=f:close() and ok end
    if ok then
        os.remove(p)
        ok=os.rename(p..'.new',p)
    end
    if not ok then toast('Could not update sharing controls') end
    refresh()
    return ok
end
local function stop(s)
    if not s then return end
    if not s.room then
        local f=io.open(s.stem..'.stop','wb')
        if f then f:close() end
    else
        s.config={key=s.config.key}
        send(s)
        s.room.original=nil;s.room.original_wait=nil
        s.room.sharing=nil
    end
    sessions[s.stem]=nil
    if outgoing==s then outgoing=nil end
    if incoming==s then incoming=nil end
    if view==s then view=nil end
    if X.share_visible then X.share_visible[s]=nil end
    refresh()
end
local function close_remote(s,message)
    local active=view==s and mode:match('^sharing%-') and mode~='sharing-settings'
    if not s.host and not s.room and message:match('^Sender unreachable') then
        reconnect=s.invite
    end
    if X.activity_log then X.activity_log('Media Sharing',message) end
    stop(s)
    if active then
        while #X.ui_stack>0 and X.ui_stack[#X.ui_stack].mode:match('^sharing%-') do
            table.remove(X.ui_stack)
        end
        if #X.ui_stack>0 then back() else X.share_open() end
    end
    toast(message)
end
local video_types={mp4=true,mkv=true,webm=true,mov=true,avi=true,m4v=true,ts=true,mpeg=true,mpg=true,flv=true,m2ts=true}
local function video_file(name)
    return type(name)=='string' and video_types[name:lower():match('%.(%w+)$')]
end
local function notify(message)
    toast(ui(message))
    if X.activity_log then X.activity_log('Media Sharing',message) end
end
local function publish_room(s,paths,track,automatic)
    local old=s.config
    local current=s.current
    s.config={key=old.key,paths=paths,track=track or 0}
    s.current=paths and 1 or 0
    if not send(s) then s.config=old;s.current=current;return end
    s.indexing=nil
    s.automatic=automatic
    s.room_notice=nil
    s.revoking=not paths and mp.get_time()+5 or nil
    s.pending=paths and mp.get_time()+5 or nil
    s.raw=nil
    if not automatic and paths then notify('Preparing originals…') end
    return true
end
local function local_original(r)
    local file=r.path
    if not file or X.cd_tags and X.cd_tags(file) or not r.state or not r.state.track or file:match('^%a[%w+.-]*://')
        or (r.stem and file:find(r.stem,1,true)) or (X.jam_shared_title and X.jam_shared_title(file)) then return end
    return file,r.state.track.id
end
local function policy(r)
    if r.role=='guest' then return 'guest_music' end
    return r.watch and 'host_video' or 'host_music'
end
-- A Library album can be inferred from the containing folder. For automatic
-- offers require actual album tags or a Library override on every extra file.
local function tagged(file)
    local key=X.key(file)
    local lib=X.library or {}
    for _,source in ipairs({lib.overrides or {},lib.media or {}}) do
        local album=source[key] and source[key].album
        if type(album)=='string' and album:find('%S') then return true end
    end
    return false
end
local function album_files(file,automatic)
    local files={file}
    local album=X.library_album_for_track(file)
    if not album or not album.members then return files,'Album unavailable' end
    local function path_key(p) return (X.key(absolute(p)):gsub('/%./','/')) end
    local key=path_key(file)
    local seen={[key]=true}
    local matched=false
    for _,p in ipairs(album.members) do
        if not p:match('^%a[%w+.-]*://') then
            local candidate=path_key(p)
            if candidate==key then matched=not automatic or tagged(p)
            elseif not seen[candidate] and (not automatic or tagged(p)) then
                if #files>=1000 then return {file},'Too many files' end
                files[#files+1]=p;seen[candidate]=true
            end
        end
    end
    if not matched or #files==1 then return {file},'No other tracks in this album' end
    return files
end
local function automatic_key(r)
    if not r.watch then
        local key=r.role=='host' and 'host_albums' or 'guest_albums'
        if options[key]==true then return key end
    end
    return policy(r)
end
local function offer_album(s,file,id,automatic)
    local r=s.room
    local request={file=file,id=id,automatic=automatic}
    s.indexing=request;refresh()
    X.index_records(function()
        if s.indexing~=request then return end
        s.indexing=nil;refresh()
        if r~=X.jam_room() or s~=r.sharing or r.watch then return end
        local current,track=local_original(r)
        if current~=file or track~=id then
            if not automatic then notify('Queue changed, try again') end
            return
        end
        if automatic and (not options.host_albums or r.downloads_paused or s.skipped==id) then return end
        local files,reason=album_files(file,automatic)
        if reason and not automatic then notify(reason);return end
        if publish_room(s,files,id,automatic) then
            r.downloads_paused=nil;s.skipped=nil
        end
    end)
end
local function follow(s)
    local r=s.room
    local file,id=local_original(r)
    if s.watch~=r.watch then
        s.watch=r.watch;s.indexing=nil;s.skipped=nil
        if s.config.paths then publish_room(s,nil,nil,true) end
    end
    if s.indexing and (s.indexing.id~=id or s.indexing.file~=file) then s.indexing=nil;refresh() end
    local key=automatic_key(r)
    if not options[key] or r.downloads_paused or s.indexing then return end
    if not file or not id then
        if s.config.paths then publish_room(s,nil,nil,true) end
        return
    end
    if s.skipped==id then return end
    for _,path in ipairs(s.config.paths or {}) do if X.key(path)==X.key(file) then return end end
    if key=='host_albums' then
        -- Withdraw the previous album immediately, even if the index is busy.
        if s.config.paths and not publish_room(s,nil,nil,true) then return end
        offer_album(s,file,id,true)
    else publish_room(s,{file},id,true) end
end
local function load_status(s)
    if s.revoking and mp.get_time()>s.revoking then
        s.revoking=nil;s.room_notice='Could not update sharing controls'
        notify(s.room_notice);refresh()
    end
    if s.pending and mp.get_time()>s.pending then
        s.pending=nil
        if (s.data.count or 0)==0 then
            s.config.paths=nil;s.skipped=s.config.track
            s.room_notice='Could not share this file';send(s);notify(s.room_notice)
        else
            refresh()
        end
    end
    local file=io.open(s.stem..'.progress','rb')
    if not file then return end
    local bytes=file:read('*a');file:close()
    -- A completely idle transfer writes identical status bytes. Recheck
    -- only at the earliest outstanding deadline, without decoding again.
    local unchanged=s.raw==bytes
    if unchanged and (not s.check_stall or mp.get_time()<s.check_stall) then return end
    local data=unchanged and s.data or utils.parse_json(bytes)
    if type(data)~='table' then return end
    s.raw=bytes;s.data=data
    if X.activity_log and (data.route=='Direct' or data.route=='Relayed') and data.route~=s.logged_route then
        s.logged_route=data.route
        X.activity_log('Media Sharing','Sharing connection',data.route..' | '..(s.host and 'sender' or 'receiver'))
    end
    if s.revoking and data.count==0 then
        s.revoking=nil;s.room_notice='Sharing stopped'
        if not s.automatic then notify(s.room_notice) end
    end
    if s.pending and data.count and data.count>0 and data.count==#s.config.paths then
        s.pending=nil;notify('Originals available')
    end
    if s.video_sender and not s.sent_video and data.invite and data.count==1 then
        s.sent_video=true
        X.jam_offer_video(s.video_sender,(data.invite:gsub('^KJ2%-','KS1-')))
    end
    if s.video_receiver and data.files and #data.files>0 and
        (#data.files~=1 or not video_file(data.files[1].name)) then
        close_remote(s,'Select a video');return
    end
    if data.message=='Reconnecting' and not s.host and not s.room then
        s.reconnecting=true
    elseif s.reconnecting and data.message=='Connected' then
        s.reconnecting=nil;toast('Reconnected to sender')
        if X.activity_log then X.activity_log('Media Sharing','Reconnected to sender') end
    end
    if not s.host and not s.room then
        s.indices={}
        for i,file in ipairs(data.files or {}) do s.indices[file.id]=i end
    end
    local function progress(row)
        return math.floor((row.done or 0)/1024)..' of '..math.floor((row.size or 0)/1024)..' KiB | '..
            math.floor((row.speed or 0)/1024)..' KiB per second'..
            (data.route=='Direct' and ' | Direct' or data.route=='Relayed' and ' | Relayed' or '')..
            (tonumber(data.latency) and ' | '..math.floor(data.latency)..' ms' or '')..
            (tonumber(row.window) and ' | Window '..math.floor(row.window) or '')..
            (tonumber(data.limit) and data.limit>0 and ' | Limit '..size(data.limit)..'/s' or '')
    end
    s.check_stall=nil
    local saved_count,saved_message=0,nil
    for _,row in ipairs(data.jobs or {}) do
        local request=s.config.jobs and s.config.jobs[row.id]
        if request and X.activity_log then
            s.job_states=s.job_states or {}
            local previous=s.job_states[row.id]
            if row.status=='Downloading' and data.message~='Reconnecting' then
                local now=mp.get_time()
                s.meters=s.meters or {}
                local meter=s.meters[row.id]
                if not meter or previous~=row.status then
                    meter={at=now,done=row.done}
                    s.meters[row.id]=meter
                elseif meter.done~=row.done then
                    if meter.stalled then X.activity_log('Media Sharing','Download resumed',progress(row)) end
                    local speed=tonumber(row.speed) or 0
                    if speed>0 then meter.rate=meter.rate and meter.rate*.7+speed*.3 or speed end
                    meter.done,meter.at,meter.stalled=row.done,now,nil
                elseif not meter.stalled and now-meter.at>=10 then
                    meter.stalled=true;meter.rate=nil
                    X.activity_log('Media Sharing','No download progress for 10 seconds',progress(row),'warn')
                end
                if not meter.stalled then s.check_stall=math.min(s.check_stall or math.huge,meter.at+10) end
            elseif s.meters then s.meters[row.id]=nil end
            if previous~=row.status then
                s.job_states[row.id]=row.status
                if row.status=='Complete' then
                    X.activity_log('Media Sharing','Download complete',progress(row))
                elseif row.status=='Paused' or row.status=='Reconnecting' or row.status=='Downloading' then
                    X.activity_log('Media Sharing',row.status,progress(row),row.status=='Reconnecting' and 'warn' or 'info')
                end
            end
        end
        if request and request.last_error~=row.status and (row.status=='Not enough space' or row.status=='Cannot save file'
            or row.status=='Invalid media header' or row.status=='Integrity check failed' or row.status=='Share ended or changed') then
            request.last_error=row.status
            if X.activity_log then X.activity_log('Media Sharing',row.status,progress(row),'error') end
        end
        if request and row.status=='Not enough space' and not request.warned then
            request.warned=true
            if not s.warned then
                toast(row.required and (ui('Not enough space')..'  ·  '..storage(size(row.required),size(row.free))) or 'Not enough space')
                s.warned=true
            end
        end
        if request and row.path and not s.saved[row.id] then
            s.saved[row.id]=true
            if s.video_receiver and row.status=='Complete' and video_file(row.path) then
                X.jam_queue_saved(s.video_receiver,row.path,s.generation)
                s.video_complete=true
            end
            saved_count=saved_count+1
            if saved_count==1 then
                saved_message=ui(row.duplicate and 'Already saved' or 'Saved')..'  ·  '..X.basename(row.path)
            end
            if request.import then
                local dir=request.folder
                pending_imports[dir]=pending_imports[dir] or {}
                table.insert(pending_imports[dir],row.path)
            end
        end
        if request and request.track and s.room and s.room.watch and request.mode~='Save' then
            if row.url and row.url:match('^http://127%.0%.0%.1:%d+/%x+%.%w+$') then
                local started=not s.room.original or s.room.original.id~=row.id
                s.room.original={url=row.url,track=request.track,id=row.id}
                s.room.original_wait=nil
                if started and mode=='sharing-transfers' and s==view then set_mode('panel') end
            elseif row.status~='Downloading' and row.status~='Connecting' and row.status~='Paused'
                and row.status~='Queued' and row.status~='Reconnecting' then
                s.room.original_wait=nil
                if s.room.original and s.room.original.id==row.id then s.room.original=nil end
            end
        end
    end
    if saved_count>0 then
        toast(saved_count==1 and saved_message or metric('%s files saved',saved_count))
    end
    if not s.room and not s.host and data.ended then
        local reason=data.message=='Sender ended sharing' and 'Sender ended sharing' or 'Sender unreachable'
        for _,job in ipairs(data.jobs or {}) do
            if data.resume and job.status~='Complete' and (job.done or 0)>=1048576 then
                reason=reason..'  ·  Rejoin and save to the same folder to resume'
                break
            end
        end
        close_remote(s,reason)
    elseif mode:match('^sharing') or mode=='activity-log' then refresh() else cached_rows=nil end
end
-- Visible rows queue cheap, fixed-size artwork over the same authenticated
-- connection. Keep filesystem work out of the mouse/keyboard render path.
function X.share_preview_item(file)
    return {path=file,duration=0,silent_preview=true,strict_cover=true,
        preview_shape=X.media_kind(file)=='Music' and 'music-cover' or nil}
end
local function update_covers(s)
    if s.room or prefs.thumbnails~='yes' then return end
    if not s.host then
        local visible=mode:match('^sharing%-') and X.share_visible or nil
        local indices=visible and visible[s] or {}
        local key=table.concat(indices,',')
        if key~=(s.visible or '') then
            s.visible=key;s.config.visible=indices;send(s)
        end
        return
    end
    local changed=false
    local covers=s.config.covers or {}
    for _,index in ipairs(s.data.wanted or {}) do
        local file=s.offered and s.offered[index]
        local id=tostring(index)
        if file and not covers[id] then
            local item=X.share_preview_item(file.path)
            local thumb=X.thumb_path(item)
            if X.thumb_cached(thumb,X.thumb_dims(item)) then
                covers[id]=thumb;changed=true
            elseif not X.busy and not X.failed[thumb] and not X.loading_media and not X.buffering then
                item.jam_artwork=true
                X.make_thumb(item,thumb)
            end
        end
    end
    if changed then s.config.covers=covers;send(s) end
end
local function tick()
    for _,s in pairs(sessions) do
        if s.auto_room and (s.auto_room~=X.jam_room() or s.auto_room.watch) then
            stop(s)
        elseif s.room and s.room~=X.jam_room() then
            sessions[s.stem]=nil
            cached_rows=nil
            if view==s then view=nil end
        else
            if not s.host and s.config.jobs and next(s.config.jobs) then
                local r=s.room or X.jam_room()
                local active=not not (r and (r.state and r.state.status=='playing' or not gb('pause',false)))
                if active~=s.config.playback_active then s.config.playback_active=active;send(s) end
            end
            if s.host and s.room then follow(s) end
            if s.host and s.room and s.config.paths and s.room.state then
                local current=s.room.path
                local track=s.room.state.track
                local selected=0
                for index,p in ipairs(s.config.paths) do
                    if current and X.key(p)==X.key(current) then selected=index;break end
                end
                local id=selected>0 and track and track.id or 0
                if id~=s.config.track or selected~=s.current then
                    s.config.track=id;s.current=selected;send(s)
                end
            end
            load_status(s)
            if sessions[s.stem] and (s.video_sender or s.video_receiver) then
                local room=s.video_sender or s.video_receiver
                if s.video_sender and (s.data.recipients or 0)>0 then s.connected=true end
                local done=s.video_complete or (s.connected and s.data.recipients==0)
                if done or room~=X.jam_room() or not room.watch
                    or (s.video_sender and not room.state.guest_videos)
                    or (s.video_receiver and (not room.guest_videos or s.generation~=room.video_generation)) then
                    local active=view==s and mode:match('^sharing')
                    stop(s)
                    if active and room==X.jam_room() then
                        while #X.ui_stack>0 and X.ui_stack[#X.ui_stack].mode:match('^sharing') do table.remove(X.ui_stack) end
                        if #X.ui_stack>0 then back() else X.jam_open(room.watch) end
                    end
                end
            end
            if sessions[s.stem] then update_covers(s) end
        end
    end
    if not X.scan_busy then
        local dir,files=next(pending_imports)
        if dir then
            pending_imports[dir]=nil
            X.ensure_library()
            if not X.library_add_downloads(dir,files,'Shared media added to Library') then toast('Files saved. Could not add to Library') end
        end
    end
    if not next(sessions) and not next(pending_imports) then poll:kill();poll=nil end
end
local function register(s)
    sessions[s.stem]=s
    s.data={message='Connecting'};s.saved={}
    poll=poll or mp.add_periodic_timer(.5,tick)
    send(s)
    return s
end
local function show(s,page)
    local target=page or 'sharing-files'
    -- Starting a send consumes its review. Replace that screen so Back
    -- returns to the lobby or Library without reopening a spent selection.
    local replace=mode=='sharing-send' and target=='sharing-files'
    view=s;set_mode(target,replace);sel=1;offset=0;refresh()
end
local function helper_failure(exe,res)
    if not utils.file_info(exe) then return 'Media helper missing. Reinstall KAIRO and check protection history.' end
    local err=res and res.stderr or ''
    if win and (err:find('[WinError 225]',1,true) or err:find('[WinError 226]',1,true)) then
        return 'Security software blocked startup. Check protection history.'
    end
    if err:find('The Iroh transport is missing',1,true) or err:find('Failed to extract',1,true) then
        return 'Media helper incomplete. Reinstall KAIRO.'
    end
    if not res or (res.status or -1)<0 then return 'Cannot start media helper. Check file permissions.' end
end
local function standalone(files,approved,invite,offered,auto_room)
    local host=not invite
    if host and outgoing or invite and incoming then toast('End the existing share first');return end
    local exe=path('~~/kairo-modules/system/assets/kairo-jams-peer'..(win and '.exe' or ''))
    serial=(serial or 0)+1
    local stem=path('~~/.kairo-transfer-'..utils.getpid()..'-'..os.time()..'-'..serial)
    local s=register({stem=stem,host=host,offered=offered,config={standalone=true,paths=files,approved=approved}})
    if host then outgoing=s else incoming=s;s.invite=invite;reconnect=nil end
    local args={exe,host and 'host' or 'guest','--owner',tostring(utils.getpid()),'--status',stem..'.json'}
    if invite then args[#args+1]='--ticket';args[#args+1]=invite:gsub('^KS1%-','KJ2-') end
    s.handle=mp.command_native_async({name='subprocess',args=args,playback_only=false,
        capture_stdout=true,capture_stderr=true},function(_,res)
        if sessions[s.stem] then
            close_remote(s,helper_failure(exe,res) or 'Media Sharing connection ended')
        end
        for _,suffix in ipairs({'.share','.progress','.json','.stop','.new','.route'}) do os.remove(stem..suffix) end
    end)
    if auto_room then s.auto_room=auto_room;s.advertise=auto_room else show(s) end
    return s
end
-- Original files use a separate, revocable offer. Never expose the temporary
-- playback copy or unrelated files from a standalone sender.
local function offer_guest_files(source,r,files,ready)
    if outgoing and outgoing.auto_room~=r then
        if not X.share_offer(source,r) then notify('End the existing share first') end
        ready();return
    end
    local s=outgoing
    local paths,offered,seen={},{},{}
    local function append(file)
        local key=X.key(file)
        if seen[key] then return end
        seen[key]=true
        paths[#paths+1]=file
        offered[#offered+1]={path=file}
    end
    if s then for _,file in ipairs(s.config.paths) do append(file) end end
    for _,file in ipairs(files) do append(file) end
    if #paths>1000 then notify('Too many files');ready();return end
    if not s then
        s=standalone(paths,nil,nil,offered,r)
        if not s then ready();return end
    elseif #paths>#s.config.paths then
        local old=s.config.paths
        s.config.paths=paths
        if not send(s) then s.config.paths=old;ready();return end
        s.offered=offered
    end
    local deadline=mp.get_time()+8
    local function wait()
        if r~=X.jam_room() then return end
        if r.watch or s~=outgoing or not options[automatic_key(r)] then ready();return end
        if s.data.invite and (s.data.count or 0)>=#paths then ready();return end
        if mp.get_time()>=deadline then notify('Original unavailable');ready();return end
        mp.add_timeout(.15,wait)
    end
    wait()
end
function X.prepare_jam_original(source,r,ready)
    if r.watch or not r.transport or not options[automatic_key(r)] then ready();return end
    if not options.guest_albums then offer_guest_files(source,r,{source},ready);return end
    local request={}
    r.album_request=request
    local function finish(indexed)
        if r.album_request~=request then return end
        r.album_request=nil
        if request.cancelled or r~=X.jam_room() or r.watch or not options.guest_albums then ready();return end
        local files=indexed and album_files(source,true) or {source}
        offer_guest_files(source,r,files,ready)
    end
    X.index_records(function() finish(true) end)
    -- An interrupted Library scan must not hold the queue indefinitely.
    if r.album_request==request then mp.add_timeout(5,function() finish(false) end) end
end
function X.review_guest_video(r)
    if X.jam_room()~=r or not r.watch or not r.guest_videos or not r.video_invite then return end
    local s=standalone(nil,nil,r.video_invite)
    if s then s.video_receiver=r;s.generation=r.video_generation;r.video_invite=nil end
end

local function room_session(r)
    if not r or not r.transport then toast('Sharing requires an Iroh connection');return end
    if not r.sharing then
        local key=r.share_key or r.url:match('/([%w_%-]+)$')
        if not key or r.role=='host' and not r.share_key then return end
        r.sharing=register({stem=r.transport.stem,host=r.role=='host',room=r,watch=r.watch,config={key=key}})
    end
    return r.sharing
end
function X.share_room_started(r)
    if r.transport and r.role=='host' and options[automatic_key(r)] then room_session(r) end
end
function X.share_room(r,search)
    local s=room_session(r)
    if s then s.search=search;show(s) elseif search then search() end
end
function X.share_open() show(nil,'sharing') end
-- Resolve the folder locally before opening any peer connection. Only
-- the checked paths and their review stamps go to the sending peer.
local function review(files,folder,video_room)
    serial=(serial or 0)+1
    local request=path('~~/.kairo-review-'..utils.getpid()..'-'..os.time()..'-'..serial..'.json')
    local exe=path('~~/kairo-modules/system/assets/kairo-jams-peer'..(win and '.exe' or ''))
    local body=utils.format_json({paths=files,folder=folder})
    local f=body and io.open(request,'wb')
    if not f then toast('Could not check selected files');return end
    local written=f:write(body)
    if not f:close() or not written then os.remove(request);toast('Could not check selected files');return end
    local s={checking=true,files={},video_room=video_room}
    show(s,'sharing-send')
    mp.command_native_async({name='subprocess',args={exe,'--share-preview',request},playback_only=false,
        capture_stdout=true,capture_stderr=true,capture_size=8*1024*1024},function(ok,res)
        os.remove(request)
        if view~=s or mode~='sharing-send' then return end
        local result=ok and res and res.status==0 and utils.parse_json(res.stdout or '')
        s.checking=false
        if not result or type(result.files)~='table' then
            s.error=result and result.error or helper_failure(exe,res) or 'Could not check selected files'
        else
            s.files=result.files
            if #s.files==0 then s.error='No supported media found' end
        end
        refresh()
    end)
end
function X.share_guest_video(r)
    if outgoing then show(outgoing);return end
    X.file_dialog('Select a video','Video|*.mp4;*.mkv;*.webm;*.mov;*.avi;*.m4v;*.ts;*.mpeg;*.mpg;*.flv;*.m2ts',false,function(file)
        if not file or file=='' or X.jam_room()~=r or not r.watch or not r.state.guest_videos then return end
        if not video_file(file) then toast('Select a video');return end
        review({file},false,r)
    end)
end
function X.share_selection(files,folder)
    if outgoing then toast('End the existing share first');return end
    local selection={}
    for _,p in ipairs(files) do
        if type(p)=='string' and not p:match('^%a[%w+.-]*://') then selection[#selection+1]=p end
    end
    if #selection==0 then toast('Select local media');return end
    review(selection,folder)
end
local function destination(fn)
    X.folder_dialog('Save shared media',function(dir)
        if not dir or dir=='' then return end
        options.folder=dir;write(settings_path,options)
        if incoming then incoming.data.free=nil;send(incoming) end
        if fn then fn(dir) end
        refresh()
    end,options.folder)
end
local function download(s,files,kind,track)
    local function start(dir)
        if not sessions[s.stem] then return end
        s.warned=nil
        local jobs={}
        for id,job in pairs(s.config.jobs or {}) do
            local copy={}
            for k,v in pairs(job) do copy[k]=v end
            jobs[id]=copy
        end
        for _,file in ipairs(files) do
            if not jobs[file.id] then
                jobs[file.id]={folder=dir,mode=kind or 'Save',import=options.import==true,track=track}
            elseif kind and jobs[file.id].mode==kind then
                jobs[file.id].track=track;s.raw=nil
            elseif kind and jobs[file.id].mode~=kind then
                toast('Remove the current transfer before switching modes');return
            end
        end
        local previous=s.config.jobs
        s.config.jobs=jobs
        if not send(s) then s.config.jobs=previous;return end
        if kind=='Download first' and s.room then s.room.original_wait=track end
        if X.activity_log then X.activity_log('Media Sharing','Download requested') end
        show(s,'sharing-transfers')
    end
    local info=options.folder and utils.file_info(options.folder)
    if info and info.is_dir then start(options.folder) else destination(start) end
end
function X.share_offer(source,r)
    if not outgoing or outgoing.advertise~=r or not outgoing.data.invite then return end
    for _,file in ipairs(outgoing.config.paths or {}) do
        if X.key(file)==X.key(source) then return (outgoing.data.invite:gsub('^KJ2%-','KS1-')) end
    end
end
local function row(rows,title,sub,fn,value,kind)
    rows[#rows+1]={title=title,sub=sub or '',value=value or '',raw_title=true,fn=fn or function() end,
        kind=kind or (fn and 'action' or 'info')}
    return rows[#rows]
end
local function connection(data)
    local parts={}
    if data.route=='Direct' or data.route=='Relayed' then parts[#parts+1]=ui(data.route) end
    if data.latency then parts[#parts+1]=data.latency..' ms' end
    if (data.limit or 0)>0 then parts[#parts+1]=metric('%s limit',size(data.limit)..'/s') end
    return table.concat(parts,'  ·  ')
end
local function time_left(seconds)
    return metric('%s left',clock(seconds))
end
local function upload_status(data)
    local speed=tonumber(data.speed) or 0
    local remaining=tonumber(data.remaining) or 0
    local eta=speed>0 and remaining>0 and '  ·  '..time_left(remaining/speed) or ''
    return (data.route and ui(data.route)..'  ·  ' or '')..metric('%s sent',size(data.sent))..'  ·  '..size(speed)..'/s'..eta
end
local function download_status(s,job)
    if job.duplicate then return ui('Already saved'),'',0 end
    if job.status~='Downloading' then return ui(job.status),'',0 end
    if s.data.message=='Reconnecting' then return ui('Reconnecting'),'',0 end
    local meter=s.meters and s.meters[job.id]
    if meter and meter.stalled then return ui('Waiting for data'),'',0 end
    local speed=tonumber(job.speed) or 0
    if speed<=0 or job.done>=job.size then return ui(job.status),'',0 end
    local rate=meter and meter.rate or speed
    return ui(job.status),'  ·  '..size(speed)..'/s  ·  '..time_left((job.size-job.done)/rate),speed
end
local function transfers(rows)
    local count,complete,done,total,rate=0,0,0,0,0
    for _,s in pairs(sessions) do
        if s.host then
            row(rows,s.room and 'Room sharing' or 'Sending media',upload_status(s.data),function() show(s) end,s.data.message,'upload')
        else
            for _,job in ipairs(s.data.jobs or {}) do
                local request=s.config.jobs and s.config.jobs[job.id]
                if request then
                    local label,eta,speed=download_status(s,job)
                    count=count+1
                    total=total+job.size
                    done=done+job.done
                    if job.status=='Complete' then complete=complete+1 end
                    rate=rate+speed
                    local percent=math.floor(job.done/job.size*100)
                    if s.data.route then label=label..'  ·  '..ui(s.data.route) end
                    local item=row(rows,job.name,label..'  ·  '..size(job.done)..' / '..size(job.size)..eta,function()
                        view=s;s.focus=job.id;set_mode('sharing-job')
                    end,percent..'%','transfer')
                    item.progress=job.done/job.size
                    item.job=job;item.session=s;item.index=s.indices and s.indices[job.id]
                end
            end
        end
    end
    if count>0 then
        local completed=prefs and prefs.language=='Português' and (complete==1 and 'concluída' or 'concluídas')
            or ui('Complete')
        rows.transfer_count=complete..' / '..count..'  '..completed
        rows.transfer_status=size(done)..' / '..size(total)
        if rate>0 then rows.transfer_status=rows.transfer_status..'  ·  '..size(rate)..'/s' end
        rows.transfer_ratio=total>0 and clamp(done/total,0,1) or 0
    end
    if #rows==0 then row(rows,'No transfers','Select media to download',X.share_open,'','empty') end
end
local alternatives={host_music='host_albums',host_albums='host_music',
    guest_music='guest_albums',guest_albums='guest_music'}
local function permission(rows,key,s)
    local title=key=='guest_music' and 'Share songs I add' or key=='host_video' and 'Always allow video downloads'
        or key=='host_albums' and 'Always share my albums'
        or key=='guest_albums' and (s and 'Always share my albums' or 'Share albums I add')
        or 'Always allow track downloads'
    local detail=key=='guest_music' and 'Everyone in the Jam can save originals of songs you add'
        or key=='host_albums' and 'When hosting, share the current track and its tagged album'
        or key=='guest_albums' and 'As a guest, share songs I add and their tagged albums'
        or 'Share the current local file in this and future rooms'
    row(rows,title,detail,function()
        local other=alternatives[key]
        local previous=other and options[other]
        local on=not options[key]
        options[key]=on
        if on and other then options[other]=false end
        if write(settings_path,options)==false then
            options[key]=not on
            if other then options[other]=previous end
            toast('Could not update sharing controls');return
        end
        local r=X.jam_room()
        if r and (policy(r)==key or policy(r)==other) then
            r.downloads_paused=nil
            if r.role=='host' then
                local session=r.sharing or (on and room_session(r))
                if session then
                    session.skipped=nil;session.indexing=nil
                    if session.config.paths and not publish_room(session,nil,nil,true) then return end
                    if on then follow(session) end
                end
            else
                if r.album_request then r.album_request.cancelled=true end
                if outgoing and outgoing.auto_room==r and (not on or previous) then stop(outgoing) end
            end
        end
        notify(on and 'Automatic sharing enabled' or 'Automatic sharing disabled')
        refresh()
    end,options[key] and 'ON' or 'OFF')
end
local function preferences(rows)
    for _,key in ipairs({'host_music','host_albums','guest_music','guest_albums','host_video'}) do permission(rows,key) end
    row(rows,'Download folder',options.folder or 'Choose before the first download',function() destination() end,'Change')
    row(rows,'Add downloads to Library','Index completed files automatically',function()
        local old=options.import
        options.import=not old
        if write(settings_path,options)==false then options.import=old;toast('Could not update sharing controls') end
        refresh()
    end,options.import and 'ON' or 'OFF')
    row(rows,'Transfer speed limit','KiB/s per connection group. Enter 0 for unlimited',function()
        X.text_input('Transfer limit in KiB/s',tostring(options.limit or 0),function(v)
            local n=tonumber(v)
            if not n or n<0 or n>1048576 or n~=math.floor(n) then toast('Enter 0 to 1048576');return end
            local old=options.limit;options.limit=n
            if write(settings_path,options)==false then options.limit=old;toast('Could not update sharing controls');return end
            refresh()
            for _,s in pairs(sessions) do send(s) end
        end,false)
    end,(options.limit or 0)>0 and size(options.limit*1024)..'/s' or 'Unlimited')
end
local function host_rows(rows,s)
    local r=s.room
    if not r then rows.kind='host';rows.offered=s.offered or {};rows.session=s.data;rows.status=upload_status(s.data) end
    if r then
        local count=s.data.count or 0
        rows.room_state=s.indexing and 'Loading…' or s.pending and 'Preparing originals…'
            or s.revoking and 'Stopping…' or s.room_notice
            or count>0 and 'Originals available' or 'No files shared'
        rows.active=count>0 and s.config.paths and not s.pending and not s.revoking
        rows.transfer_count=ui(rows.room_state)
        local file,id=local_original(r)
        if file and id then
            local function allow(paths)
                if r.path~=file or r~=X.jam_room() or not r.state.track or r.state.track.id~=id then
                    toast('Queue changed, try again');return
                end
                r.downloads_paused=nil;s.skipped=nil
                publish_room(s,paths,id)
            end
            local selected=s.config.paths and s.current and s.current>0 and s.config.paths[s.current]==file
            local album_selected=selected and #s.config.paths>1
            row(rows,r.watch and 'Share original video' or 'Share this track',X.basename(file),function()
                if album_selected then allow({file});return end
                if selected then
                    s.skipped=id
                    publish_room(s,nil)
                else allow({file}) end
            end,album_selected and 'Track only' or selected and 'Revoke' or 'Allow')
            if not r.watch then
                row(rows,'Share this album',album_selected and metric('%s files',#s.config.paths) or 'Allow everyone in this Jam to save the original tracks',function()
                    if album_selected then s.skipped=id;publish_room(s,nil);return end
                    if s.indexing then return end
                    offer_album(s,file,id,false)
                end,s.indexing and 'Loading…' or album_selected and 'Revoke' or 'Allow album')
            end
        elseif not (r.state and r.state.original_offer) then
            row(rows,'Original unavailable','Only the owner can share a local file')
        end
        permission(rows,policy(r),s)
        if not r.watch then permission(rows,'host_albums',s) end
    elseif s.data.invite and (s.data.count or 0)>0 then
        row(rows,'Copy invite','Anyone with this code can save the selected files',function()
            X.copy_share_invite((s.data.invite:gsub('^KJ2%-','KS1-')))
        end,'Copy','primary')
    end
    local jam=X.jam_room()
    if s==outgoing and jam and jam.role=='guest' and not jam.watch then
        row(rows,'Offer originals in this Jam','Include this invite when adding one of these tracks',function()
            if s.advertise==jam then s.advertise=nil else s.advertise=jam end
            refresh()
        end,s.advertise==jam and 'ON' or 'OFF')
    end
    row(rows,rows.room_state or s.data.message,metric('%s files',s.data.count or 0)..'  ·  '..metric('%s connected',s.data.recipients or 0),nil,size(s.data.speed)..'/s  ·  '..size(s.data.sent))
    if not r or s.indexing or s.config.paths or (s.data.count or 0)>0 and not s.revoking then
        row(rows,'Stop sharing','Revoke access to all selected originals',function()
            if r then
                if not publish_room(s,nil) then return end
                r.downloads_paused=true
                local key=automatic_key(r)
                if options[key] then
                    options[key]=false
                    if write(settings_path,options)==false then
                        options[key]=true;notify('Could not update sharing controls')
                    end
                end
            else stop(s);back() end
        end,'Stop','stop')
    end
end
local function receive_rows(rows,s)
    local r=s.room
    local files=s.data.files or {}
    if r and not r.watch then
        permission(rows,'guest_music',s)
        permission(rows,'guest_albums',s)
    end
    if not r then rows.kind='receive';rows.session=s.data end
    local first=files[1]
    local track=r and r.state and r.state.track
    if r and r.watch then
        row(rows,'Stream','Use adaptive Watch Together playback',function()
            r.original=nil;r.original_wait=nil
            for id,req in pairs(s.config.jobs or {}) do
                if req.mode=='Original quality' then s.config.jobs[id]=nil else req.track=nil end
            end
            send(s);set_mode('panel')
        end,r.original and '' or 'Active')
        if first and track and track.id==s.data.track then
            row(rows,'Original quality','Play while downloading  ·  Temporary copy',function()
                download(s,{first},'Original quality',track.id)
            end,size(first.size))
            row(rows,'Download first','Save the entire file before switching to original playback',function()
                download(s,{first},'Download first',track.id)
            end,size(first.size))
        end
    elseif r then
        if first and track and track.id==s.data.track then
            local original=files[s.data.current or 1] or first
            row(rows,'Get this track',original.name,function() download(s,{original}) end,size(original.size))
        end
        if #files>1 then row(rows,'Get this album','Save the shared tracks',function() download(s,files) end,metric('%s tracks',#files)) end
        if s.search then row(rows,'Find on Soulseek','Search for the current music',s.search) end
    end
    if #files==0 then row(rows,s.data.message,r and 'The owner must allow original downloads' or 'Waiting for the sender') end
    if not r then
        if #files>0 then
            local total=0
            for _,file in ipairs(files) do total=total+file.size end
            local link=connection(s.data)
            row(rows,'Review shared media',(link~='' and link..'  ·  ' or '')..ui('Only save files from someone you trust'),nil,summary(#files,total),'summary')
        end
        row(rows,#files>0 and not next(s.config.jobs or {}) and 'Decline' or 'Disconnect',s.data.resume and 'Keep partial files for next time' or 'Disconnect and cancel unfinished downloads',function() stop(s);back() end,nil,'stop')
    end
    row(rows,'Transfers','Check progress, pause or cancel',function() show(s,'sharing-transfers') end,nil,'transfers')
    row(rows,'Save to',options.folder or 'Choose folder',rows.choose,'Change','folder')
    if not r and #files>0 then
        local pending,requested=0,s.config.jobs or {}
        for _,file in ipairs(files) do if not requested[file.id] then pending=pending+1 end end
        if pending>0 then
            local title=s.video_receiver and 'Save and queue' or pending<#files and 'Save remaining' or #files==1 and 'Accept file' or 'Accept all'
            row(rows,title,'Download all shared media',function() download(s,files) end,tostring(pending),'primary')
        end
    end
    rows.first_file=#rows+1
    local jobs={}
    for _,job in ipairs(s.data.jobs or {}) do jobs[job.id]=job end
    for index,file in ipairs(files) do
        local job=jobs[file.id]
        local item=row(rows,file.name,r and 'Save original file' or 'Accept and save this file',function()
            if job then s.focus=file.id;show(s,'sharing-job') else download(s,{file}) end
        end,size(file.size),'file')
        item.job=job;item.partial=file.partial;item.cover=file.cover;item.index=index;item.session=s
    end
end
function X.sharing_rows()
    local s=view
    if mode=='sharing' then X.share_visible=nil end
    local cacheable=mode=='sharing-send' or mode=='sharing-transfers'
        or mode=='sharing-files' and s and not s.room and not s.host
    if cacheable and cached_rows and cached_rows.mode==mode and cached_rows.source==s and cached_rows.language==(prefs and prefs.language) then return cached_rows end
    local rows={mode=mode,source=s,folder=options.folder,language=prefs and prefs.language}
    if mode=='sharing' or mode=='sharing-files' or mode=='sharing-transfers' then
        local receiver=incoming or s
        if receiver and receiver.config and receiver.data and receiver.config.destination==options.folder
            and tonumber(receiver.data.free) then
            rows.space=metric('%s free',size(receiver.data.free))
        elseif not incoming then
            rows.space=folder_space(options.folder)
        end
        rows.choose=function() destination() end
        if options.folder then
            rows.open=function()
                local info=utils.file_info(options.folder)
                if info and info.is_dir then X.open_folder(options.folder) else toast('Choose an available download folder');destination() end
            end
        end
    end
    if mode=='sharing-files' and s and s.room and s.room.state then
        local code=s.room.state.original_offer
        if type(code)=='string' and #code<=100 and code:match('^KS1%-[%w_%-]+$') then
            row(rows,'Originals from guest','Connect to the sender to review files before saving',function()
                if incoming and incoming.invite==code then show(incoming) else standalone(nil,nil,code) end
            end,'Get files')
        end
    end
    if mode=='sharing-settings' then preferences(rows)
    elseif mode=='sharing-transfers' then transfers(rows)
    elseif mode=='sharing-send' and s and s.files then
        rows.kind='send'
        if s.checking then
            row(rows,'Checking media','Review files before starting a connection')
        else
            local paths,approved,offered,total={},{},{},0
            for _,file in ipairs(s.files) do
                if not file.skip then
                    paths[#paths+1]=file.path;approved[#approved+1]=file.stamp
                    total=total+file.size;offered[#offered+1]=file
                end
            end
            if #paths>0 then
                row(rows,s.video_room and 'Send to host' or 'Start sharing','Invite holders can see previews and save these originals',function()
                    local room=s.video_room
                    if room and (room~=X.jam_room() or not room.watch or not room.state.guest_videos or #paths~=1) then toast('Queue changed, try again');return end
                    local session=standalone(paths,approved,nil,offered)
                    if session then session.video_sender=room end
                end,summary(#paths,total),'primary')
            else row(rows,s.error or 'Select files to share','Only supported audio and video can be shared') end
            if not s.video_room then row(rows,'Add another file','Select a file below to include or exclude it',function()
                X.file_dialog('Add media','Media|*.*',false,function(file)
                    if file and file~='' and view==s then
                        local all={}
                        for _,item in ipairs(s.files or {}) do all[#all+1]=item.path end
                        all[#all+1]=file
                        review(all,false)
                    end
                end)
            end,nil,'add') end
            rows.first_file=#rows+1
            for _,file in ipairs(s.files) do
                local item=row(rows,X.basename(file.path),X.dirname(file.path),function()
                    file.skip=not file.skip;refresh()
                end,size(file.size),'file')
                item.excluded=file.skip or false;item.path=file.path
            end
        end
    elseif mode=='sharing-job' and s and sessions[s.stem] then
        for _,job in ipairs(s.data.jobs or {}) do
            local req=s.config.jobs and s.config.jobs[job.id]
            if req and job.id==s.focus then
                local label,eta=download_status(s,job)
                local item=row(rows,job.name,label..eta,nil,size(job.done)..' / '..size(job.size),'transfer')
                item.progress=job.done/job.size
                item.job=job;item.session=s;item.index=s.indices and s.indices[job.id]
                local link=connection(s.data)
                if link~='' then
                    local detail=link
                    if job.window then detail=detail..'  ·  '..metric('%s block window',job.window) end
                    if job.retries then detail=detail..'  ·  '..metric(job.retries==1 and '%s retry' or '%s retries',job.retries) end
                    row(rows,'Connection',detail)
                end
                if job.required then
                    row(rows,'Storage',storage(size(job.required),size(job.free)))
                    local function retry(folder)
                        if not sessions[s.stem] then return end
                        for _,blocked in ipairs(s.data.jobs or {}) do
                            local request=s.config.jobs[blocked.id]
                            if request and blocked.required then
                                if folder then request.folder=folder end
                                request.warned=nil
                            end
                        end
                        s.warned=nil;s.config.check=(s.config.check or 0)+1
                        send(s);back()
                    end
                    row(rows,'Retry selection','Check free space again',function() retry() end)
                    row(rows,'Choose another folder','Move the blocked selection to a different folder',function() destination(retry) end)
                end
                if not job.required and (job.status=='Cannot save file' or job.status=='Not enough space') then
                    row(rows,'Retry','Check the destination and retry this save',function()
                        req.retry=(req.retry or 0)+1
                        s.config.check=(s.config.check or 0)+1
                        send(s);back()
                    end)
                end
                if job.duplicate then row(rows,'Already saved','Verified every block against the original')
                elseif job.reused then row(rows,'Resumed from disk',metric('%s verified',size(job.reused))) end
                if job.status=='Complete' then
                    if job.path then row(rows,'Show in folder',job.path,function() X.open_folder(job.path,true) end) end
                elseif job.status=='Downloading' or job.status=='Queued' or job.status=='Paused' or job.status=='Reconnecting' then
                    row(rows,req.paused and 'Resume' or 'Pause','Keep verified blocks',function()
                        req.paused=not req.paused;send(s)
                    end)
                end
                if job.status~='Complete' then
                    row(rows,'View details','Connection and recent events',function() set_mode('activity-log') end)
                end
                local finished=job.status=='Complete' or job.status=='Not enough space' or job.status=='Integrity check failed'
                    or job.status=='Cannot save file' or job.status=='Invalid media header' or job.status=='Share ended or changed'
                row(rows,finished and 'Remove from transfers' or 'Cancel transfer','Completed files are kept',function()
                    if s.room and s.room.original and s.room.original.id==job.id then s.room.original=nil end
                    if s.room and s.room.original_wait==req.track then s.room.original_wait=nil end
                    s.config.jobs[job.id]=nil;s.saved[job.id]=nil;send(s);back()
                end,finished and 'Remove' or 'Cancel')
            end
        end
    elseif mode=='sharing-files' and s and s.stem and sessions[s.stem] then
        if s.host then host_rows(rows,s) else receive_rows(rows,s) end
    else
        row(rows,'Send media',outgoing and outgoing.data.message or 'Share original files with an invite',function()
            if outgoing then show(outgoing);return end
            X.file_dialog('Send media','Media files|*.*',false,function(file)
                if file and file~='' then X.share_selection({file}) end
            end)
        end)
        row(rows,'Receive media',incoming and incoming.data.message or 'Paste a Media Sharing invite',function()
            if incoming then show(incoming);return end
            X.text_input('Paste Media Sharing invite','',function(code)
                code=tostring(code or ''):match('^%s*(.-)%s*$')
                if not code:match('^KS1%-[%w_%-]+$') or #code<70 or #code>100 then toast('Check the sharing invite');return end
                standalone(nil,nil,code)
            end,false)
        end)
        if reconnect and not incoming then
            row(rows,'Reconnect','Retry the last unavailable sender in this session',function()
                if reconnect then standalone(nil,nil,reconnect) end
            end)
        end
        if not outgoing then row(rows,'Send folder','Include media in subfolders  ·  Up to 1,000 files',function()
            X.folder_dialog('Send folder',function(dir) if dir and dir~='' then X.share_selection({dir},true) end end)
        end) end
        row(rows,'Transfers','View active and completed downloads',function() show(nil,'sharing-transfers') end)
        local r=X.jam_room()
        if r then row(rows,'Room sharing','Manage original media in this room',function() X.share_room(r) end) end
        row(rows,'Settings','Download folder, Library and speed',function() set_mode('sharing-settings') end)
    end
    if cacheable then cached_rows=rows end
    return rows
end
for key,label in pairs({sharing='Media Sharing',['sharing-send']='Send media',['sharing-files']='Shared media',
        ['sharing-settings']='Sharing settings',['sharing-transfers']='Transfers',['sharing-job']='Transfer details'}) do list_names[key]={label,label} end
