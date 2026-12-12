-- A grid of individual overlay-add calls can force a refresh per cover.
-- Build one transparent, display-sized BGRA plane for a page of cached tiles.
-- Non-JIT builds, large canvases and non-library previews use the normal path.
local ok,ffi=pcall(require,'ffi')
if not ok or not jit or not jit.status() or rawget(_G,'__KAIRO_MOCK') then return end
local tiles,bytes,serial={},0,0
local limit=10*1024*1024
local plane,capacity=nil,0
-- Avoid interning ~4 MiB of binary Lua strings on each row of seven covers.
-- A single reusable input buffer keeps the collector out of the scroll path.
local input
local crt=ffi.C
if jit.os=='Windows' then
    local loaded,runtime=pcall(ffi.load,'msvcrt')
    if not loaded then return end
    crt=runtime
end
ffi.cdef[[
    void *fopen(const char *, const char *);
    void *_wfopen(const unsigned short *, const unsigned short *);
    size_t fread(void *, size_t, size_t, void *);
    int fseek(void *, long, int);
    int fclose(void *);
]]
local function read_tile(path,n,offset)
    local file
    if jit.os=='Windows' then
        local wide=ffi.new('unsigned short[?]',#path+1)
        if ffi.C.MultiByteToWideChar(65001,8,path,-1,wide,#path+1)==0 then return end
        file=crt._wfopen(wide,ffi.new('unsigned short[3]',114,98,0))
    else file=crt.fopen(path,'rb') end
    if file==nil then return end
    if offset and crt.fseek(file,offset,0)~=0 then crt.fclose(file);return false end
    local count=crt.fread(input,1,offset and n or n+1,file)
    crt.fclose(file)
    return count==n
end
-- Optional native layer. Keep the ASS and bitmap paths available for captures,
-- unsupported devices, embedded players, and recoverable device loss.
local native,failed,active,signature,declared
local ids,sequence={},0
local meter,release_timer
local function stop()
    if release_timer then release_timer:kill();release_timer=nil end
    if native then native.km_close() end
    meter=nil
    active,signature=nil,nil
    ids,sequence={},0
    X.menu_gpu_active=nil
end
local function hide()
    if not active then return end
    if native.km_hide()~=0 then stop();return end
    active,signature,meter=nil,nil,nil
    X.menu_gpu_active=nil
    release_timer=mp.add_timeout(8,stop)
end
function X.menu_gpu_reset(retry)
    if retry then stop();failed=nil else hide() end
end
local function disable(result)
    stop()
    failed=true
    mp.msg.warn('Menu acceleration unavailable ('..tostring(result)..'). Using built-in renderer.')
    return false
end
local function enabled()
    if failed or jit.os~='Windows' or prefs.menu_gpu~='yes' or X.resize_until or X.fs_pending
        or perf_report or gp('current-vo','')~='gpu-next' then return false end
    if not native then
        if not declared then ffi.cdef[[
            int km_begin(int,int,int,int,int,int);
            int km_tile(unsigned,int,int,int,int,int,int,const void*);
            int km_gradient_cached(unsigned,float,float,float,float,unsigned,unsigned);
            int km_end(void);
            int km_hide(void);
            int km_meter(int,int,int,int,int,unsigned);
            void km_close(void);
        ]];declared=true end
        local file=path('~~/kairo-modules/system/assets/kairo-menu.dll')
        if not file or not file:match('^%a:[/\\]') then return disable('missing module path') end
        local loaded,lib=pcall(function()
            local dll=ffi.load(file)
            return {km_begin=dll.km_begin,km_tile=dll.km_tile,km_gradient=dll.km_gradient_cached,
                km_meter=dll.km_meter,km_hide=dll.km_hide,
                km_end=dll.km_end,km_close=dll.km_close,library=dll}
        end)
        if not loaded then return disable(lib) end
        native=lib
    end
    return true
end
local function begin(kind,x,y,w,h)
    if release_timer then release_timer:kill();release_timer=nil end
    if active and active~=kind then hide();if release_timer then release_timer:kill();release_timer=nil end end
    active=kind
    local result=native.km_begin(X.osd_w,X.osd_h,x,y,w,h)
    if result==1 then stop();return false end
    if result~=0 then return disable(result) end
    return true
end
local function finish(key)
    local result=native.km_end()
    if result~=0 then return disable(result) end
    if not signature then mp.msg.info('Native menu layer: '..active) end
    signature=key
    X.menu_gpu_active=active
    return true
end
local function gpu_grid(list,key,left,top,w,h,kind)
    if not enabled() then return false end
    if signature==key then return true end
    if not begin(kind or 'covers',left,top,w,h) then return false end
    local current={}
    for _,t in ipairs(list) do
        local source=t.source or t.path
        local id=ids[source] or current[source]
        if not id then sequence=sequence+1;id=sequence end
        current[source]=id
        local result=native.km_tile(id,t.x,t.y,t.dw,t.dh,t.w,t.h,nil)
        if result==1 then
            input=input or ffi.new('uint8_t[?]',512*512*4+1)
            if not read_tile(t.path,t.w*t.h*4,t.offset) then stop();return false end
            result=native.km_tile(id,t.x,t.y,t.dw,t.dh,t.w,t.h,input)
        end
        if result~=0 then return disable(result) end
    end
    -- Retain recently scrolled-off rows for reverse scrolling.
    for source,id in pairs(ids) do
        if sequence-id<96 and not current[source] then current[source]=id end
    end
    ids=current
    return finish(key)
end
function X.menu_gpu_icons(list,sw,sh)
    if #list==0 or #list>21 or not enabled() then return false end
    local keys={'icons',sw,sh}
    local left,top,right,bottom=sw,sh,0,0
    for i,p in ipairs(list) do
        local t=p.icon
        local n=t.pixels or 128
        if n<1 or n>512 or n%1~=0 or p.x<0 or p.y<0 or p.x+p.w>sw or p.y+p.h>sh then return false end
        keys[i+3]=p.key
        left=math.min(left,p.x);top=math.min(top,p.y)
        right=math.max(right,p.x+p.w);bottom=math.max(bottom,p.y+p.h)
    end
    local key=table.concat(keys,'\0')
    if key~=signature then
        if (right-left)*(bottom-top)>4194304 then return false end
        local sprites={}
        for i,p in ipairs(list) do
            local t=p.icon
            local n=t.pixels or 128
            sprites[i]={path=t.file,offset=t.offset or 0,source=table.concat({t.file,t.offset or 0,n},':'),
                x=p.x,y=p.y,dw=p.w,dh=p.h,w=n,h=n}
        end
        if not gpu_grid(sprites,key,left,top,right-left,bottom-top,'icons') then return false end
    end
    X.menu_gpu_used=true
    return true
end
function X.menu_gpu_seek(x,y,w,h,at,knob,thumb)
    if not enabled() or X.music_entering or X.music_cover_zoom or X.popup_image_bounds or X.drag
        or not thumb then return false end
    local sx,sy=X.osd_w/W,X.osd_h/H
    local l,t=math.floor(x*sx),math.floor((y-1)*sy)
    local width,height=math.ceil((x+w)*sx)-l,math.ceil((y+h+1)*sy)-t
    local key=table.concat({'seek',x,y,w,h,at,sx,sy,C.deep,C.chrome,C.lcd,C.jade,C.pearl},':')
    if key==signature then return true end
    if not begin('seek',l,t,width,height) then return false end
    local function gradient(index,a,b,c,d,top,bottom)
        local result=native.km_gradient(index,a*sx,b*sy,c*sx,d*sy,tonumber(top,16),tonumber(bottom,16))
        if result~=0 then return disable(result) end
        return true
    end
    local center=y+math.floor(h/2)
    if not gradient(0,x,center-2,w,5,C.deep,C.chrome) then return false end
    if at>0 and not gradient(1,x,center-1,at+knob/2,3,C.lcd,C.jade) then return false end
    if not gradient(2,x+at,y-1,knob,h+2,mix(C.lcd,C.pearl,.15),mix(C.jade,C.chrome,.62)) then return false end
    return finish(key)
end
function X.menu_gpu_meter(x,y,ink)
    if not enabled() or X.music_entering or X.music_cover_zoom or X.drag or X.resize_until then return false end
    -- The queue is drawn before the seek bar. Request one follow-up frame
    -- when its native layer becomes available, including with instant menus.
    if active~='seek' then X.meter_waiting=true;return false end
    local sx,sy=X.osd_w/W,X.osd_h/H
    local width,height=math.max(1,math.floor(2*sx+.5)),math.max(3,math.floor(13*sy+.5))
    local left,top=math.floor(x*sx+.5),math.floor(y*sy-height/2+.5)
    local gap=math.max(width+1,math.floor(4*sx+.5))
    local key=table.concat({left,top,width,height,gap,ink},':')
    if meter~=key then
        local result=native.km_meter(left,top,width,height,gap,tonumber(ink,16))
        if result~=0 then return disable(result) end
        meter=key
    end
    X.meter_used=true
    return true
end
function X.menu_gpu_sync()
    if X.meter_waiting and active=='seek' and X.menu_gpu_used then X.icon_retry=true end
    X.meter_waiting=nil
    if active and not X.menu_gpu_used then hide()
    elseif meter and not X.meter_used then
        meter=nil
        if native.km_meter(0,0,0,0,0,0)~=0 then stop();X.icon_retry=true end
    end
end
mp.register_event('shutdown',stop)
function X.release_cover_grid()
    if active=='covers' then stop() end
    tiles,bytes,serial={},0,0
    plane,capacity,input=nil,0,nil
end

-- Area averaging keeps thin lettering legible even in Extra Dense. All input
-- dimensions come from the renderer, never the file or its metadata.
local function shrink(src,w,h,dw,dh)
    local dst=ffi.new('uint8_t[?]',dw*dh*4)
    local floor=math.floor
    for y=0,dh-1 do
        local y0,y1=floor(y*h/dh+.5),floor((y+1)*h/dh+.5)
        for x=0,dw-1 do
            local x0,x1=floor(x*w/dw+.5),floor((x+1)*w/dw+.5)
            local b,g,r,a=0,0,0,0
            for sy=y0,y1-1 do
                for sx=x0,x1-1 do
                    local i=(sy*w+sx)*4
                    b=b+src[i];g=g+src[i+1];r=r+src[i+2];a=a+src[i+3]
                end
            end
            local n=(y1-y0)*(x1-x0)
            local i=(y*dw+x)*4
            dst[i]=b/n;dst[i+1]=g/n;dst[i+2]=r/n;dst[i+3]=a/n
        end
    end
    return dst
end
local function get_tile(t)
    local key=t.path..':'..t.dw..':'..t.dh
    local tile=tiles[key]
    if not tile then
        input=input or ffi.new('uint8_t[?]',512*512*4+1)
        if not read_tile(t.path,t.w*t.h*4) then return end
        tile={pixels=shrink(input,t.w,t.h,t.dw,t.dh),size=t.dw*t.dh*4}
        tiles[key]=tile;bytes=bytes+tile.size
    end
    tile.used=serial
    return tile.pixels
end

function X.upload_cover_grid(list,wanted,sw,sh)
    if #list<2 or #list>42 then return false end
    local left,top,right,bottom=sw,sh,0,0
    local keys={'grid'}
    for i,t in ipairs(list) do
        if t.dw%1~=0 or t.dh%1~=0 or t.w%1~=0 or t.h%1~=0 or t.x%1~=0 or t.y%1~=0
            or t.dw<1 or t.dh<1 or t.dw>t.w or t.dh>t.h or t.w>512 or t.h>512
            or t.x<0 or t.y<0 or t.x+t.dw>sw or t.y+t.dh>sh then return false end
        keys[i+1]=t.key
        left=math.min(left,t.x);top=math.min(top,t.y)
        right=math.max(right,t.x+t.dw);bottom=math.max(bottom,t.y+t.dh)
    end
    local key=table.concat(keys,'\0')
    local slot=63
    local w,h=right-left,bottom-top
    local size=w*h*4
    if size<=0 or size>12*1024*1024 then return false end
    if gpu_grid(list,key,left,top,w,h) then X.menu_gpu_used=true;return true end
    if X.shown[slot]==key then wanted[slot]=key;return true end
    if size>capacity then plane=ffi.new('uint8_t[?]',size);capacity=size
    else ffi.fill(plane,size) end
    serial=serial+1
    for _,t in ipairs(list) do
        local pixels=get_tile(t)
        if not pixels then X.release_cover_grid();return false end
        for y=0,t.dh-1 do
            ffi.copy(plane+((t.y-top+y)*w+t.x-left)*4,pixels+y*t.dw*4,t.dw*4)
        end
    end
    for k,t in pairs(tiles) do
        if serial-t.used>24 or (bytes>limit and t.used<serial-1) then
            bytes=bytes-t.size;tiles[k]=nil
        end
    end
    if bytes>limit then tiles,bytes={},0 end
    -- Synchronous overlay-add copies the plane before returning. Never send
    -- this address through the async queue or derive it from external data.
    local address=tonumber(ffi.cast('uintptr_t',plane))
    if not address or address<=0 or address>=2^53 then return false end
    if not mp.commandv('overlay-add',tostring(slot),tostring(left),tostring(top),
        string.format('&%.0f',address),'0','bgra',tostring(w),tostring(h),tostring(w*4)) then return false end
    X.shown[slot]=key;wanted[slot]=key
    return true
end
