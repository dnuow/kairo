local is_win=package.config:sub(1,1)=='\\'
local repo='dnuow/kairo'
local api_url='https://api.github.com/repos/'..repo..'/releases/latest'
local mirror_api_url='https://updates.wound.jp.net/latest.json'

local function label(j,e)
    return X.language_text and X.language_text(j,e) or e
end

local restart_warning_j='再起動すると再生を停止します。再起動後にキューを復元できます。'
local restart_warning_e='Playback stops for the restart. You can restore the queue afterward.'
local function has_session()
    return not idle() or gn('playlist-count',0)>0
end

local function parse_ver(s)
    local t={}
    for n in tostring(s or ''):gmatch('%d+') do t[#t+1]=tonumber(n) or 0 end
    return t
end

local function is_newer(remote,current)
    local a,b=parse_ver(remote),parse_ver(current)
    local len=math.max(#a,#b)
    if len==0 then return false end
    for i=1,len do
        local av,bv=a[i] or 0,b[i] or 0
        if av~=bv then return av>bv end
    end
    return false
end

local function curl_bin()
    return is_win and 'curl.exe' or 'curl'
end

local function temp_dir()
    if is_win then
        return os.getenv('TEMP') or os.getenv('TMP') or path('~~/kairo-cache')
    end
    return os.getenv('TMPDIR') or '/tmp'
end

local function temp_path(stem,suffix)
    return utils.join_path(temp_dir(),stem..'-'..tostring(utils.getpid())..(suffix or ''))
end

local function download_complete(file_path,expected_size)
    local info=utils.file_info(file_path)
    local size=info and tonumber(info.size)
    return size and size>0 and (not expected_size or expected_size<=0 or size==expected_size)
end

local blocked_message='End rooms, sharing and server playback before updating'
local function update_blocked()
    if not is_win then return false end
    local room,opening
    if X.jam_room then room,opening=X.jam_room() end
    return room or opening or X.tray_session~=nil or X.sharing_active and X.sharing_active()
        or X.server_proxy_active and X.server_proxy_active()
end

local function report_failure(result,sync)
    -- Only display stable categories. PowerShell stderr can include private paths.
    local detail=result and result.stderr or ''
    local reason=result and result.blocked and 'SESSION' or (detail:match('KAIRO update failed: %[(%u[%u_]+)%]') or detail:match('KAIRO update: %[(%u[%u_]+)%]'))
    local messages={
        SESSION=blocked_message,
        OLDER_BUILD='Your installed build is newer than the published patch. No files changed',
        BUILD_INFO='Cannot compare builds. Check the installation or run Setup',
        FILES_BUSY='Files in use or access denied. Close KAIRO and run Setup',
        UPDATE_LOCK='Another update is running. Wait for it to finish, then retry',
        LOCK_INVALID='Unexpected update lock. Close KAIRO and reinstall without uninstalling',
        BAD_RUNTIME='Cannot read kairo-runtime.json. Close KAIRO and run Setup',
        BAD_ARCHIVE='Cannot extract update. Retry or run Setup',
        MISSING_FILE='Update files missing. Check protection history and run Setup',
        RESTORE_FAILED='Restore failed. Keep kairo-update-backups and run Setup',
        DISK_FULL='Free up disk space and retry the update',
        ACCESS_DENIED='Cannot write to the KAIRO folder. Check permissions',
    }
    local message=messages[reason]
    if not is_win and reason=='MISSING_FILE' then message='Install flock (util-linux) to update' end
    if not is_win and reason=='RESTORE_FAILED' then message='Keep kairo-update-backups and run install.sh' end
    if not message and X.activity_log then X.activity_log(sync and 'Sync' or 'Update','Patch install failed') end
    if not message and is_win and detail~='' then
        message='Windows could not apply the update. Close KAIRO and run Setup'
    end
    if message then
        if X.activity_log then X.activity_log(sync and 'Sync' or 'Update',message,messages[reason] and reason or 'Installer failed','error') end
        toast(message)
        return reason
    elseif sync then
        X.activity_log('Sync','Could not apply GitHub sync')
        toast(label('ファイルの展開に失敗しました','Could not apply GitHub sync'))
    else
        toast(label('パッチの適用に失敗しました','Patch install failed'))
    end
end

local function apply_archive(archive,expected_version,callback)
    if update_blocked() then callback(false,{status=1,blocked=true});return end
    local cfg=path('~~/'):gsub('[\\/]+$','')
    local helper=path('~~/kairo-modules/system/assets/apply-update.'..(is_win and 'ps1' or 'sh'))
    local args
    if is_win then
        args={'powershell.exe','-NoProfile','-ExecutionPolicy','Bypass','-File',helper,'-Archive',archive,'-ConfigDir',cfg}
        if expected_version then args[#args+1]='-ExpectedVersion';args[#args+1]=expected_version end
        args[#args+1]='-MinimumVersion';args[#args+1]=KAIRO_VERSION
    else
        args={'bash',helper,'--archive',archive,'--config-dir',cfg}
        if expected_version then args[#args+1]='--expected-version';args[#args+1]=expected_version end
    end
    mp.command_native_async({name='subprocess',args=args,capture_stdout=true,capture_stderr=true,playback_only=false},function(ok,res,...)
        if res and (res.stdout or ''):find('KAIRO restored an interrupted update.',1,true) and X.activity_log then
            X.activity_log('Update','Recovered the previous installation after an interrupted update')
        end
        return callback(ok,res,...)
    end)
end

local function fmt_size(bytes)
    local n=tonumber(bytes) or 0
    if n<=0 then return '' end
    if n>=1048576 then return string.format('%.1f MB',n/1048576) end
    return string.format('%d KB',math.max(1,math.floor(n/1024)))
end

local function desired_asset()
    if not is_win then return 'KAIRO-Linux.tar.gz','linux' end
    local rt=read(path('~~/kairo-runtime.json'))
    local v=type(rt)=='table' and type(rt.variant)=='string' and rt.variant:lower() or 'full'
    if v=='portable' then return nil,'portable' end
    if v=='lite' then return 'KAIRO-Setup-Lite.exe','lite' end
    if v=='ui' then return 'KAIRO-Setup-UI-Only.exe','ui' end
    return 'KAIRO-Setup.exe','full'
end

local function clean_notes(body)
    local lines={}
    for raw in (tostring(body or '')..'\n'):gmatch('(.-)\n') do
        local s=raw:gsub('\r',''):gsub('^#+%s*',''):gsub('%*%*',''):gsub('`',''):match('^%s*(.-)%s*$')
        if s~='' and not s:match('^<!%-%-') and not s:match('^|') and not s:match('^```') and not s:match('^tar %-xzf') and not s:match('^cd KAIRO') and not s:match('^%./install') then
            lines[#lines+1]=s
            if #lines>=12 then break end
        end
    end
    return lines
end

X.updater={
    state='idle',latest=nil,title=nil,notes={},variant='full',
    asset_name=nil,asset_url=nil,asset_size=0,is_patch=false,
    downloaded=0,progress=0,
    page_url='https://github.com/'..repo..'/releases/latest',err=nil
}

function X.update_primary_busy()
    local state=X.updater.state
    return state=='downloading' or state=='installing'
end

local prog_timer=nil
local sync_busy=false
local next_auto_check=0
local function auto_install_ready()
    if update_blocked() or prefs.auto_update_check=='no' or prefs.auto_update_install~='yes' or X.quitting or has_session()
        or X.editing or X.dialog or X.inline_setting or mode=='sync-resume' or mode=='soulseek-sign-in' then return false end
    if X.jam_room then
        local room,opening=X.jam_room()
        if room or opening then return false end
    end
    return true
end
local function stop_progress()
    if prog_timer then prog_timer:kill();prog_timer=nil end
end

local function start_progress(file_path,total_size)
    stop_progress()
    X.updater.downloaded=0;X.updater.progress=0
    prog_timer=mp.add_periodic_timer(0.2,function()
        local u=X.updater
        if u.state~='downloading' then stop_progress();return end
        local info=utils.file_info(file_path)
        if info and info.size then
            u.downloaded=info.size
            if total_size and total_size>0 then
                u.progress=clamp(info.size/total_size,0,1)
            end
            dirty=true
        end
    end)
end

local function open_release_page()
    X.open_url(X.updater.page_url)
    toast(label('リリースページを開きました','Opened GitHub release page'))
end
X.open_release_page=open_release_page

local function relaunch_kairo()
    if X.relaunch_when_saved then return end
    local rt=read(path('~~/kairo-runtime.json'))
    local mpv_bin=type(rt)=='table' and type(rt.mpv)=='string' and rt.mpv~='' and rt.mpv or (is_win and 'mpv.exe' or 'mpv')
    local cfg_dir=path('~~/'):gsub('[\\/]+$','')
    if is_win then cfg_dir=cfg_dir:gsub('/','\\') end
    local launch={name='subprocess',args={mpv_bin,'--config-dir='..cfg_dir},detach=true,playback_only=false}
    local function restart_failed()
        sync_busy=false
        toast(label('KAIRO を再起動できませんでした','Could not restart KAIRO'))
        dirty=true
    end
    -- Check the executable before quitting. The replacement must read the
    -- final state written by the outgoing player on either platform.
    local available
    if is_win and mpv_bin:find('[\\/]') then
        local info=utils.file_info(mpv_bin)
        available=info and not info.is_dir
    else
        local args=is_win and {'where.exe',mpv_bin}
            or {'sh','-c','exe=$(command -v "$1") && test -f "$exe" && test -x "$exe"','kairo',mpv_bin}
        local probe=mp.command_native({name='subprocess',args=args,playback_only=false,capture_stdout=true})
        available=probe and probe.status==0
    end
    if not available then restart_failed();return end
    if X.save_sync_queue and not X.save_sync_queue() then sync_busy=false;return end
    X.relaunch_when_saved=function()
        local result=mp.command_native(launch)
        if not result or result.status~=0 then mp.msg.error('Could not restart KAIRO: '..mpv_bin) end
    end
    mp.commandv('quit')
end

function X.update_status_text()
    local u=X.updater
    if u.state=='checking' then return label('確認中…','Checking…') end
    if u.state=='downloading' then
        if u.asset_size>0 then
            return string.format('%s %d%%',label('ダウンロード中','Downloading'),math.floor((u.progress or 0)*100))
        end
        return label('ダウンロード中…','Downloading…')
    end
    if u.state=='installing' then return label('更新を適用中…','Installing…') end
    if u.state=='available' and u.refresh then return label('更新版を確認','Review refresh') end
    if u.state=='available' and u.latest then return label(u.latest..' へ更新','Update to '..u.latest) end
    if u.state=='updated' and u.latest then return label('再起動して適用','Restart to finish ('..u.latest..')') end
    if u.state=='uptodate' then return label('最新 ('..KAIRO_VERSION..')','Up to date') end
    if u.state=='error' then return label('確認失敗','Check failed') end
    return label('今すぐ確認','Check now')
end

function X.update_check(manual)
    local u=X.updater
    if sync_busy or u.state=='checking' or u.state=='downloading' or u.state=='installing' or u.state=='updated' then return end
    next_auto_check=mp.get_time()+4*60*60
    u.state='checking';u.err=nil
    if mode~='library' and X.invalidate then X.invalidate() end
    local function fetch_release(endpoint,is_fallback)
    local args={curl_bin(),'-fsSL','--max-time','8','-H','User-Agent: KAIRO-Updater','-H','Accept: application/vnd.github+json',endpoint}
    mp.command_native_async({name='subprocess',args=args,capture_stdout=true,capture_stderr=true,playback_only=false},function(ok,res)
        if not ok or not res or res.status~=0 or not res.stdout or res.stdout=='' then
            if not is_fallback then fetch_release(mirror_api_url,true);return end
            next_auto_check=mp.get_time()+15*60
            u.state=manual and 'error' or 'idle'
            u.err='network'
            if X.activity_log then
                local code=res and res.status
                local tip=({[6]='DNS lookup failed',[7]='Connection failed',[22]='HTTP error',[28]='Timeout',[60]='Certificate error'})[code]
                X.activity_log('Update','Update check failed',(manual and 'Manual' or 'Automatic')..
                    ' | '..(tip or 'Check network access')..' | Exit '..tostring(code or 'unknown'),'warn')
            end
            if manual then toast(label('更新の確認に失敗しました','Could not check for updates')) end
            if mode~='library' and X.invalidate then X.invalidate() end
            return
        end
        local data=utils.parse_json(res.stdout)
        if type(data)~='table' or type(data.tag_name)~='string' then
            if not is_fallback then fetch_release(mirror_api_url,true);return end
            next_auto_check=mp.get_time()+15*60
            u.state=manual and 'error' or 'idle'
            if X.activity_log then X.activity_log('Update','Invalid update response','Missing release information','error') end
            if manual then toast(label('更新情報を読み取れませんでした','Invalid update response')) end
            if mode~='library' and X.invalidate then X.invalidate() end
            return
        end
        u.page_url=type(data.html_url)=='string' and data.html_url or u.page_url
        local want,variant=desired_asset()
        local fallback=is_win and 'KAIRO-Setup.exe' or 'KAIRO-Linux.tar.gz'
        local patch_url,patch_size,patch_digest=nil,0,nil
        local asset_url,asset_size,installer_digest=nil,0,nil
        local fallback_url,fallback_size=nil,0
        if type(data.assets)=='table' then
            for _,a in ipairs(data.assets) do
                if type(a)=='table' and type(a.browser_download_url)=='string' then
                    local sz=tonumber(a.size) or 0
                    if a.name=='KAIRO-Patch.tar.gz' then
                        patch_url,patch_size=a.browser_download_url,sz
                        local digest=type(a.digest)=='string' and a.digest:match('^sha256:(%x+)$')
                        if digest and #digest==64 then patch_digest=digest:lower() end
                    end
                    if a.name==want then
                        asset_url=a.browser_download_url;asset_size=sz
                        local sha=type(a.digest)=='string' and a.digest:match('^sha256:(%x+)$')
                        if sha and #sha==64 then installer_digest=sha:lower() end
                    end
                    if a.name==fallback then fallback_url=a.browser_download_url;fallback_size=sz end
                end
            end
        end
        u.variant=variant
        u.patch_digest=patch_digest
        u.setup_fallback=nil
        u.installer=is_win and asset_url and installer_digest and
            {url=asset_url,size=asset_size,digest=installer_digest,name=want} or nil
        if patch_url then
            u.is_patch=true;u.asset_name='KAIRO-Patch.tar.gz';u.asset_url=patch_url;u.asset_size=patch_size
        elseif asset_url then
            u.is_patch=false;u.asset_name=want;u.asset_url=asset_url;u.asset_size=asset_size
        elseif variant=='full' then
            u.is_patch=false;u.asset_name=fallback;u.asset_url=fallback_url;u.asset_size=fallback_size
        else
            u.is_patch=false;u.asset_name=want;u.asset_url=nil;u.asset_size=0
        end
        -- The release tag can stay fixed when a maintainer refreshes the
        -- signed-off application files. Compare the shipped revision, not main.
        local source=type(data.body)=='string' and data.body:match('<!%-%-%s*kairo%-release%-source:([a-f0-9]+)%s*%-%->')
        local build=X.build_info
        -- Same-version packages can be older than a local install. Compare
        -- commit times, never SHA order or the release's original tag date.
        local installed=build and tonumber(build.source_epoch)
        local published=type(data.body)=='string' and tonumber(data.body:match('<!%-%-%s*kairo%-release%-epoch:(%d+)%s*%-%->') or '')
        local newer_build=not installed or (published and published>installed)
        u.refresh=newer_build and source and #source==40 and data.tag_name:gsub('^v','')==KAIRO_VERSION
            and build and build.modified==false and build.revision~=source and patch_url~=nil and patch_digest~=nil or false
        if u.refresh or is_newer(data.tag_name,KAIRO_VERSION) then
            u.state='available'
            u.latest=data.tag_name
            u.title=type(data.name)=='string' and data.name~='' and data.name or ('KAIRO '..data.tag_name)
            u.notes=clean_notes(data.body)
            if u.refresh then
                u.title=u.title..'  ·  '..source:sub(1,8)
                toast(label('同じバージョンの更新があります','A refreshed build is available')..'  ·  '..source:sub(1,8))
            else toast(label('新しいバージョンがあります: '..data.tag_name,'Update available: '..data.tag_name)) end
        else
            u.state='uptodate'
            u.latest=data.tag_name
            u.title=nil;u.notes={};u.asset_url=nil;u.asset_size=0;u.is_patch=false
            if manual then toast(label('KAIRO は最新です ('..KAIRO_VERSION..')','KAIRO is up to date ('..KAIRO_VERSION..')')) end
        end
        if mode~='library' and X.invalidate then X.invalidate() end
    end)
    end
    fetch_release(api_url,false)
end

local function apply_patch(tar_path,tag,automatic)
    local u=X.updater
    u.state='installing';dirty=true
    apply_archive(tar_path,tostring(tag):gsub('^v',''),function(ok,res)
        os.remove(tar_path)
        if not ok or not res or res.status~=0 then
            u.state='available'
            local reason=report_failure(res,false)
            -- Offer the same edition on the next explicit press. Background
            -- checks must never silently launch an installer or close players.
            if u.installer and not automatic and not (res and res.blocked)
                and reason~='RESTORE_FAILED' and reason~='UPDATE_LOCK' and reason~='OLDER_BUILD' then
                u.is_patch=false;u.setup_fallback=true
                u.asset_url=u.installer.url;u.asset_name=u.installer.name;u.asset_size=u.installer.size
                X.activity_log('Update','Setup available')
            end
            dirty=true;return
        end
        local ver=tostring(tag):gsub('^v','')
        local rt=read(path('~~/kairo-runtime.json'))
        if type(rt)=='table' and rt.version~=ver then
            rt.version=ver
            write(path('~~/kairo-runtime.json'),rt)
        end
        u.state='updated'
        u.auto_restart=automatic
        toast(label('更新が完了しました','Update installed'))
        dirty=true
        mp.add_timeout(.8,function()
            if not automatic or auto_install_ready() then relaunch_kairo() end
        end)
    end)
end

local function verify_patch_digest(file,expected,callback)
    local args=is_win
        and {'powershell.exe','-NoProfile','-Command',
            '$s=[IO.File]::OpenRead('..X.psquote(file)..');$h=[Security.Cryptography.SHA256]::Create();'..
            'try{[Console]::Write([BitConverter]::ToString($h.ComputeHash($s)).Replace("-",""))}finally{$s.Dispose();$h.Dispose()}'}
        or {'sha256sum','--',file}
    mp.command_native_async({name='subprocess',args=args,capture_stdout=true,capture_stderr=true,playback_only=false},function(ok,result)
        local hash=ok and result and result.status==0 and (result.stdout or ''):match('^%s*(%x+)')
        callback(hash and hash:lower()==expected)
    end)
end

-- Only a pinned digest permits resuming a partial response. The mutable
-- latest/sync URL always starts fresh. A refused range gets one clean retry.
local function fetch_asset(url,dst,size,digest,done)
    local function run(resume)
        local args={curl_bin(),'--disable','-fsSL','--retry','2','--connect-timeout','20',
            '--speed-limit','1024','--speed-time','60','--max-time','1800'}
        if resume then args[#args+1]='-C';args[#args+1]='-' end
        for _,v in ipairs({'-o',dst,url}) do args[#args+1]=v end
        mp.command_native_async({name='subprocess',args=args,capture_stderr=true,playback_only=false},function(ok,res)
            local status=res and res.status
            if digest and not X.quitting and (status==18 or status==28 or status==56) and resume==nil then
                local info=utils.file_info(dst)
                if info and info.size>0 and info.size<size then
                    X.activity_log('Update','Resuming download')
                    return run(true)
                end
            elseif resume and (status==33 or status==36) and not X.quitting then
                os.remove(dst);return run(false)
            end
            if (not ok or status~=0) and X.activity_log then
                X.activity_log('Update',status==28 and 'Download timed out' or 'Update download failed')
            end
            done(ok,res)
        end)
    end
    run()
end

local pending_room
local function confirm_room(action)
    if not is_win or not X.jam_room then return false end
    local room,opening=X.jam_room()
    if not room and not opening then return false end
    if opening or X.sharing_active and X.sharing_active() or X.server_proxy_active and X.server_proxy_active() then
        toast(blocked_message);return true
    end
    pending_room={room=room,action=action}
    set_mode('sync-confirm')
    return true
end
function X.update_install(automatic)
    local u=X.updater
    automatic=automatic==true
    if sync_busy then return end
    if u.state=='updated' then relaunch_kairo();return end
    if X.update_primary_busy() then return end
    if not automatic and confirm_room('update') then return end
    if not automatic and update_blocked() then toast(blocked_message);return end
    local digest=u.patch_digest
    if automatic then
        if u.refresh or not u.is_patch or not digest or not auto_install_ready()
            or u.auto_attempt==u.latest and mp.get_time()<(u.auto_retry_at or 0) then return end
        u.auto_attempt=u.latest
        u.auto_retry_at=mp.get_time()+15*60
    end
    if not u.asset_url then open_release_page();return end
    u.state='downloading';u.downloaded=0;u.progress=0
    toast(label('更新をダウンロードしています…','Downloading update '..(u.latest or '')..'…'))
    dirty=true
    local tag=(u.latest or 'latest'):gsub('[^%w%._%-]','')
    if u.is_patch then
        local dst=temp_path('KAIRO-Patch-'..tag,'.tar.gz')
        os.remove(dst)
        start_progress(dst,u.asset_size)
        fetch_asset(u.asset_url,dst,u.asset_size,digest,function(ok,res)
            stop_progress()
            if not ok or not res or res.status~=0 or not download_complete(dst,u.asset_size) then
                os.remove(dst);u.state='available'
                toast(label('ダウンロードに失敗しました','Update download failed'))
                dirty=true;return
            end
            local function install(verified)
                if not verified or X.quitting or automatic and not auto_install_ready() then
                    os.remove(dst);u.state='available';dirty=true
                    if verified then
                        u.auto_attempt=nil
                    else
                        toast(label('更新の検証に失敗しました','Update verification failed'))
                    end
                    return
                end
                u.progress=1;apply_patch(dst,u.latest or tag,automatic)
            end
            if digest then verify_patch_digest(dst,digest,install) else install(true) end
        end)
        return
    end
    if is_win then
        local stem=(u.asset_name or 'KAIRO-Setup.exe'):gsub('%.exe$','')
        local dst=temp_path(stem..'-'..tag,'.exe')
        os.remove(dst)
        start_progress(dst,u.asset_size)
        local expected=u.installer and u.installer.digest
        fetch_asset(u.asset_url,dst,u.asset_size,expected,function(ok,res)
            stop_progress()
            if not ok or not res or res.status~=0 or not download_complete(dst,u.asset_size) then
                os.remove(dst);u.state='available'
                toast(label('ダウンロードに失敗しました','Update download failed'))
                dirty=true;return
            end
            local function launch(verified)
                if not verified or X.quitting or update_blocked() then
                    os.remove(dst);u.state='available';dirty=true
                    toast(not verified and 'Update verification failed' or blocked_message)
                    return
                end
                u.progress=1;u.state='installing'
                toast(label('インストーラーを起動しています…','Launching KAIRO updater…'))
                dirty=true
                local args=u.setup_fallback and {dst} or {dst,'/SILENT','/CLOSEAPPLICATIONS','/RESTARTAPPLICATIONS'}
                mp.command_native_async({name='subprocess',args=args,detach=true,playback_only=false},function(ok,res)
                    if u.setup_fallback or not ok or not res or res.status~=0 then
                        if u.state=='installing' then u.state='available';dirty=true end
                    else
                        mp.add_timeout(15,function()
                            if u.state=='installing' and not X.quitting then u.state='available';dirty=true end
                        end)
                    end
                end)
            end
            if expected then verify_patch_digest(dst,expected,launch) else launch(true) end
        end)
    else
        local tar_path=temp_path('KAIRO-Linux-'..tag,'.tar.gz')
        local ext_dir=temp_path('kairo-update-'..tag)
        os.remove(tar_path)
        start_progress(tar_path,u.asset_size)
        local cmd='set -e; curl -fsSL --retry 2 -o "$1" "$2"; rm -rf "$3"; mkdir -p "$3"; tar -xzf "$1" -C "$3"; bash "$3/KAIRO-Linux/install.sh" --no-prompt --config-dir "$4"; rm -rf "$1" "$3"'
        mp.command_native_async({name='subprocess',args={'bash','-c',cmd,'_',tar_path,u.asset_url,ext_dir,path('~~/')},capture_stdout=true,capture_stderr=true,playback_only=false},function(ok,res)
            stop_progress()
            if not ok or not res or res.status~=0 then
                u.state='available'
                toast(label('更新の適用に失敗しました','Update install failed'))
                dirty=true;return
            end
            u.state='updated'
            toast(label('更新が完了しました — 再起動しています…','Updated to '..(u.latest or 'latest')..' — restarting…'))
            dirty=true
            mp.add_timeout(0.8,relaunch_kairo)
        end)
    end
end

function X.draw_update_confirm()
    local u=X.updater
    local w,h=X.layout.dialog(700,410)
    local x,y=frame(w,h,'ソフトウェア更新','UPDATE AVAILABLE')
    local clip={x+20,y+52,x+w-20,y+h-60}
    txt(x+20,y+60,u.title or ('KAIRO '..(u.latest or '')),16,C.pearl,7,EN,clip,true)
    local sz=fmt_size(u.asset_size)
    local kind_tag=u.is_patch and label('高速パッチ','Instant patch') or (u.asset_name or '')
    local sub=KAIRO_VERSION..'  ->  '..(u.latest or '')..(kind_tag~='' and ('   •   '..kind_tag) or '')..(sz~='' and (' ('..sz..')') or '')
    txt(x+20,y+84,sub,11,C.jade,7,NUM,clip)
    X.divider(x+20,y+106,w-40)
    local body_bottom=(u.state=='downloading' or u.state=='installing' or u.state=='updated') and (y+h-92) or (y+h-56)
    local ly=y+116
    if u.state=='available' and has_session() then
        local warning=label(restart_warning_j,restart_warning_e)
        for _,line in ipairs(X.wrap_readable(warning,w-44,11,EN,false)) do
            txt(x+20,ly,line,11,C.jade,7,EN,{x+20,ly,x+w-20,ly+16},false,true)
            ly=ly+17
        end
        ly=ly+7
    end
    local notes=u.notes or {}
    if #notes==0 then
        txt(x+20,ly,label('新しいリリースをインストールしますか？','Download and install this release?'),12,C.mute,7,EN,clip)
    else
        for _,line in ipairs(notes) do
            local wrapped=X.wrap_readable and X.wrap_readable(line,w-44,11,EN,false) or {line}
            for _,wl in ipairs(wrapped) do
                if ly+17<=body_bottom then
                    txt(x+20,ly,wl,11,C.pearl,7,EN,{x+20,ly,x+w-20,ly+18},false,true)
                    ly=ly+18
                end
            end
        end
    end
    if u.state=='downloading' or u.state=='installing' or u.state=='updated' then
        local py=y+h-84;local pw=w-40
        local pct=u.state=='downloading' and (u.progress or 0) or 1
        local status_txt=u.state=='downloading' and (label('ダウンロード中… ','Downloading… ')..string.format('%d%%',math.floor(pct*100))..(u.asset_size>0 and ('  ('..fmt_size(u.downloaded)..' / '..fmt_size(u.asset_size)..')') or '')) or (u.state=='installing' and label('更新を適用中…','Installing update…') or label('更新が完了しました','Update installed — ready to restart'))
        txt(x+20,py,status_txt,10,C.jade,7,NUM,{x+20,py,x+w-20,py+16})
        rect(x+20,py+19,pw,6,C.deep);rect(x+20,py+19,pw,1,C.line)
        rect(x+20,py+19,math.floor(pw*clamp(pct,0,1)),6,C.jade)
    end
    local busy=X.update_primary_busy()
    local primary_j=u.state=='updated' and '再起動' or busy and '処理中' or '今すぐ更新'
    local primary_e=u.state=='updated' and 'Restart now' or busy and 'Updating…' or 'Update now'
    if u.setup_fallback and u.state=='available' then primary_j,primary_e='セットアップを開く','Open Setup' end
    soft(x+8,y+h-43,w-16,{
        {'閉じる','Later',back,sel==1},
        {'GitHub','Open on GitHub',open_release_page,sel==2},
        {primary_j,primary_e,X.update_install,sel==3,disabled=busy}
    })
end

function X.update_action()
    local st=X.updater.state
    if st=='available' or st=='downloading' or st=='installing' or st=='updated' then
        set_mode('update-confirm')
    else
        X.update_check(true)
    end
end

function X.github_sync_status()
    if sync_busy then return label('同期中…','Syncing…') end
    return label('今すぐ同期','Sync now')
end

local function start_github_sync()
    if sync_busy or X.updater.state=='downloading' or X.updater.state=='installing' then return end
    if update_blocked() then toast(blocked_message);return end
    sync_busy=true;dirty=true
    X.activity_log('Sync','Download started')
    toast(label('GitHub から最新を取得しています…','Syncing latest from GitHub…'))
    local patch_url='https://github.com/'..repo..'/releases/latest/download/KAIRO-Patch.tar.gz'
    local dst=temp_path('kairo-github-sync','.tar.gz')
    os.remove(dst)
    fetch_asset(patch_url,dst,nil,nil,function(ok,res)
        if not ok or not res or res.status~=0 or not download_complete(dst) then
            os.remove(dst);sync_busy=false;dirty=true
            X.activity_log('Sync','GitHub sync failed','Download exit '..tostring(res and res.status or 'unknown')..
                (res and res.status==28 and ' | Timeout. Retry on a stable connection' or ' | Check connection and disk space'),'error')
            toast(label('GitHub からの同期に失敗しました','GitHub sync failed'))
            return
        end
        apply_archive(dst,nil,function(ok2,res2)
            os.remove(dst)
            dirty=true
            if not ok2 or not res2 or res2.status~=0 then
                sync_busy=false
                report_failure(res2,true)
                return
            end
            X.activity_log('Sync','Update applied')
            toast(label('GitHub と同期しました — 再起動しています…','Synced with GitHub — restarting…'))
            mp.add_timeout(0.8,relaunch_kairo)
        end)
    end)
end

function X.github_sync()
    if sync_busy or X.updater.state=='downloading' or X.updater.state=='installing' then return end
    pending_room=nil
    if confirm_room('sync') then return end
    if has_session() then set_mode('sync-confirm')
    else start_github_sync() end
end

function X.github_sync_rows()
    return {
        {title='Later',fn=function() pending_room=nil;back() end},
        {title=pending_room and (pending_room.action=='update' and 'Leave and update' or 'Leave and sync') or 'Sync and restart',fn=function()
            local request=pending_room;pending_room=nil
            back()
            if not request then start_github_sync();return end
            if X.jam_room()~=request.room or X.sharing_active and X.sharing_active() or X.server_proxy_active and X.server_proxy_active() then
                toast(blocked_message);return
            end
            X.jam_leave()
            -- Give the peer its normal close grace period, then recheck all
            -- guards. Never tear down a second room opened in the meantime.
            mp.add_timeout(2.5,function()
                if X.quitting or update_blocked() then return end
                if request.action=='update' then X.update_install(false) else start_github_sync() end
            end)
        end}
    }
end

function X.draw_sync_confirm()
    local w,h=X.layout.dialog(600,pending_room and 226 or 192)
    local updating=pending_room and pending_room.action=='update'
    local x,y=frame(w,h,updating and '更新' or 'GitHub 同期',updating and 'UPDATE' or 'GITHUB SYNC')
    local main,sub,face,sub_face=names(restart_warning_j,restart_warning_e)
    if pending_room then
        main,sub,face,sub_face=names('ルームを退出して再起動します。ホストの場合は全員の接続が終了します。',
            'Leave this room and restart KAIRO? If you are hosting, the room will end for everyone.')
    end
    local ty=y+57
    if pending_room then
        local host=pending_room.room.role=='host'
        local heading=host and X.language_text('ルームを終了','End room') or X.language_text('ルームから退出','Leave room')
        bevel(x+14,y+51,w-28,h-105,C.deep,C.panel,0)
        rect(x+14,y+51,3,h-105,C.amber)
        X.label(x+26,y+65,heading,15,C.amber,4,EN,{x+22,y+52,x+w-22,y+78},true,true)
        ty=y+80
    end
    local function warning(text,ink,font,size)
        for _,line in ipairs(X.wrap_readable(text,w-40,size,font,false)) do
            txt(x+20,ty,line,size,ink,7,font,{x+18,ty,x+w-18,y+h-50},false,true)
            ty=ty+size+3
        end
    end
    warning(main,C.pearl,face,13)
    if sub then ty=ty+5;warning(sub,C.mute,sub_face,11) end
    local rows=X.github_sync_rows()
    soft(x+10,y+h-44,w-20,{
        {'あとで','Later',rows[1].fn,sel==1},
        {pending_room and (updating and '退出して更新' or '退出して同期') or '同期して再起動',rows[2].title,rows[2].fn,sel==2}
    })
end

local function automatic_updates()
    if prefs and prefs.auto_update_check~='no' then
        if mp.get_time()>=next_auto_check then X.update_check(false) end
        if auto_install_ready() then
            if X.updater.state=='available' and not X.updater.refresh then X.update_install(true)
            elseif X.updater.state=='updated' and X.updater.auto_restart then relaunch_kairo() end
        end
    end
end
mp.add_timeout(6,automatic_updates)
mp.add_periodic_timer(15,automatic_updates)
