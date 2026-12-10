-- Keep portable queue entries separate from authenticated playback addresses.
local metadata, order = {}, {}
local active, loading
local MAX_METADATA = 256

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

local function remember_metadata(uri,item)
    if not metadata[uri] then
        order[#order+1]=uri
        if #order>MAX_METADATA then metadata[table.remove(order,1)]=nil end
    end
    local old=metadata[uri] or {}
    metadata[uri]={title=text(item.title,old.title or 'Media server item'),
        artist=text(item.artist,old.artist),album=text(item.album,old.album),
        kind=item.kind=='audio' and 'audio' or item.kind=='video' and 'video' or old.kind,
        duration=tonumber(item.duration) or old.duration}
    return metadata[uri]
end

function X.media_server_uri(source,item)
    local id=type(source)=='table' and source.id or source
    local item_id=type(item)=='table' and item.id or item
    if type(id)~='string' or type(item_id)~='string' then return end
    local uri='kairo-media://'..encode(id)..'/'..encode(item_id)
    if not X.media_server_is_uri(uri) then return end
    if type(item)=='table' then remember_metadata(uri,item) end
    return uri
end

function X.media_server_metadata(uri)
    if not X.media_server_is_uri(uri) then return end
    if metadata[uri] then return metadata[uri] end
    for _,item in ipairs(history or {}) do
        if item.path==uri then
            return remember_metadata(uri,{title=item.title,kind=item.audio and 'audio' or 'video',
                artist=item.artist,album=item.album,duration=item.duration})
        end
    end
    local saved=(X.library.favorite_metadata or {})[uri]
    if saved then return remember_metadata(uri,{title=saved.title,artist=saved.artist,album=saved.album,
        kind=saved.kind=='music' and 'audio' or 'video'}) end
    return {title='Media server item'}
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
    return X.media_server_request({action='resolve',source_id=source_id,item_id=item_id},function(result,err)
        if not result then callback(nil,err);return end
        local headers=validate_stream(result)
        if not headers then callback(nil,'The server returned an unsupported media address.');return end
        result.header_fields=headers
        result.title=remember_metadata(uri,result).title
        callback(result)
    end)
end

function X.media_server_play(source,item,append)
    local uri=X.media_server_uri(source,item)
    if not uri then toast(X.ui_text('Could not open media'));return false end
    if not append then
        X.return_library=false
        update_current();save_history();pending=nil
    end
    local ok=mp.commandv('loadfile',uri,append and 'append' or 'replace')
    if not ok then toast(X.ui_text('Could not open media'));return false end
    if append then toast(X.ui_text('Added to queue')) else close_ui() end
    return true
end

function X.media_server_active(uri)
    if active and active.uri==(uri or gp('path')) then return active end
end

local function finish_load(attempt,result,err)
    if loading~=attempt then return end
    loading=nil
    if attempt.timer then attempt.timer:kill() end
    if attempt.cancel_timer then attempt.cancel_timer:kill() end
    if result then
        active={uri=attempt.uri,source=result}
        mp.set_property_native('file-local-options/http-header-fields',result.header_fields)
        mp.set_property('file-local-options/force-media-title',result.title)
        mp.set_property('file-local-options/tls-verify','yes')
        mp.set_property('stream-open-filename',result.url)
    else
        active=nil
        mp.set_property('stream-open-filename','memory://')
        if not X.quitting and not attempt.cancelled then toast(X.ui_text(err or 'Could not open media')) end
    end
    attempt.hook:cont()
end

local function cancel_load()
    local attempt=loading
    if not attempt then return end
    attempt.cancelled=true
    if attempt.job then mp.abort_async_command(attempt.job) end
    finish_load(attempt,nil)
end

mp.add_hook('on_load',5,function(hook)
    active=nil
    local uri=gp('path','')
    if not X.media_server_is_uri(uri) then return end
    mp.set_property('file-local-options/ytdl','no')
    hook:defer()
    local attempt={uri=uri,hook=hook}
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
    attempt.job=X.media_server_resolve(uri,function(result,err) finish_load(attempt,result,err) end)
end)

mp.observe_property('playback-abort','bool',function(_,aborting)
    if aborting then cancel_load() end
end)

mp.register_event('shutdown',function()
    local attempt=loading
    if attempt then
        if attempt.job then mp.abort_async_command(attempt.job) end
        finish_load(attempt,nil)
    end
    active=nil
end)
