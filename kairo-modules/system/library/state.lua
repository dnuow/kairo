X={query='',group=nil,thumbs={},shown={},failed={},thumb_paths={},thumb_state={},busy=false,scan_busy=false,cache=nil,cache_dir=path('~~/kairo-cache/'),last_sound=0}
X.clean_appearance_preferences=clean_appearance_preferences
-- Leave the catalog out of module initialization. The first reader still
-- gets a complete, migrated snapshot, including the separate progress file.
local library_file,progress_file=path('~~/kairo-library.json'),path('~~/kairo-progress.json')
local pending_file=path('~~/kairo-playback-tags.json')
-- A quick exit can beat the normal debounced save. Keep only those tracks
-- in a small atomic file tied to the exact catalog they were learned from.
local function restore_tags(lib)
    local revision=catalog_revision and catalog_revision(library_file,pending_file)
    if not revision then return end
    local pending=read(pending_file)
    if pending.revision~=revision or type(pending.tracks)~='table' then return end
    for key,item in pairs(pending.tracks) do
        if type(key)=='string' and type(item)=='table' and type(item.media)=='table' and type(item.added)=='number' then
            lib.media[key],lib.added[key]=item.media,item.added
            X.pending_tags=X.pending_tags or {}
            X.pending_tags[key]=true
        end
    end
end
function X.save_pending_tags()
    local revision=catalog_revision and catalog_revision(library_file)
    if not revision or not X.pending_tags then return false end
    local tracks,count={},0
    for key in pairs(X.pending_tags) do
        count=count+1
        if count>128 then return false end
        tracks[key]={media=X.library.media[key],added=X.library.added[key]}
    end
    return write(pending_file,{revision=revision,tracks=tracks})
end
-- During Home startup, let mpv decode large top-level collections in
-- batches. Only split on member boundaries outside strings. mpv still
-- validates each batch and the enclosing object. Unusual shapes or errors
-- fall back to the standard full read and its normal backup handling.
local function decode_catalog(raw)
    if #raw<512*1024 then return end
    local first=raw:find('%S')
    if not first or raw:sub(first,first)~='{' then return end
    local pieces,fields,seen={},{},{}
    local depth,start,member,i=1,1,first+1,first+1
    local key,opening,chunk,values
    local deadline=mp.get_time()+.005
    local function append(last)
        local array=opening=='['
        local batch=utils.parse_json(opening..raw:sub(chunk,last)..(array and ']' or '}'))
        if type(batch)~='table' or not next(batch) then return false end
        if not values then values=batch
        elseif array then
            for j=1,#batch do values[#values+1]=batch[j] end
        else
            for k,v in pairs(batch) do values[k]=v end
        end
        return true
    end
    local check=i+32768
    while depth>0 do
        if i>=check then
            if mp.get_time()>=deadline then
                -- A foreground request resumes with true to use mpv's fast
                -- single-pass decoder on these same bytes.
                if coroutine.yield() then return end
                deadline=mp.get_time()+.005
            end
            check=i+32768
        end
        local pos=raw:find('[%[%]{}",]',i)
        if not pos then return end
        local ch=raw:sub(pos,pos)
        if ch=='"' then
            -- Skip escaped characters in pairs, including escaped backslashes.
            repeat
                pos=raw:find('["\\]',pos+1)
                if not pos then return end
                if raw:byte(pos)==34 then break end
                pos=pos+1
            until false
        elseif ch=='[' or ch=='{' then
            if depth==1 then
                key=raw:sub(member,pos-1):match('^%s*"([%w_]+)"%s*:%s*$')
                if not key or seen[key] then return end
                seen[key]=true
                opening,chunk,values=ch,pos+1,nil
            end
            depth=depth+1
        elseif ch==',' then
            if depth==1 then member=pos+1
            elseif depth==2 and pos-chunk>=128*1024 then
                if not append(pos-1) then return end
                chunk=pos+1
            end
        else
            if depth==2 and values then
                if not append(pos-1) then return end
                fields[key]=values
                pieces[#pieces+1]=raw:sub(start,member-1)..'"'..key..'":'..opening
                start=pos
            end
            depth=depth-1
        end
        i=pos+1
    end
    if not next(fields) then return end
    pieces[#pieces+1]=raw:sub(start)
    local lib=utils.parse_json(table.concat(pieces))
    if type(lib)~='table' then return end
    for name,v in pairs(fields) do
        if type(lib[name])~='table' or next(lib[name]) then return end
        lib[name]=v
    end
    return lib
end

local function load_library(decode)
    local lib=read(library_file,decode)
    if type(lib.roots)~='table' then lib.roots={} end
    if type(lib.files)~='table' then lib.files={} end
    local map_meta=getmetatable(utils.parse_json('{}'))
    if #lib.files>0 and type(lib.media)=='table' and next(lib.media)==nil and getmetatable(lib.media)==getmetatable(utils.parse_json('[]')) then
        lib.tag_repair_pending=true
    end
    for _,key in ipairs({'favorites','progress','media','added','artwork','overrides','favorite_paths','favorite_metadata','server_media'}) do
        local values=lib[key]
        lib[key]=setmetatable(type(values)=='table' and values or {},map_meta)
    end
    local saved_progress=read(progress_file)
    for key,value in pairs(saved_progress) do if type(key)=='string' and type(value)=='table' then
        local old=lib.progress[key]
        if not old or (tonumber(value.updated) or 0)>(tonumber(old.updated) or 0) then lib.progress[key]=value end
    end end
    if X.migrate_path_keys then X.migrate_path_keys(lib) end
    restore_tags(lib)
    return lib
end
-- Publish only a complete snapshot. If a foreground action needs the
-- library first, it takes over the same read, never a second generation.
local loading
local function advance(foreground)
    local ok,lib=coroutine.resume(loading,foreground)
    if not ok then
        loading=nil
        mp.msg.warn('Catalog preloading failed, retrying the standard read')
        lib=load_library()
    elseif coroutine.status(loading)~='dead' then return end
    loading=nil
    X.library=lib
    setmetatable(X,nil)
    return lib
end
local waiters
function X.prepare_library(done)
    if rawget(X,'library') then done();return end
    if waiters then waiters[#waiters+1]=done;return end
    waiters={done}
    loading=coroutine.create(function() return load_library(decode_catalog) end)
    local function step()
        if X.quitting then return end
        if loading and not advance() then mp.add_timeout(.001,step);return end
        local ready=waiters
        waiters=nil
        for _,callback in ipairs(ready) do callback() end
    end
    step()
end
setmetatable(X,{__index=function(self,key)
    if key~='library' then return end
    if loading then
        return advance(true)
    end
    local lib=load_library()
    self.library=lib
    setmetatable(self,nil)
    return lib
end})
X.nav={{'All media','all'},{'Series','series'},{'Folders','folders'},{'Favorites','favorites'},{'Continue','progress'},{'Search','search'},{'Manage library','manage'}}
X.browser={view='series',stack={},focus='content',nav=2}
X.progress_dirty=false
X.info_cache={}
X.info_keys={}
X.info_next=1
function X.cached_info(file)
    local now=mp.get_time()
    local cached=X.info_cache[file]
    local ttl=(X.cache_dir and file:sub(1,#X.cache_dir)==X.cache_dir) and 30 or 2
    if cached and now-cached.time<ttl then return cached.info end
    return X.store_info(file,utils.file_info(file),now)
end
function X.store_info(file,info,now)
    if not X.info_cache[file] then
        local old=X.info_keys[X.info_next]
        if old then X.info_cache[old]=nil;X.thumb_state[old]=nil end
        X.info_keys[X.info_next]=file;X.info_next=X.info_next%4096+1
    end
    X.info_cache[file]={time=now,info=info};return info
end
-- A replacement can issue end-file, start-file and file-loaded in the
-- same burst. Keep positions current in memory and commit the final state once.
local playback_save
function X.defer_playback_save()
    if playback_save or X.quitting then return end
    playback_save=mp.add_timeout(.65,function()
        playback_save=nil
        if X.quitting then return end
        if X.progress_dirty then X.save_progress() end
        save_history()
    end)
end
function X.save_progress()
    if not X.progress_dirty then return true end
    if write(path('~~/kairo-progress.json'),X.library.progress) then
        X.progress_dirty=false;X.progress_rev=(X.progress_rev or 0)+1;return true
    end
    toast('Playback progress could not be saved');return false
end


