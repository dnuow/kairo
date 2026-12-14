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
                light[k]=light[k]+w*(.14+L*L)
            end
        end
    end
    local peak=0
    for i=1,23 do if base[i]>base[peak] then peak=i end end
    local function hue(bins,p)
        local left,right=bins[(p-1)%24],bins[(p+1)%24]
        return (p+(right-left)/(bins[p]+left+right))*15%360
    end
    local h=total>0 and hue(base,peak) or 0
    local strength=math.min(1,total/(size*size*.085))
    -- Score highlights by their brightness and distance from the shadows.
    -- A nearby hue still wins when the image has a narrow color range.
    local target,best=h,0
    for i=0,23 do
        if light[i]>0 then
            local candidate=hue(light,i)
            local score=light[i]*(.14+math.min(1,math.abs(distance(candidate,h))/65))
            if score>best then target,best=candidate,score end
        end
    end
    -- Average actual pixels around the winning hue. Use the midtones for
    -- the bevels only when they form a bridge between shadow and highlight.
    local sum,angle,chroma,value,mid,midWeight=0,0,0,0,0,0
    for i=1,#pixels,3 do
        local L,C,t=sample(pixels:byte(i,i+2))
        local delta=distance(t,target)
        local w=math.max(0,1-math.abs(delta)/30)*math.min(1,C*30)*(.1+L*L)
        sum=sum+w;angle=angle+w*delta;chroma=chroma+w*C;value=value+w*L
        local shift=distance(t,h)
        if math.abs(shift)<55 and shift*distance(target,h)>0 then
            local m=math.max(0,1-math.abs(L-.54)*3)*C
            mid=mid+m*shift;midWeight=midWeight+m
        end
    end
    local accent=sum>0 and target+angle/sum or h
    local trim=h+(midWeight>0 and mid/midWeight or 0)
    local shine=sum>0 and math.min(.125,chroma/sum*1.15) or 0
    local glow=sum>0 and math.max(.805,math.min(.88,value/sum)) or .82
    local tone=brightness/(size*size)
    local trimStrength=strength
    -- A large pale field can carry the image's identity even at very low
    -- chroma. Keep its hue in the highlights and darker colors in the trim.
    if strength<.28 and tone>.56 then
        local pastel,shadow={},{}
        for i=0,23 do pastel[i]=0;shadow[i]=0 end
        for i=1,#pixels,3 do
            local L,C,t=sample(pixels:byte(i,i+2))
            local k=math.floor(t/15+.5)%24
            if C>.006 and L>.68 then pastel[k]=pastel[k]+1 end
            if L<.58 then shadow[k]=shadow[k]+math.max(0,C-.014) end
        end
        local bright,dark=0,0
        for k=1,23 do
            if pastel[k]>pastel[bright] then bright=k end
            if shadow[k]>shadow[dark] then dark=k end
        end
        if pastel[bright]>size*size*.12 then
            accent=hue(pastel,bright)
            glow=math.max(glow,.855)
            shine=math.max(shine,.054)
            strength=.22
            trimStrength=.58
            h=accent
            trim=shadow[dark]>.10 and hue(shadow,dark) or accent
        end
    end
    -- Keep nearly neutral pictures neutral. Use lightness to distinguish
    -- controls even if the image is entirely grayscale.
    local depth=.145+.035*tone
    return {black=paint(h,depth-.038,.020*strength),bg=paint(h,depth,.033*strength),
        deep=paint(h,depth+.050,.046*strength),panel=paint(h,depth+.111,.060*strength),
        line=paint(trim,.39,.058*trimStrength),chrome=paint(trim,.405,.072*trimStrength),
        edge=paint(trim,.57,.060*trimStrength),mute=paint(trim,.835,.036*trimStrength),
        jade=paint(accent,glow,shine),lcd=paint(accent,glow+.045,shine*.78),
        pearl=paint(accent,.973,shine*.29),ink=paint(h,.215,.036*strength),
        amber=paint(math.abs(distance(accent,52))<45 and 28 or 64,.783,.113)}
end

local function unavailable()
    if warned then return end
    warned=true
    toast(X.ui_text('Could not read the desktop wallpaper.'))
end

-- mp.utils can round modification times to whole seconds. Use Windows'
-- full write timestamp so even two equally sized images can be distinguished.
local declared=false
local function windows_reader()
    local ffi=require 'ffi'
    if ffi.os~='Windows' then return end
    if not declared then
        ffi.cdef[[
            int __stdcall GetFileAttributesExW(const unsigned short*, int, void*);
            int __stdcall MultiByteToWideChar(unsigned int,unsigned long,const char*,int,wchar_t*,int);
        ]]
        declared=true
    end
    local kernel=ffi.load('kernel32')
    local wide=ffi.new('wchar_t[?]',#file+1)
    if kernel.MultiByteToWideChar(65001,8,file,-1,wide,#file+1)==0 then return end
    local data=ffi.new('unsigned long[9]') -- WIN32_FILE_ATTRIBUTE_DATA
    return function()
        if kernel.GetFileAttributesExW(wide,0,data)==0 or data[8]==0 and data[7]==0 then return end
        return ffi.string(data+5,16) -- last write time and file size
    end
end
local native_stamp
local function wallpaper_stamp()
    if native_stamp then return native_stamp() end
    local info=utils.file_info(file)
    if info and info.size and info.size>0 then return tostring(info.mtime)..':'..info.size end
end

-- Keep the last good palette available for the very first frame. The native
-- stamp contains binary FILETIME and size fields, so store it as hex in JSON.
local cache_path
local function restore()
    cache_path=path('~~/kairo-wallpaper.json')
    local cache=read(cache_path)
    local colors=cache.colors
    if cache.version~=1 or type(colors)~='table' then return end
    for name in ('black bg deep panel line chrome edge mute jade lcd pearl ink amber'):gmatch('%S+') do
        local value=colors[name]
        if type(value)~='string' or not value:match('^%x%x%x%x%x%x$') then return end
    end
    X.wallpaper_colors=colors
    if type(cache.stamp)=='string' and #cache.stamp<=128 and #cache.stamp%2==0
        and cache.stamp:match('^%x+$') then
        stamp=cache.stamp:gsub('%x%x',function(pair) return string.char(tonumber(pair,16)) end)
    end
end

local missing
local function check()
    if job or X.quitting or prefs.color_theme~='Sync to wallpaper' then return end
    if timer then timer.timeout=X.tray_hidden and 2 or .25 end
    local key=wallpaper_stamp()
    if not key then
        -- Windows can briefly remove the cache while replacing the image.
        if missing then unavailable() end
        missing=true
        return
    end
    missing=nil
    if stamp==key or failed==key then return end
    local binary=read(path('~~/kairo-runtime.json')).ffmpeg or 'ffmpeg'
    local owner=timer
    local args={binary,'-nostdin','-v','error','-threads','1','-protocol_whitelist','file',
        '-f','image2','-pattern_type','none','-i',file,'-frames:v','1','-filter_threads','1',
        '-vf','scale=24:24:flags=area','-pix_fmt','rgb24','-threads:v','1','-f','rawvideo','pipe:1'}
    job=mp.command_native_async({name='subprocess',args=args,playback_only=false,
        capture_stdout=true,capture_stderr=true,capture_size=8192},function(ok,result)
        if owner~=timer or X.quitting or prefs.color_theme~='Sync to wallpaper' then return end
        job=nil
        -- A second wallpaper may already have replaced this one during decode.
        if wallpaper_stamp()~=key then return check() end
        local colors=ok and result and result.status==0 and X.wallpaper_palette(result.stdout)
        if not colors then
            -- Retry a partial write once. A missing decoder should not start
            -- a new process on every poll for an unchanged picture.
            if warned then failed=key end
            return unavailable()
        end
        stamp=key;warned=nil;failed=nil
        local hex=key:gsub('.',function(c) return string.format('%02x',c:byte()) end)
        write(cache_path,{version=1,stamp=hex,colors=colors})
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
        if not cache_path then restore() end
        if package.config:sub(1,1)=='\\' and mp.register_event then
            local ok,reader=pcall(windows_reader)
            if ok then native_stamp=reader end
        end
        timer=mp.add_periodic_timer(.25,check)
        check()
    elseif timer then
        timer:kill();timer=nil;native_stamp=nil
        if job then mp.abort_async_command(job);job=nil end
        missing=nil;warned=nil;failed=nil
    end
end
