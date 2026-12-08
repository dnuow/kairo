local cover_cache_n,cover_res_n=0,0
function X.reset_cover_lookup()
    X.cover_cache={};X.cover_results={};cover_cache_n,cover_res_n=0,0
end
local function cover_source_uncached(item)
    if prefs.library_covers~='yes' or item.preview_time~=nil then return nil end
    local file=item.path;if not file or file:match('^%a[%w+.-]*://') then return nil end
    local dir=X.dirname(file)
    local artwork=X.library.artwork
    if next(artwork) then
        local group,_,season=X.metadata(file)
        local tags=X.tags(file)
        local key=X.key(file)
        for _,k in ipairs({item.art_key or key,key,'season:'..group..':'..season,'series:'..group,'album:'..tags.artist..'\n'..tags.album,'artist:'..tags.artist,'folder:'..X.key(dir)}) do
            local selected=artwork[k]
            if selected and X.cached_info(selected) then return selected end
        end
    end
    if type(X.cover_cache[file])=='string' and X.cached_info(X.cover_cache[file]) then return X.cover_cache[file] end
    local dirs={dir,X.dirname(dir)}
    local stem=file:gsub('%.[^%.\\/]+$','')
    local candidates={stem..'.jpg',stem..'.jpeg',stem..'.png',stem..'.webp'}
    for _,folder in ipairs(dirs) do if folder~='' then
        for _,name in ipairs({'cover.jpg','cover.png','cover.jpeg','cover.webp','folder.jpg','folder.png','front.jpg','front.png','artwork.jpg','artwork.png','album.jpg','album.png','poster.jpg','poster.png'}) do candidates[#candidates+1]=utils.join_path(folder,name) end
    end end
    for _,p in ipairs(candidates) do
        if X.cached_info(p) then
            if cover_cache_n>=256 then X.cover_cache={};cover_cache_n=0 end
            if not X.cover_cache[file] then cover_cache_n=cover_cache_n+1 end
            X.cover_cache[file]=p;return p
        end
    end
    if dir~='' then
        local entries=utils.readdir(dir,'files')
        if type(entries)=='table' then
            local preferred,any_img=nil,nil
            for i=1,#entries do
                local n=entries[i]
                local low=n:lower()
                if low:match('%.png$') or low:match('%.jpe?g$') or low:match('%.webp$') then
                    if not any_img then any_img=n end
                    if not preferred and (low:find('cover',1,true) or low:find('front',1,true) or low:find('folder',1,true) or low:find('album',1,true) or low:find('art',1,true) or low:find('poster',1,true) or low:find('scan',1,true)) then
                        preferred=n
                    end
                end
            end
            local chosen=preferred or any_img
            if chosen then
                local full=utils.join_path(dir,chosen)
                if cover_cache_n>=256 then X.cover_cache={};cover_cache_n=0 end
                if not X.cover_cache[file] then cover_cache_n=cover_cache_n+1 end
                X.cover_cache[file]=full;return full
            end
        end
    end
    X.cover_cache[file]=nil;return nil
end
function X.cover_source(item)
    if item.preview_time~=nil or prefs.library_covers~='yes' then return nil end
    X.cover_results=X.cover_results or {}
    local key=(item.path or '')..':'..(item.art_key or '')
    local now=mp.get_time();local cached=X.cover_results[key]
    if cached and now-cached.time<15 then return cached.path end
    if cover_res_n>=256 then X.cover_results={};cover_res_n=0 end
    if not cached then cover_res_n=cover_res_n+1 end
    local selected=cover_source_uncached(item);X.cover_results[key]={time=now,path=selected};return selected
end
