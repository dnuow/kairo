X.nav={{'All media','all'},{'Series','series'},{'Movies','movies'},{'Music','music'},{'Favorites','favorites'},{'Folders','folders'},{'Media servers','servers'},{'Continue','progress'},{'Artists','artists'},{'Albums','albums'},{'Recently added','added'},{'Search','search'},{'Manage library','manage'}}
X.nav_offset=0
if rawget(X,'library') then
    for _,key in ipairs({'added','overrides','artwork','media'}) do if type(X.library[key])~='table' then X.library[key]={} end end
end
function X.ensure_library()
    for _,key in ipairs({'roots','files','favorites','progress','added','overrides','artwork','media'}) do if type(X.library[key])~='table' then X.library[key]={} end end
end
function X.catalog_files()
    local files=X.library.files
    local remote=X.library.server_media
    if not remote or not next(remote) then return files end
    if X.catalog_paths and X.catalog_local_paths==files then return X.catalog_paths end
    local paths={}
    for i,value in ipairs(files) do paths[i]=value end
    for uri in pairs(remote) do paths[#paths+1]=uri end
    X.catalog_paths,X.catalog_local_paths=paths,files
    return paths
end
function X.nav_index(view)
    for i,v in ipairs(X.nav) do if v[2]==view then return i end end
    return 1
end
function X.music_layout_available()
    local v=X.browser.view
    return not X.browser.album and (v=='music' or v=='albums' or v=='artists')
end
function X.library_layout()
    if X.browser.view=='folders' then
        local rows=X.cache or (X.refresh_rows and X.refresh_rows.rows)
        if (not X.browser.folder and #(X.library.roots or {})>0) or (rows and rows.folders_only) then return 'Details' end
    end
    if prefs.library_layout=='Cover flow' and not X.music_layout_available() then return 'Cards' end
    return prefs.library_layout
end
function X.coverflow_view()
    return X.library_layout()=='Cover flow'
end
function X.card_view()
    local v=X.browser.view
    local layout=X.library_layout()
    return not X.browser.album and (layout=='Cards' or layout=='Gallery' or layout=='Tiles') and v~='manage' and v~='remove' and v~='root' and v~='servers'
end
local audio_extensions=X.audio_extensions
function X.queue_track_title(entry)
    local filename=entry.filename or ''
    local cd=X.cd_tags and X.cd_tags(filename)
    if cd then return cd.title end
    local remote=X.media_server_metadata and X.media_server_metadata(filename)
    if remote then return entry.title or remote.title end
    local shared=X.jam_shared_title and X.jam_shared_title(filename)
    if shared then return shared end
    local title=entry.title
    local basename=X.basename(filename)
    local ext=basename:lower():match('%.([^%.]+)$')
    if filename:match('^%a[%w+.-]*://') or not audio_extensions[ext or ''] then
        return type(title)=='string' and title~='' and title or basename
    end
    local stem=X.title(filename)
    if type(title)=='string' and title:match('%S') and title~=filename and title~=basename and title~=stem then
        return title
    end
    local key=X.key(absolute(filename))
    local override=X.library.overrides[key]
    local tags=X.library.media[key]
    if override and type(override.title)=='string' and override.title:match('%S') then return override.title end
    if tags and type(tags.title)=='string' and tags.title:match('%S') then return tags.title end
    local stripped=stem:match('^%s*%d%d%s*[-._]+%s*(%S.*)$') or stem:match('^%s*0%d%s+(%S.*)$')
    return stripped or stem
end

local function episode_metadata(pathname, title, filename_title, folder)
    local group,episode=X.series(pathname,filename_title,folder)
    local season=tonumber(filename_title:match('[Ss](%d+)[Ee]%d+'))
    local folder_season=tonumber(folder:match('^[Ss]eason%s*(%d+)') or folder:match('^[Ss](%d+)$') or folder:match('シーズン%s*(%d+)'))
    if folder_season then group=X.basename(X.dirname(X.dirname(pathname))) end
    if not episode and title~=filename_title then
        local tag_group,tag_episode=X.series(pathname,title,folder)
        episode=tag_episode
        if not folder_season then group=tag_group end
        season=season or tonumber(title:match('[Ss](%d+)[Ee]%d+'))
    end
    return group,episode,season or folder_season,folder_season
end
function X.media_kind(p,key)
    local remote=X.media_server_metadata and X.media_server_metadata(p)
    if remote then return remote.kind=='audio' and 'Music' or 'Movies' end
    key=key or X.key(p)
    local o=X.library.overrides[key]
    if o and o.kind and o.kind~='Auto' then return o.kind end
    if X.records_by_key and X.records_source==X.library.files and X.records_rev==(X.index_rev or 0) then
        local rec=X.records_by_key[key]
        if rec and rec.kind then return rec.kind end
    end
    local ext=p:lower():match('%.([^%.\\/]+)$') or ''
    if audio_extensions[ext] then return 'Music' end
    local _,ep=X.metadata(p,key)
    local folder=X.basename(X.dirname(p))
    return (ep or (o and o.series and o.series~='') or folder:match('^[Ss]eason%s*%d+') or folder:match('^[Ss]%d+$')) and 'Series' or 'Movies'
end
function X.metadata(p,key)
    local o=X.library.overrides[key or X.key(p)]
    local stem=X.title(p)
    local title=(o and o.title) or stem
    local group,ep,season=episode_metadata(p,title,stem,X.basename(X.dirname(p)))
    return (o and o.series and o.series~='') and o.series or group,tonumber(o and o.episode) or ep,tonumber(o and o.season) or season or 1
end
function X.album_number(value)
    if type(value)=='table' then value=value[1] end
    if type(value)=='string' then
        value=value:match('^%s*(%d+)%s*$') or value:match('^%s*(%d+)%s*/%s*%d+%s*$')
    end
    local number=tonumber(value)
    return number and number>0 and number<math.huge and number==math.floor(number) and number or nil
end

local function disc_folder(folder)
    folder=folder:lower()
    return X.album_number(folder:match('^cd[%s._%-]*(%d+)$')
        or folder:match('^disc[%s._%-]*(%d+)$') or folder:match('^disk[%s._%-]*(%d+)$'))
end

function X.album_sort_key(row)
    local remote=(X.library.server_media or {})[row.path]
    row.album_filename=X.natural(remote and remote.title or X.basename(row.path))
    row.album_path=X.natural(row.path)
    return row
end

function X.album_track_less(a,b)
    local ad,bd=a.disc or 1,b.disc or 1
    if ad~=bd then return ad<bd end
    local at,bt=a.track>0 and a.track or math.huge,b.track>0 and b.track or math.huge
    if at~=bt then return at<bt end
    if a.album_filename~=b.album_filename then return a.album_filename<b.album_filename end
    if a.album_path~=b.album_path then return a.album_path<b.album_path end
    return a.path<b.path
end

function X.tags(p,key)
    local remote=X.media_server_metadata and X.media_server_metadata(p)
    if remote then return {title=remote.title,artist=remote.artist or 'Unknown artist',
        album=remote.album or ((X.library.server_media or {})[p] or {}).folder or 'Unknown album',year='',track=remote.track or 0,disc=remote.disc} end
    if not key then X.ensure_library();key=X.key(p) end
    local rec=X.records_by_key and X.records_by_key[key]
    if rec and X.records_rev==(X.index_rev or 0) then
        return {title=rec.title,artist=rec.artist,album=rec.album,year=rec.year,track=rec.track,disc=rec.disc}
    end
    local m=X.library.media[key] or {}
    local o=X.library.overrides[key] or {}
    return {
        title=o.title and o.title~='' and o.title or m.title or X.title(p),
        artist=o.artist and o.artist~='' and o.artist or m.artist or 'Unknown artist',
        album=o.album and o.album~='' and o.album or m.album or X.basename(X.dirname(p)),
        year=o.year or m.year or '',
        track=X.album_number(o.track) or X.album_number(m.track) or 0,
        disc=X.album_number(o.disc) or X.album_number(m.disc) or disc_folder(X.basename(X.dirname(p)))
    }
end
local playback_tags_timer
function X.flush_playback_tags()
    if playback_tags_timer then playback_tags_timer:kill();playback_tags_timer=nil end
    if not X.playback_tags_dirty then return end
    if X.quitting and X.save_pending_tags and X.save_pending_tags() then
        X.playback_tags_dirty=false
        return
    end
    X.save_library(true)
end

function X.remember_tags()
    if X.jam_shared_title and X.jam_shared_title(gp('path')) then return end
    local p=gp('path');if not p or p:match('^%a[%w+.-]*://') then return end
    p=absolute(p)
    local raw=mp.get_property_native('metadata') or {};local tags={}
    for k,v in pairs(raw) do tags[tostring(k):lower()]=v end
    if X.tag_editor_merge_tags then X.tag_editor_merge_tags(p,tags) end
    local artist=tags.artist or tags.album_artist or tags.albumartist
    if type(artist)=='table' then artist=table.concat(artist,', ') end
    local key=X.key(p)
    local cached=X.library.media[key] or {}
    local changed,index_changed=false,false
    local function remember_tag(k,v)
        if v~=nil and v~='' and cached[k]~=v then
            cached[k]=v;changed=true
            if k~='has_art' then index_changed=true end
        end
    end
    for k,v in pairs({title=tags.title,artist=artist,album=tags.album,year=tags.date or tags.year,track=X.album_number(tags.track) or X.album_number(tags.tracknumber),disc=X.album_number(tags.disc) or X.album_number(tags.discnumber) or X.album_number(tags.partofset)}) do
        remember_tag(k,v)
    end
    if X.audio_only then
        local has_art=false
        for _,track in ipairs(mp.get_property_native('track-list') or {}) do
            if track.type=='video' and not track.external and (track.image or track.albumart) then has_art=true;break end
        end
        remember_tag('has_art',has_art)
    end
    if not X.library.added[key] then X.library.added[key]=os.time();changed=true;index_changed=true end
    if not changed then return end
    X.library.media[key]=cached
    -- Patch an existing record in place when album grouping is unchanged;
    -- only rebuild the full index if album/artist membership changed.
    if index_changed then
        local existing=X.records_by_key and X.records_by_key[key]
        if existing and (cached.album or '')==(existing.album or '') and (cached.artist or '')==(existing.artist or '') then
            if cached.title and cached.title~='' then existing.title=cached.title end
            if cached.year then existing.year=cached.year end
            if cached.track then existing.track=cached.track end
            if cached.disc then existing.disc=cached.disc end
            existing.added=X.library.added[key] or existing.added
            existing.hay=nil;existing.search_hay=nil;existing.reading=nil
        else
            X.bump_index()
        end
    else X.cover_results={} end
    X.invalidate()
    X.pending_tags=X.pending_tags or {}
    X.pending_tags[key]=true
    X.playback_tags_dirty=true
    if playback_tags_timer then playback_tags_timer:kill() end
    playback_tags_timer=mp.add_timeout(2,X.flush_playback_tags)
end
local function guest_music_view()
    local view=X.browser.view
    return (view=='music' or view=='albums' or view=='artists') and X.jam_music_media and X.jam_music_media()
end
function X.library_active_filter()
    if X.browser.album and X.browser.full_album then return 'All' end
    local filter=prefs.library_filter or 'All'
    if filter=='Video' and guest_music_view() then return 'All' end
    return filter
end
function X.filter_cycle()
    local values={'All','Video','Music','Local files','Media servers','Unwatched','In progress','Watched'}
    if guest_music_view() then table.remove(values,2) end
    local active=X.library_active_filter()
    X.browser.full_album=nil
    local index=1;for i,v in ipairs(values) do if v==active then index=i end end
    prefs.library_filter=values[index%#values+1];sel=1;offset=0;save_prefs();X.invalidate()
end

-- The full catalog and cold Search resolve the same titles and grouping
-- metadata. Cold Search does not need disc numbers or album member lists.
local function record_fields(p,key,previous)
    local saved=(X.library.server_media or {})[p]
    if saved then
        local o=X.library.overrides[key]
        local source=X.media_server_parse(p)
        local title=o and o.title or saved.title
        local kind=o and o.kind~='Auto' and o.kind or (saved.kind=='audio' and 'Music' or 'Movies')
        local artist=o and o.artist or saved.artist or 'Unknown artist'
        local album=o and o.album or saved.album or saved.folder or (kind=='Music' and 'Unknown album' or title)
        local owner=saved.albumartist or saved.folder_key or artist
        local group='server:'..source
        return title,kind,o and o.series or saved.source_name,artist,album,
            tonumber(o and o.episode),tonumber(o and o.season) or 1,nil,p,saved.source_name,o,saved,group,group..':'..owner:lower()
    end
    local norm=X.path_slashes(p)
    if norm:sub(-1)=='/' then norm=norm:gsub('/+$','') end
    local dir=norm:match('^(.*)/') or ''
    local o,m=X.library.overrides[key],X.library.media[key]
    local title=(o and o.title and o.title~='' and o.title) or (m and m.title and m.title~='' and m.title)
    local kind=o and o.kind~='Auto' and o.kind or (audio_extensions[(key:match('%.([^%./]+)$') or ''):lower()] and 'Music' or nil)
    local stem
    if not title or kind~='Music' then
        local base=dir=='' and (norm:match('([^/]+)$') or norm) or norm:sub(#dir+2)
        stem=base:gsub('%.[^%.]+$','')
        title=title or stem
    end
    -- Consecutive tracks normally share a directory. Keep one entry per
    -- build so simultaneous search and indexing cannot perturb each other.
    if previous.dir~=dir then
        previous.dir=dir
        previous.folder=dir:match('([^/]+)$') or dir
        previous.key=key:match('^(.*)/') or ''
        previous.disc=disc_folder(previous.folder)
        previous.parent=previous.disc and previous.key:match('^(.*)/[^/]+$')
    end
    local folder=previous.folder
    local series,ep,season
    if kind=='Music' then
        series=folder~='' and folder or 'Other'
        ep=tonumber(o and o.episode)
        season=tonumber(o and o.season) or 1
    else
        local group,number,series_season,season_folder=episode_metadata(norm,title,stem,folder)
        series=(o and o.series and o.series~='' and o.series) or group
        ep=tonumber(o and o.episode) or number
        season=tonumber(o and o.season) or series_season or 1
        kind=kind or ((ep or (o and o.series and o.series~='') or season_folder~=nil) and 'Series' or 'Movies')
    end
    local artist=(o and o.artist and o.artist~='' and o.artist) or (m and m.artist and m.artist~='' and m.artist) or 'Unknown artist'
    local album=(o and o.album and o.album~='' and o.album) or (m and m.album and m.album~='' and m.album) or (folder~='' and folder or 'Unknown album')
    local folder_disc=kind=='Music' and previous.disc or nil
    local dir_key=previous.key
    local album_dir=folder_disc and previous.parent
    if album_dir and album_dir~=''
        and not ((o and o.album and o.album~='') or (m and m.album and m.album~='')) then
        album=X.basename(X.dirname(dir))
    end
    return title,kind,series,artist,album,ep,season,folder_disc,norm,dir,o,m,dir_key,album_dir
end

-- Keep search-only strings out of the browsing index.
local function search_hay(rec)
    if not rec.hay then
        rec.hay=(rec.title..' '..rec.key..' '..rec.series..' '..rec.artist..' '..rec.album):lower()
    end
    return rec.hay
end
local search_projection
local function build_records(files,rev,yield_work)
    local records,by_key,albums,videos={},{},{},{}
    local previous={}
    local added_map=X.library.added
    for i=1,#files do
        if yield_work and i%64==0 then yield_work() end
        local p=files[i]
        if type(p)=='string' then
            local key=X.key(p)
            if not by_key[key] then
                local raw_title,kind,series,artist,album,ep,season,folder_disc,norm,dir,o,m,dir_key,album_dir=record_fields(p,key,previous)
                local year=(o and o.year) or (m and m.year) or ''
                local track=X.album_number(o and o.track) or X.album_number(m and m.track) or 0
                local disc=X.album_number(o and o.disc) or X.album_number(m and m.disc) or folder_disc
                if not album_dir or album_dir=='' then album_dir=dir_key end
                local album_norm=album:lower():gsub('^%s+',''):gsub('%s+$','')
                local album_key=(album_dir~='' and album_dir or artist:lower())..'\n'..album_norm
                -- A Jellyfin compilation can have a different performer on every track.
                -- Preserve explicit album overrides and scope release IDs to their server.
                if m and m.album_id and (X.library.server_media or {})[p] and not (o and o.album) then
                    album_key=dir_key..'\nalbum-id:'..m.album_id
                end
                local rec={
                    path=p,norm=norm,key=key,dir=dir,dir_key=dir_key,server=(X.library.server_media or {})[p]~=nil,
                    kind=kind,title=raw_title,series=series,ep=ep,season=season,
                    artist=artist,album=album,albumartist=m and m.albumartist,album_key=album_key,year=year,track=track,disc=disc,duration=tonumber(m and m.duration),
                    added=tonumber(added_map[key] or (m and m.added)) or 0,
                }
                if kind=='Music' then
                    local members=albums[album_key] or {}
                    albums[album_key]=members
                    members[#members+1]=p
                    rec.album_members=members
                else videos[#videos+1]=rec
                end
                records[#records+1]=rec
                by_key[key]=rec
            end
        end
    end
    search_projection=nil
    X.album_index=albums;X.video_index=videos
    X.records=records;X.records_by_key=by_key;X.records_rev=rev;X.records_count=#files;X.records_source=files
    return records
end

function X.release_search_projection() search_projection=nil end

local function indexed(files,rev)
    return X.records and X.records_rev==rev and X.records_count==#files and X.records_source==files
end

-- Auto DJ only needs local songs. Reuse the browser index when available,
-- otherwise borrow one scratch row for scoring without retaining album groups.
function X.dj_candidates()
    local files,rev=X.library.files,X.index_rev or 0
    local count=#files
    local records=X.records
    local function valid()
        return X.library.files==files and #files==count and (X.index_rev or 0)==rev
    end
    if records and indexed(X.catalog_files(),rev) then
        return #records,function(i) return records[i] end,valid
    end
    local previous,row,seen={},{},{}
    return count,function(i)
        local path=files[i]
        if type(path)~='string' or (X.library.server_media and X.library.server_media[path]) then return end
        local key=X.key(path)
        if seen[key] and seen[key]~=i then return end
        seen[key]=i
        local title,kind,_,artist,album,_,_,_,_,_,o,m=record_fields(path,key,previous)
        if kind~='Music' then return end
        row.path,row.key,row.kind=path,key,kind
        row.title,row.artist,row.album=title,artist,album
        row.year=(o and o.year) or (m and m.year) or ''
        return row
    end,valid
end

function X.visit_search_records(visit,checkpoint)
    local files,rev=X.catalog_files(),X.index_rev or 0
    local count=#files
    if indexed(files,rev) then
        search_projection=nil
        for i,rec in ipairs(X.records) do
            if checkpoint and i%64==0 then checkpoint() end
            rec.global_search_hay=rec.global_search_hay or X.search_text_key(search_hay(rec))
            visit(rec.path,rec.key,rec.title,rec.kind,rec.artist,rec.album,rec.global_search_hay,rec)
        end
        return
    end
    local cached=search_projection
    if cached and cached.source==files and cached.rev==rev and cached.count==#files then
        for i,entry in ipairs(cached.entries) do
            if checkpoint and i%64==0 then checkpoint() end
            visit(entry[1],entry[2],entry[3],entry[4],entry[5],entry[6],entry[7],entry)
        end
        return
    end
    local previous={}
    local seen,entries={},{}
    for i,p in ipairs(files) do
        if checkpoint and i%64==0 then checkpoint() end
        if type(p)=='string' then
            local key=X.key(p)
            if not seen[key] then
                seen[key]=true
                local title,kind,series,artist,album=record_fields(p,key,previous)
                local hay=X.search_text_key(title..' '..key..' '..series..' '..artist..' '..album)
                entries[#entries+1]={p,key,title,kind,artist,album,hay}
                visit(p,key,title,kind,artist,album,hay,entries[#entries])
            end
        end
    end
    if X.catalog_files()==files and (X.index_rev or 0)==rev and #files==count then
        search_projection={source=files,rev=rev,count=count,entries=entries}
    end
end

local build
local function resume_build(job,deadline)
    job.deadline=deadline
    local ok,records=coroutine.resume(job.worker)
    if not ok then build=nil;error(records) end
    if records then build=nil end
    return records
end

local function build_records_in_background(files,rev)
    if build and build.files==files and build.rev==rev and build.count==#files then return build end
    local job={callbacks=build and build.callbacks or {},started=mp.get_time(),files=files,rev=rev,count=#files}
    job.worker=coroutine.create(function()
        return build_records(files,rev,function()
            if mp.get_time()>=job.deadline then coroutine.yield() end
        end)
    end)
    build=job
    local function step()
        if build~=job then return end
        if files~=X.catalog_files() or rev~=(X.index_rev or 0) or job.count~=#files or indexed(files,rev) then
            build=nil
            for _,callback in ipairs(job.callbacks) do X.index_records(callback) end
            return
        end
        if X.loading_media or (X.search_request and #job.callbacks==0) then mp.add_timeout(.10,step);return end
        local records=resume_build(job,mp.get_time()+.004)
        if records then
            X.catalog_build_ms=(mp.get_time()-job.started)*1000
            X.invalidate()
            for _,fn in ipairs(job.callbacks) do fn(records) end
        else mp.add_timeout(.001,step) end
    end
    mp.add_timeout(.01,step)
    return job
end

function X.index_records(callback)
    X.ensure_library()
    local files,rev=X.catalog_files(),X.index_rev or 0
    local records=X.records
    if not indexed(files,rev) then
        if #files>=1000 then
            local job=build_records_in_background(files,rev)
            if callback then job.callbacks[#job.callbacks+1]=callback end
            return {}
        end
        records=build_records(files,rev)
    end
    if callback then callback(records) end
    return records
end
function X.library_index_loading()
    return X.row_job~=nil or build~=nil and build.files==X.catalog_files() and build.count==#X.catalog_files() and build.rev==(X.index_rev or 0)
end


-- Most rows in a long list never enter the viewport. Materialize their
-- local thumbnails and play callbacks only if a consumer actually uses them.
-- Keep immutable catalog data shared across views, including offscreen rows.
local catalog_field={path=true,ep=true,season=true,series=true,kind=true,artist=true,
    album=true,album_key=true,track=true,disc=true,year=true,added=true}
local row_meta={__index=function(row,key)
    if catalog_field[key] then return row.record[key] end
    if key=='thumb' and not row.card_icon then
        local thumb={path=row.path,duration=row.preview_duration,library_preview=true}
        row.thumb=thumb
        return thumb
    elseif key=='fn' then
        local p=row.path
        local play=function() X.play(p) end
        row.fn=play
        return play
    end
end}
local function record_to_row(rec,progress,fav,completed_pct,track_label)
    local pos=tonumber(progress and progress.pos) or 0
    local dur=tonumber(progress and progress.duration) or 0
    local ratio=dur>0 and clamp(pos/dur,0,1) or 0
    local watched=(progress and progress.completed==true) or (dur>0 and ratio*100>=completed_pct)
    local p=rec.path
    local kind=rec.kind
    local value
    if watched then value='Watched'
    elseif ratio>0 then value=clock(pos)..' / '..clock(dur)
    elseif kind=='Music' then value=rec.track>0 and string.format('%s %02d',track_label,rec.track) or 'AUDIO'
    else value=rec.ep and string.format('S%02d E%02d',rec.season,rec.ep) or (rec.duration and rec.duration>0 and clock(rec.duration) or 'VIDEO') end
    local saved=(X.library.server_media or {})[p]
    local thumbnail=saved and X.media_server_library_thumb(p) or nil
    if not rec.sort_title then rec.sort_title=X.natural(rec.title) end
    return setmetatable({
        record=rec,
        card_icon=saved and (kind=='Music' and 'music' or 'chapter') or nil,
        card_shape=saved and (kind=='Music' and 'square' or 'frame') or nil,
        title=(fav and '★  ' or '')..rec.title,
        sub=kind=='Music' and (rec.artist..' / '..rec.album) or (X.soulseek_cache_label and X.soulseek_cache_label(rec.dir) or rec.dir),
        progress=ratio,watched=watched,updated=tonumber(progress and progress.updated) or 0,
        sort_key=rec.sort_title,
        preview_duration=rec.duration or dur,thumb=thumbnail,
        value=value
    },row_meta)
end

local function present_location(p,title)
    return (X.soulseek_cache_label and X.soulseek_cache_label(p,title)) or p
end
function X.file_row(p,progress_override,kind_override,key)
    if not key then X.ensure_library();key=X.key(p) end
    local rec=X.records_by_key and X.records_by_key[key]
    if rec and (not kind_override or kind_override==rec.kind) then
        return record_to_row(rec,progress_override or X.progress(p),X.library.favorites[key],tonumber(prefs.library_completed) or 95,X.ui_text('Track'))
    end
    local tags=X.tags(p,key);local group,ep,season=X.metadata(p,key);local progress=progress_override or X.progress(p)
    local ratio=clamp((tonumber(progress.pos) or 0)/math.max(1,tonumber(progress.duration) or 0),0,1)
    local kind=kind_override or X.media_kind(p,key);local watched=progress.completed or ratio*100>=(tonumber(prefs.library_completed) or 95)
    local saved=(X.library.server_media or {})[p]
    local thumbnail
    if saved then thumbnail=X.media_server_library_thumb(p)
    else thumbnail={path=p,duration=progress.duration,library_preview=true} end
    return {path=p,title=(X.library.favorites[key] and '★  ' or '')..tags.title,sub=kind=='Music' and tags.artist..' / '..tags.album or present_location(X.dirname(p)),
        ep=ep,season=season,series=group,kind=kind,artist=tags.artist,album=tags.album,track=tags.track,year=tags.year,
        progress=ratio,watched=watched,updated=tonumber(progress.updated) or 0,added=tonumber(X.library.added[key]) or 0,
        card_shape=saved and (kind=='Music' and 'square' or 'frame') or nil,
        card_icon=saved and (kind=='Music' and 'music' or 'chapter') or nil,
        thumb=thumbnail,value=watched and 'Watched' or (ratio>0 and clock(progress.pos)..' / '..clock(progress.duration) or (kind=='Music' and (tags.track>0 and string.format('%s %02d',X.ui_text('Track'),tags.track) or 'AUDIO') or (ep and string.format('S%02d E%02d',season,ep) or 'VIDEO'))),
        fn=function() X.play(p) end}
end

-- Bottom-up merge sort can yield between comparisons on Lua 5.1.
function X.sort_catalog_rows(rows,cmp,checkpoint)
    if not checkpoint then table.sort(rows,cmp);return rows end
    local dest,width={},1
    while width<#rows do
        for first=1,#rows,2*width do
            local mid=math.min(first+width,#rows+1)
            local stop=math.min(first+2*width-1,#rows)
            local left,right=first,mid
            for i=first,stop do
                if right>stop or (left<mid and not cmp(rows[right],rows[left])) then
                    dest[i]=rows[left];left=left+1
                else dest[i]=rows[right];right=right+1 end
                if i%128==0 then checkpoint() end
            end
        end
        rows,dest=dest,rows
        width=width*2
    end
    return rows
end

function X.schedule_catalog_work(work,current,finish,budget)
    local deadline
    local function checkpoint()
        if mp.get_time()>=deadline then coroutine.yield() end
    end
    local thread=coroutine.create(function() return work(checkpoint) end)
    local function step()
        if not current() then return end
        deadline=mp.get_time()+(budget or .004)
        local ok,result=coroutine.resume(thread)
        if not ok then error(result) end
        if coroutine.status(thread)=='dead' then finish(result)
        else mp.add_timeout(.001,step) end
    end
    mp.add_timeout(0,step)
end
local function folder_location(root)
    local title=X.basename(root)
    if X.soulseek_cache_label then
        local visible,name=X.soulseek_cache_label(root,title)
        if visible then return name or title,visible end
    end
    return title,root
end
local function current_filter_key(b,view,filter,query,completed_pct,need_history)
    return table.concat({view or '',b.folder or '',b.group or '',tostring(b.season or ''),b.album or '',
        query,filter or '',prefs.music_library_view or '',prefs.language or '',tostring(completed_pct),
        need_history and '1' or '0',tostring(X.index_rev or 0),tostring(X.favorites_rev or 0),
        tostring(X.progress_rev or 0)},'\0')
end
local function make_rows(records,checkpoint)
    local b=X.browser;local rows,groups={},{}
    local function action(title,sub,fn,value) rows[#rows+1]={title=title,sub=sub,fn=fn,value=value or ''} end
    if b.view=='manage' then
        if not b.group then
            for _,group in ipairs({'Folders and indexing','Artwork','Import and export'}) do
                local name=group
                action(name,'',function() X.route('manage',nil,name) end,'›')
            end
            action('Library health','Check local files, tags and artwork',function() X.route('manage',nil,'Library health') end,'>')
        elseif b.group=='Library health' then
            local running=X.health_check
            local report=running or X.health_report
            action(running and 'Stop check' or 'Check local files',
                running and 'Checking files, tags and artwork' or 'Review potential issues without changing files',
                X.check_library_health, running and string.format('%d%%',math.floor(100*running.count/math.max(1,running.total)))
                or (report and 'Check again' or 'Scan'))
            if report then
                for _,group in ipairs({{'missing','Unavailable files','Review before cleaning the index'},
                    {'metadata','Unreadable tags or missing titles','Retry reading metadata for these files'},
                    {'duplicates','Possible duplicates','Same filename and size · review only'},
                    {'art','Failed previews','Retry artwork generation'}}) do
                    local key=group[1]
                    local files=report[key]
                    local hint=group[3]
                    if running or #files==0 then
                        hint=({missing='Local files that cannot be opened', metadata='Music files without readable title tags',
                            duplicates='Same filename and size · review only', art='Artwork that could not be generated'})[key]
                    end
                    action(group[2],hint,function()
                        if running then toast('Library check in progress')
                        elseif #files==0 then toast('No issues found')
                        elseif key=='missing' then X.cleanup_review()
                        elseif key=='metadata' then X.reload_files(files,true)
                        elseif key=='art' then
                            if X.cover_batch then toast('Cover caching in progress');return end
                            for _,file in ipairs(files) do X.failed[file]=nil end
                            X.toggle_cover_batch()
                        else X.route('manage',nil,'Possible duplicates') end
                    end,tostring(#files))
                end
            end
        elseif b.group=='Possible duplicates' and X.health_report then
            for i,file in ipairs(X.health_report.duplicates) do
                if checkpoint and i%64==0 then checkpoint() end
                local title,location=folder_location(file)
                action(title,location,function() X.reveal_in_folder(file) end,'Locate')
            end
        elseif b.group=='Folders and indexing' then
            action('Watch folders','Find new media on every launch',function() X.toggle_folder_monitor() end,X.folder_monitor and 'ON' or 'OFF')
            action('Add folder','Choose a media root',X.add_folder,'+')
            action('Rescan all roots',X.scan_busy and 'Indexing in background...' or 'Refresh files and music tags',X.rescan_all,X.scan_busy and 'BUSY' or #records..' files')
            action('Library options','Filtering, recursion, resume and organization',function() X.open_settings('Library') end,'>')
            action('Remove unavailable entries','Review the missing-file count before cleaning the index',X.cleanup_review,'>')
            local servers={}
            local function server(id,name)
                if not id then return end
                local entry=servers[id] or {count=0}
                entry.name=name or entry.name or X.ui_text('Media server')
                servers[id]=entry
                return entry
            end
            for uri,item in pairs(X.library.server_media or {}) do
                local entry=server(X.media_server_parse(uri),item.source_name)
                if entry then entry.count=entry.count+1 end
            end
            local job=X.media_servers and X.media_servers.server_import
            if job then server(job.source,job.name) end
            for id,sub in pairs(X.library.server_sync or {}) do server(id,sub.name) end
            local ids={}
            for id in pairs(servers) do ids[#ids+1]=id end
            table.sort(ids)
            for _,id in ipairs(ids) do
                local entry=servers[id]
                local label=entry.name..'  ·  '..entry.count
                local busy=job and job.source==id
                action(label,busy and X.ui_text('Import in progress') or X.ui_text('Media servers'),
                    function() X.route('manage',id,'Remove server items') end,X.ui_text('Remove')..'  >')
            end
            local dir_counts={}
            for i=1,#records do
                if checkpoint and i%64==0 then checkpoint() end
                local dk=records[i].dir_key
                if dk then dir_counts[dk]=(dir_counts[dk] or 0)+1 end
            end
            for _,root in ipairs(X.library.roots) do
                local r=root;local rk=X.key(r);local prefix=rk..'/';local count=0
                for dk,n in pairs(dir_counts) do
                    if dk==rk or dk:sub(1,#prefix)==prefix then count=count+n end
                end
                local title,location=folder_location(r)
                action(title,location,function() X.route('root',r) end,count..' files  >')
                rows[#rows].folder_path=r
            end
        elseif b.group=='Remove server items' then
            local id=b.folder
            local job=X.media_servers and X.media_servers.server_import
            local sub=(X.library.server_sync or {})[id]
            local name=job and job.source==id and job.name or sub and sub.name or X.ui_text('Media server')
            local total=0
            for uri,item in pairs(X.library.server_media or {}) do
                if X.media_server_parse(uri)==id then total=total+1;name=item.source_name or name end
            end
            action('Cancel',name..'  ·  '..total,X.browser_back,'<')
            action('Remove from library',X.ui_text('Stop importing and syncing. Keep the connection and all files.'),function()
                if X.media_server_unlink(id) then X.browser_back();toast(X.ui_text('Removed from library')) end
            end,'Confirm')
        elseif b.group=='Artwork' then
            action(X.cover_batch and 'Stop caching covers' or 'Cache album covers','Prepare album artwork within the cache limit',X.toggle_cover_batch)
            action('Manage thumbnail cache','Usage, size limit and cleanup',function() set_mode('cache') end,'>')
        elseif b.group=='Import and export' then
            action('Export library index','Save roots, metadata, artwork choices, favorites and progress',function() X.transfer('library','export') end)
            action('Import library index','Merge a saved index while keeping existing entries',function() X.transfer('library','import') end)
        end
    elseif b.view=='root' then
        rows=X.library_root_actions(b.folder)
    elseif b.view=='remove' then
        local target=b.folder
        local location=present_location(target)
        action('Keep folder',location,X.browser_back,'Cancel')
        action('Remove from library',location..' / '..X.ui_text('Media files will be kept'),function() X.remove_root(target) end,'Confirm')
    elseif b.view=='folders' and not b.folder then
        for _,root in ipairs(X.library.roots) do
            local r=root
            local title,location=folder_location(r)
            action(title,location,function() X.route('folders',r) end,'Folder >')
            rows[#rows].folder_card=true
            rows[#rows].folder_path=r
        end
    else
        local function bucket(key,title,sub,fn,rec,dur,artkey,sort_str)
            local g=groups[key]
            if not g then
                g={title=title,sub=sub,count=0,fn=fn,art_key=artkey,source=rec.path,sort_key=sort_str or X.natural(title),members={},added=0,updated=0,progress=0,thumb={path=rec.path,art_key=artkey,duration=dur,library_preview=true}}
                if (X.library.server_media or {})[rec.path] then
                    g.server_id=X.media_server_parse(rec.path)
                    if artkey and artkey:match('^album:') then g.server_name=X.library.server_media[rec.path].source_name end
                    g.thumb=X.media_server_library_thumb(rec.path,artkey)
                    g.card_icon=rec.kind=='Music' and 'music' or 'chapter'
                    g.card_shape=rec.kind=='Music' and 'square' or 'frame'
                end
                groups[key]=g;rows[#rows+1]=g
            end
            local m=g.members;m[#m+1]=rec.path
            g.count=g.count+1
            if rec.added>g.added then g.added=rec.added end
        end
        local sort=prefs.library_sort
        local filter=X.library_active_filter()
        local view=b.view
        local need_history=view=='progress' or sort=='Recently watched' or sort=='Progress'
            or filter=='Watched' or filter=='Unwatched' or filter=='In progress'
        local progress_map=X.library.progress
        local fav_map=X.library.favorites
        local query=(X.query or ''):lower():match('^%s*(.-)%s*$')
        local completed_pct=tonumber(prefs.library_completed) or 95
        local hist=history or {}
        local fkey=current_filter_key(b,view,filter,query,completed_pct,need_history)
        local fc=X.library_filtered_cache
        local reuse_filtered=fc and fc.key==fkey and fc.records==records and fc.n==#records
            and fc.progress==progress_map and fc.fav==fav_map
            and (not need_history or (fc.hn==#hist and fc.h1==hist[1] and fc.h1_pos==(hist[1] and hist[1].pos)))
        if reuse_filtered then
            for i=1,#fc.rows do rows[i]=fc.rows[i] end
        else
        local history_progress={}
        if need_history then
            for i=1,#hist do local entry=hist[i];if entry.path then local k=X.key(entry.path);if not history_progress[k] then history_progress[k]=entry end end end
        end
        local reading=query~='' and X.reading_query and X.reading_query(query,checkpoint)
        local track_label=X.ui_text('Track')
        local folder_key=b.folder and X.key(b.folder) or nil
        local folder_prefix=folder_key and (folder_key..'/') or nil
        local folder_norm_len=b.folder and (#(X.path_slashes(b.folder):gsub('/+$',''))+2) or 0
        local album_mode=(view=='albums' or view=='artists' or (view=='music' and prefs.music_library_view~='Tracks')) and not b.album
        local child_folders={}

        for i=1,#records do
            if checkpoint and i%64==0 then checkpoint() end
            local rec=records[i]
            local kind=rec.kind
            local ok=true
            if view=='movies' and kind~='Movies' then ok=false
            elseif (view=='music' or view=='artists' or view=='albums') and kind~='Music' then ok=false
            elseif view=='series' and (kind~='Series' or (b.group and b.group~=rec.series) or (b.season and b.season~=rec.season)) then ok=false
            elseif view=='artists' and not b.album and b.group and b.group~=rec.artist then ok=false
            elseif b.album and rec.album_key~=b.album then ok=false
            elseif filter=='Local files' and rec.server then ok=false
            elseif filter=='Media servers' and not rec.server then ok=false
            elseif filter=='Video' and kind=='Music' then ok=false
            elseif filter=='Music' and kind~='Music' then ok=false
            elseif view=='favorites' and not fav_map[rec.key] then ok=false
            elseif folder_key and rec.key~=folder_key and rec.key:sub(1,#folder_prefix)~=folder_prefix then ok=false end

            if ok and query~='' then
                if not search_hay(rec):find(query,1,true) and not (reading and X.reading_matches(rec.hay,reading,rec,checkpoint)) then ok=false end
            end

            if ok then
                local prog=progress_map[rec.key] or history_progress[rec.key]
                local pos=tonumber(prog and prog.pos) or 0
                local dur=tonumber(prog and prog.duration) or rec.duration or 0
                local ratio=dur>0 and clamp(pos/dur,0,1) or 0
                local watched=(prog and prog.completed==true) or (dur>0 and ratio*100>=completed_pct)
                if filter=='Watched' and not watched then ok=false
                elseif filter=='Unwatched' and (watched or ratio>0) then ok=false
                elseif filter=='In progress' and (watched or ratio<=0) then ok=false
                elseif view=='progress' and (ratio<=0 or watched) then ok=false end

                if ok then
                    if view=='series' and not b.group then
                        local name=rec.series
                        local g=groups[name]
                        if g then g.members[#g.members+1]=rec.path;g.count=g.count+1;if rec.added>g.added then g.added=rec.added end
                        else bucket(name,name,'Series',function() X.route('series',nil,name) end,rec,dur,'series:'..name) end
                    elseif view=='series' and not b.season then
                        local s_num,name=rec.season,rec.series;local sk=tostring(s_num)
                        local g=groups[sk]
                        if g then g.members[#g.members+1]=rec.path;g.count=g.count+1;if rec.added>g.added then g.added=rec.added end
                        else bucket(sk,string.format('Season %02d',s_num),name,function() X.route('series',nil,name,s_num) end,rec,dur,'season:'..name..':'..s_num,string.format('%012d',s_num)) end
                    elseif view=='folders' and rec.dir_key~=folder_key then
                        local child=rec.norm:sub(folder_norm_len):match('^([^/]+)/')
                        if child then
                            local fk=child_folders[child]
                            local g=fk and groups[fk]
                            if g then g.members[#g.members+1]=rec.path;g.count=g.count+1;if rec.added>g.added then g.added=rec.added end
                            else
                                local sub_folder=utils.join_path(b.folder,child)
                                fk=X.key(sub_folder)
                                child_folders[child]=fk
                                g=groups[fk]
                                if g then g.members[#g.members+1]=rec.path;g.count=g.count+1;if rec.added>g.added then g.added=rec.added end
                                else
                                    local title,location=folder_location(sub_folder)
                                    bucket(fk,title,location,function() X.route('folders',sub_folder) end,rec,dur,'folder:'..fk)
                                    groups[fk].folder_card=true
                                    groups[fk].folder_path=sub_folder
                                end
                            end
                        end
                    elseif view=='artists' and not b.group then
                        local artist=rec.artist
                        local g=groups[artist]
                        if g then g.members[#g.members+1]=rec.path;g.count=g.count+1;if rec.added>g.added then g.added=rec.added end
                        else bucket(artist,artist,'Artist',function() X.route('artists',nil,artist) end,rec,dur,'artist:'..artist) end
                    elseif album_mode then
                        local akey=rec.album_key
                        local g=groups[akey]
                        if g then
                            g.members[#g.members+1]=rec.path
                            g.count=g.count+1
                            if rec.added>g.added then g.added=rec.added end
                            if rec.server and not g.albumartist then
                                g.albumartist=rec.albumartist
                                g.sub=rec.albumartist or (g.sub~=rec.artist and X.ui_text('Various artists') or g.sub)
                            end
                        else
                            local cur_view=view
                            bucket(akey,rec.album,rec.albumartist or rec.artist,function() X.route(cur_view,nil,g.sub,nil,akey) end,rec,dur,'album:'..akey)
                            g=groups[akey]
                            g.albumartist=rec.albumartist
                        end
                    else
                        rows[#rows+1]=record_to_row(rec,prog,fav_map[rec.key],completed_pct,track_label)
                    end
                end
            end
        end

        for _,g in pairs(groups) do
            if checkpoint then checkpoint() end
            local unit=(g.art_key and g.art_key:match('^album:')) and (g.count==1 and 'track' or 'tracks') or (g.count==1 and 'file' or 'files')
            g.value=g.count..' '..unit..(g.server_name and '  ·  '..g.server_name or '  >')
        end
        local snap={}
        for i=1,#rows do snap[i]=rows[i] end
        X.library_filtered_cache={key=fkey,records=records,n=#records,progress=progress_map,fav=fav_map,
            hn=#hist,h1=hist[1],h1_pos=hist[1] and hist[1].pos,rows=snap}
        end

        local random_sort=sort=='Random' and not b.album and view~='added'
        if not random_sort then
            for i=1,#rows do if checkpoint and i%64==0 then checkpoint() end;if not rows[i].sort_key then rows[i].sort_key=X.natural(rows[i].title) end end
        end
        local desc=sort=='Title Z-A'
        local cmp,shuffle_seed,previous_first
        if b.album then
            local multi_disc=false
            for i,row in ipairs(rows) do
                if checkpoint and i%64==0 then checkpoint() end
                X.album_sort_key(row)
                if (row.disc or 1)>1 then multi_disc=true end
            end
            if multi_disc then
                for i,row in ipairs(rows) do
                    if checkpoint and i%64==0 then checkpoint() end
                    if row.track>0 and row.progress==0 and not row.watched then
                        row.value=string.format('%02d.%02d',row.disc or 1,row.track)
                    elseif row.track==0 and row.disc and row.progress==0 and not row.watched then
                        row.value=X.language_text('ディスク','Disc')..' '..row.disc
                    end
                end
            end
            cmp=X.album_track_less
        elseif random_sort then
            local seed=X.library_random_seed
            if not seed then
                seed=(os.time()+math.floor((mp.get_time() or 0)*1000))%2147483647
                if seed==0 then seed=1 end
                X.library_random_seed=seed
            end
            shuffle_seed=seed
            previous_first=X.library_shuffle_previous
            -- Group iteration can vary between builds. Start each shuffle
            -- from the same identities, independent of table traversal.
            for i=1,#rows do
                if checkpoint and i%64==0 then checkpoint() end
                local r=rows[i]
                r.random_id=tostring(r.path or r.folder_path or r.art_key or r.album_key or r.group or r.title or i)
            end
            cmp=function(a,c) return a.random_id<c.random_id end
        elseif view=='added' then
            cmp=function(a,c) local aa,ca=a.added or 0,c.added or 0;if aa~=ca then return aa>ca end;local na,nc=a.sort_key,c.sort_key;if na==nc then return (a.path or a.sub or '')<(c.path or c.sub or '') end;return desc and na>nc or not desc and na<nc end
        elseif sort=='Progress' then
            cmp=function(a,c) local ap,cp=a.progress or 0,c.progress or 0;if ap~=cp then return ap>cp end;local na,nc=a.sort_key,c.sort_key;if na==nc then return (a.path or a.sub or '')<(c.path or c.sub or '') end;return desc and na>nc or not desc and na<nc end
        elseif sort=='Recently watched' or view=='progress' then
            cmp=function(a,c) local au,cu=a.updated or 0,c.updated or 0;if au~=cu then return au>cu end;local na,nc=a.sort_key,c.sort_key;if na==nc then return (a.path or a.sub or '')<(c.path or c.sub or '') end;return desc and na>nc or not desc and na<nc end
        elseif sort=='Episode' or b.season then
            cmp=function(a,c) local ae,ce=a.ep or 0,c.ep or 0;if ae~=ce then return ae<ce end;local na,nc=a.sort_key,c.sort_key;if na==nc then return (a.path or a.sub or '')<(c.path or c.sub or '') end;return desc and na>nc or not desc and na<nc end
        elseif desc then
            cmp=function(a,c) local na,nc=a.sort_key,c.sort_key;if na==nc then return (a.path or a.sub or '')<(c.path or c.sub or '') end;return na>nc end
        else
            cmp=function(a,c) local na,nc=a.sort_key,c.sort_key;if na==nc then return (a.path or a.sub or '')<(c.path or c.sub or '') end;return na<nc end
        end
        rows=X.sort_catalog_rows(rows,cmp,checkpoint)
        if shuffle_seed and #rows>1 then
            -- Seeded Fisher-Yates without changing the player's global RNG.
            local function pick(count)
                shuffle_seed=(shuffle_seed*48271)%2147483647
                return 1+math.floor(shuffle_seed*count/2147483647)
            end
            for i=#rows,2,-1 do
                if checkpoint and i%64==0 then checkpoint() end
                local j=pick(i)
                rows[i],rows[j]=rows[j],rows[i]
            end
            if rows[1].random_id==previous_first then
                local j=1+pick(#rows-1)
                rows[1],rows[j]=rows[j],rows[1]
            end
        end
        if view=='folders' and #rows>0 then
            local only=true
            for _,row in ipairs(rows) do
                if not row.folder_path then only=false;break end
            end
            if only then rows.folders_only=true end
        end
    end
    return rows
end

function X.shuffle_library_order()
    local now=math.floor((mp.get_time() or 0)*1000)
    local prev=X.library_random_seed or 0
    local next_seed=(prev*48271+now+os.time()+12345)%2147483647
    if next_seed==prev or next_seed==0 then next_seed=prev%2147483646+1 end
    X.library_shuffle_previous=X.cache and X.cache[1] and X.cache[1].random_id
    X.library_random_seed=next_seed
    sel=1;offset=0
    if X.invalidate then X.invalidate() end
    dirty=true
end

local function projection_key()
    local b=X.browser
    return table.concat({b.view or '',b.folder or '',b.group or '',b.season or '',b.album or '',
        X.query or '',prefs.library_sort or '',
        prefs.library_sort=='Random' and tostring(X.library_random_seed or 0) or '',
        X.library_active_filter() or '',prefs.music_library_view or '',
        prefs.language or '',tostring(prefs.library_completed)},'\0')
end
function X.library_rows()
    if X.browser.view=='servers' then return X.media_server_rows() end
    X.ensure_library()
    if X.cache then return X.cache end
    local b=X.browser
    local records={}
    if b.view~='root' and b.view~='remove' and (b.view~='folders' or b.folder) then
        records=X.index_records()
        if build then return {} end
    end
    -- A large music collection should not force small video views through
    -- an empty loading frame. Reuse the same records and current progress.
    if (b.view=='series' or b.view=='movies') and X.video_index and #X.video_index<1000 then
        records=X.video_index
    end
    -- Album membership already follows catalog order. Do not schedule a
    -- full-library scan when the requested subset fits in a single slice.
    if b.album and X.album_index and (b.view=='music' or b.view=='artists' or b.view=='albums') then
        local members=X.album_index[b.album]
        if members and #members<1000 then
            records={}
            for i,file in ipairs(members) do records[i]=X.records_by_key[X.key(file)] end
        end
    end
    local fc=X.library_filtered_cache
    local sort=prefs.library_sort
    local filter=X.library_active_filter()
    local view=b.view
    local need_history=view=='progress' or sort=='Recently watched' or sort=='Progress'
        or filter=='Watched' or filter=='Unwatched' or filter=='In progress'
    local fkey=fc and current_filter_key(b,view,filter,(X.query or ''):lower():match('^%s*(.-)%s*$'),tonumber(prefs.library_completed) or 95,need_history)
    if #records<1000 or (fc and fc.key==fkey and fc.records==records and fc.n==#records and #fc.rows<1000) then X.refresh_rows=nil;X.cache=make_rows(records);return X.cache end
    -- Only reuse a completed projection during a refresh of the same view.
    if X.refresh_rows and (X.refresh_rows.key~=projection_key() or X.refresh_rows.records~=records) then X.refresh_rows=nil end
    if not X.row_job then
        local job={}
        X.row_job=job
        X.schedule_catalog_work(function(checkpoint) return make_rows(records,checkpoint) end,function()
            return X.row_job==job and X.records==records
        end,function(rows)
            X.row_job=nil;X.cache=rows;X.refresh_rows=nil;dirty=true
            X.projection_key=projection_key()
            if X.wake then X.wake() end
        end)
    end
    return X.refresh_rows and X.refresh_rows.rows or {}
end

function X.library_soulseek_query(rows)
    local view=X.browser.view
    local filter=X.library_active_filter()
    local music=view=='music' or view=='artists' or view=='albums'
        or (filter=='Music' and (view=='all' or view=='search'))
    local query=(X.query or ''):match('^%s*(.-)%s*$')
    if mode~='library' or not music or filter=='Video' or query=='' or X.scan_busy or X.scan_problem then return end
    rows=rows or X.library_rows()
    if #rows==0 and not X.library_index_loading() then return query end
end

function X.library_find_soulseek()
    if X.dialog or X.editing then return false end
    local query=X.library_soulseek_query()
    if not query then return false end
    X.soulseek_open(query)
    return true
end

-- Keep drawing, focus movement and page reload on the same viewport geometry.
function X.library_area()
    local w,h=X.page_size()
    local side=math.min(X.portrait_layout and 148 or 176,math.floor(w*.22))
    return w,h,X.layout.sidebar(w,side,32)
end
function X.library_split_header()
    return X.portrait_layout and X.browser.view~='manage' and X.browser.view~='remove' and X.browser.view~='root'
end
function X.library_grid(size,viewport_width,viewport_height)
    size=size or prefs.library_preview_size
    -- Server grids supply their own viewport and keep their existing sizing.
    local layout=not viewport_width and X.library_layout()
    if layout=='Tiles' or layout=='Gallery' then
        local _,h,_,width=X.library_area()
        local height=h-182-(X.library_split_header() and 30 or 0)
        local scale=math.max(1,(tonumber(prefs.text_scale) or 100)/100,W/(X.osd_w or W))
        local level=({['Extra Dense']=1,Dense=2,Compact=3,Small=4,Medium=5,Large=6,['Extra Large']=7})[size] or 4
        if layout=='Tiles' then
            local cols=clamp(math.floor(width/(205*scale)),1,level<=2 and 3 or level>=6 and 1 or 2)
            local pitch=({46,51,60,72,88,112,150})[level]
            return cols,clamp(math.floor(height/(pitch*scale)),1,12)
        end
        local span=({100,124,150,180,220,290,480})[level]*scale
        local cols=clamp(math.floor(width/span+.25),1,7)
        return cols,clamp(math.floor(height/(width/cols+18)+.5),1,6)
    end
    if size=='Dense' or size=='Extra Dense' then
        local _,h,_,width=X.library_area()
        local height=viewport_height or (h-182-(X.library_split_header() and 30 or 0))
        width=viewport_width or width
        local scale=math.max(1,(tonumber(prefs.text_scale) or 100)/100)
        local extra=size=='Extra Dense'
        local cols=X.portrait_layout and (extra and 4 or 3) or (extra and 7 or 6)
        local rows=X.portrait_layout and (extra and 6 or 5) or 4
        local min_width=math.max(86*scale,78*W/(X.osd_w or W))
        return clamp(math.floor(width/min_width),1,cols),clamp(math.floor(height/(60*scale)),1,rows)
    end
    if X.portrait_layout then
        if size=='Compact' then return 3,3 elseif size=='Small' then return 3,2 elseif size=='Medium' then return 2,2 elseif size=='Extra Large' then return 1,1 end
        return 2,1
    end
    if size=='Compact' then return 5,3 elseif size=='Small' then return 4,2 elseif size=='Medium' then return 3,2 elseif size=='Extra Large' then return 1,1 end
    return 2,1
end
function X.library_capacity(size)
    size=size or prefs.library_preview_size
    if X.card_view() then local cols,rows=X.library_grid(size);return cols*rows end
    local _,h,_,width=X.library_area()
    if X.coverflow_view() then
        local sides=({['Extra Dense']=4,Dense=3,Compact=2,Small=2,Medium=1,Large=1,['Extra Large']=0})[size] or 2
        return 1+2*math.min(sides,math.floor((width-76)/152))
    end
    local count=({['Extra Dense']=15,Dense=12,Compact=10,Small=8,Medium=7,Large=6,['Extra Large']=5})[size] or 8
    local body=h-182-(X.library_split_header() and 30 or 0)
    local pitch=math.max(21*(tonumber(prefs.text_scale) or 100)/100,22*H/(X.osd_h or H))
    if X.browser.album then
        -- Reserve the album cover and a disc heading before budgeting track rows.
        body=body-math.min(72,math.floor(body*.23))-23
        -- Reserve distinct choices down to the minimum legible track height.
        local fit=math.max(1,math.floor(body/pitch))
        if size=='Dense' and fit>10 then count=math.min(count,fit-1) end
    elseif X.browser.view=='manage' or X.browser.view=='remove' or X.browser.view=='root' then
        count=math.min(count,7)
    end
    return clamp(math.floor(body/pitch),1,count)
end
function X.library_density_label(size)
    if X.card_view() then
        local cols,rows=X.library_grid(size)
        return cols..'×'..rows
    end
    return X.ui_text(X.library_capacity(size)..(X.coverflow_view() and ' items' or ' rows'))
end
-- Multiple sizes can hit the same physical limit in a short window. Keep
-- the active setting when collapsing duplicates and restore choices on resize.
function X.library_density_options(items)
    local rows,seen,selected={},{},1
    for _,item in ipairs(items) do
        local label=X.library_density_label(item.value)
        local index=seen[label] or #rows+1
        if item.selected or not seen[label] then
            item.label=X.setting_value_label(X.library_preview_setting,item.value)..'   ·   '..label
            rows[index]=item
            seen[label]=index
            if item.selected then selected=index end
        end
    end
    return rows,selected
end
function X.library_step()
    if X.card_view() then local cols=X.library_grid();return cols end
    return 1
end
function X.list_capacity()
    if mode=='library' and X.browser and X.browser.view~='servers' then return X.library_capacity() end
    local geometry=X.list_geometry
    if geometry and geometry.mode==mode and tonumber(geometry.count) then
        return math.max(1,math.floor(geometry.count))
    end
    return mode=='media-info' and 14 or mode=='music-details' and 8 or mode=='setting-search' and X.settings_capacity() or mode=='library' and X.library_capacity() or mode=='file-browser' and X.file_browser_capacity() or 6
end
function X.list_step()
    if mode=='library' then return X.library_step() end
    local geometry=X.list_geometry
    return geometry and geometry.mode==mode and geometry.step or 1
end
