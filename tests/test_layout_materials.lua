X={}
prefs={}
C={pearl='FFFFFF',jade='90BBE0'}
function clamp(v,lo,hi) return math.max(lo,math.min(v,hi)) end
dofile('kairo-modules/system/themes/colors.lua')
dofile('kairo-modules/system/render/layout.lua')
local L=X.layout
local default=L.finish()
for _,name in ipairs({'Matte','Glass','Metallic','unknown'}) do
    prefs.material=name
    local top,base=L.surface('808080','202020')
    local inset,foot=L.surface('202020','404040')
    assert(inset<foot)
    assert(L.surface_position(.5,5)==.5)
    if name=='Matte' then
        assert(top<'808080' and base>'202020' and top>base)
        assert(L.raised_light(top,1.5)==top)
    elseif name=='Glass' then
        assert(top>'808080' and L.surface_position(.5,40)>.7)
        assert(L.surface_position(1,40)<L.surface_position(.8,40))
    else
        assert(L.finish()==default and top=='808080' and base=='202020')
        assert(L.surface_position(.5,40)==.5)
    end
end
print('Material changes, recessed fields, small meters and fallback passed')
