-- Run from the repository root with lua tests/test_desktop_controls.lua.
local bindings,keys={},{}
local function noop() end
local function identity(s) return s end
X={wake=noop}
mode='text-entry'
mp={
    add_forced_key_binding=function(key,id,fn) bindings[key]=fn;keys[id]=key end,
    remove_key_binding=function(id) bindings[assert(keys[id])]=nil;keys[id]=nil end
}
dofile('kairo-modules/system/pages/settings.lua')
local paste
X.clipboard_read=function(done) paste=done end
local invite='KaIrO-xY_z-012'
for _,key in ipairs({'Ctrl+V','Ctrl+v'}) do
    X.inline_begin({ime=false},'old',noop,240)
    bindings[key]()
    paste(invite)
    assert(X.inline_setting.text==invite)
    bindings['Ctrl+A']()
    bindings[key]()
    X.settings_search_finish()
    assert(not next(keys))
    X.inline_begin({ime=false},'new',noop,240)
    paste('late')
    assert(X.inline_setting.text=='new')
    X.settings_search_finish()
end

local icons={}
dofile('kairo-modules/system/pages/library_cards.lua')
prefs,C,hits={},{},{}
rect,txt=noop,noop
function hit() hits[#hits+1]={} end
sel,offset,input_mode=1,0,'keyboard'
X.browser={focus='content'}
X.reload_marks,X.mark_count,X.playing={},0,'song'
X.key,X.ui_text,X.row_surface,X.label=identity,identity,noop,noop
X.text_width=function() return 8 end
X.action_glyph=function(name) table.insert(icons,name) end
X.row_glyph=function(id,name) table.insert(icons,name) end
mix=noop
X.draw_album_tracks({{path='song',title='Track 1'}},0,0,400,300,6)
assert(table.concat(icons,',')=='play,queue,dots')
print('Desktop paste and album actions OK')
