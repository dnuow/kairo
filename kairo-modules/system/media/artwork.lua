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
local function cover_source_uncached(item,specific_video,named_only)
    if prefs.library_covers~='yes' or item.preview_time~=nil then return nil end
    local file=item.path;if not file or file:match('^%a[%w+.-]*://') then return nil end
    local dir=X.dirname(file)
    local artwork=X.library.artwork
    if specific_video then
        local selected=artwork[X.key(file)]
        if selected and X.cached_info(selected) then return selected end
    elseif next(artwork) then
        local group,_,season=X.metadata(file)
        local tags=X.tags(file)
        local key=X.key(file)
        for _,k in ipairs({item.art_key or key,key,'season:'..group..':'..season,'series:'..group,'album:'..tags.artist..'\n'..tags.album,'artist:'..tags.artist,'folder:'..X.key(dir)}) do
            local selected=artwork[k]
            if selected and X.cached_info(selected) then return selected end
        end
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
    local specific_video=path and item.library_preview and not item.art_key and X.media_kind(path)~='Music'
    -- Arbitrary folder images are only useful for video collections. Music
    -- requires an explicit choice, track sidecar or recognized album cover.
    local named_only=item.named_only or item.strict_cover or item.preview_shape=='music-cover'
        or (item.art_key and item.art_key:match('^album:'))
        or (path and X.media_kind and X.media_kind(path)=='Music')
    local key=(path or '')..':'..(item.art_key or '')..(specific_video and ':video-preview' or named_only and ':named' or '')
    local now=mp.get_time();local cached=X.cover_results[key]
    if cached and now-cached.time<15 then return cached.path end
    local selected,checked=cover_source_uncached(item,specific_video,named_only)
    remember(X.cover_results,key,{time=checked or now,path=selected},2048)
    return selected
end
