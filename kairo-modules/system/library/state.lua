X={library=read(path('~~/kairo-library.json')),query='',group=nil,thumbs={},shown={},failed={},thumb_paths={},thumb_state={},busy=false,scan_busy=false,cache=nil,cache_dir=path('~~/kairo-cache/'),last_sound=0}
X.clean_appearance_preferences=clean_appearance_preferences
if type(X.library.roots)~='table' then X.library.roots={} end
if type(X.library.files)~='table' then X.library.files={} end
local map_meta=getmetatable(utils.parse_json('{}'))
if #X.library.files>0 and type(X.library.media)=='table' and next(X.library.media)==nil and getmetatable(X.library.media)==getmetatable(utils.parse_json('[]')) then
    X.library.tag_repair_pending=true
end
for _,key in ipairs({'favorites','progress','media','added','artwork','overrides','favorite_paths','favorite_metadata','server_media'}) do
    local values=X.library[key]
    X.library[key]=setmetatable(type(values)=='table' and values or {},map_meta)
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
local saved_progress=read(path('~~/kairo-progress.json'))
for key,value in pairs(saved_progress) do if type(key)=='string' and type(value)=='table' then
    local old=X.library.progress[key]
    if not old or (tonumber(value.updated) or 0)>(tonumber(old.updated) or 0) then X.library.progress[key]=value end
end end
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


