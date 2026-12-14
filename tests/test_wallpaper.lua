local key='Sync to wallpaper'
local root='kairo-modules/system/themes/'
local file={size=400,mtime=1}
local timer,pending,reads,aborts,warnings=nil,nil,0,0,0
X={clear_surface_cache=function() end,ui_text=function(v) return v end}
prefs={color_theme='Obsidian',palette_presets={},_builtin_palettes={Obsidian={bg='121212'}},
    _builtin_theme_names={[key]=true,Obsidian=true}}
theme_names={key,'Obsidian'}
C={bg='000000',jade='000000',panel='000000',pearl='000000'}
function rgb(v) return v end
local cache,writes=nil,0
function read(p) return p=='~~/kairo-wallpaper.json' and cache or {} end
function write(p,data)
    assert(p=='~~/kairo-wallpaper.json')
    cache=data;writes=writes+1
end
function path(v) return v end
function toast() warnings=warnings+1 end
function save_prefs() return true end
utils={join_path=function(_,v) return v end,file_info=function() return file end}
mp={set_property=function() return true end,
    add_periodic_timer=function(interval,fn)
        assert(interval==.25)
        timer={check=fn,kill=function(self) self.dead=true end}
        return timer
    end,
    command_native_async=function(spec,fn)
        reads=reads+1;pending=fn
        assert(spec.playback_only==false and spec.capture_size<=8192)
        return reads
    end,
    abort_async_command=function() aborts=aborts+1 end}
dofile(root..'wallpaper.lua')
dofile(root..'palette.lua')
assert(not timer and reads==0)
local function pixels(r,g,b) return string.char(r,g,b):rep(576) end
local gray=X.wallpaper_palette(pixels(32,32,32))
assert(gray.bg~=X.wallpaper_palette(pixels(245,245,245)).bg)
assert(gray.jade:sub(1,2)==gray.jade:sub(5))
local blue=string.char(34,60,143)
local sky=X.wallpaper_palette(blue:rep(576))
assert(sky.jade:sub(5)>sky.jade:sub(1,2),'Blue alone must never produce gold')
local dusk=X.wallpaper_palette(blue:rep(360)..string.char(241,203,249):rep(216))
assert(dusk.jade:sub(1,2)>dusk.jade:sub(3,4) and dusk.jade:sub(5)>dusk.jade:sub(3,4),
    'Nearby lilac highlights should be retained on blue wallpapers')
local blossom=X.wallpaper_palette(string.char(226,219,222):rep(400)
    ..string.char(27,86,80):rep(56)..string.char(20,19,21):rep(120))
assert(blossom.jade:sub(1,2)>blossom.jade:sub(3,4) and blossom.chrome:sub(1,2)<blossom.chrome:sub(3,4),
    'Keep pale pink blossoms in the highlights and teal in the trim')
assert(not X.wallpaper_palette('bad'))
local function luminance(hex)
    local function channel(i)
        local v=tonumber(hex:sub(i,i+1),16)/255
        return v<=.04045 and v/12.92 or ((v+.055)/1.055)^2.4
    end
    return .2126*channel(1)+.7152*channel(3)+.0722*channel(5)
end
for _,rgb in ipairs({{0,0,0},{255,255,255},{255,0,0},{0,255,0},{0,0,255},
    {255,255,0},{0,255,255},{255,0,255},{112,108,104},{10,20,36}}) do
    local p=X.wallpaper_palette(pixels(rgb[1],rgb[2],rgb[3]))
    for _,pair in ipairs({{'jade','panel'},{'pearl','chrome'},{'mute','panel'},{'lcd','ink'}}) do
        assert((luminance(p[pair[1]])+.05)/(luminance(p[pair[2]])+.05)>4.5)
    end
end
local mixed=X.wallpaper_palette(string.char(0,0,255):rep(400)..string.char(255,0,0):rep(176))
assert(mixed.bg:sub(5)>mixed.bg:sub(1,2) and mixed.jade:sub(1,2)>mixed.jade:sub(5))
prefs.color_theme=key;X.palette_apply()
assert(reads==1 and C.bg=='121212')
timer.check();assert(reads==1)
pending(true,{status=0,stdout=pixels(20,100,230)})
local initial=C.bg
timer.check();assert(reads==1 and initial~='121212')
file.mtime=2;timer.check()
assert(reads==2)
file.size=500
pending(true,{status=0,stdout=pixels(100,255,0)})
assert(C.bg==initial and reads==3,'Skip stale result and immediately sample the newest wallpaper')
pending(true,{status=0,stdout=pixels(255,10,20)})
assert(C.bg~=initial)
local second=C.bg
file.mtime=3;timer.check()
local late=pending
assert(X.palette_create('Frozen') and prefs.palette_presets.Frozen.bg==second)
assert(timer.dead and aborts==1)
late(true,{status=0,stdout=pixels(70,210,50)})
assert(C.bg==second and prefs.color_theme=='Frozen')
file=nil;prefs.color_theme=key;X.palette_apply()
assert(warnings==0)
timer.check();assert(C.bg==second and warnings==1)
print('Wallpaper colors, neutral contrast, refresh, snapshot and cancellation passed')
local function restart()
    X.wallpaper_watch(false)
    X.wallpaper_colors=nil
    dofile(root..'wallpaper.lua')
    X.palette_apply()
end
file={size=500,mtime=2}
restart()
assert(C.bg==second and reads==4 and writes==2,'Warm launch skips decoding')
file.mtime=4
restart()
assert(C.bg==second and reads==5,'Keep the old palette until the new one is ready')
pending(true,{status=0,stdout=pixels(20,100,230)})
assert(C.bg==initial and writes==3)
file.mtime=5
restart()
pending(false,{status=1})
assert(C.bg==initial and writes==3,'Failed refresh preserves the last good palette')
cache.colors.bg='oops'
restart()
assert(C.bg=='121212' and reads==7,'Reject malformed palettes and resample')
