color_cache={}
function X.clear_color_cache()
    color_cache={}
end
function rgb(s)
    if s:sub(1,1)=='!' then return s:sub(6,7)..s:sub(4,5)..s:sub(2,3) end
    local theme=prefs.color_theme or 'Obsidian'
    local cache=color_cache[theme]
    if not cache then color_cache={[theme]={_n=0}};cache=color_cache[theme] end
    if cache[s] then return cache[s] end
    local r,g,b=tonumber(s:sub(1,2),16),tonumber(s:sub(3,4),16),tonumber(s:sub(5,6),16)
    if theme~='Emerald' and not (prefs.palette_presets and prefs.palette_presets[theme]) and g>=r and g>=b then
        local lo,hi=math.min(r,g,b),math.max(r,g,b)
        local chroma=hi-lo
        if chroma>0 then
            local h=60*((b-r)/chroma+2)
            local settings={Silver={90,.35},Amber={-85,.95},Sakura={205,.65},Marine={85,.95},Graphite={0,.05}}
            local v=settings[theme]
            if v then
                h=(h+v[1])%360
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
    if (cache._n or 0)>=512 then cache={_n=0};color_cache[theme]=cache end
    cache[s]=result;cache._n=(cache._n or 0)+1
    return result
end
-- Repeated gradient stops are shared by buttons, menus and overlays.
-- Keep exact blend factors and bound memory during animated transitions.
local blends,blend_count={},0
function mix(a,b,t)
    t=clamp(t,0,1)
    local key=a..':'..b
    local pair=blends[key]
    if pair and pair[t] then return pair[t] end
    local function channel(i)
        local x,y=tonumber(a:sub(i,i+1),16),tonumber(b:sub(i,i+1),16)
        return math.floor(x+(y-x)*t+.5)
    end
    local result=string.format('%02X%02X%02X',channel(1),channel(3),channel(5))
    if blend_count>=2048 then blends,blend_count,pair={},0,nil end
    if not pair then pair={};blends[key]=pair end
    pair[t]=result
    blend_count=blend_count+1
    return result
end
