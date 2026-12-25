function X.music_back()
    local top=X.ui_stack and X.ui_stack[#X.ui_stack]
    if top and top.mode~='clean' and top.mode~='panel' and top.mode~='music' and top.mode~='music-visualizer' then if X.ui_back() then return end end
    home()
end
function X.music_geometry()
    local pad,top=12,58
    local vertical=W/H<1.18 or (W<700 and H>=540)
    local left=vertical and W-2*pad or math.floor((W-3*pad)*.49)
    local guest=X.jam_music_media()
    local dock=80+math.floor(12*(X.readability and X.readability() or 0)+.5)
    local body=math.max(80,H-dock-10-top)
    -- When stacked, reserve space for the metadata and action row, then
    -- give the queue the rest. Only grow the cover on very tall windows.
    local function cover_height(space)
        local limit=vertical and clamp(space*.29,150,188) or 260
        return math.floor(math.min(vertical and left*.40 or left*.46,space*.52,limit))
    end
    local art=cover_height(body)
    -- Guests need room actions. Narrow players may need the metadata buttons below.
    local guest_row=guest and W>=860 and art>=140 and left-art-23>=198
    if (guest and not guest_row) or art<140 or left-art-23<198 then
        dock=math.floor(clamp(H*.18,112,122)+.5)
        art=cover_height(math.max(80,H-dock-10-top))
    end
    local bottom=H-dock-10
    local infoh=math.max(art,vertical and 112 or 126)
    local qx=vertical and pad or pad+left+pad;local qy=vertical and top+infoh+12 or top;local qw=vertical and left or W-qx-pad
    local tabs_y=vertical and qy or nil
    if vertical then qy=qy+32 end
    local available=bottom-qy
    local lyricH=vertical and clamp(math.floor(available*.28),60,154) or math.max(32,bottom-top-infoh-12)
    local ly=vertical and bottom-lyricH or top+infoh+12
    local visualizer_bottom=bottom
    local vh=math.min(180,math.floor(qw/4),math.floor(available*.38),visualizer_bottom-qy-25-8-64)
    local vis=(not guest or X.room_music_guest and X.room_music_guest()) and vh>=32 and prefs.visualizer~='Off' and X.visualizer_owned~=nil and not idle()
    local vy=visualizer_bottom-vh
    local qe=vis and vy-25-8 or bottom
    if vertical and qe-qy>=368 then
        tabs_y=nil;qy=qy-32
        lyricH=math.floor((qe-qy)*.38)
        ly=qe-lyricH;qe=ly-10
    elseif vertical then ly=qy;lyricH=qe-qy end
    local viewport=vis and {x=qx+1,y=vy+1,w=qw-2,h=vh-2}
    return {guest_row=guest_row,tabs_y=tabs_y,pad=pad,top=top,bottom=bottom,dock=dock,left=left,art=art,infoh=infoh,qx=qx,qy=qy,qw=qw,qe=qe,
        ly=ly,lh=lyricH,viewport=viewport,vx=qx,vy=vy,vw=qw,vh=vh}
end
-- Format list tags only at display time. Keep the original metadata for
-- editing, searches, album matching and sharing.
function X.music_tag_list(value)
    if type(value)~='string' or not value:find(';',1,true) then return value end
    local parts={}
    for part in value:gmatch('[^;]+') do
        local text=part:match('^%s*(.-)%s*$')
        if text~='' then parts[#parts+1]=text end
    end
    return table.concat(parts,', ')
end
function X.music_tags()
    local now=mp.get_time();local p=gp('path','');local cache=X.music_tag_cache
    if cache and cache.path==p and now-cache.at<.5 then return cache.tags end
    local t={};for k,v in pairs(mp.get_property_native('metadata') or {}) do t[tostring(k):lower()]=tostring(v) end
    if X.tag_editor_merge_tags then X.tag_editor_merge_tags(p,t,true) end
    -- mpv exposes the SoundCloud profile as uploader on untagged tracks.
    if t.uploader and t.uploader:find('%S') and (not t.artist or not t.artist:find('%S') or t.artist=='Unknown artist') then
        local host=p:lower():match('^https?://([^/:?#]+)')
        if host=='soundcloud.com' or (host and host:match('%.soundcloud%.com$')) then t.artist=t.uploader end
    end
    local remote=X.cd_tags and X.cd_tags(p) or X.media_server_metadata and X.media_server_metadata(p)
    if remote then for _,key in ipairs({'title','artist','album'}) do if not t[key] or t[key]=='' then t[key]=remote[key] end end end
    X.music_tag_cache={path=p,at=now,tags=t};return t
end
local function utf8_codes(s)
    local a={};local i=1
    while i<=#s do
        local b=s:byte(i);local n,v,min=1,b,0
        if b>=194 and b<=223 then n,v,min=2,b-192,128 elseif b>=224 and b<=239 then n,v,min=3,b-224,2048 elseif b>=240 and b<=244 then n,v,min=4,b-240,65536 elseif b>=128 then return nil end
        if i+n-1>#s then return nil end
        for j=1,n-1 do local c=s:byte(i+j);if c<128 or c>191 then return nil end;v=v*64+c-128 end
        if v<min or v>1114111 or (v>=55296 and v<=57343) then return nil end
        a[#a+1]=v;i=i+n
    end
    return a
end
local function utf8_char(v)
    if v<128 then return string.char(v) elseif v<2048 then return string.char(192+math.floor(v/64),128+v%64) elseif v<65536 then return string.char(224+math.floor(v/4096),128+math.floor(v/64)%64,128+v%64) end
    return string.char(240+math.floor(v/262144),128+math.floor(v/4096)%64,128+math.floor(v/64)%64,128+v%64)
end
local win1252={[8364]=128,[8218]=130,[402]=131,[8222]=132,[8230]=133,[8224]=134,[8225]=135,[710]=136,[8240]=137,[352]=138,[8249]=139,[338]=140,[381]=142,[8216]=145,[8217]=146,[8220]=147,[8221]=148,[8226]=149,[8211]=150,[8212]=151,[732]=152,[8482]=153,[353]=154,[8250]=155,[339]=156,[382]=158,[376]=159}
function X.normalize_lyrics(s)
    s=tostring(s or '')
    if s:sub(1,2)=='\255\254' or s:sub(1,2)=='\254\255' then
        local le=s:byte(1)==255;local a={};local i=3
        local function unit(k) local x,y=s:byte(k,k+1);return le and x+y*256 or x*256+y end
        while i+1<=#s do local v=unit(i);i=i+2;if v>=55296 and v<=56319 and i+1<=#s then local l=unit(i);if l>=56320 and l<=57343 then v=65536+(v-55296)*1024+l-56320;i=i+2 end end;if v>=55296 and v<=57343 then v=65533 end;a[#a+1]=utf8_char(v) end
        s=table.concat(a)
    end
    s=s:gsub('^\239\187\191','')
    local c=utf8_codes(s);if not c then return s end
    local a={};local suspicious=false
    for _,v in ipairs(c) do local b=v<=255 and v or win1252[v];if not b then return s end;a[#a+1]=string.char(b);if v==227 or v==228 or v==229 or v==230 or v==231 or v==232 or v==233 then suspicious=true end end
    if suspicious then local candidate=table.concat(a);local decoded=utf8_codes(candidate);if decoded then for _,v in ipairs(decoded) do if (v>=12352 and v<=12543) or (v>=13312 and v<=40959) then return candidate end end end end
    return s
end
function X.parse_lrc(s)
    s=X.normalize_lyrics(s)
    local timed,plain={},{};local delay=tonumber(s:match('%[offset:([%+%-]?%d+)%]')) or 0
    for line in s:gmatch('[^\r\n]+') do
        local text=line:gsub('^\239\187\191',''):gsub('%[%d+:%d+%.?%d*%]','');local found=false
        for m,sec in line:gmatch('%[(%d+):(%d+%.?%d*)%]') do timed[#timed+1]={time=math.max(0,tonumber(m)*60+tonumber(sec)+delay/1000),text=text};found=true end
        if not found and not line:match('^%[%a+:') and text~='' then plain[#plain+1]={text=text} end
    end
    table.sort(timed,function(a,b)return a.time<b.time end);return #timed>0 and timed or plain,#timed>0
end
function X.music_lyrics(p,track,duration)
    if X.lyric_path~=p then
        X.lyric_path=p;X.lyric_lines={};X.lyric_timed=false;X.lyric_scroll=0;X.lyric_manual=false;X.music_lyric_geometry=nil;X.remote_lyric_text=nil
        if p and not p:match('^%a[%w+.-]*://') then
            local stem=p:gsub('%.[^%.\\/]+$','');for _,ext in ipairs({'.lrc','.txt'}) do
                local f=io.open(stem..ext,'rb');if f then local s=f:read(262144) or '';f:close();X.lyric_lines,X.lyric_timed=X.parse_lrc(s);if #X.lyric_lines>0 then break end end
            end
        end
    end
    if #(X.lyric_lines or {})>0 then return X.lyric_lines,X.lyric_timed end
    local text=p and X.lrclib_lookup and X.lrclib_lookup(track or X.music_tags(),duration or gn('duration',0),track~=nil)
    if text then if X.remote_lyric_text~=text then X.remote_lyric_text=text;X.remote_lyric_lines,X.remote_lyric_timed=X.parse_lrc(text) end;return X.remote_lyric_lines,X.remote_lyric_timed end
    return {},false
end
-- Avoid resolving tags for thousands of offscreen rows. Search and the
-- renderer use the same title, resolved once per playlist snapshot.
local queue_row={__index=function(row,key)
    if key=='title' then
        local title=X.queue_track_title({filename=row.filename,title=row.source_title,id=row.id})
        row.title=title
        row.source_title=nil
        return title
    end
end}
local function prepare_queue_search()
    -- Use the time between focusing Search and typing to resolve offscreen
    -- titles. Yield to playback and abandon work if the snapshot changes.
    local cache=X.music_queue_cache
    if cache and #cache.all>=1000 and not cache.search and not cache.preparing and not X.jam_music_media() then
        local job={literal=true}
        local token={}
        cache.preparing=token
        X.schedule_catalog_work(function(checkpoint)
            for i,row in ipairs(cache.all) do
                if i%32==0 then checkpoint() end
                local text=(row.title..' '..(row.filename or '')):lower()
                job[i]=text
                if job.literal and text:find('[\227-\233]') then job.literal=false end
            end
        end,function()
            if not X.music_queue_searching or mode~='music' then
                if cache.preparing==token then cache.preparing=nil end
                return false
            end
            return X.music_queue_cache==cache and cache.preparing==token
        end,function()
            cache.search=job;cache.preparing=nil
            if X.query~='' then dirty=true;X.wake('background') end
        end,.002)
    end
end
-- Keep ambiguous streams and audio-only containers. Never probe files during paint.
local function queue_video(path)
    if not path or path=='' then return false end
    local remote=X.media_server_metadata and X.media_server_metadata(path)
    if remote and remote.kind then return remote.kind=='video' end
    if path:find('://',1,true) then path=path:match('^[^?#]*') end
    local ext=(path:match('%.([%w]+)$') or ''):lower()
    if not X.media_extensions or not X.media_extensions[ext] or X.audio_extensions[ext] then return false end
    local override=X.library and X.library.overrides and X.library.overrides[X.key(path)]
    return not override or override.kind~='Music'
end
local function filtered_queue(cache,q,checkpoint)
    local source=cache.all
    -- Reading aliases can match new terms that did not match a
    -- shorter query. Only narrow literal-only searches incrementally.
    if cache.literal and cache.q~='' and q:sub(1,#cache.q)==cache.q then source=cache.rows end
    local rows={}
    local prepared=cache.search
    local literal=true
    local needle=q:lower()
    local reading
    if not (prepared and prepared.literal) and X.reading_query and X.reading_matches then
        reading=X.reading_query(needle,checkpoint)
    end
    for i=1,#source do
        if checkpoint and i%32==0 then checkpoint() end
        local v=source[i]
        local text=prepared and prepared[v.display_index] or (v.title..' '..(v.filename or '')):lower()
        if literal and not (prepared and prepared.literal) and text:find('[\227-\233]') then literal=false end
        -- Aliases belong to the normalized, snapshot-owned row.
        if text:find(needle,1,true) or (not literal and reading and X.reading_matches(text,reading,v,checkpoint)) then
            rows[#rows+1]=v
        end
    end
    return {rows=rows,literal=literal}
end

local function schedule_queue_filter(cache,q)
    if cache.filtering and cache.filtering.q==q then return end
    local job={q=q}
    cache.filtering=job
    X.schedule_catalog_work(function(checkpoint)
        return filtered_queue(cache,q,checkpoint)
    end,function()
        local current=mode=='music' and X.music_queue_searching and X.query==q
            and X.music_queue_cache==cache and cache.filtering==job
        if not current and cache.filtering==job then cache.filtering=nil end
        return current
    end,function(result)
        cache.rows=result.rows;cache.literal=result.literal;cache.q=q;cache.filtering=nil
        dirty=true;X.wake('background')
    end,.002)
end

function X.music_queue_data()
    local room=X.jam_music_media()
    local q=X.query or ''
    if room then
        -- A room poll replaces the queue snapshot. Reuse its filtered rows for
        -- the transport, pointer handling and animation frames between polls.
        local snapshot=room.state.queue
        local rev=room.state.revision
        local cache=room.view_queue
        if cache and cache.q==q then
            if cache.source==snapshot then
                return cache.rows,cache.index,cache.movable
            end
            -- Polls replace the snapshot table even when the queue is unchanged.
            -- Preserve row table identity so clicks between poll and render stay valid.
            if rev~=nil and cache.revision==rev and cache.count==#snapshot then
                local same=true
                for i=1,#snapshot do
                    local a,b=snapshot[i],cache.snapshot[i]
                    if not b or a.id~=b.id or a.place~=b.place or a.title~=b.title then same=false;break end
                end
                if same then
                    cache.source=snapshot
                    return cache.rows,cache.index,cache.movable
                end
            end
        end
        local rows,index,movable,snap={},-1,0,{}
        for i,row in ipairs(snapshot) do
            snap[i]={id=row.id,place=row.place,title=row.title}
            local active=row.place=='current'
            if active then index=i-1 end
            if q=='' or X.match(row.title) then
                if row.place~='unavailable' then movable=movable+1 end
                rows[#rows+1]={id=row.id,title=row.title,place=row.place,current=active,display_index=i}
            end
        end
        room.view_queue={source=snapshot,snapshot=snap,revision=rev,count=#snapshot,q=q,rows=rows,index=index,movable=movable}
        return rows,index,movable
    end
    local index=gn('playlist-pos',-1)
    local count=gn('playlist-count',-1)
    local audio=X.audio_only and not idle() or false
    local cache=X.music_queue_cache
    -- A query changes the view, not the queue. Playlist events, tag
    -- revisions and selection changes still invalidate the source rows.
    if not cache or cache.audio~=audio or cache.position~=index or cache.count~=count or cache.rev~=X.index_rev
        or cache.library~=X.library or cache.reading_alias~=X.reading_alias or cache.reading_matches~=X.reading_matches
        or cache.reading_query~=X.reading_query then
        local raw=mp.get_property_native('playlist') or {}
        local all,selected={},-1
        for i=1,#raw do
            local v=raw[i]
            if (audio and i-1==index) or not queue_video(v.filename) then
                if i-1==index then selected=#all end
                local cd=X.cd_tags and X.cd_tags(v.filename or "")
                all[#all+1]=setmetatable({source_title=v.title,filename=v.filename,duration=cd and cd.len/75 or v.duration,
                    current=v.current,id=v.id,real_index=i-1,display_index=#all+1},queue_row)
            end
        end
        cache={rev=X.index_rev,library=X.library,reading_alias=X.reading_alias,reading_matches=X.reading_matches,
            reading_query=X.reading_query,index=selected,position=index,audio=audio,count=count,all=all,rows=all,q=''}
        X.music_queue_cache=cache
    end
    index=cache.index
    if not X.music_queue_searching then
        cache.search=nil;cache.preparing=nil;cache.filtering=nil
    elseif q~='' and mode=='music' and not cache.search and #cache.all>=1000 then
        prepare_queue_search()
        -- Don't expose old matches to keyboard actions during a pending query.
        if cache.preparing then return {},index,nil,true end
    end
    if cache.filtering and cache.filtering.q~=q then cache.filtering=nil end
    if q~=cache.q then
        if q=='' then
            cache.rows=cache.all
        else
            if X.music_queue_searching and mode=='music' and cache.search and not cache.search.literal then
                schedule_queue_filter(cache,q)
                return {},index,nil,true
            end
            local result=filtered_queue(cache,q)
            cache.preparing=nil
            cache.literal=result.literal
            cache.rows=result.rows
        end
        cache.q=q
    end
    return cache.rows,index
end
local function queue_view_current(rows,off)
    return mode=='music' and X.music_queue_offset==off and X.music_queue_data()==rows
end

local function select_queue_row(rows,n)
    X.music_queue_selected=n
    X.music_queue_selected_id=rows[n] and rows[n].id
end

local function queue_focus_index(rows,id)
    local current
    for i,row in ipairs(rows) do
        if id and row.id==id then return i end
        if row.current then current=i end
    end
    return current or (#rows>0 and 1 or nil)
end

local function reveal_queue_row(n,count,total)
    local off=X.music_queue_offset or 0
    if n and count>0 then off=clamp(off,n-count,n-1) end
    X.music_queue_offset=clamp(off,0,math.max(0,total-count))
end

local function focus_queue()
    local rows,_,_,searching=X.music_queue_data()
    if searching then return end
    local n=queue_focus_index(rows)
    select_queue_row(rows,n)
    local g=X.music_queue_geometry
    if g then reveal_queue_row(n,g.count,#rows) end
end

function X.select_music_pane(pane)
    if X.inline_setting then X.settings_search_finish() end
    X.music_pane=pane
    X.music_queue_focus=pane=='queue'
    X.music_lyrics_focus=pane=='lyrics'
    if X.music_queue_focus then focus_queue() end
    dirty=true
end
function X.music_lyrics_focused()
    return not X.music_queue_focus and (X.music_lyrics_focus
        or X.music_pane=='lyrics' and X.music_geometry().tabs_y~=nil)
end
function X.music_focus_queue()
    if X.music_geometry().tabs_y then
        X.select_music_pane((X.music_pane or 'queue')=='queue' and 'lyrics' or 'queue')
        return
    end
    if X.music_queue_focus then
        local lyrics=X.music_lyric_geometry
        if lyrics and lyrics.h>0 and lyrics.total>0 then X.select_music_pane('lyrics');return end
        X.music_queue_focus=false;X.music_lyrics_focus=false
    elseif X.music_lyrics_focus then
        X.music_lyrics_focus=false
    else
        X.select_music_pane('queue');return
    end
    dirty=true
end
function X.music_queue_key(delta)
    local rows=X.music_queue_data()
    local g=X.music_queue_geometry
    if not g or g.count<1 or #rows==0 then return end
    local n=X.music_queue_selected
    if not n or not rows[n] or rows[n].id~=X.music_queue_selected_id then
        n=queue_focus_index(rows,X.music_queue_selected_id)
    end
    n=clamp(n+delta,1,#rows)
    select_queue_row(rows,n)
    reveal_queue_row(n,g.count,#rows)
    dirty=true
end

-- Never apply a key to a replacement row or to a hidden selection.
local function focused_queue_row()
    local g,n=X.music_queue_geometry,X.music_queue_selected
    if not g or not n or X.music_cover_zoom or X.music_queue_drag
        or n<=g.offset or n>g.offset+g.count or g.offset~=X.music_queue_offset then return end
    local rows=X.music_queue_data()
    if g.rows and g.rows~=rows then return end
    local row=rows[n]
    if row and row.id==X.music_queue_selected_id then return row end
end
function X.music_queue_activate()
    local row=focused_queue_row()
    if row then X.music_queue_action(row.id,'play') end
end
function X.music_queue_action(id,action,before)
    if not id then return end
    local guest=X.jam_music_media()
    if guest then
        if action=='play' and X.jam_can_control(guest) then X.jam_queue('select',id)
        elseif action=='remove' then X.jam_queue('remove',id)
        elseif (action=='up' or action=='down') and X.query=='' then X.jam_queue(action,id) end
        return
    end
    -- Validate both IDs against mpv before acting on a possibly stale view.
    local cache=X.music_queue_cache
    local playlist
    local function locate(wanted)
        if cache and cache.all then
            for i,item in ipairs(cache.all) do
                if item.id==wanted then
                    if gn('playlist/'..item.real_index..'/id',-1)==wanted then return item.real_index+1 end
                    break
                end
            end
        end
        playlist=playlist or mp.get_property_native('playlist') or {}
        for i,item in ipairs(playlist) do if item.id==wanted then return i end end
    end
    local index=locate(id)
    if not index then return end
    local active=not idle() and gn('playlist-pos',-1)==index-1
    local ok
    if action=='play' then
        ok=X.start_selection(active or mp.commandv('playlist-play-index',tostring(index-1)))
    elseif action=='remove' and not active then
        ok=mp.commandv('playlist-remove',tostring(index-1))
        if ok then toast(X.language_text('再生一覧から削除しました','Removed from queue')) end
    elseif (action=='up' or action=='down' or action=='drag') and (X.query or '')=='' then
        local rows=X.music_queue_data()
        local source,destination
        for i,row in ipairs(rows) do
            if row.id==id then source=i end
            if row.id==before then destination=i end
        end
        if not source then return end
        if action=='up' then destination=source-1
        elseif action=='down' then destination=source+2
        elseif before==false then destination=#rows+1 end
        if not destination or destination<1 or destination>#rows+1 or destination==source or destination==source+1 then return end
        local anchor=rows[destination]
        local pos=locate((anchor or rows[#rows]).id)
        if not pos then return end
        ok=mp.commandv('playlist-move',tostring(index-1),tostring(anchor and pos-1 or pos))
        if ok then X.music_queue_selected=destination>source and destination-1 or destination end
    end
    if ok then
        X.music_queue_cache=nil
        -- The next paint clamps again against the filtered count.
        X.music_queue_selected=clamp(X.music_queue_selected or 1,1,math.max(1,gn('playlist-count',0)))
        dirty=true
    end
end
-- Called only by the local queue row. Use the existing stable-ID operations,
-- never captured indexes, and re-check edges, visibility and role on activation.
function X.context_music_queue_local(row)
    local id=row and row.id
    local host=X.jam_room and X.jam_room()
    if host and (host.role~='host' or host.watch) then return {} end
    local function same_queue()
        if host then return X.jam_room()==host and host.role=='host' and not host.watch end
        return not X.context_room_busy()
    end
    if id==nil or not same_queue() then return {} end
    local function state()
        if mode~='music' or not same_queue() or X.music_queue_drag then return nil end
        local rows=X.music_queue_data()
        for i,item in ipairs(rows) do
            if item.id==id then return item,i,#rows end
        end
    end
    local function can_play() return state()~=nil end
    local function can_remove()
        local item=state()
        return item~=nil and (idle() or gn('playlist-pos',-1)~=item.real_index)
    end
    local function can_move(step)
        local item,i,total=state()
        return item~=nil and (X.query or '')=='' and i+step>=1 and i+step<=total
    end
    local function action(title,op,enabled)
        return {title=title,enabled=enabled,fn=function() if enabled() then X.music_queue_action(id,op) end end}
    end
    local actions={action('Play','play',can_play),
        action('Move up','up',function() return can_move(-1) end),
        action('Move down','down',function() return can_move(1) end),
        action('Remove from queue','remove',can_remove)}
    local filename=row.filename
    local function export_current()
        local item=state()
        return item~=nil and item.filename==filename
    end
    X.context_track_actions(actions,filename,export_current)
    if X.web_drag_actions and X.web_file_drag_key and X.web_file_drag_key(filename) then
        for _,entry in ipairs(X.web_drag_actions(filename,export_current) or {}) do
            actions[#actions+1]=entry
        end
    end
    return actions
end

local function draw_queue_grip(id,left,y,height,muted,dragging,begin)
    local shade=(hover_id==id or dragging) and C.lcd or mix(C.edge,muted,.51)
    for gy=-1,1 do
        for gx=0,1 do rect(left+9+gx*4,y+height/2+gy*4-1,2,2,shade) end
    end
    hit(id,left,y,25,height,begin)
end

-- Preserve mpv's insertion-before index for the drop. The preview uses
-- final row positions so the lifted song can animate across its neighbours.
local function queue_lift(rows,off,visible)
    local d=X.music_queue_drag
    if visible==0 or not d or not d.index or not d.from or not rows[d.from] or rows[d.from].id~=d.id then return end
    local target=d.index>d.from and d.index-1 or d.index
    if target~=d.target then
        d.origin=d.position or d.from
        d.target=target
        d.started=mp.get_time()
    end
    local duration=math.min(.12,X.motion_ms()*.00065)
    local t=duration>0 and clamp((mp.get_time()-d.started)/duration,0,1) or 1
    d.position=target+(d.origin-target)*(1-t)^3
    if t<1 then active_animation=true end
    return d,clamp(d.position-off,1,visible)
end

function X.music_queue_drag_update(x,y,scroll)
    local drag,g=X.music_queue_drag,X.music_queue_geometry
    if not drag or not g or not g.top then return end
    if g.pending then drag.index=nil;return end
    local end_y=g.top+math.min(g.total-g.offset,g.count)*g.pitch
    if x<g.x or x>=g.x+g.w or y<g.top-8 or y>end_y+8 then
        drag.index=nil;dirty=true;return
    end
    local off=g.offset
    local direction=y<g.top+9 and -1 or y>end_y-9 and 1 or 0
    if scroll and direction~=0 and mp.get_time()>=(drag.next_scroll or 0) then
        drag.next_scroll=mp.get_time()+.11
        off=clamp(off+direction,0,math.max(0,g.total-g.count))
        X.music_queue_offset=off
    end
    local target=clamp(off+math.floor((y-g.top)/g.pitch)+1,off+1,math.min(g.total,off+g.count))
    drag.index=target+(drag.from and target>drag.from and 1 or 0)
    if drag.room then
        local state=drag.room.state
        local before=state.queue[drag.index]
        if X.jam_music_media()~=drag.room or drag.room.offline or not state.interactive
            or drag.revision~=state.revision or before and before.place=='unavailable' then drag.index=nil end
    end
    dirty=true
end
function X.music_queue_drop(x,y)
    X.music_queue_drag_update(x,y,false)
    local drag=X.music_queue_drag
    X.music_queue_drag=nil
    if drag and drag.source and (X.music_queue_searching or X.query~='' or X.music_queue_data()~=drag.source) then return end
    if drag and drag.index then
        if drag.from and drag.index~=drag.from and drag.index~=drag.from+1 then
            X.music_queue_drop_id=drag.id
            mp.add_timeout(.65,function()
                if X.music_queue_drop_id==drag.id then X.music_queue_drop_id=nil;dirty=true;X.wake() end
            end)
        end
        if drag.room then
            local rows=drag.room.state.queue
            local before=rows[drag.index]
            local previous=rows[drag.index-1]
            if (not before or before.id~=drag.id) and (not previous or previous.id~=drag.id) then
                X.jam_queue('move',drag.id,nil,before and before.id)
            end
        else
            local rows=X.music_queue_data()
            local before=rows[drag.index]
            X.music_queue_action(drag.id,'drag',before and before.id or false)
        end
    end
end
function X.music_queue_edit(action)
    if mode~='music' or not X.music_queue_focus or not X.music_queue_geometry or X.music_cover_zoom
        or X.inline_setting or X.editing or X.dialog then return end
    if action=='clear' then if not X.jam_music_media() then X.music_queue_confirm_clear() end;return end
    local row=focused_queue_row()
    if row then X.music_queue_action(row.id,action) end
end
local function can_clear_queue()
    X.music_queue_data()
    local cache=X.music_queue_cache
    return cache and #cache.all>((idle() or cache.index<0) and 0 or 1)
end
function X.music_queue_confirm_clear()
    if can_clear_queue() then set_mode('music-queue-clear') end
end
function X.music_queue_clear_rows()
    return {
        {j='取消',title='Cancel',fn=back},
        {j='再生一覧を消去',title='Clear queue',fn=function()
            local ok
            -- Rebuild on confirmation, then remove backwards so hidden videos survive.
            if X.jam_music_media() then return end
            X.music_queue_cache=nil
            X.music_queue_data()
            local cache=X.music_queue_cache
            if #cache.all<cache.count then
                local keep=not idle() and cache.position
                for i=#cache.all,1,-1 do
                    local row=cache.all[i]
                    if row.real_index~=keep then
                        if gn('playlist/'..row.real_index..'/id',-1)~=row.id then ok=false;break end
                        ok=mp.commandv('playlist-remove',tostring(row.real_index))
                        if not ok then break end
                    end
                end
            elseif idle() then
                -- playlist-clear preserves mpv's selected entry, even when idle.
                local count=gn('playlist-count',0)
                for i=count-1,0,-1 do
                    ok=mp.commandv('playlist-remove',tostring(i))
                    if not ok then break end
                end
            else
                if gn('playlist-count',0)>1 then ok=mp.commandv('playlist-clear') end
            end
            if ok then
                X.music_auto_dj_suppress()
                X.music_queue_offset=0;X.music_queue_selected=1;X.music_queue_cache=nil
                toast(X.language_text('再生一覧を消去しました','Queue cleared'))
            end
            back()
        end},
    }
end
function X.draw_music_queue_clear()
    local rows=X.music_queue_clear_rows()
    local w,h=X.layout.dialog(560,186)
    local x,y=frame(w,h,'再生一覧を消去','Clear queue?')
    local j,e='再生中の曲以外をすべて削除します。','Remove all tracks except the one playing.'
    if idle() then j,e='再生一覧の曲をすべて削除します。','Remove all queued tracks.' end
    pair(x+18,y+68,j,e,16,C.pearl,C.mute,7,{x+18,y+64,x+w-18,y+123})
    X.role_soft(x+12,y+138,w-24,{
        {rows[1].j,rows[1].title,rows[1].fn,sel==1},
        {rows[2].j,rows[2].title,rows[2].fn,sel==2},
    })
end
function X.music_queue_scroll(delta)
    local g=X.music_queue_geometry;if not g or g.pending then return end
    X.music_queue_offset=clamp((X.music_queue_offset or 0)+delta,0,math.max(0,g.total-g.count));dirty=true
end
local queue_search_row={}
X.music_queue_search_row=queue_search_row
local function close_queue_search()
    X.settings_search_finish()
    X.query='';X.music_queue_searching=nil;X.music_queue_offset=0;dirty=true
end
local function queue_search_down(inline)
    local q,g=X.query or '',X.music_queue_geometry
    if mode~='music' or inline.text~=q or not g or g.query~=q or g.pending or g.count<1
        or X.music_cover_zoom or X.music_queue_drag then return end
    local rows,_,_,pending=X.music_queue_data()
    if pending or rows~=g.rows or #rows==0 then return end
    local n=queue_focus_index(rows,X.music_queue_selected_id)
    X.settings_search_finish()
    inline.commit(inline.text)
    X.music_pane='queue';X.music_queue_focus=true
    select_queue_row(rows,n)
    reveal_queue_row(n,g.count,#rows)
    return true
end
function X.music_queue_search_begin(keyboard)
    if X.editing or X.dialog then return end
    local from_lyrics=keyboard and X.music_pane=='lyrics' and X.music_geometry().tabs_y
    X.music_queue_searching=true
    prepare_queue_search()
    X.inline_begin(queue_search_row,X.query or '',function(v)
        X.query=tostring(v or '');X.music_queue_offset=0
        if X.query=='' then X.music_queue_searching=nil end
        dirty=true
    end,120,function(v)
        X.query=tostring(v or '');X.music_queue_offset=0;dirty=true
    end,X.language_text('再生一覧を検索…','Search queue…'),function()
        X.query='';X.music_queue_searching=nil;X.music_queue_offset=0;dirty=true
        if from_lyrics then X.music_pane='lyrics';X.music_queue_focus=false end
    end)
    if X.inline_setting then
        X.settings_search_anchor=nil
        X.inline_setting.on_down=queue_search_down
        if from_lyrics then X.music_pane='queue' end
    end
end
function X.music_lyric_set(offset)
    local g=X.music_lyric_geometry
    if not g or g.total<=g.count then return end
    X.lyric_scroll=clamp(math.floor(offset),0,math.max(0,g.total-g.count));X.lyric_manual=g.timed;dirty=true
end
function X.music_lyric_scroll(delta)
    local g=X.music_lyric_geometry
    if g then
        local offset=(X.lyric_manual or not g.timed) and (X.lyric_scroll or 0) or g.first-1
        X.music_lyric_set(offset+delta)
    end
end
function X.music_lyric_follow()
    X.lyric_manual=false;dirty=true
end
local function music_size(normal,compact)
    return math.floor(normal+(compact-normal)*(X.readability and X.readability() or 0)+.5)
end

function X.music_queue_pitch()
    return math.max(24,math.floor(music_size(28,34)*clamp(tonumber(prefs.text_scale) or 100,80,120)/100))
end

function X.music_queue_window(index,cap,filtered,rows)
    local old=X.music_queue_geometry
    if rows and X.music_queue_focus and not X.music_queue_drag then
        local n=X.music_queue_selected
        if not n or not rows[n] or rows[n].id~=X.music_queue_selected_id then
            n=queue_focus_index(rows,X.music_queue_selected_id)
            select_queue_row(rows,n)
            reveal_queue_row(n,cap,#rows)
        elseif old and (old.pending or old.rows and old.rows~=rows) then
            reveal_queue_row(n,cap,#rows)
        end
        if input_mode=='keyboard' and n then
            if not X.music_queue_geometry then reveal_queue_row(n,cap,#rows) end
            X.music_queue_last=index
        end
    end
    local off=X.music_queue_offset or 0
    if X.music_queue_last~=index then
        X.music_queue_last=index
        return filtered and 0 or math.max(0,index-math.floor(math.max(0,cap-1)/3))
    end
    -- Only follow an item that was in view before the pane shrank.
    if old and cap<old.count and not X.music_queue_drag and off==old.offset then
        local focus=X.music_queue_focus and X.music_queue_selected
        local target=focus and focus-1 or not filtered and index
        if target and target>=off+cap and target<off+old.count then
            return target-cap+1
        end
    end
    return off
end

local function heading(x,y,w,j,e,detail,actions)
    -- The pane owns the outer rim, including the header corners.
    local top=mix(C.chrome,C.pearl,.055)
    local base=mix(C.panel,C.deep,.23)
    grad(x+2,y+2,w-4,23,top,base)
    local body=mix(C.panel,C.deep,.34)
    local shade=.44*X.bevel_shadow_strength()
    if shade>0 then X.finished_gradient(x+2,y+25,w-4,5,mix(body,C.black,shade),body,5) end
    local reserve=actions or (detail and math.min(w*.4,X.text_width(tostring(detail),10,NUM,false)+20) or 8)
    X.label(x+10,y+13,X.language_text(j,e),12,C.pearl,4,EN,{x+8,y,x+w-reserve,y+25},false,true)
    if detail then X.label(x+w-9,y+13,detail,10,C.mute,6,NUM,{x+w-reserve,y,x+w-7,y+25},false,true) end
end
local function pane_body(x,y,w,h,transparent,now_playing)
    if h<=2 then return end
    local strength=X.bevel_shadow_strength()
    local key,first
    if surface_cache and not X.resize_until and not X.music_entering then
        key=table.concat({'music-pane',x,y,w,h,shift or 0,transparent and 1 or 0,now_playing and 1 or 0,strength,C.chrome,C.pearl,prefs.bevel_strength,
            C.panel,C.deep,C.black,C.edge,C.line,prefs.material,prefs.color_theme,prefs.gradient_quality},':')
        if surface_cache[key] then add(surface_cache[key]);return end
        first=#layers
    end
    X.shadow(x,y,w,h,strength)
    if transparent then
        local rim=mix(C.line,C.edge,.45)
        rect(x,y,w,1,rim)
        rect(x,y+h-1,w,1,rim)
        rect(x,y+1,1,h-2,rim)
        rect(x+w-1,y+1,1,h-2,rim)
    elseif now_playing then
        bevel(x,y,w,h,mix(C.panel,C.chrome,.64),mix(C.deep,C.black,.14),'framed')
    else
        bevel(x,y,w,h,mix(C.panel,C.deep,.34),mix(C.deep,C.black,.25),'framed')
    end
    if key then surface_store(key,first) end
end
local function music_button(id,x,y,w,h,j,e,fn,selected,icon_name)
    local pane=id=='pane-queue' or id=='pane-lyrics'
    if pane or id=='music-albums' or id=='music-details' or id=='music-media-options' then
        local fg,sink=X.action_key_face(id,x,y,w,h,not pane and selected,pane and selected,'satin')
        X.key_caption(x,y,w,h,j,e,fg,sink)
        hit(id,x,y,w,h,fn)
        return
    end
    button(id,x,y,w,h,j,e,fn,selected,nil,nil,nil,nil,icon_name)
end
local function icon_button(id,x,y,w,h,k,j,e,fn,selected,unavailable)
    local face_id=unavailable and (id..'-disabled') or id
    local fg,_,sink=X.button_face(face_id,x,y,w,h,false,nil,nil,nil,fn and .32 or 0)
    if not fn then fg=C.mute end
    local cx,cy=x+w/2,y+h/2+sink
    local unlit=unavailable or (k=='repeat' or k=='shuffle') and not selected and not focused(id,false)
    if not X.ui_icon(k,cx,cy,X.control_icon_size(w,h,k),fg=='000000',fg,unlit,unavailable) then
        X.label(cx,cy,X.language_text(j,e),10,fg,5,EN,{x,y,x+w,y+h})
    end
    if fn then hit(id,x,y,w,h,fn) end
end
local function match_music_thumb(reference,x,y,w,h)
    if not reference or reference.w~=w or reference.h~=h then return false end
    local sx,sy=(X.osd_w or W)/W,(X.osd_h or H)/H
    -- Reuse the seek face at the same raster phase, translating by whole
    -- physical pixels rather than rounding a second independent bevel.
    local dx=math.floor((x-reference.x)*sx+.5)/sx
    local dy=math.floor((y-reference.y)*sy+.5)/sy
    local function position(px,py)
        return string.format('\\pos(%.8f,%.8f)',tonumber(px)+dx,tonumber(py)+dy)
    end
    for i=reference.first,reference.last do
        add((layers[i]:gsub('\\pos%((%-?%d+),(%-?%d+)%)',position)))
    end
    return true
end
local function music_slider(x,y,w,h,value,thumb,seek,reference)
    if w<12 then return end
    local knob=math.min(12,math.floor(w*.25))
    local at=math.floor((w-knob)*clamp(value,0,1)+.5)
    if seek and X.menu_gpu_seek and X.menu_gpu_seek(x,y,w,h,at,knob,thumb) then X.menu_gpu_used=true;return knob end
    local center=math.floor(h/2)
    grad(x,y+center-2,w,5,C.deep,C.chrome)
    if at>0 then grad(x,y+center-1,at+knob/2,3,C.lcd,C.jade) end
    if thumb then
        -- The face rounds to layout units. Extend its backing by one physical pixel.
        local dx,dy=W/(X.osd_w or W),H/(X.osd_h or H)
        local l,t=math.floor(x+at+.5),math.floor(y+shift-.5)
        if match_music_thumb(reference,l,t,knob,h) then return knob end
        local first=seek and #layers+1
        local r,b=l+knob,t+h+2
        local function unit(v) return math.floor(v*64+.5) end
        l,t,r,b=unit(l-dx),unit(t-dy),unit(r+dx),unit(b+dy)
        add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\p7\\1c&H%s&}m %d %d l %d %d %d %d %d %d{\\p0}',rgb(C.black),l,t,r,t,r,b,l,b))
        local kx,kw=x+at,knob
        grad(kx,y-1,kw,h+2,mix(C.chrome,C.pearl,.65),mix(C.chrome,C.black,.42))
        if kw>4 then
            grad(kx+1,y,kw-2,h,mix(C.chrome,C.lcd,.52),mix(C.chrome,C.jade,.22))
            grad(kx+2,y+1,kw-4,h-2,mix(C.lcd,C.pearl,.48),mix(C.chrome,C.jade,.46))
        end
        if first and #layers>=first then
            return knob,{first=first,last=#layers,x=math.floor(x+at+.5),y=math.floor(y+shift-.5),w=knob,h=h}
        end
    end
    return knob
end
function X.music_media_options(p,title,ready)
    if not ready then
        X.index_records(function()
            if mode=='music' and absolute(gp('path',''))==p then X.music_media_options(p,title,true) end
        end)
        return
    end
    local album=X.library_album_for_track(p)
    local rows={}
    if album then
        rows[#rows+1]={title='Open album',sub=album.title,fn=function()
            back()
            X.open_track_album(album.album_key)
        end}
    end
    if album and #album.members>1 then
        rows[#rows+1]={title='Play album',sub=album.title,fn=function()
            back()
            X.collection_queue(album,true)
        end}
        rows[#rows+1]={title='Queue album',sub=album.title,fn=function()
            back()
            X.collection_queue(album,false)
        end}
    end
    if X.tag_editor_action and not (X.room_music_guest and X.room_music_guest()) then
        local entry=X.tag_editor_action(p,function() return absolute(gp('path',''))==p end)
        if entry then rows[#rows+1]=entry end
    end
    if absolute(gp('path',''))==p then
        if not X.context_room_busy() then
            rows[#rows+1]={title='Sleep timer',sub=X.sleep_status(),sleep_status=true,fn=X.sleep_open}
        end
        rows[#rows+1]={title='Media information',sub='Codec, tracks and rendering',fn=function()
            back()
            set_mode('media-info')
        end}
    end
    rows[#rows+1]={title='Open containing folder',sub='',fn=function() X.reveal_in_folder(p) end}
    X.music_option_rows=rows
    X.music_option_title=title
    set_mode('music-media-options')
end

local function music_header(p,guest)
    grad(0,0,W,48,C.chrome,C.deep)
    txt(16,5,'K A I R O',22,C.pearl,7,THIN,nil,false,false,C.pearl,nil,.35);txt(18,30,X.language_text('音楽','MUSIC SYSTEM'),9,C.mute,7,EN,nil,false,false,C.mute,nil,.20)
    local show_visualizer=not guest or guest.native_music
    local n=show_visualizer and 4 or 3
    local available=W>=800 and W/2-54 or W-138
    local bw=math.min(100,math.floor((available-p-5*(n-1))/n))
    if show_visualizer then
        music_button('music-visualizer',W-p-4*bw-15,8,bw,32,'可視化','Visualizer',
            function() set_mode('music-visualizer') end,prefs.visualizer~='Off')
    end
    music_button('music-jams',W-p-3*bw-10,8,bw,32,guest and 'ルーム' or 'ジャム',guest and 'Room' or 'Jams',X.jam_open,false,'jams')
    music_button('music-settings',W-p-2*bw-5,8,bw,32,'設定','Settings',function() X.open_settings('Music') end)
    music_button('music-menu',W-p-bw,8,bw,32,'メニュー','Menu',home)
end

local function draw_lyrics(lx,ly,lw,lh,file,pos,force_header,track,duration,seek)
    local lines,timed=X.music_lyrics(file,track,duration)
    local header=(force_header or (timed and X.lyric_manual)) and 25 or 0
    pane_body(lx,ly,lw,lh)
    if input_mode=='keyboard' and lw>6 and lh>6 and X.music_lyrics_focused() and X.focus_ring then
        X.focus_ring(lx+2,ly+2,lw-4,lh-4)
    end
    if header>0 then
        local position=not X.lyric_manual and timed and #lines>0 and clock(pos) or nil
        heading(lx,ly,lw,'歌詞','LYRICS',position)
    end
    local body_y,body_h=ly+header,lh-header
    local pitch=math.max(23,math.floor(music_size(27,30)*clamp(tonumber(prefs.text_scale) or 100,80,120)/100));local n=X.layout.capacity(body_h-5,pitch,0);local active=0
    if timed then local lo,hi=1,#lines;while lo<=hi do local mid=math.floor((lo+hi)/2);if lines[mid].time<=pos then active=mid;lo=mid+1 else hi=mid-1 end end end
    X.next_lyric_time=timed and lines[active+1] and lines[active+1].time or nil
    local first=timed and not X.lyric_manual and clamp(active-math.floor(n/2),1,math.max(1,#lines-n+1)) or clamp(1+(X.lyric_scroll or 0),1,math.max(1,#lines-n+1))
    X.music_lyric_geometry={x=lx,y=ly,w=lw,h=lh,total=#lines,count=n,timed=timed,first=first}
    if timed and X.lyric_manual then
        local id='music-lyric-follow'
        local fw=math.min(115,lw*.36)
        local x,y,h=lx+lw-fw-5,ly+3,19
        local fg,sink=X.action_key_face(id,x,y+1,fw,h-2,false,false,'home_satin')
        X.key_caption(x,y,fw,h,'同期に戻る','Follow',fg,sink)
        hit(id,x,y,fw,h,X.music_lyric_follow)
    end
    if #lines==0 then
        local message=file and file~='' and X.language_text('歌詞がありません','No lyrics available')
            or X.language_text('曲を再生すると歌詞が表示されます','Play a track to see its lyrics')
        X.label(lx+lw/2,body_y+body_h/2,message,13,C.mute,5,EN,{lx+10,body_y,lx+lw-10,ly+lh},false,true)
    end
    local lyric_w=lw-X.layout.scroll_gutter(#lines,n,10)
    local visible=math.min(n,#lines)
    local inset=math.max(3,math.floor((body_h-visible*pitch)/2))
    local highlight=mix(C.jade,C.pearl,.45)
    local normal=mix(C.mute,C.pearl,active>0 and .28 or .45)
    for j=1,n do
        local i=first+j-1
        local v=lines[i]
        if not v then break end
        local y=body_y+inset+(j-1)*pitch
        local current=i==active
        local distance=math.abs(i-active)
        local ink=current and highlight or timed and active>0 and mix(normal,C.panel,math.min(.35,math.max(0,distance-1)*.095)) or normal
        if timed and seek and not current and hover_id=='music-lyric'..i then ink=C.pearl end
        X.label(lx+lyric_w/2,y+pitch/2,v.text,current and music_size(17,21) or music_size(14,18),ink,5,
            'KAIRO_MEDIA',{lx+7,y,lx+lyric_w-7,y+pitch},current,true)
        if timed and seek then hit('music-lyric'..i,lx+5,y,lyric_w-10,pitch,function() X.music_lyric_follow();seek(v.time) end) end
    end
    if body_h>28 then X.scrollbar('scroll-music-lyrics',lx,lx+lw-6,body_y+3,body_h-6,#lines,n,first-1,X.music_lyric_set) end
end

local function guest_search(track)
    local function clean(value)
        return (tostring(value or ''):gsub('[%c%s]+',' '):match('^%s*(.-)%s*$'))
    end
    local artist,album=clean(track.artist),clean(track.album)
    if artist=='Unknown artist' then artist='' end
    local has_album=album~='' and album~='Unknown album'
    local term=has_album and album or clean(track.title)
    if term=='' or term:match('^%a[%w+.-]*://') then return end
    local query=artist~='' and artist~=term and artist..' '..term or term
    if #query>256 then query=term end
    if #query>256 then query=query:sub(1,257):gsub('[%z\1-\127\194-\244][\128-\191]*$','') end
    local function search()
        local r=X.jam_room and X.jam_room()
        local function find() X.soulseek_open(query) end
        if r and r.transport and X.share_room then X.share_room(r,find) else find() end
    end
    return {has_album and 'アルバムを入手' or '曲を検索',has_album and 'Get this album' or 'Find track',search,id='music-jam-soulseek'}
end

function X.draw_music_art(guest,file,x,y,cover_size)
    local cover,cover_item=false,nil
    if guest then
        cover=X.jam_draw_cover(guest,x,y,cover_size)
    elseif file and prefs.thumbnails=='yes' then
        local is_web=file:match('^%a[%w+.-]*://') or file:match('^ytdl://')
        local cd=X.cd_tags and X.cd_tags(file)
        if cd then
            cover_item=cd.cover
        elseif X.media_server_is_uri and X.media_server_is_uri(file) then
            cover_item=X.media_server_playback_art(file)
        elseif is_web then
            local _,art=X.online_display(file:gsub('^ytdl://',''),nil,true)
            if art then art.preview_shape='music-cover';cover_item=art end
        else
            cover_item={path=absolute(file),duration=0,silent_preview=true,preview_shape='music-cover'}
        end
        if cover_item then
            cover=X.thumb(cover_item,x,y,cover_size,cover_size)
        end
    end
    return cover,cover_item
end

local queue_meter_frame,queue_meter_state

local function queue_meter_can_animate()
    return mode=='music' and not X.quitting and not X.tray_hidden and not X.window_minimized
        and not X.buffering and not X.resize_until and not X.music_entering
        and not X.music_cover_zoom and not X.music_visualizer_full and not X.osd_event
        and not X.music_queue_drag and not X.inline_setting and not X.editing and not X.dialog
        and not X.dropdown and not X.library_popup and not X.music_queue_searching
        and (not X.query or X.query=='') and X.motion_ms()>0
end

local function queue_meter_height(t,i,rest)
    local wave=math.sin(t*2*math.pi*(.60+i*.14)+math.rad(i*119))
    return clamp(rest+2*wave,3,13)
end

function X.clear_queue_meter()
    queue_meter_state=nil
    if X.queue_meter_image_clear then return X.queue_meter_image_clear() end
end

local function queue_meter_upload(q,now)
    if not X.queue_meter_image then return false end
    return X.queue_meter_image(q,queue_meter_height(now,0,8),queue_meter_height(now,1,13),queue_meter_height(now,2,6))
end

function X.queue_meter_interval(now)
    local q=queue_meter_state
    if q and queue_meter_can_animate() then return math.max(.001,q.due-now) end
end

function X.queue_meter_tick(now)
    local q=queue_meter_state
    if not q then return end
    local g=q.guest
    if not queue_meter_can_animate() or X.canvas_live
        or not (g and not g.offline and g.state and g.state.status=='playing'
            or not g and not gb('pause',false)) then
        if X.clear_queue_meter() and mode=='music' and not X.tray_hidden
            and not X.window_minimized then dirty=true end
        return
    end
    if now+.001<q.due then return end
    q.due=now+1/30
    if not queue_meter_upload(q,now) then
        X.clear_queue_meter()
        queue_meter_frame='failed'
        dirty=true
    end
end

local function draw_queue_playing_meter(x,middle,face,ink,still,seekable,guest)
    local tint=ink
    if not X.buffering and not (guest and guest.offline) then
        local accent=mix(C.jade,ink,.38)
        tint=X.readable_ink(accent,face)
        if tint~=accent then tint=X.readable_ink(mix(C.jade,ink,.66),face) end
    end
    local animating=not still and seekable and queue_meter_can_animate()
    if animating and X.canvas_live then
        if X.menu_gpu_meter and not (X.osd_covers_meter and X.osd_covers_meter(x+9,middle))
            and X.menu_gpu_meter(x+9,middle,tint) then return end
    elseif animating and X.queue_meter_image then
        local position=middle+shift
        local q=queue_meter_state
        if not q or q.x~=x or q.y~=position or q.ink~=tint or q.guest~=guest then
            local now=X.frame_time or mp.get_time()
            q={x=x,y=position,ink=tint,guest=guest,due=now+1/30}
            if not queue_meter_upload(q,now) then q=nil end
        end
        if q then
            queue_meter_state=q
            queue_meter_frame=true
            return
        end
    end
    for bar=1,3 do
        local bh=still and 3 or (bar==2 and 13 or bar==1 and 8 or 6)
        rect(x+5+bar*4,middle-bh/2,2,bh,tint)
    end
end

function X.draw_music()
    queue_meter_frame=nil
    X.next_lyric_time=nil
    local guest,track,jam_pos,jam_duration=X.jam_music_media()
    local g=X.music_geometry()
    local p=g.pad
    local tags=guest and (track or {}) or X.music_tags()
    local loaded=guest and track~=nil or not guest and not idle() and X.audio_only
    local title=loaded and (tags.title or gp('media-title','')) or X.language_text('楽曲を選択','Choose a track')
    local artist=loaded and (X.music_tag_list(tags.artist) or X.language_text('不明なアーティスト','Unknown artist')) or ''
    local album=loaded and (tags.album or '') or ''
    local pos,dur,paused
    if guest then
        pos,dur,paused=jam_pos or 0,jam_duration or 0,guest.state.status=='paused'
    else
        pos,dur,paused=loaded and X.timeline_position() or 0,loaded and gn('duration',0) or 0,gb('pause',false)
    end
    local editable=guest and guest.state.interactive and not guest.offline
    local interactive=guest and X.jam_can_control(guest)
    local seekable=dur>0 and (not guest or interactive and track.can_seek~=false and not track.live)
    local viewport=g.viewport
    if viewport then
        local x,y,w,h=viewport.x,viewport.y,viewport.w,viewport.h
        rect(0,0,W,y,C.bg)
        rect(0,y,x,h,C.bg)
        rect(x+w,y,W-x-w,h,C.bg)
        rect(0,y+h,W,H-y-h,C.bg)
    else rect(0,0,W,H,C.bg) end
    music_header(p,guest)
    local ax,ay=p,g.top;local as=g.art
    pane_body(ax,ay,g.left,g.infoh,false,true)
    local inset=math.max(4,math.floor(as*.045))
    local cover_size=as-inset*2
    bevel(ax+inset-2,ay+inset-2,cover_size+4,cover_size+4,C.deep,C.chrome,1)
    grad(ax+inset,ay+inset,cover_size,cover_size,C.deep,C.panel)
    local file=loaded and not guest and gp('path') or nil
    local cover,cover_item=X.draw_music_art(guest,file,ax+inset,ay+inset,cover_size)
    -- A guest cover is already a raw Jam overlay, not a local thumbnail.
    local zoomable=cover_item or guest and cover
    if zoomable then
        if hover_id=='music-cover' then rect(ax+inset-1,ay+inset-1,cover_size+2,1,C.jade);rect(ax+inset-1,ay+inset+cover_size,cover_size+2,1,C.jade);rect(ax+inset-1,ay+inset-1,1,cover_size+2,C.jade);rect(ax+inset+cover_size,ay+inset-1,1,cover_size+2,C.jade) end
        hit('music-cover',ax+inset,ay+inset,cover_size,cover_size,function() X.music_cover_zoom=not X.music_cover_zoom;dirty=true end)
        hits[#hits].export_path=file
        if file and X.context_attach then X.context_attach(hits[#hits],function() return X.context_playback(file) end) end
    end
    if not cover then
        -- Use the bundled navigation atlas even on installs without the old 128px bank.
        local disc=math.min(cover_size*.76,86*W/math.max(1,X.osd_w or W))
        icon(ax+as/2,ay+as/2,'music',C.pearl,C.deep,disc)
    end
    local tx=ax+as+14;local right=p+g.left;local clip={tx,ay,right-9,ay+g.infoh};local tw=right-tx-9
    local extra=loaded and not guest and math.max(0,g.infoh-150) or 0
    local label_y=ay+math.floor(extra*.46)
    X.label(tx,label_y+13,guest and X.jam_status_text(guest) or loaded and (paused and X.language_text('一時停止','PAUSED') or X.language_text('再生中','NOW PLAYING')) or X.language_text('音楽','MUSIC'),11,C.jade,4,EN,clip)
    X.label(tx,label_y+23,title,music_size(math.min(25,math.max(14,tw/12)),26),C.pearl,7,'KAIRO_MEDIA',clip,false,true)
    X.label(tx,label_y+52,artist,music_size(14,18),C.pearl,7,'KAIRO_MEDIA',clip,false,true)
    if file and (X.arm_file_drag or X.context_attach) then
        hit('music-title',tx,label_y+21,tw,47,function() end)
        hits[#hits].export_path=file
        if X.context_attach then X.context_attach(hits[#hits],function() return X.context_playback(file) end) end
    end
    if guest and album~='' then
        X.label(tx,ay+72,album,music_size(12,16),mix(C.mute,C.pearl,.45),7,'KAIRO_MEDIA',clip,false,true)
    elseif album~='' then
        local album_hot=hover_id=='music-current-album'
        X.label(tx,label_y+73,album..'  ›',music_size(12,16),album_hot and C.jade or mix(C.mute,C.pearl,.45),7,'KAIRO_MEDIA',clip,false,true)
        hit('music-current-album',tx,label_y+70,math.max(0,clip[3]-tx),21,function()
            local current_path=gp('path','')
            if current_path~='' then
                X.index_records(function()
                    if mode~='music' or gp('path','')~=current_path then return end
                    local record=X.records_by_key[X.key(absolute(current_path))]
                    if record and record.kind=='Music' then
                        X.open_library()
                        X.nav_to(X.nav_index('albums'))
                        X.route('albums',nil,nil,nil,record.album_key)
                    else X.open_library();X.nav_to(X.nav_index('albums')) end
                end)
                return
            end
            X.open_library()
            X.nav_to(X.nav_index('albums'))
        end)
        hits[#hits].export_album=file
    end
    if not loaded and not guest then
        local hint=X.language_text('ファイルを開くかアルバムを選択','Open media or browse Albums')
        local lines=X.wrap_readable(hint,math.max(1,tw-4),11,EN,false)
        local pitch=math.min(21,math.floor((g.infoh-60-(g.infoh>=140 and 34 or 0))/2))
        for i=1,math.min(2,#lines) do
            local top=ay+56+(i-1)*pitch
            X.label(tx,top,lines[i],11,mix(C.mute,C.pearl,.3),7,EN,{tx,top,right-9,top+pitch},false,true)
        end
    end
    local received=guest and guest.listener_ready and guest.audio_info
    if (received or not guest and loaded) and g.infoh>=112 then
        local obs=X.obs_prop
        local ap=received
        if not ap then
            if obs then ap=obs('audio-params',nil,mp.get_property_native) else ap=mp.get_property_native('audio-params') end
            ap=ap or {}
        end
        local kbps=received and received.kbps
        if not kbps then
            local now=X.frame_time or (mp and mp.get_time and mp.get_time())
            local b=X.music_bitrate_sample
            if not now or not b or b.file~=file or now-b.at>=1 then
                kbps=math.floor(gn('audio-bitrate',0)/1000)
                if now then X.music_bitrate_sample={file=file,at=now,kbps=kbps} end
            else
                kbps=b.kbps
            end
        end
        local format=received and received.codec or (obs and obs('audio-codec-name','',gp) or gp('audio-codec-name','') or ''):upper()
        if received and guest.native_audio and guest.native_audio.pcm then
            format=({s16le='PCM 16-bit',s32le='PCM 32-bit',floatle='PCM Float'})[guest.native_audio.pcm] or 'PCM'
        end
        if (ap.samplerate or 0)>0 then format=format..'  /  '..string.format('%.1f kHz',ap.samplerate/1000) end
        if kbps>0 then format=format..'  /  '..kbps..' kbps' end
        -- Variable bitrate changes on nearly every update. Measure a stable
        -- digit template once instead of allocating a libass overlay per value.
        local template=format:gsub('%d','8')
        local fitted,size=X.fit_text(template,math.max(0,tw-2),10,NUM,false,true)
        if fitted==template then txt(tx,label_y+94,format,size,mix(C.mute,C.pearl,.4),7,NUM,clip,false,true,nil,true)
        else X.label(tx,label_y+94,format,10,mix(C.mute,C.pearl,.4),7,NUM,clip,false,true) end
    end
    local current_path=file or ''
    local has_media_options=current_path~='' and not current_path:match('^%a[%w+.-]*://')
    local wide_actions=g.infoh>=140 and tw>=(has_media_options and 198 or 74)
    local function media_options() X.music_media_options(absolute(current_path),title) end
    if wide_actions then
        local by=ay+g.infoh-34
        local count=has_media_options and 3 or 2
        local ww=(tw-6*(count-1))/count
        music_button('music-albums',tx,by,ww,28,'アルバム','Albums',function() X.open_library();X.nav_to(X.nav_index('albums')) end)
        music_button('music-details',tx+ww+6,by,ww,28,'楽曲情報','Details',function() set_mode('music-details') end)
        if has_media_options then
            music_button('music-media-options',tx+2*(ww+6),by,ww,28,'操作','Options',media_options)
        end
    end
    if g.tabs_y then
        local width=(g.qw-5)/2
        local pane=X.music_pane or 'queue'
        music_button('pane-queue',g.qx,g.tabs_y,width,28,'再生一覧','Queue',function() X.select_music_pane('queue') end,pane=='queue')
        music_button('pane-lyrics',g.qx+width+5,g.tabs_y,width,28,'歌詞','Lyrics',function() X.select_music_pane('lyrics') end,pane=='lyrics')
    end
    if not g.tabs_y or X.music_pane~='lyrics' then
        local rows,index,movable,searching=X.music_queue_data();local qh=g.qe-g.qy
        local q_editing=X.inline_setting and X.inline_setting.row==queue_search_row
        local q_active=type(X.query)=='string' and X.query~=''
        local q_open=q_editing or q_active or X.music_queue_searching
        local compact_header=g.qw<320
        local search_fits=qh>=92
        local field_visible=q_open and search_fits
        local search_button=not field_visible and (search_fits or q_open)
        local qbw=(compact_header or q_open) and 29 or 82;local qby,qbh=g.qy+3,20
        local face_y,face_h=qby+1,qbh-2
        local gap=guest and 5 or 8
        local clear_w=compact_header and 29 or 91
        local can_clear=not guest and can_clear_queue()
        local right=g.qx+g.qw-(guest and 6 or 9)
        local clear_bx=right-clear_w
        local action_right=can_clear and clear_bx-gap or right
        local qbx=action_right-qbw
        if search_button then action_right=qbx-gap end
        local dj_text=X.language_text('自動選曲','Auto DJ')
        local dj_off_text=X.language_text('オフ','OFF')
        local dj_on_text=X.language_text('オン','ON')
        local dj_state_w=math.ceil(math.max(X.text_width(dj_off_text,9,EN),X.text_width(dj_on_text,9,EN)))
        local dj_w=math.ceil(X.text_width(dj_text,10,EN))+dj_state_w+44
        local dj_x=action_right-dj_w
        local dj_on=prefs.music_auto_dj=='yes'
        local add_w=editable and guest.state.can_offer and math.min(107,math.max(64,g.qw*.30)) or 0
        local action_x=guest and action_right-add_w or dj_x
        local available=action_x-g.qx-20
        local name=X.language_text('再生一覧','QUEUE')
        local count=q_active and (#rows..' / '..(guest and #guest.state.queue or #X.music_queue_cache.all)) or tostring(#rows)
        local show_count=not searching and available>X.text_width(name,12,EN)+X.text_width(count,11,NUM)+16
        local reserve=show_count and X.text_width(count,11,NUM)+15 or 0
        pane_body(g.qx,g.qy,g.qw,qh)
        heading(g.qx,g.qy,g.qw,'再生一覧','QUEUE',nil,g.qx+g.qw-action_x+5+reserve)
        if show_count then X.label(g.qx+20+X.text_width(name,12,EN),g.qy+13,count,11,C.jade,4,NUM,nil,false,true) end
        if add_w>0 then
            music_button('jam-music-add',action_x,qby,add_w,qbh,'楽曲を追加','Add track',X.jam_choose_track)
        end
        if not guest then
            local id='music-auto-dj'
            local fg,sink=X.action_key_face(id,dj_x,face_y,dj_w,face_h,false,false,'home_satin')
            local cy=qby+qbh/2+sink
            local state=dj_on and dj_on_text or dj_off_text
            local caption=dj_text..X.language_text('：',': ')..state
            X.label(dj_x+dj_w/2,cy,caption,10,fg,5,EN,{dj_x+4,qby,dj_x+dj_w-4,qby+qbh},false,true)
            hit(id,dj_x,qby,dj_w,qbh,function()
                X.setting_apply(X.setting_specs.music_auto_dj,dj_on and 'no' or 'yes')
            end)
        end
        if can_clear then
            local id='music-queue-clear-all'
            local fg,sink=X.action_key_face(id,clear_bx,face_y,clear_w,face_h,false,false,'home_satin')
            local caption=names('一覧を消去…','Clear queue…')
            if compact_header then X.action_glyph('trash',clear_bx+clear_w/2,qby+qbh/2+sink,12,fg)
            else X.label(clear_bx+clear_w/2,qby+qbh/2+sink,caption,10,fg,5,EN,{clear_bx+3,qby,clear_bx+clear_w-3,qby+qbh}) end
            hit(id,clear_bx,qby,clear_w,qbh,X.music_queue_confirm_clear)
        end
        if search_button then
            -- While the field fits, its inline × is the only close/clear action.
            -- If an active field is squeezed out on resize, retain a close route.
            local id=q_open and 'music-queue-clear' or 'music-queue-search'
            local qfg,sink=X.action_key_face(id,qbx,face_y,qbw,face_h,false,false,'home_satin')
            if q_open then
                X.label(qbx+qbw/2,qby+qbh/2+sink,'×',11,qfg,5,EN,nil,false,true)
                hit(id,qbx,qby,qbw,qbh,close_queue_search)
            else
                local label=names('検索','Search')
                if compact_header then X.action_glyph('search',qbx+qbw/2,qby+qbh/2+sink,12,qfg)
                else X.icon_button_label('search',qbx,face_y+sink,qbw,face_h,label,qfg,false) end
                hit(id,qbx,qby,qbw,qbh,function() X.music_queue_search_begin() end)
            end
        end
        local q_top=g.qy+27
        if field_visible then
            local sx0,sy0,sw0,sh0=g.qx+6,g.qy+29,g.qw-12,24
            local border=(q_editing or q_active) and mix(C.edge,C.jade,.40) or C.line
            rect(sx0-1,sy0-1,sw0+2,sh0+2,C.black,'44')
            grad(sx0,sy0,sw0,sh0,mix(C.deep,C.black,.28),mix(C.panel,C.deep,.74))
            X.action_glyph('search',sx0+13,sy0+sh0/2,11,(q_editing or q_active) and C.pearl or C.mute)
            local cw=20
            local clear_x=sx0+sw0-cw-3
            local fx,fw=sx0+25,math.max(24,clear_x-sx0-26)
            if not X.inline_field(queue_search_row,fx,sy0+1,fw,sh0-2,true) then
                txt(fx+4,sy0+sh0/2,q_active and X.query or X.language_text('再生一覧を検索…','Search queue…'),X.text_field_size(sh0-2),q_active and C.pearl or C.mute,4,EN,{fx+2,sy0,fx+fw-4,sy0+sh0},false,true)
            end
            rect(sx0,sy0,sw0,1,border)
            rect(sx0,sy0+sh0-1,sw0,1,q_editing and C.jade or border)
            rect(sx0,sy0,1,sh0,border)
            rect(sx0+sw0-1,sy0,1,sh0,border)
            hit('music-queue-input',sx0,sy0,clear_x-sx0,sh0,function(px) if X.inline_setting and X.inline_setting.row==queue_search_row then X.text_field_click(X.inline_setting.geometry,px) else X.music_queue_search_begin() end end)
            local by_c,bh=sy0+2,sh0-4
            local clear_id='music-queue-clear'
            local hot=tween(clear_id,focused(clear_id,false) and 1 or 0)
            local down=X.press_feedback(clear_id)>.35
            if hot>0 or down then
                local fill=down and mix(C.deep,C.chrome,.45) or mix(C.deep,C.chrome,hot*.34)
                rect(clear_x,by_c,cw,bh,fill)
            end
            txt(clear_x+cw/2,by_c+bh/2+(down and 1 or 0),'×',11,mix(C.mute,C.pearl,.65+hot*.35),5,EN,nil,false,true)
            hit(clear_id,clear_x,by_c,cw,bh,close_queue_search)
            q_top=sy0+sh0+5
        end
        local q_body_h=math.max(1,g.qe-q_top-3)
        local rowh=X.music_queue_pitch()
        if g.tabs_y or g.ly>g.qy and g.qx==g.pad then
            -- Stacked queues spend less height on padding, keeping the same type
            -- and enough room for the grip and remove targets at each text scale.
            rowh=math.max(25,math.floor(rowh*.84+.5))
        end
        local cap=X.layout.capacity(q_body_h,rowh,0)
        -- Share the remaining space without stretching short queues into oversized rows.
        local slots=math.max(1,math.min(cap,#rows))
        rowh=math.min(rowh*1.2,q_body_h/slots)
        local off=0
        if not searching then
            off=clamp(X.music_queue_window(index,cap,q_active,rows),0,math.max(0,#rows-cap))
            X.music_queue_offset=off
            if X.music_queue_selected then X.music_queue_selected=clamp(X.music_queue_selected,1,math.max(1,#rows)) end
        end
        X.music_queue_geometry={x=g.qx,y=g.qy,w=g.qw,h=qh,count=searching and 0 or cap,total=#rows,
            top=q_top,pitch=rowh,offset=off,rows=rows,pending=searching,query=X.query or ''}
        local function row_current() return queue_view_current(rows,off) end
        local reorder=not q_open and #rows>1
        if guest then reorder=editable and not q_open and movable>1 end
        -- Treat the remove column as one group so scrolling never mixes icon styles.
        local visible=math.min(cap,#rows-off)
        local transport=guest and (interactive and 3 or 0) or 8
        local use_bitmaps=X.utility_icons_fit(visible,transport)
        local local_playing=not guest and not idle()
        -- Filtered rows keep their original playlist numbers.
        local last=rows[off+visible]
        local digits=last and math.max(2,#tostring(last.display_index)) or 2
        local title_pad=math.max(29,math.ceil(X.text_width(string.rep('8',digits),10,NUM,false))+13)
        local left,edge=g.qx+4,g.qx+g.qw-4-X.layout.scroll_gutter(#rows,cap,9)
        local lift,slot=queue_lift(rows,off,visible)
        local function song_at(i,moving)
            local source=i
            if moving then source=lift.from
            elseif lift then
                if i>=lift.from and i<lift.target then source=i+1
                elseif i>lift.target and i<=lift.from then source=i-1 end
            end
            return rows[source]
        end
        local function for_each_song(fn)
            for i=off+1,off+visible do
                if not lift or i~=lift.target then fn(i,false) end
            end
            if lift and visible>0 then fn(lift.target,true) end
        end
        local function playing(v)
            return guest and v.current or local_playing and v.display_index==index+1
        end
        local function can_remove(v,active)
            return (guest and editable and v.place~='unavailable') or (not guest and not active)
        end
        local shared_remove=false
        for_each_song(function(i,moving)
            if shared_remove then return end
            local v=song_at(i,moving)
            shared_remove=can_remove(v,playing(v))
        end)
        -- Paint columns based on this viewport, not on the current item's
        -- controls. Keep the blank cells in non-removable/unknown-time rows.
        local text_edge=shared_remove and edge-25 or edge
        -- Web playlist entries often lack tags and duration until playback.
        -- Use live values only on the active row, without caching them on another song.
        local function playing_web(v)
            return loaded and not guest and playing(v) and v.filename
                and (v.filename:match('^ytdl://') or v.filename:match('^https?://'))
        end
        local function row_duration(v)
            if playing_web(v) and dur>0 and dur<math.huge then return dur end
            return tonumber(v.duration)
        end
        local stamps,time_pad
        local span=text_edge-left-(reorder and 25 or 0)
        if shared_remove then
            stamps,time_pad={},6
            if span>=160 then
                for_each_song(function(i,moving)
                    local v=song_at(i,moving)
                    X.queue_details(v)
                    local duration=row_duration(v)
                    if duration and duration>=0 and duration<math.huge then
                        local stamp=clock(duration)
                        stamps[v]=stamp
                        time_pad=math.max(time_pad,43,12+X.text_width(stamp,10,NUM,false))
                    end
                end)
                if span-title_pad-time_pad<60 then stamps,time_pad={},6 end
            end
        end
        local function draw_song(i,moving)
            local v=song_at(i,moving)
            local y=q_top+((moving and slot or i-off)-1)*rowh
            local active=playing(v)
            local id='music-track'..i
            local action_id=id..'-remove'
            local removable=can_remove(v,active)
            local over_remove=removable and input_mode=='mouse' and hover_id==action_id
            local hot=over_remove or input_mode=='mouse' and (hover_id==id or hover_id==id..'-drag')
                or input_mode=='keyboard' and X.music_queue_focus and X.music_queue_selected==i
            local right=edge-(removable and 25 or 0)
            local height=rowh-3
            local track_x=left+(reorder and 25 or 0)
            local dragging=X.music_queue_drag and X.music_queue_drag.id==v.id
            local revision=guest and guest.state.revision
            local function attach_queue_context(target)
                if not target or not X.context_attach then return end
                if guest then
                    X.context_attach(target,function()
                        -- Polls replace the snapshot even when the queue did not change.
                        if X.music_queue_drag or guest.state.revision~=revision or X.music_queue_offset~=off then return {} end
                        local item=X.music_queue_data()[i]
                        if not item or item.id~=v.id then return {} end
                        return X.jam_guest_context_actions(guest,v.id)
                    end)
                elseif X.context_music_queue_local then
                    X.context_attach(target,function()
                        if not row_current() or X.music_queue_drag then return {} end
                        return X.context_music_queue_local(v)
                    end)
                end
            end
            local intensity=dragging and .63 or not lift and hot and .84 or active and .44 or 0
            if not X.music_queue_drag and (not guest or interactive and not active and v.place~='unavailable') then
                -- Keep drag grip, title and row hover in sync.
                intensity=tween(id,intensity,hot and 6 or 9)
            end
            local landed=X.music_queue_drop_id==v.id and not lift
            local base=(active or landed) and mix(C.panel,C.jade,.27) or C.panel
            local face=mix(base,C.chrome,intensity*.63)
            if moving then
                local top,bottom=mix(C.chrome,C.jade,.52),mix(C.panel,C.jade,.36)
                bevel(left,y,edge-left,height,top,bottom,'raised')
                face=mix(top,bottom,.42)
            elseif active or landed or intensity>.01 then
                X.row_surface(left,y,edge-left,height,face,mix(face,C.deep,.23))
            elseif i>off+1 then X.divider(left+4,y-2,edge-left-8) end
            local ink=X.legible(face)
            local muted=mix(ink,face,hot and .17 or .38)
            if removable then
                X.row_glyph(action_id,'trash',right+12.5,y+height/2,over_remove and ink or muted,over_remove,not use_bitmaps)
                local target=hit(action_id,right,y,25,height,function()
                    if not row_current() then return end
                    X.music_queue_focus=true;select_queue_row(rows,i)
                    X.music_queue_action(v.id,'remove')
                end)
                attach_queue_context(target)
            end
            if reorder and (not guest or v.place~='unavailable') then
                draw_queue_grip(id..'-drag',left,y,height,muted,dragging,function()
                    if not row_current() or guest and guest.editing then return end
                    X.music_queue_focus=true;select_queue_row(rows,i)
                    X.music_queue_drag={id=v.id,from=i,room=guest,revision=guest and guest.state.revision,
                        source=not guest and rows or nil}
                end)
            end
            if active then
                local middle=y+height/2
                local still=paused or X.buffering or (guest and guest.offline)
                draw_queue_playing_meter(track_x,middle,face,ink,still,seekable,guest)
            else
                X.label(track_x+7,y+height/2,string.format('%02d',v.display_index),10,muted,4,NUM,{track_x+7,y,track_x+title_pad-2,y+height},false,true)
            end
            local detail,artist,album=X.queue_details(v)
            if playing_web(v) then
                local function field(value)
                    if type(value)=='string' and value:find('%S') and value~=v.title then return value end
                end
                artist=artist or field(tags.artist) or field(tags.uploader)
                album=album or field(tags.album)
                if artist==album then album=nil end
                if not artist and not album then
                    local _,provider
                    if X.web_file_drag_key then _,provider=X.web_file_drag_key(v.filename) end
                    artist=provider or 'Web'
                end
                detail=artist and album and artist..' · '..album or artist or album
            end
            if artist and artist:find(';',1,true) then
                artist=X.music_tag_list(artist)
                detail=album and artist..' · '..album or artist
            end
            local stamp,endpad
            if shared_remove then
                stamp,endpad=stamps[v],time_pad
            else
                local duration=right-track_x>=160 and row_duration(v)
                stamp=duration and clock(duration)
                endpad=stamp and math.max(43,12+X.text_width(stamp,10,NUM,false)) or 6
                if right-track_x-title_pad-endpad<60 then stamp=nil;endpad=6 end
            end
            if text_edge-track_x-title_pad-endpad<50 then stamp=nil;endpad=6 end
            local status=not guest and X.web_drag_hint and X.web_drag_hint(v.filename)
            if status and status:find('MiB',1,true) then
                stamp=status:match('^[^ ]+')..' MiB'
                endpad=X.text_width(stamp,10,NUM,false)+12
                if text_edge-track_x-title_pad-endpad<42 then stamp=nil;endpad=6 end
            end
            local dim=guest and (v.place=='past' or v.place=='unavailable') and not hot
            local tx,limit=track_x+title_pad,text_edge-endpad
            local font=music_size(13,17)
            local title_ink=dim and mix(ink,C.deep,.26) or ink
            local width=limit-tx
            local both=artist and album
            local details_fit=width>=260 and (artist or album)
                and (not both or height>=2*X.text_height(10,'KAIRO_MEDIA')+2)
            if details_fit then
                local wanted=X.text_width(v.title,font,'KAIRO_MEDIA',active)+3
                local title_room=clamp(wanted,width*.30,width*.62)
                local artist_width=artist and X.text_width(artist,10,'KAIRO_MEDIA',false) or 0
                local album_width=album and X.text_width(album,10,'KAIRO_MEDIA',false) or 0
                local extra=math.min(width-title_room,math.max(artist_width,album_width)+7)
                local detail_left=limit-extra+5
                local mid=y+height/2
                X.label(tx,mid,v.title,font,title_ink,4,'KAIRO_MEDIA',{tx,y,limit-extra,y+height},active,true)
                if both then
                    local top,bottom=mid-1,mid+1
                    X.label(limit,(y+top)/2,artist,10,muted,6,'KAIRO_MEDIA',{detail_left,y,limit,top},false,true)
                    X.label(limit,(bottom+y+height)/2,album,10,mix(ink,muted,.68),6,'KAIRO_MEDIA',{detail_left,bottom,limit,y+height},false,true)
                else
                    X.label(limit,mid,artist or album,10,muted,6,'KAIRO_MEDIA',{detail_left,y,limit,y+height},false,true)
                end
            else
                local stacked=detail~='' and height>=X.text_height(font,EN)+X.text_height(10,EN)+3
                if stacked then
                    local split=y+height*.55
                    X.label(tx,y+height*.29,v.title,font,title_ink,4,'KAIRO_MEDIA',{tx,y,limit,split},active,true)
                    X.label(tx,y+height*.76,detail,10,muted,4,'KAIRO_MEDIA',{tx,split,limit,y+height},false,true)
                else
                    local extra=detail~='' and width>=180 and math.min(width*.37,X.text_width(detail,10,EN)+6) or 0
                    X.label(tx,y+height/2,v.title,font,title_ink,4,'KAIRO_MEDIA',{tx,y,limit-extra,y+height},active,true)
                    if extra>0 then X.label(limit,y+height/2,detail,10,muted,6,'KAIRO_MEDIA',{limit-extra+5,y,limit,y+height},false,true) end
                end
            end
            if stamp then txt(text_edge-7,y+height/2,stamp,10,muted,6,NUM) end
            local can_play=not guest or interactive and not active and v.place~='unavailable'
            if can_play or guest and X.context_attach then
                local target=hit(id,track_x,y,right-track_x,height,function()
                    if not row_current() then return end
                    X.music_queue_focus=true;select_queue_row(rows,i)
                    if can_play then X.music_queue_action(v.id,'play') end
                end)
                if not guest then
                    target=target or hits[#hits]
                    target.export_path=v.filename;target.export_valid=row_current
                    if status then target.export_web_source=v.filename end
                end
                attach_queue_context(target)
            end
        end
        for_each_song(draw_song)
        if cap>0 then X.scrollbar('scroll-music-queue',g.qx,g.qx+g.qw-6,q_top,q_body_h,#rows,cap,off,function(v) X.music_queue_offset=v end) end
        if #rows==0 then
            local message=searching and X.language_text('検索中…','Searching…') or q_active and X.language_text('一致する楽曲がありません','No matching tracks')
                or X.language_text('再生一覧は空です','Queue is empty')
            X.label(g.qx+g.qw/2,q_top+q_body_h/2,message,13,C.mute,5,EN,{g.qx+6,q_top,g.qx+g.qw-6,g.qe},false,true)
        end
    else
        X.music_queue_geometry=nil
    end
    if not g.tabs_y or X.music_pane=='lyrics' then
        local lyric_key=guest and track and ('jam://'..tostring(guest)..'/'..tostring(track.id)) or file
        local seek=seekable and function(value)
            if guest then X.jam_control('seek',value)
            else mp.commandv('seek',tostring(value),'absolute','exact') end
        end or nil
        draw_lyrics(p,g.ly,g.left,g.lh,lyric_key,pos,not g.tabs_y,guest and track or nil,dur,seek)
    else
        X.music_lyric_geometry=nil
    end
    if viewport then
        pane_body(g.vx,g.vy-25,g.vw,g.vh+25,true)
        heading(g.vx,g.vy-25,g.vw,'ビジュアライザー','VISUALIZER',X.ui_text(prefs.visualizer))
    end
    local bottom=H-g.dock;rect(0,bottom,W,g.dock,C.deep);grad(0,bottom,W,30,C.panel,C.deep)
    local sx,sw=p+72,W-p*2-144;local sy=bottom+15;local shown=X.drag and X.seek_preview or pos
    local seek_knob,seek_thumb=music_slider(sx,sy,sw,9,dur>0 and clamp(shown/dur,0,1) or 0,seekable,true)
    X.seek_geometry=seekable and {x=sx,w=sw,y=sy,knob=seek_knob,duration=dur,jam=guest,second=math.floor(shown)} or nil
    if seekable then hit('seek',sx,sy-5,sw,19,function(px) X.seek_at(px,true) end) end
    local by=bottom+g.dock-27;local cy=bottom+34;local size=math.min(36,(W-40)/12);local center=W/2;local gap=5
    if not guest then size=math.min(size,math.floor((center-p-5.5*gap)/6)) end
    local transport_left=center-2*size-1.5*gap
    local transport_step=size+gap
    if guest then
        local rows=guest.state.queue
        local _,index=X.music_queue_data()
        local prev,next=rows[index],rows[index+2]
        if interactive then
            local prev_action=prev and prev.place=='past' and function() X.jam_control('previous') end or nil
            local next_action=next and next.place=='next' and function() X.jam_control('next') end or nil
            icon_button('jam-music-prev',center-1.5*size-gap,cy,size,size,'transport-prev','前へ','Prev',prev_action)
            icon_button('jam-music-toggle',center-size/2,cy,size,size,
                paused and 'transport-play' or 'transport-pause','再生','Play',function() X.jam_control('toggle') end)
            icon_button('jam-music-next',center+size/2+gap,cy,size,size,'transport-next','次へ','Next',next_action)
        end
    else
    local function transport_track(direction)
        X.music_queue_data()
        local cache=X.music_queue_cache
        -- Rewind the current song without reopening it or losing pause. Near
        -- the start, Previous still reaches the preceding audio item.
        if direction<0 and loaded and gb('seekable',false)
            and (cache.index==0 or gn('time-pos',0)>=3) then
            return X.seek_target(0,true)
        end
        if direction~=0 and #cache.all==cache.count then
            return mp.commandv(direction<0 and 'playlist-prev' or 'playlist-next','weak')
        end
        local pos=cache.position
        if direction==0 and cache.index<0 then pos=-1;direction=1 end
        local reverse=direction<0
        for i=reverse and #cache.all or 1,reverse and 1 or #cache.all,reverse and -1 or 1 do
            local n=cache.all[i].real_index
            if (direction==0 and n==pos) or (n-pos)*direction>0 then
                return mp.commandv('playlist-play-index',tostring(n))
            end
        end
    end
    local count=gn('playlist-count',0)
    local can_play=loaded or count>0
    local can_stop=not idle()
    icon_button('music-prev',transport_left,cy,size,size,'transport-prev','前へ','Prev',
        can_play and function() transport_track(-1) end or nil,nil,not can_play)
    icon_button('music-play',transport_left+transport_step,cy,size,size,loaded and not paused and 'transport-pause' or 'transport-play','再生','Play',
        can_play and function()
            if loaded then X.transport_command('cycle pause') else transport_track(0) end
        end or nil,nil,not can_play)
    icon_button('music-stop',transport_left+2*transport_step,cy,size,size,'transport-stop','停止','Stop',
        can_stop and function() if not idle() then X.close_media('music') end end or nil,nil,not can_stop)
    icon_button('music-next',transport_left+3*transport_step,cy,size,size,'transport-next','次へ','Next',
        can_play and function() transport_track(1) end or nil,nil,not can_play)
    local obs=X.obs_prop
    local loop_file=obs and obs('loop-file','no',gp) or gp('loop-file','no')
    local loop_pl=obs and obs('loop-playlist','no',gp) or gp('loop-playlist','no')
    local repeatlabel=loop_file=='inf' and 'Repeat 1' or loop_pl=='inf' and 'Repeat all' or 'Repeat off'
    icon_button('music-repeat',p,cy,size,size,repeatlabel=='Repeat 1' and 'repeat-one' or 'repeat',repeatlabel=='Repeat 1' and '1曲リピート' or repeatlabel=='Repeat all' and '全曲リピート' or 'リピートなし',repeatlabel,X.music_repeat,repeatlabel~='Repeat off')
    local can_shuffle=count>1
    local shuffle=can_shuffle and X.music_shuffle_active()
    icon_button('music-shuffle',p+size+gap,cy,size,size,'shuffle','シャッフル','Shuffle',
        can_shuffle and X.music_shuffle or nil,shuffle,not can_shuffle)
    local favorite=X.favorite_current_active()
    icon_button('music-favorite',p+2*(size+gap),cy,size,size,favorite and 'favorite-on' or 'favorite-off',favorite and '登録解除' or 'お気に入り',favorite and 'Unfavorite' or 'Favorite',X.favorite_current,favorite)
    icon_button('music-bookmark',p+3*(size+gap),cy,size,size,'bookmark-add','クイック追加','Quick bookmark',X.bookmark_quick)
    end
    local obs=X.obs_prop
    local vx=W-p-math.min(148,W*.25);local vw=W-p-vx;local volume=obs and obs('volume',70,gn) or gn('volume',70);local maximum=math.max(1,obs and obs('volume-max',100,gn) or gn('volume-max',100));X.control_geometry={}
    local labelw=math.min(63,vw*.48);local railx=vx+labelw;local railw=math.max(10,vw-labelw);local step=math.max(13,math.min(16,size/2));local speed=obs and obs('speed',1,gn) or gn('speed',1)
    local muted
    if obs then muted=obs('mute',false,gb) else muted=gb('mute',false) end
    local audio_off=not guest and X.music_audio_off and X.music_audio_off(file)
    local function slider(id,y,label,property,value,min,max)
        local color=id=='volume-control' and (muted or audio_off) and C.amber or C.pearl
        X.label(vx,y,label,10,color,7,NUM,{vx,y,railx-2,y+step},false,true)
        music_slider(railx,y+2,railw,9,(value-min)/(max-min),true,false,seek_thumb)
        X.control_geometry[id]={x=railx,w=railw,min=min,max=max,property=property,y=y,h=step};hit(id,railx,y,railw,step,function(px) X.control_set(id,px) end)
    end
    local volume_y=guest and cy+math.floor((size-step)/2) or cy+1
    local volume_label=audio_off and X.language_text('音声オフ','Audio off')
    slider('volume-control',volume_y,volume_label or muted and X.language_text('消音','Muted') or 'VOL '..math.floor(volume+.5),'volume',volume,0,maximum)
    hit('music-mute',vx,volume_y,labelw,step,function()
        if audio_off then X.restore_music_audio(file)
        else mp.commandv('cycle','mute') end
    end)
    if not guest then slider('speed-control',cy+1+step,string.format('SPD %.2fx',speed),'speed',speed,.25,3) end
    local footer={}
    if guest then
        if track then footer[1]=guest_search(track) end
        footer[#footer+1]={'ジャムから退出','Leave Jam',X.jam_leave,id='music-jam-leave'}
    end
    if not wide_actions then
        footer[#footer+1]={'アルバム','Albums',function() X.open_library();X.nav_to(X.nav_index('albums')) end,id='music-albums'}
        footer[#footer+1]={'楽曲情報','Details',function() set_mode('music-details') end,id='music-details'}
        if has_media_options then footer[#footer+1]={'メディア操作','Media options',media_options,id='music-media-options'} end
    end
    local footer_w=guest and math.min(W-2*p,138*#footer+4*(#footer-1)) or W-2*p
    local footer_x=guest and W-p-footer_w or p
    local bw2=#footer>0 and X.layout.span(footer_w,#footer,4) or 0
    local footer_h,footer_step=24,bw2+4
    if g.guest_row then
        footer_h,by=size,cy
        if interactive then
            -- Mirror the room actions around the transport, clear of volume and status.
            local inner=center+1.5*size+gap
            bw2=math.min(138,vx-inner-24)
            local leave_x=math.floor((inner+vx-bw2)/2)
            footer_x=#footer==2 and W-leave_x-bw2 or leave_x
            footer_step=leave_x-footer_x
        else
            footer_x=center-footer_w/2
        end
    end
    local hint
    if hover_id=='music-jam-soulseek' then
        hint=X.language_text('共有ファイルと検索','Shared originals and Soulseek')
    elseif hover_id=='music-mute' then
        hint=audio_off and X.language_text('音声トラックを復元','Restore audio track') or muted and X.language_text('消音解除','Unmute') or X.language_text('消音','Mute')
    elseif (hover_id and hover_id:match('^music%-track%d+%-drag$')) or X.music_queue_drag then
        hint=X.language_text('ドラッグして並べ替え','Drag to reorder')
    elseif hover_id and hover_id:match('^music%-track%d+%-remove$') then
        hint=X.language_text('キューから削除','Remove from queue')
    elseif not guest and hover_id and hover_id:match('^music%-track%d+$') and X.web_drag_hint then
        local geometry=X.music_queue_geometry
        local index=tonumber(hover_id:match('^music%-track(%d+)'))
        local row=geometry and geometry.rows and geometry.rows[index]
        if row then hint=X.web_drag_hint(row.filename) end
    elseif hover_id=='music-queue-clear' then
        hint=(X.query or '')~='' and X.language_text('絞り込みを解除','Clear filter') or X.language_text('検索を閉じる','Close search')
    elseif hover_id=='music-queue-clear-all' then hint=X.language_text('一覧を消去','Clear queue')
    elseif hover_id=='music-stop' then hint=X.language_text('停止','Stop')
    elseif hover_id=='music-repeat' then
        hint=X.ui_text(gp('loop-file','no')=='inf' and 'Repeat 1' or gp('loop-playlist','no')=='inf' and 'Repeat all' or 'Repeat off')
    elseif hover_id=='music-shuffle' then
        hint=X.music_shuffle_active() and X.language_text('シャッフル：オン','Shuffle on') or X.language_text('シャッフル：オフ','Shuffle off')
    elseif hover_id=='music-bookmark' then
        hint=X.language_text('しおりを追加','Quick bookmark')
    elseif hover_id=='music-favorite' then
        hint=X.favorite_current_active() and X.language_text('お気に入りを解除','Remove from favorites') or X.language_text('お気に入りに追加','Add to favorites')
    end
    if guest then
        local state=X.jam_activity(guest)
        local role=editable and X.language_text('参加型','Interactive') or X.language_text('リスナー','Listener')
        local label=X.language_text('ジャム','Jam')..'  ·  '..role
        local title_y=cy+size/2-(g.guest_row and 8 or 0)
        local edge=g.guest_row and math.min(footer_x-8,transport_left-5) or transport_left-5
        rect(p+2,title_y-3,6,6,guest.offline and C.amber or C.jade)
        X.label(p+15,title_y,label,12,C.pearl,4,EN,{p+10,cy,edge,cy+size},true,true)
        if g.guest_row then
            X.label(p+15,title_y+17,hint or state,11,C.mute,4,EN,{p+10,cy+size/2,edge,cy+size},false,true)
        else
            X.label(p+2,by+12,hint or state,11,C.mute,4,EN,{p,by,footer_x-8,by+24},false,true)
        end
    elseif hint then
        local start=p+4*(size+gap)+8
        if transport_left-start>=76 then
            X.label(start,cy+size/2,hint,11,C.pearl,4,EN,{start,cy,transport_left-4,cy+size},false,true)
        else
            local limit=#footer>0 and by or H-2
            X.label(W/2,(cy+size+limit)/2,hint,10,C.pearl,5,EN,{p,cy+size,W-p,limit},false,true)
        end
    end
    for i,v in ipairs(footer) do music_button(v.id or 'music-action'..i,footer_x+(i-1)*footer_step,by,bw2,footer_h,v[1],v[2],v[3]) end
    -- Keep both clocks together so elapsed time never invalidates the
    -- queue and transport surfaces independently.
    if X.retain_controls and not X.music_cover_zoom and not X.music_entering then X.plane_split=#layers end
    if W>=800 and X.header_clock then X.header_clock(0,3,W) end
    local clock_size=music_size(13,16)
    X.timer_text(p,sy+1,clock(shown),clock_size,C.pearl,4,nil,nil,sx-p-5)
    X.timer_text(W-p,sy+1,clock(dur),clock_size,C.pearl,6,nil,nil,W-p-sx-sw-5)
    if X.music_cover_zoom and zoomable then
        X.thumbs={};X.icons={};hits={}
        rect(0,0,W,H,C.black,'28')
        local big=math.floor(math.min(W-80,H-130,540))
        local bx=math.floor((W-big)/2);local by=math.floor((H-big-48)/2)
        rect(bx-6,by-6,big+12,big+12,C.black,'54')
        bevel(bx-4,by-4,big+8,big+8,C.chrome,C.deep,1)
        rect(bx-1,by-1,big+2,big+2,C.jade)
        rect(bx,by,big,big,C.black)
        if guest then X.jam_draw_cover(guest,bx,by,big)
        else X.thumb(cover_item,bx,by,big,big) end
        txt(W/2,by+big+16,title,16,C.pearl,8,'KAIRO_MEDIA',{24,by+big+10,W-24,by+big+36},true,true)
        txt(W/2,by+big+38,artist..(album~='' and ('  ·  '..album) or ''),12,C.mute,8,'KAIRO_MEDIA',{24,by+big+34,W-24,by+big+56},false,true)
        hit('music-cover-close',0,0,W,H,function() X.music_cover_zoom=nil;dirty=true end)
    elseif X.music_cover_zoom then
        X.music_cover_zoom=nil
    end
    if not queue_meter_frame then X.clear_queue_meter() end
end

local captions={
    Off='More space for the queue',
    Spectrum='Bass to treble',
    Mirror='Symmetrical frequency bars',
    Waveform='Amplitude over time',
    Stereo='Left and right channels',
    Spectrogram='Frequency history',
}
function X.visualizer_open()
    for i,name in ipairs(X.visualizer_names) do if name==prefs.visualizer then sel=i end end
end
function X.visualizer_select(i)
    local name=X.visualizer_names[i]
    if name then
        if prefs.visualizer~=name then
            local old=prefs.visualizer;prefs.visualizer=name
            if not save_prefs() then prefs.visualizer=old;return end
        end
        set_mode('music')
    elseif i==7 then
        local old=prefs.visualizer_quality
        prefs.visualizer_quality=old=='High' and 'Balanced' or 'High'
        if not save_prefs() then prefs.visualizer_quality=old;return end
        X.visualizer_apply();dirty=true
    elseif i==8 then
        if idle() or not X.visualizer_owned then toast('Play music and enable a visualizer first');return end
        X.music_visualizer_full=true;set_mode('clean')
    end
end
function X.visualizer_move(dir)
    local cols=X.portrait_layout and 2 or 3
    if dir=='left' or dir=='right' then sel=clamp(sel+(dir=='left' and -1 or 1),1,8)
    elseif dir=='up' then sel=sel>6 and (sel==7 and 7-cols or 6) or math.max(1,sel-cols)
    elseif dir=='down' and sel<=6 then sel=math.min(8,sel+cols) end
end

-- Static previews avoid running five audio graphs while browsing.
local function preview_graph(kind,w,h)
    -- Templates position the graph as one unit, so keep all vertices local.
    local function bar_rect(x,y,bw,bh,color)
        polygon(0,-shift,{x,y,x+bw,y,x+bw,y+bh,x,y+bh},color)
    end
    local ink=mix(C.jade,C.pearl,.18)
    local dim=mix(C.deep,C.jade,.34)
    if kind=='Off' then
        local pitch=h/4
        for i,length in ipairs({.53,.7,.44,.61}) do
            local top=(i-1)*pitch
            local size=math.min(18,pitch*.72)
            local cy=top+pitch/2
            local color=i==2 and C.pearl or C.mute
            if i==2 then bar_rect(0,top,w,pitch,dim) end
            bar_rect(5,cy-size/2,size,size,mix(C.deep,color,.58))
            bar_rect(10+size,cy-2,(w-size-32)*length,2,color)
            bar_rect(w-18,cy-2,12,2,color)
        end
        return
    end
    if kind=='Stereo' then
        for channel=1,2 do
            local pts={}
            for i=0,80 do
                local t=i/80
                local wave=math.sin(t*24+channel)*.62+math.sin(t*55+channel*3)*.25+math.cos(t*93)*.13
                pts[#pts+1]=w*t
                pts[#pts+1]=h*((channel-.5)/2+.19*wave)
            end
            for i=#pts,2,-2 do
                pts[#pts+1]=pts[i-1]
                pts[#pts+1]=pts[i]+1.5
            end
            polygon(0,-shift,pts,channel==1 and C.jade or C.pearl)
        end
        return
    end
    local n=kind=='Waveform' and 64 or 32
    local step=w/n
    for i=1,n do
        local px=(i-1)*step
        local z=.48+.24*math.sin(i*.48)+.14*math.cos(i*2.3)+.1*math.sin(i*.87)
        local bw=math.max(1,step-1)
        if kind=='Spectrogram' then
            for j=1,8 do
                local power=(.5+.5*math.sin(.65*i+j*.68))*.32+z*(j/8)*.85
                bar_rect(px,(j-1)*h/8,bw,h/8-1,mix(C.deep,ink,power))
            end
        elseif kind=='Spectrum' then
            local bar=h*z*(1-i/52)
            bar_rect(px,h-bar,bw,bar,mix(dim,ink,.32+z*.68))
        elseif kind=='Mirror' then
            local bar=h*.49*z*(1-i/64)
            bar_rect(px,h/2-bar,bw,bar,ink)
            bar_rect(px,h/2+1,bw,bar,dim)
        else
            local bar=math.max(1,h*.49*z*(.4+.6*math.abs(math.cos(i*.14))))
            bar_rect(px,h/2-bar,bw,bar*2,mix(C.jade,C.pearl,z*.45))
        end
    end
end

local function preview(kind,x,y,w,h)
    bevel(x,y,w,h,C.deep,mix(C.deep,C.black,.38),'inset')
    local pad=math.min(8,math.floor(h/6))
    w,h=w-2*pad,h-2*pad
    if w<36 or h<12 then return end
    local key=table.concat({'vis',kind,w,h,C.deep,C.jade,C.pearl,C.mute},':')
    local px,py=x+pad,math.floor(y+shift+pad+.5)
    if surface_cache[key] then X.surface_emit(surface_cache[key],px,py);return end
    local first=#layers
    preview_graph(kind,w,h)
    X.surface_store_template(key,first,px,py)
end
function X.draw_visualizers()
    local w,h=X.menu_size(880,464,760)
    local x,y=frame(w,h,'ビジュアライザー','VISUALIZER')
    local cols=X.portrait_layout and 2 or 3
    for i,name in ipairs(X.visualizer_names) do
        local cx,cw=X.layout.cell(x+14,w-28,cols,9,(i-1)%cols)
        local cy,ch=X.layout.cell(y+56,h-116,6/cols,9,math.floor((i-1)/cols))
        local active=prefs.visualizer==name
        local id='visualizer-'..i
        local a=tween(id,focused(id,sel==i) and 1 or 0)
        local sink=X.press_feedback(id)>.35 and 1 or 0
        local top=cy+sink
        local base=mix(C.panel,C.chrome,.12+.36*a)
        local face=mix(base,C.jade,active and .21 or 0)
        bevel(cx,top,cw,ch-sink,mix(face,C.chrome,.36),face,'framed')
        local fg=X.legible(face)
        local footer=math.min(51,math.floor(ch*.42))
        local by=cy+ch-footer
        preview(name,cx+6,top+6,cw-12,by-top-6)
        local right=cx+cw-11
        local mid=by+footer*.33
        if active then
            local label=X.ui_text('ACTIVE')
            local aw=math.min(cw*.4,math.ceil(X.text_width(label,10,EN))+14)
            bevel(right-aw,mid-9,aw,18,C.jade,C.jade,'compact')
            X.label(right-aw/2,mid,label,10,X.legible(C.jade),5,EN,{right-aw+3,mid-9,right-3,mid+9})
            right=right-aw-5
        end
        X.label(cx+11,mid,X.ui_text(name),15,fg,4,EN,{cx+10,by,right,by+footer*.57})
        X.label(cx+11,by+footer*.73,X.ui_text(captions[name]),11,mix(fg,face,.22),4,EN,{cx+10,by+footer*.57,cx+cw-10,cy+ch-1})
        hit(id,cx,cy,cw,ch,function() X.visualizer_select(i) end,i)
    end
    for j,title in ipairs({X.ui_text('Back'),X.ui_text('Quality')..'  /  '..X.ui_text(prefs.visualizer_quality),X.ui_text('Fullscreen visualizer')}) do
        local cx,bw=X.layout.cell(x+14,w-28,3,9,j-1)
        local cy=y+h-48
        local id='vis-action'..j
        local fg,sink
        if j==2 then
            fg,sink=X.micro_key_face(id,cx,cy,bw,36,sel==7,'framed')
        else
            fg,sink=X.action_key_face(id,cx,cy,bw,36,j==3 and sel==8,false,'home_satin')
        end
        X.label(cx+bw/2,cy+18+sink,title,12,fg,5,EN,{cx+5,cy,cx+bw-5,cy+36})
        hit(id,cx,cy,bw,36,function() if j==1 then back() else X.visualizer_select(j+5) end end)
    end
end
