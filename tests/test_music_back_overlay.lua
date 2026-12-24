-- Window capture reads the player frame without the Windows menu surface.
local function noop() end
local function yes() return true end
local function zero() return 0 end
local root='kairo-modules/system/'
W,H=1052,598
mp={get_time=zero,get_osd_size=function() return W,H end}
X={resize_check=yes,full_app_presentation=noop,theme_background=noop,
    playback_header_height=zero,playback_dock_height=zero,motion_ms=zero,
    menu_gpu_stats=yes,sync_icons=noop,sync_thumbs=noop,osd_draw=noop,
    ui_stack={},audio_only=true,music_session=true,playing='song'}
prefs={menu_gpu='yes',music_mode='yes'}
anim,overlay,opened={},{update=noop},0
function idle() return false end
function layout() return true end
function clamp(v,a,b) return math.max(a,math.min(v,b)) end
function rect() layers[#layers+1]='background' end
function set_mode(target) mode=target;dirty=true end
dofile(root..'pages/home.lua')
dofile(root..'pages/music.lua')
dofile(root..'render/frame.lua')
function draw_home() layers[#layers+1]='tiles' end
function X.draw_music() layers[#layers+1]='controls' end

local function check_visible()
    set_mode('music')
    render(1,W,H)
    assert(X.player_overlay and not X.retain_controls and overlay.data=='controls')
    back()
    render(2,W,H)
    assert(mode=='home' and X.player_overlay and overlay.data=='background\ntiles')
    back()
    render(3,W,H)
    assert(mode=='music' and X.player_overlay and overlay.data=='controls')
    assert(prefs.menu_gpu=='yes')
end
X.visualizer_owned='active'
check_visible()
X.visualizer_owned=nil
X.media_server_active=function(uri) if uri=='song' then return {} end end
check_visible()
X.playing='local'
render(4,W,H)
assert(not X.player_overlay and X.retain_controls,'ordinary playback should retain acceleration')
X.audio_only=false
X.playing='song'
render(5,W,H)
assert(not X.player_overlay and X.retain_controls,'video should retain acceleration')
print('Music and Home share the player frame during server audio and visualization')
