-- Keep portable queue entries separate from authenticated playback addresses.
local metadata, order = {}, {}
local active, loading, load_failure
function X.media_server_playback_error(event)
    if not load_failure or not event or event.reason~='error' then return end
    local id=load_failure.playlist_entry_id
    if id and event.playlist_entry_id then
        if id==event.playlist_entry_id then return load_failure.message end
    elseif gp('path','')==load_failure.uri then return load_failure.message end
end

function X.server_proxy_active()
    return active and active.proxy_job~=nil or loading and loading.proxy_job~=nil
end
local MAX_METADATA = 256
local proxy_serial=0

local function encode(value)
    return (value:gsub('[^%w_.~-]',function(c) return string.format('%%%02X',c:byte()) end))
end

local function decode(value)
    if value:gsub('%%%x%x',''):find('%',1,true) then return end
    value=value:gsub('%%(%x%x)',function(hex) return string.char(tonumber(hex,16)) end)
    if value=='' or value:find('%c') then return end
    return value
end

function X.media_server_parse(value)
    if type(value)~='string' or #value>16384 then return end
    local source,item=value:match('^kairo%-media://([^/?#]+)/([^?#]+)$')
    if not source then return end
    source,item=decode(source),decode(item)
    if source and #source<=128 and item and #item<=16000 then return source,item end
end

function X.media_server_is_uri(value)
    return X.media_server_parse(value)~=nil
end

local function text(value,fallback)
    if type(value)=='string' and value:match('%S') and #value<=1024
        and not value:find('%c') and not value:find('://',1,true) then return value end
    return fallback
end

local function cover_id(value)
    return type(value)=='string' and #value<=16384 and value:match('^[%w_%-]+$') or nil
end

local function remember_metadata(uri,item,scope)
    if not metadata[uri] then
        order[#order+1]=uri
        if #order>MAX_METADATA then metadata[table.remove(order,1)]=nil end
    end
    local old=metadata[uri] or (X.library.server_media or {})[uri] or {}
    metadata[uri]={title=text(item.title,old.title or 'Media server item'),
        artist=text(item.artist,old.artist),album=text(item.album,old.album),
        kind=item.kind=='audio' and 'audio' or item.kind=='video' and 'video' or old.kind,
        duration=(tonumber(item.duration) or 0)>0 and tonumber(item.duration) or old.duration,music_scope=old.music_scope,
        cover=cover_id(item.cover) or old.cover,cover_scope=scope or old.cover_scope,
        track=X.album_number(item.track) or old.track,disc=X.album_number(item.disc) or old.disc}
    return metadata[uri]
end

function X.media_server_uri(source,item)
    local id=type(source)=='table' and source.id or source
    local item_id=type(item)=='table' and item.id or item
    if type(id)~='string' or type(item_id)~='string' then return end
    local uri='kairo-media://'..encode(id)..'/'..encode(item_id)
    if not X.media_server_is_uri(uri) then return end
    if type(item)=='table' then
        remember_metadata(uri,item,type(source)=='table' and X.hash(source.url or '') or nil)
    end
    return uri
end

function X.media_server_metadata(uri)
    if not X.media_server_is_uri(uri) then return end
    if metadata[uri] then return metadata[uri] end
    local library_entry=(X.library.server_media or {})[uri]
    if library_entry then return remember_metadata(uri,library_entry) end
    for _,item in ipairs(history or {}) do
        if item.path==uri then
            return remember_metadata(uri,{title=item.title,kind=item.audio and 'audio' or 'video',
                artist=item.artist,album=item.album,duration=item.duration,cover=item.cover},
                type(item.cover_scope)=='string' and item.cover_scope:match('^%w+$') or nil)
        end
    end
    local saved=(X.library.favorite_metadata or {})[uri]
    if saved then return remember_metadata(uri,{title=saved.title,artist=saved.artist,album=saved.album,
        kind=saved.kind=='music' and 'audio' or 'video'}) end
    return {title='Media server item'}
end

local function bounded_number(value,limit)
    local n=tonumber(value)
    return n and n==n and n>=0 and n<=limit and n or nil
end

function X.media_server_library_record(uri,item)
    if not X.media_server_parse(uri) or type(item)~='table' or (item.kind~='audio' and item.kind~='video') then return end
    local cover=cover_id(item.cover)
    local scope=type(item.cover_scope)=='string' and item.cover_scope:match('^%x+$') or nil
    return {kind=item.kind,title=text(item.title,'Media server item'),artist=text(item.artist),album=text(item.album),
        folder=text(item.folder),folder_key=text(item.folder_key),stamp=text(item.stamp),
        album_id=type(item.album_id)=='string' and #item.album_id<=128 and item.album_id:match('^[%w_%-]+$') or nil,
        albumartist=text(item.albumartist),tags_read=item.tags_read==true or nil,
        source_name=text(item.source_name,'Media server'),cover=cover,cover_scope=scope and scope:sub(1,64),
        duration=bounded_number(item.duration,604800),added=bounded_number(item.added,1000000000000),
        track=bounded_number(item.track,9999),disc=bounded_number(item.disc,999)}
end

function X.refresh_server_catalog()
    metadata,order={},{}
    X.bump_index();X.invalidate()
    if X.search_index_reset then X.search_index_reset() end
end

-- Resolve one directory at a time after committing the listing. Batch disk
-- writes and index invalidation, and ignore records replaced during a scan.
local tag_jobs={}
function X.cancel_dav_tags(id)
    local job=tag_jobs[id]
    tag_jobs[id]=nil
    if job and job.request then X.cancel_server_request(job.request) end
end
local function scan_dav(source,current)
    X.cancel_dav_tags(source.id)
    local batches,folders={},{}
    local pending={}
    for uri,entry in pairs(current) do
        if entry.kind=='audio' and entry.folder_key and not entry.tags_read then
            local id,key=X.media_server_parse(uri)
            if id==source.id then pending[#pending+1]=key end
        end
    end
    table.sort(pending)
    for _,key in ipairs(pending) do
        local rec=current[X.media_server_uri(source,key)]
        if rec then
            local batch=folders[rec.folder_key]
            if not batch or #batch.ids>=48 or batch.size+#key>20000 then
                batch={ids={},size=0,records={}}
                batches[#batches+1]=batch
                folders[rec.folder_key]=batch
            end
            batch.ids[#batch.ids+1]=key
            batch.size=batch.size+#key+3
            batch.records[key]=rec
        end
    end
    if #batches==0 then return end
    local job={}
    tag_jobs[source.id]=job
    local index,dirty,read,missed=0,0,0,0
    local function advance()
        if X.quitting or tag_jobs[source.id]~=job or current~=X.library.server_media then return end
        index=index+1
        local batch=batches[index]
        if dirty>0 and (dirty>=64 or not batch or index==2) then
            X.refresh_server_catalog()
            if not X.save_library(true) then return end
            dirty=0
        end
        if not batch then
            tag_jobs[source.id]=nil
            if X.activity_log then X.activity_log('Media servers','WebDAV metadata',read..' checked, '..missed..' unavailable') end
            return
        end
        job.request=X.media_server_request({action='dav-tags',source_id=source.id,ids=batch.ids},function(data)
            job.request=nil
            if tag_jobs[source.id]~=job or current~=X.library.server_media then return end
            local rows=data and data.items or {}
            missed=missed+#batch.ids-#rows
            for _,row in ipairs(rows) do
                local rec=batch.records[row.id]
                local uri=X.media_server_uri(source,row.id)
                if rec and current[uri]==rec and row.stamp==rec.stamp then
                    for _,k in ipairs({'title','artist','album','albumartist'}) do rec[k]=text(row[k],rec[k]) end
                    rec.track=bounded_number(row.track,9999) or rec.track
                    rec.disc=bounded_number(row.disc,999) or rec.disc
                    rec.tags_read=true
                    dirty=dirty+1;read=read+1
                end
            end
            if not data then index=#batches end
            mp.add_timeout(.05,advance)
        end)
    end
    advance()
end

-- A complete sync owns only its own additions. Manual links survive a missing item.
function X.media_server_library_add(source,items,sync,progress)
    if not source then return false end
    local library=X.library
    local current=library.server_media
    local changed,seen={},{}
    local scope,added=X.hash(source.url or ''),os.time()
    local count,updated,removed=0,0,0
    local fields={'title','artist','album','cover','track','disc','duration','kind','source_name','cover_scope','managed','folder','folder_key','stamp','album_id','albumartist','tags_read'}
    local function stage(uri,record)
        changed[uri]=current[uri] or false
        current[uri]=record
    end
    for _,item in ipairs(items) do
        if item.kind=='audio' or item.kind=='video' then
            local uri=X.media_server_uri(source,item.id)
            if uri and not seen[uri] then
                seen[uri]=true
                local old=current[uri]
                if not (sync and sync.excluded and sync.excluded[uri]) then
                    local record=X.media_server_library_record(uri,item)
                    record.source_name=text(source.name,'Media server')
                    record.cover_scope=scope
                    if old and old.tags_read and old.stamp==record.stamp and old.cover_scope==scope then
                        for _,k in ipairs({'title','artist','album','albumartist','track','disc','tags_read'}) do record[k]=old[k] end
                    end
                    record.added=old and old.added or added
                    if sync and (not old or old.managed==sync.token) then record.managed=sync.token end
                    if not old then
                        stage(uri,record);count=count+1
                    else
                        for _,key in ipairs(fields) do
                            if old[key]~=record[key] then stage(uri,record);updated=updated+1;break end
                        end
                    end
                end
            end
        end
    end
    if sync and next(seen) then
        for uri,entry in pairs(current) do
            if entry.managed==sync.token and not seen[uri] and X.media_server_parse(uri)==source.id then
                stage(uri,nil);removed=removed+1
            end
        end
    end
    if next(changed) then
        if not X.save_library(true) then
            for uri,old in pairs(changed) do current[uri]=old or nil end
            return false
        end
        X.refresh_server_catalog()
    end
    -- Keep intermediate commits quiet and defer the full tag scan until
    -- the listing finishes, so new folders don't restart metadata work.
    if progress then
        progress.added=progress.added+count
        progress.updated=progress.updated+updated
        if not progress.finished then return true end
        count,updated=progress.added,progress.updated
    end
    if source.type=='webdav' then scan_dav(source,current) end
    if sync then
        local detail=string.format('+%d  /  %d updated  /  %d removed',count,updated,removed)
        if X.activity_log then X.activity_log('Media servers','Library sync complete',detail) end
        if not sync.background then toast(X.ui_text('Library sync')..'  ·  '..detail) end
    elseif count+updated==0 then toast(X.ui_text('Already in Library'))
    else toast(X.ui_text(count>0 and 'Added to Library' or 'Updated in Library')..'  ·  '..(count+updated)..'  ·  '..X.ui_text('Server connection required')) end
    return true
end

function X.media_server_library_remove(uri)
    local entry=X.library.server_media[uri]
    if not entry then return end
    local sync=(X.library.server_sync or {})[X.media_server_parse(uri)]
    if sync then sync.excluded=sync.excluded or {};sync.excluded[uri]=true end
    X.library.server_media[uri]=nil
    if not X.save_library(true) then
        X.library.server_media[uri]=entry
        if sync then sync.excluded[uri]=nil end
        return
    end
    X.refresh_server_catalog()
    X.library_popup=nil
    if mode=='library-actions' then X.ui_back() end
    toast(X.ui_text('Removed from Library'))
end

function X.media_server_art(source_id,item,scope)
    if type(item.cover)~='string' or prefs.library_covers~='yes' then return end
    return {path='server-cover',server_art={source=source_id,address=scope or '',cover=item.cover},silent_preview=true}
end

-- A portable queue entry may be opened without visiting its server page.
-- Reuse the ID from the normal resolve step and keep stream headers local.
function X.media_server_playback_art(uri)
    local source=X.media_server_parse(uri)
    if not source then return end
    local saved=(X.library.server_media or {})[uri]
    local chosen=(X.library.artwork or {})[uri]
    if chosen and X.cached_info(chosen) then
        return {path=chosen,still_image=true,preview_shape='music-cover',silent_preview=true}
    end
    local meta=X.media_server_metadata(uri)
    local cover=meta.cover or saved and saved.cover
    if cover then
        return {path='server-cover',preview_shape='music-cover',silent_preview=true,
            server_art={source=source,address=meta.cover_scope or saved and saved.cover_scope or '',cover=cover}}
    end
end

function X.media_server_library_thumb(uri,art_key)
    local source_id=X.media_server_parse(uri)
    local saved=(X.library.server_media or {})[uri]
    if not saved then return end
    local chosen=X.library.artwork[art_key or uri]
    if chosen and X.cached_info(chosen) then return {path=chosen,still_image=true} end
    return X.media_server_art(source_id,saved,saved.cover_scope)
end

local function validate_stream(result)
    if type(result)~='table' or type(result.url)~='string' or #result.url>16384
        or result.url:find('[%c%s]') then return end
    local authority=result.url:match('^https?://([^/?#]+)')
    if not authority or authority:find('@',1,true) then return end
    local headers,count={},0
    for name,value in pairs(type(result.headers)=='table' and result.headers or {}) do
        if type(name)~='string' or #name>80 or not name:match("^[%w!#$%%&'*+.^_`|~-]+$")
            or type(value)~='string' or #value>8192 or value:find('%c') then return end
        count=count+1
        if count>32 then return end
        headers[#headers+1]=name..': '..value
    end
    table.sort(headers)
    if #table.concat(headers,'\r\n')>16384 then return end
    return headers
end

function X.media_server_resolve(uri,callback)
    local source_id,item_id=X.media_server_parse(uri)
    if not source_id then callback(nil,'Invalid media server item.');return end
    if active and active.uri==uri and active.proxy_job then
        callback(active.source);return
    end
    return X.media_server_request({action='resolve',source_id=source_id,item_id=item_id},function(result,err)
        if not result then callback(nil,err);return end
        local headers=validate_stream(result)
        if not headers then callback(nil,'The server returned an unsupported media address.');return end
        result.header_fields=headers
        result.title=remember_metadata(uri,result).title
        callback(result)
    end)
end

-- Older history entries only carry the portable item URI. Resolve artwork
-- for visible cards, one at a time, without saving stream URLs or headers.
local looking_up=false
local retry_after=setmetatable({},{__mode='k'})
function X.recent_server_art(item)
    if prefs.thumbnails~='yes' or prefs.library_covers=='no' then return end
    local uri=item.path
    local art=X.media_server_playback_art(uri)
    if art then return art end
    if looking_up or (retry_after[item] or 0)>mp.get_time() then return end
    looking_up=true
    retry_after[item]=mp.get_time()+300
    X.media_server_resolve(uri,function(result)
        looking_up=false
        local cover=result and cover_id(result.cover)
        if cover and item.path==uri then
            local meta=remember_metadata(uri,{cover=cover})
            item.cover=cover
            item.cover_scope=meta.cover_scope
            if X.defer_playback_save then X.defer_playback_save() end
        end
        dirty=true
        if X.wake then X.wake('background') end
    end)
end

local function remember_music_scope(uri,item)
    local browser=X.media_servers
    local source_id=X.media_server_parse(uri)
    if type(item)~='table' or item.kind~='audio' or not browser or not browser.source
        or browser.source.id~=source_id then return end
    for _,row in ipairs(browser.items) do
        if row.id==item.id then
            metadata[uri].music_scope={items=browser.items,container=browser.container,
                query=browser.query,next_offset=browser.next_offset}
            return
        end
    end
end

function X.media_server_dj(source,recent,excluded,current,callback,rank)
    local source_id=X.media_server_parse(source)
    local seed=X.media_server_metadata(source)
    if not source_id or not seed then callback();return end
    local function pick(scope)
        local selected,score
        for _,item in ipairs(scope.items or {}) do
            if item.kind=='audio' then
                local uri=X.media_server_uri(source_id,item.id)
                local key=uri and X.key(uri)
                if key and not excluded[key] then
                    local candidate=rank(item,key)
                    if not score or candidate>score then selected,score=item,candidate end
                end
            end
        end
        if not selected then return end
        local uri=X.media_server_uri(source_id,selected)
        if not uri then return end
        metadata[uri].music_scope=scope
        return uri,selected.title
    end

    local scope=seed.music_scope
    if scope then
        local uri,title=pick(scope)
        if uri and not recent[X.key(uri)] then callback(uri,title);return end
    end
    local query
    if scope and scope.next_offset then query=scope.query
    elseif seed.artist and seed.artist~='' then query=seed.artist end
    if query=='' then query=nil end
    local container=scope and scope.next_offset and scope.container or nil
    X.media_server_request({action=query and 'search' or 'browse',source_id=source_id,container=container,
        query=query,offset=scope and scope.next_offset or 0,limit=60},function(result)
        if not current() then return end
        if result then
            local uri,title=pick({items=result.items,container=container,query=query,next_offset=result.next_offset})
            if uri then callback(uri,title);return end
        end
        if scope then callback(pick(scope)) else callback() end
    end)
end

function X.media_server_play(source,item,append)
    local uri=X.media_server_uri(source,item)
    if not uri then toast(X.ui_text('Could not open media'));return false end
    if X.jam_music_media and X.jam_music_media() then return X.jam_queue_tracks({uri},not append) end
    remember_music_scope(uri,item)
    if not append then
        X.return_library=X.media_server_remember_browse and X.media_server_remember_browse(source) or false
        update_current();save_history();pending=nil
    end
    local ok=mp.commandv('loadfile',uri,append and 'append' or 'replace')
    if not append then X.start_selection(ok) end
    if not ok then toast(X.ui_text('Could not open media'));return false end
    if append then toast(X.ui_text('Added to queue')) else close_ui() end
    return true
end

function X.media_server_active(uri)
    if active and active.uri==(uri or gp('path')) then return active end
end

function X.media_server_proxy_input(uri,url,callback)
    if not validate_stream({url=url,headers={}}) then
        callback(nil,'The server returned an unsupported media address.');return
    end
    local current=active
    if not current or current.uri~=uri or not current.proxy_job then
        callback({url=url,headers={}});return
    end
    return X.media_server_request({action='proxy-register',proxy_url=current.source.url,url=url},function(result,err)
        if active~=current or not current.proxy_job then
            callback(nil,'This media server item is no longer playing.');return
        end
        if not result then callback(nil,err);return end
        local headers=validate_stream(result)
        local prefix=current.source.url:match('^(http://127%.0%.0%.1:%d+/[%w_-]+/)root$')
        if not headers or #headers~=0 or not prefix or result.url:sub(1,#prefix)~=prefix then
            callback(nil,'The server returned an unsupported media address.');return
        end
        result.header_fields={}
        callback(result)
    end)
end

local function remove_proxy_state(record,retries)
    local state=record.state_path
    if not state then return end
    local function remove(file)
        return os.remove(file) or not utils.file_info(file)
    end
    local removed_ready=remove(state)
    local removed_temp=remove(state..'.tmp')
    -- The helper can be reading the ready file when Windows denies deletion.
    if (not removed_ready or not removed_temp) and retries>0 and not X.quitting then
        mp.add_timeout(.05,function() remove_proxy_state(record,retries-1) end)
    end
end

local function stop_proxy(record)
    if record.proxy_watch then record.proxy_watch:kill();record.proxy_watch=nil end
    local job=record.proxy_job
    record.proxy_job=nil
    remove_proxy_state(record,10)
    if job then mp.abort_async_command(job) end
end

local function stop_active()
    local previous=active
    active=nil
    if previous and previous.stall_timer then previous.stall_timer:kill() end
    if previous then stop_proxy(previous) end
end

-- Record stalls while they are happening, even if the user stops the song
-- before the cache refills. Never include the URL or authentication headers.
mp.observe_property('paused-for-cache','bool',function(_,waiting)
    local record=active
    if not record or record.source.kind~='audio' then return end
    if record.stall_timer then record.stall_timer:kill();record.stall_timer=nil end
    if not waiting or not X.activity_log then return end
    record.stall_timer=mp.add_timeout(5,function()
        record.stall_timer=nil
        if active~=record or not gb('paused-for-cache',false) or gb('pause',false) then return end
        X.activity_log('Media servers','Waiting for audio',string.format(
            '%.1f s buffered | receiving %.0f kbps | audio %.0f kbps',
            gn('demuxer-cache-duration',0),gn('cache-speed',0)*8/1000,gn('audio-bitrate',0)/1000),'warn')
    end)
end)

local function finish_load(attempt,result,err)
    if loading~=attempt then return end
    loading=nil
    if attempt.timer then attempt.timer:kill() end
    if attempt.cancel_timer then attempt.cancel_timer:kill() end
    if attempt.proxy_watch then attempt.proxy_watch:kill();attempt.proxy_watch=nil end
    if result then
        attempt.source=result
        active=attempt
        mp.set_property_native('file-local-options/http-header-fields',result.header_fields)
        mp.set_property('file-local-options/force-media-title',result.title)
        mp.set_property('file-local-options/tls-verify','yes')
        -- With inherited aid=no, mpv can play just the embedded cover and
        -- reach EOF almost immediately. Restore selection for this song only.
        if result.kind=='audio' and gp('options/aid')=='no' then
            if mp.set_property('file-local-options/aid','auto') and X.activity_log then
                X.activity_log('Media servers','Enabled audio for this song','Inherited audio selection was off')
            end
        end
        -- Authenticated audio may cross a slow tunnel behind the loopback URL.
        if result.kind=='audio' and attempt.proxy_job then
            mp.set_property('file-local-options/cache','yes')
            mp.set_property('file-local-options/cache-pause-initial','yes')
            mp.set_property('file-local-options/cache-pause-wait','4')
        end
        mp.set_property('stream-open-filename',result.url)
    else
        stop_proxy(attempt)
        active=nil
        mp.set_property('stream-open-filename','memory://')
        if not X.quitting and not attempt.cancelled then
            if X.media_server_browse_error then X.media_server_browse_error(attempt.uri,err) end
            local message=X.ui_text(text(err,'Could not open media'))
            load_failure={uri=attempt.uri,playlist_entry_id=attempt.playlist_entry_id,message=message}
            toast(message)
        end
    end
    attempt.hook:cont()
    attempt.hook=nil
end

local function proxy_ready(attempt)
    local file=io.open(attempt.state_path,'rb')
    if not file then return end
    local raw=file:read(65537);file:close()
    local result=raw and #raw<=65536 and utils.parse_json(raw)
    local headers=type(result)=='table' and result.ok==true and validate_stream(result)
    local port,token
    if type(result)=='table' and type(result.url)=='string' then
        port,token=result.url:match('^http://127%.0%.0%.1:(%d+)/([%w_-]+)/root$')
    end
    port=tonumber(port)
    if not headers or #headers~=0 or not port or port<1024 or port>65535 or not token or #token<24 then
        finish_load(attempt,nil,'Could not start authenticated media playback.');return
    end
    result.header_fields={}
    result.title=remember_metadata(attempt.uri,result).title
    finish_load(attempt,result)
end

local function start_proxy(attempt)
    local source_id,item_id=X.media_server_parse(attempt.uri)
    local owner=utils.getpid and tonumber(utils.getpid())
    if not owner or owner<=0 then
        finish_load(attempt,nil,'Could not start authenticated media playback.');return
    end
    proxy_serial=proxy_serial+1
    attempt.state_path=path('~~/kairo-cache/media-proxy-'..owner..'-'..os.time()..'-'..proxy_serial..'.json')
    os.remove(attempt.state_path)
    os.remove(attempt.state_path..'.tmp')
    local exited=false
    local job=X.media_server_request({action='proxy',source_id=source_id,item_id=item_id,
        state_path=attempt.state_path,owner=owner},function(_,err)
        exited=true;attempt.proxy_job=nil
        if attempt.proxy_watch then attempt.proxy_watch:kill();attempt.proxy_watch=nil end
        remove_proxy_state(attempt,10)
        if loading==attempt then
            finish_load(attempt,nil,err or 'Could not start authenticated media playback.')
        elseif active==attempt then
            active=nil
            if not X.quitting then
                toast(X.ui_text('The media server connection ended.'))
                mp.commandv('stop')
            end
        end
    end)
    if exited or loading~=attempt then return end
    attempt.proxy_job=job
    if not job then finish_load(attempt,nil,'Could not start authenticated media playback.');return end
    attempt.proxy_watch=mp.add_periodic_timer(.05,function()
        if loading==attempt then proxy_ready(attempt) end
    end)
end

local function cancel_load()
    local attempt=loading
    if not attempt then return end
    attempt.cancelled=true
    if attempt.job then mp.abort_async_command(attempt.job) end
    finish_load(attempt,nil)
end

mp.add_hook('on_load',5,function(hook)
    stop_active()
    load_failure=nil
    local uri=gp('path','')
    if not X.media_server_is_uri(uri) then
        if X.prepare_music_output then X.prepare_music_output(uri) end
        return
    end
    mp.set_property('file-local-options/ytdl','no')
    hook:defer()
    local attempt={uri=uri,hook=hook}
    for _,entry in ipairs(mp.get_property_native('playlist') or {}) do
        if entry.current then attempt.playlist_entry_id=entry.id;break end
    end
    loading=attempt
    -- Hook waits can delay property notifications while loadfile still changes the value.
    attempt.cancel_timer=mp.add_periodic_timer(0.1,function()
        if loading==attempt and mp.get_property_native('playback-abort') then cancel_load() end
    end)
    attempt.timer=mp.add_timeout(35,function()
        if loading~=attempt then return end
        if attempt.job then mp.abort_async_command(attempt.job) end
        finish_load(attempt,nil,'The media server did not respond in time.')
    end)
    -- Jellyfin and Emby always need an authenticated proxy. Let it fetch
    -- the item and PlaybackInfo once, keeping the token inside the helper.
    local id=X.media_server_parse(uri)
    local browser=X.media_servers or {}
    local source=browser.source
    if not source or source.id~=id then
        source=nil
        for _,candidate in ipairs(browser.sources or {}) do
            if candidate.id==id then source=candidate;break end
        end
    end
    if source and (source.type=='jellyfin' or source.type=='emby') then
        start_proxy(attempt)
        return
    end
    local completed=false
    local job=X.media_server_resolve(uri,function(result,err)
        completed=true;attempt.job=nil
        if loading~=attempt then return end
        if result and #result.header_fields>0 then start_proxy(attempt)
        else finish_load(attempt,result,err) end
    end)
    if not completed then attempt.job=job end
end)

mp.observe_property('playback-abort','bool',function(_,aborting)
    if aborting then cancel_load() end
end)

mp.register_event('file-loaded',function()
    local record=X.media_server_active()
    if not record or record.source.kind~='audio' or gp('aid')~='no'
        or gp('lavfi-complex','')~='' then return end
    -- A stale numeric choice can also leave only the cover selected.
    -- Try once at load, never after a deliberate mid-song track change.
    for _,track in ipairs(mp.get_property_native('track-list') or {}) do
        if track.type=='audio' and track.id and not track.external then
            if mp.set_property('file-local-options/aid',tostring(track.id)) and gp('aid')~='no' then
                if X.activity_log then X.activity_log('Media servers','Selected available audio track',tostring(track.id)) end
                return
            end
            local message=X.language_text('音声出力を確認してください','Could not start audio. Check the audio output device.')
            if X.activity_log then X.activity_log('Media servers',message,'','error') end
            toast(message)
            return
        end
    end
    if X.activity_log then X.activity_log('Media servers','No audio track found in song','','error') end
    toast(X.language_text('音声トラックがありません','No audio track found in this song'))
end)

mp.register_event('end-file',function(event)
    if active and (not event.playlist_entry_id or not active.playlist_entry_id
        or event.playlist_entry_id==active.playlist_entry_id) then stop_active() end
end)

mp.register_event('shutdown',function()
    local attempt=loading
    if attempt then
        if attempt.job then mp.abort_async_command(attempt.job) end
        finish_load(attempt,nil)
    end
    stop_active()
end)
