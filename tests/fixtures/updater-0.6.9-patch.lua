-- Unchanged patch-apply functions from public commit a14c36de0d28055fe1d0705a040d41dcb1f45b71.
-- Fixture only: source path kairo-modules/r6.5-system/system/updater.lua.
-- Helpers/environment below are supplied by the integration test.
local function rm_tree(p)
    if not p or p=='' then return end
    if is_win then
        local wp=p:gsub('/','\\')
        mp.command_native({name='subprocess',args={'cmd.exe','/c','rmdir','/s','/q',wp},playback_only=false})
    else
        mp.command_native({name='subprocess',args={'rm','-rf',p},playback_only=false})
    end
end

local function swap_dir(src,dst)
    if is_win then
        return mp.command_native({name='subprocess',args={'cmd.exe','/c','move','/y',src:gsub('/','\\'),dst:gsub('/','\\')},playback_only=false})
    else
        return mp.command_native({name='subprocess',args={'mv','-f',src,dst},playback_only=false})
    end
end

local function apply_patch(tar_path,tag)
    local u=X.updater
    local cfg_dir=path('~~/'):gsub('[\\/]+$','')
    if is_win then cfg_dir=cfg_dir:gsub('/','\\') end
    local stage_dir=utils.join_path(temp_dir(),'kairo-patch-stage-'..tostring(os.time()))
    if is_win then stage_dir=stage_dir:gsub('/','\\') end
    rm_tree(stage_dir)
    if is_win then
        mp.command_native({name='subprocess',args={'cmd.exe','/c','mkdir',stage_dir},playback_only=false})
    else
        mp.command_native({name='subprocess',args={'mkdir','-p',stage_dir},playback_only=false})
    end
    u.state='installing';dirty=true
    local args={tar_bin(),'-xzf',tar_path,'-C',stage_dir}
    mp.command_native_async({name='subprocess',args=args,capture_stderr=true,playback_only=false},function(ok,res)
        os.remove(tar_path)
        local st_loader=utils.join_path(stage_dir,'scripts/kairo.lua')
        local st_mod=utils.join_path(stage_dir,'kairo-modules/r6.5-system')
        local st_boot=utils.join_path(st_mod,'core/bootstrap.lua')
        if not ok or not res or res.status~=0 or not utils.file_info(st_loader) or not utils.file_info(st_boot) then
            rm_tree(stage_dir)
            u.state='available'
            toast(label('パッチの適用に失敗しました','Patch verification failed'))
            dirty=true
            return
        end
        local dst_loader=utils.join_path(cfg_dir,'scripts/kairo.lua')
        local dst_mod=utils.join_path(cfg_dir,'kairo-modules/r6.5-system')
        local bak_loader=dst_loader..'.bak-update'
        local bak_mod=dst_mod..'.bak-update'
        os.remove(bak_loader);rm_tree(bak_mod)
        if utils.file_info(dst_loader) then os.rename(dst_loader,bak_loader) end
        if utils.file_info(dst_mod) then swap_dir(dst_mod,bak_mod) end
        local r1=swap_dir(st_loader,dst_loader)
        local r2=swap_dir(st_mod,dst_mod)
        if not r1 or r1.status~=0 or not r2 or r2.status~=0 or not utils.file_info(dst_loader) or not utils.file_info(utils.join_path(dst_mod,'core/bootstrap.lua')) then
            os.remove(dst_loader);rm_tree(dst_mod)
            if utils.file_info(bak_loader) then os.rename(bak_loader,dst_loader) end
            if utils.file_info(bak_mod) then swap_dir(bak_mod,dst_mod) end
            rm_tree(stage_dir)
            u.state='available'
            toast(label('パッチの適用に失敗し、元に戻しました','Patch install failed; rolled back'))
            dirty=true
            return
        end
        os.remove(bak_loader);rm_tree(bak_mod);rm_tree(stage_dir)
        local rt=read(path('~~/kairo-runtime.json'))
        if type(rt)=='table' then
            rt.version=tostring(tag):gsub('^v','')
            write(path('~~/kairo-runtime.json'),rt)
        end
        u.state='updated'
        toast(label('更新が完了しました — 再起動しています…','Updated to '..tostring(tag)..' — restarting…'))
        dirty=true
        mp.add_timeout(0.8,relaunch_kairo)
    end)
end

return apply_patch
