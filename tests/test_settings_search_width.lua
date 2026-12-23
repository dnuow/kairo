-- Search results must reflow with the actual content width, including on resize.
function clamp(v,lo,hi) return math.max(lo,math.min(v,hi)) end
X={apply_video_margins=function() end}
mode='setting-search'
cats={{e='Integrations',rows={}}}
prefs={language='English only',text_scale=100,density='Comfortable'}
function X.text_width(text,size) return #text*size*.52*prefs.text_scale/100 end
function names(j,e) return e,nil,'test' end
function X.ui_text(s) return s end
dofile('kairo-modules/system/render/layout.lua')
dofile('kairo-modules/system/pages/settings.lua')
dofile('kairo-modules/system/input/scroll.lua')

local function search(width,height)
    assert(layout(width,height))
    local w,h=X.page_size()
    local g=X.settings_layout(w,h,false,X.base_settings_capacity())
    assert(g.count==X.settings_capacity(),'input and drawing must agree on visible results')
    return g
end
local wide=search(1278,1011)
assert(not wide.stacked and wide.count==9 and wide.control>=190)
for _,density in ipairs({'Compact','Comfortable'}) do
    prefs.density=density
    for _,lang in ipairs({'English only','Português','EN / JP'}) do
        prefs.language=lang
        for _,scale in ipairs({80,100,120}) do
            prefs.text_scale=scale
            for _,width in ipairs({480,560,720,960,1100,1278,1314,1315,1600,1920,480}) do
                local g=search(width,1011)
                if g.rows.w>=446 then assert(not g.stacked) end
                if g.stacked then
                    assert(g.control==g.rows.w-36,'use the available width up to the help column')
                    assert(g.pitch>=36+32*scale/100,'reserve space above the control')
                end
            end
        end
    end
end
prefs.text_scale=100
assert(search(480,1011).stacked)
assert(not search(1278,1011).stacked)
