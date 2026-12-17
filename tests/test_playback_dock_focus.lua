local function load_module(name,env)
    local chunk
    if setfenv then chunk=assert(loadfile(name));setfenv(chunk,env)
    else chunk=assert(loadfile(name,'t',env)) end
    chunk()
end

local function noop() end
local W,H=960,600
local keys,bound,commands,labels={},{},{},{}
local guest
local env=setmetatable({W=W,H=H,shift=0,mx=-1,my=-1,mode='panel',
    EN='EN',NUM='NUM',X={},C=setmetatable({}, {__index=function() return 'color' end}),
    prefs={timeline_bookmarks='no',seek=5,volume_step=2},hits={},list_names={}},
    {__index=_G})
local X=env.X
env.mp={
    add_key_binding=function(key,name,fn) keys[name]=fn;if key then bound[key]=fn end end,add_forced_key_binding=noop,
    register_script_message=noop,observe_property=noop,register_event=noop,
    add_periodic_timer=noop,add_timeout=noop,get_time=function() return 1 end,
    get_property_native=noop,commandv=function(...) commands[#commands+1]={...};return true end,
}
env.gn=function(key,default) if key=='duration' then return 100 end;return default end
env.gp=function(_,default) return default end
env.gb=function(_,default) return default end
env.clamp=function(v,a,b) return math.max(a,math.min(v,b)) end
env.names=function(_,english) return english end
env.clock=tostring;env.rect=noop;env.txt=noop;env.idle=function() return false end
env.hit=function(id,x,y,w,h,fn)
    env.hits[#env.hits+1]={id=id,x=x,y=y,w=w,h=h,fn=fn}
end
X.layout={extent=function(w,n,gap) return w*n+gap*(n-1) end}
X.playback_dock_height=function() return 132 end
X.playback_header_height=function() return 32 end
X.button_face=function() return 'color','color',0 end
X.timer_enabled=function() return false end
X.timeline_position=function() return 0 end
X.jam_video_available=function() return false end
X.language_text=function(_,english) return english end
X.watch_media=function() if guest then return guest,{title='Shared'},0,100 end end
X.label=function(_,_,label) labels[#labels+1]=label end
for _,k in ipairs({'playback_surface','alpha','timer_text','closed_track','track_fill','track_thumb',
    'panel_controls','timeline_hover_leave','wake','sound','bookmark_open','bookmark_quick',
    'favorite_current','close_media','toggle_fullscreen','jam_leave'}) do X[k]=noop end
X.favorite_current_active=function() return false end
X.control_icon_size=function() return 20 end
X.ui_icon=function() return true end

local dir='kairo-modules/system/'
load_module(dir..'pages/playback.lua',env)
load_module(dir..'input/navigation.lua',env)
load_module(dir..'input/pointer_tick.lua',env)
load_module(dir..'input/bindings.lua',env)
load_module(dir..'pages/home.lua',env)
-- Preserve the key-to-mode effect without initializing a desktop or media.
env.set_mode=function(value) env.mode=value;X.collection_focus=nil;env.hits={} end

local function draw()
    env.hits={};labels={}
    env.draw_panel()
    env.dirty=false
end
local function has(label)
    for _,text in ipairs(labels) do if text==label then return true end end
    return false
end
local function focused() return X.collection_focus end

draw()
keys.panel()
assert(env.mode=='clean','Legacy Tab must still hide a visible dock')
env.mode='panel';draw()
assert(keys['playback-focus-next'],'Missing Ctrl+Tab dock action')
keys['playback-focus-next']()
assert(focused()=='panel-playlist' and X.playback_hide_blocked(false),'First enabled header action should get visible keyboard focus')
draw()
keys['playback-focus-next']()
assert(focused()=='panel-bookmarks')
keys['playback-focus-previous']()
assert(focused()=='panel-playlist')
keys['playback-focus-previous']()
assert(focused()=='panel-close')
draw()
assert(has('Close media'),'Focused icon should expose its text hint')

keys.right()
keys.up()
assert(commands[1][1]=='seek' and commands[1][2]=='5','Arrow seek was intercepted')
assert(commands[2][1]=='add' and commands[2][2]=='volume','Arrow volume was intercepted')
assert(focused()=='panel-close')
keys['playback-focus-next']()
draw()
X.resize_until=2
keys.enter()
assert(env.mode=='panel','Must not invoke a hit in a resizing dock')
X.resize_until=nil
env.dirty=true
keys.enter()
assert(env.mode=='panel','Must not invoke an unpublished focus target')
draw()
keys.enter()
assert(env.mode=='playlist' and focused()==nil,'Enter must invoke the currently displayed button')

env.mode='panel';draw()
keys['playback-focus-next']()
draw()
guest={state={status='playing'}}
keys.enter()
assert(env.mode=='panel','Must ignore a host/local hit after transitioning to guest')
draw()
X.collection_focus=nil
local seen={}
for _=1,#env.hits do
    keys['playback-focus-next']()
    seen[focused()]=true
end
assert(not seen.seek and not seen['transport-play'] and not seen['panel-bookmark-add'],
    'Never cycle to sliders or disabled guest actions')
assert(seen['panel-subtitles'] and seen['panel-fullscreen'],'Guest should retain allowed actions')
draw()
keys.back()
assert(env.mode=='clean' and focused()==nil,'ESC still closes the dock and clears focus')
env.mode='panel';draw()
keys['playback-focus-next']()
-- Drive the real pointer tick: mouse movement must relinquish keyboard focus.
local original_property=env.mp.get_property_native
env.mp.get_property_native=function(key)
    if key=='mouse-pos' then return {x=100,y=300,hover=true} end
    return original_property(key)
end
env.mp.get_osd_size=function() return W,H end
env.last_frame=0;env.lastmx=-100;env.lastmy=-100;env.opened=0
env.render=noop
X.resize_check=function() return true end
X.refresh_interval=function() return .01 end
X.motion_ms=function() return 0 end
X.osd_w,X.osd_h=W,H
X.pointer_target=noop
X.ui_ticks=0
env.tick()
assert(env.input_mode=='mouse' and focused()==nil and not X.playback_hide_blocked(false),
    'Mouse navigation restores the original auto-hide behavior')
assert(not bound.SPACE,'The opt-in controls must not take over Space')
print('Opt-in playback dock focus passed')
