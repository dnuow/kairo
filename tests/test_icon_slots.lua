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
