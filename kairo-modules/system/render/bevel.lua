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

-- Each pair shades one continuous rim, outside in. Positive values
-- lift toward the theme's pearl, negative values recess toward black.
local frame_rim={-.24,.10}
local inset_rims={{-.26,.13},{-.10,.05}}
local profiles={
    raised={depth=2, rims={{.18,.09},{.08,-.10}}},
    satin={depth=1, rims={{.16,.07}}},
    compact={depth=0, rims={{.13,.065}}},
    inset={depth=0, pressed=true, rims=inset_rims},
    search_inset={depth=0, pressed=true, rims=inset_rims, light_top=true},
    compact_inset={depth=0, pressed=true, rims={{-.22,.10}}},
    framed={depth=0, rims={frame_rim,{.16,-.08}}},
    framed_toggle={depth=0, rims={frame_rim,{-.18,.055}}},
    flush={depth=0, rims={{.06,.06}}, soften=.32},
}
local function bevel_render_local(w,h,top,bottom,depth,profile,corner_shade)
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
    local gtop=depth and depth>=1 and X.layout.raised_light(top,strength) or top
    if X.grad_render_local then
        X.grad_render_local(w,h,gtop,bottom)
    else
        local saved_shift=shift;shift=0
        X.finished_gradient(0,0,w,h,gtop,bottom)
        shift=saved_shift
    end
    if strength==0 then return end

    local function rim(inset,hi_strength,lo_strength,segs)
        local bx,by,bw,bh=inset,inset,w-2*inset,h-2*inset
        if bw<=2 or bh<=2 then return end
        local hi=mix(top,C.pearl,clamp(hi_strength*strength*X.layout.finish().rim,0,.78))
        local lo=mix(bottom,C.black,clamp(lo_strength*strength,0,.85))
        local top_rim
        if profile then
            local k=strength*X.layout.finish().rim
            local function shade(base,v)
                return mix(base,v<0 and C.black or C.pearl,clamp(math.abs(v)*k,0,.78))
            end
            hi,lo=shade(gtop,hi_strength),shade(bottom,lo_strength)
            -- Match the lower rim strength without replacing the gradient or side shading.
            if profile.light_top then top_rim=shade(gtop,lo_strength) end
        end
        -- Keep the lower rim as-is; give the upper side a short, soft handoff from the top.
        local side_hi=top_rim and mix(hi,top_rim,.62) or hi
        local n=math.min(segs,math.max(2,math.floor(bh)))
        for i=0,n-1 do
            local y1=math.floor(by+bh*i/n+.5)
            local y2=math.min(by+bh,math.floor(by+bh*(i+1)/n+.5)+(i<n-1 and 1 or 0))
            local t=i/(n-1)
            local c=mix(side_hi,lo,t)
            if top_rim and t<.24 then
                c=mix(c,top_rim,.48*(1-t/.24)^2)
            end
            if corner_shade and t>.65 then
                c=mix(c,C.black,corner_shade*((t-.65)/.35)^2)
            end
            if y2>y1 then
                -- The two sides share one shade. One drawing is enough.
                add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H00&\\p1}m %d %d l %d %d %d %d %d %d m %d %d l %d %d %d %d %d %d{\\p0}',
                    rgb(c),bx,y1,bx+1,y1,bx+1,y2,bx,y2,bx+bw-1,y1,bx+bw,y1,bx+bw,y2,bx+bw-1,y2))
            end
        end
        lrect(bx,by,bw,1,top_rim or hi)
        if not profile and inset==0 and bh>=18 then lrect(bx+2,by+1,bw-4,1,C.pearl,X.layout.finish().glint) end
        -- Fade the side shading into the bottom rim without darkening its center.
        local fade=corner_shade and math.min(4,math.floor(bw/2)) or 0
        lrect(bx+fade,by+bh-1,bw-2*fade,1,lo)
        for i=1,fade-1 do
            local ink=mix(lo,C.black,corner_shade*(1-i/fade))
            lrect(bx+i,by+bh-1,1,1,ink)
            lrect(bx+bw-1-i,by+bh-1,1,1,ink)
        end
        if not profile and inset==0 and bh>=18 then lrect(bx+2,by+bh-2,bw-4,1,mix(bottom,C.chrome,.28),'BA') end
    end
    if profile then
        for i,pair in ipairs(profile.rims) do rim(i-1,pair[1],pair[2],16) end
    elseif depth==2 then rim(0,.14,.22,16);rim(1,.24,.28,16)
    else rim(0,.22,.28,16) end
end

function bevel(x,y,w,h,top,bottom,depth,opacity,corner_shade)
    local px,py=math.floor(x+.5),math.floor(y+shift+.5)
    local iw,ih=math.floor(x+w+.5)-px,math.floor(y+shift+h+.5)-py
    if iw<=0 or ih<=0 then return end
    top,bottom=X.layout.surface(top,bottom)
    local profile=profiles[depth]
    if profile and profile.pressed then top,bottom=bottom,top end
    if profile and profile.soften then
        top,bottom=mix(top,bottom,profile.soften),mix(bottom,top,profile.soften)
    end
    if opacity and opacity<100 then
        X.finished_gradient(x,y,iw,ih,top,bottom,14,opacity)
        local strength=clamp(tonumber(prefs.bevel_strength) or 50,0,100)/100
        if strength>0 then
            rect(x,y,iw,1,mix(top,C.pearl,.34*strength*X.layout.finish().rim),X.alpha(opacity));rect(x,y+ih-1,iw,1,mix(bottom,C.black,.45*strength),X.alpha(opacity))
        end
        return
    end
    local key
    if not X.resize_until then
        key='b5:'..iw..':'..ih..':'..top..':'..bottom..':'..tostring(depth)..':'..tostring(prefs.bevel_strength)..':'..prefs.gradient_quality..':'..prefs.material..':'..prefs.color_theme
        if corner_shade then key=key..':corners:'..corner_shade end
    end
    local template=key and surface_cache[key] or nil
    if template~=nil then X.surface_emit(template,px,py);return end
    local first=#layers
    bevel_render_local(iw,ih,top,bottom,profile and profile.depth or depth,profile,corner_shade)
    X.surface_store_template(key,first,px,py)
end
