local is_win=package.config:sub(1,1)=='\\'
local rec_timer=nil

local function label(j,e)
    return X.language_text and X.language_text(j,e) or e
end

local function norm_dir(dir)
    if not dir or dir=='' then return nil end
    return is_win and dir:gsub('/','\\'):gsub('\\+$','') or dir:gsub('/+$','')
end

function X.screenshot_dir()
    local custom=norm_dir(prefs.screenshot_dir)
    if custom and custom~='' then return custom end
    return norm_dir(path('~~/screenshots'))
end

function X.recordings_dir()
    local custom=norm_dir(prefs.record_dir)
    if custom and custom~='' then return custom end
    return norm_dir(path('~~/recordings'))
end

local function rec_dir()
    return X.recordings_dir()
end

local function ensure_dir(dir)
    if utils.file_info(dir) then return true end
    local target=is_win and dir:gsub('/','\\') or dir
    local args=is_win and {'cmd','/c','mkdir',target} or {'mkdir','-p',target}
    mp.command_native({name='subprocess',args=args,playback_only=false})
    return utils.file_info(dir)~=nil
end

local function clean_stem(s)
    s=tostring(s or 'recording'):gsub('[\\/:*?"<>|%c]','_'):gsub('%s+','_'):gsub('_+','_'):gsub('^_+',''):gsub('_+$','')
    if #s>48 then s=s:sub(1,48) end
    return s~='' and s or 'recording'
end

local function open_dir(dir)
    ensure_dir(dir)
    X.open_folder(dir,false)
end

function X.open_screenshot_folder()
    open_dir(X.screenshot_dir())
end

function X.open_recordings_folder()
    open_dir(X.recordings_dir())
end

function X.pick_screenshot_dir()
    X.folder_dialog(label('スクリーンショット保存先を選択','Choose screenshot folder'),function(p)
        local d=norm_dir(p);if not d or d=='' then return end
        prefs.screenshot_dir=d
        mp.set_property('screenshot-directory',d)
        save_prefs()
        toast(label('保存先を設定しました: ','Screenshot folder: ')..X.basename(d))
        dirty=true
    end)
end

function X.pick_recordings_dir()
    X.folder_dialog(label('録画保存先を選択','Choose recordings folder'),function(p)
        local d=norm_dir(p);if not d or d=='' then return end
        prefs.record_dir=d
        save_prefs()
        toast(label('録画先を設定しました: ','Recordings folder: ')..X.basename(d))
        dirty=true
    end)
end

if prefs.screenshot_dir and prefs.screenshot_dir~='' then
    mp.set_property('screenshot-directory',norm_dir(prefs.screenshot_dir))
end

local function find_ffmpeg()
    local runtime=read(path('~~/kairo-runtime.json'))
    if type(runtime)=='table' and runtime.ffmpeg and runtime.ffmpeg~='' and utils.file_info(runtime.ffmpeg) then
        return runtime.ffmpeg
    end
    return 'ffmpeg'
end

local function current_local_file()
    local p=mp.get_property('path','') or ''
    if p=='' or p:match('^%a[%w+.-]*://') then return nil end
    if utils.file_info(p) then return p end
    local wd=mp.get_property('working-directory','') or ''
    if wd~='' then
        local joined=utils.join_path(wd,p)
        if utils.file_info(joined) then return joined end
    end
    return nil
end

local function file_nonempty(p)
    local info=p and utils.file_info(p)
    return info and (info.size or 0)>0
end

local function finish_recording_toast(r,silent)
    if silent then return end
    if file_nonempty(r.path) then
        toast(label('録画を保存しました: '..r.name,'Recording saved: '..r.name))
    else
        os.remove(r.path)
        toast(label('録画が空でした（MKV形式または長めの録画をお試しください）','Recording was empty — try a longer clip or MKV format'))
    end
end

local function save_local_clip(r,end_pos,silent)
    local start_pos=math.max(0,tonumber(r.start_pos) or 0)
    local dur=math.max(0.5,(tonumber(end_pos) or start_pos)-start_pos)
    local bin=find_ffmpeg()
    local args={bin,'-nostdin','-hide_banner','-loglevel','error','-y','-ss',string.format('%.3f',start_pos),'-i',r.src,'-t',string.format('%.3f',dur),'-map','0:v?','-map','0:a?'}
    if r.ext=='mkv' then args[#args+1]='-map';args[#args+1]='0:s?' end
    args[#args+1]='-c';args[#args+1]='copy'
    if r.ext=='mp4' then args[#args+1]='-movflags';args[#args+1]='+faststart' end
    args[#args+1]=r.path
    if not silent then toast(label('クリップを書き出し中...','Saving clip...')) end
    mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stderr=true},function(ok,res)
        if ok and res and res.status==0 and file_nonempty(r.path) then
            finish_recording_toast(r,silent);return
        end
        if r.ext=='mp4' and ok and res and res.status~=0 then
            local retry={bin,'-nostdin','-hide_banner','-loglevel','error','-y','-ss',string.format('%.3f',start_pos),'-i',r.src,'-t',string.format('%.3f',dur),'-map','0:v?','-map','0:a?','-c:v','copy','-c:a','aac','-movflags','+faststart',r.path}
            mp.command_native_async({name='subprocess',args=retry,playback_only=false},function(ok2,res2)
                if ok2 and res2 and res2.status==0 and file_nonempty(r.path) then
                    finish_recording_toast(r,silent)
                else
                    mp.commandv('dump-cache',start_pos,start_pos+dur,r.path)
                    mp.add_timeout(0.25,function() finish_recording_toast(r,silent) end)
                end
            end)
            return
        end
        mp.commandv('dump-cache',start_pos,start_pos+dur,r.path)
        mp.add_timeout(0.25,function() finish_recording_toast(r,silent) end)
    end)
end

function X.record_stop(silent)
    if not X.recording then return end
    local r=X.recording
    local live_pos=mp.get_property_number('time-pos')
    local fallback=(tonumber(r.start_pos) or 0)+math.max(0,mp.get_time()-(r.started or mp.get_time()))
    local end_pos=live_pos or r.last_pos or fallback
    if rec_timer then rec_timer:kill();rec_timer=nil end
    X.recording=nil
    dirty=true
    if r.mode=='ffmpeg' then
        save_local_clip(r,end_pos,silent)
    else
        mp.set_property('stream-record','')
        mp.add_timeout(0.25,function()
            if not file_nonempty(r.path) then
                mp.commandv('dump-cache',math.max(0,tonumber(r.start_pos) or 0),math.max((tonumber(r.start_pos) or 0)+0.5,tonumber(end_pos) or 0),r.path)
                mp.add_timeout(0.25,function() finish_recording_toast(r,silent) end)
            else
                finish_recording_toast(r,silent)
            end
        end)
    end
end

function X.record_start()
    if X.recording then return end
    if idle() then
        toast(label('録画するメディアがありません','No active media to record'))
        return
    end
    local dir=rec_dir()
    if not ensure_dir(dir) then
        toast(label('録画フォルダを作成できません','Could not create recordings folder'))
        return
    end
    local ext=tostring(prefs.record_format or 'mkv'):lower()
    if ext~='mkv' and ext~='mp4' and ext~='ts' then ext='mkv' end
    local title=gp('media-title','')
    if title=='' then title=gp('filename/no-ext','recording') end
    local stamp=os.date('%Y%m%d-%H%M%S')
    local name=clean_stem(title)..'-'..stamp..'.'..ext
    local out=utils.join_path(dir,name)
    local start_pos=mp.get_property_number('time-pos',0) or 0
    local local_src=current_local_file()
    if local_src then
        X.recording={mode='ffmpeg',src=local_src,start_pos=start_pos,last_pos=start_pos,ext=ext,path=out,name=name,started=mp.get_time()}
    else
        local ok=mp.set_property('stream-record',out)
        if not ok then
            toast(label('録画を開始できません','Could not start recording'))
            return
        end
        X.recording={mode='stream',start_pos=start_pos,last_pos=start_pos,ext=ext,path=out,name=name,started=mp.get_time()}
    end
    if rec_timer then rec_timer:kill() end
    rec_timer=mp.add_periodic_timer(.25,function()
        if X.recording then
            local pos=mp.get_property_number('time-pos')
            if pos then X.recording.last_pos=pos end
            dirty=true
        end
    end)
    toast(label('録画開始: '..name,'Recording started: '..name))
    dirty=true
end

function X.record_toggle()
    if X.recording then X.record_stop(false) else X.record_start() end
end

function X.ab_loop_toggle()
    if idle() then toast(label('ループするメディアがありません','No active media'));return end
    mp.commandv('ab-loop')
    local a=mp.get_property_native('ab-loop-a')
    local b=mp.get_property_native('ab-loop-b')
    if type(a)=='number' and type(b)=='number' then
        toast(label('A-B ループ: '..clock(a)..' – '..clock(b),'A-B loop: '..clock(a)..' – '..clock(b)))
    elseif type(a)=='number' then
        toast(label('A-B ループ: A = '..clock(a),'A-B loop: A set at '..clock(a)))
    else
        toast(label('A-B ループを解除しました','A-B loop cleared'))
    end
    dirty=true
end

function X.draw_recording_badge(now)
    local r=X.recording
    if not r or (mode~='clean' and mode~='panel') then return end
    local elapsed=math.max(0,math.floor((now or mp.get_time())-r.started))
    local mm=math.floor(elapsed/60)
    local ss=elapsed%60
    local text=string.format('REC  %02d:%02d',mm,ss)
    local bx,by,bw,bh=16,16,math.max(78,math.ceil(X.text_width(text,11,NUM,false))+30),22
    X.mask_osd_images(bx-1,by-1,bw+2,bh+3)
    local face='E8EBEF'
    rect(bx-1,by-1,bw+2,bh+3,'000000','70',true)
    rect(bx,by,bw,bh,'ADB4BC',nil,true)
    rect(bx+1,by+1,bw-2,bh-2,face,nil,true)
    X.status_dot(bx+12,by+bh/2,face,true,nil,elapsed)
    txt(bx+22,by+bh/2-shift,text,11,'1B2027',4,NUM,nil,false,true)
    hit('rec-badge',bx,by-2,bw,bh+4,function() X.record_stop(false) end)
end

mp.register_event('end-file',function()
    if X.recording then X.record_stop(false) end
end)
mp.register_event('shutdown',function()
    if X.recording then X.record_stop(true) end
end)
