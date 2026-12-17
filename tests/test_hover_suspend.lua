-- Run from the repository root: lua tests/test_hover_suspend.lua
-- Uses real hover/tray Lua modules, with subprocesses and the clock mocked.
local function noop() end
local function check(ok,message) assert(ok,message) end
local media = (arg and arg[1]) or "kairo-modules/system/media/preview_cache.lua"
local tray = (arg and arg[2]) or "kairo-modules/system/system/tray.lua"
local files, jobs, timers, aborted = {}, {}, {}, {}
local minimize
local function timer(delay,callback)
    local t={delay=delay,cb=callback,active=true,kills=0}
    function t:kill() self.kills=self.kills+1;self.active=false end
    timers[#timers+1]=t
    return t
end
local function fire(delay)
    for i=#timers,1,-1 do
        local t=timers[i]
        if t.active and math.abs(t.delay-delay)<.001 then
            t.active=false
            t.cb()
            return
        end
    end
    error('no active timer at '..delay)
end
local X={
    thumbs={}, shown={}, icon_shown={}, cache_dir='C:/fixture/cache',
    motion_ms=function() return 100 end,media_kind=function() return 'Movies' end,
    library_frame_percent=function() return 20 end, wake=noop,
    cancel_drag=noop,clear_images=noop,reset_osd_overlay=noop,trim_memory=noop,
    timeline_sheet={hover_worker=91},cover_batch={cursor=19},cover_music_active='fixture audio',
}
local timeline,batch=X.timeline_sheet,X.cover_batch
local env=setmetatable({
    X=X,mode='library',input_mode='mouse',hits={},prefs={thumbnails='yes',minimize_to_tray='no',close_to_tray='no'},
    path=function(s) return s end,read=function() return {} end,tostring=tostring,
    package={config=string.char(92)..string.char(10)},toast=noop,
    os={remove=function(p) files[p]=nil;return true end,time=function() return 1 end},
    utils={getpid=function() return 741 end,file_info=function(p) if p:match('%.mkv$') then return {size=1,mtime=1} end;return files[p] end,
        join_path=function(dir,name) return dir..'/'..name end},
    mp={get_time=function() return 0 end,add_timeout=timer,add_periodic_timer=timer,
        register_event=noop,observe_property=function(name,_,callback) if name=='window-minimized' then minimize=callback end end,
        add_forced_key_binding=noop,remove_key_binding=noop,commandv=noop,
        command_native_async=function(spec,callback)
            jobs[#jobs+1]={file=spec.args[#spec.args],cb=callback,request=#jobs+1}
            return #jobs
        end,
        abort_async_command=function(id) aborted[#aborted+1]=id end},
},{__index=_G})
assert(loadfile(media,'t',env))()
assert(loadfile(tray,'t',env))()
local function target(id)
    if id then
        X.thumbs={{item={path='C:/fixture/'..id..'.mkv',duration=90},
            path='C:/fixture/'..id..'.still',ready=true,nw=160,nh=90,w=160,h=90,x=0,y=0,hover_card=id}}
    else X.thumbs={} end
    env.hover_id=id
    X.sync_thumbs(false)
end
local function complete(job)
    files[job.file]={size=2*160*90*4}
    job.cb(true,{status=0})
end
local function park()
    minimize('window-minimized',true)
end
local function restore()
    minimize('window-minimized',false)
end
local function latest_frame_timer()
    for i=#timers,1,-1 do
        if math.abs(timers[i].delay-1/12)<.001 then return timers[i] end
    end
    error('no frame timer')
end

-- Complete A; moving away gives it an expiry but preserves reusable frames.
target('a');fire(.4)
check(#jobs==1,'first hover decoder should start once')
local a=jobs[1];complete(a)
target('b');fire(.4)
local old=jobs[2]
check(old and files[a.file],'second hover should preserve the completed clip')

-- A same-key consumer after leaving/re-entering joins the same pending B clip.
target(nil)
target('b');fire(.4)
X.sync_thumbs(false);X.sync_thumbs(false)
check(#jobs==2,'same-key hover jobs must not duplicate the pending child')
local active_timer=latest_frame_timer()
park()
check(active_timer.kills==1,'parking stops the active hover frame timer immediately')
check(#aborted==1 and aborted[1]==old.request,'park abort must target only the active unfinished child')
check(files[a.file] and X.timeline_sheet==timeline and X.cover_batch==batch and
    X.cover_music_active=='fixture audio','parking must preserve completed cover, explicit timeline, batch and playback')
park()
check(#aborted==1,'repeated park must not stop a child twice')
local timers_before_pointer = #timers
target('c')
check(#timers==timers_before_pointer and #jobs==2,'ordinary minimized pointer input must not schedule a new hover decoder')

-- Restore B before old callback arrives. It must get a distinct worker and output.
restore();target('b');fire(.4)
local fresh=jobs[3]
check(fresh and fresh.file~=old.file,'restore must use fresh output identity')
files[fresh.file]={size=2*160*90*4}
files[old.file]={size=2*160*90*4}
old.cb(true,{status=0})
check(not files[old.file] and files[fresh.file] and files[a.file],'late canceled output must delete only its own old file')
complete(fresh)
target('a');fire(.4)
check(#jobs==3,'completed A must be reused after restore')
park()
check(#aborted==1 and files[a.file] and files[fresh.file],'parking a completed hover must not discard it or abort another request')
print('Card hover ownership, cancellation and late restore regression passed')
