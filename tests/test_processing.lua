local checks=0
local function check(value,message) checks=checks+1;assert(value,message) end
local function fixture()
    local f={now=0,saves=0,writes=0,fail_save=false,files={},props={path='/first.mkv',['playlist-pos']=0,
        scale='spline36',dscale='mitchell',cscale='spline36',deband='no',interpolation='no',['video-sync']='audio',
        ['deband-iterations']=1,['deband-threshold']=24,['glsl-shaders']={'/custom/user.glsl'},
        ['current-vo']='gpu-next',['video-params/w']=640,['video-params/h']=360,
        ['osd-dimensions']={w=1280,h=720,ml=0,mr=0,mt=0,mb=0}}}
    f.files['/config/kairo-shaders/ArtCNN_C4F16.glsl']='//!DESC ArtCNN neutral test\n'
    local env=setmetatable({X={profile_defs={
        {name='Original',values=nil},{name='Balanced',values={scale='spline36',deband='no'}}},
        profile_keys={'scale','dscale','cscale','deband','deband-iterations','deband-threshold','interpolation','video-sync'},
        profile_original={},media_loaded=true,audio_only=false,key=function(value) return value:lower() end},
        prefs={av_profile='Original'},dirty=false,
        gp=function(key,default) if f.props[key]==nil then return default end;return f.props[key] end,
        gb=function(key) return f.props[key]==true end,
        gn=function(key,default) return tonumber(f.props[key]) or default end,
        path=function(value) return value:gsub('^~~/','/config/') end,
        toast=function(value) f.toast=value end,
        save_prefs=function() f.saves=f.saves+1;return not f.fail_save end,
        utils={file_info=function(file) return f.files[file] and {size=#f.files[file]} end},
        io={open=function(file)
            if not f.files[file] then return end
            return {read=function() return f.files[file] end,close=function() end}
        end},
        mp={get_time=function() return f.now end,
            get_property_native=function(key) return f.props[key] end,
            set_property=function(key,value)
                if f.fail_property==key then return false end
                f.writes=f.writes+1;f.props[key]=value;return true
            end,
            set_property_native=function(key,value)
                if f.fail_property==key then return false end
                f.writes=f.writes+1;f.props[key]=value;return true
            end},
    },{__index=_G})
    local chunk
    if setfenv then chunk=assert(loadfile('kairo-modules/system/media/processing.lua'));setfenv(chunk,env)
    else chunk=assert(loadfile('kairo-modules/system/media/processing.lua','t',env)) end
    chunk();f.X=env.X;f.env=env
    function f:status() self.now=self.now+1;return self.X.processing_status() end
    return f
end
do
    local f=fixture();check(f.X.profile('ArtCNN 16'),'A bundled profile applies')
    check(#f.props['glsl-shaders']==2 and f.props['glsl-shaders'][1]=='/custom/user.glsl','Selecting a profile preserves user shaders')
    check(f:status().state=='configured' and not f:status().active,'A selected shader is not advertised active without render evidence')
    f.props['vo-passes']={fresh={{desc='user shader: ArtCNN neutral test'}}}
    local status=f:status();check(status.state=='active' and status.passes==1,'The actual matching GPU pass proves active processing')
    check(status.upscaling and status.upscale_passes==1,'Upscaling status requires a matching enlargement pass')
    f.props['vo-passes']={fresh={{desc='bilinear scaler'}}}
    check(f:status().state=='inactive','Conditional shaders with no active pass are not called active')
    f.props['current-vo']='null'
    check(f:status().state=='unsupported','A headless renderer does not claim GPU upscaling')
end
do
    local f=fixture()
    f.files['/config/kairo-shaders/ArtCNN_C4F16.glsl']=string.rep(' ',140000)..'//!DESC ArtCNN late pass\n'
    f.X.profile('ArtCNN 16')
    f.props['vo-passes']={fresh={{desc='user shader: ArtCNN late pass'}}}
    check(f:status().passes==1,'Large shipped shader files include later pass descriptions in their bounded read')
end
for _,renderer in ipairs({'gpu','libmpv'}) do
    local f=fixture();f.props['current-vo']=renderer
    check(not f.X.profile('ArtCNN 16') and f.env.prefs.av_profile=='Original' and #f.props['glsl-shaders']==1,
        'ArtCNN does not execute unsupported compute shaders on the legacy '..renderer..' renderer')
    f.env.prefs.av_profile='ArtCNN 16'
    check(f:status().state=='unsupported','A persisted unsupported renderer/profile combination is reported accurately')
    local calls=0
    f.env.mp.commandv=function() calls=calls+1;return true end
    local file='/config/kairo-shaders/ArtCNN_C4F16.glsl'
    f.env.prefs.kairo_shaders={[file]=true}
    local function load_module(name)
        local chunk
        if setfenv then chunk=assert(loadfile('kairo-modules/system/'..name..'.lua'));setfenv(chunk,f.env)
        else chunk=assert(loadfile('kairo-modules/system/'..name..'.lua','t',f.env)) end
        chunk()
    end
    load_module('core/transfer')
    f.X.apply_shader_choices({})
    check(calls==0 and f.env.prefs.kairo_shaders[file] and #f.props['glsl-shaders']==1,
        'Saved ArtCNN choices stay saved without executing on '..renderer..' or disturbing the current chain')
    load_module('media/audio_video')
    f.X.shaders=function() return {{name='ArtCNN_C4F16.glsl',path=file}} end
    local row=f.X.shader_rows()[1];row.fn()
    check(row.value=='UNAVAILABLE' and calls==0 and f.saves==0 and f.toast=='ArtCNN requires the gpu-next video output.',
        'Manual shader selection explains the requirement without applying unsupported compute shaders')
end
do
    local f=fixture()
    local file='/config/kairo-shaders/ArtCNN_C4F16.glsl'
    local bundled='/config/kairo-modules/system/assets/shaders/ArtCNN_C4F16.glsl'
    local extension='#extension GL_EXT_shader_explicit_arithmetic_types_float16 : enable'
    local guard='#ifdef GL_EXT_shader_explicit_arithmetic_types_float16'
    local suffix='\n//!DESC ArtCNN compatibility fixture\n'
    f.files[file]=extension..'\n'..guard..suffix
    f.files[bundled]=guard..'\n'..extension..suffix
    check(f.X.shader_path(file)==bundled,'An exact previous stock shader uses the compatible Sync copy')
    local before=f.files[file]
    f.props['glsl-shaders']={'/custom/user.glsl',file}
    f.X.profile('ArtCNN 16')
    check(#f.props['glsl-shaders']==2 and f.props['glsl-shaders'][2]==bundled,
        'A stock shader already in the chain is replaced without adding a duplicate')
    check(f.files[file]==before,'Compatibility resolution never edits the installed shader')
    f.files[file]=before..'// personal change\n';f.X.shader_paths_reset()
    check(f.X.shader_path(file)==file,'Any user edit preserves the custom shader path')
    f.files[file]=nil;f.X.shader_paths_reset()
    check(f.X.shader_path(file)==bundled,'Sync can supply a missing bundled shader without writing a user file')
    f.files['/custom/ArtCNN_C4F16.glsl']=before
    check(f.X.shader_path('/custom/ArtCNN_C4F16.glsl')=='/custom/ArtCNN_C4F16.glsl','Matching filenames outside the managed folder remain user-owned')
end
do
    local f=fixture();f.X.profile('ArtCNN 16')
    local saves=f.saves
    for _,source in ipairs({'https://video.example/watch?v=one','kairo-media://saved/item','http://127.0.0.1:4567/room/live.m3u8'}) do
        f.X.processing_start_file();f.props.path=source
        f.props.scale='bilinear';f.props['glsl-shaders']={'/custom/source.glsl'}
        check(f.X.processing_media_loaded(),'Local, resolved web, server and room playback share profile application')
        check(f.props.scale=='ewa_lanczossharp' and #f.props['glsl-shaders']==2
            and f.props['glsl-shaders'][1]=='/custom/source.glsl','Post-load application preserves source-owned shaders')
        local writes=f.writes;f.X.processing_media_loaded()
        check(f.writes==writes and f.saves==saves,'Reconfiguration does not repeatedly reset shaders or write preferences')
    end
    f.props.scale='bilinear';f.X.processing_media_loaded()
    check(f.props.scale=='bilinear' and f:status().state=='configured','A later manual renderer change is preserved and reported truthfully')
end
do
    local f=fixture();f.X.profile('ArtCNN 16');f.X.compare_toggle()
    check(f:status().state=='bypassed' and #f.props['glsl-shaders']==1,'A/B disables owned processing and preserves the user chain')
    f.X.processing_start_file();f.X.processing_media_loaded()
    check(f.X.ab_saved~=nil and #f.props['glsl-shaders']==1,'A new media load does not silently cancel A/B comparison')
    f.X.compare_toggle();check(#f.props['glsl-shaders']==2,'A/B restores selected processing')
    f.X.profile('Original');check(#f.props['glsl-shaders']==1 and f.props['glsl-shaders'][1]=='/custom/user.glsl','Original removes only profile-owned shaders')
end
do
    local f=fixture();f.fail_save=true
    check(not f.X.profile('ArtCNN 16'),'A failed preference save is not reported as success')
    check(f.env.prefs.av_profile=='Original' and f.props.scale=='spline36' and #f.props['glsl-shaders']==1,'Failed save restores preference, renderer settings and user chain')
end
do
    local f=fixture();f.X.profile('ArtCNN 16')
    f.env.prefs.kairo_shaders={['/config/kairo-shaders/ArtCNN_C4F16.glsl']=true}
    f.X.profile('Original')
    check(#f.props['glsl-shaders']==2,'An explicit shader-manager choice survives changing profiles')
    local applied=0
    f.X.apply_shader_choices=function() applied=applied+1 end
    f.X.profile('Balanced');f.X.processing_start_file();f.X.processing_media_loaded()
    check(applied==1,'Saved shader-manager choices are reapplied after a resolved source finishes loading')
end
do
    local f=fixture();f.X.profile('Balanced')
    check(not f.X.profile('ArtCNN 32'),'Missing shader selection fails without changing the selected profile')
    check(f.env.prefs.av_profile=='Balanced' and f:status().active,'A failed alternative profile does not mislabel the working profile')
    f.X.audio_only=true;f.X.processing_start_file();f.props.scale='bilinear';f.X.processing_media_loaded()
    check(f.props.scale=='bilinear' and f:status().state=='idle','Album artwork does not trigger video processing')
end
do
    local f=fixture()
    for _,name in ipairs({'Cleanup','Ink'}) do
        f.files['/config/kairo-modules/system/assets/video/KAIRO_'..name..'.glsl']='//!DESC KAIRO '..name..'\n'
    end
    check(#f.X.profile_groups==2,'General and Anime')
    for i,list in ipairs(f.X.profile_groups) do
        for _,def in ipairs(list) do
            if def.name:match('^ArtCNN') or def.name:match('^Anime') then check(i==2,'Animation group') end
            if def.name=='Cinema' or def.name=='Film grain' then check(i==1,'Live action group') end
        end
    end
    check(f.X.profile('Cel cleanup') and tonumber(f.props['deband-threshold'])==32,'Cel cleanup enables its debanding')
    check(#f.props['glsl-shaders']==3,'Both cleanup passes coexist with user shaders')
    check(f.X.profile('Smooth motion') and f.props.interpolation=='yes','Motion interpolation enabled')
    check(tonumber(f.props['deband-threshold'])==24 and #f.props['glsl-shaders']==1,'Leaving cleanup restores the user shader chain and threshold')
    check(f.X.profile('Original') and f.props.interpolation=='no' and f.props['video-sync']=='audio','Original restores timing')
end
do
    local env=setmetatable({X={palette_colors=function() return {deep='101010',jade='88BBCD'} end},
        prefs={},mp={set_property=function() return true end}}, {__index=_G})
    local source='kairo-modules/system/media/audio_video.lua'
    if setfenv then local chunk=assert(loadfile(source));setfenv(chunk,env);chunk()
    else assert(loadfile(source,'t',env))() end
    local X=env.X
    local props={path='track.flac',aid=2,['lavfi-complex']=''}
    local configured=2
    env.gp=function(k) return props[k] end
    env.gn=env.gp
    env.mp.set_property=function(k,v)
        if k=='aid' then
            if configured~=tonumber(v) then configured=tonumber(v);props.aid=configured end
        else props[k]=v;props.aid=nil end
        return true
    end
    X.media_loaded=true;X.audio_only=true
    for _,name in ipairs({'Spectrum','Mirror','Stereo'}) do
        env.prefs.visualizer=name;X.visualizer_apply()
        check(not props.aid and X.visualizer_input==2,'Graph owns selected track')
        env.prefs.visualizer='Off';X.visualizer_apply()
        check(props.aid==2 and props['lavfi-complex']=='','Restore the original audio track on every detach')
    end
    check(X.visualizer_graph('Off',2)==nil,'Off has no filter graph')
    for quality,size in pairs({Balanced='768x192',High='1280x320'}) do
        env.prefs.visualizer_quality=quality
        local seen={}
        for i=2,#X.visualizer_names do
            local graph=X.visualizer_graph(X.visualizer_names[i],2)
            check(graph:find('[aid2]asplit=2[ao][kairo_vis]',1,true)==1,'Keep playback audio untouched')
            check(graph:find(size,1,true) and not seen[graph],'Unique graph at chosen resolution')
            seen[graph]=true
        end
    end
end
local function guarded()
    local f=fixture()
    f.X.language_text=function(_,en) return en end
    f.env.prefs.shader_protection='yes'
    assert(f.X.profile('ArtCNN 16'))
    f.props['container-fps']=60
    f.props['display-fps']=60
    function f:sample(seconds,drops,advance)
        for i=1,seconds do
            self.now=self.now+1
            self.props['time-pos']=(self.props['time-pos'] or 0)+(advance or 1)
            self.props['frame-drop-count']=(self.props['frame-drop-count'] or 0)+drops
            self.X.shader_guard_tick()
        end
    end
    return f
end
do
    local f=guarded()
    local writes=f.writes
    f.props['container-fps']=120
    f:sample(7,60)
    f.props['container-fps']=60
    f:sample(2,40)
    f:sample(1,0)
    f:sample(2,40)
    f.props.seeking=true
    f:sample(1,40)
    f.props.seeking=false
    f:sample(4,40)
    check(f.writes==writes,'Refresh limits, short spikes and seeks leave shaders alone')
    f:sample(1,40)
    check(f.X.shader_guard_saved and f.writes==writes+1,'Sustained frame losses pause managed shaders once')
    f.X.processing_media_loaded()
    f:sample(6,40)
    check(f.writes==writes+1 and #f.props['glsl-shaders']==1 and f.props['glsl-shaders'][1]=='/custom/user.glsl','External shader survives reconfiguration')
    f.X.compare_toggle()
    check(#f.props['glsl-shaders']==2 and not f.X.shader_guard_saved,'Ctrl+B retries')
    f:sample(6,40)
    f.X.processing_start_file()
    check(#f.props['glsl-shaders']==2 and f.env.prefs.av_profile=='ArtCNN 16','Next file restores profile')
end
do
    local f=guarded()
    f:sample(6,0,.2)
    check(not f.X.shader_guard_saved,'Slow input alone is insufficient')
    f.props['vo-passes']={fresh={{avg=25000000}}}
    f:sample(4,0,.2)
    check(f.X.shader_guard_saved,'Slow progress with expensive rendering triggers protection')
    f.env.prefs.shader_protection='no'
    local file='kairo-modules/system/settings/features.lua'
    if setfenv then setfenv(assert(loadfile(file)),f.env)() else assert(loadfile(file,'t',f.env))() end
    f.X.feature_changed('shader_protection')
    f:sample(9,40)
    check(not f.X.shader_guard_saved and #f.props['glsl-shaders']==2,'Opting out restores shaders and disables protection')
end
print('Processing checks passed: '..checks)
