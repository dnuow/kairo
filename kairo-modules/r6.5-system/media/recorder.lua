local is_win=package.config:sub(1,1)=='\\'
local rec_timer=nil

local function label(j,e)
    return X.language_text and X.language_text(j,e) or e
end

local function rec_dir()
    return path('~~/recordings')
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

function X.open_recordings_folder()
    local dir=rec_dir()
    ensure_dir(dir)
    local target=is_win and dir:gsub('/','\\') or dir
    local args=is_win and {'explorer.exe',target} or {'xdg-open',target}
    mp.command_native_async({name='subprocess',args=args,playback_only=false},function() end)
end

function X.record_stop(silent)
    if not X.recording then return end
    local name=X.recording.name
    mp.set_property('stream-record','')
    if rec_timer then rec_timer:kill();rec_timer=nil end
    X.recording=nil
    if not silent then
        toast(label('録画を保存しました: '..name,'Recording saved: '..name))
    end
    dirty=true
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
    local ok=mp.set_property('stream-record',out)
    if not ok then
        toast(label('録画を開始できません','Could not start recording'))
        return
    end
    X.recording={path=out,name=name,started=mp.get_time()}
    if rec_timer then rec_timer:kill() end
    rec_timer=mp.add_periodic_timer(1,function() if X.recording then dirty=true end end)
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
    local bx,by,bw,bh=16,16,112,26
    rect(bx-1,by-1,bw+2,bh+2,C.black,'54',true)
    rect(bx,by,bw,bh,C.deep,'18',true)
    rect(bx,by,bw,1,C.edge,nil,true)
    rect(bx,by+bh-1,bw,1,C.line,nil,true)
    local pulse=(elapsed%2)==0 and '4848E8' or '303098'
    rect(bx+10,by+9,8,8,pulse,nil,true)
    txt(bx+26,by+bh/2,text,11,C.pearl,4,NUM,nil,false,true)
    hit('rec-badge',bx,by,bw,bh,function() X.record_stop(false) end)
end

mp.register_event('end-file',function()
    if X.recording then X.record_stop(false) end
end)
mp.register_event('shutdown',function()
    if X.recording then X.record_stop(true) end
end)
