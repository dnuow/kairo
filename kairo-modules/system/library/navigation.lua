function X.add_folder()
    if X.dialog or X.scan_busy then return end
    X.folder_dialog('KAIRO / Add media folder',function(p)
        if not p or p=='' then return end
        for _,r in ipairs(X.library.roots) do if X.key(r)==X.key(p) then X.scan(r);return end end
        X.library.roots[#X.library.roots+1]=p;X.save_library();X.scan()
    end)
end
local windows_paths=package.config:sub(1,1)=='\\'
local function normalize_segments(s)
    if not s:find('/./',1,true) and not s:find('/../',1,true) and not s:find('//',2,true)
        and not s:match('/%.%.?$') then return s end
    local prefix,rest='',''
    if s:match('^//') then prefix='//';rest=s:sub(3)
    elseif s:match('^%a:/') then prefix=s:sub(1,3);rest=s:sub(4)
    elseif s:sub(1,1)=='/' then prefix='/';rest=s:sub(2)
    else rest=s end
    local parts={}
    for seg in rest:gmatch('[^/]+') do
        if seg=='.' then
        elseif seg=='..' then
            if #parts>0 and parts[#parts]~='..' then parts[#parts]=nil
            elseif prefix=='' then parts[#parts+1]='..' end
        else parts[#parts+1]=seg end
    end
    local joined=prefix..table.concat(parts,'/')
    return joined=='' and prefix or joined
end
function X.key(p)
    if p:match('^kairo%-media://') then return p end
    if windows_paths then
        local s=p:gsub('\\','/')
        if not s:match('^%a[%w+.-]*://') then s=normalize_segments(s) end
        return (s:gsub('/+$',''):lower())
    end
    local s=p
    if not s:match('^%a[%w+.-]*://') then s=normalize_segments(s) end
    return (s:gsub('/+$',''))
end

-- Pre-revision indexes stored lowercase keys. Move only unambiguous records.
function X.migrate_path_keys(lib)
    if windows_paths or lib.path_key_revision==1 then return end
    local owners={}
    local function remember(p)
        if type(p)~='string' then return end
        local old=p:gsub('\\','/'):gsub('/+$',''):lower()
        local key=X.key(p)
        if owners[old]==nil then owners[old]=key
        elseif owners[old]~=key then owners[old]=false end
    end
    for _,p in ipairs(lib.files or {}) do
        remember(p)
        local dir=X.dirname(p)
        if dir~='' then remember(dir);remember(X.dirname(dir)) end
    end
    for _,p in pairs(lib.favorite_paths or {}) do remember(p) end
    for old,key in pairs(owners) do
        if key and old~=key then
            for _,name in ipairs({'media','progress','favorites','favorite_paths','favorite_metadata','overrides','artwork','added'}) do
                local map=lib[name]
                if map and map[key]==nil then map[key],map[old]=map[old],nil end
            end
        end
    end
    local moved={}
    for key,value in pairs(lib.artwork or {}) do
        if type(key)=='string' then
            local folder=key:match('^folder:(.*)$')
            local dir,album=key:match('^album:(.-)\n(.*)$')
            local actual=owners[folder or dir]
            if actual then
                local new=folder and ('folder:'..actual) or ('album:'..actual..'\n'..album)
                if new~=key and lib.artwork[new]==nil then moved[new]=value;lib.artwork[key]=nil end
            end
        end
    end
    for key,value in pairs(moved) do lib.artwork[key]=value end
    lib.path_key_revision=1
end
if rawget(X,"library") then X.migrate_path_keys(X.library) end
function X.inside(p,root)
    local a,b=X.key(p),X.key(root)
    return a==b or a:sub(1,#b+1)==b..'/'
end
local hist_map,hist_len,hist_head
function X.progress(p)
    local key=X.key(p)
    local v=X.library.progress[key]
    if v then return v end
    local n=#history
    local head=history[1]
    if not hist_map or hist_len~=n or hist_head~=head then
        hist_map,hist_len,hist_head={},n,head
        for i=1,n do
            local h=history[i]
            if h and h.path then
                local hk=X.key(h.path)
                if not hist_map[hk] then hist_map[hk]=h end
            end
        end
    end
    return hist_map[key] or {}
end
function X.capture_progress(done)
    if prefs.library_progress~='yes' then return end
    local p=X.playing or (current and current.path);if not p or p:match('^%a[%w+.-]*://') then return end
    p=absolute(p)
    if X.jam_shared_title and X.jam_shared_title(p) then return end
    local pos=X.play_pos or (current and current.pos) or gn('time-pos',0)
    local duration=X.play_duration or (current and current.duration) or gn('duration',0)
    if duration<=0 then return end
    local key=X.key(p);local completed=done or pos/duration*100>=(tonumber(prefs.library_completed) or 95)
    local old=X.library.progress[key]
    if old and math.abs((tonumber(old.pos) or 0)-pos)<.5 and math.abs((tonumber(old.duration) or 0)-duration)<.5 and (old.completed==true)==(completed==true) then return end
    X.library.progress[key]={pos=pos,duration=duration,updated=os.time(),completed=completed}
    X.progress_dirty=true;X.progress_rev=(X.progress_rev or 0)+1
end
function X.snapshot()
    local b=X.browser
    return {view=b.view,folder=b.folder,group=b.group,season=b.season,album=b.album,full_album=b.full_album,query=X.query,sel=sel,offset=offset,focus=b.focus,nav=b.nav,nav_offset=X.nav_offset}
end
function X.restore(s)
    for _,k in ipairs({'view','folder','group','season','album','full_album','focus','nav'}) do X.browser[k]=s[k] end
    X.nav_offset=s.nav_offset or X.nav_offset
    X.list_geometry=nil;X.scroll_drag=nil;X.dropdown=nil;X.library_popup=nil
    X.query=s.query or '';sel=s.sel or 1;offset=s.offset or 0;X.invalidate()
end
function X.route(view,folder,group,season,album)
    local b=X.browser;b.stack[#b.stack+1]=X.snapshot()
    b.view=view;b.folder=folder;b.group=group;b.season=season;b.album=album;b.full_album=nil;b.focus='content'
    X.list_geometry=nil;X.scroll_drag=nil;X.dropdown=nil;X.library_popup=nil
    X.invalidate();sel=1;offset=0;anim={}
end
function X.reveal_library_nav(i)
    local count=X.library_nav_geometry and X.library_nav_geometry.count or 7
    X.nav_offset=clamp(X.nav_offset,math.max(0,i-count),math.max(0,math.min(i-1,#X.nav-count)))
end
function X.nav_to(i)
    local b=X.browser;b.stack[#b.stack+1]=X.snapshot()
    b.nav=i;b.view=X.nav[i][2];b.folder=nil;b.group=nil;b.season=nil;b.album=nil;b.full_album=nil
    X.reveal_library_nav(i)
    b.focus='content';X.query='';sel=1;offset=0;X.invalidate()
    X.collection_focus=nil;X.list_geometry=nil;X.scroll_drag=nil;X.dropdown=nil;X.library_popup=nil
    if b.view=='search' then X.search() end
    if b.view=='servers' then X.media_servers_reload() end
end
function X.browser_back()
    local b=X.browser
    if #b.stack>0 then X.restore(table.remove(b.stack)) elseif not X.ui_back() then set_mode(idle() and 'home' or 'clean') end
end
function X.open_library(restore_server,initial_view)
    if restore_server and (mode=='media-server-browser' or X.media_server_restore_browse()) then return end
    if mode=='library' then return end
    X.library_viewed_at=mp.get_time()
    local saved_view=X.browser.saved
    set_mode('library')
    X.browser.saved=saved_view
    local upgrade_album_order=X.library.album_order_revision~=1
    if (X.library.tag_repair_pending or upgrade_album_order) and not X.scan_busy and not X.tag_repair_attempted and prefs.library_read_tags~='no' then
        X.tag_repair_attempted=true
        X.scan_busy=true
        if not X.scan_tags(X.library.files,#X.library.files,'Music tags refreshed',upgrade_album_order) then
            X.scan_busy=false
            X.library.tag_repair_pending=nil
            if upgrade_album_order then X.library.album_order_revision=1 end
            X.save_library()
        end
    end
    if initial_view then
        X.browser.initialized=true
        X.nav_to(X.nav_index(initial_view))
        X.browser.stack={}
        return
    end
    if not X.browser.initialized then
        X.browser.initialized=true
        local desired=2;for i,v in ipairs(X.nav) do if v[1]==prefs.library_view then desired=i end end
        X.browser.nav=desired;X.browser.view=X.nav[desired][2]
    elseif X.browser.saved then X.restore(X.browser.saved) end
    if X.browser.view=='servers' then X.media_servers_reload() end
end
function X.open_track_album(key)
    if mode=='library-actions' then X.ui_back() end
    if mode=='library' then
        X.route('albums',nil,nil,nil,key)
        X.browser.nav=X.nav_index('albums')
        X.reveal_library_nav(X.browser.nav)
        X.query=''
    else
        X.open_library(false,'albums')
        X.browser.album=key
    end
    -- A direct link should show the entire record, even under a video or
    -- progress filter. Back restores the previous view and its saved filter.
    X.browser.full_album=true
end
function X.match(v)
    if X.query=='' then return true end
    local text,q=tostring(v):lower(),X.query:lower()
    return text:find(q,1,true)~=nil or (X.reading_query and X.reading_matches(text,X.reading_query(q))) or false
end
function X.play(p,force_reload)
    if X.jam_music_media and X.jam_music_media() then X.jam_queue_tracks({p},true);return end
    if not force_reload and X.return_if_current(p) then return end
    if mode=='library' then X.browser.saved=X.snapshot() end
    X.return_library=true
    local v=X.progress(p)
    if prefs.library_resume=='yes' and not v.completed and (tonumber(v.pos) or 0)>0 then
        update_current();X.defer_playback_save();pending={path=p,pos=v.pos};X.start_selection(mp.commandv('loadfile',p,'replace'))
    else recent({path=p,pos=0},true);X.return_library=true end
end
function X.remove_root(root)
    if X.scan_busy then toast('Wait for indexing to finish');return end
    local library=X.library
    local roots,found={},false
    local key=X.key(root)
    for _,r in ipairs(library.roots) do
        if X.key(r)==key then found=true else roots[#roots+1]=r end
    end
    if not found then return end
    local files={}
    for _,p in ipairs(library.files) do
        local keep=not X.inside(p,root)
        if not keep then
            for _,r in ipairs(roots) do
                if X.inside(p,r) then keep=true;break end
            end
        end
        if keep then files[#files+1]=p end
    end
    local old_roots,old_files=library.roots,library.files
    library.roots,library.files=roots,files
    if not X.save_library() then
        library.roots,library.files=old_roots,old_files
        return
    end
    X.bump_index()
    X.browser_back()
    if X.browser.view=='root' and X.browser.folder and X.key(X.browser.folder)==key then X.browser_back() end
    X.invalidate()
    toast('Folder removed from library; files were kept')
end
function X.natural(s)
    return s:lower():gsub('%d+',function(n) return string.format('%012d',tonumber(n) or 0) end)
end
