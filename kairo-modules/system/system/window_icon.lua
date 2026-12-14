if package.config:sub(1,1)~='\\' then return end
local ok,ffi=pcall(require,'ffi')
if not ok then return end
pcall(ffi.cdef,[[
    typedef void* HWND;
    typedef void* HINSTANCE;
    typedef void* HANDLE;
    typedef int BOOL;
    typedef unsigned int UINT;
    typedef unsigned long DWORD;
    typedef intptr_t LPARAM;
    typedef uintptr_t WPARAM;
    typedef intptr_t LRESULT;
    typedef intptr_t LONG_PTR;
    typedef BOOL (__stdcall *WNDENUMPROC)(HWND, LPARAM);
    DWORD GetCurrentProcessId(void);
    DWORD GetWindowThreadProcessId(HWND hWnd, DWORD* lpdwProcessId);
    BOOL EnumWindows(WNDENUMPROC lpEnumFunc, LPARAM lParam);
    BOOL IsWindowVisible(HWND hWnd);
    HANDLE LoadImageW(HINSTANCE hInst, const wchar_t* name, UINT type, int cx, int cy, UINT fuLoad);
    LRESULT SendMessageW(HWND hWnd, UINT Msg, WPARAM wParam, LPARAM lParam);
    LONG_PTR SetClassLongPtrW(HWND hWnd, int nIndex, LONG_PTR dwNewLong);
    int MultiByteToWideChar(UINT CodePage, DWORD dwFlags, const char* lpMultiByteStr, int cbMultiByte, wchar_t* lpWideCharStr, int cchWideChar);
]])
-- Windows locates Japanese composition and candidates relative to the
-- focused client. Keep its origin on the caret, including horizontal scroll.
local bridge,last,cx,cy,ch,cw,cbg,cfg
function X.reset_ime_position()
    if bridge and last then bridge.km_ime_field(nil,0,0,0,0,0,0) end
    last=nil;X.native_text_focus=nil
end
if mp.register_event then mp.register_event('shutdown',X.reset_ime_position) end
function X.position_ime(caret,y,h,remaining)
    if not X.osd_w or not X.osd_h or bridge==false then return end
    local id=tonumber((mp.get_property_native('window-id')))
    if not id or id<=0 then return end
    if not bridge then
        local ok,lib=pcall(function()
            local file=path('~~/kairo-modules/system/assets/kairo-menu.dll')
            if not file or not file:match('^%a:[/\\]') then return false end
            ffi.cdef[[int km_ime_field(HWND,int,int,int,int,int,int);]]
            local dll=ffi.load(file)
            return dll.km_ime_field and dll
        end)
        bridge=ok and lib or false
        if not bridge then return end
    end
    local x=math.floor(caret*X.osd_w/W+.5)
    -- A single-line EDIT paints from the top, even in tall modal fields.
    local line=math.min(20,h-10)
    local top=math.floor((y+shift+(h-line)/2)*X.osd_h/H+.5)
    local height=math.max(1,math.ceil(line*X.osd_h/H))
    local width=math.max(1,math.floor(remaining*X.osd_w/W)-2)
    local bg,fg=tonumber(rgb(C.deep),16),tonumber(rgb(C.pearl),16)
    if last==id and cx==x and cy==top and ch==height and cw==width and cbg==bg and cfg==fg then return end
    if bridge.km_ime_field(ffi.cast('HWND',id),x,top,height,width,bg,fg)~=0 then
        last,cx,cy,ch,cw,cbg,cfg=id,x,top,height,width,bg,fg
        X.native_text_focus=true
    end
end
local function to_wide(s)
    local n=ffi.C.MultiByteToWideChar(65001,0,s,-1,nil,0)
    if n<=0 then return nil end
    local buf=ffi.new('wchar_t[?]',n)
    ffi.C.MultiByteToWideChar(65001,0,s,-1,buf,n)
    return buf
end
local icon_big,icon_small,applied
local function apply_window_icon()
    if applied then return true end
    local ico=path('~~/kairo.ico')
    if not ico or not utils.file_info(ico) then return false end
    local wico=to_wide(ico)
    if not wico then return false end
    if not icon_big then icon_big=ffi.C.LoadImageW(nil,wico,1,48,48,0x0010) end
    if not icon_small then icon_small=ffi.C.LoadImageW(nil,wico,1,16,16,0x0010) end
    if icon_big==nil and icon_small==nil then return false end
    local pid=ffi.C.GetCurrentProcessId()
    local out_pid=ffi.new('DWORD[1]')
    local found=false
    local cb=ffi.cast('WNDENUMPROC',function(hwnd)
        out_pid[0]=0
        ffi.C.GetWindowThreadProcessId(hwnd,out_pid)
        if out_pid[0]==pid and ffi.C.IsWindowVisible(hwnd)~=0 then
            if icon_small~=nil then
                ffi.C.SendMessageW(hwnd,0x0080,0,ffi.cast('intptr_t',icon_small))
                ffi.C.SetClassLongPtrW(hwnd,-34,ffi.cast('intptr_t',icon_small))
            end
            if icon_big~=nil then
                ffi.C.SendMessageW(hwnd,0x0080,1,ffi.cast('intptr_t',icon_big))
                ffi.C.SetClassLongPtrW(hwnd,-14,ffi.cast('intptr_t',icon_big))
            end
            found=true
        end
        return 1
    end)
    pcall(ffi.C.EnumWindows,cb,0)
    cb:free()
    if found then applied=true end
    return found
end
mp.add_timeout(.15,function()
    if not apply_window_icon() then
        mp.add_timeout(.8,function()
            if not apply_window_icon() then mp.add_timeout(1.8,apply_window_icon) end
        end)
    end
end)
