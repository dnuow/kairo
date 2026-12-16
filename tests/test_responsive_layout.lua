function clamp(v,lo,hi) return math.max(lo,math.min(v,hi)) end
X={}
prefs={font_ui='Test',font_weight='Original',appearance_preview='yes'}
function X.text_width(text,size) return #text*size*.52*prefs.text_scale/100 end
function names(j,e) return e,nil,'test' end
function X.ui_text(s) return s end
cats={}
for i=1,16 do cats[i]={e='Tab '..i,rows={{e='Simple'}}} end
cats[1].e='Appearance'
cats[2].e='Typography'
cats[3].rows[1].e=string.rep('complex ',7)
dofile('kairo-modules/system/render/layout.lua')
dofile('kairo-modules/system/pages/settings.lua')
local n,stacked,inline=0,0,0
for _,w in ipairs({560,640,696,810,849,850,912,1280}) do
 for _,h in ipairs({400,488,796,850}) do
  for _,lang in ipairs({'English only','Japanese only','Português','EN / JP','JP / EN'}) do
   for _,scale in ipairs({80,100,120}) do
    for _,d in ipairs({'Compact','Comfortable'}) do
     for _,cat in ipairs({cats[1],cats[2],cats[3],false}) do
      X.portrait_layout=w/h<1.3
      prefs.language,prefs.text_scale,prefs.density=lang,scale,d
      local pitch=math.max((d=='Compact' and 35 or 46)*math.max(1,scale/100),X.portrait_layout and 66*scale/100 or 0)
      local cap=math.max(3,math.floor((h-150)/pitch))
      local g=X.settings_layout(w,h,cat,cap)
      local pane=g.rows
      assert(X.settings_layout(w,h,cat,cap).rows==pane)
      assert(g.sidebar.x+g.sidebar.w+14==g.rows.x)
      assert(g.rows.w>=g.control+12 and g.count>0 and g.nav>0)
      assert(g.rows.x+g.rows.w<=w-20 and math.abs(g.pitch*g.count-(h-150))<.01)
      if g.preview then assert(g.preview.x==g.rows.x+g.rows.w+14 and g.preview.x+g.preview.w==w-20) end
      if not X.portrait_layout and w>=850 then
       local dual=lang=='EN / JP' or lang=='JP / EN'
       local expected=dual and cap or math.max(cap,math.min(#cats,math.floor((h-150)/(27*math.max(1,scale/100)))))
       assert(g.nav==expected and math.abs(g.nav_pitch*g.nav-(h-150))<.01)
       assert(g.count==cap and g.sidebar.w==184 and g.rows.x==210)
      elseif X.portrait_layout then
       if g.stacked then stacked=stacked+1 else inline=inline+1 end
      end
      n=n+1
     end
    end
   end
  end
 end
end
assert(stacked>0 and inline>0)
print(n,'cases',stacked,'stacked',inline,'inline')

for count=1,12 do
    local right=6
    for i=0,count-1 do
        local x,w=X.layout.cell(12,737,count,6,i)
        assert(x==right+6 and w>0)
        right=x+w
    end
    assert(right==749)
end
local x,y=X.layout.anchor(600,410,240,150,385,8,48,632,432)
assert(x==392 and y==235)

local l,t,w,h,min=X.layout.viewport(844,390,{left=47,right=47,bottom=21},true)
assert(l==47 and t==0 and w==750 and h==369 and min==44)
assert(X.layout.columns(w,285,3)==2 and X.layout.columns(320,285,3)==1)
offset,sel,input_mode=0,1,'mouse'
local count,lines,scroll=X.layout.grid(27,2,5)
assert(count==10 and lines==14)
scroll(99)
assert(offset==18 and sel==19)
scroll(-2)
assert(offset==0 and sel==10)

for _,size in ipairs({{560,420},{660,752},{960,540},{1440,600}}) do
    W,H=size[1],size[2]
    X.portrait_layout=W/H<1.3
    local dw,dh=X.layout.dialog(890,510,670)
    assert(dw==math.min(890,W-24) and dh==math.min(X.portrait_layout and 670 or 510,H-24))
    local x,y=X.layout.center(dw,dh)
    assert(x>=12 and y>=12 and x+dw<=W-12 and y+dh<=H-12)
    for cols=1,12 do
        local unit=X.layout.span(dw,cols,7)
        assert(math.abs(X.layout.extent(unit,cols,7)-dw)<.001)
        for index=0,cols-1 do
            local a,b=X.layout.track(x,unit+7,7,index)
            local c,d=X.layout.cell(x,dw,cols,7,index)
            assert(a==c and b==d and b>0)
            local px,py=X.layout.position(x,y,index+cols,cols,unit+7,35)
            assert(math.floor(px+.5)==a and py==y+35)
        end
    end
end
mode='file-browser'
dofile('kairo-modules/system/input/scroll.lua')
input_mode,sel,offset='keyboard',30,0
X.layout.list(0,10,400,250,30,7)
assert(offset==23 and sel==30 and X.list_geometry.count==7)
X.layout.list(0,10,400,250,0,7)
assert(offset==0 and sel==1)

-- In full-window mode the EQ spans the whole panel, beyond the 900-unit dialog.
list_names={}
mode,W,H='equalizer',1440,810
local mouse={x=0,y=410}
mp={get_osd_size=function() return W*2,H*2 end,get_time=function() return 1 end,
    get_property_native=function() return mouse end}
X.eq_geometry={x=25,w=W-50,y=82,h=H-186}
local adjusted
X.eq_adjust=function(i,step) adjusted=i;assert(step==-1) end
for i=1,10 do
    mouse.x=2*(25+(i-.5)*(W-50)/10)
    X.wheel(1)
    assert(adjusted==i)
end

local boxes={}
X.layout.split(boxes,0,0,30,20,5,40,0,60)
assert(boxes[1].w==8 and boxes[2].w==0 and boxes[3].x+boxes[3].w==30)
X.layout.split(boxes,0,0,4,20,8,10,0,10)
assert(boxes[3].x==4 and boxes[3].w==0)
X.layout.split(boxes,0,0,80,20,4,20,30)
assert(boxes[1].w==20 and boxes[2].w==30)

-- The hanging menu keeps its margins on taller landscape windows.
function X.apply_video_margins() end
mode='home'
prefs.ui_scale=100
for _,case in ipairs({{1024,576,478},{1024,714,607},{1024,775,665},{1920,1080,478}}) do
    assert(layout(case[1],case[2]))
    local w,h=X.menu_size(896,478,850)
    assert(w==896 and h==case[3],h)
    assert(select(2,X.layout.dialog(590,235,270))==235)
    assert(select(2,X.menu_size(900,472))==472)
end
layout(1024,768)
prefs.matrix_presentation='Full window'
local fw,fh=X.menu_size(896,478,850)
assert(fw==W and fh==H)
prefs.matrix_presentation='Hanging panel'
layout(720,1280)
assert(select(2,X.menu_size(896,478,850))==math.min(850,H-24))

-- Stacked portrait menu caps tile height so extra height grows Recent Media.
for _,case in ipairs({{885,1017,90,2},{720,1280,90,4}}) do
    assert(layout(case[1],case[2]))
    assert(X.portrait_layout and H>=574)
    local _,h=X.menu_size(896,478,850)
    local tile_h=math.max(70,math.min(90,(h-344)/3))
    assert(tile_h==case[3],tile_h)
    local tile_bottom=math.floor(56+3*(tile_h+8)-8+.5)
    local rh=(h-82)-(tile_bottom+12)
    local avail=rh-44-70
    local cards=math.floor((avail+6)/66)
    assert(cards>=case[4],cards)
end

-- Palette gallery and saved playlists expand on taller landscape windows,
-- and list capacities scale with height instead of staying artificially capped.
assert(layout(1024,775))
assert(select(2,X.menu_size(780,458,680))>458)
assert(select(2,X.menu_size(900,486,680))>486)
assert(X.layout.capacity(680-68-119,58,1)==8)
assert(X.layout.capacity(680-64-88,58,1)==9)
assert(X.layout.capacity(680-66-90,52,1)==10)
