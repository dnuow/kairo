local function lrect(x,y,w,h,c,a)
    if w<=0 or h<=0 then return end
    local x1,y1=math.floor(x+.5),math.floor(y+.5)
    local x2,y2=math.floor(x+w+.5),math.floor(y+h+.5)
    if x2<=x1 or y2<=y1 then return end
    add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H%s&\\p1}m %d %d l %d %d %d %d %d %d{\\p0}',rgb(c),a or '00',x1,y1,x2,y1,x2,y2,x1,y2))
end

function X.bevel_shadow_strength()
    return math.min(1.25,clamp(tonumber(prefs.bevel_strength) or 50,0,100)*.0144)
end

local function bevel_render_local(w,h,top,bottom,depth)
    if w<=2 or h<=2 then lrect(0,0,w,h,top); return end
    local strength=clamp(tonumber(prefs.bevel_strength) or 50,0,100)/50
    if depth and depth>=1 and w>=10 and h>=14 then
        local oc=mix(C.black,C.deep,.28)
        lrect(-1,-1,w+2,1,oc,'48');lrect(-1,h,w+2,1,oc,'48');lrect(-1,0,1,h,oc,'48');lrect(w,0,1,h,oc,'48')
        local s=X.bevel_shadow_strength()
        if s>0 then
            lrect(1,h,w-2,1,C.black,string.format('%02X',math.floor(clamp(255-96*s,0,255)+.5)))
            if h>=18 then lrect(2,h+1,w-4,1,C.black,string.format('%02X',math.floor(clamp(255-44*s,0,255)+.5))) end
        end
    end
    local gtop=top
    if depth and depth>=1 and strength>0 and prefs.material~='Matte' then
        gtop=mix(top,C.pearl,clamp(strength*(prefs.material=='Glass' and .16 or .08),0,.30))
    end
    local saved_shift=shift;shift=0
    grad(0,0,w,h,gtop,bottom)
    shift=saved_shift
    if strength==0 then return end

    local function rim(inset,hi_strength,lo_strength,segs)
        local bx,by,bw,bh=inset,inset,w-2*inset,h-2*inset
        if bw<=2 or bh<=2 then return end
        local hi=mix(top,C.pearl,clamp(hi_strength*strength,0,.78))
        local lo=mix(bottom,C.black,clamp(lo_strength*strength,0,.85))
        local n=math.min(segs,math.max(2,math.floor(bh)))
        for i=0,n-1 do
            local y1=math.floor(by+bh*i/n+.5)
            local y2=math.min(by+bh,math.floor(by+bh*(i+1)/n+.5)+(i<n-1 and 1 or 0))
            local c=mix(hi,lo,i/(n-1))
            if y2>y1 then
                -- The two sides share one shade. One drawing is enough.
                add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H00&\\p1}m %d %d l %d %d %d %d %d %d m %d %d l %d %d %d %d %d %d{\\p0}',
                    rgb(c),bx,y1,bx+1,y1,bx+1,y2,bx,y2,bx+bw-1,y1,bx+bw,y1,bx+bw,y2,bx+bw-1,y2))
            end
        end
        lrect(bx,by,bw,1,hi)
        if inset==0 and bh>=18 then lrect(bx+2,by+1,bw-4,1,C.pearl,'DC') end
        lrect(bx,by+bh-1,bw,1,lo)
        if inset==0 and bh>=18 then lrect(bx+2,by+bh-2,bw-4,1,mix(bottom,C.chrome,.28),'BA') end
    end
    if depth==2 then rim(0,.14,.22,16);rim(1,.24,.28,16)
    else rim(0,.22,.28,16) end
end

function bevel(x,y,w,h,top,bottom,depth,opacity)
    local px,py=math.floor(x+.5),math.floor(y+shift+.5)
    local iw,ih=math.floor(x+w+.5)-px,math.floor(y+shift+h+.5)-py
    if iw<=0 or ih<=0 then return end
    top,bottom=X.material(top,bottom)
    if opacity and opacity<100 then
        grad(x,y,iw,ih,top,bottom,14,opacity)
        local strength=clamp(tonumber(prefs.bevel_strength) or 50,0,100)/100
        if strength>0 then
            rect(x,y,iw,1,mix(top,C.pearl,.34*strength),X.alpha(opacity));rect(x,y+ih-1,iw,1,mix(bottom,C.black,.45*strength),X.alpha(opacity))
        end
        return
    end
    local key='b5:'..iw..':'..ih..':'..top..':'..bottom..':'..tostring(depth)..':'..tostring(prefs.bevel_strength)..':'..prefs.gradient_quality..':'..prefs.material..':'..prefs.color_theme
    local template=surface_cache[key]
    if template~=nil then X.surface_emit(template,px,py);return end
    local first=#layers
    bevel_render_local(iw,ih,top,bottom,depth)
    X.surface_store_template(key,first,px,py)
end
