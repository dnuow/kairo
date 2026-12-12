-- Only local UI actions write the helper's control file. The network endpoint
-- exposes opaque IDs, basenames and verified media blocks, never these paths.
local win=package.config:sub(1,1)=='\\'
local settings_path=path('~~/kairo-sharing.json')
local options=read(settings_path)
local outgoing,incoming,view,serial,poll
local sessions={}
local pending_imports={}
local function refresh()
    dirty=true
    if X.wake then X.wake('background') end
end
local function size(n)
    n=tonumber(n) or 0
    if n>=1073741824 then return string.format('%.2f GiB',n/1073741824) end
    if n>=1048576 then return string.format('%.1f MiB',n/1048576) end
    return string.format('%.0f KiB',n/1024)
end
local function summary(count,total)
    return count..(count==1 and ' file' or ' files')..'  ·  '..size(total)
end
local function send(s)
    if not s or not s.stem then return end
    s.config.limit=options.limit or 0;s.config.current=s.current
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
    refresh()
end
local function load_status(s)
    local file=io.open(s.stem..'.progress','rb')
    if not file then return end
    local bytes=file:read('*a');file:close()
    if s.raw==bytes then return end
    local data=utils.parse_json(bytes)
    if type(data)~='table' then return end
    s.raw=bytes;s.data=data
    for _,row in ipairs(data.jobs or {}) do
        local request=s.config.jobs and s.config.jobs[row.id]
        if request and row.path and not s.saved[row.id] then
            s.saved[row.id]=true
            toast('Saved  ·  '..X.basename(row.path))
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
    if mode:match('^sharing') then refresh() end
end
local function tick()
    for _,s in pairs(sessions) do
        if s.room and s.room~=X.jam_room() then
            sessions[s.stem]=nil
            if view==s then view=nil end
        else
            if s.host and s.room and s.config.paths and s.room.state then
                local current=gp('path')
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
        end
    end
    if not X.scan_busy then
        local dir,files=next(pending_imports)
        if dir then
            pending_imports[dir]=nil
            X.ensure_library()
            if not X.library_add_downloads(dir,files) then toast('Files saved. Could not add to Library') end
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
local function standalone(files,approved,invite)
    local host=not invite
    if host and outgoing or invite and incoming then toast('End the existing share first');return end
    local exe=path('~~/kairo-modules/system/assets/kairo-jams-peer'..(win and '.exe' or ''))
    serial=(serial or 0)+1
    local stem=path('~~/.kairo-transfer-'..utils.getpid()..'-'..os.time()..'-'..serial)
    local s=register({stem=stem,host=host,config={paths=files,approved=approved}})
    if host then outgoing=s else incoming=s end
    local args={exe,host and 'host' or 'guest','--owner',tostring(utils.getpid()),'--status',stem..'.json'}
    if invite then args[#args+1]='--ticket';args[#args+1]=invite:gsub('^KS1%-','KJ2-') end
    s.handle=mp.command_native_async({name='subprocess',args=args,playback_only=false,
        capture_stdout=true,capture_stderr=true},function()
        if sessions[s.stem] then
            local visible=view==s and mode=='sharing-files'
            stop(s)
            if visible then back() end
            toast('Media Sharing connection ended')
        end
        for _,suffix in ipairs({'.share','.progress','.json','.stop','.new'}) do os.remove(stem..suffix) end
    end)
    show(s)
end

local function room_session(r)
    if not r or not r.transport then toast('Sharing requires an Iroh connection');return end
    if not r.sharing then
        local key=r.share_key or r.url:match('/([%w_%-]+)$')
        if not key or r.role=='host' and not r.share_key then return end
        r.sharing=register({stem=r.transport.stem,host=r.role=='host',room=r,config={key=key}})
    end
    return r.sharing
end
function X.share_room(r,search)
    local s=room_session(r)
    if s then s.search=search;show(s) elseif search then search() end
end
function X.share_open() show(nil,'sharing') end
-- Resolve the folder locally before opening any peer connection. Only
-- the checked paths and their review stamps go to the sending peer.
local function review(files,folder)
    serial=(serial or 0)+1
    local request=path('~~/.kairo-review-'..utils.getpid()..'-'..os.time()..'-'..serial..'.json')
    local exe=path('~~/kairo-modules/system/assets/kairo-jams-peer'..(win and '.exe' or ''))
    local body=utils.format_json({paths=files,folder=folder})
    local f=body and io.open(request,'wb')
    if not f then toast('Could not check selected files');return end
    local written=f:write(body)
    if not f:close() or not written then os.remove(request);toast('Could not check selected files');return end
    local s={checking=true,files={}}
    show(s,'sharing-send')
    mp.command_native_async({name='subprocess',args={exe,'--share-preview',request},playback_only=false,
        capture_stdout=true,capture_stderr=true,capture_size=8*1024*1024},function(ok,res)
        os.remove(request)
        if view~=s or mode~='sharing-send' then return end
        local result=ok and res and res.status==0 and utils.parse_json(res.stdout or '')
        s.checking=false
        if not result or type(result.files)~='table' then
            s.error=result and result.error or 'Could not check selected files'
        else
            s.files=result.files
            if #s.files==0 then s.error='No supported media found' end
        end
        refresh()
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
        if fn then fn(dir) end
        refresh()
    end,options.folder)
end
local function download(s,files,kind,track)
    local function start(dir)
        if not sessions[s.stem] then return end
        local jobs=s.config.jobs or {}
        for _,file in ipairs(files) do
            if not jobs[file.id] then
                jobs[file.id]={folder=dir,mode=kind or 'Save',import=options.import==true,track=track}
            elseif kind and jobs[file.id].mode==kind then
                jobs[file.id].track=track;s.raw=nil
            elseif kind and jobs[file.id].mode~=kind then
                toast('Remove the current transfer before switching modes');return
            end
        end
        if kind=='Download first' and s.room then s.room.original_wait=track end
        s.config.jobs=jobs;send(s);show(s,'sharing-transfers')
    end
    if options.folder and utils.file_info(options.folder) then start(options.folder) else destination(start) end
end
function X.share_offer(source,r)
    if not outgoing or outgoing.advertise~=r or not outgoing.data.invite then return end
    for _,file in ipairs(outgoing.config.paths or {}) do
        if X.key(file)==X.key(source) then return (outgoing.data.invite:gsub('^KJ2%-','KS1-')) end
    end
end
local function row(rows,title,sub,fn,value)
    rows[#rows+1]={title=title,sub=sub or '',value=value or '',raw_title=true,fn=fn or function() end}
end
local function transfers(rows)
    for _,s in pairs(sessions) do
        if s.host then
            row(rows,s.room and 'Room sharing' or 'Sending media',s.data.message,function() show(s) end,size(s.data.sent))
        else
            for _,job in ipairs(s.data.jobs or {}) do
                local request=s.config.jobs and s.config.jobs[job.id]
                if request then
                    local speed=job.speed or 0
                    local eta=speed>0 and '  ·  '..size(speed)..'/s  ·  '..clock((job.size-job.done)/speed)..' left' or ''
                    local percent=math.floor(job.done/job.size*100)
                    row(rows,job.name,job.status..'  ·  '..size(job.done)..' / '..size(job.size)..eta,function()
                        view=s;s.focus=job.id;set_mode('sharing-job')
                    end,percent..'%')
                end
            end
        end
    end
    if #rows==0 then row(rows,'No transfers','Select media to download',X.share_open) end
end
local function preferences(rows)
    row(rows,'Download folder',options.folder or 'Choose before the first download',function() destination() end,'Change')
    row(rows,'Add downloads to Library','Index completed files automatically',function()
        options.import=not options.import;write(settings_path,options);refresh()
    end,options.import and 'ON' or 'OFF')
    row(rows,'Transfer speed limit','KiB/s per connection group. Enter 0 for unlimited',function()
        X.text_input('Transfer limit in KiB/s',tostring(options.limit or 0),function(v)
            local n=tonumber(v)
            if not n or n<0 or n>1048576 or n~=math.floor(n) then toast('Enter 0 to 1048576');return end
            options.limit=n;write(settings_path,options)
            for _,s in pairs(sessions) do send(s) end
        end)
    end,(options.limit or 0)>0 and size(options.limit*1024)..'/s' or 'Unlimited')
end
local function host_rows(rows,s)
    local r=s.room
    if r then
        local file=gp('path')
        local id=r.state and r.state.track and r.state.track.id
        if file and id and not file:match('^%a[%w+.-]*://') and not file:find(r.stem,1,true) then
            local function allow(paths)
                if gp('path')~=file or r~=X.jam_room() then return end
                s.config.paths=paths;s.config.track=id;s.current=1;send(s)
            end
            row(rows,r.watch and 'Share original video' or 'Share this track',X.basename(file),function() allow({file}) end,'Allow')
            if not r.watch then
                row(rows,'Share this album','Allow everyone in this Jam to save the original tracks',function()
                    X.index_records(function()
                        local album=X.library_album_for_track(file)
                        if not album or not album.members then toast('Album unavailable');return end
                        local files={file}
                        for _,p in ipairs(album.members) do if p~=file then files[#files+1]=p end end
                        allow(files)
                    end)
                end)
            end
        else row(rows,'Original unavailable','Only the owner can share a local file') end
    elseif s.data.invite and (s.data.count or 0)>0 then
        row(rows,'Copy invite','Anyone with this code can save the selected files',function()
            X.copy_share_invite((s.data.invite:gsub('^KJ2%-','KS1-')))
        end,'Copy')
    end
    local jam=X.jam_room()
    if s==outgoing and jam and jam.role=='guest' and not jam.watch then
        row(rows,'Offer originals in this Jam','Include this invite when adding one of these tracks',function()
            if s.advertise==jam then s.advertise=nil else s.advertise=jam end
            refresh()
        end,s.advertise==jam and 'ON' or 'OFF')
    end
    row(rows,s.data.message,(s.data.count or 0)..' files  ·  '..(s.data.recipients or 0)..' connected',nil,size(s.data.sent)..' sent')
    row(rows,'Stop sharing','Revoke access to all selected originals',function() stop(s);back() end)
end
local function receive_rows(rows,s)
    local r=s.room
    local files=s.data.files or {}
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
        if #files>1 then row(rows,'Get this album','Save the shared tracks',function() download(s,files) end,#files..' tracks') end
        if s.search then row(rows,'Find on Soulseek','Search for the current music',s.search) end
    end
    if #files==0 then row(rows,s.data.message,r and 'The owner must allow original downloads' or 'Waiting for the sender') end
    if not r then
        if #files>0 then
            local total=0
            for _,file in ipairs(files) do total=total+file.size end
            row(rows,'Review shared media','Only save files from someone you trust',nil,summary(#files,total))
        end
        row(rows,#files>0 and not next(s.config.jobs or {}) and 'Decline' or 'Disconnect','Disconnect and cancel unfinished downloads',function() stop(s);back() end)
    end
    row(rows,'Transfers','Check progress, pause or cancel',function() show(s,'sharing-transfers') end)
    row(rows,'Save to',options.folder or 'Choose folder',function() destination() end,'Change')
    if not r and #files>1 then row(rows,'Accept all','Download all shared media',function() download(s,files) end,#files..' files') end
    for _,file in ipairs(files) do
        row(rows,file.name,r and 'Save original file' or 'Accept and save this file',function() download(s,{file}) end,size(file.size))
    end
end
function X.sharing_rows()
    local rows={}
    local s=view
    if mode=='sharing-files' and s and s.room and s.room.state then
        local code=s.room.state.original_offer
        if type(code)=='string' and #code<=100 and code:match('^KS1%-[%w_%-]+$') then
            row(rows,'Originals from guest','Connect to the sender to review files before saving',function()
                standalone(nil,nil,code)
            end,'Preview')
        end
    end
    if mode=='sharing-settings' then preferences(rows)
    elseif mode=='sharing-transfers' then transfers(rows)
    elseif mode=='sharing-send' and s and s.files then
        if s.checking then
            row(rows,'Checking media','Review files before starting a connection')
        else
            local paths,approved,total={},{},0
            for _,file in ipairs(s.files) do
                if not file.skip then
                    paths[#paths+1]=file.path;approved[#approved+1]=file.stamp
                    total=total+file.size
                end
            end
            if #paths>0 then
                row(rows,'Start sharing','Anyone with the invite can save the selected originals',function()
                    standalone(paths,approved)
                end,summary(#paths,total))
            else row(rows,s.error or 'Select files to share','Only supported audio and video can be shared') end
            row(rows,'Add another file','Select a file below to include or exclude it',function()
                X.file_dialog('Add media','Media|*.*',false,function(file)
                    if file and file~='' and view==s then paths[#paths+1]=file;review(paths,false) end
                end)
            end)
            for _,file in ipairs(s.files) do
                row(rows,X.basename(file.path),X.dirname(file.path),function()
                    file.skip=not file.skip;refresh()
                end,file.skip and 'Excluded' or '✓  '..size(file.size))
            end
        end
    elseif mode=='sharing-job' and s and sessions[s.stem] then
        for _,job in ipairs(s.data.jobs or {}) do
            local req=s.config.jobs and s.config.jobs[job.id]
            if req and job.id==s.focus then
                row(rows,job.name,job.status,nil,size(job.done)..' / '..size(job.size))
                if job.status=='Complete' then
                    if job.path then row(rows,'Show in folder',job.path,function() X.open_folder(job.path,true) end) end
                else
                    row(rows,req.paused and 'Resume' or 'Pause','Keep verified blocks',function()
                        req.paused=not req.paused;send(s)
                    end)
                end
                row(rows,job.status=='Complete' and 'Remove from transfers' or 'Cancel transfer','Completed files are kept',function()
                    if s.room and s.room.original and s.room.original.id==job.id then s.room.original=nil end
                    if s.room and s.room.original_wait==req.track then s.room.original_wait=nil end
                    s.config.jobs[job.id]=nil;s.saved[job.id]=nil;send(s);back()
                end)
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
            end)
        end)
        if not outgoing then row(rows,'Send folder','Include media in subfolders  ·  Up to 1,000 files',function()
            X.folder_dialog('Send folder',function(dir) if dir and dir~='' then X.share_selection({dir},true) end end)
        end) end
        row(rows,'Transfers','View active and completed downloads',function() show(nil,'sharing-transfers') end)
        local r=X.jam_room()
        if r then row(rows,'Room sharing','Manage original media in this room',function() X.share_room(r) end) end
        row(rows,'Settings','Download folder, Library and speed',function() set_mode('sharing-settings') end)
    end
    return rows
end
for key,label in pairs({sharing='Media Sharing',['sharing-send']='Send media',['sharing-files']='Shared media',
        ['sharing-settings']='Sharing settings',['sharing-transfers']='Transfers',['sharing-job']='Transfer details'}) do list_names[key]={label,label} end
