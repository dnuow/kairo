-- Per-user, one-shot Windows request spool; no media content in command lines.
if package.config:sub(1,1)~='\\' then return end
local ok, ffi=pcall(require,'ffi')
if not ok then return end
local b=bit or require'bit'
local defs=[[
typedef struct { uint32_t cb; void *descriptor; int inherit; } KairoTagSecurity;
typedef struct { uint32_t attrs, c0,c1,a0,a1,w0,w1,volume,sizeHigh,sizeLow,links,idHigh,idLow; } KairoTagInfo;
uint32_t __stdcall GetTempPathW(uint32_t, uint16_t*);
uint32_t __stdcall GetDriveTypeW(const uint16_t*);
int __stdcall MultiByteToWideChar(unsigned,int,const char*,int,uint16_t*,int);
int __stdcall WideCharToMultiByte(unsigned,int,const uint16_t*,int,char*,int,const char*,int*);
void *__stdcall CreateFileW(const uint16_t*,uint32_t,uint32_t,void*,uint32_t,uint32_t,void*);
int __stdcall GetFileInformationByHandle(void*, KairoTagInfo*);
int __stdcall SetFileInformationByHandle(void*,int,void*,uint32_t);
int __stdcall WriteFile(void*,const void*,uint32_t,uint32_t*,void*);
int __stdcall FlushFileBuffers(void*);
int __stdcall CloseHandle(void*);
void *__stdcall GetCurrentProcess(void);
uint32_t __stdcall GetCurrentProcessId(void);
void *__stdcall LocalFree(void*);
int __stdcall OpenProcessToken(void*,uint32_t,void**);
int __stdcall GetTokenInformation(void*,int,void*,uint32_t,uint32_t*);
int __stdcall ConvertSidToStringSidA(void*,char**);
int __stdcall ConvertStringSecurityDescriptorToSecurityDescriptorA(const char*,uint32_t,void**,uint32_t*);
int __stdcall BCryptGenRandom(void*,unsigned char*,uint32_t,uint32_t);
]]
if not pcall(ffi.cdef,defs) then return end
local k=ffi.load('kernel32')
local a=ffi.load('advapi32')
local rng=ffi.load('bcrypt')
local invalid=ffi.cast('void *',-1)
local function valid(h) return h~=nil and h~=invalid end
local function wide(s)
    local n=k.MultiByteToWideChar(65001,8,s,#s,nil,0)
    if n<=0 or n>=260 then return end
    local out=ffi.new('uint16_t[?]',n+1)
    if k.MultiByteToWideChar(65001,8,s,#s,out,n)~=n then return end
    return out
end
local function narrow(buf,n)
    local bytes=k.WideCharToMultiByte(65001,0,buf,n,nil,0,nil,nil)
    if bytes<=0 then return end
    local raw=ffi.new('char[?]',bytes)
    if k.WideCharToMultiByte(65001,0,buf,n,raw,bytes,nil,nil)~=bytes then return end
    return ffi.string(raw,bytes)
end
local function ordinary_temp()
    local buf=ffi.new('uint16_t[261]')
    local n=k.GetTempPathW(261,buf)
    local p=n>3 and n<210 and narrow(buf,n)
    if not p or not p:match('^%a:\\') or p:sub(-1)~='\\' or p:sub(3):find('[/<>|?*"]') or p:find(string.char(0),1,true) or p:sub(3):find(':',1,true) then return end
    if k.GetDriveTypeW(wide(p:sub(1,3)))~=3 then return end
    return p
end
local function file_id(h)
    local data=ffi.new('KairoTagInfo[1]')
    if k.GetFileInformationByHandle(h,data)==0 then return end
    local d=data[0]
    return tostring(d.volume)..':'..tostring(d.idHigh)..':'..tostring(d.idLow),tonumber(d.attrs),tonumber(d.links)
end
local function unavailable(step)
    -- Keep native request details out of player logs.
    return nil
end
local function hold_directories(root)
    local handles={}
    local function close() for _,h in ipairs(handles) do k.CloseHandle(h) end end
    local pos=root:sub(1,3)
    for name in root:sub(4):gmatch('[^\\]+') do
        if name:match('[%. ]$') or #handles>=16 then close();return end
        local w=wide(pos..name)
        if not w then close();return end
        local h=k.CreateFileW(w,0x80,3,nil,3,0x02200000,nil)
        if not valid(h) then close();return unavailable('open') end
        handles[#handles+1]=h
        local id,attrs=file_id(h)
        if not id or b.band(attrs,0x410)~=0x10 then close();return end
        pos=pos..name..'\\'
    end
    if #handles==0 or pos~=root then close();return end
    return close
end
local function private_acl()
    local token,bytes=ffi.new('void *[1]'),ffi.new('uint32_t[1]')
    if a.OpenProcessToken(k.GetCurrentProcess(),8,token)==0 then return end
    a.GetTokenInformation(token[0],1,nil,0,bytes)
    if bytes[0]==0 or bytes[0]>2048 then k.CloseHandle(token[0]);return end
    local info=ffi.new('uint8_t[?]',bytes[0])
    local have=a.GetTokenInformation(token[0],1,info,bytes[0],bytes)
    k.CloseHandle(token[0])
    if have==0 then return end
    local sid=ffi.new('char *[1]')
    if a.ConvertSidToStringSidA(ffi.cast('void **',info)[0],sid)==0 then return end
    local own=ffi.string(sid[0]);k.LocalFree(sid[0])
    if not own:match('^S%-1%-%d+[%d%-]+$') then return end
    local desc=ffi.new('void *[1]')
    -- Elevated Windows tokens may default new files to Administrators.
    -- The private worker verifies both the user's ownership and sole ACE.
    if a.ConvertStringSecurityDescriptorToSecurityDescriptorA('O:'..own..'D:P(A;;GA;;;'..own..')',1,desc,nil)==0 then return end
    local attr=ffi.new('KairoTagSecurity[1]')
    attr[0].cb=ffi.sizeof('KairoTagSecurity');attr[0].descriptor=desc[0];attr[0].inherit=0
    return attr,desc[0]
end
local function request_id()
    local raw=ffi.new('unsigned char[16]')
    if rng.BCryptGenRandom(nil,raw,16,2)~=0 then return end
    local h={}
    for i=0,15 do h[#h+1]=string.format('%02x',tonumber(raw[i])) end
    return table.concat(h)
end
local function remove_handle(h)
    local delete=ffi.new('uint8_t[1]',1)
    return k.SetFileInformationByHandle(h,4,delete,1)~=0
end
function X.tag_request_open(operation,request)
    local root=ordinary_temp(); if not root then return unavailable('root') end
    local id=request_id(); if not id then return unavailable('rng') end
    local formatted,body=pcall(utils.format_json,{parent=tonumber(k.GetCurrentProcessId()),operation=operation,request=request})
    if not formatted or type(body)~='string' or #body<16 or #body>20*1024 then return unavailable('body') end
    local file=wide(root..'KAIRO-Tags-Job-'..id..'.request')
    if not file then return unavailable('path') end
    local close=hold_directories(root);if not close then return unavailable('parents') end
    local attr,desc=private_acl()
    if not attr then close();return unavailable('acl') end
    local h=k.CreateFileW(file,0x40010000,0,attr,1,0x00200100,nil)
    k.LocalFree(desc)
    if not valid(h) then close();return end
    local identity,attrs,links=file_id(h)
    local n=ffi.new('uint32_t[1]')
    local wrote=identity and links==1 and b.band(attrs,0x410)==0
        and k.WriteFile(h,body,#body,n,nil)~=0 and tonumber(n[0])==#body and k.FlushFileBuffers(h)~=0
    if not wrote then remove_handle(h) end
    k.CloseHandle(h);close()
    if not wrote then return unavailable('write') end
    local cleaned=false
    local function cleanup()
        if cleaned then return end
        cleaned=true
        local parents=hold_directories(root)
        if not parents then return end
        local owned=k.CreateFileW(file,0x10080,1,nil,3,0x00200000,nil)
        if valid(owned) then
            local stamped,flags,links2=file_id(owned)
            if stamped==identity and links2==1 and b.band(flags,0x410)==0 then remove_handle(owned) end
            k.CloseHandle(owned)
        end
        parents()
    end
    return id,cleanup
end

