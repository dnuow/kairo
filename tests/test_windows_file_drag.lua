
local self=(arg and arg[1]) or 'kairo-modules/system/system/window_icon.lua'
local f=assert(io.open(self,'rb'))
local source=f:read('*a');f:close()
local block=assert(source:match('(%-%- mpv owns mouse capture.-)$'))
local function fake(opts)
    opts=opts or {}
    local calls={made=0,mapped=0,closed=0,unmapped=0,worker=0,aborted=0,attaches=0,release=0,keyup=0,notes={},timers={}}
    local function pointer()
        return setmetatable({},{__add=function(a) return a end})
    end
    local header=pointer()
    local map={}
    local gui={}
    gui.GetWindowThreadProcessId=function(_,array) array[0]=opts.pid or 78;return 2 end
    gui.AttachThreadInput=function(_,_,state) calls.attaches=calls.attaches+1;return opts.cannot_attach and state==1 and 0 or 1 end
    gui.GetCapture=function() return opts.capture end
    gui.ReleaseCapture=function() calls.release=calls.release+1;return opts.release_fails and 0 or 1 end
    gui.GetAsyncKeyState=function() return opts.key_released and 0 or -1 end
    local kern={GetCurrentThreadId=function()return 1 end,GetCurrentProcessId=function()return 78 end,
        CreateFileMappingW=function(...)calls.made=calls.made+1;if opts.fail_map then return nil end;return map end,
        GetLastError=function()return opts.collision and 183 or 0 end,
        CloseHandle=function(h)assert(h==map);calls.closed=calls.closed+1 end,
        MapViewOfFile=function(...)calls.mapped=calls.mapped+1;if opts.fail_view then return nil end;return header end,
        UnmapViewOfFile=function(h)assert(h==header);calls.unmapped=calls.unmapped+1 end,
        MultiByteToWideChar=function(_,_,s,n,ptr)
            if ptr then calls.shared=s;return opts.fail_utf and 0 or n end
            return n
        end}
    local ffi={cdef=function()end,new=function()return {} end,cast=function(_,obj)return obj end,C=kern,
        load=function(name)if name=='kernel32' then return {GetModuleFileNameW=function()return 0 end} end;assert(name=='user32');return gui end}
    local mp={get_property_native=function(name)assert(name=='window-id');return 57 end,get_time=function()return 15 end,
        commandv=function(name,button)assert(name=='keyup' and button=='MBTN_LEFT');calls.keyup=calls.keyup+1 end,
        register_event=function(_,cb)calls.shutdown=cb end,
        add_timeout=function(t,cb)
            local timer={delay=t,cb=cb,kill=function(x)x.dead=true end}
            if t==12 then calls.cleanup=timer else calls.timers[#calls.timers+1]=timer end
            return timer
        end,
        command_native_async=function(options,cb)
            calls.worker=calls.worker+1
            assert(options.name=='subprocess' and not options.playback_only and #options.args==2)
            assert(options.args[1]=='~~/kairo-modules/system/assets/kairo-drag.exe')
            assert(options.args[2]:match('^Local\\KairoDrag%-78%-[0-9]+$'))
            assert(header[0]==78 and #calls.shared==header[1])
            calls.cb=cb
            if opts.failed_start then error('worker not started') end
            return 35
        end,
        abort_async_command=function(h)assert(h==35);calls.aborted=calls.aborted+1 end}
    local X={library={server_media={['C:\\server-indexed.mp3']=true}},watch_is_transient=function(p)return p=='C:\\watch-temp.mp3' end,wake=function()calls.woke=true end,
       library_album_for_track=function()return opts.rec end}
    local env=setmetatable({require=function(n)if n=="bit" then return {} end return require(n) end,X=X,ffi=ffi,mp=mp,mode='music',gp=function()return 'C:\\live queue.mp3' end,path=function(p)return p end,wake=function()end,
       toast=function(s)table.insert(calls.notes,s) end,absolute=function(p)return p end,to_wide=function(p)return p end,
       utils={file_info=function(p)
            assert(p=='~~/kairo-modules/system/assets/kairo-drag.exe')
            if not opts.no_helper then return {is_file=true} end
       end}}, {__index=_G})
    assert(load(block,'@exact-drag-wrapper','t',env))()
    local function arm(b) return X.arm_file_drag(b or {export_path='C:\\fictional title.mp3'}, {x=20,y=20}) end
    local function cross() X.update_export_drag({x=45,y=46,hover=false}) end
    return X,arm,cross,calls,header
end
local function run(opts)
    local X,arm,cross,c,h=fake(opts)
    assert(arm())
    cross()
    return X,c,h
end

do
    local X,arm,cross,c=fake()
    local valid=false
    assert(not arm({export_path='C:\\stable.mp3',export_valid=function()return valid end}))
    valid=true
    assert(arm({export_path='C:\\stable.mp3',export_valid=function()return valid end}))
    valid=false;cross()
    assert(c.worker==0 and X.export_drag==nil)
end
do
    local X,arm,cross,c=fake()
    for _,name in ipairs({'https://fixture.invalid/f','\\\\host\\share\\song', 'C:\\disk.mp3:side', 'C:\\server-indexed.mp3','C:\\watch-temp.mp3','bad\0data'}) do
        assert(not arm({export_path=name}),name)
    end
    assert(arm());X.update_export_drag({x=21,y=22,hover=true});assert(c.worker==0)
    assert(X.cancel_file_drag());assert(not X.export_drag and c.worker==0)
end
do
    local X,c,h=run()
    assert(c.worker==1 and c.keyup==1 and c.woke)
    assert(c.shared=='C:\\fictional title.mp3\0')
    assert(c.closed==0 and c.timers[1].delay==60)
    assert(X.cancel_file_drag() and h[0]==0 and c.timers[1].dead and c.timers[2].delay==.25)
    c.timers[2].cb();assert(c.aborted==1 and c.closed==1 and c.unmapped==1)
    c.cb(true,{status=0});assert(c.aborted==1 and c.closed==1)
end
do
    local X,c,h=run();c.timers[1].cb();assert(h[0]==0 and c.aborted==1 and c.closed==1)
    local _,d=run();d.shutdown();assert(d.closed==1 and d.aborted==1)
    local _,f=run();f.cb(true,{status=2});assert(f.closed==1 and f.notes[1]=='Drag requires local files available on disk')
    local _,g=run();g.cb(false,{status=1});assert(g.unmapped==1 and g.notes[1]=='Windows could not start the file drag')
end
do
    local _,c=run({no_helper=true});assert(c.worker==0 and c.keyup==0 and c.made==0 and #c.notes==1)
    local _,d=run({cannot_attach=true});assert(d.worker==0 and d.made==0)
    local _,e=run({key_released=true});assert(e.worker==0 and e.made==0)
    local _,f=run({pid=95});assert(f.worker==0 and f.made==0)
    local _,g=run({capture=109});assert(g.worker==0 and g.made==0)
    local _,h=run({capture=57});assert(h.release==1 and h.worker==1)
end
do
    local _,c=run({fail_map=true});assert(c.worker==0 and c.closed==0 and #c.notes==1)
    local _,d=run({collision=true});assert(d.worker==0 and d.closed==1 and d.mapped==0)
    local _,e=run({fail_view=true});assert(e.worker==0 and e.closed==1 and e.unmapped==0)
    local _,f=run({fail_utf=true});assert(f.worker==0 and f.closed==1 and f.unmapped==1)
    local _,g=run({failed_start=true});assert(g.worker==1 and g.closed==1 and g.unmapped==1 and g.timers[1].dead)
end
do
    local members={}
    for i=1,4097 do members[i]='C:\\test.mp3' end
    local X,arm,cross,c=fake({rec={members=members}})
    assert(arm({export_album='C:\\fake.mp3'}));cross()
    assert(c.worker==0 and c.notes[1]=='Too many files to drag')
end
print('PASS: exact source async dispatch, old/stale hit guards, local-only mapping, missing helper, native-status fallback, one worker lifecycle and cleanup, Escape grace/timeout/shutdown; no synthetic test assumes actual OLE destination responsiveness')
