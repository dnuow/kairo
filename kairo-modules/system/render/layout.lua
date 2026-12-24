function X.resize_check(sw,sh,now)
    if not sw or not sh or sw<=0 or sh<=0 then
        if X.osd_w or X.osd_h then X.clear_images();X.cancel_drag();hits={};hover_id=nil end
        X.osd_w,X.osd_h=nil,nil
        X.resize_until=nil;X.resize_w=nil;X.resize_h=nil
        return false
    end
    if X.osd_w and (sw~=X.osd_w or sh~=X.osd_h) then
        if X.clear_blends then X.clear_blends();X.prime_motion(false) end
        -- Discrete maximize/fullscreen changes don't need drag debouncing.
        if now<(X.window_transition or 0) or math.abs(sw-X.osd_w)>X.osd_w*.15
            or math.abs(sh-X.osd_h)>X.osd_h*.15 then
            X.resize_until=nil;X.resize_w=nil;X.resize_h=nil
            X.cancel_drag();hits={};hover_id=nil;dirty=true
            return true
        end
        if sw~=X.resize_w or sh~=X.resize_h then
            if perf then perf.sizes=perf.sizes+1 end
            if not X.resize_w then
                X.clear_images();X.cancel_drag();hits={};hover_id=nil
            end
            X.resize_w,X.resize_h=sw,sh
            X.resize_until=now+.085
            X.active_until=math.max(X.active_until or 0,X.resize_until+.05)
        end
        dirty=true
    end
    return true
end
local last_layout_sw,last_layout_sh,last_layout_mode,last_layout_scale,last_layout_w,last_layout_h
function layout(sw,sh)
    if not sw then sw,sh=mp.get_osd_size() end
    if not sw or sw<=0 or not sh or sh<=0 then return false end
    local scale_pref=prefs.ui_scale
    if sw==last_layout_sw and sh==last_layout_sh and mode==last_layout_mode and scale_pref==last_layout_scale
        and W==last_layout_w and H==last_layout_h and X.osd_w==sw and X.osd_h==sh then
        X.apply_video_margins(mode);return true
    end
    X.osd_w=sw;X.osd_h=sh
    local a=sw/sh
    X.portrait_layout=a<1.30
    local scale=clamp(tonumber(scale_pref) or 100,80,120)/100
    local width=math.max(960,540*a)
    if X.portrait_layout and not (mode=='music' and a>=1.18 and sw>=760) then width=math.max(660,960*a/1.55) end
    -- Use native-sized controls in modest windows. The smallest canvas still
    -- fits track controls horizontally and a header, scrolled body and footer.
    local preferred=math.min(sw,width)/scale
    W=math.ceil(math.max(560,420*a,preferred))
    H=math.floor(W/a+.5)
    X.narrow_playback=mode=='panel' and (sw<600 or X.portrait_layout or W<800)
    last_layout_sw,last_layout_sh,last_layout_mode,last_layout_scale,last_layout_w,last_layout_h=sw,sh,mode,scale_pref,W,H
    X.apply_video_margins(mode);return true
end
function X.full_app_presentation()
    return prefs.matrix_presentation=='Full window' and mode~='clean' and mode~='panel' and mode~='music'
end

local L={}
X.layout=L

-- Shared KAIROLUA surface rules. Resolve the profile on demand so previews
-- and restored preferences work without rebuilding the layout.
local finishes={
    Metallic={key_depth=2,rim=1,edge=1,light=.08,header=.36,glint='DC',sheen=true},
    Matte={key_depth=1,rim=.32,edge=.22,light=0,header=.07,glint='FA',diffuse=.44},
    Glass={key_depth=2,rim=1.18,edge=1.12,light=.13,header=.46,glint='C8',reflection=true},
}
function L.finish()
    return finishes[prefs.material] or finishes.Metallic
end
local function brightness(c)
    return 3*tonumber(c:sub(1,2),16)+6*tonumber(c:sub(3,4),16)+tonumber(c:sub(5,6),16)
end
function L.surface(top,bottom)
    local f=L.finish()
    if f.diffuse then return mix(top,bottom,f.diffuse),mix(bottom,top,f.diffuse) end
    if f.reflection then
        -- Preserve the direction of recessed fields.
        local inset=brightness(top)<brightness(bottom)
        return mix(top,inset and C.jade or C.pearl,inset and .025 or .17),mix(bottom,C.jade,.10)
    end
    return top,bottom
end
function L.raised_light(top,strength)
    local light=L.finish().light
    if light==0 or strength<=0 then return top end
    return mix(top,C.pearl,clamp(strength*light,0,.30))
end
function L.surface_position(t,h)
    -- Concentrate reflected light at the top and return a little at the foot.
    if h>=12 and L.finish().reflection then return 1-(1-t)^3-.18*t^6 end
    return t
end

-- Dialogs stay inset in full-window mode. Pages may fill the window.
function L.dialog(width,height,portrait,margin)
    return math.min(width,W-24),math.min(X.portrait_layout and portrait or height,H-(margin or 24))
end
function L.center(width,height)
    return math.floor((W-width)/2+.5),math.floor((H-height)/2+.5)
end
function X.adaptive_height(normal,portrait)
    if X.portrait_layout then return math.min(portrait or normal,H-24) end
    -- Keep the 16:9 design margins as windows grow taller. Pages with a
    -- portrait size can use that extra height without scaling their contents.
    local extra=math.max(0,H-math.floor(W*9/16+.5))
    return math.min(normal+extra,portrait or normal,H-24)
end
function X.menu_size(max_width,normal,portrait)
    if X.full_app_presentation() then return W,H end
    return math.min(max_width,W-24),X.adaptive_height(normal,portrait)
end

-- Main browsing pages share a frame. Keep dialogs content-sized, and
-- limit the extra width on ultrawide monitors so list rows stay readable.
function X.page_size()
    local width=math.max(1060,math.min(1240,math.floor((W or 960)*.88)))
    return X.menu_size(width,508,1280)
end

-- Pure Lua. Fixed tracks use logical units. A zero track fills the remainder.
function L.split(dst,x,y,w,h,gap,...)
    local count=select('#',...)
    if count==0 then return end
    w=math.max(0,w)
    if count>1 then gap=math.min(gap,w/(count-1)) end
    local available=math.max(0,w-gap*(count-1))
    local free,flex=available,0
    for i=1,count do
        local n=select(i,...)
        if n==0 then flex=flex+1 else free=free-n end
    end
    -- Compress fixed columns proportionally when even the gaps barely fit.
    local scale=free<0 and available/(available-free) or 1
    free=math.max(0,free)
    for i=1,count do
        local n=select(i,...)
        if n==0 then n=free/flex else n=n*scale end
        local box=dst[i] or {}
        box.x,box.y,box.w,box.h=x,y,n,h
        dst[i]=box
        x=x+n+gap
    end
end

-- The host supplies logical units after DPI conversion. Insets are optional.
function L.viewport(w,h,insets,touch)
    local left,top,right,bottom=0,0,0,0
    if insets then
        left,top=insets.left or 0,insets.top or 0
        right,bottom=insets.right or 0,insets.bottom or 0
    end
    return left,top,math.max(0,w-left-right),math.max(0,h-top-bottom),touch and 44 or 0
end
function L.columns(width,minimum,limit)
    return math.max(1,math.min(limit,math.floor(width/minimum)))
end
function L.track(origin,pitch,gap,index)
    local start=math.floor(origin+index*pitch+.5)
    return start,math.floor(origin+(index+1)*pitch+.5)-gap-start
end
function L.span(length,count,gap)
    return (length-gap*(count-1))/count
end
function L.extent(size,count,gap)
    return size*count+gap*(count-1)
end
function L.position(x,y,index,cols,dx,dy)
    return x+index%cols*dx,y+math.floor(index/cols)*dy
end
function L.sidebar(width,side,gutter)
    return side,width-side-gutter
end
-- Round shared edges only at paint time to avoid accumulated pixel drift.
function L.cell(origin,length,count,gap,index)
    local left=math.floor(origin+index*(length+gap)/count+.5)
    return left,math.floor(origin+(index+1)*(length+gap)/count+.5)-gap-left
end
function L.anchor(x,y,w,h,above,left,top,right,bottom)
    local px=clamp(x,left,math.max(left,right-w))
    return px,clamp(y+h<=bottom and y or above-h,top,math.max(top,bottom-h))
end
-- Fixed-pitch grids share the same row offsets for drawing, pointer and keyboard.
function L.grid(total,cols,rows,base)
    base=base or 0
    local count=cols*rows
    local lines=math.ceil(total/cols)
    local function scroll_to(line)
        offset=clamp(line,0,math.max(0,lines-rows))*cols
        sel=clamp(sel,base+offset+1,math.max(base+offset+1,math.min(base+total,base+offset+count)))
    end
    if input_mode=='keyboard' then
        if base>0 then
            local idx=clamp(sel-base,1,math.max(1,total))
            if idx<=offset then offset=math.floor((idx-1)/cols)*cols end
            if idx>offset+count then offset=math.ceil((idx-count)/cols)*cols end
            offset=clamp(offset,0,math.max(0,math.ceil((total-count)/cols)*cols))
        else
            X.scroll_selection(total,count,cols)
        end
    end
    scroll_to(math.floor(offset/cols))
    return count,lines,scroll_to
end
-- Set the visible range before requesting any lazy rows.
function L.list(x,y,w,h,total,count,align)
    sel=clamp(sel,1,math.max(1,total))
    offset=clamp(offset,0,math.max(0,total-count))
    if align or input_mode=='keyboard' then X.scroll_selection(total,count) end
    X.list_geometry={mode=mode,x=x,y=y,w=w,h=h,count=count}
end
-- Auto-hide still needs a stable hit area while the thumb is invisible.
function L.scroll_gutter(total,visible,width)
    return total>visible and prefs.scrollbars~='Hidden' and width or 0
end

function L.capacity(height,pitch,minimum,maximum)
    local count=math.max(minimum or 1,math.floor(height/pitch))
    return maximum and math.min(count,maximum) or count
end

-- Latin text usually sits below the ASS line midpoint; CJK glyphs already fill it.
-- Only use this for a chevron next to a centered label, not a standalone icon.
function X.layout.chevron_label_y(y,label)
    return tostring(label or ''):find('[\227-\233][\128-\191][\128-\191]') and y or y+1
end
