function X.context_open(target_row,px,py)
    local rows=X.library_rows()
    local row=target_row or rows[sel]
    if not row or not (row.path or row.members) then toast('Select media or a collection first');return end
    X.context=row
    if px and py and mode=='library' then
        X.library_popup={x=px,y=py,sel=1,rows=X.context_rows(true)}
        hover_id=nil;dirty=true;X.wake()
        return
    end
    set_mode('library-actions')
end
function X.reveal_in_folder(p)
    if type(p)~='string' or p=='' then return end
    local is_win=package.config:sub(1,1)=='\\'
    local info=utils.file_info(p)
    if is_win then
        local unc=p:match('^\\\\') or p:match('^//')
        local target=p:gsub('/','\\'):gsub('\\+','\\'):gsub('\\+$','')
        if unc then target='\\'..target end
        if target:match('^[A-Za-z]:$') then target=target..'\\' end
        local args=(info and not info.is_dir) and {'explorer.exe','/select,',target} or {'explorer.exe',target}
        mp.command_native_async({name='subprocess',args=args,playback_only=false},function() end)
    else
        local dir=(info and info.is_dir) and p or X.dirname(p)
        mp.command_native_async({name='subprocess',args={'xdg-open',dir},playback_only=false},function() end)
    end
end
function X.context_rows(popup_mode)
    local r=X.context;if not r then return {} end
    local rows={}
    local function action(title,sub,fn,value) rows[#rows+1]={title=title,sub=sub,fn=fn,value=value or ''} end
    if r.path then
        action('Play',r.path,function() X.play(r.path) end)
        action('Add to queue','Append without replacing the current playlist',function() mp.commandv('loadfile',r.path,'append');toast('Added to queue') end)
        if X.media_kind(r.path)=='Music' and r.artist and r.album then
            action('Play album',r.artist..' / '..r.album,function()
                local members={}
                for _,rec in ipairs(X.index_records()) do
                    if rec.kind=='Music' and rec.artist==r.artist and rec.album==r.album then members[#members+1]=rec.path end
                end
                if #members>0 then X.collection_queue({art_key='album:'..r.artist..'\n'..r.album,members=members},true) else X.play(r.path) end
            end)
            action('Queue album',r.artist..' / '..r.album,function()
                local members={}
                for _,rec in ipairs(X.index_records()) do
                    if rec.kind=='Music' and rec.artist==r.artist and rec.album==r.album then members[#members+1]=rec.path end
                end
                if #members>0 then X.collection_queue({art_key='album:'..r.artist..'\n'..r.album,members=members},false) end
            end)
        end
        action('Favorite','Toggle favorite status',function() X.favorite(r.path) end,X.library.favorites[X.key(r.path)] and 'ON' or 'OFF')
        action('Mark watched','Store completion without changing the media file',function()
            local p=X.progress(r.path);X.library.progress[X.key(r.path)]={pos=p.pos or 0,duration=p.duration or 0,completed=true,updated=os.time()};X.progress_dirty=true;X.save_progress();X.invalidate()
        end)
        action('Mark unwatched','Reset saved library progress',function()
            X.library.progress[X.key(r.path)]={pos=0,duration=0,completed=false,updated=os.time()};X.progress_dirty=true;X.save_progress();X.invalidate()
        end)
        action('Edit organization','Title, media type, series, season, episode, artist and album',function() set_mode('metadata-edit') end,'>')
    else
        local is_album=r.art_key and r.art_key:match('^album:')
        action(is_album and 'Open album' or 'Open collection',r.title,function() X.open_library();r.fn() end)
        action(is_album and 'Play album' or 'Play collection',r.title,function() X.collection_queue(r,true) end)
        action(is_album and 'Queue album' or 'Queue collection',r.title,function() X.collection_queue(r,false) end)
        if r.art_key and not r.art_key:match('^folder:') then action('Edit collection grouping','Apply a name or season override to its indexed members',function() X.rename_collection(r) end) end
    end
    if r.thumb and r.thumb.library_preview and X.media_kind(r.thumb.path)~='Music' then
        action('Regenerate preview','Pick a fresh random non-black frame from the video',function() X.regenerate_library_preview(r) end)
    end
    local reveal_target=r.path or r.source or (r.members and r.members[1])
    if reveal_target and reveal_target~='' then
        action('Open in folder',reveal_target,function() X.reveal_in_folder(reveal_target) end)
    end
    action('Choose cover','Use a local JPG, PNG or supported image',function() X.choose_cover(r.art_key or X.key(r.path or r.source)) end)
    action('Reset cover','Use automatic artwork again',function() X.library.artwork[r.art_key or X.key(r.path or r.source)]=nil;X.cover_cache={};X.thumb_paths={};X.save_library();X.invalidate() end)
    if not popup_mode then action('Back to library','Restore your browsing position',X.open_library) end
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
function X.collection_queue(row,play)
    local members={}
    for _,p in ipairs(row.members or {}) do
        local tags=X.tags(p)
        local _,episode,season=X.metadata(p)
        members[#members+1]={path=p,track=tags.track or 0,season=season or 0,episode=episode or 0,key=X.natural(tags.title)}
    end
    local album=row.art_key and row.art_key:match('^album:')
    table.sort(members,function(a,b)
        if album and a.track~=b.track then return a.track<b.track end
        if not album and a.season~=b.season then return a.season<b.season end
        if not album and a.episode~=b.episode then return a.episode<b.episode end
        if a.key~=b.key then return a.key<b.key end
        return a.path<b.path
    end)
    for i,item in ipairs(members) do
        if play and i==1 then X.play(item.path) else mp.commandv('loadfile',item.path,'append') end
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
function X.cleanup_review()
    local missing={}
    for _,p in ipairs(X.library.files) do if not utils.file_info(p) then missing[#missing+1]=p end end
    X.cleanup_missing=missing;set_mode('cleanup')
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

function X.draw_library_popup()
    local popup=X.library_popup;if not popup then return end
    local rows=popup.rows or {};if #rows==0 then X.library_popup=nil;return end
    local cols=(#rows>=5 and W>=420) and 2 or 1
    local grid_rows=math.ceil(#rows/cols)
    local w=math.min(cols==2 and 372 or 260,W-24)
    local pitch=cols==2 and 24 or 28
    local header_h=30
    local h=header_h+grid_rows*pitch+6
    local min_x=(X.library_geometry and X.library_geometry.x) or 14
    local x=clamp(popup.x-16,min_x,math.max(min_x,W-w-14))
    local py=popup.y-shift
    local y=(py+6+h<=H-14) and (py+6) or clamp(py-h-6,14,math.max(14,H-h-14))
    rect(x+3,y+4,w,h,C.black,'38')
    rect(x-1,y-1,w+2,h+2,C.black,'24')
    rect(x,y,w,h,C.edge)
    rect(x+1,y+1,w-2,h-2,C.deep)
    grad(x+1,y+1,w-2,header_h-2,mix(C.chrome,C.panel,.48),C.deep)
    X.optical_sheen(x+1,y+1,w-2,header_h-2,.7)
    rect(x+1,y+1,w-2,1,mix(C.edge,C.pearl,.28))
    rect(x+1,y+header_h-1,w-2,1,C.line)
    txt(x+12,y+7,X.context and X.context.title or 'Media actions',11,C.pearl,7,'KAIRO_MEDIA_EN',{x+8,y+2,x+w-10,y+header_h-2},true,true)
    hits={}
    local col_w=math.floor((w-8-(cols-1)*4)/cols)
    for i,r in ipairs(rows) do
        local col=(i-1)%cols
        local row_i=math.floor((i-1)/cols)
        local bx=x+4+col*(col_w+4)
        local by=y+header_h+2+row_i*pitch
        local id='context-'..i
        local hot=hover_id==id or (input_mode=='keyboard' and (popup.sel or 1)==i)
        if hot then
            grad(bx,by,col_w,pitch-2,mix(C.chrome,C.lcd,.48),mix(C.panel,C.jade,.28))
            rect(bx,by,2,pitch-2,C.jade)
        end
        local fg=hot and X.legible(mix(C.chrome,C.lcd,.42)) or C.pearl
        txt(bx+10,by+math.floor((pitch-2)/2),X.ui_text(r.title),11,fg,4,EN,{bx+8,by,bx+col_w-8,by+pitch-2},false,true)
        hit(id,bx,by,col_w,pitch-2,function()
            X.library_popup=nil;dirty=true;r.fn()
        end)
    end
    hit('context-dismiss',0,-shift,W,H,function() X.library_popup=nil;dirty=true end)
    local keep={}
    for _,t in ipairs(X.thumbs) do
        if t.x+t.w<=x or t.x>=x+w or t.y+t.h<=y+shift or t.y>=y+shift+h then keep[#keep+1]=t end
    end
    X.thumbs=keep
end
