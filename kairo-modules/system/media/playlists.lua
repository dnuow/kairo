local is_windows=package.config:sub(1,1)=='\\'
local file=path('~~/kairo-playlists.json')
local playlists=read(file)
local selected,pending
local filter='M3U playlists|*.m3u8;*.m3u'

local function track_tag(value,unknown)
    if type(value)~='string' then return end
    value=value:gsub('%c',' '):match('^%s*(.-)%s*$')
    if value=='' or value==unknown or value:match('^%a[%w+.-]*://')
        or value:match('^%a:[/\\]') or value:match('^[/\\]') then return end
    return value
end

local subtitle_cache,subtitle_count,subtitle_rev,subtitle_lib={},0,nil,nil
function X.saved_playlist_track_subtitle(p)
    if type(p)~='string' or p=='' then return '' end
    local library=X.library
    local rev=X.index_rev or 0
    if subtitle_rev~=rev or subtitle_lib~=library then
        subtitle_cache,subtitle_count,subtitle_rev,subtitle_lib={},0,rev,library
    end
    local cached_sub=subtitle_cache[p]
    if cached_sub~=nil then return cached_sub end
    -- Never substitute inferred folder names or "Unknown artist" from X.tags.
    -- Read actual cached metadata only for rows that the renderer paints.
    local uri=p:match('^%a[%w+.-]*://')
    local tags,overrides
    if uri then
        tags=library and (library.server_media or {})[p]
    elseif library then
        local key=X.key(absolute(p))
        local normalized=key:gsub('/%./','/')
        local cached,edited=library.media or {},library.overrides or {}
        tags=cached[normalized] or (normalized~=key and cached[key])
        overrides=edited[normalized] or (normalized~=key and edited[key])
    end
    local artist=track_tag(overrides and overrides.artist,'Unknown artist') or track_tag(tags and tags.artist,'Unknown artist')
    local album=track_tag(overrides and overrides.album,'Unknown album') or track_tag(tags and tags.album,'Unknown album')
    local out
    if artist and album then out=artist..' - '..album
    elseif artist or album then out=artist or album
    else
        -- A URL has no local filename; only show its last path segment, never
        -- its authority, query, or fragment.
        local tail=uri and p:match('^%a[%w+.-]*://[^/?#]*(/[^?#]*)') or (not uri and p)
        if not tail then out=''
        else
            local filename=tail:gsub('\\','/'):gsub('/+$',''):match('([^/]+)$')
            out=filename and not filename:match('^%a:$') and (filename:gsub('%c',' ')) or ''
        end
    end
    if subtitle_count>=512 then subtitle_cache,subtitle_count={},0 end
    subtitle_cache[p]=out;subtitle_count=subtitle_count+1
    return out
end

local function save(change)
    local next_lists={}
    for i,list in ipairs(playlists) do next_lists[i]=list end
    change(next_lists)
    if not write(file,next_lists) then toast('Could not save playlists');return false end
    playlists=next_lists;dirty=true
    return true
end
local function replace(index,name,items,cover)
    return save(function(lists)
        lists[index]={name=name,items=items,cover=cover,follow_likes=lists[index].follow_likes}
    end)
end
local function update(name,items)
    return replace(selected,name,items,playlists[selected].cover)
end
local function copy(items)
    local result={}
    for i,v in ipairs(items) do result[i]=v end
    return result
end
local function create(items,suggestion,follow_likes)
    X.text_input('Playlist name',suggestion or '',function(name)
        name=name:match('^%s*(.-)%s*$')
        if name=='' then return end
        if save(function(lists) lists[#lists+1]={name=name,items=items,follow_likes=follow_likes} end) then
            selected=#playlists;set_mode('saved-tracks');sel=1;offset=0
        end
    end)
end
function X.liked_playlist_index()
    for i,list in ipairs(playlists) do
        if list.follow_likes==true then return i end
    end
end
local function liked_track(p,meta)
    return {path=p,title=X.favorite_display_title(p,meta)}
end
function X.open_liked_playlist()
    local index=X.liked_playlist_index()
    if index then
        selected=index
        set_mode('saved-tracks')
        return
    end
    local items={}
    for _,p in ipairs(X.favorite_paths()) do
        local meta=X.favorite_saved_metadata(p)
        if X.favorite_kind(p,meta)=='Music' then items[#items+1]=liked_track(p,meta) end
    end
    create(items,X.ui_text('Liked songs'),true)
end
function X.append_liked_song(p,meta)
    local index=X.liked_playlist_index()
    if not index or X.favorite_kind(p,meta)~='Music' then return true end
    local list=playlists[index]
    local key=X.key(p)
    for _,track in ipairs(list.items) do
        if X.key(track.path)==key then return true end
    end
    local items=copy(list.items)
    items[#items+1]=liked_track(p,meta)
    return replace(index,list.name,items,list.cover)
end
local function queue_items()
    local items={}
    for _,v in ipairs(mp.get_property_native('playlist') or {}) do
        if v.filename then items[#items+1]={path=absolute(v.filename),title=X.queue_track_title(v)} end
    end
    return items
end
function X.save_queue_as_playlist()
    local items=queue_items()
    if #items==0 then toast('Queue is empty');return end
    create(items)
end
function X.pick_playlist(paths)
    pending={}
    for _,p in ipairs(paths) do pending[#pending+1]={path=absolute(p),title=X.queue_track_title({filename=p})} end
    if #pending>0 then set_mode('playlist-picker') end
end
local function load_tracks(items,replace)
    if #items==0 then toast('Playlist is empty');return end
    if X.jam_music_media and X.jam_music_media() and X.jam_queue_tracks then
        local paths={}
        for _,v in ipairs(items) do paths[#paths+1]=v.path end
        return X.jam_queue_tracks(paths,replace)
    end
    for i,v in ipairs(items) do
        if not mp.commandv('loadfile',v.path,i==1 and replace and 'replace' or 'append') then toast('Could not load '..v.title);return end
        if i==1 and replace then X.start_selection(true) end
    end
    toast(replace and 'Playing playlist' or 'Added to queue')
end
local function export_path(media, destination)
    local folder = X.dirname(destination):gsub('/+$','') .. '/'
    local normalized = media:gsub('\\','/')
    local prefix = normalized:sub(1,#folder)
    if (is_windows and prefix:lower()==folder:lower()) or prefix==folder then
        return './' .. normalized:sub(#folder+1)
    end
    return media
end

local function export_list(list)
    X.file_dialog('Export playlist','M3U8 playlist|*.m3u8',true,function(dest)
        if not dest then return end
        if not dest:lower():match('%.m3u8?$') then dest=dest..'.m3u8' end
        local lines={'#EXTM3U'}
        for _,v in ipairs(list.items) do
            if v.path:find('[\r\n]') then toast('Path contains a line break');return end
            lines[#lines+1]='#EXTINF:-1,'..v.title:gsub('[\r\n]',' ')
            lines[#lines+1]=prefs.playlist_export_paths=='Absolute' and v.path or export_path(v.path,dest)
        end
        toast(write(dest,nil,table.concat(lines,'\n')..'\n') and 'Playlist exported' or 'Export failed')
    end)
end
local function import_list()
    X.file_dialog('Import playlist',filter,false,function(src)
        if not src then return end
        local f=io.open(src,'rb')
        if not f then toast('Cannot read playlist');return end
        local items,title={},nil
        for line in f:lines() do
            line=line:gsub('^\239\187\191',''):gsub('\r$','')
            if line:match('^#EXT%-X%-') then f:close();toast('Open HLS streams with Online Media');return end
            if line:match('^#EXTINF:') then title=line:match('^[^,]*,(.*)')
            elseif line~='' and line:sub(1,1)~='#' then
                if not line:match('^%a[%w+.-]*:') and not line:match('^[/\\]') then line=utils.join_path(X.dirname(src),line) end
                items[#items+1]={path=line,title=title or X.basename(line)};title=nil
            end
        end
        f:close();create(items,X.title(src))
    end)
end
function X.playlist_cover_menu(x,y,size)
    local list=playlists[selected]
    if not list then return end
    local function apply(image)
        if playlists[selected]~=list then return end
        if replace(selected,list.name,list.items,image) then
            X.invalidate()
            toast(image and 'Cover updated' or 'Automatic cover restored')
        end
    end
    local items={{label=X.language_text('画像を選択','Choose cover'),fn=function()
        X.dropdown=nil;dirty=true
        X.file_dialog('Open cover','Images|*.jpg;*.jpeg;*.png;*.webp;*.bmp;*.gif',false,function(p)
            if not p or p=='' then return end
            local info=utils.file_info(p)
            if not info or not info.is_file then toast('Cannot read cover');return end
            apply(p)
        end)
    end}}
    if list.cover then
        items[2]={label=X.language_text('自動に戻す','Reset cover'),fn=function()
            X.dropdown=nil;dirty=true;apply(nil)
        end}
    end
    X.dropdown={x=x,y=y,w=size,h=size,items=items,sel=1,offset=0,vis=#items}
    X.invalidate()
end
function X.playlist_selection_label()
    if not pending or #pending==0 then return '' end
    if #pending==1 then return pending[1].title end
    return tostring(#pending)..' '..X.language_text('曲','tracks')
end
function X.playlist_heading()
    if mode=='saved-playlists' or mode=='playlist-picker' then
        return X.language_text('保存済みプレイリスト','Saved playlists'),#playlists
    end
    local list=playlists[selected]
    return list and list.name or '',list and #list.items or 0,list
end
local function build_rows()
    local rows={}
    local function add(title,sub,fn,kind) rows[#rows+1]={title=title,sub=sub or '',fn=fn,kind=kind} end
    if mode=='saved-playlists' or mode=='playlist-picker' then
        local picking=mode=='playlist-picker'
        add('Create playlist','',function() create(picking and copy(pending or {}) or {}) end)
        if not picking then
            add('Import playlist','M3U / M3U8',import_list)
            add('Queue','',function() set_mode('playlist') end)
        end
        for i,list in ipairs(playlists) do
            add(list.name,tostring(#list.items),function()
                selected=i
                if picking then
                    local items=copy(list.items)
                    for _,v in ipairs(pending or {}) do items[#items+1]=v end
                    if update(list.name,items) then back();toast('Added to playlist') end
                else set_mode('saved-tracks') end
            end,'collection')
            rows[#rows].playlist=list
            if not picking then rows[#rows].context=function()
                local function current() return mode=='saved-playlists' and playlists[i]==list end
                local function playable() return current() and #list.items>0 and not X.context_room_busy() end
                if not current() then return {} end
                return {
                    {title='Open playlist',enabled=current,fn=function()
                        if current() then selected=i;set_mode('saved-tracks') end
                    end},
                    {title='Play all',enabled=playable,fn=function() if playable() then load_tracks(list.items,true) end end},
                    {title='Add to queue',enabled=playable,fn=function() if playable() then load_tracks(list.items,false) end end},
                    {title='Playlist options',enabled=current,fn=function() if current() then
                        selected=i;set_mode('saved-tracks');set_mode('saved-options')
                    end end},
                }
            end end
        end
    else
        local list=playlists[selected];if not list then return rows end
        if mode=='saved-tracks' then
            add('Play all',list.name,function() load_tracks(list.items,true) end)
            add('Add to queue',list.name,function() load_tracks(list.items,false) end)
            add('Playlist options',list.name,function() set_mode('saved-options') end)
            for i,v in ipairs(list.items) do
                add(v.title,v.path,function() load_tracks({v},true) end,'track')
                local row=rows[#rows]
                row.enqueue=function() load_tracks({v},false) end
                -- Use the captured list generation and position, even for duplicate paths.
                row.move=function(to)
                    if playlists[selected]~=list or mode~='saved-tracks' then return end
                    if to and (to==i or to<1 or to>#list.items) then return end
                    local items=copy(list.items)
                    table.remove(items,i)
                    if to then table.insert(items,to,v) end
                    if update(list.name,items) then sel=3+(to or math.min(i,#items));return true end
                end
                row.context=function()
                    local function current()
                        return mode=='saved-tracks' and playlists[selected]==list and list.items[i]==v and not X.track_drag
                    end
                    local function playback() return current() and not X.context_room_busy() end
                    local function move(title,to)
                        local function available()
                            return current() and (to==nil or (to>=1 and to<=#list.items))
                        end
                        return {title=title,enabled=available,fn=function() if available() then row.move(to) end end}
                    end
                    if not current() then return {} end
                    local actions = {
                        {title='Play',enabled=playback,fn=function() if playback() then row.fn() end end},
                        {title='Add to queue',enabled=playback,fn=function() if playback() then row.enqueue() end end},
                        move('Move up',i-1),move('Move down',i+1),move('Remove from playlist'),
                    }
                    if X.web_drag_actions then
                        for _,action in ipairs(X.web_drag_actions(v.path,current)) do actions[#actions+1]=action end
                    end
                    return actions
                end
            end
        elseif mode=='saved-options' then
            add('Add file','',function()
                X.file_dialog('Add file','Media files|*.*',false,function(p)
                    if p then local items=copy(list.items);items[#items+1]={path=p,title=X.basename(p)};update(list.name,items) end
                end)
            end)
            add('Rename',list.name,function() X.text_input('Playlist name',list.name,function(n)
                n=n:match('^%s*(.-)%s*$');if n~='' then update(n,list.items) end
            end) end)
            add('Export playlist','M3U8',function() export_list(list) end)
            add('Delete playlist',list.name,function() set_mode('saved-delete') end)
        elseif mode=='saved-delete' then
            add('Cancel','',back)
            add('Delete playlist',list.name,function()
                if mode~='saved-delete' or playlists[selected]~=list then return end
                if save(function(lists) table.remove(lists,selected) end) then
                    -- Retire the deleted playlist's screens before leaving confirmation.
                    selected=nil
                    local stack=X.ui_stack
                    while stack and #stack>0 do
                        local page=stack[#stack].mode
                        if page~='saved-options' and page~='saved-tracks' then break end
                        table.remove(stack)
                    end
                    if stack and #stack>0 and stack[#stack].mode=='saved-playlists' then
                        X.ui_back()
                    else
                        set_mode('saved-playlists',true)
                    end
                end
            end)
        end
    end
    return rows
end

function X.playlist_deck_actions()
    local list=playlists[selected]
    if not list then return {} end
    return {
        {'ファイル追加','Add file',function()
            X.file_dialog('Add file','Media files|*.*',false,function(p)
                if p then local items=copy(list.items);items[#items+1]={path=p,title=X.basename(p)};update(list.name,items) end
            end)
        end},
        {'名前変更','Rename',function()
            X.text_input('Playlist name',list.name,function(n)
                n=n:match('^%s*(.-)%s*$');if n~='' then update(n,list.items) end
            end)
        end},
        {'書き出し','Export',function() export_list(list) end},
        {'削除','Delete',function() set_mode('saved-delete') end},
    }
end
local row_cache
function X.release_playlist_rows()
    row_cache=nil
end

function X.saved_playlist_rows()
    if mode=='saved-options' or mode=='saved-delete' then
        return build_rows()
    end
    if not row_cache or row_cache.mode~=mode or row_cache.playlists~=playlists
        or row_cache.selected~=selected or row_cache.pending~=pending then
        row_cache={mode=mode,playlists=playlists,selected=selected,pending=pending,rows=build_rows()}
    end
    return row_cache.rows
end
