local calls={}
local env=setmetatable({X={},W=1920,H=1080,mp={
    get_osd_size=function() return 1920,1080 end,
    commandv=function(...) calls[#calls+1]={...};return true end
}},{__index=_G})
local file='kairo-modules/system/themes/icons.lua'
if setfenv then local chunk=assert(loadfile(file));setfenv(chunk,env);chunk()
else assert(loadfile(file,'t',env))() end
local X=env.X
local function icon(name,x,y) return {file=name,x=x,y=y,size=32} end
local search,filter,reload=icon('search',1450,150),icon('filter',970,980),icon('reload',1670,980)
X.icons={search,filter,reload};X.sync_icons(false)
assert(#calls==3)
for i=1,100 do
    X.icons={search,icon('dots',400+i,650),filter,reload};X.sync_icons(false)
    assert(#calls==3+2*i-1 and calls[#calls][5]=='dots')
    X.icons={search,filter,reload};X.sync_icons(false)
    assert(#calls==3+2*i and calls[#calls][1]=='overlay-remove' and calls[#calls][2]=='3')
end
X.sync_icons(true)
assert(not next(X.icon_shown))
env.prefs={menu_gpu='yes'}
env.mode='home'
local gpu_calls=0
X.menu_gpu_icons=function(list,w,h)
    gpu_calls=gpu_calls+1
    assert(#list==3 and w==1920 and h==1080)
    return gpu_calls==2
end
X.sync_icons(false)
assert(X.icon_shown[0],'Device failure should still display the built-in icons')
X.sync_icons(false)
assert(not next(X.icon_shown),'GPU icons must replace the previous overlays')
env.prefs.menu_gpu='no'
X.sync_icons(false)
assert(X.icon_shown[0] and gpu_calls==2,'Disabling acceleration restores overlays')
print('Album hover keeps toolbar and footer overlays stable')

-- A menu touching a corner leaves two pieces. Retain both the original
-- row pitch and the selected sprite's offset, even with a scaled atlas.
X.sync_icons(true)
calls={}
X.icons={{file='atlas',offset=4096,pixels=64,x=100,y=100,size=32}}
X.popup_image_bounds={116,90,160,108}
X.sync_icons(false)
assert(#calls==2)
assert(calls[1][3]=='100' and calls[1][4]=='108' and calls[1][6]=='8192')
assert(calls[1][8]=='64' and calls[1][9]=='48' and calls[1][10]=='256')
assert(calls[2][8]=='32' and calls[2][9]=='16' and calls[2][10]=='256')
X.sync_icons(false)
assert(#calls==2,'stationary popups must reuse the clipped overlays')
X.popup_image_bounds=nil
X.sync_icons(false)
assert(#calls==4 and calls[3][6]=='4096' and calls[4][1]=='overlay-remove')
X.popup_image_bounds={0,0,100,100}
assert(not X.visible_bitmap(100,100,32,32,64,64,0,nil,1920,1080))
X.popup_image_bounds={100,100,132,132}
assert(#X.visible_bitmap(100,100,32,32,64,64,0,nil,1920,1080)==0)
X.popup_image_bounds={153.2,153.2,174.4,174.4}
X.osd_image_bounds={165,150,186,165,icons=1}
local pixels={}
for _,v in ipairs(X.visible_bitmap(100,100,32,32,64,64,512,288,1280,720,1)) do
    assert(v.offset==512+(v.y-100)*576+(v.x-100)*8 and v.stride==288)
    for y=v.y,v.y+v.h-1 do for x=v.x,v.x+v.w-1 do
        local k=x+1000*y;assert(not pixels[k]);pixels[k]=true
    end end
end
for y=100,131 do for x=100,131 do
    local hidden=x>=102 and x<117 and y>=102 and y<117 or x>=110 and x<124 and y<110
    assert((not pixels[x+y*1000])==hidden,'unexpected pixel at '..x..','..y)
end end
X.popup_image_bounds=nil
assert(not X.visible_bitmap(100,100,32,32,64,64,0,nil,1280,720,2),'OSD must retain its own icon')
-- A notice and loader can coexist. The later panel may cover the OSD's
-- own icon, but the first panel must never clip that icon.
X.osd_image_bounds=nil
X.icons={icon('jams',100,100)}
X.mask_osd_images(100,100,16,32)
X.icons[2]=icon('volume',100,100)
X.mask_osd_images(116,100,16,32)
local function clipped(index)
    return X.visible_bitmap(100,100,32,32,64,64,0,nil,1920,1080,index)
end
assert(#clipped(1)==0 and #clipped(nil)==0)
assert(#clipped(2)==1 and clipped(2)[1].w==16 and clipped(2)[1].x==100)
assert(not clipped(3))
X.osd_image_bounds=nil
assert(not clipped(1))
print('Popup, OSD, atlas, slot reuse and fractional scaling checks passed')
