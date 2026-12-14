local captured,actions
local noop=function() end
local X={ui_text=function(t) return t end,menu_size=function() return 640,380 end,
    divider=noop,section_face=noop,label=noop,wake=noop,scrollbar=noop,scroll_selection=noop,
    role_soft=function(_,_,_,buttons) actions=buttons end,
    text_input=function(_,_,handle) handle('watch') end}
local env=setmetatable({X=X,mode='activity-log',stored={},allowed={},KAIRO_VERSION='test',
    frame=function() return 0,0 end,sel=1,offset=0,bevel=noop,txt=noop,rect=noop,toast=noop,
    clamp=function(n,a,b) return math.min(math.max(a,n),b) end,
    mp={set_property_native=function(_,t) captured=t;return true end},C={}}, {__index=_G})
local menu_size=env.X.menu_size
assert(loadfile('kairo-modules/system/render/layout.lua','t',env))()
env.X.menu_size=menu_size
assert(loadfile('kairo-modules/system/pages/settings.lua','t',env))()
assert(loadfile('kairo-modules/system/pages/lists.lua','t',env))()
X.activity_log('Media Sharing','KS1-secret')
X.activity_log('Watch Together','https://example.test/private')
X.activity_log('Watch Together','C:\\Music\\Sensitive File.mp4')
X.activity_log('Watch Together','Room hosted')
env.draw_list()
actions[3][3]()
assert(captured:find('Room hosted') and not captured:find('secret'))
assert(captured:find('private details omitted',1,true))
assert(not captured:find('example') and not captured:find('Sensitive'))
actions[2][3]()
assert(#env.get_list()==3)
actions[3][3]()
assert(not captured:find('Media Sharing'))
X.jam_room=function() return {watch=true,role='guest',selected_route='Relayed',state_roundtrip=.16,
    caption_status='Original layout',state={quality={profile='high',video_kbps=5000,mode='Auto'}},
    watch_health={starved=true,speed=2150000,buffer=3.5,drift=-.012,suggest='Low'}} end
env.grad=noop
env.draw_list()
actions[3][3]()
assert(captured:find('Round trip 160 ms',1,true) and captured:find('Sync -12 ms',1,true))
assert(captured:find('Receiving 17.2 Mbit/s',1,true))
assert(captured:find('Original layout',1,true) and captured:find('Buffer empty',1,true))
assert(captured:find('5000 kbps ceiling',1,true))
actions[4][3]()
assert(#env.get_list()==5 and env.offset==0 and env.sel==1)
X.activity_log('Jams','Reconnecting')
X.activity_log('Jams','Reconnecting')
assert(#env.get_list()==6 and env.get_list()[1].event=='Reconnecting (x2)')
X.activity_log('Jams','Switching to live audio','Progressive copy | Decoder paused | No progress for 6 seconds','warn')
X.activity_log('Jams','Rejected input','Authorization: sample-secret')
X.activity_log('Sync','Download failed','https://host.invalid/secret','error')
X.text_input=function(_,_,handle) handle('decoder paused') end
actions[2][3]()
assert(#env.get_list()==1)
actions[3][3]()
assert(captured:find('WARN  Switching to live audio',1,true) and captured:find('Decoder paused',1,true))
env.draw_list()
actions[4][3]()
actions[3][3]()
assert(not captured:find('secret') and not captured:find('invalid'))
X.jam_room=function() return {role='guest',state={status='playing',queue={}}} end
X.jam_audio_diagnostics=function() return 'Progressive copy | Clock advancing' end
actions[3][3]()
assert(captured:find('system volume mixer',1,true))
X.jam_audio_diagnostics=function() return 'Live stream | Muted' end
actions[3][3]()
assert(captured:find('Unmute KAIRO',1,true))
for i=1,260 do X.activity_log('Playback','Track loaded','Elapsed '..i..' ms') end
assert(#env.get_list()==240 and env.get_list()[1].detail=='Elapsed 260 ms')
print('Activity log search, clear, readings and copy checks passed')
