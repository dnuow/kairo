local S={sources={},items={},trail={},page_history={},generation=0,limit=100}
X.media_servers=S
local windows=package.config:sub(1,1)=='\\'
local requests={}
local pages,page_age={},0
-- Session-only observations. A cached page does not establish reachability.
local offline={}
local function reachable(id,down)
    if not id then return end
    if down then offline[id]=true else offline[id]=nil end
end
function X.server_offline(id)
    return offline[id]==true
end

local function repaint()
    dirty=true
    if X.wake then X.wake('background') end
end

-- Only infer HTTP for an exact loopback host. Keep explicit schemes, ports and proxy prefixes.
function X.jellyfin_address(value)
    local scheme,rest=value:match('^([%a]+)://(.*)$')
    scheme=scheme and scheme:lower()
    local host,tail=(rest or value):match('^([^/?#]+)(.*)$')
    if not host then return value end
    local name=host:lower():gsub(':%d+$','')
    local loopback=name=='localhost' or name=='127.0.0.1' or name=='[::1]'
    if not scheme then
        if not loopback then return value end
        scheme='http'
        if not host:match(':%d+$') then host=host..':8096' end
    end
    if scheme~='http' and scheme~='https' then return value end
    local path=tail:match('^[^?#]*')
    local prefix=path:match('^(.-)/web/index%.html$') or path:match('^(.-)/web/?$')
    if prefix then
        -- Strip the browser route and fragment, not an explicitly configured
        -- query for the same host/prefix. The helper still owns and redacts it.
        tail=prefix..'/'..(tail:match('^(.-)#') or tail):sub(#path+1)
    end
    return scheme..'://'..host..tail,loopback
end

local function helper_args()
    local runtime=read(path('~~/kairo-runtime.json'))
    local configured=runtime.media_helper
    local args={}
    local bundled=false
    if type(configured)=='table' then
        for _,value in ipairs(configured) do
            if type(value)~='string' or value=='' or value:find('%z') then return end
            args[#args+1]=value
        end
    elseif type(configured)=='string' and configured~='' then args[1]=configured
    else
        local executable=path('~~/kairo-modules/system/assets/'..(windows and 'kairo-jams-peer.exe' or 'kairo-jams-peer'))
        if not utils.file_info(executable) then return end
        args[1]=executable
        bundled=true
    end
    if #args==0 then return end
    args[#args+1]='--media-request'
    return args,bundled
end

-- The packaged Linux helper links OpenSSL built with /usr/lib/ssl.
-- Keep the configured trust store, or find the distribution's PEM bundle
-- when the build-time default is missing. Leave other processes untouched.
local function linux_ca_env()
    if not utils.get_env_list or os.getenv('SSL_CERT_FILE') or os.getenv('SSL_CERT_DIR') then return end
    local function bundle(file)
        local info=utils.file_info(file)
        return info and info.is_file and info.size and info.size>0
    end
    if bundle('/usr/lib/ssl/cert.pem') then return end
    for _,file in ipairs({
        '/etc/ssl/certs/ca-certificates.crt',
        '/etc/pki/tls/certs/ca-bundle.crt',
        '/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem',
        '/etc/ssl/ca-bundle.pem',
        '/etc/ssl/cert.pem',
    }) do
        if bundle(file) then
            local env=utils.get_env_list()
            env[#env+1]='SSL_CERT_FILE='..file
            return env
        end
    end
end

-- Keep the activity log specific without copying server or provider text into it.
local tls_causes={
    ['tls name mismatch']='TLS hostname mismatch',
    ['tls certificate is not valid yet']='TLS certificate not yet valid',
    ['tls certificate expired']='TLS certificate expired',
    ['tls certificate expired or not yet valid']='TLS certificate outside validity period',
    ['self-signed tls certificate']='self-signed TLS certificate',
    ['untrusted tls certificate']='untrusted TLS certificate',
    ['tls issuer unavailable']='TLS issuer unavailable',
    ['tls certificate revoked']='TLS certificate revoked',
    ['tls certificate is not valid for server authentication']='wrong TLS certificate usage',
}
function X.media_server_request(request,callback)
    local clock=mp.get_time or os.clock
    local start=clock()
    local actions={list='List',browse='Browse',search='Search',download='Download',discover='Discovery',
        ['library-items']='Library import',['dav-tags']='WebDAV tags',artwork='Artwork',resolve='Playback',proxy='Playback proxy',test='Test connection',save='Save settings'}
    local action=actions[request.action] or 'Request'
    local function report(reason,level)
        if X.activity_log then
            X.activity_log('Media servers',action..' '..reason,
                math.floor((clock()-start)*1000)..' ms',level)
        end
    end
    local args,bundled=helper_args()
    if not args then report('helper missing. Update KAIRO','error');callback(nil,'Media server helper unavailable. Update KAIRO to continue.');return end
    local payload={}
    for key,value in pairs(request) do payload[key]=value end
    payload.config_dir=path('~~/')
    local body=utils.format_json(payload)
    if type(body)~='string' or #body>24*1024 then
        callback(nil,'The server settings are too long.');return
    end
    local spec={name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true,
        capture_size=(request.action=='library-items' and 12 or 8)*1024*1024}
    if windows then
        if not utils.get_env_list then callback(nil,'Update mpv to use media servers.');return end
        local env={}
        for _,value in ipairs(utils.get_env_list()) do
            if not value:match('^[Kk][Aa][Ii][Rr][Oo]_[Mm][Ee][Dd][Ii][Aa]_[Rr][Ee][Qq][Uu][Ee][Ss][Tt]=') then
                env[#env+1]=value
            end
        end
        env[#env+1]='KAIRO_MEDIA_REQUEST='..body
        -- mpv 0.41 leaves the final UTF-16 environment terminator uninitialized.
        -- An empty final entry supplies that NUL without adding a variable.
        env[#env+1]=''
        spec.env=env
    else
        if bundled then spec.env=linux_ca_env() end
        spec.stdin_data=body
    end
    local job
    job=mp.command_native_async(spec,function(ok,result)
        if job and not requests[job] then return end
        if job then requests[job]=nil end
        if X.quitting then return end
        if not ok or not result or result.status~=0 then
            if result and result.killed_by_us then callback(nil,'Canceled');return end
            report('helper failed (exit '..tostring(result and result.status or 'unavailable')..')','error')
            callback(nil,'Media server request failed. Check the server address and connection.');return
        end
        local data=type(result.stdout)=='string' and utils.parse_json(result.stdout)
        if type(data)~='table' then report('returned invalid data','error');callback(nil,'Media server helper returned an invalid response.');return end
        if data.ok~=true then
            local error_text=type(data.error)=='string' and data.error:lower() or ''
            local status=data.http_status
            local code=(status==401 or status==403) and tostring(status) or error_text:match('http%s*(%d%d%d)')
            local cause=tls_causes[error_text:match('^([^.]+)%.')]
                or (code=='401' or code=='403' or error_text:find('sign[%- ]in')) and 'denied. Check sign-in and access'
                or error_text:find('dns lookup') and 'DNS lookup failed. Check hostname'
                or error_text:find('certificate') and 'TLS certificate rejected. Check hostname and trust'
                or error_text:find('tls handshake') and 'TLS handshake failed. Check HTTPS port'
                or error_text:find('connection refused') and 'connection refused. Check service and port'
                or error_text:find('could not reach') and 'could not reach server. Check host and port'
                or error_text:find('timed out') and 'timed out. Check server availability'
                or 'failed. Check server settings'
            if code then reachable(request.source_id,false)
            elseif error_text:find('dns lookup') or error_text:find('connection refused')
                or error_text:find('could not reach') or error_text:find('timed out') then
                reachable(request.source_id,true)
            end
            report(cause..(code and ' (HTTP '..code..')' or ''),'error')
            callback(nil,type(data.error)=='string' and data.error or 'Media server request failed.');return
        end
        reachable(request.source_id,false)
        if action=='Library import' or action=='Test connection' or action=='Download' or action=='Discovery' or action=='Search' or clock()-start>3 then
            report((data.limited and 'partial' or 'completed')..(type(data.items)=='table' and ' ('..#data.items..' items)' or ''))
        end
        callback(data)
    end)
    if job then requests[job]=true end
    return job
end

function X.cancel_server_request(job)
    requests[job]=nil
    mp.abort_async_command(job)
end
local function cancel_read()
    S.generation=S.generation+1
    if S.read_job then
        requests[S.read_job]=nil
        mp.abort_async_command(S.read_job)
        S.read_job=nil
    end
    S.loading=false
    S.error=nil
end

local function run_read(request,callback)
    cancel_read()
    local generation=S.generation
    S.loading=true;S.error=nil
    repaint()
    local completed=false
    local job=X.media_server_request(request,function(data,err)
        completed=true
        if generation~=S.generation then return end
        S.read_job=nil;S.loading=false;S.error=err
        if data then callback(data) end
        repaint()
    end)
    if not completed then S.read_job=job end
end

function X.media_servers_reload()
    run_read({action='list'},function(data)
        S.sources=type(data.sources)=='table' and data.sources or {}
        if S.source then
            for _,source in ipairs(S.sources) do
                if source.id==S.source.id then S.source=source;break end
            end
        end
        if mode=='media-servers' or mode=='library' and X.browser.view=='servers' then
            sel=clamp(sel,1,math.max(1,#S.sources))
        end
    end)
end

function X.media_servers_open()
    S.playback_browse=nil
    if mode=='media-server-browser' then
        local parent=X.ui_stack[#X.ui_stack]
        if parent and parent.browser and parent.browser.view=='servers' then
            X.ui_back()
            return
        end
    end
    X.open_library()
    if X.browser.view~='servers' then X.nav_to(X.nav_index('servers')) end
end

local function search_scope()
    if S.container_kind=='playlist' then return 'playlist' end
    return ({webdav='folder',upnp='page',http='playlist'})[S.source.type] or 'server'
end

function X.media_server_clear_pages()
    pages={}
end

local function browse_request(force)
    if not S.source then return end
    local search=S.query and S.query~=''
    local request={action=search and 'search' or 'browse',source_id=S.source.id,
        container=S.container,query=search and S.query or nil,offset=S.page_offset or 0,limit=S.limit}
    local key=table.concat({request.source_id,S.source.url or '',request.container or '',request.query or '',request.offset},'\000')
    local function show(data)
        S.items=type(data.items)=='table' and data.items or {}
        S.next_offset=tonumber(data.next_offset)
        S.total=tonumber(data.total)
        S.search_scope=data.search_scope or search_scope()
        S.page_offset=tonumber(data.offset) or S.page_offset or 0
        if S.pending_sel~=nil then
            sel=clamp(S.pending_sel,1,math.max(1,#S.items))
            offset=math.max(0,S.pending_scroll or 0)
            S.pending_sel,S.pending_scroll=nil,nil
        else
            sel=clamp(sel,1,math.max(1,#S.items))
        end
    end
    local cached=pages[key]
    page_age=page_age+1
    if not force and cached and os.time()-cached.at<45 then
        cancel_read()
        cached.order=page_age
        show(cached.data);repaint()
        return
    end
    run_read(request,function(data)
        pages[key]={data=data,at=os.time(),order=page_age}
        local count,oldest,first=0,nil,math.huge
        for index,page in pairs(pages) do
            count=count+1
            if page.order<first then oldest,first=index,page.order end
        end
        if count>24 then pages[oldest]=nil end
        show(data)
    end)
end

function X.media_server_open(source)
    cancel_read()
    S.playback_browse=nil
    S.source=source;S.items={};S.trail={};S.container=nil;S.container_kind=nil;S.query='';S.search_draft=nil
    S.heading=source.name;S.page_offset=0;S.page_history={};S.next_offset=nil;S.total=nil
    S.search_scope=search_scope()
    set_mode('media-server-browser')
    browse_request()
end

local function page_history()
    local result={}
    for i,value in ipairs(S.page_history) do result[i]=value end
    return result
end

local function snapshot()
    return {container=S.container,container_kind=S.container_kind,query=S.query,heading=S.heading,page_offset=S.page_offset,
        page_history=page_history(),selected=sel,scroll=offset}
end

-- Keep the browsing context independently of the playback stack, which mpv
-- clears when the selected item loads. The bounded page remains usable offline.
function X.media_server_remember_browse(source)
    if mode~='media-server-browser' or not S.source or S.source.id~=source.id then return false end
    local trail={}
    for i,state in ipairs(S.trail) do trail[i]=state end
    S.playback_browse={source=S.source,state=snapshot(),trail=trail,items=S.items,
        next_offset=S.next_offset,total=S.total,search_scope=S.search_scope,error=S.error,stack=X.ui_stack}
    return true
end

function X.media_server_has_saved_browse(uri)
    local saved=S.playback_browse
    return saved and X.media_server_parse(uri)==saved.source.id or false
end

function X.media_server_restore_browse()
    local saved=S.playback_browse
    if not saved then return false end
    S.playback_browse=nil
    cancel_read()
    set_mode('media-server-browser',true)
    X.ui_stack=saved.stack or {}
    local state=saved.state
    S.source=saved.source;S.trail=saved.trail;S.items=saved.items
    S.container=state.container;S.container_kind=state.container_kind
    S.query=state.query;S.heading=state.heading;S.page_offset=state.page_offset
    S.page_history=state.page_history;S.search_draft=nil
    S.next_offset=saved.next_offset;S.total=saved.total;S.search_scope=saved.search_scope;S.error=saved.error
    sel=state.selected;offset=state.scroll;X.collection_focus=nil
    repaint()
    return true
end

function X.media_server_browse_error(uri,message)
    local saved=S.playback_browse
    if not saved then return end
    local source=X.media_server_parse and X.media_server_parse(uri)
    if source==saved.source.id then saved.error=message or 'Could not open media' end
end

function X.media_server_enter(item)
    if not S.source or S.loading then return end
    if item.kind~='folder' and item.kind~='playlist' then
        X.media_server_play(S.source,item,false);return
    end
    S.trail[#S.trail+1]=snapshot()
    S.container=item.id;S.container_kind=item.kind;S.query='';S.search_draft=nil;S.heading=item.title
    S.search_scope=search_scope()
    S.items={};S.page_offset=0;S.page_history={};S.next_offset=nil;S.total=nil
    sel=1;offset=0;X.collection_focus=nil
    browse_request()
end

function X.media_servers_back()
    if mode~='media-server-browser' then return false end
    if X.inline_setting then X.settings_search_finish();S.search_draft=nil;repaint();return true end
    local state=table.remove(S.trail)
    if not state then cancel_read();return false end
    S.container=state.container;S.container_kind=state.container_kind;S.query=state.query;S.heading=state.heading;S.page_offset=state.page_offset
    S.page_history=state.page_history or {}
    S.search_scope=search_scope()
    S.items={};S.search_draft=nil;sel=state.selected;offset=state.scroll
    S.pending_sel=state.selected;S.pending_scroll=state.scroll;X.collection_focus=nil
    browse_request()
    return true
end

function X.media_server_search(query)
    query=tostring(query or ''):match('^%s*(.-)%s*$')
    if #query>512 then return end
    X.settings_search_finish()
    if query==S.query then browse_request();return end
    S.trail[#S.trail+1]=snapshot()
    S.query=query;S.search_draft=nil;S.items={}
    S.page_offset=S.search_scope=='page' and S.page_offset or 0
    S.page_history=S.search_scope=='page' and page_history() or {}
    S.total=nil;S.next_offset=nil
    sel=1;offset=0;X.collection_focus=nil
    browse_request()
end

function X.media_server_refresh()
    if mode=='media-server-browser' then browse_request(true)
    elseif mode=='media-server-discover' then X.media_servers_discover()
    else X.media_servers_reload() end
end

function X.media_server_page(direction)
    if S.loading then return end
    local next_page=direction<0 and (S.page_history[#S.page_history] or 0) or S.next_offset
    if not next_page or next_page==S.page_offset then return end
    if direction<0 then table.remove(S.page_history)
    else S.page_history[#S.page_history+1]=S.page_offset or 0 end
    S.page_offset=next_page;S.items={};sel=1;offset=0
    browse_request()
end

-- Explicit subscriptions run one at a time. Never persist addresses or credentials here.
local next_sync,health={},{}
local schedule_sync
local function interval(sub)
    return (sub.hours==6 or sub.hours==24) and sub.hours*3600 or 3600
end
local function subscriptions()
    if not X.library then return {} end
    if type(X.library.server_sync)~='table' then X.library.server_sync={} end
    return X.library.server_sync
end
local function checkpoint(id)
    return path('~~/kairo-sync-'..X.hash(id)..'.json')
end
function X.media_server_clear_checkpoint(id)
    write(checkpoint(id),{})
    health[id]=nil
    next_sync[id]=nil
    schedule_sync()
end
local function pause_scan(job)
    if job.scan and job.scan.index>1 then
        if not write(checkpoint(job.source),job.scan) and X.activity_log then
            X.activity_log('Media servers','Could not save sync progress','','error')
        end
    end
end
function X.media_server_sync_status(id)
    local sub=subscriptions()[id]
    if not sub then return offline[id] and X.ui_text('Offline') or nil end
    local job=S.server_import
    if job and job.source==id and job.scan then
        local scan=job.scan
        local folder=scan.names and scan.names[scan.index] or X.ui_text('Library sync')
        return string.format('%d / %d  ·  %d %s  ·  %ds  ·  %s',math.min(scan.index,#scan.folders),#scan.folders,
            #scan.items,X.ui_text('items'),os.time()-job.started,folder)
    end
    if sub.paused then return X.ui_text('Paused') end
    local status=offline[id] and X.ui_text('Offline') or health[id] or X.ui_text('Auto sync')
    if sub.folders then status=status..'  ·  '..X.ui_text('Folders')..' '..#sub.folders end
    return status
end
function X.media_server_pause_sync(id)
    local sub=subscriptions()[id]
    if not sub or sub.paused then return end
    sub.paused=true
    if not X.save_library(true) then sub.paused=nil;return end
    schedule_sync()
    if S.server_import and S.server_import.source==id and S.server_import.scan then X.media_server_cancel_import() end
    repaint()
end
function X.media_server_cancel_import()
    local job=S.server_import
    if not job then return end
    S.server_import=nil
    if X.invalidate then X.invalidate() end
    if job.request then requests[job.request]=nil;mp.abort_async_command(job.request) end
    if job.scan then
        pause_scan(job)
        health[job.source]=X.ui_text('Paused')
        next_sync[job.source]=os.time()+interval(subscriptions()[job.source] or {})
        schedule_sync()
    end
    repaint()
end

function X.media_server_unlink(id)
    local entries=X.library.server_media or {}
    local subs=subscriptions()
    local old,removed=subs[id],{}
    for uri,entry in pairs(entries) do
        if X.media_server_parse(uri)==id then removed[uri]=entry;entries[uri]=nil end
    end
    subs[id]=nil
    if not X.save_library(true) then
        subs[id]=old
        for uri,entry in pairs(removed) do entries[uri]=entry end
        return false
    end
    if S.server_import and S.server_import.source==id then X.media_server_cancel_import() end
    if X.cancel_dav_tags then X.cancel_dav_tags(id) end
    X.media_server_clear_checkpoint(id)
    X.refresh_server_catalog()
    repaint()
    return true
end

function X.media_server_sync(source,background)
    if not source or not source.id then return end
    if S.server_import then
        if not background then toast(X.ui_text('Import already in progress')) end
        return
    end
    local id=source.id
    local sub=subscriptions()[id]
    if not sub then return end
    if type(sub)~='table' or type(sub.token)~='string' then return end
    if sub.paused then
        if background then return end
        sub.paused=nil
        if not X.save_library(true) then sub.paused=true;return end
    end
    local saved=read(checkpoint(id))
    local scope=X.hash(source.url or '')
    if source.type=='webdav' then scope=X.hash(scope..':dav-pages') end
    if sub.folders then
        if type(sub.folders)~='table' or #sub.folders==0 then return end
        for _,key in ipairs(sub.folders) do
            if type(key)~='string' or key=='' then return end
            scope=X.hash(scope..':'..key)
        end
    end
    local resume=saved.id==id and saved.scope==scope and saved.token==sub.token
        and type(saved.items)=='table' and type(saved.folders)=='table'
        and type(saved.index)=='number' and saved.index>0 and saved.index<=#saved.folders
        and type(saved.time)=='number' and os.time()-saved.time<86400
    local scan=resume and saved or {id=id,scope=scope,token=sub.token,index=1,folders={},names={},items={},time=os.time()}
    local seen={}
    for _,item in ipairs(scan.items) do if type(item)=='table' and item.id then seen[item.id]=true end end
    local job={source=id,name=source.name,scan=scan,started=os.time()}
    S.server_import=job
    next_sync[id]=os.time()+interval(sub)
    schedule_sync()
    local function fail(message)
        pause_scan(job)
        S.server_import=nil
        health[id]=X.ui_text('Sync failed')
        next_sync[id]=os.time()+900
        schedule_sync()
        if not background then toast(X.ui_text(message or 'Sync failed')) end
        if X.activity_log then X.activity_log('Media servers','Sync suspended','Saved Library kept. Retry in 15 min','error') end
        repaint()
    end
    local function append(item)
        -- Store only library-safe metadata, even when browsing a signed stream.
        if seen[item.id] then return true end
        local uri=X.media_server_uri(id,item.id)
        local rec=uri and X.media_server_library_record(uri,item)
        if not rec or #scan.items>=20000 then return false end
        seen[item.id]=true
        rec.id=item.id
        scan.items[#scan.items+1]=rec
        return true
    end
    local function request(action,container,offset,done)
        job.request=X.media_server_request({action=action,source_id=id,container=container,offset=offset,limit=200},function(data,err)
            if S.server_import~=job then return end
            if subscriptions()[id]~=sub then X.media_server_cancel_import();return end
            if not data or type(data.items)~='table' then fail(err);return end
            if data.limited or (action=='library-items' and data.next_offset) then fail('Import limit reached. Choose a smaller folder.');return end
            done(data)
            repaint()
        end)
    end
    local queued={}
    for _,key in ipairs(scan.folders) do queued[key]=true end
    local function folder(offset)
        if S.server_import~=job then return end
        local key=scan.folders[scan.index]
        if not key then
            if #scan.items==0 then fail('This folder has no playable media.');return end
            if not X.media_server_library_add(source,scan.items,{excluded=sub.excluded,background=background,token=sub.token}) then
                fail('Library could not be saved');return
            end
            if resume or job.saved then write(checkpoint(id),{}) end
            S.server_import=nil
            health[id]=X.ui_text('Synced')..'  '..os.date('%H:%M')
            X.media_server_clear_pages()
            repaint()
            return
        end
        if source.type=='webdav' then
            request('browse',key,offset or 0,function(data)
                for _,item in ipairs(data.items) do
                    if item.kind=='folder' and not queued[item.id] then
                        if #scan.folders>=20000 then fail('Import limit reached. Choose a smaller folder.');return end
                        queued[item.id]=true
                        scan.folders[#scan.folders+1]=item.id
                        scan.names[#scan.folders]=item.title
                    elseif (item.kind=='audio' or item.kind=='video') and not append(item) then
                        fail('Import limit reached. Choose a smaller folder.');return
                    end
                end
                local more=tonumber(data.next_offset)
                if more then
                    if more<=(offset or 0) or more>20000 then fail('Import limit reached. Choose a smaller folder.');return end
                    folder(more);return
                end
                scan.index=scan.index+1
                if scan.index%20==0 then pause_scan(job);job.saved=true end
                mp.add_timeout(.05,folder)
            end)
            return
        end
        request('library-items',key,nil,function(data)
            if sub.folders and #data.items==0 then fail('This folder has no playable media.');return end
            local cursor=1
            local function collect()
                if S.server_import~=job then return end
                local last=math.min(#data.items,cursor+255)
                for i=cursor,last do
                    if not append(data.items[i]) then fail('Import limit reached. Choose a smaller folder.');return end
                end
                cursor=last+1
                if cursor<=#data.items then mp.add_timeout(.01,collect);return end
                scan.index=scan.index+1
                if scan.index%20==0 then pause_scan(job);job.saved=true end
                mp.add_timeout(.05,folder)
            end
            collect()
        end)
    end
    local function root(offset)
        request('browse',nil,offset,function(data)
            for _,item in ipairs(data.items) do
                if item.kind=='folder' then
                    scan.folders[#scan.folders+1]=item.id
                    scan.names[#scan.folders]=type(item.title)=='string' and not item.title:find('://',1,true) and item.title or X.ui_text('Folder')
                elseif (item.kind=='audio' or item.kind=='video') and not append(item) then
                    fail('Import limit reached. Choose a smaller folder.');return
                end
            end
            local more=tonumber(data.next_offset)
            if more and more>offset and more<=20000 then root(more)
            elseif more then fail('Import limit reached. Choose a smaller folder.')
            else folder() end
        end)
    end
    if resume then folder()
    elseif sub.folders then
        for i,key in ipairs(sub.folders) do
            queued[key]=true;scan.folders[i]=key
            scan.names[i]=X.ui_text('Folder')..' '..i
        end
        folder()
    else root(0) end
    repaint()
end

schedule_sync=function()
    if S.sync_timer then
        if S.sync_timer.kill then S.sync_timer:kill() end
        S.sync_timer=nil
    end
    if X.quitting then return end
    local due
    for id,sub in pairs(subscriptions()) do
        if type(sub)=='table' and type(sub.token)=='string' and not sub.paused then
            due=math.min(due or math.huge,next_sync[id] or 0)
        end
    end
    if not due then return end
    -- A single deadline per player. Never poll hourly subscriptions every 45 seconds.
    S.sync_timer=mp.add_timeout(math.max(45,due-os.time()),function()
        S.sync_timer=nil
        if X.quitting then return end
        if not S.server_import and not S.loading and not X.scan_busy and not S.sync_listing then
            for id,sub in pairs(subscriptions()) do
                if type(sub)=='table' and type(sub.token)=='string' and not sub.paused and (next_sync[id] or 0)<=os.time() then
                    next_sync[id]=os.time()+900
                    S.sync_listing=true
                    X.media_server_request({action='list'},function(data)
                        S.sync_listing=nil
                        if subscriptions()[id]~=sub or sub.paused then return end
                        for _,source in ipairs(data and data.sources or {}) do
                            if source.id==id then X.media_server_sync(source,true);return end
                        end
                        health[id]=X.ui_text('Unavailable')
                    end)
                    break
                end
            end
        end
        schedule_sync()
    end)
end
function X.media_server_interval(source,hours)
    local sub=subscriptions()[source.id]
    if not sub or (hours~=1 and hours~=6 and hours~=24) then return end
    local old=sub.hours
    sub.hours=hours
    if not X.save_library(true) then sub.hours=old;return end
    next_sync[source.id]=os.time()+interval(sub)
    schedule_sync()
    toast(X.ui_text('Sync interval')..'  ·  '..hours..' h')
    repaint()
end
function X.media_server_set_sync(source,enabled,folder)
    local subs,id=subscriptions(),source.id
    local old=subs[id]
    if enabled then
        if S.server_import then toast(X.ui_text('Import already in progress'));return end
        if old and (not folder or not old.folders) then return end
        local sub=old or {token=X.hash(id..os.time()..mp.get_time())}
        if folder then
            if type(folder)~='string' or folder=='' or folder:find('://',1,true) then return end
            local folders={}
            for i,key in ipairs(sub.folders or {}) do
                if key==folder then return end
                folders[i]=key
            end
            folders[#folders+1]=folder
            sub={token=sub.token,hours=sub.hours,folders=folders,excluded=sub.excluded}
        end
        sub.name=source.name
        subs[id]=sub
    else
        if not old then return end
        subs[id]=nil
    end
    if not X.save_library(true) then subs[id]=old;return end
    if not enabled then
        if S.server_import and S.server_import.source==id then X.media_server_cancel_import() end
        X.media_server_clear_checkpoint(id)
    else
        X.media_server_sync(source,false)
    end
    repaint()
end
if mp.add_timeout then
    if rawget(X,'library') then
        if X.library.server_sync then schedule_sync() end
    elseif getmetatable(X) then
        -- Subscription checks have a 45-second minimum interval. Let the
        -- first menu or file load run before opening a cold catalog for them.
        mp.add_timeout(2,function()
            if X.quitting then return end
            X.prepare_library(function()
                if X.library.server_sync then schedule_sync() end
            end)
        end)
    end
end

function X.media_server_import_library(source,container)
    if not source or not source.id then return end
    if S.server_import then toast(X.ui_text('Import already in progress'));return end
    local job={source=source.id,name=source.name,added=0,updated=0}
    S.server_import=job
    local function finish()
        if S.server_import~=job then return end
        S.server_import=nil
        -- The final page may be empty or unchanged. Clear the cached
        -- "Import in progress" row even when no records were written.
        if X.invalidate then X.invalidate() end
    end
    local function commit(items,finished)
        job.finished=finished
        if not X.media_server_library_add(source,items,nil,job) then
            finish()
            repaint()
            return false
        end
        if not finished then job.last_commit=mp.get_time() end
        return true
    end
    -- Treat one Jellyfin/Emby folder as a single transaction. The browser
    -- can still be loading, showing search hits or on a different page.
    local album_check=container and container~='' and (source.type=='jellyfin' or source.type=='emby')
    -- Only seed from the exact folder being added. Search results may be
    -- server-wide even when the user is browsing a particular directory.
    if not album_check and S.source and S.source.id==source.id and S.container==container
        and not S.loading and not S.error and (not S.query or S.query=='') then
        local visible={}
        for _,item in ipairs(S.items) do
            if item.kind=='audio' or item.kind=='video' then visible[#visible+1]=item end
        end
        if #visible>0 and not commit(visible,false) then return end
    end
    repaint()
    if X.invalidate then X.invalidate() end
    if source.type=='webdav' then
        local folders,seen,items,total={container or false},{},{},0
        if container then seen[container]=true end
        local index=1
        local function page(offset)
            if S.server_import~=job then return end
            job.request=X.media_server_request({action='browse',source_id=source.id,container=folders[index] or nil,
                offset=offset or 0,limit=200},function(data,err)
                if S.server_import~=job then return end
                if not data or type(data.items)~='table' then
                    finish();toast(X.ui_text(err or 'Could not open media'));repaint();return
                end
                local limited=false
                for _,item in ipairs(data.items) do
                    if not seen[item.id] then
                        seen[item.id]=true
                        if total>=20000 or #folders>=20000 then limited=true;break end
                        if item.kind=='folder' then folders[#folders+1]=item.id
                        elseif item.kind=='audio' or item.kind=='video' then
                            items[#items+1]=item
                            total=total+1
                        end
                    end
                end
                local more=tonumber(data.next_offset)
                if more and (more<=(offset or 0) or more>20000) then limited=true end
                if not more then index=index+1 end
                if not limited and index<=#folders then
                    -- Show the first playable page immediately. Bound later
                    -- full-library saves and rebuilds on large folder trees.
                    if #items>0 and (not job.last_commit or mp.get_time()-job.last_commit>=3) then
                        if not commit(items,false) then return end
                        items={}
                    end
                    mp.add_timeout(.01,function() page(more) end);return
                end
                finish()
                if total>0 then
                    if not commit(items,true) then return end
                else toast(X.ui_text('This folder has no playable media.')) end
                if limited then toast(X.ui_text('Import limit reached. Choose a smaller folder.')) end
                if X.activity_log then X.activity_log('Media servers',limited and 'Partial WebDAV import' or 'WebDAV listing complete',total..' items') end
                repaint()
            end)
        end
        page()
        return
    end
    local function complete(data,err)
        if S.server_import~=job then return end
        finish()
        if not data then toast(X.ui_text(err or 'Could not open media'))
        elseif type(data.items)~='table' then toast(X.ui_text('Media server helper returned an invalid response.'))
        elseif #data.items==0 and data.limited then toast(X.ui_text('Import limit reached. Choose a smaller folder.'))
        elseif #data.items==0 then toast(X.ui_text('This folder has no playable media.'))
        elseif commit(data.items,true) and data.limited then
            toast(X.ui_text('Imported part of the server. Add folders individually to import more.'))
        end
        repaint()
    end
    local function recursive()
        job.request=X.media_server_request({action='library-items',source_id=source.id,container=container},complete)
    end
    if not album_check then recursive();return end
    -- Use the same direct listing as opening an album. Fall back to the
    -- paged descendant scan for multi-disc folders and larger collections.
    job.request=X.media_server_request({action='browse',source_id=source.id,container=container,
        offset=0,limit=200},function(data,err)
        if S.server_import~=job then return end
        if not data then complete(nil,err);return end
        local rows=data.items
        if type(rows)~='table' or #rows==0 or data.next_offset or tonumber(data.total)~=#rows
            or data.limited or (tonumber(data.offset) or 0)~=0 then recursive();return end
        for _,row in ipairs(rows) do
            if row.kind~='audio' or not row.id then recursive();return end
        end
        complete(data)
    end)
end

function X.media_server_download_location(done)
    local current=prefs.media_server_download_dir
    X.folder_dialog(X.ui_text('Server download location'),function(folder)
        if not folder or folder=='' then return end
        if not X.commit_preference_values({media_server_download_dir=folder}) then return end
        if done then done(folder)
        else toast(X.ui_text('Download location saved')) end
    end,current~='' and current or nil)
end

function X.media_server_download(source,item)
    if not source or not item or (item.kind~='audio' and item.kind~='video') then return end
    local function begin(folder)
        S.downloads=S.downloads or {}
        local key=source.id..'/'..item.id
        if S.downloads[key] then toast(X.ui_text('Already downloading'));return end
        S.downloads[key]=true
        S.download_count=(S.download_count or 0)+1
        toast(X.ui_text('Downloading…'))
        repaint()
        X.media_server_request({action='download',source_id=source.id,item_id=item.id,destination=folder},function(data,err)
            S.downloads[key]=nil
            S.download_count=S.download_count-1
            if data then toast(X.ui_text('Download complete')..'  ·  '..data.name)
            else toast(X.ui_text(err or 'Could not download this file')) end
            repaint()
        end)
    end
    local folder=prefs.media_server_download_dir
    if type(folder)=='string' and folder~='' and utils.file_info(folder) then begin(folder)
    else X.media_server_download_location(begin) end
end

local function discover_request()
    run_read({action='discover'},function(data)
        S.discovered=type(data.sources)=='table' and data.sources or type(data.devices)=='table' and data.devices or {}
        sel=1;offset=0
    end)
end

function X.media_servers_discover()
    S.discovered={}
    set_mode('media-server-discover')
    discover_request()
end

function X.media_servers_leave(target)
    local leaving_editor=(mode=='media-server-edit' or mode=='media-server-remove')
        and target~='media-server-edit' and target~='media-server-remove'
    if mode=='media-server-edit' and target~=mode and target~='media-server-remove' then S.edit=nil end
    if mode=='media-server-remove' and target~='media-server-edit' then S.edit=nil end
    if (mode=='media-servers' or mode=='media-server-browser' or mode=='media-server-discover'
        or mode=='library' and X.browser.view=='servers') and target~=mode then
        S.resume_mode=target=='media-server-edit' and S.loading and mode or nil
        cancel_read()
    elseif leaving_editor then
        local resume=S.resume_mode;S.resume_mode=nil
        if resume==target then
            if target=='media-servers' or target=='library' then X.media_servers_reload()
            elseif target=='media-server-browser' then browse_request()
            elseif target=='media-server-discover' then discover_request() end
        end
    end
end

mp.register_event('shutdown',function()
    for job in pairs(requests) do mp.abort_async_command(job) end
    if S.server_import then pause_scan(S.server_import) end
    requests={};S.edit=nil
end)
