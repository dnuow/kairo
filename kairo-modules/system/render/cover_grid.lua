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
    int fclose(void *);
]]
local function read_tile(path,n)
    local file
    if jit.os=='Windows' then
        local wide=ffi.new('unsigned short[?]',#path+1)
        if ffi.C.MultiByteToWideChar(65001,8,path,-1,wide,#path+1)==0 then return end
        file=crt._wfopen(wide,ffi.new('unsigned short[3]',114,98,0))
    else file=crt.fopen(path,'rb') end
    if file==nil then return end
    local count=crt.fread(input,1,n+1,file)
    crt.fclose(file)
    return count==n
end
function X.release_cover_grid()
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
    if X.shown[slot]==key then wanted[slot]=key;return true end
    local w,h=right-left,bottom-top
    local size=w*h*4
    if size<=0 or size>12*1024*1024 then return false end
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
