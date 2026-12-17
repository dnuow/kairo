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

-- mpv owns mouse capture on its window thread. Relinquish it briefly, then
-- run the blocking OLE loop in a disposable process, never on a player thread.
if ffi.new and pcall(ffi.cdef,[[
    short __stdcall GetAsyncKeyState(int);
    DWORD __stdcall GetCurrentThreadId(void);
    BOOL __stdcall AttachThreadInput(DWORD,DWORD,BOOL);
    HWND __stdcall GetCapture(void);
    BOOL __stdcall ReleaseCapture(void);
    HANDLE __stdcall CreateFileMappingW(HANDLE,void*,DWORD,DWORD,DWORD,const wchar_t*);
    void* __stdcall MapViewOfFile(HANDLE,DWORD,DWORD,DWORD,size_t);
    BOOL __stdcall UnmapViewOfFile(const void*);
    BOOL __stdcall CloseHandle(HANDLE);
    DWORD __stdcall GetLastError(void);
]]) then
    local current_drag
    local function release_capture()
        local user=ffi.load('user32')
        local id=tonumber((mp.get_property_native('window-id')))
        if not id or id<=0 then return false end
        local hwnd=ffi.cast('HWND',id)
        local pid=ffi.new('DWORD[1]')
        local gui=user.GetWindowThreadProcessId(hwnd,pid)
        if gui==0 or pid[0]~=ffi.C.GetCurrentProcessId() then return false end
        local me=ffi.C.GetCurrentThreadId()
        if me~=gui and user.AttachThreadInput(me,gui,1)==0 then return false end
        local owner=user.GetCapture()
        local released=owner==nil or (owner==hwnd and user.ReleaseCapture()~=0)
        if me~=gui then user.AttachThreadInput(me,gui,0) end
        if not released then return false end
        -- The shell consumes mouse-up. Reset mpv now, before another press.
        mp.commandv('keyup','MBTN_LEFT')
        return user.GetAsyncKeyState(1)<0
    end
    local function finish(d,cancel)
        if current_drag~=d then return end
        current_drag=nil
        if d.timer then d.timer:kill() end
        if cancel then
            d.view[0]=0
            if d.job then mp.abort_async_command(d.job) end
        end
        ffi.C.UnmapViewOfFile(d.view)
        ffi.C.CloseHandle(d.map)
    end
    function X.cancel_file_drag()
        if X.export_drag then
            X.export_drag=nil;X.pressed_control=nil;dirty=true
            return true
        end
        local d=current_drag
        if not d then return false end
        -- Escape goes to mpv's window. Let OLE notify the target of cancellation,
        -- but do not let a frozen destination keep the worker alive.
        d.view[0]=0
        if d.timer then d.timer:kill() end
        d.timer=mp.add_timeout(.25,function() finish(d,true) end)
        return true
    end
    mp.register_event('shutdown',function()
        if current_drag then finish(current_drag,true) end
    end)
    local function copy_drag(files)
        local helper=path('~~/kairo-modules/system/assets/kairo-drag.exe')
        local info=utils.file_info(helper)
        if not info or not info.is_file or not mp.command_native_async or not mp.abort_async_command then return false end
        if not release_capture() then return end
        if current_drag then finish(current_drag,true) end
        -- Windows mpv has no subprocess stdin. Share UTF-16 paths in memory
        -- so they never go into a command line, debug environment log or file.
        local list=table.concat(files,'\0')..'\0'
        local n=ffi.C.MultiByteToWideChar(65001,8,list,#list,nil,0)
        if n<=0 or n>1024*1024 then return false end
        local pid=ffi.C.GetCurrentProcessId()
        local name=string.format('Local\\KairoDrag-%d-%.0f',pid,mp.get_time()*1000000)
        local size=8+n*2
        local map=ffi.C.CreateFileMappingW(ffi.cast('HANDLE',-1),nil,4,0,size,to_wide(name))
        if map==nil then return false end
        if ffi.C.GetLastError()==183 then ffi.C.CloseHandle(map);return false end
        local view=ffi.C.MapViewOfFile(map,2,0,0,size)
        if view==nil then ffi.C.CloseHandle(map);return false end
        local header=ffi.cast('DWORD*',view)
        header[0],header[1]=pid,n
        local count=ffi.C.MultiByteToWideChar(65001,8,list,#list,ffi.cast('wchar_t*',header+2),n)
        if count~=n then ffi.C.UnmapViewOfFile(view);ffi.C.CloseHandle(map);return false end
        local d={map=map,view=header}
        current_drag=d
        d.timer=mp.add_timeout(60,function() finish(d,true) end)
        local ok,job=pcall(mp.command_native_async,{name='subprocess',playback_only=false,
            args={helper,name}},function(success,r)
            if current_drag~=d then return end
            finish(d,false)
            if not success or not r or r.status~=0 then
                toast(r and r.status==2 and 'Drag requires local files available on disk'
                    or 'Windows could not start the file drag')
            end
        end)
        if not ok or not job then finish(d,false);return false end
        if current_drag==d then d.job=job end
        return true
    end
    local function local_file(p)
        if type(p)~='string' or p=='' or p:find('%z') or p:find('://',1,true) then return end
        if X.watch_is_transient and X.watch_is_transient(p) then return end
        if X.library and X.library.server_media and X.library.server_media[p] then return end
        local name=absolute(p):gsub('/','\\')
        if name:match('^%a:\\') and not name:find(':',3,true) then return name end
    end
    function X.arm_file_drag(b,p)
        if b.export_valid and not b.export_valid() then return false end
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
        if album and #album>4096 then toast('Too many files to drag');return end
        local files={}
        for _,p in ipairs(album or {d.file}) do
            local name=local_file(p)
            if not name then toast('Drag requires local files available on disk');return end
            files[#files+1]=name
        end
        if copy_drag(files)==false then toast('Windows could not start the file drag') end
    end
    function X.update_export_drag(p)
        local d=X.export_drag
        if d.mode~=mode or d.button.export_valid and not d.button.export_valid() then X.export_drag=nil;return end
        if not p or not p.x or not p.y or (p.hover~=false and math.abs(p.x-d.x)<6 and math.abs(p.y-d.y)<6) then return end
        X.export_drag=nil;X.pressed_control=nil
        if not pcall(export,d) then toast('Windows could not start the file drag') end
        hover_id=nil;dirty=true;X.wake()
    end
end
