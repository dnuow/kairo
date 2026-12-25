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
local function load_library()
    local lib=read(library_file)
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
setmetatable(X,{__index=function(self,key)
    if key~='library' then return end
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


