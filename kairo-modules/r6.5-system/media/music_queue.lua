function X.music_repeat()
    local loop=gp('loop-playlist','no')
    if gp('loop-file','no')=='inf' then mp.set_property('loop-file','no');mp.set_property('loop-playlist','no')
    elseif loop=='inf' then mp.set_property('loop-playlist','no');mp.set_property('loop-file','inf')
    else mp.set_property('loop-playlist','inf');mp.set_property('loop-file','no') end
    stored['loop-playlist']=gp('loop-playlist','no');stored['loop-file']=gp('loop-file','no');save_prefs();dirty=true
end
function X.music_shuffle()
    local ok=mp.commandv('playlist-shuffle')
    if ok then toast('Queue shuffled; current track kept') end
    dirty=true
end

