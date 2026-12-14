-- Sample Windows' cached wallpaper, never the desktop or open windows.
local file=utils.join_path(os.getenv('APPDATA') or '', 'Microsoft/Windows/Themes/TranscodedWallpaper')
local timer,job,stamp,warned,failed
local size=24
local function distance(a,b) return (a-b+180)%360-180 end

-- OKLab keeps the perceived brightness of text and chrome stable even
-- when the wallpaper changes from a dark blue scene to bright foliage.
local function linear(v)
    v=v/255
    return v<=.04045 and v/12.92 or ((v+.055)/1.055)^2.4
end
local function sample(r,g,b)
    r,g,b=linear(r),linear(g),linear(b)
    local l=(.412221*r+.536333*g+.051446*b)^(1/3)
    local m=(.211903*r+.680700*g+.107397*b)^(1/3)
    local s=(.088302*r+.281719*g+.629979*b)^(1/3)
    local a=1.977998*l-2.428592*m+.450594*s
    local y=.025904*l+.782772*m-.808676*s
    local angle=math.atan2 or math.atan
    return .210454*l+.793618*m-.004072*s,math.sqrt(a*a+y*y),math.deg(angle(y,a))%360
end

local function channel(v)
    local c=v<=.0031308 and 12.92*v or 1.055*v^(1/2.4)-.055
    return math.floor(255*math.max(0,math.min(1,c))+.5)
end
local function paint(h,L,C)
    local x,y=math.cos(math.rad(h)),math.sin(math.rad(h))
    -- Bring vivid colors into sRGB by reducing chroma, preserving hue.
    for step=1,12 do
        local a,b=x*C,y*C
        local l=(L+.396338*a+.215804*b)^3
        local m=(L-.105561*a-.063854*b)^3
        local s=(L-.089484*a-1.291486*b)^3
        local r=4.076742*l-3.307712*m+.230970*s
        local g=-1.268438*l+2.609757*m-.341319*s
        local blue=-.004196*l-.703419*m+1.707615*s
        if step==12 or math.min(r,g,blue)>=0 and math.max(r,g,blue)<=1 then
            return string.format('%02X%02X%02X',channel(r),channel(g),channel(blue))
        end
        C=C*.86
    end
end

-- A broad color field supplies the shadows. Prefer a smaller, brighter
-- color from the picture for the metal inlays, clock and selection.
function X.wallpaper_palette(pixels)
    if type(pixels)~='string' or #pixels~=size*size*3 then return end
    local base,light={},{}
    for i=0,23 do base[i]=0;light[i]=0 end
    local total,brightness=0,0
    for i=1,#pixels,3 do
        local L,C,h=sample(pixels:byte(i,i+2))
        brightness=brightness+L
        local weight=math.min(.16,math.max(0,C-.009))
        total=total+weight
        if weight>0 then
            local center=math.floor(h/15+.5)
            for j=center-1,center+1 do
                local k=j%24
                local w=weight*math.max(0,1-math.abs(j-h/15)/1.5)
                base[k]=base[k]+w*(1.35-L)
                light[k]=light[k]+w*(.25+L*L)
            end
        end
    end
    local peak=0
    for i=1,23 do if base[i]>base[peak] then peak=i end end
    local function hue(bins,p)
        local left,right=bins[(p-1)%24],bins[(p+1)%24]
        return (p+(right-left)/(bins[p]+left+right))*15%360
    end
    local h=total>0 and hue(base,peak) or 265
    local strength=math.min(1,total/(size*size*.060))
    local accent,best=nil,0
    for i=0,23 do
        local candidate=light[i]>0 and hue(light,i) or h
        local separation=math.abs(distance(candidate,h))
        local score=light[i]*math.min(1,separation/110)
        if separation>=60 and score>best and score>=light[peak]*.12 then
            accent,best=candidate,score
        end
    end
    if strength<.06 then
        -- Charcoal and platinum for light monochrome pictures, warm
        -- champagne on graphite for dark ones.
        h=265
        accent=brightness>size*size*.55 and 230 or 82
    elseif not accent then
        -- A single-hue picture needs a companion color to define controls.
        if h>=220 and h<286 then accent=62+(h-220)*.4
        elseif h>=145 and h<220 then accent=32+(h-145)*.4
        elseif h>=95 and h<145 then accent=300+(h-95)*.9
        elseif h>=286 then accent=164+(h-286)*.6
        else accent=192+h*.55 end
    end
    -- Match Midnight Gold's lightness steps, including its warm white
    -- highlights and cool secondary labels, without copying its colors.
    local depth=.23+.77*strength
    local shine=.36+.64*strength
    return {black=paint(h,.138,.028*depth),bg=paint(h,.167,.031*depth),
        deep=paint(h,.217,.041*depth),panel=paint(h,.280,.047*depth),
        line=paint(h,.403,.056*depth),chrome=paint(h,.406,.058*depth),
        edge=paint(h,.571,.042*depth),mute=paint(h,.835,.033*depth),
        jade=paint(accent,.841,.108*shine),lcd=paint(accent,.889,.086*shine),
        pearl=paint(accent,.970,.030*shine),ink=paint(h,.255,.028*depth),
        amber=paint(math.abs(distance(accent,52))<45 and 28 or 64,.783,.113)}
end

local function unavailable()
    if warned then return end
    warned=true
    toast(X.ui_text('Could not read the desktop wallpaper.'))
end

local function check()
    if job or X.quitting or prefs.color_theme~='Sync to wallpaper' then return end
    local info=utils.file_info(file)
    if not info or not info.size or info.size==0 then return unavailable() end
    local key=tostring(info.mtime)..':'..info.size
    if stamp==key or failed==key then return end
    local binary=read(path('~~/kairo-runtime.json')).ffmpeg or 'ffmpeg'
    local owner=timer
    local args={binary,'-nostdin','-v','error','-threads','1','-protocol_whitelist','file',
        '-f','image2','-pattern_type','none','-i',file,'-frames:v','1','-filter_threads','1',
        '-vf','scale=24:24:flags=area','-pix_fmt','rgb24','-f','rawvideo','pipe:1'}
    job=mp.command_native_async({name='subprocess',args=args,playback_only=false,
        capture_stdout=true,capture_stderr=true,capture_size=8192},function(ok,result)
        if owner~=timer or X.quitting or prefs.color_theme~='Sync to wallpaper' then return end
        job=nil
        local colors=ok and result and result.status==0 and X.wallpaper_palette(result.stdout)
        if not colors then
            -- Retry a partial write once. A missing decoder should not start
            -- a new process every 15 seconds for an unchanged picture.
            if warned then failed=key end
            return unavailable()
        end
        stamp=key;warned=nil;failed=nil
        local old=X.wallpaper_colors
        if old then
            local changed=false
            for name,value in pairs(colors) do if value~=old[name] then changed=true;break end end
            if not changed then return end
        end
        X.wallpaper_colors=colors
        X.palette_apply()
        if X.wake then X.wake() end
    end)
end

function X.wallpaper_watch(enabled)
    if enabled then
        if timer then return end
        timer=mp.add_periodic_timer(15,check)
        check()
    elseif timer then
        timer:kill();timer=nil
        if job then mp.abort_async_command(job);job=nil end
        warned=nil;failed=nil
    end
end
