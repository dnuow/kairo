-- Keep both misses and hits. Evict one old entry at a time so moving
-- between large album grids never flushes the entire working set.
local function remember(cache,key,value,limit)
    if not cache[key] then
        local slot=cache[0] or 1
        if cache[slot] then cache[cache[slot]]=nil end
        cache[slot]=key;cache[0]=slot%limit+1
    end
    cache[key]=value
end
function X.reset_cover_lookup()
    X.cover_cache={};X.cover_results={}
end
local names={'cover.jpg','cover.png','cover.jpeg','cover.webp','folder.jpg','folder.png','front.jpg','front.png','artwork.jpg','artwork.png','album.jpg','album.png','poster.jpg','poster.png'}
local extensions={'.jpg','.jpeg','.png','.webp'}
local windows=package.config:sub(1,1)=='\\'
local function image_key(name)
    return windows and name:lower() or name
end
local function directory(dir,now)
    local cached=X.cover_cache[dir]
    if cached and now-cached.time<15 then return cached end
    local result={time=now}
    local entries=utils.readdir and utils.readdir(dir,'files')
    if entries and #entries>0 then
        local first,preferred,count=nil,nil,0
        result.images={}
        for _,name in ipairs(entries) do
            local low=name:lower()
            if low:match('%.png$') or low:match('%.jpe?g$') or low:match('%.webp$') then
                count=count+1
                -- Large image collections use direct probes for exact matches.
                if count>128 then result.images=nil else result.images[image_key(name)]=true end
                first=first or name
                if not preferred and (low:find('cover',1,true) or low:find('front',1,true) or low:find('folder',1,true) or low:find('album',1,true) or low:find('art',1,true) or low:find('poster',1,true) or low:find('scan',1,true)) then
                    preferred=name
                end
            end
        end
        if first then result.fallback=utils.join_path(dir,preferred or first) end
    end
    remember(X.cover_cache,dir,result,512)
    return result
end
local function named(dir,listing)
    if dir=='' then return end
    if listing and listing.named~=nil then return listing.named or nil end
    for _,name in ipairs(names) do
        if not listing or not listing.images or listing.images[name] then
            local file=utils.join_path(dir,name)
            if X.cached_info(file) then
                if listing then listing.named=file end
                return file
            end
        end
    end
    if listing then listing.named=false end
end
local function custom_art(item,file,dir)
    local artwork=X.library.artwork
    if not next(artwork) then return end
    local group,_,season=X.metadata(file)
    local tags=X.tags(file)
    local key=X.key(file)
    for _,k in ipairs({item.art_key or key,key,'season:'..group..':'..season,'series:'..group,'album:'..tags.artist..'\n'..tags.album,'artist:'..tags.artist,'folder:'..X.key(dir)}) do
        local selected=artwork[k]
        if selected and X.cached_info(selected) then return selected end
    end
end
local function cover_source_uncached(item,specific_video,named_only)
    if prefs.library_covers~='yes' or item.preview_time~=nil then return nil end
    local file=item.path;if not file or file:match('^%a[%w+.-]*://') then return nil end
    local dir=X.dirname(file)
    local artwork=X.library.artwork
    if specific_video then
        local selected=artwork[X.key(file)]
        if selected and X.cached_info(selected) then return selected end
    else
        local selected=custom_art(item,file,dir)
        if selected then return selected end
    end
    local listing=not specific_video and dir~='' and directory(dir,mp.get_time())
    local stem=file:gsub('%.[^%.\\/]+$','')
    local base=stem:match('[^\\/]+$') or stem
    for _,ext in ipairs(extensions) do
        if not listing or not listing.images or listing.images[image_key(base..ext)] then
            if X.cached_info(stem..ext) then return stem..ext,listing and listing.time end
        end
    end
    if listing then
        local selected=named(dir,listing)
        if selected then return selected,listing.time end
        -- Do not inherit unrelated parent art from a mixed music folder.
        -- A disc folder is the exception: the album cover lives one level up.
        if named_only then
            local leaf=dir:lower():match('[^/\\]+$') or ''
            if not (leaf:match('^cd[%s_-]*%d+') or leaf:match('^dis[ck][%s_-]*%d+')) then return nil,listing.time end
        end
        if listing.parent==nil then listing.parent=named(X.dirname(dir)) or false end
        if listing.parent then return listing.parent,listing.time end
        return not named_only and listing.fallback or nil,listing.time
    end
end
function X.cover_source(item)
    if item.preview_time~=nil or prefs.library_covers~='yes' then return nil end
    if not X.cover_results or not X.cover_cache or X.cover_results.directories~=X.cover_cache then
        X.reset_cover_lookup()
        X.cover_results.directories=X.cover_cache
    end
    local path=item.path
    local kind=path and X.media_kind and X.media_kind(path)
    local specific_video=path and item.library_preview and not item.art_key and kind~='Music'
    -- Arbitrary folder images are only useful for video collections. Music
    -- requires an explicit choice, track sidecar or recognized album cover.
    local named_only=item.named_only or item.strict_cover or item.preview_shape=='music-cover'
        or (item.art_key and item.art_key:match('^album:'))
        or kind=='Music'
    local key=(path or '')..':'..(item.art_key or '')..(specific_video and ':video-preview' or named_only and ':named' or '')
    local now=mp.get_time();local cached=X.cover_results[key]
    if cached and now-cached.time<15 then return cached.path end
    local selected,checked=cover_source_uncached(item,specific_video,named_only)
    remember(X.cover_results,key,{time=checked or now,path=selected},2048)
    return selected
end

-- Never enumerate cold album folders while building a grid. Keep only the
-- current viewport and one batch in flight, with a synchronous fallback.
if not X.album_reader and mp.register_script_message and mp.get_script_name and not rawget(_G,'__KAIRO_MOCK') then
    local reader,started,failed,flight,timer,queued
    local serial=0
    local function fallback()
        failed=true;flight=nil;timer=nil
        if mode=='library' then dirty=true;X.wake() end
    end
    local function flush()
        queued=nil
        if not reader or flight or failed or mode~='library' or X.quitting then return end
        local rows=X.album_pending
        if not rows or #rows==0 then return end
        X.album_pending={}
        local payload=utils.format_json(rows)
        if not payload then fallback();return end
        serial=serial+1
        flight={id=tostring(serial),rows=rows,cache=X.cover_results}
        timer=mp.add_timeout(5,fallback)
        mp.commandv('script-message-to',reader,'album-read',mp.get_script_name(),flight.id,payload)
    end
    mp.register_script_message('album-reader-started',function(name)
        if not started or reader or failed or not name:match('^kairo_cover_reader%d*$') then return end
        reader=name;timer:kill();flush()
    end)
    mp.register_script_message('album-ready',function(id,data)
        if not flight or id~=flight.id then return end
        timer:kill()
        local batch=flight;flight=nil
        local rows=utils.parse_json(data)
        if not rows or #rows~=#batch.rows then fallback();return end
        if batch.cache==X.cover_results then
            for i,row in ipairs(rows) do
                local item=batch.rows[i]
                local key=item.path..':'..item.art_key..':named'
                local now=mp.get_time()
                remember(batch.cache,key,{path=row[1] or nil,time=now,info=row[2]},2048)
                if type(row[2])=='table' then
                    X.store_info(row[1] or item.path,row[2],now)
                end
            end
        end
        if mode=='library' and not X.quitting then
            dirty=true;X.wake()
            if X.album_pending and #X.album_pending>0 then flush() end
        end
    end)
    function X.wait_album(item)
        if failed or mode~='library' or not item.art_key or not item.art_key:match('^album:')
            or item.preview_shape~='library-square' or item.server_art or not item.path
            or item.path:find('://',1,true) or prefs.library_covers~='yes' then return end
        if not X.cover_results or X.cover_results.directories~=X.cover_cache then
            X.reset_cover_lookup();X.cover_results.directories=X.cover_cache
        end
        local key=item.path..':'..item.art_key..':named'
        local hit=X.cover_results[key]
        if hit and mp.get_time()-hit.time<15 then
            -- The worker already statted this exact source. Keep its size and timestamp
            -- with the cover decision instead of blocking again after the 2s stat TTL.
            item.album_info=hit.info
            return
        end
        -- One manual override must not send every other album back to
        -- synchronous directory enumeration on the rendering thread.
        if next(X.library.artwork) then
            local selected=custom_art(item,item.path,X.dirname(item.path))
            if selected then
                remember(X.cover_results,key,{path=selected,time=mp.get_time()},2048)
                return
            end
        end
        if not started then
            started=true;timer=mp.add_timeout(3,fallback)
            mp.commandv('load-script',path('~~/kairo-modules/system/assets/kairo-cover-reader.lua'))
        end
        local pending=X.album_pending or {}
        X.album_pending=pending
        if #pending<56 then pending[#pending+1]={path=item.path,art_key=item.art_key} end
        if reader and not flight and not queued then queued=mp.add_timeout(0,flush) end
        return true
    end
end
