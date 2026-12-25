X.reload_marks={}
X.mark_count=0
function X.toggle_reload_mark(path)
    local key=X.key(path)
    if X.reload_marks[key] then
        X.reload_marks[key]=nil
        X.mark_count=X.mark_count-1
    else
        X.reload_marks[key]=path
        X.mark_count=X.mark_count+1
    end
    X.library_popup=nil
    dirty=true
end
function X.clear_marks()
    X.reload_marks={}
    X.mark_count=0
    dirty=true
end
function X.reload_marked()
    if X.scan_busy then toast('Indexing already in progress');return end
    local files={}
    for _,path in pairs(X.reload_marks) do files[#files+1]=path end
    if #files==0 then return end
    if mode=='library-actions' then X.ui_back() end
    X.library_popup=nil
    X.clear_marks()
    X.reload_files(files,true)
end
function X.context_open(target_row,px,py)
    local rows=X.library_rows()
    local row=target_row or rows[sel]
    if not row or not (row.path or row.members or row.folder_path) then toast('Select media or a collection first');return end
    X.context=row
    if px and py and mode=='library' then
        X.library_popup={x=px,y=py,sel=1,rows=X.context_rows(true)}
        hover_id=nil;dirty=true;X.wake()
        return
    end
    set_mode('library-actions')
end
function X.reveal_in_folder(p)
    X.open_folder(p,true)
end
-- Older mpv versions keep the command-line spelling in playlist entries.
local function album_path_key(p)
    if p:match('^%a[%w+.-]*://') then return X.key(p) end
    local key=X.key(absolute(p))
    return (key:gsub('/%./','/'))
end

-- Building a popup must not start a cold catalog build. Check membership
-- first and resolve the live album only when an action is chosen.
function X.track_has_album(p)
    local key=album_path_key(p)
    if X.records_by_key then
        local rec=X.records_by_key[key]
        return rec~=nil and rec.kind=='Music'
    end
    if X.media_kind(p,key)~='Music' then return false end
    if (X.library.server_media or {})[p] then return true end
    if (X.library.media and X.library.media[key]) or (X.library.added and X.library.added[key]) then return true end
    for _,file in ipairs(X.library.files) do if file==p then return true end end
    for _,file in ipairs(X.library.files) do if X.key(file)==key then return true end end
    return false
end

function X.library_album_for_track(p)
    X.index_records()
    local record=X.records_by_key and X.records_by_key[album_path_key(p)]
    if not record or record.kind~='Music' then return nil end
    return {title=record.album,album_key=record.album_key,art_key='album:'..record.album_key,members=record.album_members}
end
local function present_location(p,title)
    return (X.soulseek_cache_label and X.soulseek_cache_label(p,title)) or p
end
function X.library_root_actions(root)
    local location=present_location(root)
    local function return_to_library(fn)
        return function()
            if mode=='library-actions' then X.ui_back() end
            fn()
        end
    end
    local rows={
        {title='Browse folder',sub=location,fn=return_to_library(function() X.route('folders',root) end)},
        {title='Open folder on disk',sub=location,fn=return_to_library(function() X.open_folder(root) end)},
        {title='Rescan this root',sub=location,fn=return_to_library(function() X.scan(root) end)},
    }
    if X.share_selection then
        rows[#rows+1]={title='Share folder',sub='Review media in this folder and its subfolders',fn=function() X.share_selection({root},true) end}
    end
    if X.soulseek_share_folder then
        rows[#rows+1]={title='Share on Soulseek',sub=location,fn=function() X.soulseek_share_folder(root) end}
    end
    if prefs.library_read_tags~='no' then
        rows[#rows+1]={title='Refresh metadata',sub=location,fn=return_to_library(function()
            local files={}
            for _,p in ipairs(X.library.files) do if X.inside(p,root) then files[#files+1]=p end end
            X.reload_files(files,true)
        end)}
    end
    if location~=root and X.clipboard_write then
        rows[#rows+1]={title='Copy folder path',sub='',fn=function() X.clipboard_write(root) end}
    end
    rows[#rows+1]={title='Remove root from index',sub='Media files are kept',
        fn=return_to_library(function() X.route('remove',root) end),value='Remove...'}
    return rows
end

function X.queue_library_track(file)
    if X.jam_queue_tracks and X.jam_queue_tracks({file}) then return end
    mp.commandv('loadfile',file,'append')
    toast('Added to queue')
end

function X.context_rows(popup_mode)
    local r=X.context;if not r then return {} end
    local source=r.path or r.source
    local remote=source and X.media_server_is_uri and X.media_server_is_uri(source)
    local rows={}
    local function action(title,sub,fn,value) rows[#rows+1]={title=title,sub=sub,fn=fn,value=value or ''} end
    if r.folder_path then
        local root=X.key(r.folder_path)
        for _,folder in ipairs(X.library.roots) do
            if X.key(folder)==root then
                rows=X.library_root_actions(folder)
                if not popup_mode then action('Back to library','Restore your browsing position',X.ui_back) end
                return rows
            end
        end
    end
    if r.path then
        action('Play','',function() X.play(r.path) end)
        action('Add to queue','Append without replacing the current playlist',function() X.queue_library_track(r.path) end)
        if X.media_kind(r.path)=='Music' and r.artist and r.album then
            if not X.browser.album and X.track_has_album(r.path) then
                action('Open album',r.album,function()
                    local page=mode
                    X.index_records(function()
                        if mode~=page or X.context~=r then return end
                        local album=X.library_album_for_track(r.path)
                        if album then X.open_track_album(album.album_key) end
                    end)
                end)
            end
            local function queue_album(play)
                X.index_records(function()
                    local album=X.library_album_for_track(r.path)
                    X.collection_queue(album or {art_key='album:'..r.album,members={r.path}},play)
                end)
            end
            action('Play album',r.artist..' / '..r.album,function() queue_album(true) end)
            action('Queue album',r.artist..' / '..r.album,function() queue_album(false) end)
            if not remote and X.tag_editor_open_album and X.tag_editor_available(r.path) and X.track_has_album(r.path) then
                action(X.language_text('アルバムタグを編集','Edit album tags'),r.album,function()
                    local page=mode
                    X.index_records(function()
                        if mode~=page or X.context~=r then return end
                        local album=X.library_album_for_track(r.path)
                        if album then X.tag_editor_open_album(album.members,album.title) end
                    end)
                end)
            end
        end
        if remote and (X.library.server_media or {})[r.path] then
            action('Remove from library','Keep the original media on the server',function() X.media_server_library_remove(r.path) end)
        end
        action('Favorite','Toggle favorite status',function() X.favorite(r.path) end,X.library.favorites[X.key(r.path)] and 'ON' or 'OFF')
        action('Mark watched','Store completion without changing the media file',function()
            local p=X.progress(r.path);X.library.progress[X.key(r.path)]={pos=p.pos or 0,duration=p.duration or 0,completed=true,updated=os.time()};X.progress_dirty=true;X.progress_rev=(X.progress_rev or 0)+1;X.save_progress();X.invalidate()
        end)
        action('Mark unwatched','Reset saved library progress',function()
            X.library.progress[X.key(r.path)]={pos=0,duration=0,completed=false,updated=os.time()};X.progress_dirty=true;X.progress_rev=(X.progress_rev or 0)+1;X.save_progress();X.invalidate()
        end)
        if not remote and X.tag_editor_action then
            local entry=X.tag_editor_action(r.path,function() return X.context==r end)
            if entry then action(entry.title,entry.sub,entry.fn) end
        end
        action('Edit organization','Title, media type, series, season, episode, artist and album',function() set_mode('metadata-edit') end)
    else
        local is_album=r.art_key and r.art_key:match('^album:')
        if r.folder_path then
            action('Browse folder','',function()
                if mode=='library-actions' then X.ui_back() end
                r.fn()
            end)
        else
            action(is_album and 'Open album' or 'Open collection','',function() X.open_library();r.fn() end)
        end
        action(is_album and 'Play album' or 'Play collection','',function() X.collection_queue(r,true) end)
        action(is_album and 'Queue album' or 'Queue collection','',function() X.collection_queue(r,false) end)
        if is_album and not remote and r.members and r.members[1] and X.tag_editor_open_album
            and X.tag_editor_available(r.members[1]) then
            action(X.language_text('アルバムタグを編集','Edit album tags'),r.title,function()
                if X.context==r then X.tag_editor_open_album(r.members,r.title) end
            end)
        end
    end
    if r.folder_path and not remote and X.share_selection then
        action('Share folder','Review media in this folder and its subfolders',function() X.share_selection({r.folder_path},true) end)
        if X.soulseek_share_folder then
            action('Share on Soulseek',present_location(r.folder_path),function() X.soulseek_share_folder(r.folder_path) end)
        end
    elseif not remote and (r.path or r.members) and X.share_selection then
        action(r.members and 'Share collection' or 'Share file','Send original media by private invite',function()
            X.share_selection(r.members or {r.path})
        end)
    end
    if r.path or r.members then
        action('Add to playlist…','',function() X.pick_playlist(r.members or {r.path}) end)
    end
    if r.members and r.art_key and not r.art_key:match('^folder:') then
        action('Edit collection grouping','',function() X.rename_collection(r) end)
    end
    if not remote and (r.path or r.members) then
        action(r.members and 'Reload collection' or 'Reload file','Reload tags and artwork for this selection',function() X.reload_files(r.members or {r.path},true) end)
    end
    if r.path and not remote then
        action(X.reload_marks[X.key(r.path)] and 'Unmark file' or 'Mark for reload','',function()
            X.toggle_reload_mark(r.path)
            if mode=='library-actions' then X.ui_back() end
        end)
    end
    if X.mark_count>0 then
        action('Reload marked files','',X.reload_marked,tostring(X.mark_count))
        action('Clear selection','',function()
            X.clear_marks()
            if mode=='library-actions' then X.ui_back() end
        end)
    end
    if r.thumb and r.thumb.library_preview and X.media_kind(r.thumb.path)~='Music' then
        action('Regenerate preview','Pick a fresh random non-black frame from the video',function() X.regenerate_library_preview(r) end)
    end
    local reveal_target=r.folder_path or r.path or r.source or (r.members and r.members[1])
    if not remote and reveal_target and reveal_target~='' then
        local location=present_location(reveal_target,r.title)
        if r.folder_path then
            action('Open folder on disk',location,function() X.open_folder(reveal_target) end)
        else
            action('Open in folder',location,function() X.reveal_in_folder(reveal_target) end)
        end
        if location~=reveal_target and X.clipboard_write then
            action(r.folder_path and 'Copy folder path' or 'Copy file path','',function() X.clipboard_write(reveal_target) end)
        end
    end
    action('Choose cover','Use a local JPG, PNG or supported image',function() X.choose_cover(r.art_key or X.key(r.path or r.source)) end)
    action('Reset cover','Use automatic artwork again',function() X.library.artwork[r.art_key or X.key(r.path or r.source)]=nil;X.cover_cache={};X.thumb_paths={};X.save_library();X.invalidate() end)
    if not popup_mode then action('Back to library','Restore your browsing position',X.ui_back) end
    return rows
end
function X.organization_rows()
    local r=X.context;if not r or not r.path then return {} end
    local key=X.key(r.path);local o=X.library.overrides[key] or {}
    local rows={}
    for _,spec in ipairs({{'title','Title'},{'kind','Type: Auto, Movies, Series or Music'},{'series','Series'},{'season','Season number'},{'episode','Episode number'},{'artist','Artist'},{'album','Album'},{'year','Year'},{'track','Track number'}}) do local field,label=spec[1],spec[2]
        rows[#rows+1]={title=label,sub=tostring(o[field] or ''),value='Edit',fn=function()
            X.text_input(X.ui_text(label),tostring(o[field] or ''),function(value)
                if field=='kind' and value~='' and not ({Auto=true,Movies=true,Series=true,Music=true})[value] then toast('Use Auto, Movies, Series or Music');return end
                if field=='season' or field=='episode' or field=='track' then
                    if value~='' and (not tonumber(value) or tonumber(value)<0) then toast('Enter a non-negative number');return end
                    value=value~='' and math.floor(tonumber(value)) or nil
                end
                X.library.overrides[key]=X.library.overrides[key] or {}
                X.library.overrides[key][field]=value~='' and value or nil
                o=X.library.overrides[key];X.save_library();X.invalidate()
            end)
        end}
    end
    rows[#rows+1]={title='Reset manual organization',sub='Keep the file and return to automatic grouping',value='Reset',fn=function() X.library.overrides[key]=nil;X.save_library();X.invalidate() end}
    return rows
end
-- mpv 0.37 takes an options map where newer versions take a queue index.
-- Probe once on the first insertion, without testing commands on the live queue.
local indexed_load
local function insert_album_track(path,at)
    if indexed_load==nil then
        indexed_load=false
        for _,cmd in ipairs(mp.get_property_native('command-list') or {}) do
            if cmd.name=='loadfile' then
                indexed_load=cmd.args and cmd.args[3] and cmd.args[3].name=='index' or false
                break
            end
        end
    end
    if indexed_load then return mp.commandv('loadfile',path,'insert-at',tostring(at)) end
    if not mp.commandv('loadfile',path,'append') then return false end
    local tail=mp.get_property_number('playlist-count',0)-1
    if tail==at then return true end
    return mp.commandv('playlist-move',tostring(tail),tostring(at))
end

function X.collection_queue(row,play)
    local requested=perf and play and mp.get_time()
    local members={}
    local album=row.art_key and row.art_key:match('^album:')
    for _,p in ipairs(row.members or {}) do
        local tags=X.tags(p)
        if album then
            members[#members+1]=X.album_sort_key({path=p,track=tags.track,disc=tags.disc})
        else
            local _,episode,season=X.metadata(p)
            members[#members+1]={path=p,season=season or 0,episode=episode or 0,key=X.natural(tags.title)}
        end
    end
    table.sort(members,album and X.album_track_less or function(a,b)
        if a.season~=b.season then return a.season<b.season end
        if a.episode~=b.episode then return a.episode<b.episode end
        if a.key~=b.key then return a.key<b.key end
        return a.path<b.path
    end)
    if X.jam_queue_tracks and (not play or X.jam_music_media and X.jam_music_media()) then
        local files={}
        for i,item in ipairs(members) do files[i]=item.path end
        if X.jam_queue_tracks(files,play) then return end
    end
    if requested and #members>0 then perf.requested=requested end
    -- Expand around the live playlist entry, keeping its decoder and ID intact.
    if album and not play and mp.get_property_native then
        local pos=mp.get_property_number('playlist-pos',-1)+1
        local list=mp.get_property_native('playlist') or {}
        local keys={}
        local function matches(i,j)
            if not (list[i] and list[i].filename and members[j]) then return false end
            keys[i]=keys[i] or album_path_key(list[i].filename)
            return keys[i]==album_path_key(members[j].path)
        end
        for index in ipairs(members) do
            if matches(pos,index) then
                local first,last=index,index
                while matches(pos+first-index-1,first-1) do first=first-1 end
                while matches(pos+last-index+1,last+1) do last=last+1 end
                local start=pos+first-index-1
                local function insert(i)
                    return insert_album_track(members[i].path,start+i-1)
                end
                for i=1,first-1 do if not insert(i) then return toast('Could not queue album') end end
                for i=last+1,#members do if not insert(i) then return toast('Could not queue album') end end
                toast('Album added to queue')
                return
            end
        end
    end
    for i,item in ipairs(members) do
        if play and i==1 then X.play(item.path,true) else mp.commandv('loadfile',item.path,'append') end
    end
    toast(play and (album and 'Playing album' or 'Playing collection') or (album and 'Album added to queue' or 'Collection added to queue'))
end
function X.rename_collection(row)
    local kind=(row.art_key or ''):match('^([^:]+):')
    local field=({series='series',season='season',artist='artist',album='album'})[kind]
    if not field then return end
    local initial=row.title
    if field=='season' and row.members and row.members[1] then local _,_,season=X.metadata(row.members[1]);initial=tostring(season) end
    X.text_input(X.ui_text('Collection')..' / '..X.ui_text(field:sub(1,1):upper()..field:sub(2)),initial,function(value)
        if value=='' then return end
        if field=='season' then value=tonumber(value);if not value or value<0 then toast('Enter a non-negative season number');return end;value=math.floor(value) end
        for _,p in ipairs(row.members or {}) do local key=X.key(p);X.library.overrides[key]=X.library.overrides[key] or {};X.library.overrides[key][field]=value end
        X.save_library();X.invalidate();toast('Collection organization updated')
    end)
end
function X.choose_cover(key)
    X.file_dialog('Open cover','Images|*.jpg;*.jpeg;*.png;*.bmp;*.gif|All files|*.*',false,function(file)
        if file then X.library.artwork[key]=file;X.cover_cache={};X.thumb_paths={};X.save_library();X.invalidate();toast('Cover updated') end
    end)
end
local cleanup_job
function X.cleanup_review()
    local files=X.library.files or {}
    if #files<=256 or not mp.add_timeout then
        local missing={}
        for _,p in ipairs(files) do if not utils.file_info(p) then missing[#missing+1]=p end end
        X.cleanup_missing=missing;set_mode('cleanup')
        return
    end
    local job={index=1,missing={}}
    cleanup_job=job
    toast(X.language_text('ライブラリを確認中…','Checking library files…'))
    local function step()
        if cleanup_job~=job or X.quitting then return end
        local stop=mp.get_time()+.004
        while job.index<=#files do
            local p=files[job.index];job.index=job.index+1
            if not utils.file_info(p) then job.missing[#job.missing+1]=p end
            if job.index%16==0 and mp.get_time()>=stop then
                mp.add_timeout(0,step);return
            end
        end
        cleanup_job=nil
        X.cleanup_missing=job.missing;set_mode('cleanup')
    end
    mp.add_timeout(0,step)
end
function X.cleanup_rows()
    local n=#(X.cleanup_missing or {})
    return {
        {title='Keep current index',sub=n..' '..X.ui_text('entries currently unavailable; disconnected drives can appear missing'),value='Cancel',fn=X.open_library},
        {title='Remove these entries from index',sub='Media files, favorites and saved progress are kept',value=tostring(n),fn=function()
            local missing={};for _,p in ipairs(X.cleanup_missing or {}) do missing[X.key(p)]=true end
            local files={};for _,p in ipairs(X.library.files) do if not missing[X.key(p)] then files[#files+1]=p end end
            X.library.files=files;X.save_library();X.open_library();X.invalidate();toast('Unavailable entries removed from index')
        end}
    }
end

function X.library_popup_columns(count)
    return count>=5 and W>=420 and 2 or 1
end
function X.draw_library_popup()
    local popup=X.library_popup;if not popup then return end
    local rows=popup.rows or {};if #rows==0 then X.library_popup=nil;return end
    local cols=X.library_popup_columns(#rows)
    local grid_rows=math.ceil(#rows/cols)
    local w=math.min(cols==2 and 372 or 260,W-24)
    local pitch=cols==2 and 24 or 28
    local header_h=30
    local h=header_h+grid_rows*pitch+6
    local min_x=(X.library_geometry and X.library_geometry.x) or 14
    local py=popup.y-shift
    local x,y=X.layout.anchor(popup.x-16,py+6,w,h,py-6,math.min(min_x,W-w-14),14,W-14,H-14)
    X.popup_image_bounds={x-1,y-1+shift,x+w+3,y+h+4+shift}
    rect(x+3,y+4,w,h,C.black,'38')
    rect(x-1,y-1,w+2,h+2,C.black,'24')
    rect(x,y,w,h,C.edge)
    rect(x+1,y+1,w-2,h-2,C.deep)
    grad(x+1,y+1,w-2,header_h-2,mix(C.chrome,C.panel,.48),C.deep)
    X.optical_sheen(x+1,y+1,w-2,header_h-2,.7)
    rect(x+1,y+1,w-2,1,mix(C.edge,C.pearl,.28))
    rect(x+1,y+header_h-1,w-2,1,C.line)
    X.label(x+12,y+7,X.context and X.context.title or X.ui_text('Media actions'),11,C.pearl,7,'KAIRO_MEDIA_EN',{x+8,y+2,x+w-10,y+header_h-2},true,true)
    hits={}
    local col_w=math.floor(X.layout.span(w-8,cols,4))
    for i,r in ipairs(rows) do
        local col=(i-1)%cols
        local row_i=math.floor((i-1)/cols)
        local bx=x+4+col*(col_w+4)
        local by=y+header_h+2+row_i*pitch
        local id='context-'..i
        local hot=hover_id==id or (input_mode=='keyboard' and (popup.sel or 1)==i)
        if hot then
            X.row_surface(bx,by,col_w,pitch-2,mix(C.chrome,C.lcd,.48),mix(C.panel,C.jade,.28))
        end
        local fg=hot and X.legible(mix(C.chrome,C.lcd,.42)) or C.pearl
        X.label(bx+10,by+math.floor((pitch-2)/2),X.ui_text(r.title),11,fg,4,EN,{bx+8,by,bx+col_w-8,by+pitch-2},false,true)
        hit(id,bx,by,col_w,pitch-2,function()
            X.library_popup=nil;dirty=true;r.fn()
        end)
    end
    hit('context-dismiss',0,-shift,W,H,function() X.library_popup=nil;dirty=true end)
end
