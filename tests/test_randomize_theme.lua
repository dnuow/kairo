release_ui_defaults={}
X={font_roles={},profile_defs={},font_options=function() return {} end,invalidate=function()end,feature_changed=function(k) assert(k=='color_theme') end}
prefs={color_theme='A',palette_presets={}}
theme_names={'A','B','C','Custom','Saved'}
stored={}
mp={get_time=function() return 42 end}
local persist=true
function save_prefs() return persist end
function toast() end
dofile('kairo-modules/system/settings/schema.lua')
local roll
for _,cat in ipairs(cats) do
    if cat.e=='Appearance' then
        for i,row in ipairs(cat.rows) do
            if row.e=='Randomize theme' then
                assert(cat.rows[i-1].k=='color_theme')
                roll=row.action
            end
        end
    end
end
assert(roll)
local seen={A=true}
for i=1,3 do
    roll()
    assert(not seen[prefs.color_theme] and prefs.color_theme~='Custom')
    seen[prefs.color_theme]=true
end
assert(seen.Saved)
local last=prefs.color_theme
assert(X.setting_undo(false) and prefs.color_theme~=last)
assert(X.setting_undo(true) and prefs.color_theme==last)
persist=false
roll()
assert(prefs.color_theme==last and #X.setting_undo_stack==3)
persist=true
theme_names={'A','Custom'}
prefs.color_theme='A'
roll()
assert(prefs.color_theme=='A')
prefs.custom_palette={bg='012345'}
roll()
assert(prefs.color_theme=='Custom')
print('Randomize theme passed')
