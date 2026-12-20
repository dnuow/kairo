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
        -- With an immediate window the HWND is already available. Restore
        -- its bounds before laying out Home, keeping the late-window retry.
        if gp('force-window','')=='immediate' then sample(false) end
        if not initialized then mp.add_timeout(.08,function() sample(false) end) end
        mp.add_periodic_timer(.75,function() sample(false) end)
        mp.register_event('shutdown',function()
            sample(true)
            if last and (last.x~=saved.x or last.y~=saved.y or last.w~=saved.w or last.h~=saved.h) then
                write(file,last)
            end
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
    local current_drag,pending_temp,ready_temp,release_temp,shutdown_temp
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
        if d.prepared and release_temp then release_temp(d.prepared) end
    end
    function X.cancel_file_drag()
        if X.export_drag then
            X.export_drag=nil;X.pressed_control=nil;dirty=true
            return true
        end
        local d=current_drag
        if not d then return X.cancel_web_download and X.cancel_web_download() or false end
        -- Escape goes to mpv's window. Let OLE notify the target of cancellation,
        -- but do not let a frozen destination keep the worker alive.
        d.view[0]=0
        if d.timer then d.timer:kill() end
        d.timer=mp.add_timeout(.25,function() finish(d,true) end)
        return true
    end
    mp.register_event('shutdown',function()
        if current_drag then finish(current_drag,true) end
        if shutdown_temp then shutdown_temp() end
    end)
    local function copy_drag(files,prepared)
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
        local d={map=map,view=header,prepared=prepared}
        if prepared then prepared.in_drag=true end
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
    -- Web rows drag only completed prepared files; a web URL is never a drag payload.
    local tracking={si=true,feature=true,t=true,start=true,utm_source=true,utm_medium=true,
        utm_campaign=true,utm_content=true,utm_term=true}
    local deny_zone={localhost=true,localdomain=true,['local']=true,internal=true,lan=true,
        home=true,example=true,test=true,invalid=true,onion=true}
    local private_words={api=true,rest=true,tokens=true,auth=true,login=true,private=true,
        signed=true,invite=true,me=true,account=true,session=true}
    local function parse_query(q,extra)
        local out={}
        if q==nil then return out end
        if q=='' then return end
        for pair in (q..'&'):gmatch('(.-)&') do
            local k,v=pair:match('^([a-z_]+)=([A-Za-z0-9_+%.%-]+)$')
            if not k or out[k] or not (tracking[k] or extra and extra[k]) then return end
            out[k]=v
        end
        return out
    end
    local function web_link(p)
        if type(p)~='string' then return end
        p=p:gsub('^ytdl://','')
        if X.media_server_is_uri and X.media_server_is_uri(p) or X.watch_is_transient and X.watch_is_transient(p)
            or X.library and X.library.server_media and X.library.server_media[p] then return end
        if #p>1024 or p:find('[%s%c#%%]') then return end
        local h,tail=p:match('^https://([A-Za-z0-9.-]+)(.*)$')
        if not h then return end
        h=h:lower()
        local zone=h:match('%.([a-z][a-z0-9%-]+)$')
        local tunneled={'nip.io','sslip.io','xip.io','localtest.me','lvh.me'}
        for _,d in ipairs(tunneled) do if h==d or h:sub(-#d-1)=='.'..d then return end end
        if h:match('^localhost%.') or not zone or deny_zone[zone] or #h>253 or h:sub(-10)=='.home.arpa'
            or h:find('..',1,true) or h:sub(1,1)=='.' or h:sub(-1)=='.'
            or h=='googlevideo.com' or h:match('%.googlevideo%.com$') or h=='cloudfront.net' or h:match('%.cloudfront%.net$')
            or h=='sndcdn.com' or h:match('%.sndcdn%.com$') or h=='blob.core.windows.net' or h:match('%.blob%.core%.windows%.net$') then return end
        for label in h:gmatch('[^.]+') do if #label>63 or label:sub(1,1)=='-' or label:sub(-1)=='-' then return end end
        local q
        local path_=tail
        if tail:find('?',1,true) then path_,q=tail:match('^([^?]*)%?(.*)$') end
        if path_~='' and path_:sub(1,1)~='/' then return end
        if path_:find('//',1,true) or path_:find('[^/A-Za-z0-9_.~%-]') then return end
        for segment in path_:gmatch('[^/]+') do
            local s=segment:lower()
            if #segment>128 or s=='.' or s=='..' or private_words[s] or s:match('^s%-[a-z0-9]+$') then return end
        end
        if path_:lower():match('%.m3u8$') or path_:lower():match('%.mpd$') then return end

        local y=h=='youtube.com' or h=='www.youtube.com' or h=='m.youtube.com' or h=='music.youtube.com'
        if y or h=='youtu.be' then
            local params=parse_query(q,{v=true,list=true,index=true,pp=true})
            local id
            if not params then return end
            if y and path_=='/watch' then id=params.v
            elseif not params.v then
                if h=='youtu.be' then id=path_:match('^/([A-Za-z0-9_%-]+)/?$')
                else id=path_:match('^/shorts/([A-Za-z0-9_%-]+)/?$') or path_:match('^/live/([A-Za-z0-9_%-]+)/?$') end
            end
            if id and #id==11 and id:match('^[A-Za-z0-9_%-]+$') then return 'https://www.youtube.com/watch?v='..id,'YouTube' end
            return
        end
        if not parse_query(q) then return end
        if h=='soundcloud.com' or h=='www.soundcloud.com' then
            local artist,track=path_:match('^/([A-Za-z0-9_%-]+)/([A-Za-z0-9_%-]+)/?$')
            local skip={discover=true,search=true,charts=true,you=true,upload=true,settings=true,
                messages=true,pages=true,terms=true,privacy=true,signup=true,stream=true,
                popular=true,stations=true,artists=true}
            local tabs={sets=true,tracks=true,likes=true,reposts=true,albums=true}
            if not artist or #artist>80 or skip[artist:lower()] or tabs[track:lower()] then return end
            return 'https://soundcloud.com/'..artist..'/'..track,'SoundCloud'
        end
        if h=='vimeo.com' or h=='www.vimeo.com' or h=='player.vimeo.com' then
            local id=(h=='player.vimeo.com' and path_:match('^/video/(%d+)/?$')) or path_:match('^/(%d+)/?$')
            if id then return 'https://vimeo.com/'..id,'Vimeo' end
            return
        end
        local bandcamp=h:match('^[a-z0-9%-]+%.bandcamp%.com$')
        local twitch=h=='twitch.tv' or h=='www.twitch.tv' or h=='clips.twitch.tv'
        local provider=bandcamp and 'Bandcamp' or twitch and 'Twitch' or 'Web media'
        -- Drop nonessential tracking queries from every provider. Unknown/auth
        -- query keys, URL credentials and internal endpoints were rejected above.
        return 'https://'..h..path_,provider
    end
    X.web_file_drag_key=web_link
    local saved_extensions={wav=true,aif=true,aiff=true,aifc=true,flac=true,mp3=true,m4a=true,
        ogg=true,opus=true,aac=true,wma=true,alac=true,ape=true,mp2=true,
        mp4=true,mkv=true,webm=true,mov=true,m4v=true,avi=true,ts=true,mpg=true,mpeg=true}
    local function language(ja,en)
        if prefs and prefs.language=='Português' and X.pt_text then return X.pt_text(en) end
        return X.language_text and X.language_text(ja,en) or en
    end
    local function evidence(original)
        local raw=type(original)=='string' and original:gsub('^ytdl://','')
        return raw and X.online and X.online.metadata and X.online.metadata[raw]
    end
    local function known_private(original)
        local meta=evidence(original)
        return type(meta)=='table' and meta.public_drag_denied==true
    end
    local cdn_suffixes={'googlevideo.com','sndcdn.com','cloudfront.net','akamaized.net',
        'akamaihd.net','fastly.net','amazonaws.com','storage.googleapis.com','googleusercontent.com',
        'blob.core.windows.net','on.soundcloud.com','streamableusercontent.com'}
    local stream_names={stream=true,live_stream=true,manifest=true,playlist=true,hls=true,dash=true,
        chunklist=true,segment=true,download=true,videoplayback=true,master=true}
    local function copy_link(url,link)
        if known_private(url) then return end
        local host,tail=link:match('^https://([^/]+)(.*)$')
        if not host or host:match('^cdn[0-9%-]*%.') or host:match('^media[0-9%-]*%.')
            or host:match('^stream[0-9%-]*%.') or host:match('^download[0-9%-]*%.') then return end
        for _,domain in ipairs(cdn_suffixes) do
            if host==domain or host:sub(-#domain-1)=='.'..domain then return end
        end
        local route=tail:match('^[^?]*'):lower():gsub('/+$','')
        local last=route:match('([^/]+)$') or ''
        local ext=last:match('%.([a-z0-9]+)$')
        if stream_names[last] or ext and (saved_extensions[ext] or ext=='m3u8' or ext=='mpd'
            or ext=='m3u' or ext=='flv' or ext=='m4s' or ext=='aac' or ext=='asf') then return end
        return link
    end
    -- Use the tools beside this mpv. No PATH fallback, playback options or browser state.
    ffi.cdef[[
        long __stdcall CoCreateGuid(void*);
        DWORD __stdcall GetModuleFileNameW(void*,wchar_t*,DWORD);
        DWORD __stdcall GetFileAttributesW(const wchar_t*);
        BOOL __stdcall CreateDirectoryW(const wchar_t*,void*);
        BOOL __stdcall RemoveDirectoryW(const wchar_t*);
        BOOL __stdcall DeleteFileW(const wchar_t*);
    ]]
    local kernel=ffi.load('kernel32')
    -- The bundled single-file launcher spawns a child. Start suspended so
    -- Cancel and player shutdown own the entire process tree from the start.
    ffi.cdef[[
        typedef struct { DWORD cb; void *reserved,*desktop,*title;
            DWORD x,y,w,h,cols,rows,fill,flags; unsigned short show,pad;
            void *reserved2; HANDLE input,output,err; void *attrs; } KairoStart;
        typedef struct { HANDLE process,thread; DWORD pid,tid; } KairoProcess;
        typedef struct { int64_t user,job; DWORD flags; size_t minws,maxws;
            DWORD active; size_t affinity; DWORD priority,schedule;
            uint64_t counters[6]; size_t memory[4]; } KairoLimits;
        typedef struct { DWORD len; void *descriptor; BOOL inherit; } KairoSecurity;
        HANDLE __stdcall CreateJobObjectW(void*,const wchar_t*);
        BOOL __stdcall SetInformationJobObject(HANDLE,int,void*,DWORD);
        BOOL __stdcall AssignProcessToJobObject(HANDLE,HANDLE);
        BOOL __stdcall InitializeProcThreadAttributeList(void*,DWORD,DWORD,size_t*);
        BOOL __stdcall UpdateProcThreadAttribute(void*,DWORD,size_t,void*,size_t,void*,void*);
        void __stdcall DeleteProcThreadAttributeList(void*);
        BOOL __stdcall CreateProcessW(const wchar_t*,wchar_t*,void*,void*,BOOL,DWORD,void*,const wchar_t*,KairoStart*,KairoProcess*);
        DWORD __stdcall ResumeThread(HANDLE);
        BOOL __stdcall TerminateProcess(HANDLE,UINT);
        BOOL __stdcall GetExitCodeProcess(HANDLE,DWORD*);
        DWORD __stdcall WaitForSingleObject(HANDLE,DWORD);
        DWORD __stdcall SetFilePointer(HANDLE,long,long*,DWORD);
        BOOL __stdcall ReadFile(HANDLE,void*,DWORD,DWORD*,void*);
        void *__stdcall CreateFileW(const uint16_t*,uint32_t,uint32_t,void*,uint32_t,uint32_t,void*);
        int __stdcall WideCharToMultiByte(unsigned,int,const uint16_t*,int,char*,int,const char*,int*);
    ]]
    local function launch_tree(dir,args,done)
        local handles={}
        local function close()
            for _,h in ipairs(handles) do kernel.CloseHandle(h) end
            handles={}
        end
        local function keep(h)
            if h==nil or h==ffi.cast('HANDLE',-1) then close();return end
            handles[#handles+1]=h
            return h
        end
        local line={}
        for i,arg in ipairs(args) do
            if arg:find('["%c]') or arg:sub(-1)=='\\' then return end
            line[i]='"'..arg..'"'
        end
        local job=keep(kernel.CreateJobObjectW(nil,nil))
        if not job then return end
        local limits=ffi.new('KairoLimits')
        limits.flags=0x2000 -- JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        if kernel.SetInformationJobObject(job,9,limits,ffi.sizeof(limits))==0 then close();return end
        local sa=ffi.new('KairoSecurity');sa.len=ffi.sizeof(sa);sa.inherit=1
        local function open(name,access,create,flags)
            local wide=to_wide(name)
            return keep(kernel.CreateFileW(ffi.cast('uint16_t*',wide),access,3,sa,create,flags,nil))
        end
        local input=open('NUL',0x80000000,3,0)
        if not input then return end
        local out=open(dir..'\\out.tmp',0xc0000000,1,0x04000100)
        if not out then return end
        local err=open(dir..'\\err.tmp',0xc0000000,1,0x04000100)
        if not err then return end
        local list=ffi.new('HANDLE[3]',{input,out,err})
        local size=ffi.new('size_t[1]')
        kernel.InitializeProcThreadAttributeList(nil,1,0,size)
        local attrs=ffi.new('uint8_t[?]',size[0])
        if kernel.InitializeProcThreadAttributeList(attrs,1,0,size)==0 then close();return end
        local si,pi=ffi.new('KairoStart'),ffi.new('KairoProcess')
        si.cb=ffi.sizeof(si);si.flags=256
        si.input=input;si.output=out;si.err=err;si.attrs=attrs
        -- Inherit only these three temporary handles, never mpv's own files.
        local ok=kernel.UpdateProcThreadAttribute(attrs,0,0x20002,list,ffi.sizeof(list),nil,nil)~=0
            and kernel.CreateProcessW(to_wide(args[1]),to_wide(table.concat(line,' ')),nil,nil,1,
                0x08080004,nil,to_wide(dir),si,pi)~=0
        kernel.DeleteProcThreadAttributeList(attrs)
        if not ok then close();return end
        keep(pi.process);keep(pi.thread)
        if kernel.AssignProcessToJobObject(job,pi.process)==0 or kernel.ResumeThread(pi.thread)==4294967295 then
            kernel.TerminateProcess(pi.process,1);close();return
        end
        local function read(h)
            local n,buf=ffi.new('DWORD[1]'),ffi.new('char[32768]')
            kernel.SetFilePointer(h,0,nil,0)
            if kernel.ReadFile(h,buf,32768,n,nil)==0 then return '' end
            return ffi.string(buf,n[0])
        end
        local timer
        local function stop() timer:kill();close() end
        timer=mp.add_periodic_timer(.1,function()
            if #handles==0 or kernel.WaitForSingleObject(pi.process,0)==258 then return end
            local status=ffi.new('DWORD[1]',1)
            kernel.GetExitCodeProcess(pi.process,status)
            local res={status=status[0],stdout=read(out),stderr=read(err)}
            stop();done(res)
        end)
        return stop
    end
    local function runtime_dir()
        local wide=ffi.new('wchar_t[?]',32768)
        local n=kernel.GetModuleFileNameW(nil,wide,32768)
        if n==0 or n>=32768 then return end
        local bytes=ffi.new('char[?]',n*4)
        local len=kernel.WideCharToMultiByte(65001,0,ffi.cast('uint16_t*',wide),n,bytes,n*4,nil,nil)
        if len>0 then return ffi.string(bytes,len):match('^(.*)\\[^\\]+$') end
    end
    local bit=require('bit')
    local bin=runtime_dir()
    local function origin(url)
        if type(url)~='string' or not url:find('https://',1,true) then return end
        local link,provider=web_link(url)
        if not link or known_private(url) or known_private(link) then return end
        if provider=='YouTube' or provider=='SoundCloud' then return link,provider end
        -- Keep the existing direct-file eligibility restrictions.
        if link~=url or #url>800 or url:find('[?@#%%\\%c%s]') then return end
        local host,route=url:match('^https://([a-z0-9.%-]+)/(.+)$')
        if not host or not ({wav=true,mp4=true,m4a=true})[route:match('%.([a-z0-9]+)$')] then return end
        local first=host:match('^([a-z0-9-]+)%.') or ''
        for _,word in ipairs({'cdn','media','stream','api','player'}) do
            if first:match('^'..word..'[%d%-]*$') then return end
        end
        for _,d in ipairs({'youtube.com','youtube-nocookie.com','youtu.be','soundcloud.com','vimeo.com','twitch.tv',
            'bandcamp.com','googlevideo.com','sndcdn.com','cloudfront.net','gvt1.com','blob.core.windows.net'}) do
            if host==d or host:sub(-#d-1)=='.'..d then return end
        end
        return link,provider
    end
    local function directory(dir)
        local attr=kernel.GetFileAttributesW(to_wide(dir))
        return attr~=4294967295 and bit.band(attr,1040)==16
    end
    local owned={}
    local function root_dir(create)
        local base=os.getenv('LOCALAPPDATA')
        if not base or not base:match('^%a:\\') or #base>145 then return end
        local temp=base..'\\Temp'
        if not directory(temp) then return end
        local root=temp..'\\KAIRO-WebDrag'
        if create then kernel.CreateDirectoryW(to_wide(root),nil) end
        if directory(root) then return root end
    end
    local function fresh_dir()
        local root=root_dir(true)
        if not root then return end
        local guid=ffi.new('uint8_t[16]')
        if ffi.load('ole32').CoCreateGuid(guid)~=0 then return end
        local hex={}
        for i=0,15 do hex[#hex+1]=string.format('%02x',guid[i]) end
        local dir=root..'\\export-'..table.concat(hex)
        if kernel.CreateDirectoryW(to_wide(dir),nil)~=0 then owned[dir]=true;return dir end
    end
    local function cleanup(dir)
        local root=root_dir(false)
        if not root or not directory(dir) or dir:sub(1,#root+1)~=root..'\\' then return end
        for _,name in ipairs(utils.readdir(dir,'files') or {}) do
            if name:match('^Media%.[%w_.%-]+$') or name=='out.tmp' or name=='err.tmp' then
                kernel.DeleteFileW(to_wide(dir..'\\'..name))
            end
        end
        if kernel.RemoveDirectoryW(to_wide(dir))~=0 then owned[dir]=nil end
    end
    -- Sweep only stale GUID folders in our own spool after a crash.
    mp.add_timeout(12,function()
        local root=root_dir(false)
        if not root then return end
        for _,name in ipairs(utils.readdir(root,'dirs') or {}) do
            if #name==39 and name:match('^export%-%x+$') then
                local dir=root..'\\'..name
                local f=directory(dir) and utils.file_info(dir)
                if f and f.mtime and os.time()-f.mtime>1200 then cleanup(dir) end
            end
        end
    end)
    local function retire(slot)
        if not slot or slot.retired then return end
        slot.retired=true
        if pending_temp==slot then pending_temp=nil end
        if ready_temp==slot then ready_temp=nil end
        if slot.timer then slot.timer:kill() end
        if slot.stop then slot.stop();slot.stop=nil end
        if not slot.in_drag then
            mp.add_timeout(slot.used and 5 or 1,function() cleanup(slot.dir) end)
        end
        dirty=true
    end
    release_temp=function(slot)
        slot.in_drag=false;slot.used=true
        if slot.retired then mp.add_timeout(5,function() cleanup(slot.dir) end) end
    end
    shutdown_temp=function()
        if pending_temp then retire(pending_temp) end
        for dir in pairs(owned) do cleanup(dir) end
    end
    -- Errors are classified locally. Never display raw downloader output.
    local function failure(stderr)
        local msg=(stderr or ''):lower()
        if msg:find('http error 403') then return language('ダウンロードが拒否されました（403）','Source refused the download (HTTP 403).') end
        if msg:find('http error 404') then return language('メディアが見つかりません（404）','Media was not found (HTTP 404).') end
        if msg:find('http error 429') then return language('リクエストが多すぎます（429）。後でもう一度お試しください','Source rate limit reached (HTTP 429). Try later.') end
        if msg:find('timed out') then return language('ダウンロードがタイムアウトしました','Download timed out.') end
        if msg:find('no space') then return language('空き容量が足りません','Not enough disk space for this download.') end
        if msg:find('permission denied') then return language('一時フォルダーに書き込めません','Cannot write to the temporary folder.') end
        if msg:find('ffmpeg') or msg:find('postprocess') then return language('FFmpeg で映像と音声を結合できませんでした','FFmpeg could not combine the media tracks.') end
        if msg:find('unavailable') or msg:find('private') or msg:find('sign in') then return language('一般公開されていないためダウンロードできません','This media is unavailable for a public download.') end
        if msg:find('format') then return language('対応する形式がありません','No supported media format was available.') end
        if msg:find('resolve') or msg:find('connection') then return language('配信元に接続できません','Could not connect to the media host.') end
        if msg:find('unsupported url') then return language('yt-dlp が対応していないリンクです','This link is unsupported by yt-dlp.') end
        if msg:find('incomplete') or msg:find('fragment') then return language('ダウンロードが中断されました','Download interrupted before completion.') end
        return language('配信元を確認するか yt-dlp を更新してください','yt-dlp could not download this item. Check the source or update yt-dlp.')
    end
    local function ready(link)
        local t=ready_temp
        if t and t.link==link then
            local info=utils.file_info(t.file)
            if info and info.is_file and info.size==t.size then return t end
            retire(t)
        end
    end
    local function cancel(t)
        if t and pending_temp==t then retire(t);toast(language('保存をキャンセルしました','Download cancelled')) end
    end
    X.cancel_web_download=function()
        if not pending_temp then return false end
        cancel(pending_temp);return true
    end
    local function start_temp(url,link,valid)
        if not link or origin(url)~=link or valid and not valid() then return end
        if pending_temp then toast(language('ダウンロード中です。Esc でキャンセルできます','A download is running. Esc cancels it.'));return end
        local yt=bin and bin..'\\yt-dlp.exe'
        local ff=bin and bin..'\\ffmpeg.exe'
        if not yt or not utils.file_info(yt) then toast(language('同梱の yt-dlp が見つかりません','Bundled yt-dlp is missing.'));return end
        if not utils.file_info(ff) then toast(language('同梱の FFmpeg が見つかりません','Bundled FFmpeg is missing.'));return end
        local dir=fresh_dir()
        if not dir then toast(language('一時フォルダーを作成できません','Could not create the temporary media folder.'));return end
        local limit=(link:find('soundcloud.com/',1,true) and 64 or 256)*1048576
        local t={dir=dir,link=link,start=mp.get_time(),bytes=0}
        pending_temp=t
        local function fail(message)
            if pending_temp~=t then return end
            retire(t);toast(message)
        end
        local function launch(args,done)
            t.stop=launch_tree(dir,args,function(res)
                if pending_temp~=t then return end
                t.stop=nil
                done(res)
            end)
            if not t.stop then fail(language('メディアツールを起動できません','Could not start the bundled media tool.')) end
        end
        t.timer=mp.add_periodic_timer(.4,function()
            if pending_temp~=t then return end
            if mp.get_time()-t.start>300 then fail(language('ダウンロードがタイムアウトしました','Download timed out.'));return end
            local bytes=0
            for _,name in ipairs(utils.readdir(dir,'files') or {}) do
                local f=name:match('^Media%.') and utils.file_info(dir..'\\'..name)
                if f then bytes=bytes+(f.size or 0) end
            end
            if bytes>limit*2.1 then fail(language('一時ファイルの上限を超えました','Download exceeds the temporary file size limit.'));return end
            if bytes~=t.bytes then t.bytes=bytes;dirty=true;X.wake() end
        end)
        local args={yt,'--ignore-config','--no-plugin-dirs','--no-remote-components','--no-update',
            '--no-cookies','--no-cookies-from-browser','--no-cache-dir','--no-playlist','--no-simulate',
            '--no-progress','--no-warnings','--no-overwrites','--no-continue','--abort-on-unavailable-fragments',
            '--socket-timeout','15','--retries','2','--fragment-retries','2','--max-filesize',tostring(limit),
            '--ffmpeg-location',bin,'--paths',dir,'--output','Media.%(ext)s','--print','after_move:%(ext)s'}
        local deno=bin..'\\deno.exe'
        if utils.file_info(deno) then args[#args+1]='--js-runtimes';args[#args+1]='deno:'..deno end
        local _,provider=origin(url)
        args[#args+1]='--';args[#args+1]=link
        toast(language('保存中… Esc でキャンセル','Downloading… Esc to cancel'))
        dirty=true
        launch(args,function(res)
            if res.status~=0 then fail(failure(res.stderr));return end
            local ext=(res.stdout or ''):match('^%s*([a-z0-9]+)%s*$')
            if not ext and provider=='SoundCloud' then
                fail(language('SoundCloud の公開設定と 64 MiB の上限を確認してください','SoundCloud returned no eligible download. Check track permissions or the 64 MiB limit.'))
                return
            end
            if not ext then fail(language('公開設定とサイズ上限を確認してください','No eligible file returned. Check availability or the size limit.'));return end
            if not saved_extensions[ext] then fail(language('未対応のファイル形式です','Unsupported downloaded file type.'));return end
            local file=dir..'\\Media.'..ext
            local f=utils.file_info(file)
            if not f or not f.is_file or f.size<48 or f.size>limit then fail(language('ファイルが不完全かサイズ上限を超えています','Missing, incomplete or oversized media file.'));return end
            t.checking=true;dirty=true
            launch({ff,'-nostdin','-loglevel','error','-xerror','-protocol_whitelist','file','-i',file,
                '-map','0:v?','-map','0:a?','-c','copy','-f','null','-'},function(check)
                if check.status~=0 then fail(language('FFmpeg でファイルを検証できませんでした','FFmpeg could not verify the downloaded media.'));return end
                if origin(url)~=link then retire(t);return end
                retire(ready_temp)
                t.timer:kill();pending_temp=nil;t.file=file;t.size=f.size;ready_temp=t
                t.timer=mp.add_timeout(600,function() retire(t) end)
                dirty=true;X.wake()
                toast(language('保存完了。行をドラッグできます','Ready. Drag the row to Explorer.'))
            end)
        end)
    end

    function X.web_drag_status(url)
        if not pending_temp and not ready_temp then return end
        local link=origin(url)
        if not link then return end
        if ready_temp and ready_temp.link==link then return language('保存完了・ドラッグできます','Ready · Drag file') end
        if pending_temp and pending_temp.link==link then
            if pending_temp.checking then return language('確認中…','Checking file…') end
            return string.format('%.1f MiB · Esc',pending_temp.bytes/1048576)
        end
    end
    function X.web_drag_hint(url)
        local link=origin(url)
        if not link then return end
        local status=X.web_drag_status(url)
        if status then return status end
        if prefs and prefs.right_click_back=='yes' then return end
        return language('右クリックで一時ファイルを保存','Save temp file for dragging')
    end
    function X.web_drag_actions(url,valid)
        local link=web_link(url)
        if not link then return {} end
        local function current() return not valid or valid()==true end
        local actions={}
        local available=copy_link(url,link)
        if X.clipboard_write and available then
            actions[#actions+1]={title=language('リンクをコピー','Copy link'),
                fn=function() if current() and copy_link(url,link)==available then X.clipboard_write(available,function(ok)
                    if ok then toast(language('リンクをコピーしました','Copied link')) end
                end) end end}
        end
        local tmp=ready(link)
        if tmp then
            actions[#actions+1]={title=language('一時ファイルを破棄','Discard temp file'),
                fn=function() if current() then retire(tmp) end end}
        elseif pending_temp and pending_temp.link==link then
            local job=pending_temp
            actions[#actions+1]={title=language('ダウンロードを取り消す','Cancel temp download'),
                fn=function() if current() then cancel(job) end end}
        elseif origin(url) then
            actions[#actions+1]={title=language('一時ファイルを保存','Save temp file'),
                enabled=function() return not pending_temp and current() end,
                fn=function() if not pending_temp and current() then start_temp(url,link,valid) end end}
        end
        return actions
    end

    function X.arm_file_drag(b,p)
        if b.export_valid and not b.export_valid() then return false end
        local row=b.library_row
        local album=row and row.art_key and row.art_key:match('^album:') and row.members
        local queued=b.export_index and gp('playlist/'..b.export_index..'/filename','')
        local original=queued or b.export_web_source or b.export_path or b.export_album or (row and row.path)
        local link=web_link(original)
        -- Albums keep the original all-local strictness; never substitute a
        -- file for one member of an export whose membership can change.
        if album or b.export_album then link=nil end
        local prepared=link and origin(original) and ready(link) or nil
        local file=prepared and prepared.file or not link and local_file(original) or nil
        if not file and not (album and #album>0) and not (b.export_web_source and origin(original)) then return false end
        X.export_drag={button=b,mode=mode,x=p.x,y=p.y,file=file,album=album,link=link,original=original,prepared=prepared}
        return true
    end
    local function export(d)
        if d.link then
            -- A changed source or retired preparation cannot substitute a different local file.
            if d.button.export_index and gp('playlist/'..d.button.export_index..'/filename','')~=d.original then return end
            if origin(d.original)~=d.link then return end
            if d.button.export_valid and not d.button.export_valid() then return end
            -- Keep click-vs-drag detection on unsaved rows so dragging never starts playback.
            if not d.prepared then return end
            local prepared=ready(d.link)
            if not prepared or prepared~=d.prepared or prepared.file~=d.file then return end
        end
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
        if copy_drag(files,d.prepared)==false then toast('Windows could not start the file drag') end
    end
    function X.update_export_drag(p)
        local d=X.export_drag
        if not d then return end
        if d.mode~=mode or d.button.export_valid and not d.button.export_valid() then X.export_drag=nil;return end
        if not p or not p.x or not p.y or (p.hover~=false and math.abs(p.x-d.x)<6 and math.abs(p.y-d.y)<6) then return end
        X.export_drag=nil;X.pressed_control=nil
        if not pcall(export,d) then toast('Windows could not start the file drag') end
        hover_id=nil;dirty=true;X.wake()
    end
end
