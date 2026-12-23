-- Session only. Leave the queue and saved playback preferences intact.
local active, tick
local units={tracks='Tracks',albums='Albums',episodes='Episodes'}
local function refresh()
    dirty=true
    X.wake('background')
end
local function clear()
    local counting=active and active.left
    if tick then tick:kill();tick=nil end
    if active and active.repeat_one and gp('loop-file','no')=='no'
        and gp('loop-playlist','no')==active.repeat_list then
        mp.set_property('loop-file',active.repeat_one)
    end
    active=nil
    if counting and X.crossfade_changed then X.crossfade_changed() end
    refresh()
end
local function solo()
    if not X.context_room_busy() then return true end
    if active then clear() end
    toast(X.ui_text('Sleep timer is for solo playback'))
    return false
end
local function finish()
    if not solo() then return end
    clear()
    X.cancel_menu_pause()
    if not idle() then mp.set_property_bool('pause',true) end
    toast(X.ui_text('Sleep timer ended'))
end
function X.sleep_counting()
    return active and active.left~=nil
end
local function remaining()
    if active.at then return active.at-os.time() end
    return active.deadline-mp.get_time()
end
function X.sleep_status()
    if not active then return X.ui_text('Timer off') end
    if active.left then return X.ui_text(units[active.kind])..' × '..active.left end
    local seconds=math.max(0,math.ceil(remaining()))
    local countdown=string.format('%02d:%02d:%02d',math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60)
    return active.at and os.date('%H:%M',active.at)..' · '..countdown or countdown
end
local function update()
    if not active or not solo() then return end
    if not active.left and remaining()<=0 then finish()
    elseif mode=='sleep-timer' or mode=='settings' or mode=='music-media-options' then refresh() end
end

-- Prefer the indexed release (including server IDs and multi-disc grouping).
-- For loose files, use live metadata and fall back to the containing folder.
local function album()
    local p=absolute(gp('path',''))
    local record=X.records_by_key and X.records_by_key[X.key(p)]
    if record and record.album_key and X.records_rev==(X.index_rev or 0) then return record.album_key end
    local tags=X.music_tags()
    local dir=X.dirname(p)
    local folder=X.basename(dir):lower()
    if folder:match('^cd[%s._%-]*%d+$') or folder:match('^dis[ck][%s._%-]*%d+$') then dir=X.dirname(dir) end
    return X.key(dir)..'\n'..(tags.album or ''):lower():match('^%s*(.-)%s*$')
end
local function start_item()
    active.audio=X.audio_file()
    active.ended=false
    local pos=gn('playlist-pos',-1)
    local total=gn('playlist-count',0)
    active.pos=pos
    active.last=pos>=0 and total>0 and pos+1>=total
    if active.kind=='albums' then active.album=active.audio and album() or nil end
end
local function count()
    active.left=active.left-1
    if active.left==0 then finish() else refresh() end
end
local function ended(held)
    if not X.sleep_counting() or active.audio==nil or active.ended or not solo() then return end
    active.ended=true
    if active.kind=='albums' then
        -- At end-file mpv may already point to the next item. Compare
        -- the actual successor once its tags have loaded.
        if active.album and held and active.last then active.album=nil;count() end
    elseif (active.kind=='tracks')==active.audio then count() end
end
mp.register_event('file-loaded',function()
    if not X.sleep_counting() or not solo() then return end
    local previous=active.ended and active.album
    local pos=gn('playlist-pos',-1)
    local wrapped=(active.last and pos==0) or (active.pos and pos>=0 and pos<=active.pos and gp('loop-playlist','no')~='no')
    start_item()
    if previous and (wrapped or previous~=active.album) then count() end
end)
-- eof-reached alone can be raised while the audio device is still
-- draining. Only use it for keep-open, which never emits end-file.
local function held_end()
    if not X.sleep_counting() or not gb('eof-reached',false) then return end
    active.last=gn('playlist-pos',-1)+1>=gn('playlist-count',0)
    if gb('pause',false) and gp('keep-open','no')~='no'
        and gn('time-pos',0)+.05>=gn('duration',0) then ended(true) end
end
mp.observe_property('eof-reached','bool',held_end)
mp.observe_property('pause','bool',held_end)
mp.register_event('end-file',function(event)
    if event.reason=='eof' then ended(false)
    elseif X.sleep_counting() then active.ended=false;active.audio=nil end
end)
mp.observe_property('idle-active','bool',function(_,idle)
    if idle and X.sleep_counting() and active.ended and active.album and solo() then
        active.album=nil;count()
    end
end)

local function clock_target(value)
    local h,m=value:match('^(%d%d?):(%d%d)$')
    if not h or tonumber(h)>23 or tonumber(m)>59 then return end
    local now=os.time()
    local t=os.date('*t',now)
    t.hour,t.min,t.sec,t.isdst=tonumber(h),tonumber(m),0,nil
    local at=os.time(t)
    if at<=now then t.day=t.day+1;t.isdst=nil;at=os.time(t) end
    return at
end
local function arm(kind,value)
    if not solo() then return end
    value=value:match('^%s*(.-)%s*$')
    local timer={kind=kind}
    if kind=='clock' then
        timer.at=clock_target(value)
        if not timer.at then toast(X.ui_text('Enter a time from 00:00 to 23:59'));return end
    else
        local n=tonumber(value:match('^%d+$'))
        if not n or n<1 or n>9999 then toast(X.ui_text('Enter a whole number from 1 to 9999'));return end
        if kind=='minutes' then timer.deadline=mp.get_time()+60*n
        else timer.left=n end
    end
    clear()
    active=timer
    if timer.left then
        -- Infinite file repeat never emits an end-file event. Suspend it for
        -- the count, unless the listener subsequently changes repeat mode.
        local repeat_one=gp('loop-file','no')
        if (repeat_one=='inf' or repeat_one=='yes') and mp.set_property('loop-file','no') then
            timer.repeat_one=repeat_one
            timer.repeat_list=gp('loop-playlist','no')
        end
        if X.media_loaded then start_item() end
        if X.crossfade_changed then X.crossfade_changed() end
    end
    tick=mp.add_periodic_timer(1,update)
    if not idle() then close_ui() else back() end
    toast(X.ui_text('Sleep timer')..' · '..X.sleep_status())
end
function X.sleep_open()
    if solo() then set_mode('sleep-timer') end
end
function X.sleep_rows()
    local rows={}
    if active then
        rows[1]={title='Cancel sleep timer',sub=X.sleep_status(),fn=function()
            clear();back();toast(X.ui_text('Sleep timer canceled'))
        end}
    end
    local function option(kind,title,detail,initial)
        rows[#rows+1]={title=title,sub=detail,fn=function()
            X.text_input(title,initial,function(value) arm(kind,value) end)
        end}
    end
    option('minutes','Minutes from now','Count down even while paused','30')
    option('clock','At local time','HH:MM · 24 h',os.date('%H:%M',os.time()+3600))
    option('tracks','Number of tracks','1 = end of this track','1')
    option('albums','Number of albums','1 = end of this album in the queue','1')
    option('episodes','Number of episodes','1 = end of this video','1')
    return rows
end
