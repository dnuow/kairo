-- Drive the real frame scheduler with a stationary pointer and a stub compositor.
local now,layouts=1,0
local function noop() end
local function yes() return true end
mp={get_time=function() return now end,get_osd_size=function() return 1280,720 end,get_property_native=noop}
X={ui_ticks=0,osd_w=1280,osd_h=720,resize_check=yes,full_app_presentation=noop,
    motion_ms=function() return 140 end,music_entering=true,music_entry_ready=yes,
    music_entry_layer=function(ms) assert(ms==-1 or ms==91) return true end,
    draw_music=function() layouts=layouts+1;layers[1]='queue' end,
    sync_icons=noop,sync_thumbs=noop,osd_draw=noop,playback_header_height=function() return 0 end,
    playback_dock_height=function() return 0 end}
function clamp(v,a,b) return math.max(a,math.min(v,b)) end
layout=yes;idle=noop;rect=noop;C={};anim={};overlay={update=noop}
mode='music';prefs={motion_style='Fluid',menu_gpu='yes'}
input_mode='keyboard';lastmx=-100;lastmy=-100
W,H=1280,720
opened=now;last_frame=now;dirty=true
dofile('kairo-modules/system/render/frame.lua')
dofile('kairo-modules/system/input/pointer_tick.lua')
for i=0,20 do now=1+i/100;tick() end
print('Music layouts',layouts)
assert(layouts==1)
dirty=true;tick();assert(layouts==2)
X.music_entry_ready=noop;X.music_entering=true;opened=now;dirty=true
for i=0,20 do now=1.2+i/100;tick() end
assert(layouts>10 and not X.music_entering)
