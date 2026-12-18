-- Native Watch defense regressions. Input, playback and tray Lua are real;
-- every player command, script callback, mailbox and Windows helper is mocked.
local function noop() end
local function load_module(name,env)
    local filename='kairo-modules/system/'..name..'.lua'
    local chunk
    if setfenv then chunk=assert(loadfile(filename));setfenv(chunk,env)
    else chunk=assert(loadfile(filename,'t',env)) end
    chunk()
end

local room,poll,complete
local keys,commands,notices,room_controls={},{},{},{}
local mail,args=''
local X={wake=noop,sound=noop,abort_thumbnail=noop,reset_osd_overlay=noop,trim_memory=noop,
    shown={},icon_shown={},language_text=function(_,en) return en end,ui_text=function(s) return s end}
local env=setmetatable({
    X=X,overlay={update=noop},mode='clean',prefs={close_to_tray='no',minimize_to_tray='no'},
    package={config=[=[\
;
?
!
-]=]},list_names={library=true},hits={},sel=12,offset=0,
    clamp=function(n,lo,hi) return math.min(hi,math.max(lo,n)) end,
    idle=function() return false end,gp=function(_,fallback) return fallback end,
    gn=function(_,fallback) return fallback end,gb=function(_,fallback) return fallback end,
    path=function(p) return (p:gsub('^~~/','fixture/')) end,
    update_current=noop,save_history=noop,
    toast=function(s) notices[#notices+1]=s end,
    utils={getpid=function() return 42 end,file_info=function() return {} end},
    io={open=function() return {close=noop,seek=noop,read=function()
        local data=mail;mail='';return data
    end} end},
    os={remove=noop},
    mp={
        add_key_binding=function(_,name,fn) keys[name]=fn end,
        add_forced_key_binding=noop,remove_key_binding=noop,register_script_message=noop,register_event=noop,
        observe_property=noop,set_property_native=noop,set_property_bool=noop,set_property=noop,
        get_time=function() return 10 end,get_property_native=function() return nil end,
        commandv=function(...) commands[#commands+1]=table.concat({...},' ');return true end,
        command=function(c) commands[#commands+1]=c end,
        add_periodic_timer=function(_,fn) poll=fn;return {kill=noop} end,
        command_native_async=function(spec,fn) args=spec.args;complete=fn;return 1 end,
    },
}, {__index=_G})
X.jam_room=function() return room end
X.jam_guest_media=function() return room and room.role=='guest' and room or nil end
X.jam_music_media=function() return room and not room.watch and X.jam_guest_media() or nil end
X.jam_control=function(action) room_controls[#room_controls+1]=action end
for _,name in ipairs({'media/watch_playback','input/navigation','input/bindings','system/tray'}) do load_module(name,env) end
local function pages()
    keys['page-up']();keys['page-down']()
end
local function tray(commands)
    mail=commands;poll()
end
local function no_transport_since(n,d,expected,label)
    assert(#commands==n,label..': local transport must not be dispatched for a Watch guest')
    assert(#notices==d+expected and notices[#notices]=='Host controls playback',label..': shared permission feedback')
end
local function expected_pair(n,a,b)
    assert(#commands==n+2 and commands[n+1]==a and commands[n+2]==b)
end

pages()
expected_pair(0,'add chapter -1','add chapter 1')
assert(X.tray_start() and args[7]=='Previous track' and args[8]=='Next track')
tray('bn')
expected_pair(2,'playlist-prev weak','playlist-next weak')
tray('p')
assert(commands[5]=='cycle pause')
tray('h')
assert(X.tray_hidden and X.tray_session)

-- Host transport remains local; Jam guest tray actions reach the room handler.
room={watch=true,role='host',url='fixture://host',state={status='waiting'}}
local n=#commands;pages();tray('bn')
assert(#commands==n+4 and commands[n+1]=='add chapter -1' and commands[n+4]=='playlist-next weak')
room={watch=false,role='guest',url='fixture://jam',state={status='waiting'}}
assert(X.room_playback_enter(room,true) and X.room_music_guest())
n=#commands;pages();tray('bnp')
assert(#commands==n+2 and commands[n+1]=='add chapter -1' and commands[n+2]=='add chapter 1')
assert(table.concat(room_controls,',')=='previous,next,toggle')
X.watch_playback_stop(room,false)

mail='bn' -- queued before Watch switches into guest mode
room={watch=true,role='guest',url='fixture://watch',state={status='waiting'}}
assert(X.watch_playback_enter(room))
assert(X.watch_native_guest() and X.watch_media()==room)
if not arg or arg[1]~='tray-only' then
    for _,view in ipairs({'clean','panel','watch-together'}) do
        env.mode=view;env.input_mode='mouse';env.hover_id='test hover'
        local before,denied=#commands,#notices
        pages()
        no_transport_since(before,denied,2,view)
        assert(env.input_mode=='keyboard' and env.hover_id==nil)
    end
end
if not arg or arg[1]~='keyboard-only' then
    -- Eligibility is checked at consumption, including a batch for a tray
    -- session that was opened before the room selected a guest role.
    local before,denied=#commands,#notices
    poll()
    no_transport_since(before,denied,2,'tray')
    tray('p')
    assert(room_controls[4]=='toggle' and #commands==before,'Tray pause keeps its approved room handler')
end

local before,denied=#commands,#notices
X.list_capacity=function() return 4 end
X.list_length=function() return 14 end
X.list_step=function() return 1 end
X.scroll_selection=noop
env.mode='library';env.sel=12
keys['page-up']();assert(env.sel==8)
keys['page-down']();assert(env.sel==12)
local font_steps={}
X.font_page=function(d) font_steps[#font_steps+1]=d end
env.mode='font-preview';pages()
assert(#font_steps==2 and font_steps[1]==-1 and font_steps[2]==1)
local categories={}
X.settings_capacity=function() return 4 end
X.settings_category=function(n,focus) assert(focus=='categories');categories[#categories+1]=n end
env.mode='settings';env.settings_focus='categories';env.category=6
pages()
assert(#categories==2 and categories[1]==2 and categories[2]==10)
assert(#commands==before and #notices==denied,'Page focus must not invoke the transport guard')

if keys['playback-focus-next'] then -- installed dock focus, where present
    env.mode='panel'
    X.panel_hit_guest=false
    env.hits={{id='transport-next',x=10,y=10,fn=function() error('Stale enabled transport hit') end}}
    keys['playback-focus-next']()
    assert(not X.collection_focus,'Stale host geometry must not receive guest keyboard focus')
    X.panel_hit_guest=true
    local activations=0
    env.hits={{id='transport-next',x=10,y=10},
        {id='panel-audio',x=20,y=10,fn=function() activations=activations+1 end}}
    keys['playback-focus-next']()
    assert(X.collection_focus=='panel-audio')
    env.dirty=false;keys.enter()
    assert(activations==1 and #commands==before)
end

X.watch_playback_stop(room,false);room=nil
env.mode='clean'
n=#commands;pages();tray('bn')
assert(#commands==n+4 and commands[n+1]=='add chapter -1' and commands[n+4]=='playlist-next weak')
complete(true,{status=0})
assert(not X.tray_session and not X.tray_hidden)
print('Watch guest transport consistency, ordinary navigation, and mocked tray actions passed')
