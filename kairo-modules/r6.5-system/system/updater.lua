local is_win=package.config:sub(1,1)=='\\'
local repo='dnuow/kairo'
local api_url='https://api.github.com/repos/'..repo..'/releases/latest'

local function label(j,e)
    return X.language_text and X.language_text(j,e) or e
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

local function desired_asset()
    if not is_win then return 'KAIRO-Linux.tar.gz','linux' end
    local rt=read(path('~~/kairo-runtime.json'))
    local v=type(rt)=='table' and type(rt.variant)=='string' and rt.variant:lower() or 'full'
    if v=='lite' then return 'KAIRO-Setup-Lite.exe','lite' end
    if v=='ui' then return 'KAIRO-Setup-UI-Only.exe','ui' end
    return 'KAIRO-Setup.exe','full'
end

local function clean_notes(body)
    local lines={}
    for raw in (tostring(body or '')..'\n'):gmatch('(.-)\n') do
        local s=raw:gsub('\r',''):gsub('^#+%s*',''):gsub('%*%*',''):gsub('`',''):match('^%s*(.-)%s*$')
        if s~='' and not s:match('^|') and not s:match('^```') then
            lines[#lines+1]=s
            if #lines>=8 then break end
        end
    end
    return lines
end

X.updater={state='idle',latest=nil,title=nil,notes={},variant='full',asset_name=nil,asset_url=nil,page_url='https://github.com/'..repo..'/releases/latest',err=nil}

function X.update_status_text()
    local u=X.updater
    if u.state=='checking' then return label('確認中…','Checking…') end
    if u.state=='downloading' then return label('ダウンロード中…','Downloading…') end
    if u.state=='installing' then return label('更新を適用中…','Installing…') end
    if u.state=='available' and u.latest then return label(u.latest..' へ更新','Update to '..u.latest) end
    if u.state=='updated' and u.latest then return label('更新完了（再起動）','Updated ('..u.latest..')') end
    if u.state=='uptodate' then return label('最新 ('..KAIRO_VERSION..')','Up to date') end
    if u.state=='error' then return label('確認失敗','Check failed') end
    return label('今すぐ確認','Check now')
end

function X.update_check(manual)
    local u=X.updater
    if u.state=='checking' or u.state=='downloading' or u.state=='installing' then return end
    u.state='checking';u.err=nil
    if X.invalidate then X.invalidate() end
    local args={curl_bin(),'-fsSL','--max-time','8','-H','User-Agent: KAIRO-Updater','-H','Accept: application/vnd.github+json',api_url}
    mp.command_native_async({name='subprocess',args=args,capture_stdout=true,capture_stderr=true,playback_only=false},function(ok,res)
        if not ok or not res or res.status~=0 or not res.stdout or res.stdout=='' then
            u.state=manual and 'error' or 'idle'
            u.err='network'
            if manual then toast(label('更新の確認に失敗しました','Could not check for updates')) end
            if X.invalidate then X.invalidate() end
            return
        end
        local data=utils.parse_json(res.stdout)
        if type(data)~='table' or type(data.tag_name)~='string' then
            u.state=manual and 'error' or 'idle'
            if manual then toast(label('更新情報を読み取れませんでした','Invalid update response')) end
            if X.invalidate then X.invalidate() end
            return
        end
        u.page_url=type(data.html_url)=='string' and data.html_url or u.page_url
        local want,variant=desired_asset()
        local fallback=is_win and 'KAIRO-Setup.exe' or 'KAIRO-Linux.tar.gz'
        local asset_url,fallback_url=nil,nil
        if type(data.assets)=='table' then
            for _,a in ipairs(data.assets) do
                if type(a)=='table' and type(a.browser_download_url)=='string' then
                    if a.name==want then asset_url=a.browser_download_url end
                    if a.name==fallback then fallback_url=a.browser_download_url end
                end
            end
        end
        u.variant=variant
        u.asset_name=asset_url and want or fallback
        if is_newer(data.tag_name,KAIRO_VERSION) then
            u.state='available'
            u.latest=data.tag_name
            u.title=type(data.name)=='string' and data.name~='' and data.name or ('KAIRO '..data.tag_name)
            u.notes=clean_notes(data.body)
            u.asset_url=asset_url or fallback_url
            toast(label('新しいバージョンがあります: '..data.tag_name..'（設定 → 情報）','Update available: '..data.tag_name..' (Settings -> System)'))
        else
            u.state='uptodate'
            u.latest=data.tag_name
            u.title=nil
            u.notes={}
            u.asset_url=nil
            if manual then toast(label('KAIRO は最新です ('..KAIRO_VERSION..')','KAIRO is up to date ('..KAIRO_VERSION..')')) end
        end
        if X.invalidate then X.invalidate() end
    end)
end

function X.update_install()
    local u=X.updater
    if u.state=='downloading' or u.state=='installing' then return end
    if mode=='update-confirm' then back() end
    if not u.asset_url then
        local open_args=is_win and {'cmd','/c','start','',u.page_url} or {'xdg-open',u.page_url}
        mp.command_native_async({name='subprocess',args=open_args,playback_only=false},function() end)
        toast(label('リリースページを開きました','Opened GitHub release page'))
        return
    end
    u.state='downloading'
    toast(label('更新をダウンロードしています…','Downloading update '..(u.latest or '')..'…'))
    if X.invalidate then X.invalidate() end
    local tag=(u.latest or 'latest'):gsub('[^%w%._%-]','')
    if is_win then
        local stem=(u.asset_name or 'KAIRO-Setup.exe'):gsub('%.exe$','')
        local dst=utils.join_path(temp_dir(),stem..'-'..tag..'.exe')
        local args={curl_bin(),'-fsSL','--retry','2','-o',dst,u.asset_url}
        mp.command_native_async({name='subprocess',args=args,capture_stderr=true,playback_only=false},function(ok,res)
            if not ok or not res or res.status~=0 or not utils.file_info(dst) then
                u.state='available'
                toast(label('ダウンロードに失敗しました','Update download failed'))
                if X.invalidate then X.invalidate() end
                return
            end
            u.state='installing'
            toast(label('インストーラーを起動しています…','Launching KAIRO updater…'))
            if X.invalidate then X.invalidate() end
            mp.command_native_async({name='subprocess',args={dst,'/CLOSEAPPLICATIONS','/RESTARTAPPLICATIONS'},detach=true,playback_only=false},function() end)
        end)
    else
        local tar_path=utils.join_path(temp_dir(),'KAIRO-Linux-'..tag..'.tar.gz')
        local ext_dir=utils.join_path(temp_dir(),'kairo-update-'..tag)
        local cmd='set -e; curl -fsSL --retry 2 -o "$1" "$2"; rm -rf "$3"; mkdir -p "$3"; tar -xzf "$1" -C "$3"; bash "$3/KAIRO-Linux/install.sh"; rm -rf "$1" "$3"'
        mp.command_native_async({name='subprocess',args={'bash','-c',cmd,'_',tar_path,u.asset_url,ext_dir},capture_stdout=true,capture_stderr=true,playback_only=false},function(ok,res)
            if not ok or not res or res.status~=0 then
                u.state='available'
                toast(label('更新の適用に失敗しました','Update install failed'))
                if X.invalidate then X.invalidate() end
                return
            end
            u.state='updated'
            toast(label('更新が完了しました（再起動してください）','Updated to '..(u.latest or 'latest')..' — restart KAIRO'))
            if X.invalidate then X.invalidate() end
        end)
    end
end

function X.draw_update_confirm()
    local u=X.updater
    local w,h=math.min(680,W-24),math.min(360,H-24)
    local x,y=frame(w,h,'ソフトウェア更新','UPDATE AVAILABLE')
    local clip={x+20,y+52,x+w-20,y+h-56}
    txt(x+20,y+60,u.title or ('KAIRO '..(u.latest or '')),16,C.pearl,7,EN,clip,true)
    local sub=KAIRO_VERSION..'  ->  '..(u.latest or '')..(u.asset_name and ('   •   '..u.asset_name) or '')
    txt(x+20,y+84,sub,11,C.jade,7,NUM,clip)
    rect(x+20,y+106,w-40,1,C.line)
    local ly=y+116
    local notes=u.notes or {}
    if #notes==0 then
        txt(x+20,ly,label('新しいリリースをインストールしますか？','Download and install this release?'),12,C.mute,7,EN,clip)
    else
        for _,line in ipairs(notes) do
            if ly+18<=y+h-58 then
                txt(x+20,ly,line,11,C.pearl,7,EN,{x+20,ly,x+w-20,ly+19},false,true)
                ly=ly+20
            end
        end
    end
    soft(x+8,y+h-43,w-16,{{'取消','Cancel',back,sel==1},{'更新','Download & Install',X.update_install,sel==2}})
end

function X.update_action()
    if X.updater.state=='available' then
        set_mode('update-confirm')
    else
        X.update_check(true)
    end
end

mp.add_timeout(6,function()
    if prefs and prefs.auto_update_check~='no' then
        X.update_check(false)
    end
end)
