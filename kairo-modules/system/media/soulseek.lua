-- A local slskd client. The service owns network sessions and transfers.
local S={query='',include_words='',exclude_words='',results={},visible_results={},download_status={}}
X.soulseek=S
local windows=package.config:sub(1,1)=='\\'
local jobs_file=path('~~/kairo-soulseek-downloads.json')
local config_file=path('~~/kairo-soulseek.json')
local key_file=path('~~/kairo-soulseek-key.txt')
local platform_setup=windows and 'windows' or 'linux'
local helper=windows and 'soulseek-windows.ps1' or 'soulseek-linux.py'
local startup_helper=path('~~/kairo-modules/system/assets/'..helper)
S.managed_setup=(not windows or os.getenv('LOCALAPPDATA')~=nil) and utils.file_info(startup_helper)~=nil
local jobs
local request_serial=0
local request_files={}
local curl=windows and 'curl.exe' or 'curl'
local system_root=windows and os.getenv('SystemRoot')
if system_root then
    local native=system_root..'\\System32\\curl.exe'
    if utils.file_info(native) then curl=native end
end
mp.register_event('shutdown',function()
    for file in pairs(request_files) do os.remove(file) end
end)

local function uuid(id)
    return type(id)=='string' and #id==36 and id:match('^%x+%-%x+%-%x+%-%x+%-%x+$')
end
local function escape_segment(value)
    return (value:gsub('[^%w_.~-]',function(c) return string.format('%%%02X',c:byte()) end))
end
local function download_root(value)
    if type(value)~='string' then return end
    local dir=X.path_slashes(value)
    local absolute=windows and (dir:match('^%a:/') or dir:match('^//[^/]+/[^/]+')) or not windows and dir:sub(1,1)=='/'
    if not absolute or dir:find('%c') or ('/'..dir..'/'):find('/../',1,true) then return end
    if dir=='/' or dir:match('^%a:/$') then return dir end
    return dir:gsub('/+$','')
end
-- Display-only names for KAIRO's owned Soulseek storage. The setup helpers
-- isolate each profile beneath <data>/kairo/soulseek/<profile SHA-256>.
-- A custom slskd download folder outside that namespace remains a normal path.
local function cache_label_path(value)
    if type(value)~='string' or (not windows and value:find('\\',1,true)) then return end
    local dir=download_root(value)
    if not dir then return end
    local unc=windows and dir:sub(1,2)=='//'
    dir=dir:gsub('/+','/')
    if unc then dir='/'..dir end
    while dir:find('/./',1,true) do dir=dir:gsub('/%./','/') end
    return (dir:gsub('/%.$',''))
end
local function managed_root()
    local data=windows and os.getenv('LOCALAPPDATA') or not windows and os.getenv('XDG_DATA_HOME')
    if not windows and (not data or data=='') then
        local home=os.getenv('HOME')
        if home and home~='' then data=home..'/.local/share' end
    end
    return data and data~='' and (data..(windows and '/KAIRO/Soulseek' or '/kairo/soulseek'))
end
local managed_label_root
function X.soulseek_cache_label(value,title)
    if type(value)~='string' then return end
    local path_case=windows and value:lower() or value
    if not path_case:find('soulseek',1,true) then return end
    local full=cache_label_path(value)
    if not full then return end
    if managed_label_root==nil then
        local root=cache_label_path(managed_root())
        managed_label_root=root and (windows and root:lower() or root) or false
    end
    if not managed_label_root then return end
    local key=windows and full:lower() or full
    if key==managed_label_root then return 'Soulseek','Soulseek' end
    local prefix=managed_label_root..'/'
    if key:sub(1,#prefix)~=prefix then return end
    local profile,relative=key:sub(#prefix+1):match('^(%x+)(.*)$')
    if not profile or #profile~=64 or (relative~='' and relative:sub(1,1)~='/') then return end
    if relative=='' then return 'Soulseek profile','Soulseek profile' end
    if relative=='/downloads' then return 'Soulseek downloads','Downloads' end
    local name=X.basename(full)
    if #name==64 and name:match('^%x+$') then return 'Soulseek folder','Folder' end
    local stem=X.title(name)
    if windows and type(title)=='string' then
        title=title:lower();stem=stem:lower()
        if title==name:lower() then return 'Soulseek',name end
    end
    if title==name or title==stem then return 'Soulseek',name end
    return 'Soulseek · '..name,name
end
local function batch_folder(root,relative)
    return root:gsub('/$','')..'/'..relative
end
local function config()
    local c=read(config_file)
    local port=tonumber(c.port or 5030)
    if not port or port<1 or port>65535 or port~=math.floor(port) then return end
    local f=io.open(key_file,'rb')
    if not f then return end
    local text=f:read(512) or '';f:close()
    local key=text:match('^X%-API%-Key: ([!-~]+)\r?\n?$')
    if not key or #key<16 or #key>255 then return end
    local dir=download_root(c.download_dir)
    local managed=S.managed_setup and (c.managed==platform_setup or (windows and c.managed=='windows-preview'))
    -- Jobs were keyed by the original port. A managed profile can move its
    -- HTTP listener without changing its slskd database or transfer history.
    local transfer_port=managed and tonumber(c.transfer_port) or port
    return {port=port,transfer_port=transfer_port,dir=dir,initial_dir=dir,managed=managed,signed_out=c.signed_out==true}
end
local function repaint()
    dirty=true
    if X.wake then X.wake('background') end
end
local function notify(message)
    toast(X.ui_text(message))
    repaint()
end
local function stage_request(data)
    if not data then return end
    request_serial=request_serial+1
    local file=path('~~/kairo-soulseek-'..utils.getpid()..'-'..request_serial..'.tmp')
    local f=io.open(file,'wb')
    if not f then return end
    local written,closed=f:write(data),f:close()
    if not written or not closed then os.remove(file);return end
    request_files[file]=true
    return file
end
local function discard_request(file)
    if file then os.remove(file);request_files[file]=nil end
end
local function request(c,method,endpoint,body,callback)
    local args={curl,'--disable','--silent','--noproxy','*','--connect-timeout','3','--max-time','24',
        '--request',method,'--write-out','\n%{http_code}','--header','@'..key_file}
    -- curl reads the key from disk so mpv diagnostics never contain its value.
    local input_file
    if body then
        input_file=stage_request(utils.format_json(body))
        if not input_file then callback(nil,'Soulseek request failed');return end
        args[#args+1]='--header';args[#args+1]='Content-Type: application/json'
        args[#args+1]='--data-binary';args[#args+1]='@'..input_file
    end
    args[#args+1]='http://127.0.0.1:'..c.port..'/api/v0'..endpoint
    mp.command_native_async({name='subprocess',args=args,playback_only=false,
        capture_stdout=true,capture_size=4*1024*1024},function(ok,response)
        discard_request(input_file)
        if X.quitting then return end
        local data,status
        if ok and response and response.status==0 and type(response.stdout)=='string' then
            data,status=response.stdout:match('^(.*)\n(%d%d%d)$')
            status=tonumber(status)
        end
        if not status then callback(nil,'Could not reach local slskd')
        elseif status==401 or status==403 then callback(nil,'slskd denied access',status)
        elseif status<200 or status>=300 then callback(nil,'Soulseek request failed',status)
        else callback(data~='' and utils.parse_json(data) or nil,nil,status) end
    end)
end

local function remote_parts(file)
    local raw=file:gsub('\\','/')
    return raw:match('^(.*)/[^/]+$') or '',raw:match('([^/]+)$') or ''
end
local function audio_files(files,prefix)
    local output,seen={},{}
    for _,file in ipairs(type(files)=='table' and files or {}) do
        if type(file)=='table' and type(file.filename)=='string' and #file.filename<=4096
            and not file.filename:find('%c') and type(file.size)=='number' and file.size>0 then
            local folder,name=remote_parts(file.filename)
            local ext=X.library_audio_extension(name)
            local filename=prefix and folder=='' and (prefix..'\\'..name) or file.filename
            if ext and not seen[filename] then
                output[#output+1]={filename=filename,filename_lower=filename:lower(),size=file.size,name=name,ext=ext,
                    duration=type(file.length)=='number' and file.length>0 and file.length<604800 and file.length or nil}
                seen[filename]=true
            end
        end
    end
    return output
end
local lossless={flac=true,alac=true,ape=true,wav=true,wv=true,aiff=true,aif=true,tta=true}
X.soulseek_formats={'All formats','Lossless','FLAC','MP3'}

-- Keep the peer query and full folder listing intact. All required terms
-- must occur on the same track's path, even in a mixed album.
local function terms(text)
    local words={}
    for word in text:lower():gmatch('[^%s,]+') do words[#words+1]=word end
    return words
end
local function matches_words(file,required,excluded)
    local path=file.filename_lower or file.filename:lower()
    file.filename_lower=path
    for _,word in ipairs(required) do
        if not path:find(word,1,true) then return false end
    end
    for _,word in ipairs(excluded) do
        if path:find(word,1,true) then return false end
    end
    return true
end
local function filter_results()
    local selected=mode=='soulseek' and S.visible_results[sel]
    local visible,positions={},{}
    local required,excluded=terms(S.include_words),terms(S.exclude_words)
    local by_words=#required>0 or #excluded>0
    local format=S.format
    local all=not format or format=='All formats'
    for _,group in ipairs(S.results) do
        if not S.free_slot or group.free_slot then
            local files,formats={},{}
            for _,file in ipairs(group.files) do
                local ext=file.ext:upper()
                if (all or (format=='Lossless' and lossless[file.ext]) or format==ext)
                    and (not by_words or matches_words(file,required,excluded)) then
                    files[#files+1]=file
                    formats[ext]=true
                end
            end
            if #files>0 then
                positions[group.key]=#visible+1
                visible[#visible+1]={key=group.key,title=group.title,username=group.username,folder=group.folder,
                    files=files,all_files=group.files,formats=formats,free_slot=group.free_slot,queue_length=group.queue_length}
            end
        end
    end
    S.visible_results=visible
    S.result_positions=positions
    if mode=='soulseek' then
        sel=selected and positions[selected.key] or clamp(sel,1,math.max(1,#visible))
    end
end

function X.soulseek_filter(format,free_slot)
    S.format=format;S.free_slot=free_slot
    filter_results()
    offset=0
    S.align_selection=true
    repaint()
end

function X.soulseek_filter_words(include,exclude)
    if S.include_words==include and S.exclude_words==exclude then return end
    S.include_words,S.exclude_words=include,exclude
    X.soulseek_filter(S.format,S.free_slot)
    S.align_selection=true
end

local function folder_key(name)
    return (name:gsub('\\','/'):gsub('/+','/'):gsub('/+$',''):lower())
end
local function folder_title(folder,fallback)
    local parent,leaf=folder:match('([^/]+)/([^/]+)$')
    leaf=leaf or folder:match('([^/]+)$') or fallback
    if parent and (leaf:lower():match('^cd[%s._%-]*%d+') or leaf:lower():match('^dis[ck][%s._%-]*%d+')
        or lossless[leaf:lower()] or leaf:lower()=='mp3') then return parent..'  ·  '..leaf end
    return leaf
end
local function sort_tracks(files,tie)
    if #files<2 then return end
    tie=tie or 'filename'
    -- Natural sorting normalizes every digit run. Compute each key once per
    -- batch and release the scratch table before retaining transfer state.
    local keys={}
    for _,file in ipairs(files) do keys[file]=X.natural(file.name) end
    table.sort(files,function(a,b)
        local l,r=keys[a],keys[b]
        if l==r then return a[tie]<b[tie] end
        return l<r
    end)
end
local function group_results(responses)
    local rows,groups={},{}
    for _,peer in ipairs(responses) do
        if type(peer)=='table' and type(peer.username)=='string' and #peer.username<=255 then
            for _,file in ipairs(audio_files(peer.files)) do
                local folder=remote_parts(file.filename)
                local key=peer.username..'\n'..folder_key(folder)
                local group=groups[key]
                if not group then
                    local title=folder_title(folder,file.name)
                    local remote_folder=file.filename:match('^(.*)[/\\][^/\\]+$')
                    group={seen={},key=key,title=title,username=peer.username,folder=remote_folder,files={},
                        free_slot=peer.hasFreeUploadSlot==true,queue_length=tonumber(peer.queueLength)}
                    groups[key]=group
                    rows[#rows+1]=group
                end
                local name=folder_key(file.filename)
                if not group.seen[name] then
                    group.seen[name]=true
                    group.files[#group.files+1]=file
                end
            end
        end
    end
    for _,group in ipairs(rows) do group.seen=nil;sort_tracks(group.files) end
    table.sort(rows,function(a,b)
        if a.free_slot~=b.free_slot then return a.free_slot end
        if #a.files~=#b.files then return #a.files>#b.files end
        return a.key<b.key
    end)
    return rows
end
local function search_failed(message)
    S.searching=false
    S.search_status=message or 'Soulseek request failed'
    if X.activity_log then X.activity_log('Soulseek','Search failed','Check the slskd connection and sign-in','error') end
    repaint()
end
local function poll_search(job)
    if job~=S.search or X.quitting then return end
    request(job.config,'GET','/searches/'..job.id..'?includeResponses=true',nil,function(data,err)
        if job~=S.search then return end
        if err or type(data)~='table' then search_failed(err);return end
        if type(data.responses)=='table' then
            local count=#data.responses
            local files_total=0
            for _,resp in ipairs(data.responses) do
                if type(resp)=='table' and type(resp.files)=='table' then files_total=files_total+#resp.files end
            end
            if count~=job.last_resp_count or files_total~=job.last_files_total then
                job.last_resp_count,job.last_files_total=count,files_total
                S.results=group_results(data.responses)
                filter_results()
            end
        end
        S.searching=not data.isComplete and mp.get_time()<job.until_time
        S.search_status=S.searching and 'Searching Soulseek…' or (#S.results==0 and 'No audio matches' or nil)
        if S.searching then mp.add_timeout(.8,function() poll_search(job) end)
        elseif X.activity_log then
            X.activity_log('Soulseek',data.isComplete and 'Search complete' or 'Search time limit reached',
                #S.results..' folders | '..#S.visible_results..' after filters',data.isComplete and 'info' or 'warn')
        end
        repaint()
    end)
end
function X.soulseek_submit(text)
    local c=S.config
    local query=text:match('^%s*(.-)%s*$')
    if not S.configured or not c or S.signing_out then return end
    if query=='' or #query>256 or query:find('%c') then
        notify('Enter an artist or album')
        return
    end
    local old=S.search
    local job={config=c,until_time=mp.get_time()+22}
    S.search=job
    S.query=query
    S.draft=nil
    S.results={};S.visible_results={};S.result_positions=nil
    S.searching=true
    S.search_status='Searching Soulseek…'
    sel=1;offset=0;repaint()
    if old and old.id then request(old.config,'DELETE','/searches/'..old.id,nil,function() end) end
    request(c,'POST','/searches',{searchText=query,fileLimit=1000,responseLimit=100},function(data,err,status)
        if S.search~=job then
            if type(data)=='table' and uuid(data.id) then request(c,'DELETE','/searches/'..data.id,nil,function() end) end
            return
        end
        if err or type(data)~='table' or not uuid(data.id) then
            search_failed(status==409 and 'slskd is not connected to Soulseek' or err);return
        end
        job.id=data.id
        poll_search(job)
    end)
end
function X.soulseek_clear_search()
    local search=S.search
    S.search=nil;S.query='';S.draft=nil;S.results={};S.visible_results={};S.result_positions=nil;S.searching=false;S.search_status=nil
    sel=1;offset=0
    if search and search.id then request(search.config,'DELETE','/searches/'..search.id,nil,function() end) end
    repaint()
end
local function reload_config()
    -- Large transfer histories are only needed when opening Soulseek.
    if not jobs then jobs=read(jobs_file) end
    local new=config()
    if S.config and new and new.port==S.config.port and new.transfer_port==S.config.transfer_port and new.dir==S.config.initial_dir
        and new.managed==S.config.managed and new.signed_out==S.config.signed_out then return end
    if S.config then
        S.search=nil;S.searching=false;S.search_status=nil;S.query='';S.draft=nil;S.results={};S.visible_results={};S.result_positions=nil;S.download_status={}
        S.include_words,S.exclude_words='',''
    end
    S.config=new
    S.configured=new~=nil and not new.managed
end
local connection_errors={
    [3]='Sign in to Soulseek to continue',
    [5]='Could not sign in to Soulseek',
    [6]='Soulseek setup is open in another KAIRO window',
    [7]='Could not download the Soulseek component',
    [8]='Soulseek sign-in needs Zenity or KDialog',
    [9]='Soulseek needs your distribution’s ICU runtime',
    [10]='Finish current Soulseek downloads before changing the folder',
    [11]='Choose a writable download folder',
    [12]='Could not change the Soulseek download folder',
    [13]='Could not update sharing',
    [14]='Choose a readable folder outside KAIRO’s private configuration',
    [15]='This folder is already shared by slskd',
    [16]='Could not create a download folder',
    [17]='Restore the original download location to resume or retry',
    [18]='Finish active Soulseek transfers before signing out',
    [19]='Could not sign out of Soulseek',
    [20]='Could not open the Soulseek sign-in',
    [21]='Could not reach local slskd',
}
local function deliver_sign_in(ready,login)
    local file=io.open(ready,'rb')
    if not file then return false end
    local endpoint=file:read(4096)
    file:close()
    if windows then
        if not endpoint or #endpoint~=47 or not endpoint:match('^kairo%-soulseek%-%x+$') then return false end
        endpoint='\\\\.\\pipe\\'..endpoint
    elseif not endpoint or endpoint:sub(1,1)~='/' or endpoint:find('%c')
        or not endpoint:match('/kairo%-soulseek%-signin%-[%w_%-]+/credentials$') then return false end
    local stream=io.open(endpoint,windows and 'wb' or 'r+b')
    if not stream then return false end
    if stream:write(utils.format_json(login)..'\n') and stream:flush() then return stream end
    stream:close()
    return false
end
local function managed_action(action,input,callback,login)
    local input_file=stage_request(input)
    if input and not input_file then callback(4);return end
    local language=prefs.language
    local culture=language=='Português' and 'pt' or ((language=='Japanese only' or language=='JP / EN') and 'ja' or 'en')
    local args
    if windows then
        local powershell=(system_root and system_root..'\\System32\\WindowsPowerShell\\v1.0\\' or '')..'powershell.exe'
        args={powershell,'-NoLogo','-NoProfile','-NonInteractive','-STA','-ExecutionPolicy','Bypass',
            '-File',startup_helper,'-ConfigDir',path('~~/'),'-Action',action,'-Language',culture}
    else
        args={'python3',startup_helper,'--config-dir',path('~~/'),'--action',action,'--language',culture}
    end
    if input_file then
        args[#args+1]=windows and '-InputFile' or '--input-file'
        args[#args+1]=input_file
    end
    local delivery,ready,stream,progress
    if login then
        -- Credentials travel only through the pipe. The marker may then name
        -- the temporary download directory, never an arbitrary path.
        local root=managed_root()
        local archive
        progress=mp.add_periodic_timer(1,function()
            if not stream or not root then return end
            if not archive then
                local file=io.open(input_file,'rb')
                if not file then return end
                local stage=(file:read(128) or ''):match('^download:([%w_%-]+)$')
                file:close()
                if not stage then return end
                archive=root..'/'..stage..'/slskd.zip'
            end
            local info=utils.file_info(archive)
            local bytes=info and info.size
            if S.setup_bytes~=bytes then S.setup_bytes=bytes;repaint() end
        end)
        ready=input_file..'.ready'
        request_files[ready]=true
        local deadline=mp.get_time()+16
        delivery=mp.add_periodic_timer(.08,function()
            stream=mp.get_time()<deadline and deliver_sign_in(ready,login)
            if stream or mp.get_time()>=deadline then
                login=nil
                delivery:kill()
            end
        end)
    end
    mp.command_native_async({name='subprocess',args=args,playback_only=false,
        capture_stdout=action~='DownloadFolder' and action~='SignOut'},function(ok,result)
        if progress then progress:kill();S.setup_bytes=nil end
        if stream then stream:close() end
        if delivery then delivery:kill();login=nil;discard_request(ready) end
        discard_request(input_file)
        if not X.quitting then callback(ok and result and result.status,result and result.stdout) end
    end)
end
local refresh_folder
local function read_shared(c)
    managed_action('GetSharedFolder',nil,function(status,stdout)
        if S.config~=c or S.changing_share then return end
        local reply=status==0 and type(stdout)=='string' and utils.parse_json(stdout)
        if type(reply)=='table' then c.share=download_root(reply.shared) or false end
        repaint()
    end)
end
local function scan_shared(c,attempt)
    request(c,'PUT','/shares',nil,function(_,err,status)
        if S.config~=c then return end
        if status==409 and attempt<8 then
            mp.add_timeout(1,function() if S.config==c then scan_shared(c,attempt+1) end end)
            return
        end
        S.changing_share=false
        c.scan_needed=err~=nil
        notify(err and 'Folder saved. The share scan could not start' or 'Share scan started')
    end)
end

function X.soulseek_rescan_share()
    local c=S.config
    if not c or not c.managed or not S.configured or S.changing_share then return end
    S.changing_share=true
    scan_shared(c,1)
    repaint()
end

function X.soulseek_apply_share()
    local c=S.config
    local selected=S.share_selection
    if not c or not c.managed or not S.configured or S.changing_share or selected==nil then return end
    S.share_selection=nil
    back()
    S.changing_share=true;repaint()
    managed_action('SharedFolder',selected,function(status,stdout)
        if S.config~=c then S.changing_share=false;return end
        local reply=status==0 and type(stdout)=='string' and utils.parse_json(stdout)
        if type(reply)~='table' then
            S.changing_share=false
            notify(connection_errors[status] or 'Could not update sharing')
            return
        end
        c.share=download_root(reply.shared) or false
        refresh_folder(c)
        scan_shared(c,1)
    end)
end

function X.soulseek_choose_share(remove,folder)
    local c=S.config
    if not c or not c.managed or not S.configured or S.changing_share then return end
    local origin=mode
    local function confirm(selected)
        if selected==nil or mode~=origin or S.config~=c then return end
        S.share_selection=selected
        set_mode('soulseek-share')
        if input_mode=='keyboard' then X.collection_focus='soft1' end
    end
    if remove then confirm('')
    elseif folder then confirm(folder)
    else X.folder_dialog('Choose folder to share on Soulseek',confirm,c.share or c.dir) end
end
function X.soulseek_share_folder(folder)
    if S.changing_share then notify('Updating downloads…');return end
    if folder then
        local info=utils.file_info(folder)
        if not info or not info.is_dir then notify('Folder unavailable');return end
    end
    if not S.configured then reload_config() end
    if S.config and not S.config.managed then
        notify('Shared folders managed by slskd');return
    end
    if S.configured then X.soulseek_choose_share(false,folder);return end
    if not S.managed_setup then notify('Shared folders managed by slskd');return end
    S.requested_share={folder=folder}
    set_mode('soulseek-connection')
    if S.config and not S.config.signed_out then X.soulseek_connect()
    else notify('Sign in to Soulseek to continue') end
end
refresh_folder=function(c,callback)
    request(c,'GET','/options',nil,function(data,err)
        if S.config~=c then if callback then callback() end;return end
        local dir=type(data)=='table' and type(data.directories)=='table' and download_root(data.directories.downloads)
        if dir then c.dir=dir end
        c.has_shares=type(data)=='table' and type(data.shares)=='table'
            and type(data.shares.directories)=='table' and #data.shares.directories>0 or false
        if callback then callback(dir,err) end
        repaint()
    end)
end
local function submit_library_query()
    if mode~='soulseek' or not S.configured or not S.library_query then return end
    local query=S.library_query
    S.library_query=nil
    S.include_words,S.exclude_words='',''
    X.soulseek_filter('All formats',false)
    X.soulseek_submit(query)
end
local function set_account(c,name)
    c.username=type(name)=='string' and name~='' and #name<=255 and not name:find('%c') and name or nil
end
function X.soulseek_check_connection()
    local c=S.config
    if not c or c.signed_out or S.connecting or S.checking_connection or S.signing_out then return end
    if c.managed then read_shared(c) end
    S.checking_connection=true
    S.connection_status='Checking Soulseek connection…'
    request(c,'GET','/server',nil,function(data,err)
        S.checking_connection=false
        if S.config~=c or S.connecting or S.signing_out then return end
        local connected=type(data)=='table' and data.isLoggedIn==true
        set_account(c,connected and data.username or (c.managed and c.username))
        if c.managed then S.configured=connected end
        S.connection_status=connected and 'Connected to Soulseek' or err or 'Soulseek is offline'
        X.activity_log('Soulseek',S.connection_status)
        if connected and c.managed then refresh_folder(c) end
        repaint()
    end)
    repaint()
end
function X.soulseek_connect(sign_in,login)
    if S.connecting or S.signing_out or not S.managed_setup
        or (S.config and (not S.config.managed or (S.config.signed_out and not sign_in))) then return end
    S.connecting=true
    S.configured=false
    S.connection_status=sign_in and 'Setting up Soulseek…' or 'Connecting to Soulseek…'
    X.activity_log('Soulseek',S.connection_status)
    managed_action(sign_in and 'SignIn' or 'Start',login and 'in-player',function(status,stdout)
        S.connecting=false
        reload_config()
        S.configured=status==0 and S.config~=nil
        S.connection_status=nil
        if not S.configured and status~=2 then
            S.connection_status=connection_errors[status] or (not windows and (not status or status==127 or status==-1)
                and 'Soulseek setup needs Python 3' or 'Could not start Soulseek')
        end
        if S.configured then
            local reply=type(stdout)=='string' and utils.parse_json(stdout)
            set_account(S.config,type(reply)=='table' and reply.username)
            refresh_folder(S.config);read_shared(S.config)
        end
        X.activity_log('Soulseek',S.configured and 'Connected to Soulseek' or S.connection_status or 'Sign-in cancelled')
        submit_library_query()
        if S.configured and S.requested_share and mode=='soulseek-connection' then
            local request=S.requested_share
            S.requested_share=nil
            X.soulseek_choose_share(false,request.folder)
        end
        repaint()
    end,login)
    repaint()
end
function X.soulseek_can_sign_out()
    local c=S.config
    return c and c.managed and not c.signed_out and not S.connecting and not S.signing_out
        and not S.queueing and not S.transfer_busy and not S.changing_folder and not S.changing_share
end
function X.soulseek_sign_out()
    if not X.soulseek_can_sign_out() then return end
    S.signing_out=true
    S.connection_status='Signing out…'
    repaint()
    managed_action('SignOut',nil,function(status)
        S.signing_out=false
        if status==0 then
            reload_config()
            S.configured=false
            S.connection_status=nil
            notify('Signed out of Soulseek')
            X.activity_log('Soulseek','Signed out of Soulseek')
        else
            X.activity_log('Soulseek',connection_errors[status] or 'Could not sign out of Soulseek')
            S.connection_status=nil
            if status~=18 then X.soulseek_check_connection() end
            notify(connection_errors[status] or 'Could not sign out of Soulseek')
        end
    end)
end
function X.soulseek_open(query)
    reload_config()
    S.library_query=type(query)=='string' and query or nil
    set_mode('soulseek',false,S.library_query~=nil)
    if S.config and S.config.managed then X.soulseek_connect() end
    submit_library_query()
    if not S.config and S.managed_setup and input_mode=='keyboard' then X.collection_focus='soulseek-action-sign-in' end
end
function X.soulseek_open_folder(group)
    local previous=mode=='soulseek-folder' and S.folder and S.folder.group==group and S.folder
    S.folder={title=group.title,username=group.username,remote=group.folder,
        files=previous and previous.files or group.files,complete=false,queued=previous and previous.queued or {}}
    local view=S.folder
    view.group=group
    if not previous then set_mode('soulseek-folder') end
    local c=S.config
    if not c or not group.folder then
        view.status='Only search matches are available'
        repaint()
        return
    end
    view.loading=true
    view.status='Reading peer folder…'
    request(c,'POST','/users/'..escape_segment(group.username)..'/directory',{directory=group.folder},function(data,err)
        if view~=S.folder then return end
        local rows,seen={},{}
        local target=folder_key(group.folder)
        local dirs=type(data)=='table' and (data.directories or (data.files and {data}) or data) or {}
        local function merge(files)
            for _,file in ipairs(files) do
                local key=folder_key(file.filename)
                if folder_key(remote_parts(file.filename))==target and not seen[key] then
                    seen[key]=true;rows[#rows+1]=file
                end
            end
        end
        if type(dirs)=='table' then
            for _,dir in ipairs(dirs) do
                if type(dir)=='table' then
                    local name=dir.name or dir.directory or (dir==data and group.folder)
                    if type(name)=='string' and folder_key(name)==target then
                        merge(audio_files(dir.files,group.folder:gsub('[/\\]+$','')))
                    end
                end
            end
        end
        local selected=mode=='soulseek-folder' and view.files[sel] and view.files[sel].filename
        -- A complete folder is explicitly browsable in full. On a failed
        -- or partial listing, "Save matches" must respect every filter.
        view.complete=#rows>0
        for _,file in ipairs(group.all_files or group.files) do
            if not seen[folder_key(file.filename)] then view.complete=false;break end
        end
        if view.complete then sort_tracks(rows) else rows=group.files end
        view.files=rows
        view.loading=false
        if X.activity_log then
            X.activity_log('Soulseek',(view.complete and 'Folder loaded' or 'Partial folder')..' ('..#rows..')')
        end
        if view.complete then view.status=nil else view.status=err or 'Only search matches are available' end
        if mode=='soulseek-folder' then
            if selected then
                for i,file in ipairs(rows) do if file.filename==selected then sel=i;break end end
            end
            S.align_selection=true
        end
        repaint()
    end)
end

local function save_job(row)
    table.insert(jobs,1,row)
    if not write(jobs_file,jobs) then
        notify('Download queued in slskd; KAIRO could not save it')
        return false
    end
    return true
end
local function safe_folder_name(name)
    return type(name)=='string' and name~='' and #name<=172 and not name:find('[%c<>:"/\\|?*]')
        and not name:match('[. ]$')
end

local jobs_disk_cache
local function external_destination(dir,name)
    local occupied={}
    local disk_jobs
    local info=utils.file_info(jobs_file)
    if info and jobs_disk_cache and jobs_disk_cache.mtime==info.mtime and jobs_disk_cache.size==info.size then
        disk_jobs=jobs_disk_cache.data
    else
        disk_jobs=read(jobs_file)
        if info then jobs_disk_cache={mtime=info.mtime,size=info.size,data=disk_jobs} end
    end
    for _,list in ipairs({jobs,disk_jobs}) do
        for _,job in ipairs(list) do
            if type(job)=='table' and type(job.folder)=='string' then occupied[X.key(job.folder)]=true end
        end
    end
    for i=1,1000 do
        local candidate=i==1 and name or (name..' ('..i..')')
        local full=batch_folder(dir,candidate)
        if not occupied[X.key(full)] and not utils.file_info(full) then return candidate end
    end
end

-- Only display known categories. Raw peer errors can contain paths or credentials.
local function transfer_reason(file)
    local exception=type(file.exception)=='table' and file.exception.message or file.exception
    local parts={}
    for _,key in ipairs({'state','error','reason','message','failureReason'}) do
        if type(file[key])=='string' then parts[#parts+1]=file[key] end
    end
    if type(exception)=='string' then parts[#parts+1]=exception end
    local message=table.concat(parts,' '):lower()
    for _,pair in ipairs({
        {'timed out','Connection timed out'},{'timeout','Connection timed out'},
        {'offline','Peer offline'},{'not online','Peer offline'},
        {'not shared','File no longer shared'},{'file not found','File not found'},
        {'no space','Disk full'},{'disk full','Disk full'},
        {'queue full','Peer queue full'},{'queue limit','Peer queue limit reached'},
        {'refused','Connection refused'},{'disconnect','Connection lost'},
        {'denied','Access denied'},{'rejected','Request rejected'},
        {'banned','Blocked by peer'},{'duplicate','Already queued'},
    }) do
        if message:find(pair[1],1,true) then return pair[2] end
    end
    return 'No specific reason reported'
end

function X.soulseek_download(view,files,stay)
    local c=S.config
    if not S.configured or S.signing_out or S.queueing or S.changing_folder or S.transfer_busy or #files==0 then return end
    if not c or not c.dir then notify('Set the slskd download folder first');return end
    if #files>1000 then notify('Choose a smaller folder');return end
    local name=view.title:gsub('[%c<>:"/\\|?*]','_'):gsub('[. ]+$',''):gsub('^ +','')
    if #name>160 or name=='' then name='Album' end
    if windows then
        local device=(name:upper():match('^[^.]+') or ''):gsub(' +$','')
        if device and (device=='CON' or device=='PRN' or device=='AUX' or device=='NUL' or device:match('^[CL][OP][MT]%d$')) then name='_'..name end
    end
    local destination=c.managed and name or external_destination(c.dir,name)
    if not destination then notify(connection_errors[16]);return end
    local payload={}
    for _,file in ipairs(files) do payload[#payload+1]={filename=file.filename,size=file.size} end
    S.sending=stay and files[1].filename or nil
    S.queueing=true;repaint()
    local body={username=view.username,files=payload,options={destination=destination}}
    local function queued(root,relative,data,err)
        S.queueing=false;S.sending=nil;repaint()
        local batch=type(data)=='table' and data.batch
        local rejected={}
        local failures=type(data)=='table' and type(data.failures)=='table' and #data.failures or 0
        if err or not root or not safe_folder_name(relative) or type(batch)~='table' or not uuid(batch.id) or failures>=#files then
            if X.activity_log then X.activity_log('Soulseek','Queue request failed',#files..' files requested. Check slskd and download folder','error') end
            local failure=failures>0 and data.failures[1]
            local reason=type(failure)=='table' and transfer_reason(failure)
            notify(err or (reason and X.ui_text('Could not queue')..'  ·  '..X.ui_text(reason)) or 'slskd did not queue any files')
            return
        end
        if failures>0 then
            for _,failure in ipairs(data.failures) do
                if type(failure)=='table' and type(failure.filename)=='string' then rejected[failure.filename]=transfer_reason(failure) end
            end
        end
        if X.activity_log then X.activity_log('Soulseek','Download queued',
            (#files-failures)..' accepted | '..failures..' rejected',failures>0 and 'warn' or 'info') end
        local job={id=batch.id,port=c.transfer_port,relative=relative,root=root,folder=batch_folder(root,relative),layout=2,
            title=#files==1 and files[1].name or view.title,username=view.username,
            requested=#files,failed=failures,rejected=rejected,expected={}}
        for _,file in ipairs(files) do job.expected[file.filename]=file.size end
        local stored=save_job(job)
        if stored then notify(failures>0 and 'Some files could not be queued' or 'Queued in Soulseek') end
        if stay and stored then
            view.queued=view.queued or {}
            view.queued[files[1].filename]=true
            repaint()
        elseif mode=='soulseek-folder' and view==S.folder then X.soulseek_open_downloads() end
    end
    if c.managed then
        local encoded=utils.format_json(body)
        if not encoded then queued(nil,nil,nil,'Soulseek request failed');return end
        managed_action('QueueDownload',encoded,function(status,stdout)
            local reply=status==0 and type(stdout)=='string' and utils.parse_json(stdout)
            local root=type(reply)=='table' and download_root(reply.download_dir)
            if root and S.config==c then c.dir=root end
            queued(root,type(reply)=='table' and reply.destination,type(reply)=='table' and reply.response,connection_errors[status])
        end)
    else
        local root=c.dir
        request(c,'POST','/transfers/downloads/batches',body,function(data,err) queued(root,destination,data,err) end)
    end
end

local function valid_job(job,c)
    if type(job)~='table' or not uuid(job.id) or job.port~=c.transfer_port
        or type(job.title)~='string'
        or type(job.requested)~='number' or job.requested<=0 or job.requested>1000 then return false end
    if job.layout==2 then
        if not safe_folder_name(job.relative) then return false end
    elseif type(job.relative)~='string' or not job.relative:match('^KAIRO/%d+%-%d+%-%d+/[^/\\]+$')
        or job.relative:match('/[.][.]?$') or job.relative:find('%c') then return false end
    local root=download_root(job.root or c.initial_dir)
    return root~=nil and job.folder==batch_folder(root,job.relative)
end
function X.soulseek_downloads()
    local c=S.config
    local visible={}
    if c then
        for _,job in ipairs(jobs) do
            if valid_job(job,c) then visible[#visible+1]=job end
        end
    end
    return visible
end
local function transfer_phase(file)
    local state=type(file.state)=='string' and file.state or ''
    local function has(flag)
        return (', '..state..', '):find(', '..flag..', ',1,true)~=nil
    end
    if has('Succeeded') then return 'complete' end
    if has('Cancelled') or has('Canceled') then return 'cancelled' end
    if file.nextAttemptAt then return 'retry' end
    if has('Completed') or has('Errored') or has('TimedOut') or has('Rejected') then return 'failed' end
    if has('InProgress') then return 'active' end
    if has('Remotely') then return 'remote' end
    return 'waiting'
end

local function transfer_state(job,batches)
    local state={finished=0,failed=0,bytes=0,size=0,files={},active=0,remote=0,retry=0,paused=0,cancelled=0}
    local expected=type(job.expected)=='table' and job.expected or {}
    local known=0
    for _ in pairs(expected) do known=known+1 end
    local rejected=type(job.rejected)=='table' and job.rejected or {}
    local function rejected_reason(remote)
        return type(rejected[remote])=='string' and rejected[remote] or nil
    end
    local paused=type(job.paused)=='table' and job.paused or {}
    local attempts=type(job.retry_by_file)=='table' and job.retry_by_file or {}
    local entries={}
    local function record(raw,attempt)
        local remote=type(raw)=='table' and raw.filename
        local size=remote and tonumber(raw.size)
        if type(remote)~='string' or #remote>4096 or remote:find('%c') or not size or size<=0
            or ((known==job.requested or expected[remote]) and expected[remote]~=size) then return end
        if attempt and attempts[remote]~=attempt then return end
        local _,name=remote_parts(remote)
        local phase=transfer_phase(raw)
        if not attempt and rejected[remote] then phase='rejected' end
        if phase=='cancelled' and paused[remote]==raw.id and uuid(raw.id) then phase='paused' end
        entries[remote]={name=name,remote=remote,size=size,bytes=math.max(0,math.min(size,tonumber(raw.bytesTransferred) or 0)),
            reason=(phase=='failed' or phase=='retry') and transfer_reason(raw) or (phase=='rejected' and rejected_reason(remote) or nil),
            id=uuid(raw.id) and raw.id or nil,phase=phase,speed=tonumber(raw.averageSpeed),position=tonumber(raw.placeInQueue)}
    end
    local base=batches[job.id]
    local peer=job.username or (base and base.username)
    if not peer then for _,batch in pairs(batches) do if batch.username then peer=batch.username;break end end end
    if type(peer)=='string' and peer~='' and #peer<=255 and not peer:find('%c') then state.peer=peer end
    for _,raw in ipairs(base and base.transfers or {}) do record(raw) end
    for remote in pairs(rejected) do
        if not entries[remote] then
            local _,name=remote_parts(remote)
            entries[remote]={name=name,remote=remote,size=expected[remote] or 0,bytes=0,phase='rejected',reason=rejected_reason(remote)}
        end
    end
    -- Later batches only replace the specific tracks requeued by KAIRO.
    local recovered={}
    for id,data in pairs(batches) do
        if id~=job.id then
            for _,raw in ipairs(data.transfers or {}) do
                local remote=type(raw)=='table' and raw.filename
                local attempt=remote and attempts[remote]
                if type(attempt)=='table' and attempt.id==id and tonumber(raw.size)==attempt.size then
                    record(raw,attempt)
                    recovered[remote]=true
                end
            end
        end
    end
    for remote,attempt in pairs(attempts) do
        if not recovered[remote] and type(attempt)=='table' and uuid(attempt.id) and type(attempt.size)=='number' then
            local _,name=remote_parts(remote)
            local pending=os.time()-(tonumber(attempt.started) or 0)<90 and not attempt.rejected
            if pending or batches[attempt.id] or not entries[remote] then
                entries[remote]={name=name,remote=remote,size=attempt.size,bytes=0,phase=pending and 'waiting' or 'rejected',reason=attempt.reason}
            end
        end
    end
    for remote,id in pairs(paused) do
        if not entries[remote] and expected[remote] and uuid(id) then
            local _,name=remote_parts(remote)
            entries[remote]={name=name,remote=remote,size=expected[remote],bytes=0,phase='paused',id=id}
        end
    end
    local rejected_total=0
    for _,file in pairs(entries) do
        local phase=file.phase
        if phase=='complete' then state.finished=state.finished+1;file.bytes=file.size
        elseif phase=='rejected' then rejected_total=rejected_total+1
        elseif phase=='failed' then state.failed=state.failed+1
        elseif state[phase]~=nil then state[phase]=state[phase]+1 end
        state.bytes=state.bytes+file.bytes
        state.size=state.size+file.size
        state.files[#state.files+1]=file
    end
    local original_rejected=0
    for _ in pairs(rejected) do original_rejected=original_rejected+1 end
    local untracked=math.max(0,(tonumber(job.failed) or 0)-original_rejected)
    state.failed=state.failed+rejected_total+math.min(math.max(0,job.requested-#state.files),untracked)
    sort_tracks(state.files,'remote')
    return state
end

local function fetch_transfer_batches(c,job,done)
    local ids,seen={job.id},{[job.id]=true}
    for _,attempt in pairs(type(job.retry_by_file)=='table' and job.retry_by_file or {}) do
        if type(attempt)=='table' and uuid(attempt.id) and not seen[attempt.id] then
            ids[#ids+1]=attempt.id
            seen[attempt.id]=true
        end
    end
    local batches,index,problem={},1
    local function next_batch()
        local id=ids[index]
        if not id or c~=S.config or X.quitting then done(batches,problem);return end
        index=index+1
        request(c,'GET','/transfers/downloads/batches/'..id,nil,function(data,err,status)
            if type(data)=='table' and type(data.transfers)=='table' then batches[id]=data
            elseif status~=404 then problem=err or 'Transfer history unavailable' end
            next_batch()
        end)
    end
    next_batch()
end

local verified_ready_by_job={}
local function ready_tracks(job,state,verify_disk)
    local ready,counts={},{}
    local added=type(job.imported_files)=='table' and job.imported_files or {}
    for _,file in ipairs(state.files or {}) do
        local name=windows and file.name:gsub('[%c<>:"/\\|?*]','_') or file.name
        file.local_name=name
        local key=windows and name:lower() or name
        counts[key]=(counts[key] or 0)+1
    end
    -- slskd can report success just before it moves the file. Match each
    -- completed track by name and size, and skip ambiguous collision names.
    local verified=verified_ready_by_job[job.id]
    if not verified then verified={};verified_ready_by_job[job.id]=verified end
    for _,file in ipairs(state.files or {}) do
        local name=file.local_name
        local key=windows and name:lower() or name
        if file.phase=='complete' and not added[file.remote] then
            file.local_status='Completed file not ready on disk'
            if counts[key]>1 then
                file.local_status='Downloaded names conflict'
            elseif X.library_audio_extension(name) then
                local filename=job.folder..'/'..name
                if not verify_disk and verified[file.remote]==filename then
                    file.local_status=nil
                    ready[#ready+1]={path=filename,remote=file.remote}
                else
                    local info=utils.file_info(filename)
                    if info and info.is_file and info.size==file.size then
                        verified[file.remote]=filename
                        file.local_status=nil
                        ready[#ready+1]={path=filename,remote=file.remote}
                    else
                        verified[file.remote]=nil
                    end
                end
            end
        end
    end
    return ready
end

local function finish_import(job,state)
    if type(job.imported_files)~='table' or not state.finished then return end
    local added=0
    for _ in pairs(job.imported_files) do added=added+1 end
    job.imported_count=added
    job.imported=added>0 and state.finished+state.failed+state.cancelled>=job.requested and added==state.finished
end

local function downloads_visible()
    return mode=='soulseek-downloads' or mode=='soulseek-transfer' or mode=='soulseek-cancel-download'
end

local download_timer
local function refresh_downloads()
    if download_timer then download_timer:kill();download_timer=nil end
    if not downloads_visible() or X.quitting or S.download_poll then return end
    local c=S.config
    if not c then return end
    local list={}
    if mode~='soulseek-downloads' and S.transfer and valid_job(S.transfer,c) then
        list[1]=S.transfer
    else
        for _,job in ipairs(X.soulseek_downloads()) do
            if not job.imported then list[#list+1]=job end
        end
    end
    local origin,selected=mode,S.transfer
    local index,changed=1,false
    S.download_poll=true
    local function step()
        if not downloads_visible() or X.quitting or c~=S.config or mode~=origin or selected~=S.transfer then
            S.download_poll=false
            if changed then repaint() end
            if not X.quitting and downloads_visible() then download_timer=mp.add_timeout(0,refresh_downloads) end
            return
        end
        local job=list[index]
        if not job then
            S.download_poll=false
            if changed then repaint() end
            if #list>0 then download_timer=mp.add_timeout(3,refresh_downloads) end
            return
        end
        index=index+1
        if job.imported and origin=='soulseek-downloads' then mp.add_timeout(0,step);return end
        fetch_transfer_batches(c,job,function(batches,problem)
            if c~=S.config or job.removed then step();return end
            local previous=S.download_status[job.id]
            local had_error=previous and previous.error
            local state
            if problem then
                state=previous or {files={}}
                state.error=problem
            else
                state=transfer_state(job,batches)
                if not next(batches) and #state.files==0 then state.error='Transfer history unavailable' end
                if not job.imported and not S.transfer_busy then
                    finish_import(job,state)
                    if job.imported and not write(jobs_file,jobs) then
                        notify('Library saved; transfer status could not be saved')
                    end
                end
            end
            state.ready=not job.imported and #ready_tracks(job,state) or 0
            if X.activity_log then
                if state.error and not had_error then
                    X.activity_log('Soulseek','Transfer status unavailable','Check slskd and transfer history','warn')
                elseif not state.error and (not previous or had_error or previous.failed~=state.failed or previous.finished~=state.finished)
                    and (state.failed>0 or state.finished+state.cancelled>=job.requested) then
                    X.activity_log('Soulseek',state.failed>0 and 'Files failed' or 'Transfer finished',
                        state.finished..' saved | '..state.failed..' failed | '..state.cancelled..' cancelled',
                        state.failed>0 and 'warn' or 'info')
                end
            end
            S.download_status[job.id]=state;changed=true
            step()
        end)
    end
    step()
end

function X.soulseek_removable(job)
    if not job or not S.config or not valid_job(job,S.config) or S.transfer_busy or S.queueing then return false end
    local state=S.download_status[job.id]
    return job.imported or (state and (state.error=='Transfer history unavailable'
        or (not state.error and state.finished+state.failed+state.cancelled>=job.requested)))
end

function X.soulseek_remove_history(job)
    if not X.soulseek_removable(job) then notify('Download status changed');return end
    for i,entry in ipairs(jobs) do
        if entry==job then
            table.remove(jobs,i)
            if not write(jobs_file,jobs) then
                table.insert(jobs,i,job)
                notify('Could not save the download change')
                return
            end
            job.removed=true
            S.download_status[job.id]=nil
            if S.transfer==job then S.transfer=nil end
            sel=math.max(1,math.min(sel,#X.soulseek_downloads()))
            offset=math.min(offset,sel-1)
            notify('Removed from Downloads. Files kept.')
            refresh_downloads()
            repaint()
            return
        end
    end
end

local function stoppable(file)
    return file.id and (file.phase=='active' or file.phase=='waiting' or file.phase=='retry' or file.phase=='remote')
end
local transfer_actions={'pause','resume','cancel','retry'}
local function transfer_available(file,action)
    if action=='pause' then return stoppable(file) end
    if action=='cancel' then return stoppable(file) or file.phase=='paused' end
    if action=='resume' then return file.phase=='paused' and file.size>0 end
    return action=='retry' and file.size>0
        and (file.phase=='failed' or file.phase=='rejected' or file.phase=='cancelled')
end

local function actionable_state(job)
    local state=S.download_status[job.id]
    if S.configured and not S.signing_out and state and not state.error and state.peer
        and not S.transfer_busy and not S.queueing and not S.changing_folder then
        return state
    end
end

local function target_tracks(state,remote,action)
    local files={}
    for _,file in ipairs(state.files) do
        if (not remote or remote==file.remote) and transfer_available(file,action) then files[#files+1]=file end
    end
    return files
end

function X.soulseek_transfer_options(job,file)
    local state=actionable_state(job)
    -- A poll replaces the whole state. Reuse its batch choices between polls,
    -- but always check busy flags before exposing any action.
    if state and not file and state.batch_options then return state.batch_options end
    local options={}
    if state then
        for _,action in ipairs(transfer_actions) do
            if file then
                if transfer_available(file,action) then options[#options+1]=action end
            else
                for _,track in ipairs(state.files) do
                    if transfer_available(track,action) then options[#options+1]=action;break end
                end
            end
        end
    end
    if state and not file then state.batch_options=options end
    return options
end

local function copy_map(old)
    local out={}
    for key,value in pairs(type(old)=='table' and old or {}) do out[key]=value end
    return out
end

local function controls_done(message)
    S.transfer_busy=false
    notify(message)
    if download_timer then download_timer:kill();download_timer=nil end
    refresh_downloads()
end

local function stop_downloads(c,job,files,state,action)
    local before_pause,before_expected,before_peer=job.paused,job.expected,job.username
    job.paused,job.expected=copy_map(before_pause),copy_map(before_expected)
    job.username=state.peer
    for _,file in ipairs(state.files) do if file.size>0 then job.expected[file.remote]=file.size end end
    for _,file in ipairs(files) do
        job.paused[file.remote]=action=='pause' and file.id or nil
    end
    if not write(jobs_file,jobs) then
        job.paused,job.expected,job.username=before_pause,before_expected,before_peer
        controls_done('Could not save the download change')
        return
    end
    local index,failed=1,false
    local function cancel_next()
        local file=files[index]
        if not file or c~=S.config then
            if failed and not write(jobs_file,jobs) then controls_done('Could not save the download change');return end
            controls_done(failed and 'Some downloads could not be stopped' or (action=='pause' and 'Pause requested' or 'Cancellation requested'))
            return
        end
        index=index+1
        if file.phase=='paused' then mp.add_timeout(0,cancel_next);return end
        local endpoint='/transfers/downloads/'..escape_segment(state.peer)..'/'..file.id..'?remove=false'
        request(c,'DELETE',endpoint,nil,function(_,err,status)
            if err then
                -- A lost response can follow an accepted cancellation. Keep
                -- the intent and let the next backend snapshot settle it.
                if status and status~=404 then job.paused[file.remote]=before_pause and before_pause[file.remote] end
                failed=true
            end
            cancel_next()
        end)
    end
    cancel_next()
end

local function new_batch_id()
    request_serial=request_serial+1
    local function part() return math.random(0,65535) end
    return ('%08x-%04x-4%03x-8%03x-%04x%04x%04x'):format(os.time(),utils.getpid()%65536,
        request_serial%4096,part()%4096,part(),part(),part())
end

local function restart_downloads(c,job,files,state)
    verified_ready_by_job[job.id]=nil
    local id=new_batch_id()
    local old_attempts,old_expected,old_added=job.retry_by_file,job.expected,job.imported_files
    local old_imported,old_peer=job.imported,job.username
    local root=download_root(job.root or c.initial_dir)
    local body={id=id,username=state.peer,files={},options={destination=job.relative}}
    job.retry_by_file,job.expected,job.imported_files=copy_map(old_attempts),copy_map(old_expected),copy_map(old_added)
    job.username=state.peer
    for _,file in ipairs(state.files) do
        if file.size>0 then job.expected[file.remote]=file.size end
        if file.phase=='complete' and old_imported then job.imported_files[file.remote]=true end
    end
    for _,file in ipairs(files) do
        body.files[#body.files+1]={filename=file.remote,size=file.size}
        job.expected[file.remote]=file.size
        job.retry_by_file[file.remote]={id=id,size=file.size,started=os.time()}
    end
    job.imported=false
    local function restore()
        job.retry_by_file,job.expected,job.imported_files=old_attempts,old_expected,old_added
        job.imported,job.username=old_imported,old_peer
    end
    if not write(jobs_file,jobs) then restore();controls_done('Could not save the download change');return end
    local function done(reply,err,definite)
        local batch=type(reply)=='table' and reply.batch
        if err or type(batch)~='table' or batch.id~=id then
            if definite then
                restore()
                if not write(jobs_file,jobs) then controls_done('Could not save the download change');return end
            end
            controls_done(err or 'Could not requeue the download')
            return
        end
        local rejected=0
        for _,failure in ipairs(type(reply.failures)=='table' and reply.failures or {}) do
            local attempt=type(failure)=='table' and job.retry_by_file[failure.filename]
            if attempt and attempt.id==id then attempt.rejected=true;attempt.reason=transfer_reason(failure);rejected=rejected+1 end
        end
        local changed=rejected>0
        if type(job.paused)=='table' then
            for _,file in ipairs(files) do
                if not job.retry_by_file[file.remote].rejected and job.paused[file.remote] then
                    job.paused[file.remote]=nil
                    changed=true
                end
            end
        end
        if changed and not write(jobs_file,jobs) then controls_done('Could not save the download change');return end
        controls_done(rejected>0 and 'Some downloads could not be requeued' or 'Download requeued')
    end
    if c.managed then
        local payload=utils.format_json({download_dir=root,request=body})
        if not payload then done(nil,'Could not requeue the download',true);return end
        managed_action('RetryDownload',payload,function(status,stdout)
            local reply=status==0 and type(stdout)=='string' and utils.parse_json(stdout)
            done(reply,connection_errors[status],status==17 or status==6)
        end)
    else
        request(c,'GET','/options',nil,function(data,err)
            local dir=type(data)=='table' and type(data.directories)=='table' and download_root(data.directories.downloads)
            if not dir or X.key(dir)~=X.key(root) then
                done(nil,err or connection_errors[17],true);return
            end
            request(c,'POST','/transfers/downloads/batches',body,function(reply,problem,status)
                done(reply,problem,status and status>=400 and status<500 and status~=409)
            end)
        end)
    end
end

function X.soulseek_control_transfer(job,remote,action)
    local c=S.config
    local state=actionable_state(job)
    if not c or not valid_job(job,c) or not state then return end
    local files=target_tracks(state,remote,action)
    if #files==0 then return end
    S.transfer_busy=true
    repaint()
    if action=='pause' or action=='cancel' then stop_downloads(c,job,files,state,action)
    else restart_downloads(c,job,files,state) end
end

function X.soulseek_open_downloads()
    if mode=='soulseek-transfer' then back();refresh_downloads();return end
    if mode=='soulseek-connection' or mode=='soulseek-folder' then back() end
    if mode~='soulseek-downloads' then set_mode('soulseek-downloads') end
    refresh_downloads()
end

function X.soulseek_open_transfer(job)
    S.transfer=job
    set_mode('soulseek-transfer')
    refresh_downloads()
end
function X.soulseek_show_download_folder()
    local dir=S.config and S.config.dir
    if dir then X.open_folder(dir) end
end
function X.soulseek_change_download_folder()
    local c=S.config
    if not c or not c.managed or not S.configured or S.queueing or S.changing_folder or S.transfer_busy then return end
    X.folder_dialog('Choose Soulseek download folder',function(selected)
        if not selected or S.config~=c or S.queueing or S.changing_folder or S.transfer_busy then return end
        S.changing_folder=true;repaint()
        managed_action('DownloadFolder',selected,function(status)
            if status~=0 then
                S.changing_folder=false
                notify(connection_errors[status] or 'Could not change the Soulseek download folder')
                return
            end
            refresh_folder(c,function(dir)
                S.changing_folder=false
                notify(dir and 'Soulseek download folder updated' or 'Could not verify the Soulseek download folder')
            end)
        end)
    end,c.dir)
end
function X.soulseek_import(job)
    local c=S.config
    local state=S.download_status[job.id]
    if not c or not valid_job(job,c) or job.imported or not state then return end
    local ready=ready_tracks(job,state,true)
    if #ready==0 then notify('No completed tracks are ready to add');return end
    local files={}
    for _,file in ipairs(ready) do files[#files+1]=file.path end
    if not X.library_add_downloads(job.folder,files) then return end
    if type(job.imported_files)~='table' then job.imported_files={} end
    for _,file in ipairs(ready) do job.imported_files[file.remote]=true end
    finish_import(job,state)
    state.ready=0
    if not write(jobs_file,jobs) then notify('Library saved; transfer status could not be saved') end
    repaint()
end
