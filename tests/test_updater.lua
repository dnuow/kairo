-- Pure Lua regression checks: no downloads, writes, or process launches.
local source='kairo-modules/system/system/updater.lua'
local checks=0
local function check(ok,message)
    checks=checks+1
    assert(ok,message)
end

local function fixture(windows,variant,config)
    local commands,timers,toasts,opened={},{},{},{}
    local cfg=config or (windows and 'C:/Users/QA/KAIRO config/' or '/tmp/KAIRO config/')
    local file_info={size=100}
    local runtime={mpv=windows and 'C:/Programs/mpv.exe' or '/opt/test/mpv',variant=variant or 'full'}
    local response
    local env=setmetatable({
        X={activity_log=function() end},prefs={auto_update_check='no'},KAIRO_VERSION='0.6.10',
        idle=function() return true end,gn=function(_,default) return default end,
        set_mode=function() end,back=function() end,
        package={config=windows and '\\\n;\n?\n!\n-' or '/\n;\n?\n!\n-'},
        clamp=function(n,a,b) return math.max(a,math.min(n,b)) end,
        path=function(s) return s:gsub('^~~/',cfg) end,
        read=function() return runtime end,
        write=function() return true end,
        toast=function(s) toasts[#toasts+1]=s end,
        utils={
            getpid=function() return 42 end,
            join_path=function(a,b) return a..'/'..b end,
            parse_json=function() return response end,
            file_info=function() return file_info end,
        },
        mp={
            get_time=function() return 0 end,
            command_native=function(spec) commands[#commands+1]={spec=spec};return {status=runtime.probe_status or 0} end,
            command_native_async=function(spec,callback) commands[#commands+1]={spec=spec,callback=callback} end,
            add_timeout=function(delay,callback) timers[#timers+1]={delay=delay,callback=callback} end,
            add_periodic_timer=function() return {kill=function() end} end,
            commandv=function(...) commands[#commands+1]={argv={...}} end,
        },
        os={getenv=function() return nil end,remove=function() return true end},
    },{__index=_G})
    env.X.language_text=function(_,english) return english end
    env.X.open_url=function(url) opened[#opened+1]=url end
    env.X.invalidate=function() end
    local chunk
    if setfenv then chunk=assert(loadfile(source));setfenv(chunk,env)
    else chunk=assert(loadfile(source,'t',env)) end
    chunk()
    local f={env=env,commands=commands,timers=timers,toasts=toasts,opened=opened,cfg=cfg,runtime=runtime,file_info=file_info}
    function f.release(assets,tag,body)
        response={tag_name=tag or 'v0.6.11',name='KAIRO',body=body or 'Release notes',assets=assets,html_url='https://github.com/dnuow/kairo/releases/test'}
        env.X.update_check(true)
        commands[#commands].callback(true,{status=0,stdout='release fixture'})
    end
    return f
end

local function asset(name)
    return {name=name,size=100,browser_download_url='https://github.com/dnuow/kairo/releases/download/test/'..name}
end

do
    local f=fixture(true)
    local x=f.env.X
    f.timers[1].callback()
    check(#f.commands==0,'Startup opt-out sends no network request')
    f.env.prefs.auto_update_check=nil
    f.timers[1].callback()
    check(#f.commands==1,'Startup checks by default')
    local patch=asset('KAIRO-Patch.tar.gz')
    patch.digest='sha256:'..string.rep('a',64)
    local rev=string.rep('b',40)
    local body='<!-- kairo-release-source:'..rev..' -->'
    local t=fixture(true)
    t.env.X.build_info={modified=false,revision=string.rep('c',40)}
    t.release({patch},'v0.6.10',body)
    check(t.env.X.updater.state=='available' and t.env.X.updater.refresh,'Same-version refresh detected')
    t.env.prefs.auto_update_check='yes';t.env.prefs.auto_update_install='yes'
    local before=#t.commands
    t.env.X.update_install(true)
    check(#t.commands==before,'Refresh waits for confirmation')
    t.env.X.build_info.revision=rev
    t.release({patch},'v0.6.10',body)
    check(t.env.X.updater.state=='uptodate','No refresh loop after update')
    for _,stamp in ipairs({0,99,100,101}) do
        local dated=fixture(true)
        dated.env.X.build_info={modified=false,revision=string.rep('c',40),source_epoch=100}
        local extra=stamp==0 and '' or ('<!-- kairo-release-epoch:'..stamp..' -->')
        dated.release({patch},'v0.6.10',body..extra)
        check(dated.env.X.updater.state==(stamp>100 and 'available' or 'uptodate'),'Same-version ordering '..stamp)
    end
end

do
    local f=fixture(true)
    f.env.X.psquote=function(s) return "'"..s.."'" end
    local patch,setup=asset('KAIRO-Patch.tar.gz'),asset('KAIRO-Setup.exe')
    patch.digest='sha256:'..string.rep('a',64);setup.digest='sha256:'..string.rep('b',64)
    f.release({patch,setup});f.env.X.update_install()
    f.file_info.size=30
    f.commands[#f.commands].callback(true,{status=28})
    local range=f.commands[#f.commands]
    assert(table.concat(range.spec.args,' '):find('-C -',1,true))
    range.callback(true,{status=33})
    assert(not table.concat(f.commands[#f.commands].spec.args,' '):find('-C -',1,true))
    f.file_info.size=100
    f.commands[#f.commands].callback(true,{status=0})
    f.commands[#f.commands].callback(true,{status=0,stdout=string.rep('a',64)})
    f.commands[#f.commands].callback(false,{status=1})
    assert(f.env.X.updater.setup_fallback and f.env.X.updater.state=='available')
    f.env.X.update_install()
    f.commands[#f.commands].callback(true,{status=0})
    f.commands[#f.commands].callback(true,{status=0,stdout=string.rep('b',64)})
    assert(f.commands[#f.commands].spec.detach and #f.commands[#f.commands].spec.args==1)
end

for _,case in ipairs({
    {true,'full','KAIRO-Setup.exe'},
    {true,'lite','KAIRO-Setup-Lite.exe'},
    {true,'ui','KAIRO-Setup-UI-Only.exe'},
    {false,'full','KAIRO-Linux.tar.gz'},
}) do
    local f=fixture(case[1],case[2]);f.release({asset(case[3])})
    check(f.env.X.updater.state=='available','New release should be available')
    check(f.env.X.updater.asset_name==case[3],'Preserve requested installation variant')
    check(f.env.X.updater.asset_url~=nil,'Matching installer should be selected')
    f=fixture(case[1],case[2]);f.release({asset(case[3]),asset('KAIRO-Patch.tar.gz')})
    check(f.env.X.updater.is_patch==true,'Prefer compatible UI patch')
end

do
    local f=fixture(true,'portable')
    f.release({asset('KAIRO-Portable.zip'),asset('KAIRO-Setup.exe'),asset('KAIRO-Patch.tar.gz')})
    check(f.env.X.updater.is_patch and not f.env.X.updater.installer,'Portable uses only the app patch')
end
for _,variant in ipairs({'lite','ui','portable'}) do
    local f=fixture(true,variant);f.release({asset('KAIRO-Setup.exe')})
    check(f.env.X.updater.asset_url==nil,'Do not replace '..variant..' with full installer')
    f.env.X.update_install()
    check(#f.opened==1,'Missing installer opens release page')
end

do
    local f=fixture(false);f.release({asset('KAIRO-Linux.tar.gz')})
    f.env.X.update_install()
    local install=f.commands[#f.commands]
    check(install.spec.args[8]==f.cfg,'Linux install receives the active configuration directory as argv')
    check(install.spec.args[3]:find('--config-dir "$4"',1,true)~=nil,'Linux install quotes the configuration argument')
    install.callback(true,{status=0})
    check(f.env.X.updater.state=='updated','Successful install is ready to restart')
    f.runtime.probe_status=1
    f.timers[#f.timers].callback()
    local probe=f.commands[#f.commands]
    check(probe.spec.args[5]==f.runtime.mpv,'Restart checks selected mpv executable')
    check(not f.env.X.relaunch_when_saved,'Failed preflight keeps the current process open')
    check(f.toasts[#f.toasts]=='Could not restart KAIRO','Failed restart is visible')
    f.runtime.probe_status=0
    f.env.X.update_install()
    check(f.commands[#f.commands].argv[1]=='quit','Linux begins shutdown before launching the replacement')
    local before=#f.commands
    f.env.X.update_install()
    check(#f.commands==before,'A pending Linux restart is not scheduled twice')
    f.env.X.relaunch_when_saved()
    local launch=f.commands[#f.commands]
    check(launch.spec.detach and launch.spec.args[1]==f.runtime.mpv,'Linux prepares a detached launch after shutdown saves')
    check(launch.spec.args[2]=='--config-dir='..f.cfg:sub(1,-2),'Restart preserves custom configuration directory')
end

do
    local f=fixture(false);f.release({asset('KAIRO-Linux.tar.gz')},'v0.6.8')
    check(f.env.X.updater.state=='uptodate','Older release is not offered as an update')
    check(f.env.X.updater.asset_url==nil,'Older release cannot be downloaded as an update')
end

for _,windows in ipairs({false,true}) do
    local cfg=windows and 'C:/QA/space $ [review]/' or "/tmp/space ' $ [review]/"
    local f=fixture(windows,'ui',cfg);f.release({asset('KAIRO-Patch.tar.gz')})
    f.env.X.update_install()
    local download=f.commands[#f.commands]
    local command_count=#f.commands
    f.file_info.size=99;download.callback(true,{status=0})
    check(#f.commands==command_count and f.env.X.updater.state=='available','Truncated patch never starts extraction')
    check(f.toasts[#f.toasts]=='Update download failed','Truncated patch failure is visible')
    f.file_info.size=100;f.env.X.update_install();f.commands[#f.commands].callback(true,{status=0})
    local install=f.commands[#f.commands]
    local args=install.spec.args
    if windows then
        check(args[1]=='powershell.exe' and args[5]=='-File','Windows patch invokes a script file without command interpolation')
        check(args[6]==cfg..'kairo-modules/system/assets/apply-update.ps1','Windows patch uses the installed transactional helper')
        check(args[9]=='-ConfigDir' and args[10]==cfg:sub(1,-2),'Windows patch passes the active config directory separately')
        check(args[11]=='-ExpectedVersion' and args[12]=='0.6.11','Windows patch validates the advertised version')
        check(args[13]=='-MinimumVersion' and args[14]=='0.6.10','Windows apply cannot move below the running version')
    else
        check(args[1]=='bash' and args[2]==cfg..'kairo-modules/system/assets/apply-update.sh','Linux patch invokes the installed transactional helper')
        check(args[5]=='--config-dir' and args[6]==cfg:sub(1,-2),'Linux patch passes the literal configuration path separately')
        check(args[7]=='--expected-version' and args[8]=='0.6.11','Linux patch validates the advertised version')
    end
    local before=#f.timers
    install.callback(false,{status=1})
    check(f.env.X.updater.state=='available' and #f.timers==before,'Failed patch application never schedules restart')
    check(f.toasts[#f.toasts]=='Patch install failed','Failed patch application is visible')
    f.env.X.update_install();f.commands[#f.commands].callback(true,{status=0});f.commands[#f.commands].callback(true,{status=0})
    check(f.env.X.updater.state=='updated' and #f.timers==before+1,'Successful staged patch schedules restart')
    check(f.runtime.version=='0.6.11','Runtime version changes only after successful patch application')

    f=fixture(windows,'ui',cfg)
    before=#f.timers
    f.env.X.github_sync()
    command_count=#f.commands
    f.env.X.update_install()
    check(#f.commands==command_count and #f.opened==0,'Active sync prevents a concurrent update installation')
    f.commands[#f.commands].callback(true,{status=0})
    args=f.commands[#f.commands].spec.args
    check(args[1]==(windows and 'powershell.exe' or 'bash'),'GitHub sync uses the same transactional helper')
    check(#args==(windows and 12 or 6),'Sync does not invent a target version')
    if windows then
        check(args[11]=='-MinimumVersion' and args[12]=='0.6.10','Windows Sync sends its running version floor')
    end
    f.commands[#f.commands].callback(true,{status=1})
    check(#f.timers==before and f.toasts[#f.toasts]=='Could not apply GitHub sync','Failed sync does not restart the player')
    f.env.X.github_sync();f.file_info.size=0
    command_count=#f.commands;f.commands[#f.commands].callback(true,{status=0})
    check(#f.commands==command_count and f.toasts[#f.toasts]=='GitHub sync failed','Empty sync download never reaches the helper')
end

do
    local f=fixture(true,'full')
    local setup=asset('KAIRO-Setup.exe')
    setup.digest='sha256:'..string.rep('a',64)
    f.release({asset('KAIRO-Patch.tar.gz'),setup})
    f.env.X.update_install()
    f.commands[#f.commands].callback(true,{status=0})
    local before=#f.timers
    f.commands[#f.commands].callback(true,{status=1,stderr='KAIRO update failed: [OLDER_BUILD] older local fixture'})
    check(f.env.X.updater.is_patch and not f.env.X.updater.setup_fallback and #f.timers==before,
        'Older-build refusal must not offer a Setup fallback or restart')
end

do
    local f=fixture(true,'ui')
    f.release({asset('KAIRO-Patch.tar.gz')})
    local before=#f.commands
    f.env.X.sharing_active=function() return true end
    f.env.X.github_sync();f.env.X.update_install()
    check(#f.commands==before and f.toasts[#f.toasts]:find('sharing'),'Active sharing defers both Windows update paths')
    f.env.X.sharing_active=nil
    f.env.X.github_sync()
    f.env.X.server_proxy_active=function() return true end
    f.commands[#f.commands].callback(true,{status=0})
    check(#f.commands==before+1 and f.toasts[#f.toasts]:find('server playback'),'Recheck before replacing a busy helper')
    f.env.X.server_proxy_active=nil
    f.env.X.update_install()
    f.commands[#f.commands].callback(true,{status=0})
    f.commands[#f.commands].callback(true,{status=1,stderr='KAIRO update failed: [FILES_BUSY] private-path'})
    check(f.toasts[#f.toasts]=='Files in use or access denied. Close KAIRO and run Setup','Show actionable errors without private paths')
end

do
    local f=fixture(true,'lite');f.release({asset('KAIRO-Setup-Lite.exe')})
    f.env.X.update_install();f.file_info.size=99
    local command_count=#f.commands;f.commands[#f.commands].callback(true,{status=0})
    check(#f.commands==command_count and f.env.X.updater.state=='available','Truncated Windows installer is never launched')
end

do
    local f=fixture(true)
    local mode
    f.env.idle=function() return false end
    f.env.set_mode=function(v) mode=v end
    f.env.back=function() mode='settings' end
    f.env.X.github_sync()
    check(mode=='sync-confirm' and #f.commands==0,'Sync protects a current playback session')
    f.env.X.github_sync_rows()[1].fn()
    check(mode=='settings' and #f.commands==0,'Cancel leaves the session and update untouched')
    f.env.X.github_sync()
    f.env.X.github_sync_rows()[2].fn()
    check(mode=='settings' and #f.commands==1,'Confirmation starts Sync')
end

print(string.format('Updater: %d checks passed across Linux, Full, Lite and UI-only variants',checks))

do
    local f=fixture(true)
    local x=f.env.X
    local active={role='host'}
    x.jam_room=function() return active end
    x.jam_leave=function() active=nil end
    local page
    f.env.set_mode=function(v) page=v end
    x.github_sync()
    check(page=='sync-confirm' and #f.commands==0,'Host confirmation before Sync')
    x.github_sync_rows()[1].fn()
    check(active and #f.commands==0,'Cancel preserves active room')
    x.github_sync()
    x.github_sync_rows()[2].fn()
    check(not active and #f.commands==0,'Allow transport to close first')
    active={role='guest'}
    f.timers[#f.timers].callback()
    check(#f.commands==0,'Never update over a newly opened room')
    x.github_sync()
    x.github_sync_rows()[2].fn()
    f.timers[#f.timers].callback()
    check(#f.commands==1,'Start Sync after clean disconnect')
end
