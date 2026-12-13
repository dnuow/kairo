local S={sources={},items={},trail={},page_history={},generation=0,limit=100}
X.media_servers=S
local windows=package.config:sub(1,1)=='\\'
local requests={}
local pages,page_age={},0

local function repaint()
    dirty=true
    if X.wake then X.wake('background') end
end

local function helper_args()
    local runtime=read(path('~~/kairo-runtime.json'))
    local configured=runtime.media_helper
    local args={}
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
    end
    if #args==0 then return end
    args[#args+1]='--media-request'
    return args
end

function X.media_server_request(request,callback)
    local clock=mp.get_time or os.clock
    local start=clock()
    local actions={list='List',browse='Browse',search='Search',download='Download',discover='Discovery',
        ['library-items']='Library import',connect='Connect',save='Save settings'}
    local action=actions[request.action] or 'Request'
    local function report(reason,level)
        if X.activity_log then
            X.activity_log('Media servers',action..' '..reason,
                math.floor((clock()-start)*1000)..' ms',level)
        end
    end
    local args=helper_args()
    if not args then report('helper missing. Update KAIRO','error');callback(nil,'Media server helper unavailable. Update KAIRO to continue.');return end
    local payload={}
    for key,value in pairs(request) do payload[key]=value end
    payload.config_dir=path('~~/')
    local body=utils.format_json(payload)
    if type(body)~='string' or #body>24*1024 then
        callback(nil,'The server settings are too long.');return
    end
    local spec={name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true,
        capture_size=8*1024*1024}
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
    else spec.stdin_data=body end
    local job
    job=mp.command_native_async(spec,function(ok,result)
        if job and not requests[job] then return end
        if job then requests[job]=nil end
        if X.quitting then return end
        if not ok or not result or result.status~=0 then
            report('helper failed. Check the server connection','error')
            callback(nil,'Media server request failed. Check the server address and connection.');return
        end
        local data=type(result.stdout)=='string' and utils.parse_json(result.stdout)
        if type(data)~='table' then report('returned invalid data','error');callback(nil,'Media server helper returned an invalid response.');return end
        if data.ok~=true then
            local error_text=type(data.error)=='string' and data.error:lower() or ''
            local code=error_text:match('http%s*(%d%d%d)')
            local cause=(code=='401' or code=='403' or error_text:find('sign in')) and 'denied. Check sign-in and access'
                or error_text:find('timed out') and 'timed out. Check server availability'
                or 'failed. Check server settings'
            report(cause..(code and ' (HTTP '..code..')' or ''),'error')
            callback(nil,type(data.error)=='string' and data.error or 'Media server request failed.');return
        end
        if action=='Download' or action=='Discovery' or action=='Search' or clock()-start>3 then
            report('completed'..(type(data.items)=='table' and ' ('..#data.items..' items)' or ''))
        end
        callback(data)
    end)
    if job then requests[job]=true end
    return job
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
        sel=clamp(sel,1,math.max(1,#S.items))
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
    S.items={};S.search_draft=nil;sel=state.selected;offset=state.scroll;X.collection_focus=nil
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

function X.media_server_save_folder(source,item)
    if S.library_job then return end
    local job={items={},pages=0}
    S.library_job=job
    local function next_page(page)
        job.pages=job.pages+1
        X.media_server_request({action='browse',source_id=source.id,container=item.id,offset=page,limit=100},function(data,err)
            if S.library_job~=job then return end
            if not data then S.library_job=nil;toast(X.ui_text(err or 'Could not open media'));return end
            for _,entry in ipairs(data.items or {}) do
                if entry.kind=='audio' or entry.kind=='video' then job.items[#job.items+1]=entry end
            end
            local following=tonumber(data.next_offset)
            if following and following>page and job.pages<5 then next_page(following);return end
            S.library_job=nil
            if #job.items==0 then toast(X.ui_text('This folder has no playable media.'));return end
            if X.media_server_library_add(source,job.items) and following then toast(X.ui_text('Added playable items from the first five pages')) end
            repaint()
        end)
    end
    next_page(0)
end

function X.media_server_cancel_import()
    local job=S.server_import
    if not job then return end
    S.server_import=nil
    if job.request then requests[job.request]=nil;mp.abort_async_command(job.request) end
    repaint()
end

function X.media_server_import_library(source,container)
    if not source or not source.id or S.server_import then return end
    local job={source=source.id}
    S.server_import=job
    repaint()
    job.request=X.media_server_request({action='library-items',source_id=source.id,container=container},function(data,err)
        if S.server_import~=job then return end
        S.server_import=nil
        if not data then toast(X.ui_text(err or 'Could not open media'))
        elseif #data.items==0 then toast(X.ui_text('This folder has no playable media.'))
        elseif X.media_server_library_add(source,data.items) and data.limited then
            toast(X.ui_text('Imported part of the server. Add folders individually to import more.'))
        end
        repaint()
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
    requests={};S.edit=nil
end)
