X={query='',group=nil,thumbs={},shown={},failed={},thumb_paths={},thumb_state={},busy=false,scan_busy=false,cache=nil,cache_dir=path('~~/kairo-cache/'),last_sound=0}
X.clean_appearance_preferences=clean_appearance_preferences
-- Leave the catalog out of module initialization. The first reader still
-- gets a complete, migrated snapshot, including the separate progress file.
local library_file,progress_file=path('~~/kairo-library.json'),path('~~/kairo-progress.json')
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
    return lib
end
setmetatable(X,{__index=function(self,key)
    if key~='library' then return end
    local lib=load_library()
    self.library=lib
    setmetatable(self,nil)
    return lib
end})
-- On an empty launch the initial property notification runs while mpv
-- brings up the video output. Avoid synchronous player queries in that
-- interval. File launches must reach their load hooks first.
if mp.get_property_native('idle-active') and mp.get_property_number('playlist-count',0)==0 then
    local function prepare_home(_,active)
        if active and not X.quitting then
            X.ensure_library()
            if X.collect_startup then X.collect_startup() end
        end
        mp.unobserve_property(prepare_home)
    end
    mp.observe_property('idle-active','bool',prepare_home)
end
X.nav={{'All media','all'},{'Series','series'},{'Folders','folders'},{'Favorites','favorites'},{'Continue','progress'},{'Search','search'},{'Manage library','manage'}}
X.browser={view='series',stack={},focus='content',nav=2}
X.progress_dirty=false
X.info_cache={}
X.info_keys={}
X.info_next=1
function X.cached_info(file)
    local now=mp.get_time()
    local cached=X.info_cache[file]
    if cached and now-cached.time<2 then return cached.info end
    return X.store_info(file,utils.file_info(file),now)
end
function X.store_info(file,info,now)
    if not X.info_cache[file] then
        local old=X.info_keys[X.info_next]
        if old then X.info_cache[old]=nil;X.thumb_state[old]=nil end
        X.info_keys[X.info_next]=file;X.info_next=X.info_next%512+1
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
    if write(path('~~/kairo-progress.json'),X.library.progress) then X.progress_dirty=false;return true end
    toast('Playback progress could not be saved');return false
end


