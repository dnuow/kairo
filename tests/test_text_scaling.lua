-- Exercise the renderer and shared controls with deterministic font metrics.
X={apply_video_margins=function() end}
prefs={}
anim={}
W,H,shift,EN,JP,THIN=960,540,0,'English','Japanese','Thin'
C={black='000000'}
function clamp(v,a,b) return math.max(a,math.min(v,b)) end
function rgb(c) return c end
function X.font_face(face,bold) return face,bold end
function X.canvas_width(text,size) return #text*size*.5 end
function X.ui_text(s) return (s:gsub('^\1','')) end
function X.pt_text(s) return 'Remover' end
function X.press_feedback() return 0 end
function focused() return false end
function tween() return 0 end
function hit() end
local root='kairo-modules/system/'
dofile(root..'render/layout.lua')
dofile(root..'render/ass_surfaces.lua')
dofile(root..'ui/components.lua')
surface_cache=nil
function X.key_face() return 'FFFFFF','FFFFFF' end
local function bounds(layer)
    local y=tonumber(layer:match('\\pos%(%d+,(%d+)%)'))
    local h=tonumber(layer:match('\\fs(%d+)'))
    local align=tonumber(layer:match('\\an(%d)'))
    local top=y-(2-math.floor((align-1)/3))*h/2
    return top,top+h
end
local function check(h)
    local prev=0
    for _,layer in ipairs(layers) do
        local top,bottom=bounds(layer)
        assert(top>=prev-1 and bottom<=h+1,table.concat(layers,'\n'))
        prev=bottom
    end
end
local cases=0
for _,window in ipairs({{480,320},{560,960},{720,1280},{958,493},{1024,768},
                         {1280,720},{1440,900},{1920,1080},{3440,1440},{3840,2160}}) do
    for _,ui in ipairs({80,100,120}) do
        prefs.ui_scale=ui
        layout(window[1],window[2])
        for _,scale in ipairs({80,100,120}) do
            prefs.text_scale=scale
            for _,lang in ipairs({'English only','Japanese only','EN / JP','JP / EN','Português'}) do
                prefs.language=lang
                for _,h in ipairs({19,22,28,36,44,64}) do
                    layers={}
                    button('test',0,0,90,h,'削除','Remove')
                    assert(#layers>=1)
                    check(h)
                    cases=cases+1
                end
                for _,h in ipairs({36,44,64}) do
                    layers={}
                    X.row_text(0,0,{title='Remove',j='削除',sub='Details'},'FFFFFF','CCCCCC',160,h)
                    assert(#layers==((lang=='EN / JP' or lang=='JP / EN') and 3 or 2))
                    check(h)
                    cases=cases+1
                end
            end
            for size=8,24 do
                layers={}
                X.label(0,9,'aa',size,'FFFFFF',4,EN,{0,0,100,18},false,true)
                check(18)
                assert(X.text_width('aa',size,EN)==X.text_height(size,EN))
                assert(X.text_width('\1aa',size,EN)==X.text_height(size,EN))
            end
        end
    end
end
print(cases,'shared control layouts')
