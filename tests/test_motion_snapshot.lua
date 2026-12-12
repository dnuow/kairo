-- Opening and resizing can finish without a change to the ASS payload.
local now,prepares=1,0
local function noop() end
local function yes() return true end
W,H=1280,720
mp={get_time=function() return now end,get_osd_size=function() return W,H end,get_property_native=noop}
X={ui_ticks=0,resize_check=yes,full_app_presentation=noop,theme_background=noop,
    playback_header_height=function() return 0 end,playback_dock_height=function() return 0 end,
    motion_ms=function() return 140 end,blend_controls=yes,
    prime_motion=function(enable) if enable then prepares=prepares+1 end end,
    sync_icons=noop,sync_thumbs=noop,osd_draw=noop}
function clamp(v,a,b) return math.max(a,math.min(v,b)) end
function layout() X.osd_w,X.osd_h=W,H;return true end
function draw_home() layers[1]='tiles' end
idle=yes;rect=noop;C={};anim={};overlay={update=noop}
mode='home';prefs={motion_style='Fluid',menu_gpu='yes'}
opened=now;last_frame=now;dirty=true
dofile('kairo-modules/system/render/frame.lua')
render(now,W,H)
prepares=0
now=1.2;render(now,W,H)
assert(prepares==1,'missing settled frame')
now=1.3;render(now,W,H)
assert(prepares==1,'idle frame scheduled another capture')
W,H=1920,1080;layout();render(now,W,H)
assert(prepares==2,'maximize did not refresh snapshot')
X.resize_until=1.5;W=1900;render(now,W,H)
assert(prepares==2,'capture scheduled during drag')
now=1.6;render(now,W,H)
assert(prepares==3,'drag end did not refresh snapshot')
X.editing=true;W=1800;render(now,W,H)
assert(prepares==3,'capture scheduled in editor')
print('Motion snapshot scheduling passed')