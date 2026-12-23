color_cache={}
local theme_shifts={Silver={90,.35},Amber={-85,.95},Sakura={205,.65},Marine={85,.95},Graphite={0,.05}}
local blends,blend_count={},0
function X.clear_color_cache()
    color_cache={}
    blends,blend_count={},0
    if X.clear_legible_cache then X.clear_legible_cache() end
end
function rgb(s)
    if s:byte(1)==33 then return s:sub(6,7)..s:sub(4,5)..s:sub(2,3) end
    local theme=prefs.color_theme or 'Obsidian'
    local cache=color_cache[theme]
    if not cache then cache={_n=0};color_cache={[theme]=cache} end
    local hit=cache[s]
    if hit then return hit end
    local r,g,b=tonumber(s:sub(1,2),16),tonumber(s:sub(3,4),16),tonumber(s:sub(5,6),16)
    if theme~='Emerald' and not (prefs.palette_presets and prefs.palette_presets[theme]) and g>=r and g>=b then
        local lo,hi=math.min(r,g,b),math.max(r,g,b)
        local chroma=hi-lo
        if chroma>0 then
            local v=theme_shifts[theme]
            if v then
                local h=(60*((b-r)/chroma+2)+v[1])%360
                local c=chroma*v[2]
                local x=c*(1-math.abs((h/60)%2-1))
                local rr,gg,bb=0,0,0
                if h<60 then rr,gg=c,x elseif h<120 then rr,gg=x,c elseif h<180 then gg,bb=c,x elseif h<240 then gg,bb=x,c elseif h<300 then rr,bb=x,c else rr,bb=c,x end
                local m=hi-c
                r,g,b=rr+m,gg+m,bb+m
            end
        end
    end
    local result=string.format('%02X%02X%02X',math.floor(b+.5),math.floor(g+.5),math.floor(r+.5))
    if (cache._n or 0)>=2048 then cache={_n=0};color_cache[theme]=cache end
    cache[s]=result;cache._n=(cache._n or 0)+1
    return result
end
-- Repeated gradient stops are shared by buttons, menus and overlays.
-- Quantize t to exact 8-bit channel precision and use 2-level table lookup (zero string alloc on hit).
function mix(a,b,t)
    if t<=0 then return a elseif t>=1 then return b end
    local q=math.floor(t*255+.5)
    local by_a=blends[a]
    local pair=by_a and by_a[b]
    local cached=pair and pair[q]
    if cached then return cached end
    local f=q/255
    local r1,g1,b1=tonumber(a:sub(1,2),16),tonumber(a:sub(3,4),16),tonumber(a:sub(5,6),16)
    local r2,g2,b2=tonumber(b:sub(1,2),16),tonumber(b:sub(3,4),16),tonumber(b:sub(5,6),16)
    local result=string.format('%02X%02X%02X',
        math.floor(r1+(r2-r1)*f+.5),
        math.floor(g1+(g2-g1)*f+.5),
        math.floor(b1+(b2-b1)*f+.5))
    if blend_count>=8192 then blends,blend_count,by_a,pair={},0,nil,nil end
    if not by_a then by_a={};blends[a]=by_a end
    if not pair then pair={};by_a[b]=pair end
    pair[q]=result
    blend_count=blend_count+1
    return result
end
