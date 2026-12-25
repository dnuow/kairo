function X.music_repeat()
    local loop=gp('loop-playlist','no')
    if gp('loop-file','no')=='inf' then mp.set_property('loop-file','no');mp.set_property('loop-playlist','no')
    elseif loop=='inf' then mp.set_property('loop-playlist','no');mp.set_property('loop-file','inf')
    else mp.set_property('loop-playlist','inf');mp.set_property('loop-file','no') end
    stored['loop-playlist']=gp('loop-playlist','no');stored['loop-file']=gp('loop-file','no')
    if X.observed and X.observed_set then
        X.observed['loop-playlist']=stored['loop-playlist'];X.observed_set['loop-playlist']=true
        X.observed['loop-file']=stored['loop-file'];X.observed_set['loop-file']=true
    end
    save_prefs();dirty=true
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
    if #playlist<2 then
        toast(X.language_text('シャッフルするには2件以上必要です','Add at least two items to shuffle'))
        return
    end
    if not mp.commandv(active and 'playlist-unshuffle' or 'playlist-shuffle') then
        toast(X.language_text('シャッフルできませんでした','Could not shuffle the queue'))
        return
    end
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
    if shuffled_ids then
        local count=gn('playlist-count',0)
        if count~=#shuffled_ids or not shuffle_matches(mp.get_property_native('playlist') or {}) then shuffled_ids=nil end
    end
    if mode=='music' or mode=='playlist' then
        dirty=true
        if X.wake then X.wake('background') end
    end
end)

-- Resolve metadata only for painted rows. Both queue snapshots expire on
-- library revision changes, so offscreen tracks need no extra lookups.
function X.queue_details(v)
    if v.detail~=nil then return v.detail,v.detail_artist,v.detail_album end
    local path=v.filename or v.export_path
    local m=path and X.media_server_metadata and X.media_server_metadata(path)
    local override
    if path and not m and not path:find('://',1,true) then
        local key=X.key(absolute(path))
        m=X.library.media[key]
        override=X.library.overrides[key]
    end
    local parts={}
    v.duration=tonumber(v.duration)
    if m or override then
        for _,key in ipairs({'artist','album'}) do
            local text=override and override[key]
            if not text or text=='' then text=m and m[key] end
            if type(text)=='string' and text~='' and text~=v.title and text~=parts[1] then
                parts[#parts+1]=text
                if key=='artist' then v.detail_artist=text else v.detail_album=text end
            end
        end
        v.duration=v.duration or tonumber(m and m.duration)
    end
    v.detail=table.concat(parts,' · ')
    return v.detail,v.detail_artist,v.detail_album
end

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
    return -1.15*math.log(-math.log(dj_rng/2147483647))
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
    local files=X.library.files
    local pending={}
    local function finish()
        if #pending>0 and not X.scan_busy then
            X.scan_busy=true
            if not X.scan_tags(pending,#pending,'Music tags refreshed',false,true) then X.scan_busy=false end
        end
    end
    if #files<=512 or not mp.add_timeout then
        for _,file in ipairs(files) do
            local m=X.library.media and X.library.media[X.key(file)]
            if (not m or not m.dj_read) and X.library_audio_extension(file) then pending[#pending+1]=file end
        end
        finish();return
    end
    local i=1
    local function step()
        if X.quitting or X.scan_busy then return end
        local stop=mp.get_time()+.004
        while i<=#files do
            local file=files[i];i=i+1
            local m=X.library.media and X.library.media[X.key(file)]
            if (not m or not m.dj_read) and X.library_audio_extension(file) then pending[#pending+1]=file end
            if i%128==0 and mp.get_time()>=stop then mp.add_timeout(0,step);return end
        end
        finish()
    end
    mp.add_timeout(0,step)
end

local function clean(value)
    if type(value)~='string' then return '' end
    return (value:lower():gsub('^%s+',''):gsub('%s+$',''))
end
local function term(token)
    local s=clean(token)
    if s=='' or s=='unknown' or s=='other' then return end
    return (s:gsub('[%s%-_]+',''))
end
local function terms(value)
    local set,n={},0
    if type(value)=='string' then
        for token in value:gmatch('[^;,|]+') do
            local key=term(token)
            if key and not set[key] then set[key]=true;n=n+1 end
        end
    end
    return set,n
end
-- Dice similarity rewards shared tags without favouring long lists.
-- Reuse the scratch set for the entire scan.
local function similarity(set,n,value,other,seen)
    if n==0 or type(value)~='string' then return 0,0 end
    local hits,count,cross=0,0,0
    for token in value:gmatch('[^;,|]+') do
        local key=term(token)
        if key and not seen[key] then
            seen[key]=true;count=count+1
            if set[key] then hits=hits+1 elseif other and other[key] then cross=cross+1 end
        end
    end
    for k in pairs(seen) do seen[k]=nil end
    return 2*hits/(n+count),cross
end
-- Albums often share one tag string. Cache only the common values during
-- this pick, never whole tracks or a permanent second copy of the index.
local function affinity(set,n,other)
    local scores,cross,seen,count={},{},{},0
    return function(value)
        if n==0 or type(value)~='string' then return 0,0 end
        if scores[value] then return scores[value],cross[value] end
        local score,matches=similarity(set,n,value,other,seen)
        if count<512 then
            scores[value],cross[value]=score,matches
            count=count+1
        end
        return score,matches
    end
end
local notes={c=0,d=2,e=4,f=5,g=7,a=9,b=11}
local function pitch(value)
    local text=clean(value):gsub('♯','#'):gsub('♭','b')
    local wheel=text:match('^(%d%d?)[ab]$')
    if wheel and tonumber(wheel)>=1 and tonumber(wheel)<=12 then return (tonumber(wheel)-8)*7%12 end
    local note,accidental,mode=text:match('^([a-g])([#b]?)%s*(%a*)$')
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
    local n=tonumber(value) or tonumber(tostring(value):lower():match("^%s*([%d.]+)%s*bpm%s*$") or "")
    if n and n>=30 and n<=320 then return n end
end

-- Build the reference once per handoff. No file reads or tag probes per score.
local function dj_rank(source,seed,recent)
    local media=X.library.media or {}
    local meta=media[X.key(source)] or (X.media_server_metadata and X.media_server_metadata(source)) or {}
    local live={}
    for k,v in pairs(mp.get_property_native('metadata') or {}) do
        if type(k)=='string' then live[k:lower()]=v end
    end
    local genre,genre_n=terms(meta.genre or live.genre)
    local style,style_n=terms(meta.style or live.style)
    local mood,mood_n=terms(meta.mood or live.mood)
    local bpm=tempo(meta.bpm) or tempo(live.bpm or live.tbpm)
    -- Some scanners assign the same tempo to thousands of recordings.
    -- Estimate this bias from a bounded sample, without touching the files.
    local files=X.library.files or {}
    local histogram,sampled={},0
    if bpm and #files>=100 then
        for i=1,#files,math.ceil(#files/256) do
            local tag=media[X.key(files[i])]
            local n=tag and tempo(tag.bpm)
            if n then
                n=math.floor(n+.5)
                sampled=sampled+1;histogram[n]=(histogram[n] or 0)+1
            end
        end
    end
    local function tempo_weight(speed)
        local hits=histogram[math.floor(speed+.5)] or 0
        return sampled<50 and 1 or math.min(1,.04*sampled/math.max(1,hits))
    end
    local confidence=bpm and tempo_weight(bpm)
    local style_score=affinity(style,style_n,genre)
    local genre_score=affinity(genre,genre_n,style)
    local mood_score=affinity(mood,mood_n)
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
    local clean_m,clean_n={},0
    local tempo_m,tempo_n={},0
    local pitch_m,pitch_n={},0
    local year_m,year_n={},0
    local function clean_cached(v)
        if type(v)~='string' then return '' end
        local c=clean_m[v]
        if c~=nil then return c end
        c=clean(v)
        if clean_n<1024 then clean_m[v]=c;clean_n=clean_n+1 end
        return c
    end
    local function tempo_cached(v)
        if v==nil then return nil end
        local c=tempo_m[v]
        if c~=nil then return c or nil end
        c=tempo(v)
        if tempo_n<512 then tempo_m[v]=c or false;tempo_n=tempo_n+1 end
        return c
    end
    local function pitch_cached(v)
        if type(v)~='string' then return nil end
        local c=pitch_m[v]
        if c~=nil then return c or nil end
        c=pitch(v)
        if pitch_n<256 then pitch_m[v]=c or false;pitch_n=pitch_n+1 end
        return c
    end
    local function year_cached(m,row)
        local raw=m.originaldate or row.year or m.year
        if raw==nil then return nil end
        local c=year_m[raw]
        if c~=nil then return c or nil end
        c=tonumber(tostring(raw):match('^([12]%d%d%d)'))
        if year_n<512 then year_m[raw]=c or false;year_n=year_n+1 end
        return c
    end
    return function(row,id)
        local m=media[id] or row
        local a,b=clean_cached(row.artist),clean_cached(row.album)
        local same=a~='' and a~='unknown artist' and a~='various artists' and a==artist
        local styles,sg=style_score(m.style)
        local genres,gs=genre_score(m.genre)
        local moods=mood_score(m.mood)
        local linked=styles>0 or genres>0 or sg+gs>0
        local score=14*styles+7*genres+4*moods
        if styles==0 and genres==0 and sg+gs>0 then score=score+6 end
        if not linked and style_n+genre_n>0 and (m.style or m.genre) then score=score-6 end
        local speed=bpm and tempo_cached(m.bpm)
        if speed then
            local ratio=math.max(speed,bpm)/math.min(speed,bpm)
            local diff=math.min(ratio-1,math.abs(ratio*.5-1)+.045)
            score=score+math.max(-4,8-55*diff)*math.min(confidence,tempo_weight(speed))
        end
        local tone=key and pitch_cached(m.musical_key)
        if tone then
            local delta=(tone-key)%12
            local harmony=delta==0 and 4 or (delta==5 or delta==7) and 3 or delta==6 and -2 or 0
            score=score+harmony*((uncertain or clean_cached(m.key_confidence)=='low') and .25 or 1)
        end
        local duration=tonumber(m.duration)
        if duration and duration>0 and duration<45 then score=score-9 end
        local era=date and year_cached(m,row)
        if era then score=score+math.max(0,3-math.abs(date-era)/4) end
        if same then
            score=score+(sparse and 10 or -3)
            if b~='' and b==album then score=score-(sparse and 3 or 6) end
            if title~='' and title==clean_cached(row.title) then score=score-35 end
        elseif owner~='' and owner~='various artists' and owner==clean_cached(m.albumartist) then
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
        if recent[id] then score=score-75 end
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
    if not server then source=absolute(source) end
    local seed=X.tags(source)
    local excluded={[X.key(source)]=true}
    for _,row in ipairs(mp.get_property_native('playlist') or {}) do
        if row.filename then excluded[X.key(absolute(row.filename))]=true end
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
mp.add_periodic_timer(2,function() if prefs.music_auto_dj=='yes' then continue_music() end end)

-- Move the playlist cursor at the start of the blend. The incoming song
-- stays mpv's main input, so its clock, EQ, volume and pause remain native.
-- Decode only the outgoing tail, in the same filter graph and audio device.
if mp.add_hook then
    local timer,pending_mix,mixing
    local function stop_timer()
        if timer then timer:kill();timer=nil end
    end
    local function unmix()
        if not mixing then return end
        mixing=nil
        for _,f in ipairs(mp.get_property_native('af') or {}) do
            if f.label=='kairo-crossfade' then mp.commandv('af','remove','@kairo-crossfade');break end
        end
    end
    local function seconds()
        -- A blend skips the natural EOF that counts a completed song.
        if X.sleep_counting and X.sleep_counting() then return 0 end
        local n=tonumber(prefs.music_crossfade) or 0
        if n<=0 or X.quitting or gp('loop-file','no')~='no' or gp('loop-playlist','no')~='no'
            or gp('ab-loop-a','no')~='no' or gp('audio-spdif','')~='' then return 0 end
        if X.jam_room then
            local room,opening=X.jam_room()
            if room or opening then return 0 end
        end
        return math.min(10,n)
    end
    local function local_song(p)
        if not p or p=='' or p:find('://',1,true) or p:find('[%c]') or not X.library_audio_extension(p) then return end
        local file=absolute(p)
        if file:match('^%a:[/\\]') then file=file:gsub('\\','/')
        elseif not file:match('^/[^/]') then return end
        local info=utils.file_info(file)
        if info and info.is_file then return file end
    end
    local function schedule()
        stop_timer()
        if not X.audio_only or not X.media_loaded or pending_mix or X.quitting then return end
        local fade=seconds()
        if fade==0 or gb('pause',false) then return end
        local duration,pos=gn('duration',0),gn('time-pos',0)
        if duration<fade*2+1 then return end
        local left=duration-pos
        if left>fade+.04 then
            timer=mp.add_timeout(math.min(10,(left-fade)/math.max(.1,gn('speed',1))),schedule)
            return
        end
        local i=gn('playlist-pos',-1)
        if left<.4 or i<0 or i+1>=gn('playlist-count',0) or not gb('seekable',false) then return end
        if gp('aid')=='no' then return end
        local file=local_song(gp('path'))
        local next_file=local_song(gp('playlist/'..(i+1)..'/filename'))
        if not file or not next_file then return end
        local id=mp.get_property_number('playlist/'..(i+1)..'/id')
        if not id then return end
        pending_mix={file=file,id=id,start=pos,fade=left}
        local handoff=pending_mix
        mp.add_timeout(5,function() if pending_mix==handoff then pending_mix=nil end end)
        if not mp.commandv('playlist-next','weak') then pending_mix=nil end
    end
    mp.add_hook('on_preloaded',75,function()
        local m=pending_mix
        pending_mix=nil
        if not m or seconds()==0 then return end
        local i=gn('playlist-pos',-1)
        if i<0 or mp.get_property_number('playlist/'..i..'/id')~=m.id then return end
        -- Escape the option value first, then quote for the filter graph.
        local file=m.file:gsub("([\\':])","\\%1"):gsub("'","'\\''")
        local duration=string.format('%.3f',m.fade)
        local start=string.format('%.3f',m.start)
        local graph="amovie=filename='"..file.."':sp="..start..",atrim=start="..start..
            ",asetpts=PTS-STARTPTS,afade=t=out:d="..duration.."[tail];[in]afade=t=in:d="..duration..
            "[song];[song][tail]amix=inputs=2:duration=first:normalize=0[out]"
        local filters=mp.get_property_native('af') or {}
        table.insert(filters,1,{name='lavfi',label='kairo-crossfade',params={graph=graph}})
        mixing=mp.set_property_native('af',filters)
    end)
    mp.register_event('end-file',function() stop_timer();unmix() end)
    mp.register_event('seek',function() stop_timer();unmix() end)
    mp.register_event('playback-restart',schedule)
    mp.observe_property('pause','bool',schedule)
    mp.observe_property('speed','number',schedule)
    function X.crossfade_changed()
        if seconds()==0 then pending_mix=nil;unmix() end
        schedule()
    end
end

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
