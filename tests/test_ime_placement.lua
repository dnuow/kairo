-- Validate scaling and the lifetime of the Windows input target without
-- depending on a desktop session or the system keyboard language.
local field,calls,shutdown=10,{},nil
local lib={km_ime_field=function(hwnd,x,y,h,width,bg,fg)
    calls[#calls+1]={hwnd,x,y,h,width,bg,fg}
    return 1
end}
local ffi={cdef=function()end,cast=function(_,v)return v end,load=function()return lib end}
local X={osd_w=1500,osd_h=900}
local env=setmetatable({package={config=string.char(92)},require=function()return ffi end,
    X=X,C={deep='352418',pearl='FFFFFF'},rgb=function(s)return s end,W=1000,H=600,shift=0,path=function()return 'C:/app/kairo-menu.dll' end,
    mp={get_property_native=function()if field then return field end return nil,'unavailable' end,
        add_timeout=function()end,register_event=function(_,cb)shutdown=cb end}}, {__index=_G})
assert(loadfile('kairo-modules/system/system/window_icon.lua','t',env))()
field=nil;X.position_ime(740,60,30,120);assert(#calls==0)
field=10;X.position_ime(740,60,30,120)
assert(calls[1][1]==10 and calls[1][2]==1110 and calls[1][3]==98 and calls[1][4]==30)
assert(calls[1][5]==178 and calls[1][6]==0x352418 and calls[1][7]==0xffffff)
X.position_ime(740,60,30,120);assert(#calls==1)
X.position_ime(755,60,30,120);assert(calls[2][2]==1133)
X.osd_w=1000;env.shift=4
X.position_ime(755,60,30,120);assert(calls[3][2]==755 and calls[3][3]==104)
X.reset_ime_position();assert(#calls==4 and calls[4][1]==nil)
X.position_ime(755,60,30,120);assert(#calls==5)
shutdown();assert(#calls==6 and calls[6][1]==nil)
X.position_ime(755,60,30,120);assert(calls[7][5]==118)
X.position_ime(755,60,30,0);assert(calls[8][5]==1)
env.C.deep='111122';X.position_ime(755,60,30,0);assert(calls[9][6]==0x111122)
X.reset_ime_position()

-- Check both original mpv IME states when switching between unrelated fields.
local enabled
env.mode='settings'
X.wake=function() end
env.mp.add_forced_key_binding=function() end
env.mp.remove_key_binding=function() end
env.mp.get_property_native=function(k) if k=='input-ime' then return enabled end return field end
env.mp.set_property_native=function(k,v) assert(k=='input-ime');enabled=v;return true end
assert(loadfile('kairo-modules/system/pages/settings.lua','t',env))()
for _,initial in ipairs({false,true}) do
    enabled=initial
    local function check(entry,expected)
        X.settings_search_focus(entry)
        assert(enabled==expected and X.text_ime_active==expected)
        X.settings_search_finish()
        assert(enabled==initial and not X.text_ime_active)
    end
    check(nil,true)
    check({row={},secure=true},false)
    check({row={step=1}},false)
    check({row={keybind='play'}},false)
    check({row={ime=false}},false)
    check({row={}},true)
end
X.position_ime(755,60,60,120)
local modal=calls[#calls]
assert(modal[3]==126 and modal[4]==30)
X.reset_ime_position()
