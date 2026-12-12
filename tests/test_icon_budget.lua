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
do
    local saved_rgb=rgb
    rgb=function(c) return c=='EEC476' and '76C4EE' or c end
    C.jade='EEC476'
    prefs.color_theme='Midnight Gold'
    utils={file_info=function(path)
        local f=assert(io.open(path:sub(4),'rb'))
        local size=f:seek('end')
        f:close()
        return {size=size}
    end}
    for _,name in ipairs({'jams','play','music','trash','search','favorite-off'}) do
        X.icons={}
        draw(name)
        local icon=X.icons[1]
        assert((icon.file:find('gold%-v1')~=nil)==(name=='jams' or name=='play' or name=='music'),name)
        assert(icon.offset+icon.pixels^2*4<=utils.file_info(icon.file).size)
    end
    prefs.icon_color='Monochrome'
    X.icons={}
    draw('play')
    assert(not X.icons[1].file:find('gold%-v1'))
    prefs.icon_color=nil
    prefs.color_theme=nil
    C.jade='938ACA'
    rgb=saved_rgb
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
