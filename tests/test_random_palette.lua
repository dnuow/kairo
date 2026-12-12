local previous
prefs={color_theme='Obsidian',palette_presets={},_builtin_palettes={},_builtin_theme_names={Obsidian=true,Random=true}}
theme_names={'Obsidian','Random'}
C={};for _,k in ipairs({'black','bg','deep','panel','line','edge','chrome','jade','pearl','mute','lcd','ink','amber'}) do C[k]='112233' end
X={clear_surface_cache=function() end,setting_record=function(rows) previous=rows[1].restore end}
mp={set_property=function() return true end,get_time=function() return 1 end}
function rgb(v) return v end
function save_prefs() return true end
dofile('kairo-modules/system/themes/palette.lua')
local function luminance(hex)
    local function channel(i)
        local a=tonumber(hex:sub(i,i+1),16)/255
        return a<=.04045 and a/12.92 or ((a+.055)/1.055)^2.4
    end
    return .2126*channel(1)+.7152*channel(3)+.0722*channel(5)
end
for hue=0,359 do
    local p=X.generate_palette(hue,37)
    for _,pair in ipairs({{'pearl','panel'},{'mute','panel'},{'jade','panel'},{'lcd','ink'}}) do
        assert((luminance(p[pair[1]])+.05)/(luminance(p[pair[2]])+.05)>4.5)
    end
end
assert(X.roll_palette() and prefs.color_theme=='Random')
local first=C.bg
assert(X.roll_palette() and C.bg~=first)
local second=C.bg
assert(previous(false) and C.bg==first)
assert(previous(true) and C.bg==second)
save_prefs=function() return false end
assert(not X.roll_palette() and C.bg==second and prefs.palette_presets.Random.bg==second)
save_prefs=function() return true end
assert(X.palette_create('Pinned') and C.bg==second)
assert(X.roll_palette() and prefs.palette_presets.Pinned.bg==second)
print('Random palette, 360 hues, contrast, undo, redo and failed save passed')
