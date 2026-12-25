local ok_ffi,ffi=pcall(require,'ffi')
local use_ffi=ok_ffi and jit and jit.os=='Windows' and not rawget(_G,'__KAIRO_MOCK')
local kernel32
if use_ffi then
    pcall(ffi.cdef,[[
        uint32_t GetLogicalDrives(void);
    ]])
    local ok,lib=pcall(ffi.load,'kernel32')
    if ok then kernel32=lib else use_ffi=false end
end

local function label(j,e) return X.language_text(j,e) end
local function row(title,sub,fn,value,raw)
    return {title=title,sub=sub or '',fn=fn or function() end,value=value or '',raw_title=raw}
end
local function normalized(s) return tostring(s or ''):gsub('\\','/') end
local function is_url(p) return type(p)=='string' and p:match('^https?://[^%s]+$')~=nil end
local function media_path(p)
    if is_url(p) then return p end
    return absolute(p)
end
local function favorite_key(p) return is_url(p) and p or X.key(p) end
local function current_path()
    local p=gp('path')
    if X.watch_is_transient and X.watch_is_transient(p) then return nil end
    return not idle() and p and p~='' and media_path(p) or nil
end
local function open_path(p,append)
    if not p or p=='' then return false end
    if X.jam_music_media and X.jam_music_media() then return X.jam_queue_tracks({p},not append) end
    if is_url(p) and X.online_load then return X.online_load(p,append) end
    if not append then X.return_library=false;update_current();save_history();pending=nil end
    local ok=mp.commandv('loadfile',p,append and 'append' or 'replace')
    if not append then X.start_selection(ok) end
    if not ok then toast(label('再生できません','Could not open media'));return false end
    if append then toast(label('再生一覧に追加しました','Added to queue')) end
    return true
end
function X.is_favorite(p)
    return type(p)=='string' and p~='' and X.library.favorites[favorite_key(media_path(p))]==true or false
end
function X.favorite_saved_metadata(p)
    return (X.library.favorite_metadata or {})[favorite_key(p)] or {}
end
function X.favorite_kind(p,meta)
    if is_url(p) then return 'Online' end
    return (meta.kind=='music' or X.media_kind(p)=='Music') and 'Music' or 'Videos'
end
function X.favorite_current_active() return X.is_favorite(current_path()) end
local function refresh_favorite_views()
    -- Restart the active request so older favorites cannot publish after a toggle.
    if mode=='global-search' then X.global_results=X.global_search_build(X.global_query or '') end
    X.invalidate()
end
function X.favorite(p)
    if not p or p=='' then toast(label('メディアを選択してください','Select a media file first'));return false end
    if X.watch_is_transient and X.watch_is_transient(p) then
        toast(X.ui_text('Favorites are unavailable for shared video'));return false
    end
    p=media_path(p);local k=favorite_key(p)
    X.library.favorite_paths=type(X.library.favorite_paths)=='table' and X.library.favorite_paths or {}
    X.library.favorite_metadata=type(X.library.favorite_metadata)=='table' and X.library.favorite_metadata or {}
    local old,oldp,oldmeta=X.library.favorites[k],X.library.favorite_paths[k],X.library.favorite_metadata[k]
    X.library.favorites[k]=not old or nil;X.library.favorite_paths[k]=not old and p or nil
    if old then X.library.favorite_metadata[k]=nil else
        local remote=X.media_server_metadata and X.media_server_metadata(p)
        local tags=remote or (not is_url(p) and X.tags(p) or {})
        local meta={title=tags.title or p,artist=tags.artist,album=tags.album,
            kind=remote and (remote.kind=='audio' and 'music' or 'video') or
                (not is_url(p) and (X.media_kind(p)=='Music' and 'music' or 'video') or 'online')}
        if not remote and current_path()==p then
            local t=X.music_tags()
            meta.title=X.audio_only and (t.title or gp('media-title',meta.title)) or gp('media-title',meta.title)
            meta.artist=X.audio_only and t.artist or nil;meta.album=X.audio_only and t.album or nil
            meta.kind=X.audio_only and 'music' or 'video'
        end
        X.library.favorite_metadata[k]=meta
    end
    if not X.save_library(true) then X.library.favorites[k]=old;X.library.favorite_paths[k]=oldp;X.library.favorite_metadata[k]=oldmeta;return false end
    X.favorites_rev=(X.favorites_rev or 0)+1
    if not old and X.append_liked_song and not X.append_liked_song(p,X.library.favorite_metadata[k]) then
        refresh_favorite_views()
        toast('Favorite saved, but the playlist could not be updated')
        return true
    end
    if is_url(p) then
        if old then X.online_cleanup() else X.online_display(p,nil,true) end
    end
    refresh_favorite_views();toast(old and label('お気に入りから削除','Removed from favorites') or label('お気に入りに追加','Added to favorites'));return true
end
local fav_paths_cache,fav_paths_sig
function X.favorite_paths(checkpoint)
    local favorites=X.library.favorites
    if not next(favorites) then fav_paths_cache=nil;return {} end
    local fav_count=0
    for _ in pairs(favorites) do fav_count=fav_count+1 end
    local sig=not checkpoint and table.concat({fav_count,tostring(favorites),#history,tostring(history[1]),tostring(X.index_rev or 0),tostring(X.favorites_rev or 0),#(X.library.files or {})},'\0')
    if sig and fav_paths_cache and fav_paths_sig==sig then return fav_paths_cache end
    local paths,seen={},{}
    local visited=0
    local function tick()
        visited=visited+1
        if checkpoint and visited%64==0 then checkpoint() end
    end
    local function add(p,key)
        tick()
        if type(p)~='string' or p=='' then return end
        key=key or favorite_key(p)
        if favorites[key] and not seen[key] then paths[#paths+1]=p;seen[key]=true end
    end
    -- Reuse catalog paths (including original casing) when the current index
    -- is available, including when this is called by Global Search.
    if X.records_by_key and X.records_source==X.library.files and X.records_rev==(X.index_rev or 0) then
        for key in pairs(favorites) do
            local rec=X.records_by_key[key]
            add(rec and rec.path,key)
        end
    else
        for _,p in ipairs(X.library.files) do add(p) end
    end
    for _,p in ipairs(history) do add(p.path) end
    for _,p in pairs(X.library.favorite_paths or {}) do add(p) end
    for key in pairs(favorites) do if type(key)=='string' then add(key,key) end end
    local sorted=X.sort_catalog_rows(paths,function(a,b) return a:lower()<b:lower() end,checkpoint)
    if sig then fav_paths_cache,fav_paths_sig=sorted,sig end
    return sorted
end
function X.favorites_open() set_mode('favorites') end
function X.favorite_current()
    local p=current_path()
    if not p then
        toast(X.ui_text(X.watch_is_transient and X.watch_is_transient(gp('path'))
            and 'Favorites are unavailable for shared video' or 'No media loaded'))
        return
    end
    X.favorite(p)
end
local function present_location(p,title)
    return (X.soulseek_cache_label and X.soulseek_cache_label(p,title)) or p
end
function X.favorite_actions()
    local p=X.favorite_selected;if not p then return {} end
    local location=present_location(p)
    return {row('Play',location,function() open_path(p,false) end),row('Add to queue',location,function() open_path(p,true) end),row('Add to playlist',location,function() X.pick_playlist({p}) end),row('Remove favorite',label('ファイルは削除されません','Media files are not deleted'),function() set_mode('favorite-remove') end)}
end
function X.context_favorite(item)
    local p=item and item.path
    if not p or not X.is_favorite(p) then return {} end
    local function current() return mode=='favorites' and X.is_favorite(p)==true end
    local function playback() return current() and not X.context_room_busy() end
    local out={
        {title='Play',enabled=playback,fn=function() if playback() then open_path(p,false) end end},
        {title='Add to queue',enabled=playback,fn=function() if playback() then open_path(p,true) end end},
        {title='Add to playlist',enabled=current,fn=function() if current() then X.pick_playlist({p}) end end},
        {title='Remove favorite',enabled=current,fn=function() if current() then
            X.favorite_selected=p;set_mode('favorite-remove')
        end end},
    }
    if X.web_drag_actions then
        for _,action in ipairs(X.web_drag_actions(p,current)) do out[#out+1]=action end
    end
    return out
end
function X.favorite_remove_rows()
    return {row('Cancel','',back),row('Confirm removal',present_location(X.favorite_selected) or '',function() local p=X.favorite_selected;if p and X.library.favorites[favorite_key(p)] and X.favorite(p) then back();if mode=='favorite-actions' then back() end end end)}
end

local ext,audio_ext=X.media_extensions,X.audio_extensions
local playlist_ext={m3u=true,m3u8=true,pls=true}

local function join(d,n) return normalized(d):gsub('/+$','')..'/'..n end
local function parent(d)
    d=normalized(d):gsub('/+$','');if d:match('^%a:$') or d=='' or d:match('^//[^/]+/[^/]+$') then return nil end
    local p=d:match('^(.*)/[^/]+$');if p=='' then return '/' end;if p and p:match('^%a:$') then return p..'/' end;return p
end

function X.system_drives()
    if X.cached_drives and mp.get_time()-(X.cached_drives_at or 0)<15 then return X.cached_drives end
    local drives={}
    if package.config:sub(1,1)~='\\' then
        drives[#drives+1]='/'
        local u=os.getenv('USER') or ''
        for _,base in ipairs({'/mnt','/media',u~='' and ('/media/'..u) or nil,u~='' and ('/run/media/'..u) or nil}) do
            if base then
                for _,n in ipairs(utils.readdir(base,'dirs') or {}) do
                    if n~='.' and n~='..' then drives[#drives+1]=base..'/'..n end
                end
            end
        end
        X.cached_drives=drives;X.cached_drives_at=mp.get_time()
        return drives
    end
    if use_ffi and kernel32 then
        local ok,mask=pcall(function() return tonumber(kernel32.GetLogicalDrives()) end)
        if ok and mask and mask>0 then
            for i=0,25 do
                if math.floor(mask/(2^i))%2==1 then
                    drives[#drives+1]=string.char(65+i)..':/'
                end
            end
            X.cached_drives=drives;X.cached_drives_at=mp.get_time()
            return drives
        end
    end
    for i=67,90 do
        local d=string.char(i)..':/'
        local info=utils.file_info(d)
        if info and info.is_dir then drives[#drives+1]=d end
    end
    X.cached_drives=drives;X.cached_drives_at=mp.get_time()
    return drives
end

X.file_browser={dir=nil,entries={},roots={},token=0,sort_by='name',descending=false}
function X.file_browser_scan(dir)
    if X.inline_setting and X.inline_setting.row==X.inline_search_row and X.settings_search_finish then
        X.settings_search_finish()
    end
    X.inline_search_open=nil
    local b=X.file_browser;b.dir=dir;b.entries={};b.error=nil;b.loading=false;b.token=b.token+1;b.rows_key=nil
    X.query='';sel=1;offset=0
    if dir then
        local ds=utils.readdir(dir,'dirs');local fs=utils.readdir(dir,'files')
        if not ds and not fs then b.error=label('フォルダを開けません','Folder unavailable or access denied') end
        for _,n in ipairs(ds or {}) do
            if n~='.' and n~='..' then b.entries[#b.entries+1]={name=n,path=join(dir,n),folder=true,ext=''} end
        end
        for _,n in ipairs(fs or {}) do
            local e=n:lower():match('%.([^%.]+)$') or ''
            if ext[e] or playlist_ext[e] then b.entries[#b.entries+1]={name=n,path=join(dir,n),folder=false,ext=e,audio=audio_ext[e]==true,playlist=playlist_ext[e]==true} end
        end
    else
        b.roots={};local found={}
        local function add(p) if type(p)=='string' and p~='' and not found[X.key(p)] then found[X.key(p)]=true;b.roots[#b.roots+1]=p end end
        for _,d in ipairs(X.system_drives()) do add(d) end
        local user_home=os.getenv('USERPROFILE') or os.getenv('HOME');add(user_home)
        if user_home then
            for _,name in ipairs({'Videos','Music','Downloads','Documents'}) do
                local f=join(user_home,name);local info=utils.file_info(f)
                if info and info.is_dir then add(f) end
            end
        end
        for _,p in ipairs(prefs.pinned_folders or {}) do add(p) end
        for _,p in ipairs(X.library.roots or {}) do add(p) end
    end
    X.invalidate()
end
function X.file_browser_back()
    if not X.file_browser.dir then return false end
    X.file_browser_scan(parent(X.file_browser.dir));return true
end
function X.file_browser_open()
    set_mode('file-browser');X.file_browser_scan(X.file_browser.dir)
end
function X.file_browser_go()
    local current=X.file_browser.dir or gp('working-directory','')
    local managed=X.soulseek_cache_label and X.soulseek_cache_label(current)
    local prompt=managed and label('フォルダのパスを入力','Enter folder path') or label('フォルダのパス','Folder path')
    X.text_input(prompt,managed and '' or current,function(v)
        v=v:match('^%s*(.-)%s*$')
        v=v:match('^"(.*)"$') or v
        if v=='' then return end
        if v:find('[\r\n%z]') or is_url(v) then toast(label('無効なパス','Invalid folder path'));return end
        X.file_browser_scan(absolute(v))
    end)
end
function X.file_browser_rows()
    local b=X.file_browser
    local sort_by=b.sort_by or 'name'
    local cachekey=table.concat({tostring(b.token),X.query,prefs.language,sort_by,tostring(b.descending)},':')
    if b.rows_key==cachekey and b.rows then return b.rows end
    local a={}
    if b.dir then
        local par=parent(b.dir)
        local parent_location=present_location(par)
        if parent_location==par and X.soulseek_cache_label and X.soulseek_cache_label(b.dir) then
            parent_location=nil
            if par then parent_location=label('上の階層','Parent folder') end
        end
        local up_row=row('..  ('..label('上の階層','Parent folder')..')',parent_location or label('ドライブ一覧','Drives'),function() X.file_browser_scan(par) end,'..',true)
        up_row.browser_kind='up';up_row.type_label=label('親フォルダ','Parent')
        a[#a+1]=up_row
        if b.error then a[#a+1]=row('Folder unavailable',b.error) end
        local filtered={}
        for _,e in ipairs(b.entries) do
            if X.match(e.name) then
                if sort_by=='size' and not e.folder and e.size==nil then
                    local info=utils.file_info(e.path);e.size=info and info.size or 0
                end
                filtered[#filtered+1]=e
            end
        end
        table.sort(filtered,function(x,y)
            if x.folder~=y.folder then return x.folder==true end
            if sort_by=='size' and not x.folder then
                local sx,sy=x.size or 0,y.size or 0
                if sx~=sy then return b.descending and sx>sy or (not b.descending and sx<sy) end
            elseif sort_by=='type' and not x.folder then
                if x.ext~=y.ext then return b.descending and x.ext>y.ext or (not b.descending and x.ext<y.ext) end
            end
            local nx,ny=x.name:lower(),y.name:lower()
            return b.descending and nx>ny or (not b.descending and nx<ny)
        end)
        for _,v in ipairs(filtered) do
            local e=v
            local kind=e.folder and 'folder' or (e.audio and 'audio' or 'file')
            local tlabel=e.folder and label('フォルダ','Folder') or (e.playlist and 'Playlist' or e.ext:upper())
            local _,name
            if X.soulseek_cache_label then _,name=X.soulseek_cache_label(e.path) end
            local r=row(name or e.name,tlabel,function()
                if e.folder then X.file_browser_scan(e.path) else X.browser_file=e.path;set_mode('browser-file-actions') end
            end,e.folder and '>' or '',true)
            r.browser_kind=kind;r.browser_path=e.path;r.type_label=tlabel;r.size_bytes=e.size
            a[#a+1]=r
        end
    else
        for _,v in ipairs(b.roots) do
            local p=v
            if X.match(p) then
                local is_drv=p:gsub('\\','/'):match('^%a:/?$')~=nil
                local name=X.basename(p)
                local location=present_location(p,name)
                if location~=p then
                    local _,safe=X.soulseek_cache_label(p)
                    name=safe or name
                    if name==location then location=nil end
                end
                local display=location and (name..'  —  '..location) or name
                local r=row(is_drv and p:gsub('[\\/]+$','') or display,is_drv and label('ローカルドライブ','Drive') or label('フォルダ','Folder'),function() X.file_browser_scan(p) end,'>',true)
                r.browser_kind=is_drv and 'drive' or 'folder';r.browser_path=p;r.type_label=is_drv and label('ドライブ','Drive') or label('フォルダ','Folder')
                a[#a+1]=r
            end
        end
    end
    b.rows_key=cachekey;b.rows=a;return a
end
function X.browser_file_actions()
    local p=X.browser_file;if not p then return {} end
    local location=present_location(p)
    local rows={
        row('Play',location,function() open_path(p,false) end),
        row('Add to queue',location,function() open_path(p,true) end),
        row('Add to playlist',location,function() X.pick_playlist({p}) end),
        row('Toggle favorite',label('ライブラリへの登録は不要','No library indexing required'),function() X.favorite(p) end,X.library.favorites[favorite_key(p)] and 'ON' or 'OFF')
    }
    if X.tag_editor_action then
        local entry=X.tag_editor_action(p,function() return X.browser_file==p end)
        if entry then rows[#rows+1]=entry end
    end
    if location~=p and X.clipboard_write then
        rows[#rows+1]=row('Copy file path','',function() X.clipboard_write(p) end)
    end
    return rows
end

local online_file=path('~~/kairo-online.json')
X.online=read(online_file);if type(X.online.history)~='table' then X.online.history={} end
local formats={{'Automatic',nil},{'Best quality','bestvideo+bestaudio/best/bestaudio'},
    {'Up to 1080p','bestvideo[height<=?1080]+bestaudio/best[height<=?1080]/bestaudio/best'},
    {'Up to 720p','bestvideo[height<=?720]+bestaudio/best[height<=?720]/bestaudio/best'},
    {'Audio only','bestaudio/best'}}
local function format_choice() for _,v in ipairs(formats) do if v[1]==X.online.format then return v end end;return formats[1] end
X.online.metadata=type(X.online.metadata)=='table' and X.online.metadata or {}
local function online_save() if not write(online_file,{history=X.online.history,format=X.online.format,metadata=X.online.metadata}) then toast(label('履歴を保存できません','Online preferences could not be saved'));return false end;return true end
function X.online_format_label() return format_choice()[1] end
function X.online_quality_width()
    local width=138
    for _,format in ipairs(formats) do
        width=math.max(width,math.ceil(X.text_width(X.ui_text(format[1]),13,EN,false))+43)
    end
    return width
end
function X.online_quality_menu(x,y,w,h)
    local items,sel_index={},1
    local current=format_choice()[1]
    for i,format in ipairs(formats) do
        local name=format[1]
        if name==current then sel_index=i end
        items[i]={label=X.ui_text(name),selected=name==current,fn=function()
            X.dropdown=nil
            X.online.format=name
            online_save()
            dirty=true
        end}
    end
    X.dropdown={quality=true,row=formats,x=x,y=y,w=w,h=h,items=items,sel=sel_index,offset=0,vis=#items}
    dirty=true
end
local function online_record(url)
    if type(url)~='string' or not url:match('^https?://') then return end
    if url:match('^https?://[^/]*@') then return end
    local hist={}
    local removed=false
    hist[1]={url=url,time=os.time()}
    for _,v in ipairs(X.online.history or {}) do
        local u=type(v)=='table' and v.url or v
        if type(u)=='string' and u~=url then
            if #hist>=25 then removed=true;break end
            hist[#hist+1]=type(v)=='table' and v or {url=u}
        end
    end
    X.online.history=hist;online_save()
    if removed then X.online_cleanup() end
end
local function yt_candidates()
    local args={};local opts=mp.get_property_native('script-opts')
    local configured=type(opts)=='table' and opts['ytdl_hook-ytdl_path'] or nil
    if type(configured)=='string' then for p in configured:gmatch('[^;]+') do if p~='' then args[#args+1]=p end end end
    local is_win=package.config:sub(1,1)=='\\'
    local yt_name=is_win and 'yt-dlp.exe' or 'yt-dlp'
    local runtime=read(path('~~/kairo-runtime.json'))
    local mpv_dir=type(runtime)=='table' and type(runtime.mpv)=='string' and X.dirname(runtime.mpv) or nil
    if mpv_dir and mpv_dir~='' then local bundled=utils.join_path(mpv_dir,yt_name);if utils.file_info(bundled) then args[#args+1]=bundled end end
    local local_yt=path('~~/'..yt_name);if utils.file_info(local_yt) then args[#args+1]=local_yt end
    for _,p in ipairs(is_win and {'yt-dlp.exe','yt-dlp_x86.exe'} or {'yt-dlp'}) do args[#args+1]=p end
    return args
end
local online_requests,online_pending={},{}
local online_busy=false

local function stream_url(url)
    return type(url)=='string' and url:match('^https?://[^%s]+$') and not url:match('^https?://[^/]*@')
end

local function stream_title(title,url)
    if type(title)=='string' and title:match('%S') and title~=url and title~=url:match('/([^/]+)$')
        and not is_url(title) then return title end
end

function X.online_media_url(p)
    if X.media_server_is_uri and X.media_server_is_uri(p) then return p end
    local url=type(p)=='string' and p:gsub('^ytdl://','')
    if stream_url(url) then return url end
end

function X.saved_stream_titles()
    local titles={}
    for _,item in ipairs(history) do
        local url=item.path
        if is_url(url) and not titles[url] then titles[url]=stream_title(item.title,url) end
    end
    for _,item in ipairs(X.online.history) do
        if type(item)=='table' and is_url(item.url) and not titles[item.url] then
            titles[item.url]=stream_title(item.title,item.url)
        end
    end
    return titles
end

function X.saved_stream_title(url,stored,stream_titles)
    local remote=X.media_server_metadata and X.media_server_metadata(url)
    if remote then return stored or remote.title end
    local fallback=stream_title(stored,url) or stream_titles[url] or url:match('^https?://([^/?#]+)')
    return X.online_display(url,fallback,false)
end

function X.favorite_display_title(p,meta,stream_titles)
    if not is_url(p) then
        local title=meta.title
        if type(title)=='string' and title:match('%S') and title~=p then return title end
        return (X.tags(p) or {}).title or X.title(p)
    end
    return X.saved_stream_title(p,meta.title,stream_titles)
end

local function online_meta(url)
    local entry=X.online.metadata[url]
    return type(entry)=='table' and entry or {}
end

local function bandcamp_track(url)
    local host,page=url:match('^https://([%w.-]+)/([^/?#]+)/')
    return host and host:lower():match('^[%w-]+%.bandcamp%.com$') and (page=='track' or page=='album')
end

local function bandcamp_cover(url,image)
    if bandcamp_track(url) and type(image)=='string' then
        return image:match('^https://f4%.bcbits%.com/img/a%d+_%d+%.jpg$')
    end
end

local function cache_online_meta(url,entry)
    entry.access=os.time()
    X.online.metadata[url]=entry
    local keys={}
    for key,data in pairs(X.online.metadata) do
        if type(data)=='table' then keys[#keys+1]=key else X.online.metadata[key]=nil end
    end
    if #keys>128 then
        table.sort(keys,function(a,b)
            if a==url then return false elseif b==url then return true end
            return (tonumber(X.online.metadata[a].access) or 0)<(tonumber(X.online.metadata[b].access) or 0)
        end)
        for i=1,#keys-128 do X.online.metadata[keys[i]]=nil end
    end
    X.online_meta_rev=(X.online_meta_rev or 0)+1
    online_save()
    dirty=true
    X.wake('background')
end

-- Playlist children can be playing without ever entering Recent streams.
-- Never promote transient room links or media-server URLs into this cache.
local function active_stream()
    local url=X.online_media_url(gp('path',''))
    if url and stream_url(url) and not (X.watch_native_guest and X.watch_native_guest())
        and not (X.media_server_is_uri and X.media_server_is_uri(url)) then return url end
end

local function stream_art_keys()
    local urls,hashes={},{}
    local function keep(url)
        if stream_url(url) then urls[url]=true;hashes[X.hash(url)]=true end
    end
    keep(active_stream())
    for _,item in ipairs(history) do keep(item.path) end
    for _,item in ipairs(X.online.history) do keep(type(item)=='table' and item.url or item) end
    for url,favorite in pairs((X.library or {}).favorites or {}) do if favorite then keep(url) end end
    for p,marks in pairs(X.bookmarks or {}) do
        if type(marks)=='table' and #marks>0 then keep(X.online_media_url(p)) end
    end
    return urls,hashes
end

function X.online_art_keys()
    local urls,hashes=stream_art_keys()
    local changed=false
    for url in pairs(X.online.metadata) do
        if not urls[url] then X.online.metadata[url]=nil;changed=true end
    end
    if changed then online_save() end
    return hashes
end

function X.online_cleanup()
    X.cache_prune(true)
end

local function stream_art_path(key)
    return utils.join_path(X.cache_dir,'stream-art-'..key..'.jpg')
end

local function run_online_request()
    if online_busy or #online_requests==0 or X.quitting then return end
    local request=table.remove(online_requests,1)
    local url=request.url
    local function retained()
        if active_stream()==url then return true end
        if ((X.library or {}).favorites or {})[url] then return true end
        local bookmarks=X.bookmarks or {}
        for _,p in ipairs({url,'ytdl://'..url}) do
            if type(bookmarks[p])=='table' and #bookmarks[p]>0 then return true end
        end
        for _,item in ipairs(history) do if item.path==url then return true end end
        for _,item in ipairs(X.online.history) do if (type(item)=='table' and item.url or item)==url then return true end end
        return false
    end
    if not retained() then online_pending[url]=nil;run_online_request();return end
    online_busy=true
    local function finish(entry)
        online_busy=false
        online_pending[url]=nil
        if X.quitting then return end
        if retained() then cache_online_meta(url,entry) end
        run_online_request()
    end
    local bin=X.online.bin or yt_candidates()[1]
    local args={bin,'--ignore-config','--no-playlist','--skip-download','--socket-timeout','8',
        '--retries','0','--extractor-retries','0','--print','%(.{title,thumbnail,vcodec,availability,webpage_url})j','--',url}
    mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true},function(ok,res)
        local entry=online_meta(url)
        local data=ok and res and res.status==0 and utils.parse_json(res.stdout or '')
        entry.checked=os.time()
        if bandcamp_track(url) then entry.cover_checked=entry.checked end
        if request.art then entry.art_checked=entry.checked;entry.cached_art=nil end
        entry.public_drag=nil
        if type(data)~='table' then finish(entry);return end
        -- Take visibility only from this unauthenticated metadata call; never use playback URLs or auth options.
        if type(data.availability)=='string' and data.availability~='' then
            entry.public_drag_denied=data.availability~='public' and true or nil
        end
        if data.availability=='public' and X.web_drag_link then
            local link=X.web_drag_link(url)
            if link and X.web_drag_link(data.webpage_url)==link then entry.public_drag=link end
        end
        entry.title=stream_title(data.title,url) or stream_title(entry.title,url)
        if type(data.vcodec)=='string' then entry.audio=data.vcodec=='none' end
        local image=data.thumbnail
        entry.cover_url=bandcamp_cover(url,image)
        if not request.art or not stream_url(image) or X.quitting then finish(entry);return end
        if not retained() then finish(entry);return end
        local dest=stream_art_path(X.hash(url))
        local temp=dest..'.'..utils.getpid()..'.part'
        local curl=package.config:sub(1,1)=='\\' and 'curl.exe' or 'curl'
        mp.command_native_async({name='subprocess',playback_only=false,args={curl,'--disable','--create-dirs','-fsSL','--max-time','12',
            '--max-filesize','4194304','--proto','=http,https','--proto-redir','=http,https','-o',temp,'--',image}},function(success,result)
            local info=success and result and result.status==0 and utils.file_info(temp)
            if info and (info.size or 0)>0 and info.size<=4194304 and not X.quitting and retained() then
                os.remove(dest)
                entry.cached_art=os.rename(temp,dest) and true or nil
                X.info_cache[dest]=nil
                if entry.cached_art then X.cache_touch(dest,nil,nil,info.size) end
            end
            os.remove(temp)
            finish(entry)
        end)
    end)
end

local function request_online_meta(url,art,presence)
    local pending=online_pending[url]
    if pending then
        if art then pending.art=true end
        if presence then pending.presence=true end
        return
    end
    local playing=active_stream()==url
    if #online_requests>=24 and not playing then return end
    local request={url=url,art=art,presence=presence}
    online_pending[url]=request
    if playing then table.insert(online_requests,1,request) else online_requests[#online_requests+1]=request end
    run_online_request()
end

function X.online_presence_artwork(p)
    local url=X.online_media_url(p)
    if not url or not bandcamp_track(url) then return end
    local entry=online_meta(url)
    local cover=bandcamp_cover(url,entry.cover_url)
    if cover then return cover end
    if os.time()-(tonumber(entry.cover_checked) or 0)>=600 then request_online_meta(url,false,true) end
end

function X.online_display(url,fallback,request)
    local remote=X.media_server_metadata and X.media_server_metadata(url)
    if remote then return fallback or remote.title end
    if not stream_url(url) then return fallback end
    local entry=online_meta(url)
    local known_title=stream_title(entry.title,url)
    local title=known_title or fallback
    if not request then return title end
    local art
    local wants_art=prefs.thumbnails=='yes'
    if wants_art then
        local key=X.hash(url)
        local file=stream_art_path(key)
        local info=X.cached_info(file)
        if info and (info.size or 0)>0 then
            art={path=file,stream_art_key=key,preview_time=0,preview_shape=entry.audio and 'music-cover' or nil,silent_preview=true}
            X.cache_touch(file,nil,nil,info.size)
        end
    end
    if request=='cached' then return title,art end
    local now=os.time()
    local fetch_art=wants_art and not art and (entry.cached_art or now-(tonumber(entry.art_checked) or 0)>(url==active_stream() and 300 or 86400))
    local fetch_info=(not known_title or type(entry.audio)~='boolean') and now-(tonumber(entry.checked) or 0)>86400
    if fetch_art or fetch_info then request_online_meta(url,fetch_art) end
    return title,art
end

local recent_cache
function X.recent_entries(filter,query,first,last,source,preview)
    source=source or history
    filter=filter or 'All'
    query=tostring(query or ''):lower():match('^%s*(.-)%s*$')
    -- Home already knows the unfiltered count. Avoid looking up stream
    -- metadata and progress for cards outside its preview.
    local window=first and filter=='All' and query==''
    preview=preview and window
    if not window then
        local c=recent_cache
        local head=source[1]
        if c and c.source==source and c.n==#source and c.head==head
            and c.head_pos==(head and head.pos) and c.head_dur==(head and head.duration)
            and c.head_title==(head and head.title)
            and c.filter==filter and c.query==query and c.rev==(X.index_rev or 0)
            and c.meta_rev==(X.online_meta_rev or 0) and c.library==X.library then
            return c.rows,c.counts
        end
    end
    local rows,counts={},{All=0,Music=0,Videos=0,Online=0}
    local resolve=filter=='Music' or filter=='Videos'
    local now=os.time()
    for index=window and first or 1,window and math.min(last,#source) or #source do
        local item=source[index]
        local p=item.path or ''
        local server=X.media_server_is_uri and X.media_server_is_uri(p)
        local web=server or item.web or p:match('^https?://')~=nil
        local kind
        if web then
            counts.Online=counts.Online+1
            local audio=item.audio
            if not preview and server and type(audio)~='boolean' then audio=X.media_server_metadata(p).kind=='audio' end
            if not preview and not server and type(audio)~='boolean' and stream_url(p) then
                local meta=online_meta(p)
                audio=meta.audio
                if resolve and type(audio)~='boolean' and now-(tonumber(meta.checked) or 0)>86400 then
                    request_online_meta(p,false)
                end
            end
            if type(audio)=='boolean' then kind=audio and 'Music' or 'Videos' end
        elseif preview then
            kind=X.audio_extensions[p:lower():match('%.(%w+)$')] and 'Music' or 'Videos'
        else
            kind=X.media_kind(p)=='Music' and 'Music' or 'Videos'
        end
        counts.All=counts.All+1
        if kind then counts[kind]=counts[kind]+1 end
        if filter=='All' or filter==kind or filter=='Online' and web then
            local title=item.title or (web and p:match('^https?://([^/]+)')) or p
            if web and not server and not preview then title=X.online_display(p,title,false) end
            if query=='' or (tostring(title)..' '..p):lower():find(query,1,true) then
                local progress=clamp((tonumber(item.pos) or 0)/math.max(1,tonumber(item.duration) or 0),0,1)
                rows[#rows+1]={item=item,is_web=web,is_server=server,kind=kind,title=title,progress=progress}
            end
        end
    end
    if not window then
        local head=source[1]
        recent_cache={source=source,n=#source,head=head,head_pos=head and head.pos,
            head_dur=head and head.duration,head_title=head and head.title,
            filter=filter,query=query,rev=X.index_rev or 0,meta_rev=X.online_meta_rev or 0,library=X.library,
            rows=rows,counts=counts}
    end
    return rows,counts
end

function X.online_check()
    if X.online.checking then return end;X.online.checking=true;X.online.status=label('確認中','Checking yt-dlp…');dirty=true
    local args=yt_candidates()
    local function probe(i)
        if not args[i] then X.online.checking=false;X.online.bin=nil;X.online.status=label('yt-dlp が見つかりません','yt-dlp not found');if mode~='library' then X.invalidate() end;return end
        mp.command_native_async({name='subprocess',args={args[i],'--version'},capture_stdout=true,capture_stderr=true,playback_only=false},function(ok,res)
            if ok and res and res.status==0 and type(res.stdout)=='string' and res.stdout:match('%d%d%d%d[%.%-]%d%d') then
                X.online.checking=false;X.online.bin=args[i];X.online.status='yt-dlp '..res.stdout:match('^%s*(.-)%s*$');if mode~='library' then X.invalidate() end
            else probe(i+1) end
        end)
    end
    probe(1)
end
function X.online_update()
    if X.online.updating then return end
    local bin=X.online.bin or yt_candidates()[1]
    if not bin then toast(label('yt-dlp が見つかりません','yt-dlp not found'));return end
    X.online.updating=true;X.online.status=label('yt-dlp を更新中…','Updating yt-dlp…');dirty=true
    toast(label('yt-dlp を更新しています…','Updating yt-dlp…'))
    mp.command_native_async({name='subprocess',args={bin,'-U'},capture_stdout=true,capture_stderr=true,playback_only=false},function(ok,res)
        X.online.updating=false
        local out=(type(res)=='table' and ((res.stdout or '')..' '..(res.stderr or '')) or '')
        if ok and res and res.status==0 then
            if out:lower():find('up to date',1,true) then
                toast(label('yt-dlp は最新です','yt-dlp is already up to date'))
            else
                toast(label('yt-dlp を更新しました','yt-dlp updated'))
            end
            X.online_check()
        else
            toast(label('yt-dlp の更新に失敗しました','yt-dlp update failed'))
            X.online_check()
        end
    end)
end
local function ensure_flat_playlist()
    local cur=mp.get_property_native('ytdl-raw-options') or {}
    if cur['flat-playlist']==nil then
        mp.commandv('change-list','ytdl-raw-options','append','flat-playlist=')
    end
    if cur['ignore-errors']==nil then
        mp.commandv('change-list','ytdl-raw-options','append','ignore-errors=')
    end
    local stream_options=mp.get_property_native('stream-lavf-o') or {}
    for _,option in ipairs({{'reconnect','1'},{'reconnect_streamed','1'},{'reconnect_delay_max','5'}}) do
        if stream_options[option[1]]==nil then
            mp.commandv('change-list','stream-lavf-o','append',option[1]..'='..option[2])
        end
    end
    -- The shipped configurations supply buffer budgets. Keep the user's
    -- specific memory limits when configuring the stream helper.
    local is_win=package.config:sub(1,1)=='\\'
    local rt=read(path('~~/kairo-runtime.json'))
    if type(rt)=='table' and type(rt.mpv)=='string' and rt.mpv~='' then
        local dir=rt.mpv:gsub('[\\/][^\\/]+$','')
        local yt=utils.join_path(dir,is_win and 'yt-dlp.exe' or 'yt-dlp');if is_win then yt=yt:gsub('/','\\') end
        if utils.file_info(yt) then
            local opts=mp.get_property_native('script-opts') or {}
            if not opts['ytdl_hook-ytdl_path'] then
                mp.commandv('change-list','script-opts','append','ytdl_hook-ytdl_path='..yt)
            end
        end
    end
end
ensure_flat_playlist()
function X.online_open() set_mode('online-media');if not X.online.status then X.online_check() end end
local function twitch_url(p)
    local host=p:match('^https?://([^/:?#]+)')
    host=host and host:lower()
    return host and (host=='twitch.tv' or host:sub(-10)=='.twitch.tv')
end

local function twitch_format(choice)
    if choice[1]=='Audio only' then return choice[2] end
    local height=choice[1]:match('^Up to (%d+)p$')
    local cap=height and ('[height<=?'..height..']') or ''
    -- Twitch usually publishes muxed HLS renditions alongside audio_only.
    -- Prefer the requested video rendition, even if an audio-only one exists.
    return 'best'..cap..'/bestvideo'..cap..'+bestaudio/bestvideo'..cap
end

local function load_online(p,append,format,audio_only)
    local flag=append and 'append' or 'replace'
    if not format then return mp.commandv('loadfile',p,flag) end
    local version=gp('mpv-version','')
    local major,minor=version:match('(%d+)%.(%d+)')
    local options='ytdl-format='..format..(audio_only and ',vid=no' or '')
    if major=='0' and tonumber(minor)<38 then
        return mp.commandv('loadfile',p,flag,options)
    end
    return mp.commandv('loadfile',p,flag,'-1',options)
end

function X.online_load(p,append)
    if not is_url(p) or #p>4096 or p:find('[%c]') then toast(label('HTTP または HTTPS の URL を入力','Enter a valid HTTP or HTTPS URL'));return false end
    if append and X.jam_music_media and X.jam_music_media() then
        toast(label('ジャムにはローカルの音声ファイルを追加できます','Guests can add local audio files to the Jam'))
        return false
    end
    ensure_flat_playlist()
    local choice=format_choice()
    local format=twitch_url(p) and twitch_format(choice) or choice[2]
    if not append then X.return_library=false;update_current();save_history();pending=nil;X.online_pending=p end
    local ok=load_online(p,append,format,choice[1]=='Audio only')
    if not append then X.start_selection(ok) end
    if not ok then X.online_pending=nil;toast(label('URL を開けません','Could not open URL'));return false end
    online_record(p)
    X.online_display(p,nil,true)
    if append then toast(label('再生一覧に追加しました','Added to queue')) end;return true
end
function X.online_prompt(append)
    X.url_entry={append=append,text='',row={}}
    set_mode('online-input')
    X.url_focus()
end
function X.url_focus()
    local e=X.url_entry;if not e then return end
    X.inline_begin(e.row,e.text,function(v) X.url_submit(v) end,4096)
    if X.inline_setting then X.settings_search_anchor=nil end
end
function X.url_submit(v)
    local e=X.url_entry;if not e then return end
    e.text=tostring(v or (X.inline_setting and X.inline_setting.text) or e.text):match('^%s*(.-)%s*$')
    X.settings_search_finish()
    if not is_url(e.text) or #e.text>4096 or e.text:find('[%c]') then toast(label('HTTP または HTTPS の URL を入力','Enter a valid HTTP or HTTPS URL'));X.url_focus();return end
    if X.online_load(e.text,e.append) then X.url_entry=nil;back() else X.url_focus() end
end
function X.url_cancel()
    X.settings_search_finish();X.url_entry=nil;back()
end
function X.draw_url_entry()
    local e=X.url_entry;if not e then return end
    local w,h=X.layout.dialog(780,252);local x,y=frame(w,h,e.append and 'URL を再生一覧に追加' or 'URL を開く',e.append and 'QUEUE URL' or 'OPEN URL')
    local bx,by,bw,bh=x+20,y+83,w-40,36
    txt(bx,y+58,label('動画サイトまたはメディアの URL','Video site or direct media URL'),14,C.mute,7,EN)
    if not X.inline_field(e.row,bx,by,bw,bh) then rect(bx,by,bw,bh,C.deep);txt(bx+6,by+bh/2,e.text~='' and e.text or label('URL を貼り付け','Paste a URL'),X.text_field_size(bh),C.pearl,4,EN,{bx+4,by,bx+bw-4,by+bh},false,true) end
    hit('url-entry',bx,by,bw,bh,function(px) if X.inline_setting then X.text_field_click(X.inline_setting.geometry,px) else X.url_focus() end end)
    txt(bx,by+bh+10,label('Ctrl+V: 貼付け  /  Enter: 決定  /  Esc: 戻る','Ctrl+V: paste  /  Enter: confirm  /  Esc: back'),12,C.mute,7,EN,{bx,by+bh,bx+bw,y+h-48},false,true)
    soft(x+8,y+h-43,w-16,{{'取消','Cancel',X.url_cancel},{'消去','Clear',function() if not X.inline_setting then X.url_focus() end;if X.settings_clear_text then X.settings_clear_text() end end},{e.append and '追加' or '再生',e.append and 'Add to queue' or 'Play',function() X.url_submit() end}})
end
function X.online_loaded()
    X.online.last_error=nil
    X.online_pending=nil
    local url=(gp('path','') or ''):gsub('^ytdl://','')
    if not stream_url(url) then return end
    local urls=stream_art_keys();if not urls[url] then return end
    local title=gp('media-title','')
    local entry=online_meta(url)
    title=stream_title(title,url) or stream_title(entry.title,url)
    if title~=entry.title or X.audio_only~=entry.audio then
        entry.title=title
        entry.audio=X.audio_only
        cache_online_meta(url,entry)
    end
    X.online_display(url,nil,true)
end
function X.online_failed(e,reason)
    if reason then X.online_pending=nil;X.online.last_error=reason;X.invalidate();return end
    if not X.online_pending then return end;X.online_pending=nil
    X.online.last_error=tostring(e.error or 'Could not open URL');X.online.last_error=X.online.last_error:gsub('[\r\n]',' '):sub(1,240);X.invalidate()
end
function X.online_formats()
    local a={};for _,f in ipairs(formats) do local n=f[1];a[#a+1]=row(n,label('次回の URL 再生に適用','Used for subsequent URL playback'),function() X.online.format=n;online_save();back() end,format_choice()[1]==n and 'SELECTED' or '') end;return a
end
-- Commit the replacement before releasing artwork references. Legacy strings
-- and richer records can refer to the same URL; the deck shows them once.
local function replace_recent_streams(kept)
    local old=X.online.history
    X.online.history=kept
    if not online_save() then X.online.history=old;return false end
    X.online_cleanup()
    X.invalidate()
    return true
end

function X.online_remove(url)
    if not url then return false end
    local kept={}
    for _,entry in ipairs(X.online.history) do
        if (type(entry)=='table' and entry.url or entry)~=url then kept[#kept+1]=entry end
    end
    if #kept==#X.online.history or not replace_recent_streams(kept) then return false end
    local total=#X.online_rows()
    sel=clamp(sel,1,math.max(1,total))
    offset=clamp(offset,0,math.max(0,total-X.list_capacity()))
    return true
end

function X.online_clear_rows()
    return {row('Cancel','',back),row('Clear URL history',label('メディアファイルは変更しません','Media files are not changed'),function()
        if replace_recent_streams({}) then back() end
    end)}
end

local function search_results(q,checkpoint)
    if prefs.language=='Português' then X.load_portuguese_help() end
    q=X.search_text_key(q):match('^%s*(.-)%s*$')
    local results,seen,terms={},{},{}
    for term in q:gmatch('%S+') do terms[#terms+1]=term end
    if #terms==0 then return results end
    local limit,visited,sequence=1000,0,0
    local function tick()
        visited=visited+1
        if checkpoint and visited%64==0 then checkpoint() end
    end
    local reading=X.reading_query and X.reading_query(q,checkpoint)
    local function matches(text,record)
        for _,term in ipairs(terms) do if not text:find(term,1,true) then
            if record and record.literal_search then return false end
            return reading and X.reading_matches(text,reading,record,checkpoint)
        end end
        return true
    end
    local include_library=not X.search_skip_library
    local function better(a,b)
        if a.source_rank~=b.source_rank then return a.source_rank<b.source_rank end
        if a.search_rank~=b.search_rank then return a.search_rank<b.search_rank end
        if a.search_title~=b.search_title then return a.search_title<b.search_title end
        return a.search_sequence<b.search_sequence
    end
    local function trim()
        results=X.sort_catalog_rows(results,better,checkpoint)
        for i=#results,limit+1,-1 do results[i]=nil end
        return results[limit]
    end
    local cutoff
    local function put(title,sub,fn,kind,key,hay,normalized,file,preview_time)
        tick()
        if seen[key] or (not normalized and not matches(X.search_text_key(hay or (tostring(title)..' '..tostring(sub))))) then return end
        seen[key]=true
        local name=X.search_text_key(title)
        local rank=name==q and 0 or name:sub(1,#q)==q and 1 or name:find(q,1,true) and 2 or 3
        local source_rank=kind=='Setting' and 1 or kind=='Library' and 3 or 2
        if cutoff and source_rank>cutoff.source_rank then return end
        if cutoff and source_rank==cutoff.source_rank and (rank>cutoff.search_rank or (rank==cutoff.search_rank and name>=cutoff.search_title)) then return end
        sequence=sequence+1
        local result=row(title,sub,fn,kind,true)
        result.export_path=file or ((kind=='History' or kind=='Favorite' or kind=='Queue') and sub or nil)
        result.source_rank=source_rank;result.preview_time=preview_time
        result.search_title=name;result.search_rank=rank;result.search_sequence=sequence
        results[#results+1]=result
        if #results>=limit*2 then cutoff=trim() end
    end
    -- Ctrl+K always searches UI commands first. The Library switch controls
    -- all media sources, including files also found in history or the queue.
    local sc=X.global_settings_search_cache
    if not sc or sc.lang~=prefs.language or sc.cats~=cats then
        local entries={}
        for ci,cat in ipairs(cats) do
            local cat_label=X.language_text(cat.j,cat.e)
            local cat_ui=X.ui_text(cat.e)
            for ri,s in ipairs(cat.rows) do
                if not s.system_only then
                    local description=X.descriptions[s.e] or ''
                    local hay=X.search_text_key(table.concat({s.e,cat.e,cat.j,s.j,X.ui_text(s.e),cat_ui,description,X.ui_text(description)},' '))
                    entries[#entries+1]={ci=ci,ri=ri,title=X.language_text(s.j,s.e),sub=cat_label,
                        key='setting:'..ci..':'..ri,hay=hay,literal_search=not hay:find('[\227-\233]')}
                end
            end
        end
        sc={lang=prefs.language,cats=cats,entries=entries}
        X.global_settings_search_cache=sc
    end
    for _,e in ipairs(sc.entries) do
        if matches(e.hay,e) then
            local c,n=e.ci,e.ri
            put(e.title,e.sub,function()
                set_mode('settings');X.settings_category(c,'rows');settings_row=n
                rowpage(cats[c].rows);dirty=true
            end,'Setting',e.key,e.hay,true)
        end
    end
    if not include_library or #results>=limit then trim();return results end
    local stream_titles=X.saved_stream_titles()
    for _,v in ipairs(X.favorite_paths(checkpoint)) do
        local p=v;local key=favorite_key(p);local meta=X.favorite_saved_metadata(p)
        put(X.favorite_display_title(p,meta,stream_titles),p,function() X.favorite_selected=p;set_mode('favorite-actions') end,'Favorite','fav:'..key)
    end
    for _,v in ipairs(history) do local item=v;put(item.title or item.path,item.path,function() recent(item) end,'History','history:'..favorite_key(item.path)) end
    -- Cache only while Search is open. The playlist observer also clears
    -- this on reorders and metadata updates, including same-length edits.
    local queue=X.search_queue
    if not queue or #queue~=mp.get_property_number('playlist-count',0) then
        queue=mp.get_property_native('playlist') or {}
        if mode=='global-search' then X.search_queue=queue end
    end
    for i,v in ipairs(queue) do
        tick()
        local p=v.filename or ''
        local title=v.title or p
        if not v.search_text then
            v.search_text=X.search_text_key(title..' '..p)
            v.literal_search=not v.search_text:find('[\227-\233]')
        end
        if matches(v.search_text,v) then
            local id=v.id
            put(title,p,function()
                if id and mp.get_property_number('playlist/'..(i-1)..'/id')==id then
                    X.start_selection(mp.commandv('playlist-play-index',tostring(i-1)));close_ui();return
                end
                for n,item in ipairs(mp.get_property_native('playlist') or {}) do
                    if (id and item.id==id) or (not id and item.filename==p) then
                        X.start_selection(mp.commandv('playlist-play-index',tostring(n-1)));close_ui();return
                    end
                end
                X.global_results=X.global_search_build(X.global_query or '');X.invalidate()
            end,'Queue','queue:'..i,nil,true)
        end
    end
    for file,items in pairs(X.bookmarks or {}) do
        if type(items)=='table' then
            local url=X.online_media_url(file)
            local title=url and X.saved_stream_title(url,X.favorite_saved_metadata(url).title,stream_titles) or file
            for idx,item in ipairs(items) do
                if type(item)=='table' and type(item.name)=='string' and type(item.time)=='number' then
                    local subtitle=title..' · '..clock(item.time)
                    put(item.name,subtitle,function()
                        X.bookmark_selected={path=file,index=idx,item=item};set_mode('bookmark-actions')
                    end,'Bookmark','mark:'..file..':'..idx,item.name..' '..subtitle..' '..file,nil,file,item.time)
                end
            end
        end
    end
    if #results>=limit then trim();return results end
    X.visit_search_records(function(p,key,title,kind,artist,album,hay,record)
        if matches(hay,record) then
            put(title,kind=='Music' and (artist..' / '..album) or p,function() X.play(p) end,'Library','file:'..key,nil,true,p)
        end
    end,checkpoint)
    trim()
    return results
end
function X.global_search_build(q)
    X.search_request=nil
    if q:match('^%s*$') then return {} end
    if X.search_skip_library or (#X.catalog_files()<1000 and (mode~='global-search' or mp.get_property_number('playlist-count',0)<1000)) then
        return search_results(q)
    end
    local request={}
    local files,revision=X.library.files,X.index_rev
    local count=#files
    X.search_request=request
    local function current() return mode=='global-search' and X.search_request==request and X.global_query==q end
    X.schedule_catalog_work(function(checkpoint) return search_results(q,checkpoint) end,current,function(rows)
        if X.library.files~=files or X.index_rev~=revision or #files~=count then
            X.global_results=X.global_search_build(q);dirty=true;return
        end
        X.search_request=nil;X.global_results=rows;dirty=true
        if X.wake then X.wake() end
    end,.006)
    return {}
end
function X.global_search_prompt()
    if X.inline_search_begin then X.inline_search_begin(true);return end
end
function X.global_search_open()
    set_mode('global-search')
    X.global_results=X.global_search_build(X.global_query or '')
    X.global_search_prompt()
end

function X.global_search_rows()
    if (X.global_query or ''):find('%S') then return X.global_results or {} end
    local settings=row(label('設定','Settings'),'',function() set_mode('settings') end,'›',true)
    if X.search_skip_library then return {settings} end
    return {
        settings,
        row(label('ライブラリ','Library'),'',X.open_library,'›',true),
        row(label('お気に入り','Favorites'),'',X.favorites_open,'›',true),
        row(label('履歴','History'),'',function() set_mode('history') end,'›',true),
        row(label('キュー','Queue'),'',function() set_mode('playlist') end,'›',true),
        row(label('ブックマーク','Bookmarks'),'',X.bookmark_open,'›',true),
    }
end

local guide={
 {'start','Introduction & Main Menu','KAIRO の概要とメニュー',{{'What is KAIRO','KAIRO とは','KAIRO is a lightweight, keyboard- and mouse-driven studio interface for mpv inspired by early-2000s Japanese AV and mobile hardware. It runs natively inside mpv with minimal memory usage, combining an indexed media library, dedicated music system, two-pane file browser, online stream launcher, and customizable color/icon themes without modifying your media files.','KAIRO は 2000 年代の日本の AV 機器や携帯端末の操作思想を取り入れた、軽量で高速な mpv 用インターフェースです。元のメディアファイルを一切変更せず、ライブラリ管理・専用音楽プレーヤー・2ペインのファイルブラウザー・ストリーム再生・細かな外観設定を少ないメモリ消費で提供します。'},{'Matrix Main Menu','Matrix メインメニュー','Home opens Matrix. F2 opens Matrix from playback, dismisses Matrix when it is open, and opens item actions inside Library. Matrix includes nine launch tiles and a Recent Media deck.','Home で Matrix を開きます。F2 は再生画面から Matrix を開き、Matrix ではメニューを閉じ、ライブラリでは項目の操作メニューを開きます。Matrix には 9 つのタイルと最近のメディアが表示されます。'},{'Navigation & System Tray','基本操作とシステムトレイ','Use the arrow keys and Enter or point and click. Esc and right-click go back. Library’s Close goes to Matrix. Return to playback dismisses the menu. Ctrl+W stops the media. Exit to desktop (Q) saves your position and quits. Tray options are in Settings > System on Windows.','矢印キーと Enter、またはマウスで操作します。Esc と右クリックは前の画面に戻ります。ライブラリの「閉じる」は Matrix に戻り、「再生に戻る」はメニューを閉じます。Ctrl+W は再生を停止し、「アプリケーションを終了」（Q）は位置を保存して終了します。Windows のトレイ設定は「設定 > システム」にあります。'}}},
 {'playback','Playback & Hardware Decoding','再生操作と映像復号',{{'Timeline & Previews','シークバーとプレビュー','Click or drag the timeline to seek, or hover to inspect timestamps, chapters, bookmarks, and cached frame thumbnails. Playback bars appear automatically when hovering the top/bottom edges and auto-hide during video playback.','シークバーをクリック・ドラッグして移動し、マウスを重ねると時刻・チャプター・しおり・サムネイルを表示します。再生バーは画面上下にカーソルを近づけると現れ、一定時間後に自動で隠れます。'},{'Tracks, Profiles & Hardware Decoding','トラック・映像処理・GPU復号','Switch audio and subtitle tracks from the playback dock, or open Settings > Video to configure Video profiles, GLSL shaders, and Hardware decoding (Auto-safe, D3D11VA, NVDEC, Vulkan, QuickSync, or copy-back modes for shader compatibility). Check Settings > System > Active decoder to verify which GPU decoder is active.','下部ドックから音声・字幕を切り替えられます。映像設定ではプロファイル、GLSL シェーダー、ハードウェア復号（D3D11VA / NVDEC / Vulkan やシェーダー互換の copy 方式）を選択でき、システム画面で実際の動作デコーダーを確認できます。'},{'Bookmarks','ブックマーク','Click Bookmark+ on the dock (or press Ctrl+Alt+B) to save a named timestamp for the current video or track. Open Bookmarks to jump directly to saved scenes.','ドックのブックマーク追加（または Ctrl+Alt+B）で現在の再生位置に名前を付けて保存し、一覧からいつでもその場面へ移動できます。'}}},
 {'library','Library, Albums & File Browser','ライブラリ・アルバム・ファイル参照',{{'Large Libraries & Album-First Music','大規模ライブラリとアルバム表示','Add media folders in Library > Manage; KAIRO pre-indexes metadata in memory so browsing thousands of albums or episodes stays responsive. Music defaults to Album-first view (toggleable between Albums and Tracks right in the Music header).','「管理 → フォルダ追加」で登録するとメモリ上で高速索引化され、数千枚のアルバムや大量の動画も軽快に閲覧できます。音楽は初期状態でアルバム単位に整理され、ヘッダーの「Albums / Tracks」で曲一覧と即座に切り替えられます。'},{'Item actions','項目の ⋯ メニュー','Inside the Library, clicking the ⋯ button on a card or row opens a contextual dropdown menu right in place: Play album, Queue album, Favorite, Edit grouping, Choose cover, or Regenerate preview (which selects a fresh non-black scene frame from the video).','ライブラリ内ではカードや行の「⋯」をクリックすると、その場でドロップダウンメニューが開きます。アルバム全体の再生・キュー追加、お気に入り、グループ編集、カバー指定、黒画面を避けたプレビュー再生成が可能です。'},{'Two-Pane File Browser','2ペイン・ファイルブラウザー','File Browser explores drives, Windows user folders, and your Pinned folders without adding them to the Library index. Click breadcrumbs to jump up directories, sort by Name/Type/Size, use Path… to paste any directory, or click Pin folder to keep favorite folders in the sidebar.','ファイルブラウザーは索引登録なしでドライブやフォルダを直接参照します。左ペインの場所・ピン留めフォルダ、クリック可能なパンくずバー、パス直接入力、名前・種類・サイズ順の並び替えに対応しています。'},{'Global Search','全体検索','Press Ctrl+K from anywhere to search across your entire Library, Recent Media, Playlist, Bookmarks, Favorites, and Settings simultaneously.','どの画面からでも Ctrl+K で全体検索を開き、ライブラリ・履歴・再生一覧・ブックマーク・お気に入り・設定を横断検索できます。'}}},
 {'online','Online Media, yt-dlp & Deno','オンライン再生と外部ツール',{{'Streaming URLs','URL ストリーム再生','Open Online Media (or press Ctrl+U) and paste any HTTP/HTTPS video or stream URL. Select Streaming quality beforehand to cap resolution at 1080p/720p or play audio only.','オンラインメディア（または Ctrl+U）から URL を貼り付けて再生・キュー追加できます。事前に画質上限（最高・1080p・720p・音声のみ）も指定できます。'},{'yt-dlp & Deno Runtime','yt-dlp と Deno の連携','mpv relies on yt-dlp for supported video sites, and modern extractors use Deno as a fast JavaScript runtime for signature challenges. When installed via the KAIRO Installer (or placed on your Windows PATH), both work automatically. Use yt-dlp status to verify detection.','対応サイトの抽出には yt-dlp が使われ、最新のサイト仕様では高速な JavaScript 実行環境として Deno が活用されます。KAIRO インストーラーで導入するか PATH に配置すれば自動で認識されます。'}}},
 {'settings','Settings, Appearance & Reset','設定・外観・初期化',{{'Searching & Editing Settings','設定検索と数値編集','Press Ctrl+F inside Settings to filter by name or description, and press F4 (or click ⓘ) on any row to read its full reference page, allowed values, and scope. Double-click numeric fields to type exact values; Ctrl+Z / Ctrl+Y undo and redo changes.','設定画面で Ctrl+F を押すと絞り込み検索ができ、F4 または ⓘ アイコンで各項目の詳細な解説と適用範囲を確認できます。数値欄はダブルクリックで直接入力でき、Ctrl+Z / Y で元に戻せます。'},{'Themes, Materials & Shortcuts','配色・素材・キー割当','Customize 18+ built-in palettes or create custom hex presets, switch Metallic / Glass / Matte surface lighting, adjust bevel depth, and rebind shortcuts safely in Keybinds.','18種類以上の配色テーマやカスタム配色、金属・ガラス・マットの質感、ベベルの深さ、キーボードショートカットを自在に調整できます。'},{'Safe Reset Options','安全な初期化','Reset item restores a single row; Reset category restores the current tab; Settings > System > Reset all settings restores all defaults and shortcuts while keeping your media files, library index, history, and favorites untouched.','項目初期化・カテゴリ初期化に加え、「設定 > 情報 > 全設定初期化」から全設定を初期状態に戻せます。メディア本体やライブラリ索引、再生履歴、お気に入りは削除されません。'}}},
 {'music','Music System & Audio/Video Processing','音楽システムと映像・音声処理',{{'Dedicated Music System','専用音楽プレーヤー','Audio files open in KAIRO’s dedicated Music System featuring high-resolution album cover art, synchronized LRC / LRCLIB lyrics, interactive playback queue, and optional Spectrum / Waveform / Spectrogram visualizers.','音楽ファイルは専用の音楽システム画面で開き、高解像度カバー、同期歌詞（LRC / LRCLIB）、キュー操作、スペクトラム等のビジュアライザーを利用できます。'},{'Equalizer & Video Comparison','イコライザーと映像比較','Audio settings include ReplayGain / dynamic normalization and a 10-band studio Equalizer with automatic anti-clipping headroom (Ctrl+E). While tuning video profiles or shaders, press Ctrl+B to A/B compare processed vs. original output live.','音声設定には音量正規化と自動ヘッドルーム付き10バンド・イコライザー（Ctrl+E）を搭載しています。映像処理やシェーダー調整中は Ctrl+B で処理前後の映像を即座に比較できます。'}}}
}

table.insert(guide[1][4],{
    'Windows controller','Windows コントローラー',
    'Move with the D-pad or left stick. A selects or pauses, B goes back, Y switches panels and Start opens the main menu. Use the shoulder buttons for actions. X opens Media Sharing from Home, item actions in Library or fullscreen during playback. Use a keyboard to type.',
    '方向パッドまたは左スティックで移動します。A で決定・一時停止、B で戻る、Y でパネル切り替え、Start でメインメニューを開きます。左右のショルダーボタンで操作を選べます。X はホームでメディア共有、ライブラリで項目の操作、再生中は全画面表示を開きます。文字入力にはキーボードを使用してください。'
})
function X.guide_open(id)
    if id then X.guide_topic=id;sel=1;offset=0;set_mode('guide-detail') else set_mode('guide') end
end
function X.guide_rows()
    if prefs.language=='Português' then X.load_portuguese_help() end
    local a={};for i,g in ipairs(guide) do local id=g[1];a[#a+1]=row(label(g[3],g[2]),label('詳細ガイドを読む','Open chapter '..string.format('%02d',i)),function() X.guide_open(id) end,string.format('CH %02d',i),true) end;return a
end
function X.guide_detail_rows()
    if prefs.language=='Português' then X.load_portuguese_help() end
    local a={};for _,g in ipairs(guide) do if g[1]==X.guide_topic then for _,v in ipairs(g[4]) do a[#a+1]=row(label(v[2],v[1]),label(v[4],v[3]),function() end,'',true) end end end;return a
end
-- Give chapters the same navigation treatment as Library. The second
-- line previews the actual topics instead of repeating a chapter number.
function X.draw_guide_index()
    local rows=X.guide_rows()
    local w,h=X.menu_size(882,478,660)
    local x,y=frame(w,h,'操作ガイド','USER GUIDE')
    local left,top,span=x+14,y+54,w-28
    local body=h-112
    local pitch=body/#rows
    local icons={'guide','play','library','online','settings','music'}
    X.layout.list(left,top,span,body,#rows,#rows)
    bevel(left,top,span,body,C.panel,C.deep,'compact_inset')
    for i,v in ipairs(rows) do
        local id='row'..i
        local yy=top+(i-1)*pitch
        local hot=focused(id,input_mode=='keyboard' and sel==i)
        local a=tween(id,hot and 1 or 0)
        if i>1 then X.divider(left+12,yy,span-24) end
        X.hover_coat(left+3,yy+2,span-6,pitch-4,C.chrome,C.panel,a*.58)
        local bg=mix(C.panel,C.deep,(i-.5)/#rows)
        local fg=X.legible(mix(bg,C.chrome,a*.32))
        local cy=yy+pitch/2
        icon(left+30,cy,icons[i] or 'guide',fg,bg,math.min(30,pitch*.56))
        local tx=left+57
        local topics={}
        for _,topic in ipairs(guide[i][4]) do
            topics[#topics+1]=prefs.language=='Português' and X.pt_text(topic[1])
                or ((prefs.language=='JP / EN' or prefs.language=='Japanese only') and topic[2] or topic[1])
        end
        X.label(tx,cy-9,v.title,14,fg,4,EN,{tx,yy+2,left+span-32,cy},true,true)
        X.label(tx,cy+10,table.concat(topics,'  ·  '),11,mix(fg,bg,.24),4,EN,{tx,cy,left+span-32,yy+pitch-2},false,true)
        txt(left+span-18,cy,'›',18,fg,5,EN)
        hit(id,left+3,yy,span-6,pitch,function() sel=i;v.fn() end,i)
    end
    soft(left,y+h-45,math.min(210,span),{{'戻る','Back',back}})
end
local function guide_wrap(text,width,size,bold)
    return X.wrap_readable(text,width,size,EN,bold)
end
local function guide_geometry()
    local w,h=X.menu_size(920,490,760)
    local scale=clamp(tonumber(prefs.text_scale) or 100,80,120)/100
    local title_size,body_size=18,14
    return w,h,title_size,body_size,math.ceil(title_size*scale*1.35)+4,math.ceil(body_size*scale*1.48)+4
end
function X.guide_pages()
    local rows=X.guide_detail_rows();local w,h,ts,bs,tp,bp=guide_geometry()
    local r=rows[clamp(sel,1,math.max(1,#rows))];if not r then return {} end
    local key=table.concat({r.title,r.sub,w,h,prefs.font_ui,prefs.font_weight,prefs.text_scale,X.osd_w or 0,X.osd_h or 0},'|')
    if X.guide_cache and X.guide_cache.key==key then return X.guide_cache.pages end
    local content_w=w-math.min(244,math.floor(w*.32))-36
    local heading=guide_wrap(r.title,content_w-32,ts,true)
    local body=r.sub
    if prefs.language=='JP / EN' or prefs.language=='EN / JP' then
        for _,chapter in ipairs(guide) do
            if chapter[1]==X.guide_topic then
                local entry=chapter[4][sel]
                if entry then
                    body=prefs.language=='JP / EN' and entry[4]..'\n\n'..entry[3] or entry[3]..'\n\n'..entry[4]
                end
                break
            end
        end
    end
    local lines=guide_wrap(body,content_w-32,bs,false)
    local top=66+#heading*tp+16
    local capacity=X.layout.capacity(h-88-top,bp)
    local pages={}
    for i=1,math.max(1,#lines),capacity do
        local page={heading=heading,lines={},top=top,title_pitch=tp,body_pitch=bp}
        for j=i,math.min(#lines,i+capacity-1) do page.lines[#page.lines+1]=lines[j] end
        pages[#pages+1]=page
    end
    X.guide_cache={key=key,pages=pages};return pages
end
function X.guide_turn(delta)
    local count=#X.guide_detail_rows();if count==0 then return end
    local pages=X.guide_pages();offset=clamp(offset,0,math.max(0,#pages-1))
    if delta>0 then
        if offset+1<#pages then offset=offset+1 elseif sel<count then sel=sel+1;offset=0 end
    elseif offset>0 then offset=offset-1
    elseif sel>1 then sel=sel-1;offset=math.max(0,#X.guide_pages()-1) end
    dirty=true
end
function X.draw_guide_detail()
    local a=X.guide_detail_rows();sel=clamp(sel,1,math.max(1,#a))
    local w,h,ts,bs=guide_geometry();local x,y=frame(w,h,'操作ガイド','USER GUIDE')
    local side=math.min(244,math.floor(w*.32));local rx=x+side+22;local rw=w-side-34
    bevel(x+10,y+52,side,h-106,C.panel,C.deep,'compact_inset')
    txt(x+20,y+60,label('セクション','SECTIONS'),10,C.jade,7,EN)
    X.divider(x+16,y+76,side-12)
    for i,sec in ipairs(a) do
        local sy=y+84+(i-1)*38
        if sy+34<=y+h-58 then
            local active=sel==i
            local hot=hover_id=='guidesec'..i
            local fg,sink=X.selector_face('guidesec'..i,x+14,sy,side-8,34,active,hot)
            X.label(x+10+side/2,sy+17+sink,sec.title,12,fg,5,EN,{x+18,sy,x+side+2,sy+34},active)
            hit('guidesec'..i,x+14,sy,side-8,34,function() sel=i;offset=0;dirty=true end)
        end
    end
    bevel(rx-2,y+52,rw+4,h-106,mix(C.panel,C.deep,.56),C.deep,'compact_inset')
    local pages=X.guide_pages();offset=clamp(offset,0,math.max(0,#pages-1));local page=pages[offset+1]
    if page then
        for i,v in ipairs(page.heading) do txt(rx+14,y+64+(i-1)*page.title_pitch,v,ts,C.pearl,7,EN,{rx+10,y+58,rx+rw-10,y+page.top-6},true,true,nil,true) end
        X.divider(rx+14,y+page.top-8,rw-28)
        for i,v in ipairs(page.lines) do txt(rx+14,y+page.top+(i-1)*page.body_pitch,v,bs,C.pearl,7,EN,{rx+10,y+page.top-2,rx+rw-10,y+h-62},false,true,nil,true) end
    end
    local indicator=label('項目','Topic')..string.format(' %02d / %02d',sel,#a)
    if #pages>1 then indicator=indicator..'   ·   '..label('ページ','Page')..string.format(' %02d / %02d',offset+1,#pages) end
    X.label(rx+rw-12,y+h-70,indicator,11,C.mute,6,EN,{rx,y+h-82,rx+rw,y+h-56},false,true)
    X.role_soft(x+10,y+h-44,w-20,{
        {'目次へ','Chapters',back,false,'nav'},
        {'前へ','Previous',function() X.guide_turn(-1) end,false,'mode'},
        {'次へ','Next',function() X.guide_turn(1) end,false,'primary'}
    },36)
end
