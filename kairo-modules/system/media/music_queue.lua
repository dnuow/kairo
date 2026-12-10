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
    if shuffled_ids and not shuffle_matches(mp.get_property_native('playlist') or {}) then
        shuffled_ids=nil
        X.music_queue_cache=nil
        dirty=true
    end
end)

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
    local playlist=mp.get_property_native('playlist') or {}
    if #playlist==0 then return true end
    local files,index={},0
    local playing=not idle() and gn('playlist-pos',-1)+1 or 0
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
    local state={files=files,index=index,position=index>0 and gn('time-pos',0) or 0,
        paused=index>0 and gb('pause',false) and not X.menu_paused_path or false}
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
mp.add_timeout(.25,function()
    if mode=='home' and X.can_restore_sync_queue() then set_mode('sync-resume') end
end)
