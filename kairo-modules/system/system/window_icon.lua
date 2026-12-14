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
pcall(function()
    -- The IME expects client pixels, whereas all text fields use menu coordinates.
    local imm=ffi.load('imm32')
    ffi.cdef[[
        typedef struct { long x,y; } KairoPoint;
        typedef struct { long left,top,right,bottom; } KairoRect;
        typedef struct { DWORD style; KairoPoint pos; KairoRect area; } KairoComposition;
        typedef struct { DWORD index,style; KairoPoint pos; KairoRect area; } KairoCandidate;
        HWND ImmGetDefaultIMEWnd(HWND);
        HWND GetForegroundWindow(void);
        HWND FindWindowExW(HWND, HWND, const wchar_t*, const wchar_t*);
        BOOL GetWindowRect(HWND, KairoRect*);
        BOOL ClientToScreen(HWND, KairoPoint*);
        BOOL SetWindowPos(HWND, HWND, int, int, int, int, UINT);
    ]]
    local pid=ffi.C.GetCurrentProcessId()
    local owner=ffi.new('DWORD[1]')
    local comp,cand=ffi.new('KairoComposition'),ffi.new('KairoCandidate')
    local last,session
    -- Google Japanese Input may ignore IMM placement and put both popups
    -- at the client origin. Only follow an active composition owned by mpv.
    local user=ffi.C
    local function wide(name)
        local s=ffi.new('wchar_t[?]',#name+1)
        for i=1,#name do s[i-1]=name:byte(i) end
        return s
    end
    local composing=wide('MSCTFIME Composition')
    local suggestions=wide('GoogleJapaneseInputCandidateWindow')
    local origin,box,list=ffi.new('KairoPoint'),ffi.new('KairoRect'),ffi.new('KairoRect')
    local host,timer,popup,previous_x,previous_y
    local bridge
    local function native_position(hwnd,x,y,height)
        if bridge==nil then
            local ok,lib=pcall(function()
                local file=path('~~/kairo-modules/system/assets/kairo-menu.dll')
                if not file or not file:match('^%a:[/\\]') then return false end
                ffi.cdef[[int km_ime(HWND,int,int,int);]]
                local dll=ffi.load(file)
                return dll.km_ime and dll
            end)
            bridge=ok and lib or false
        end
        if bridge then bridge.km_ime(hwnd,x,y,height) end
    end
    local function visible(class,own)
        local win=nil
        repeat
            win=user.FindWindowExW(nil,win,class,nil)
            if win==nil then return end
            if user.IsWindowVisible(win)~=0 and (not own or
                (user.GetWindowThreadProcessId(win,owner)~=0 and owner[0]==pid)) then return win end
        until false
    end
    local function follow()
        if not host or user.GetForegroundWindow()~=host or not X.settings_search_edit then return end
        local win=visible(composing,true)
        if not win or user.GetWindowRect(win,box)==0 then popup=nil;return end
        origin.x,origin.y=0,0
        if user.ClientToScreen(host,origin)==0 then return end
        local x=origin.x+comp.pos.x
        local y=origin.y+comp.pos.y
        local function near(px,py,ax,ay)
            return math.abs(px-ax)<=16 and math.abs(py-ay)<=16
        end
        local stuck=near(box.left,box.top,origin.x,origin.y)
        if not stuck and not near(box.left,box.top,x,y) and (popup~=win or not near(box.left,box.top,previous_x,previous_y)) then return end
        local height=box.bottom-box.top
        local options=visible(suggestions,false)
        if options and user.GetWindowRect(options,list)~=0 then
            -- Never follow a candidate belonging to another application.
            local reset=near(list.left,list.top,origin.x,origin.y+height)
            if reset or near(list.left,list.top,box.left,box.bottom) then
                local dx=reset and list.left-origin.x or list.left-box.left
                local tx,ty=x+dx,y+height
                if ty+list.bottom-list.top>origin.y+X.osd_h then ty=y-(list.bottom-list.top) end
                if list.left~=tx or list.top~=ty then user.SetWindowPos(options,nil,tx,ty,0,0,21) end
            end
        end
        if box.left~=x or box.top~=y then user.SetWindowPos(win,nil,x,y,0,0,21) end
        popup,previous_x,previous_y=win,x,y
    end
    function X.position_ime(caret,y,h)
        if not X.osd_w or not X.osd_h then return end
        -- input-ime attaches asynchronously. The first paint can precede
        -- attachment, and an empty field may receive no further repaints.
        if session~=X.settings_search_session then
            session=X.settings_search_session
            local token=session
            local function reanchor()
                if not X.settings_search_edit or session~=token then return end
                local g=X.inline_setting and X.inline_setting.geometry or X.search_geometry
                if g then last=nil;X.position_ime(g.caret,g.y,g.h) end
            end
            mp.add_timeout(.04,reanchor)
            mp.add_timeout(.18,reanchor)
        end
        local id=tonumber((mp.get_property_native('window-id')))
        if not id or id<=0 then return end
        local hwnd=ffi.cast('HWND',id)
        local x=math.floor(caret*X.osd_w/W+.5)
        local top=math.floor((y+shift)*X.osd_h/H+.5)
        local bottom=math.ceil((y+shift+h)*X.osd_h/H)
        if last==hwnd and comp.pos.x==x and cand.area.top==top and cand.area.bottom==bottom then return end
        if ffi.C.GetWindowThreadProcessId(hwnd,owner)==0 or owner[0]~=pid then return end
        comp.style=2 -- CFS_POINT
        comp.pos.x,comp.pos.y=x,top+math.floor((bottom-top)*.2)
        cand.style=128 -- CFS_EXCLUDE
        cand.pos.x,cand.pos.y=x,bottom
        cand.area.left,cand.area.right=x,x+1
        cand.area.top,cand.area.bottom=top,bottom
        host=hwnd
        native_position(hwnd,x,comp.pos.y,bottom-top)
        if not timer then timer=mp.add_periodic_timer(.04,follow) end
        local win=imm.ImmGetDefaultIMEWnd(hwnd)
        if win==nil or ffi.C.GetWindowThreadProcessId(win,owner)==0 or owner[0]~=pid then return end
        -- mpv owns the input context on its window thread. Direct ImmSet calls
        -- on the Lua thread fail, so let that window process WM_IME_CONTROL.
        local a=ffi.C.SendMessageW(win,0x283,12,ffi.cast('intptr_t',ffi.cast('void*',comp)))
        local b=ffi.C.SendMessageW(win,0x283,8,ffi.cast('intptr_t',ffi.cast('void*',cand)))
        last=(a==0 and b==0) and hwnd or nil
    end
    function X.reset_ime_position()
        if bridge then bridge.km_ime(nil,0,0,0) end
        if timer then timer:kill();timer=nil end
        last,session,host,popup=nil,nil,nil,nil
    end
    if mp.register_event then mp.register_event('shutdown',X.reset_ime_position) end
end)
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
