local events,observers,props={},{},{path='/music/track',pause=false}
local now,wall=10,os.time({year=2026,month=4,day=5,hour=23,min=58,sec=0})
local tick,entry,room,notice,stopped,paused,idling
local tags={album='First'}
local audio=true
local function noop() end
local function identity(x) return x end
function gp(k,d) if props[k]~=nil then return props[k] end;return d end
gn,gb=gp,gp
function idle() return idling end
function toast(value) notice=value end
function set_mode(v) mode=v end
close_ui,back,absolute=noop,noop,identity
mp={
    get_time=function() return now end,
    register_event=function(k,fn) events[k]=fn end,
    observe_property=function(k,_,fn) observers[k]=fn end,
    set_property_bool=function(k,v) assert(k=='pause' and v);paused=v end,
    set_property=function(k,v) assert(k=='loop-file');props[k]=v;return true end,
    add_periodic_timer=function(_,fn)
        assert(not tick)
        tick=fn
        return {kill=function() tick=nil end}
    end,
}
X={media_loaded=true,ui_text=identity,wake=noop,key=identity,
    dirname=function(p) return p:match('^(.*)/') or '' end,
    basename=function(p) return p:match('([^/]+)$') or '' end,
    context_room_busy=function() return room end,
    text_input=function(_,_,cb) cb(entry) end,
    audio_file=function() return audio end,
    music_tags=function() return tags end,
    cancel_menu_pause=function() stopped=true end,
}
local real_time=os.time
os.time=function(t) if t then return real_time(t) end;return wall end
dofile('kairo-modules/system/media/sleep_timer.lua')
local function arm(title,value)
    X.sleep_open()
    entry=value
    for _,row in ipairs(X.sleep_rows()) do
        if row.title==title then row.fn();return end
    end
    error('Missing timer action '..title)
end
local function done()
    assert(stopped and paused and not tick and not X.sleep_counting())
    stopped,paused=nil,nil
end
local function advance(why,album)
    events['end-file']({reason=why or 'eof'})
    tags.album=album or tags.album
    events['file-loaded']()
end
arm('Minutes from now',' 1 ')
assert(X.sleep_status()=='00:01:00')
for _,v in ipairs({'0','-1','1.2','10000','','none'}) do
    arm('Number of tracks',v)
    assert(X.sleep_status()=='00:01:00' and notice:find('whole number'))
end
now=69;tick();assert(not paused and X.sleep_status()=='00:00:01')
now=70;tick();done()
arm('At local time','00:01')
assert(X.sleep_status():find('00:03:00'))
for _,v in ipairs({'24:00','09:60','4:9','noon'}) do
    arm('At local time',v)
    assert(notice:find('23:59') and X.sleep_status():find('00:03:00'))
end
wall=wall+180;tick();done()
props['loop-file']='inf'
arm('Number of tracks','2')
assert(props['loop-file']=='no')
advance('stop');advance('error')
props['eof-reached']=true;observers['eof-reached']()
assert(X.sleep_status():find('2$'))
advance()
assert(X.sleep_status():find('1$'))
advance();done()
assert(props['loop-file']=='inf')
props['loop-file']='no'
arm('Number of episodes','1')
audio=false;advance();assert(not paused)
advance();done()
audio=true
arm('Number of albums','2')
advance();advance('stop','Second');advance(nil,'Third')
assert(X.sleep_status():find('1$'))
advance(nil,'Fourth');done()
props['playlist-pos']=3;props['playlist-count']=4
props['keep-open']='yes';props.pause=true
props['time-pos']=24;props.duration=25
arm('Number of albums','1')
observers['eof-reached']();assert(not paused)
props['time-pos']=25;observers.pause();done()
arm('Number of tracks','2')
observers.pause();events['end-file']({reason='eof'})
assert(X.sleep_status():find('1$'))
arm('Cancel sleep timer');assert(not tick and not paused)
arm('Minutes from now','1')
room=true;now=now+61;tick();assert(not paused and not tick)
room=false;idling=true
arm('Minutes from now','1')
now=now+61;tick();assert(not paused and not tick)
os.time=real_time
print('Sleep timer tests passed')
