-- Draw the real card panels and fades, leaving out captions and media I/O.
local root='kairo-modules/system/'
local function noop() end
X={thumbs={},legible=function() return 'FFFFFF' end,library_offline=noop}
prefs={color_theme='Obsidian',material='Metallic',gradient_quality='Smooth',thumbnails='no'}
C={black='000000',deep='12131B',panel='202130',line='292A36',edge='434553',
   chrome='50536A',pearl='EEECFF',jade='56DEAA'}
function clamp(n,lo,hi) return math.max(lo,math.min(n,hi)) end
function tween() return 0 end
function hit(id,x,y,w,h) hits[#hits+1]={id=id,x=x,y=y,w=w,h=h} end
offset,sel,input_mode=0,1,'mouse'
for _,file in ipairs({'themes/colors','render/layout','render/ass_surfaces','render/bevel','pages/library_cards'}) do
    dofile(root..file..'.lua')
end
X.label,X.card_image,X.mark_badge=noop,noop,noop
local data={}
for i=1,8 do data[i]={title='Album '..i,card_icon='music'} end
function X.library_grid() return 4,2 end

local function draw(layout,left,top,width,height,dy)
    X.library_layout=function() return layout end
    layers,hits,shift={},{},dy
    local options=layout=='server' and {columns=4,rows=2,height=height} or nil
    X.draw_cards(data,left,top,width,height+75,top,options)
    local payload=table.concat(layers,'\n')
    local positions={}
    for x,y in payload:gmatch('\\pos%((%-?%d+),(%-?%d+)%)') do
        assert(tonumber(x)>=left-1 and tonumber(y)>=top+dy-1,
            layout..' card layer escaped to '..x..','..y)
        positions[x..','..y]=true
    end
    assert(#hits==8)
    for _,box in ipairs(hits) do
        local x,y=box.x,box.y+dy
        if layout=='server' or layout=='Gallery' then
            assert(positions[(x-1)..','..(y-1)],'missing outer border')
            assert(positions[(x+1)..','..(y+box.h)],'missing shadow')
        end
        local footer=layout=='Gallery' and 29 or layout=='Cards' and 48 or 43
        for line=1,24 do
            assert(positions[(x+2)..','..(y+box.h-footer-line)],'misplaced fade line')
        end
    end
    return payload
end
for _,layout in ipairs({'server','Gallery','Cards'}) do
    X.clear_surface_cache()
    local first=draw(layout,25,183,894,292,0)
    assert(first==draw(layout,25,183,894,292,0))
    draw(layout,80,200,894,292,-5)
    draw(layout,18,155,671,333,3)
end
print('Server and Library card layers follow their cells across redraws and resizes')
