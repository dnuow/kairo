-- Simulate the Windows composition and Google Japanese Input windows.
local focus,owner,field=10,72,true
local windows={[20]={215,136,233,156},[30]={208,156,306,244}}
local calls,run=0
local user={
    GetCurrentProcessId=function() return 72 end,
    GetWindowThreadProcessId=function(h,p) p[0]=h==20 and owner or 72;return 1 end,
    GetForegroundWindow=function() return focus end,
    FindWindowExW=function(_,prev,name)
        if prev then return end
        return name[0]==77 and 20 or 30
    end,
    IsWindowVisible=function()return 1 end,
    ClientToScreen=function(_,p)p.x,p.y=215,136;return 1 end,
    GetWindowRect=function(h,b)
        local r=windows[h];b.left,b.top,b.right,b.bottom=r[1],r[2],r[3],r[4];return 1
    end,
    SetWindowPos=function(h,_,x,y)
        local r=windows[h]
        windows[h]={x,y,x+r[3]-r[1],y+r[4]-r[2]}
        calls=calls+1
    end,
    SendMessageW=function() return 0 end,
}
local ffi={C=user,cdef=function() end,cast=function(_,v)return v end,
    load=function()return {ImmGetDefaultIMEWnd=function()return 11 end} end,
    new=function()return {pos={},area={}} end}
local X={osd_w=1500,osd_h=900,settings_search_edit=true,settings_search_session=1}
local env=setmetatable({package={config='\\'},require=function()return ffi end,X=X,W=1000,H=600,shift=0,
    mp={get_property_native=function()if field then return 10 end return nil,'unavailable' end,
        add_timeout=function()end,add_periodic_timer=function(_,fn)
            run=fn;return {kill=function()run=nil end}
        end}}, {__index=_G})
assert(loadfile('kairo-modules/system/system/window_icon.lua','t',env))()
field=false;X.position_ime(740,60,30);assert(not run)
field=true;X.position_ime(740,60,30)
focus=11;run();assert(calls==0)
focus=10;owner=73;run();assert(calls==0)
owner=72;run();assert(calls==2)
assert(windows[20][1]==1325 and windows[20][2]==235)
assert(windows[30][1]==1318 and windows[30][2]==255)
run();assert(calls==2)
windows[30]={450,600,540,700}
X.position_ime(755,60,30);run()
assert(calls==3 and windows[30][1]==450)
X.reset_ime_position();assert(not run)
