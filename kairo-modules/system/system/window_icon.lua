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

-- Remember the outer window in desktop coordinates, including negative
-- origins on secondary displays. Never sample the fullscreen or tray bounds.
if mp.add_periodic_timer and ffi.new then
    local ready=pcall(ffi.cdef,[[
        typedef struct { long left,top,right,bottom; } KairoWindowRect;
        typedef struct { DWORD size; KairoWindowRect monitor,work; DWORD flags; } KairoMonitorInfo;
        BOOL __stdcall GetWindowRect(HWND,KairoWindowRect*);
        BOOL __stdcall IsZoomed(HWND);
        BOOL __stdcall IsIconic(HWND);
        void* __stdcall MonitorFromRect(const KairoWindowRect*,DWORD);
        BOOL __stdcall GetMonitorInfoW(void*,KairoMonitorInfo*);
        BOOL __stdcall SetWindowPos(HWND,HWND,int,int,int,int,UINT);
    ]])
    if ready then
        local user=ffi.load('user32')
        local file=path('~~/kairo-window.json')
        local saved=read(file)
        local last,initialized
        local rect=ffi.new('KairoWindowRect')
        local pid=ffi.new('DWORD[1]')
        local function restore(hwnd)
            if gp('geometry','')~='' then return end
            local x,y,w,h=saved.x,saved.y,saved.w,saved.h
            for _,key in ipairs({'x','y','w','h'}) do
                local v=saved[key]
                if type(v)~='number' or math.abs(v)>100000 or v~=math.floor(v) then return end
            end
            if w<100 or h<60 then return end
            rect.left,rect.top,rect.right,rect.bottom=x,y,x+w,y+h
            local monitor=user.MonitorFromRect(rect,2)
            local info=ffi.new('KairoMonitorInfo')
            info.size=ffi.sizeof(info)
            if monitor==nil or user.GetMonitorInfoW(monitor,info)==0 then return end
            local area=info.work
            w,h=math.min(w,area.right-area.left),math.min(h,area.bottom-area.top)
            x,y=clamp(x,area.left,area.right-w),clamp(y,area.top,area.bottom-h)
            -- Preserve focus and Z order.
            user.SetWindowPos(hwnd,nil,x,y,w,h,0x14)
        end
        local function sample(closing)
            local id=tonumber((mp.get_property_native('window-id')))
            if not id or id<=0 or gn('wid',-1)>=0 then return end
            local hwnd=ffi.cast('HWND',id)
            user.GetWindowThreadProcessId(hwnd,pid)
            if pid[0]~=ffi.C.GetCurrentProcessId() or user.IsWindowVisible(hwnd)==0 then return end
            if gb('fullscreen',false) or user.IsZoomed(hwnd)~=0 or user.IsIconic(hwnd)~=0 then
                initialized=true
                return
            end
            if not initialized then
                if closing then return end
                initialized=true
                restore(hwnd)
            end
            if user.GetWindowRect(hwnd,rect)==0 then return end
            local x,y=rect.left,rect.top
            local w,h=rect.right-x,rect.bottom-y
            if w>=100 and h>=60 and (not last or last.x~=x or last.y~=y or last.w~=w or last.h~=h) then
                last={x=x,y=y,w=w,h=h}
            end
        end
        mp.add_timeout(.08,function() sample(false) end)
        mp.add_periodic_timer(.75,function() sample(false) end)
        mp.register_event('shutdown',function()
            sample(true)
            if last then write(file,last) end
        end)
    end
end

-- Use the shell's native file data object. Load OLE only on a real drag.
if ffi.new and pcall(ffi.cdef,[[
    int __stdcall OleInitialize(void*);
    void __stdcall OleUninitialize(void);
    void __stdcall CoTaskMemFree(void*);
    int __stdcall CLSIDFromString(const wchar_t*,void*);
    void* __stdcall ILCreateFromPathW(const wchar_t*);
    int __stdcall SHCreateShellItemArrayFromIDLists(unsigned,void**,void**);
    int __stdcall SHDoDragDrop(void*,void*,void*,unsigned,unsigned*);
    short __stdcall GetAsyncKeyState(int);
    typedef unsigned (__stdcall *kairo_release_fn)(void*);
    typedef int (__stdcall *kairo_bind_fn)(void*,void*,const void*,const void*,void**);
]]) then
    local function method(obj,index,kind)
        return ffi.cast(kind,ffi.cast('void***',obj)[0][index])
    end
    local function with_files(files,consume)
        local shell,ole=ffi.load('shell32'),ffi.load('ole32')
        local paths=ffi.new('void*[?]',#files)
        local items,data=ffi.new('void*[1]'),ffi.new('void*[1]')
        local function guid(s)
            local g=ffi.new('uint32_t[4]')
            assert(ole.CLSIDFromString(to_wide(s),g)==0)
            return g
        end
        if ole.OleInitialize(nil)<0 then return false end
        local success,result=pcall(function()
            for i,file in ipairs(files) do
                paths[i-1]=shell.ILCreateFromPathW(assert(to_wide(file)))
                if paths[i-1]==nil then return false end
            end
            if shell.SHCreateShellItemArrayFromIDLists(#files,paths,items)<0 then return false end
            -- IShellItemArray::BindToHandler(BHID_DataObject, IID_IDataObject)
            local bind=method(items[0],3,'kairo_bind_fn')
            if bind(items[0],nil,guid('{B8C0BD9F-ED24-455C-83E6-D5390C4FE8C4}'),
                guid('{0000010E-0000-0000-C000-000000000046}'),data)<0 then return false end
            return consume(shell,data[0])
        end)
        if data[0]~=nil then method(data[0],2,'kairo_release_fn')(data[0]) end
        if items[0]~=nil then method(items[0],2,'kairo_release_fn')(items[0]) end
        for i=0,#files-1 do ole.CoTaskMemFree(paths[i]) end
        ole.OleUninitialize()
        return success and result
    end
    local function copy_drag(shell,data)
        if ffi.load('user32').GetAsyncKeyState(1)>=0 then return true end
        return shell.SHDoDragDrop(nil,data,nil,1,ffi.new('unsigned[1]'))>=0
    end
    local function local_file(p)
        if type(p)~='string' or p=='' or p:find('%z') or p:find('://',1,true) then return end
        if X.watch_is_transient and X.watch_is_transient(p) then return end
        if X.library and X.library.server_media and X.library.server_media[p] then return end
        local name=absolute(p):gsub('/','\\')
        if name:match('^%a:\\') and not name:find(':',3,true) then return name end
    end
    function X.arm_file_drag(b,p)
        local row=b.library_row
        local album=row and row.art_key and row.art_key:match('^album:') and row.members
        local queued=b.export_index and gp('playlist/'..b.export_index..'/filename','')
        local file=local_file(queued or b.export_path or b.export_album or (row and row.path))
        if not file and not (album and #album>0) then return false end
        X.export_drag={button=b,mode=mode,x=p.x,y=p.y,file=file,album=album}
        return true
    end
    local function export(d)
        local album=d.album
        if d.button.export_album then
            local rec=X.library_album_for_track(absolute(d.button.export_album))
            if not rec or not rec.members or #rec.members==0 then
                toast('Open the album in Library before dragging it');return
            end
            album=rec.members
        end
        local files={}
        for _,p in ipairs(album or {d.file}) do
            local name=local_file(p)
            local info=name and utils.file_info(name)
            if not info or not info.is_file then toast('Drag requires local files available on disk');return end
            files[#files+1]=name
        end
        if not with_files(files,copy_drag) then toast('Windows could not start the file drag') end
    end
    function X.update_export_drag(p)
        local d=X.export_drag
        if d.mode~=mode then X.export_drag=nil;return end
        if not p or not p.x or not p.y or (p.hover~=false and math.abs(p.x-d.x)<6 and math.abs(p.y-d.y)<6) then return end
        X.export_drag=nil;X.pressed_control=nil
        if not pcall(export,d) then toast('Windows could not start the file drag') end
        hover_id=nil;dirty=true;X.wake()
    end
end
