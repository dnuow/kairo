function X.music_repeat()
    local loop=gp('loop-playlist','no')
    if gp('loop-file','no')=='inf' then mp.set_property('loop-file','no');mp.set_property('loop-playlist','no')
    elseif loop=='inf' then mp.set_property('loop-playlist','no');mp.set_property('loop-file','inf')
    else mp.set_property('loop-playlist','inf');mp.set_property('loop-file','no') end
    stored['loop-playlist']=gp('loop-playlist','no');stored['loop-file']=gp('loop-file','no');save_prefs();dirty=true
end
local shuffled_ids
local function shuffle_matches(playlist)
    if not shuffled_ids or #shuffled_ids~=#playlist then return false end
    for i,entry in ipairs(playlist) do if shuffled_ids[i]~=entry.id then return false end end
    return true
end
function X.music_shuffle_active()
    return shuffled_ids~=nil
end
function X.music_shuffle()
    local playlist=mp.get_property_native('playlist') or {}
    local active=shuffle_matches(playlist)
    if #playlist<2 then return end
    if not mp.commandv(active and 'playlist-unshuffle' or 'playlist-shuffle') then return end
    if active then
        shuffled_ids=nil
        toast(X.language_text('再生一覧の順序を復元しました','Queue order restored'))
    else
        shuffled_ids={}
        for i,entry in ipairs(mp.get_property_native('playlist') or {}) do shuffled_ids[i]=entry.id end
        toast(X.language_text('再生一覧をシャッフルしました','Queue shuffled'))
    end
    X.music_queue_cache=nil
    dirty=true
end
mp.observe_property('playlist','none',function()
    -- mpv also emits this when entries move without a change in length.
    X.music_queue_cache=nil
    X.playlist_view=nil
    X.search_queue=nil
    if shuffled_ids and not shuffle_matches(mp.get_property_native('playlist') or {}) then shuffled_ids=nil end
    if mode=='music' or mode=='playlist' then
        dirty=true
        if X.wake then X.wake('background') end
    end
end)

local dj_track,dj_job,requested
-- Keep eight recent suggestions, including unplayed ones removed with Clear.
local rotation={}
local dj_rng
local function dj_noise()
    -- Use a private stream so restarts do not replay Lua's default seed.
    if not dj_rng then
        dj_rng=(os.time()+math.floor(mp.get_time()*1000000)+mp.get_property_number('pid',0)*7919)%2147483646+1
    end
    dj_rng=dj_rng*48271%2147483647
    -- Gumbel-max samples by affinity in one pass, without sorting the library.
    return -2*math.log(-math.log(dj_rng/2147483647))
end
local function dj_context()
    if prefs.music_auto_dj~='yes' or X.quitting or not X.media_loaded or not X.audio_only
        or (gb('pause',false) and not requested) or X.jam_guest_media and X.jam_guest_media()
        or gp('loop-file','no')~='no' or gp('loop-playlist','no')~='no' then return end
    local position=gn('playlist-pos',-1)
    if position<0 or position+1~=gn('playlist-count',0) then return end
    -- Pick as soon as the last song is playing. Live streams have no handoff.
    if gn('duration',0)<=0 then return end
    local track=mp.get_property_number('playlist/'..position..'/id')
    return track,gp('path')
end

function X.music_auto_dj_suppress()
    dj_job,requested=nil,nil
    dj_track=mp.get_property_number('playlist/'..gn('playlist-pos',-1)..'/id')
end

-- Cache a completed tag read even when a song has no DJ tags. Upgrade
-- older libraries once through the normal batched scanner, never on a seek.
local dj_checked
local function upgrade_dj_tags()
    if dj_checked or prefs.library_read_tags=='no' or X.scan_busy or not X.scan_tags
        or not X.library or not X.library.files or #X.library.files==0 then return end
    dj_checked=true
    local pending={}
    for _,file in ipairs(X.library.files) do
        local m=X.library.media and X.library.media[X.key(file)]
        if (not m or not m.dj_read) and X.library_audio_extension(file) then pending[#pending+1]=file end
    end
    if #pending>0 then
        X.scan_busy=true
        if not X.scan_tags(pending,#pending,'Music tags refreshed',false,true) then X.scan_busy=false end
    end
end

local function clean(value)
    if type(value)~='string' then return '' end
    return (value:lower():gsub('^%s+',''):gsub('%s+$',''))
end
local function terms(value)
    local set={}
    if type(value)=='string' then
        for token in value:gmatch('[^;,|]+') do
            local key=clean(token)
            if key~='' and key~='unknown' and key~='other' then set[key]=true end
        end
    end
    return set
end
local function overlap(set,value)
    if not next(set) or type(value)~='string' then return 0 end
    local count=0
    for token in value:gmatch('[^;,|]+') do
        if set[clean(token)] then count=count+1 end
    end
    return count
end
local notes={c=0,d=2,e=4,f=5,g=7,a=9,b=11}
local function pitch(value)
    local note,accidental,mode=clean(value):match('^([a-g])([#b]?)%s*(%a*)$')
    if not note then return end
    local minor=mode=='m' or mode=='minor' or mode=='min'
    if not minor and mode~='' and mode~='major' and mode~='maj' then return end
    -- Relative major and minor share a key signature.
    return (notes[note]+(accidental=='#' and 1 or accidental=='b' and -1 or 0)+(minor and 3 or 0))%12
end
local function year(m,row)
    return tonumber(tostring(m.originaldate or row.year or m.year or ''):match('^([12]%d%d%d)'))
end
local function tempo(value)
    local n=tonumber(value)
    if n and n>=30 and n<=320 then return n end
end

-- Build the reference once per handoff. No file reads or tag probes per score.
local function dj_rank(source,seed,recent)
    local media=X.library.media or {}
    local meta=media[X.key(source)] or {}
    local live={}
    for k,v in pairs(mp.get_property_native('metadata') or {}) do
        if type(k)=='string' then live[k:lower()]=v end
    end
    local genre=terms(meta.genre or live.genre)
    local style=terms(meta.style or live.style)
    local mood=terms(meta.mood or live.mood)
    local bpm=tempo(meta.bpm or live.bpm)
    local key=pitch(meta.musical_key or live.initialkey or live.key)
    local uncertain=clean(meta.key_confidence or live.key_confidence)=='low'
    local date=year(meta,seed)
    local artist,album=clean(seed.artist),clean(seed.album)
    local owner=clean(meta.albumartist or live.albumartist)
    local sparse=not next(genre) and not next(style) and not next(mood) and not bpm
    local seed_dir=source:match('^(.*)[/\\]')
    local title=clean(seed.title)
    local artists,albums={},{}
    for i=1,math.min(#history,6) do
        local prev=history[i]
        local tags=prev.path and media[X.key(prev.path)] or prev
        local a=clean(tags.artist)
        if a~='' then
            artists[a]=(artists[a] or 0)+1
            albums[a..'\n'..clean(tags.album)]=true
        end
    end
    return function(row,id)
        local m=media[id] or row
        local a,b=clean(row.artist),clean(row.album)
        local same=a~='' and a~='unknown artist' and a~='various artists' and a==artist
        local score=0
        local styles=overlap(style,m.style)
        local genres=overlap(genre,m.genre)
        if styles>0 then score=score+8+math.min(styles-1,2)*2 end
        if genres>0 then score=score+5+math.min(genres-1,3)*2 end
        if styles==0 and genres==0 and (overlap(style,m.genre)>0 or overlap(genre,m.style)>0) then score=score+4 end
        if overlap(mood,m.mood)>0 then score=score+4 end
        local speed=bpm and tempo(m.bpm)
        if speed then
            local ratio=speed/bpm
            local diff=math.min(math.abs(ratio-1),math.abs(ratio*2-1)+.035,math.abs(ratio/2-1)+.035)
            score=score+math.max(-1,5-24*diff)
        end
        local tone=key and pitch(m.musical_key)
        if tone then
            local delta=(tone-key)%12
            local harmony=delta==0 and 3 or (delta==5 or delta==7) and 2 or 0
            score=score+harmony*((uncertain or clean(m.key_confidence)=='low') and .3 or 1)
        end
        local era=date and year(m,row)
        if era then score=score+math.max(0,3-math.abs(date-era)/4) end
        if same then
            score=score+(sparse and 10 or 5)
            if b~='' and b==album then score=score-3 end
            if title~='' and title==clean(row.title) then score=score-35 end
        elseif owner~='' and owner~='various artists' and owner==clean(m.albumartist) then
            score=score+(sparse and 7 or 3)
        elseif sparse and b~='' and b~='unknown album' and b==album then
            score=score+5
        elseif sparse and seed_dir and row.path and row.path:match('^(.*)[/\\]')==seed_dir then
            score=score+3
        end
        if artists[a] then
            score=score-math.min(9,artists[a]*3)
            if albums[a..'\n'..b] then score=score-3 end
        end
        if recent[id] then score=score-45 end
        return score+dj_noise()-(rotation[id] or 0)
    end
end

local function continue_music()
    local track,source=dj_context()
    if not dj_checked and not dj_job and (not track or track==dj_track) and prefs.music_auto_dj=='yes' and X.media_loaded and X.audio_only
        and not X.quitting and not (X.jam_guest_media and X.jam_guest_media())
        and gn('duration',0)-gn('time-pos',0)>22 then
        upgrade_dj_tags()
    end
    if not track or track==dj_track or dj_job or not source then return end
    local server=X.media_server_is_uri and X.media_server_is_uri(source)
    if not server and #X.library.files==0 then return end
    local job={}
    dj_job=job
    local seed=X.tags(source)
    local excluded={[X.key(source)]=true}
    for _,row in ipairs(mp.get_property_native('playlist') or {}) do
        if row.filename then excluded[X.key(row.filename)]=true end
    end
    local recent={}
    for i=1,math.min(#history,20) do
        if history[i].path then recent[X.key(history[i].path)]=true end
    end
    local rank=dj_rank(source,seed,recent)
    local function current(valid)
        if dj_job~=job then return false end
        if dj_context()==track and (not valid or valid()) then return true end
        dj_job=nil
        return false
    end
    local function finish()
        dj_job,requested=nil,nil
        dj_track=track
    end
    local function append(path,title)
        if dj_context()~=track or not mp.commandv('loadfile',path,'append') then return false end
        for id,penalty in pairs(rotation) do
            rotation[id]=penalty>16 and penalty-16 or nil
        end
        rotation[X.key(path)]=128
        X.music_queue_cache=nil
        toast(X.language_text('自動選曲','Auto DJ queued')..' · '..(title or X.title(path)))
        return true
    end
    local function from_local()
        if #X.library.files==0 then finish();return end
        local count,candidate,valid=X.dj_candidates()
        X.schedule_catalog_work(function(checkpoint)
            -- Keep one best candidate per block. Check files in descending
            -- order and revisit a block only if its winner has gone missing.
            local function best(first)
                local winner
                for i=first,math.min(first+63,count) do
                    local row=candidate(i)
                    if row and row.kind=='Music' and not row.server and not excluded[row.key] then
                        local score=rank(row,row.key)
                        if not winner or score>winner.score then winner={first=first,path=row.path,title=row.title,key=row.key,score=score} end
                    end
                end
                return winner
            end
            local blocks={}
            for i=1,count,64 do
                blocks[#blocks+1]=best(i)
                checkpoint()
            end
            while #blocks>0 do
                local n=1
                for i=2,#blocks do if blocks[i].score>blocks[n].score then n=i end end
                local winner=blocks[n]
                local file=utils.file_info(winner.path)
                if not current(valid) then return end
                if file and file.is_file and append(winner.path,winner.title) then return end
                excluded[winner.key]=true
                blocks[n]=blocks[#blocks];blocks[#blocks]=nil
                blocks[#blocks+1]=best(winner.first)
                checkpoint()
            end
        end,function() return current(valid) end,function()
            if dj_job==job then finish() end
        end,.002)
    end
    if not server then from_local();return end
    X.media_server_dj(source,recent,excluded,current,function(uri,title)
        if not current() then return end
        if uri and append(uri,title) then finish() else from_local() end
    end,rank)
end
function X.music_auto_dj_changed()
    -- Re-enabling explicitly cancels Clear queue's suppression on this song.
    dj_track,dj_job,requested=nil,nil,nil
    if prefs.music_auto_dj=='yes' then
        requested=true
        mp.add_timeout(0,continue_music)
    end
end
mp.register_event('file-loaded',function()
    dj_track,dj_job,requested=nil,nil,nil
    if prefs.music_auto_dj=='yes' then mp.add_timeout(.25,continue_music) end
    -- A gapless handoff can keep the same playlist length and menu.
    X.music_queue_cache=nil;X.music_tag_cache=nil;X.music_queue_last=nil
    if mode=='music' then
        X.timeline_visual=nil;X.timeline_anchor=nil;X.seek_geometry=nil
        X.music_queue_drag=nil;X.drag=nil;X.seek_preview=nil
        dirty=true
        if X.wake then X.wake() end
    end
end)
mp.add_periodic_timer(2,continue_music)

-- A single, explicit recovery offer for a queue captured by the updater.
local sync_queue_path=path('~~/kairo-sync-queue.json')
local sync_queue=read(sync_queue_path)
local function queue_source(source)
    if type(source)~='string' or source=='' or #source>32768 or source:find('%c') then return end
    return absolute(source)
end
local function empty_player()
    return idle() and gn('playlist-count',0)==0
end
function X.save_sync_queue()
    local saved=X.watch_saved_session and X.watch_saved_session()
    local playlist=saved and saved.queue or mp.get_property_native('playlist') or {}
    if #playlist==0 then return true end
    local files,index={},0
    local playing,position,paused
    if saved then
        playing=not saved.idle and saved.index+1 or 0
        position,paused=saved.position,true
    else
        playing=not idle() and gn('playlist-pos',-1)+1 or 0
        position=gn('time-pos',0)
        paused=gb('pause',false) and not X.menu_paused_path
    end
    for i,item in ipairs(playlist) do
        if not (X.jam_shared_title and X.jam_shared_title(item.filename)) then
            local source=queue_source(item.filename)
            if not source then
                toast(X.language_text('キューを保存できません。再起動を中止しました。','Could not save the queue. Restart canceled.'))
                return false
            end
            files[#files+1]=source
            if i==playing then index=#files end
        end
    end
    if #files==0 then return true end
    local state={files=files,index=index,position=index>0 and position or 0,paused=index>0 and paused or false}
    if not write(sync_queue_path,state) then
        toast(X.language_text('キューを保存できません。再起動を中止しました。','Could not save the queue. Restart canceled.'))
        return false
    end
    sync_queue=state
    return true
end
function X.can_restore_sync_queue()
    return type(sync_queue.files)=='table' and #sync_queue.files>0 and empty_player()
end
local function clear_sync_queue()
    if not write(sync_queue_path,{}) then
        toast(X.language_text('保存済みキューを消去できません','Could not clear the saved queue'))
        return false
    end
    sync_queue={}
    return true
end
local function restore_sync_queue()
    if not X.can_restore_sync_queue() then return end
    local state=sync_queue
    local files={}
    for i,file in ipairs(state.files) do
        files[i]=queue_source(file)
        if not files[i] then
            toast(X.language_text('キューの項目が無効です','Invalid saved queue entry'))
            return
        end
    end
    local index=tonumber(state.index)
    if not index or index<1 or index>#files or index~=math.floor(index) then index=nil end
    local previous_pause=gb('pause',false)
    local added,ok=0,true
    if index then
        -- Load the selected entry first. Older mpv versions may start the
        -- first appended item before a later playlist selection takes effect.
        local pos=tonumber(state.position)
        if pos and pos>0 and pos<math.huge then pending={path=files[index]:gsub('^ytdl://',''),pos=pos} end
        mp.set_property_bool('pause',true)
        ok=mp.commandv('loadfile',files[index],'replace')
        if ok then added=1 end
    end
    for i,file in ipairs(files) do
        if not ok then break end
        if i~=index then
            ok=mp.commandv('loadfile',file,'append')
            if ok then added=added+1 end
        end
    end
    if ok and index and index>1 then ok=mp.commandv('playlist-move','0',tostring(index)) end
    if not ok or not clear_sync_queue() then
        pending=nil
        for i=added-1,0,-1 do mp.commandv('playlist-remove',tostring(i)) end
        mp.set_property_bool('pause',previous_pause)
        if not ok then toast(X.language_text('キューを復元できません','Could not restore the queue')) end
        return
    end
    if index then
        mp.set_property_bool('pause',state.paused==true)
        close_ui()
    else set_mode('playlist') end
end
function X.sync_resume_rows()
    return {
        {j='あとで',title='Later',fn=back},
        {j='キューを復元',title='Restore queue',fn=restore_sync_queue},
        {j='破棄',title='Discard',fn=function() if clear_sync_queue() then back() end end},
    }
end
-- A normal launch restores the list without opening any media. Sync has
-- its own explicit restore/discard prompt and must take precedence.
local session_path=path('~~/kairo-queue.json')
local session=read(session_path)
local had_queue=type(session.files)=='table' and #session.files>0
local preserve_empty=had_queue
local function persistent_source(filename)
    if type(filename)~='string' or filename=='-' or (X.jam_shared_title and X.jam_shared_title(filename)) then return end
    local source=queue_source(filename)
    if not source then return end
    if not source:match('^%a[%w+.-]*://') then return source end
    if X.media_server_is_uri and X.media_server_is_uri(source) then return source end
    -- Never persist ephemeral player protocols or embedded login credentials.
    local url=source:lower():gsub('^ytdl://','')
    local host=url:match('^https?://([^/?#]+)')
    if host and not host:find('@',1,true) and not url:match('[?&]api_key=')
        and not url:match('[?&][%w_%-]*token=') and not url:match('[?&]x%-amz%-signature=') then
        return source
    end
end
local function restore_session()
    if X.can_restore_sync_queue() or not empty_player() then preserve_empty=false;return end
    if type(session.files)~='table' then return end
    local added,selected=0
    for i,filename in ipairs(session.files) do
        local source=persistent_source(filename)
        if source then
            if not mp.commandv('loadfile',source,'append') then
                for j=added-1,0,-1 do mp.commandv('playlist-remove',tostring(j)) end
                toast(X.language_text('キューを復元できません','Could not restore the queue'))
                return
            end
            if i==session.index then selected=added end
            added=added+1
        end
    end
    preserve_empty=false
    if selected then mp.set_property_number('playlist-current-pos',selected) end
    X.playlist_view=nil
    dirty=true
end
mp.register_event('shutdown',function()
    local saved=X.watch_saved_session and X.watch_saved_session()
    local playlist=saved and saved.queue or mp.get_property_native('playlist')
    if not playlist or (#playlist==0 and (preserve_empty or not had_queue)) then return end
    local current=(saved and saved.index or gn('playlist-pos',-1))+1
    local files,index={},0
    for i,item in ipairs(playlist) do
        local source=persistent_source(item.filename)
        if source then
            files[#files+1]=source
            if i==current then index=#files end
        end
    end
    local state=#files>0 and {files=files,index=index} or {}
    if not write(session_path,state) then mp.msg.warn('Could not save the playback queue') end
end)
mp.add_timeout(.25,function()
    if mode=='home' and X.can_restore_sync_queue() then set_mode('sync-resume')
    else restore_session() end
    session=nil
end)
