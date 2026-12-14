-- Exercise the renderer with the same overlay budget used for album artwork.
X={}
W,H,shift=960,540,0
C={jade='938ACA',pearl='FFFFFF'}
prefs={icon_opacity=100}
function rgb(color) return color end
function clamp(x,lo,hi) return math.max(lo,math.min(x,hi)) end
function path(file) return file end
dofile('kairo-modules/system/themes/icons.lua')
dofile('kairo-modules/system/ui/components.lua')
for _,name in ipairs({'control-icons-v6','sharing-icons-v1','navigation-icons-v2'}) do
    X.icon_files['~~/kairo-modules/system/assets/'..name..'.bgra']=true
end
local function draw(name)
    assert(X.ui_icon(name,50,60,16,false,C.pearl),name)
end
-- Dusk and Midnight Gold used to round to the same 30-degree slot.
do
    local function tile(bgr,name,mono)
        C.jade=bgr
        prefs.icon_color=mono and 'Monochrome' or 'Original'
        X.icons={}
        draw(name)
        return X.icons[1].offset
    end
    for _,name in ipairs({'play','jams','drive','music','info','sub','filter'}) do
        assert(tile('98B3F3',name)~=tile('76C4EE',name),name)
        assert(tile('98B3F3',name,true)==tile('76C4EE',name,true),name)
        assert(tile('888888',name)==tile('76C4EE',name,true),name)
    end
    for _,name in ipairs({'trash','search','favorite-off','audio'}) do
        assert(tile('98B3F3',name)==tile('76C4EE',name,true),name)
    end
    -- Menu chapter is identical across hues. The following star must
    -- still use its own tinted slot after compressing the atlas.
    local function menu(color,name)
        C.jade=color;X.icons={};prefs.icon_color='Original'
        icon(50,60,name,C.pearl,nil,56)
        return X.icons[1].offset
    end
    assert(menu('98B3F3','chapter')==menu('76C4EE','chapter'))
    assert(menu('98B3F3','favorites')~=menu('76C4EE','favorites'))
    assert(menu('98B3F3','favorites')~=menu('98B3F3','chapter'))
    C.jade='938ACA'
    prefs.icon_color=nil
end
mode='music'
for _,guest in ipairs({true,false}) do
    X.icons={}
    draw('jams')
    draw('music')
    draw('search')
    local transport=guest and {'prev','play','next'}
        or {'prev','play','stop','next','repeat','shuffle','favorite-off'}
    local count=20-#X.icons-#transport
    assert(X.utility_icons_fit(count,#transport))
    assert(not X.utility_icons_fit(count+1,#transport))
    for i=1,count do draw('trash') end
    for _,name in ipairs(transport) do draw(name) end
    assert(#X.icons==20 and not X.ui_icon('info',50,60,16,false,C.pearl))
end

mode='online-media'
X.icons={}
for _,name in ipairs({'link','play','queue','trash'}) do draw(name) end
assert(X.utility_icons_fit(8) and not X.utility_icons_fit(10))
local vector,text=0,0
X.vector_glyph=function(name) assert(name=='trash');vector=vector+1 end
X.label=function(_,_,s) assert(s=='Remove');text=text+1 end
X.icon_button_label('trash',0,0,24,24,'',C.pearl,true,true)
X.icon_button_label('trash',0,0,78,24,'Remove',C.pearl,false,true)
assert(vector==1 and text==1 and #X.icons==4)
for i=1,4 do draw('queue');draw('trash') end
for _,name in ipairs({'server','watch-together','jams'}) do draw(name) end
assert(#X.icons==15)
print('Icon slots, queue fallback and feature shortcuts passed')
mode='file-browser'
X.icons={}
X.thumbs={}
for i=1,13 do draw('file') end
assert(X.utility_icons_fit(11,0))
for i=1,11 do draw('music') end
local removed={}
mp={commandv=function(cmd,id)
    if cmd=='overlay-remove' then removed[tonumber(id)]=true end
    return true
end}
W,H=960,540
X.sync_icons(false,W,H)
assert(X.icon_shown[23])
X.release_browser_icons()
assert(X.icon_shown[23])
X.thumbs={{}}
X.release_browser_icons()
assert(removed[21] and removed[23] and not removed[20])
assert(not X.icon_shown[21] and X.icon_shown[20])
