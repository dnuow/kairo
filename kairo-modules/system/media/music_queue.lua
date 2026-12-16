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

local dj_track,dj_job
local function dj_context()
    if prefs.music_auto_dj~='yes' or X.quitting or not X.media_loaded or not X.audio_only
        or gb('pause',false) or X.jam_guest_media and X.jam_guest_media()
        or gp('loop-file','no')~='no' or gp('loop-playlist','no')~='no' then return end
    local position=gn('playlist-pos',-1)
    if position<0 or position+1~=gn('playlist-count',0) then return end
    local duration=gn('duration',0)
    if duration<=0 or duration-gn('time-pos',0)>22 then return end
    local track=mp.get_property_number('playlist/'..position..'/id')
    return track,gp('path')
end

function X.music_auto_dj_suppress()
    dj_job=nil
    dj_track=mp.get_property_number('playlist/'..gn('playlist-pos',-1)..'/id')
end

local function continue_music()
    local track,source=dj_context()
    if not track or track==dj_track or dj_job or not source then return end
    local server=X.media_server_is_uri and X.media_server_is_uri(source)
    if not server and #X.library.files==0 then return end
    local job={}
    dj_job=job
    local seed=X.tags(source)
    local artist=tostring(seed.artist or ''):lower()
    local album=tostring(seed.album or ''):lower()
    local excluded={[X.key(source)]=true}
    for _,row in ipairs(mp.get_property_native('playlist') or {}) do
        if row.filename then excluded[X.key(row.filename)]=true end
    end
    local recent={}
    for i=1,math.min(#history,20) do
        if history[i].path then recent[X.key(history[i].path)]=true end
    end
    local function current(revision)
        if dj_job~=job then return false end
        if dj_context()==track and (not revision or X.records_rev==revision) then return true end
        dj_job=nil
        return false
    end
    local function finish()
        dj_job=nil
        dj_track=track
    end
    local function append(path,title)
        if not mp.commandv('loadfile',path,'append') then return false end
        X.music_queue_cache=nil
        toast(X.language_text('自動選曲','Auto DJ queued')..' · '..(title or X.title(path)))
        return true
    end
    local function from_local()
        if #X.library.files==0 then finish();return end
        X.index_records(function(records)
            if not current() then return end
            local revision=X.records_rev
            X.schedule_catalog_work(function(checkpoint)
                local chosen={}
                for i,row in ipairs(records) do
                    if row.kind=='Music' and not row.server and not excluded[row.key] then
                        local score=(recent[row.key] and 0 or 8)
                        if artist~='' and artist~='unknown artist' and row.artist:lower()==artist then
                            score=score+(row.album:lower()==album and 3 or 4)
                        end
                        score=score+math.random()
                        if #chosen<12 or score>chosen[#chosen].score then
                            chosen[#chosen+1]={score=score,row=row}
                            table.sort(chosen,function(a,b) return a.score>b.score end)
                            chosen[13]=nil
                        end
                    end
                    if i%64==0 then checkpoint() end
                end
                return chosen
            end,function() return current(revision) end,function(chosen)
                finish()
                for _,entry in ipairs(chosen) do
                    local row=entry.row
                    local file=utils.file_info(row.path)
                    if file and file.is_file and append(row.path,row.title) then break end
                end
            end)
        end)
    end
    if not server then from_local();return end
    X.media_server_dj(source,recent,excluded,current,function(uri,title)
        if not current() then return end
        if uri and append(uri,title) then finish() else from_local() end
    end)
end
mp.register_event('file-loaded',function() dj_track=nil;dj_job=nil end)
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
