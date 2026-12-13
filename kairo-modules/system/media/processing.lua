X.shader_models={
    ['ArtCNN 16']={'ArtCNN_C4F16.glsl'},
    ['ArtCNN 32']={'ArtCNN_C4F32.glsl'},
    ['ArtCNN 16 DS']={'ArtCNN_C4F16_DS.glsl'},
    ['ArtCNN 16 DN']={'ArtCNN_C4F16_DN.glsl'},
    ['Anime4K A']={'Anime4K_Clamp_Highlights.glsl','Anime4K_Restore_CNN_VL.glsl','Anime4K_Upscale_CNN_x2_VL.glsl','Anime4K_AutoDownscalePre_x2.glsl','Anime4K_AutoDownscalePre_x4.glsl','Anime4K_Upscale_CNN_x2_M.glsl'},
    ['Anime4K B']={'Anime4K_Clamp_Highlights.glsl','Anime4K_Restore_CNN_Soft_VL.glsl','Anime4K_Upscale_CNN_x2_VL.glsl','Anime4K_AutoDownscalePre_x2.glsl','Anime4K_AutoDownscalePre_x4.glsl','Anime4K_Upscale_CNN_x2_M.glsl'},
    ['Anime4K C']={'Anime4K_Clamp_Highlights.glsl','Anime4K_Upscale_Denoise_CNN_x2_VL.glsl','Anime4K_AutoDownscalePre_x2.glsl','Anime4K_AutoDownscalePre_x4.glsl','Anime4K_Upscale_CNN_x2_M.glsl'}
}
local anime_values={scale='ewa_lanczossharp',dscale='mitchell',cscale='ewa_lanczos',deband='yes',['deband-iterations']=1,['deband-threshold']=24,interpolation='no',['video-sync']='audio'}
for _,def in ipairs({
    {name='Anime SD',description='Enlarge older, low-resolution animation while keeping lines crisp.',pipeline='ArtCNN 16',values=anime_values},
    {name='Anime HD',description='Smooth color bands in HD animation with a lighter filter.',values=anime_values},
    {name='ArtCNN 16',description='Enlarge clean animation while keeping the original look of the lines.',pipeline='ArtCNN 16',values=anime_values},
    {name='ArtCNN 32',description='Bring out finer details when enlarging animation. Uses more GPU power.',pipeline='ArtCNN 32',values=anime_values},
    {name='ArtCNN 16 DS',description='Reduce noise and sharpen soft outlines as the picture scales up.',pipeline='ArtCNN 16 DS',values=anime_values},
    {name='ArtCNN 16 DN',description='Soften grain in noisy animation as the picture scales up.',pipeline='ArtCNN 16 DN',values=anime_values},
    {name='Anime4K A',description='Restore faded outlines and sharpen them as the picture scales up.',pipeline='Anime4K A',values=anime_values},
    {name='Anime4K B',description='Enlarge softer artwork with a gentler touch on the outlines.',pipeline='Anime4K B',values=anime_values},
    {name='Anime4K C',description='Reduce visible noise while enlarging compressed animation.',pipeline='Anime4K C',values=anime_values}
}) do X.profile_defs[#X.profile_defs+1]=def end
-- The built-in spatial filters also work when the video is already at display size.
local function profile_shader(file)
    if file:match('^KAIRO_') then return path('~~/kairo-modules/system/assets/video/'..file) end
    return X.shader_path(path('~~/kairo-shaders/'..file))
end
local function add(group,name,description,filters,scale,threshold,motion)
    local v={scale=scale or 'spline36',dscale='mitchell',cscale='spline36',
        deband=threshold and 'yes' or 'no',interpolation=motion and 'yes' or 'no',
        ['video-sync']=motion and 'display-resample' or 'audio'}
    if threshold then v['deband-iterations']=2;v['deband-threshold']=threshold end
    if filters then
        X.shader_models[name]={}
        for i,f in ipairs(filters) do X.shader_models[name][i]='KAIRO_'..f..'.glsl' end
    end
    X.profile_defs[#X.profile_defs+1]={group=group,name=name,description=description,values=v,pipeline=filters and name}
end
add(1,'Fine detail','Sharpen soft edges while limiting bright outlines.',{'Detail'})
add(1,'Stream cleanup','Smooth compression noise without blurring strong edges.',{'Cleanup'},nil,28)
add(1,'Pixel art','Keep pixel edges hard when enlarging retro video.',nil,'nearest')
add(2,'Film grain','Keep natural grain with no smoothing or debanding.',nil,'ewa_lanczos')
add(2,'Depth','Increase local contrast in flat or hazy footage.',{'Contrast'},'ewa_lanczos')
add(2,'Soft light','Diffuse bright highlights into nearby shadows.',{'Glow'},'ewa_lanczos')
add(2,'Smooth motion','Blend frames to reduce display judder. Requires display sync.',nil,'ewa_lanczos',nil,true)
add(2,'Night scenes','Reduce banding and noise in dark compressed scenes.',{'Cleanup'},'ewa_lanczos',44)
add(3,'Ink','Deepen fine dark lines without outlining flat fills.',{'Ink'},'ewa_lanczossharp')
add(3,'Cel cleanup','Smooth noisy fills before reinforcing line work.',{'Cleanup','Ink'},'ewa_lanczossharp',32)
add(3,'Anime glow','Soften bright effects while keeping dark lines defined.',{'Glow','Ink'},'ewa_lanczos')
add(1,'Shadow detail','Lift dark midtones while keeping black and white points fixed.',{'Shadows'},'ewa_lanczos')
add(1,'Monochrome','Remove color while preserving picture brightness.',{'Mono'},'ewa_lanczos')
X.shader_models['Anime4K Lite']={'Anime4K_Clamp_Highlights.glsl','Anime4K_Upscale_CNN_x2_M.glsl'}
X.profile_defs[#X.profile_defs+1]={name='Anime4K Lite',pipeline='Anime4K Lite',values=anime_values,
    description='Enlarge clean animation with a shorter Anime4K chain.'}
X.profile_groups={{},{}}
for _,def in ipairs(X.profile_defs) do
    local anime=def.group==3 or def.name:match('^Anime') or def.name:match('^ArtCNN')
    local group=anime and 2 or 1
    def.group=group
    local list=X.profile_groups[group]
    list[#list+1]=def
    if def.name=='Anime HD' or def.name=='Anime SD' then
        local values={};for k,v in pairs(anime_values) do values[k]=v end
        values['deband-threshold']=def.name=='Anime HD' and 12 or 36
        def.values=values
    end
end
X.processing_owned={}
local descriptions={}
local status_cache
local shader_paths={}
local compatible_artcnn={
    ['ArtCNN_C4F16.glsl']=true,['ArtCNN_C4F16_DS.glsl']=true,['ArtCNN_C4F16_DN.glsl']=true,
    ['ArtCNN_C4F32.glsl']=true,['ArtCNN_C4F32_DS.glsl']=true,['ArtCNN_C4F32_DN.glsl']=true,
}
X.compatible_shader_files=compatible_artcnn
local function bounded_shader(file)
    local info=utils.file_info(file)
    if not info or not tonumber(info.size) or info.size>1024*1024 then return end
    local handle=io.open(file,'rb')
    if not handle then return end
    local data=handle:read(1024*1024+1);handle:close()
    if data and #data<=1024*1024 then return data end
end
function X.shader_path(file)
    local full=path(file)
    local name=full:match('([^/\\]+)$')
    if not compatible_artcnn[name] or X.key(full)~=X.key(path('~~/kairo-shaders/'..name)) then return full end
    if shader_paths[full] then return shader_paths[full] end
    local bundled=path('~~/kairo-modules/system/assets/shaders/'..name)
    local portable=bounded_shader(bundled)
    local result=full
    if portable then
        local current=bounded_shader(full)
        -- Sync carries the module tree. Use its compatible copy only for an
        -- absent file or an exact stock version, never for an edited shader.
        local upstream=portable:gsub('#ifdef GL_EXT_shader_explicit_arithmetic_types_float16(\r?\n)#extension GL_EXT_shader_explicit_arithmetic_types_float16 : enable',
            '#extension GL_EXT_shader_explicit_arithmetic_types_float16 : enable%1#ifdef GL_EXT_shader_explicit_arithmetic_types_float16')
        if not utils.file_info(full) or current==portable or current==upstream then result=bundled end
    end
    shader_paths[full]=result
    return result
end
function X.shader_paths_reset()
    shader_paths={};descriptions={};status_cache=nil
end
function X.shader_supported(file)
    local name=type(file)=='string' and file:match('([^/\\]+)$')
    if not compatible_artcnn[name] then return true end
    local renderer=gp('current-vo','')
    if renderer=='' then renderer=gp('vo','') end
    if renderer=='gpu' or renderer=='libmpv' then return false,'ArtCNN requires the gpu-next video output.' end
    return true
end
local function invalidate_status()
    status_cache=nil
    dirty=true
end
local function selected_profile(name)
    for _,def in ipairs(X.profile_defs) do if def.name==name then return def end end
end
local function media_key()
    return tostring(gp('path',''))..'\0'..tostring(gn('playlist-pos',-1))
end
local function same_list(a,b)
    if #a~=#b then return false end
    for i,value in ipairs(a) do if value~=b[i] then return false end end
    return true
end
local function same_value(a,b)
    if tostring(a)==tostring(b) then return true end
    local left,right=tonumber(a),tonumber(b)
    return left~=nil and right~=nil and left==right
end
function X.processing_snapshot()
    local state={values={},shaders={}}
    for _,k in ipairs(X.profile_keys) do state.values[k]=gp(k) end
    for _,p in ipairs(mp.get_property_native('glsl-shaders') or {}) do state.shaders[#state.shaders+1]=p end
    return state
end
function X.processing_restore(state)
    local before=X.processing_snapshot()
    for k,v in pairs(state.values) do
        if not same_value(before.values[k],v) and not mp.set_property(k,tostring(v)) then
            for old,value in pairs(before.values) do mp.set_property(old,value) end
            return false
        end
    end
    if not same_list(before.shaders,state.shaders) and not mp.set_property_native('glsl-shaders',state.shaders) then
        for k,v in pairs(before.values) do mp.set_property(k,v) end
        mp.set_property_native('glsl-shaders',before.shaders);return false
    end
    invalidate_status();return true
end
-- Sample from the existing clock, never from the render loop. Only KAIRO
-- profiles and manager choices are eligible. Keep external mpv shaders intact.
local guard_sample
function X.shader_guard_reset()
    guard_sample=nil
end

local function managed_shaders()
    local owned={}
    for _,p in ipairs(X.processing_owned) do owned[X.key(p)]=true end
    for p,on in pairs(type(prefs.kairo_shaders)=='table' and prefs.kairo_shaders or {}) do
        if on then owned[X.key(X.shader_path(p))]=true end
    end
    return owned
end

function X.shader_guard_restore()
    guard_sample=nil
    local saved=X.shader_guard_saved
    if not saved then return true end
    -- File-local overrides or an external script may have replaced the list.
    local current=mp.get_property_native('glsl-shaders') or {}
    if same_list(current,saved.kept) and not mp.set_property_native('glsl-shaders',saved.chain) then
        return false
    end
    X.shader_guard_saved=nil
    invalidate_status()
    return true
end

local function protect_shaders()
    local chain=mp.get_property_native('glsl-shaders') or {}
    local kept,owned={},managed_shaders()
    for _,p in ipairs(chain) do
        if not owned[X.key(path(p))] then kept[#kept+1]=p end
    end
    if #kept==#chain or not mp.set_property_native('glsl-shaders',kept) then return end
    X.shader_guard_saved={chain=chain,kept=kept}
    invalidate_status()
    if X.activity_log then
        X.activity_log('Playback','Shader protection','Playback fell behind | Bypassed '..(#chain-#kept)..' shader(s) for this video','warn')
    end
    toast(X.language_text('再生負荷が高いため、この動画のシェーダーを一時停止しました','Playback fell behind. Shaders paused for this video.'))
end

function X.shader_guard_tick(number)
    number=number or gn
    if prefs.shader_protection~='yes' or not X.media_loaded or X.audio_only or X.loading_media
        or X.shader_guard_saved or X.ab_saved or X.buffering or X.quitting
        or (#X.processing_owned==0 and not (type(prefs.kairo_shaders)=='table' and next(prefs.kairo_shaders)))
        or gb('pause',false) or gb('seeking',false) or gb('paused-for-cache',false) then
        guard_sample=nil;return
    end
    local now=mp.get_time()
    local s=guard_sample
    if s and now<s.due then return end
    local speed=number('speed',1)
    local position=number('time-pos')
    local drops=number('frame-drop-count',0)
    if not position or speed<=0 then guard_sample=nil;return end
    if not s or speed~=s.speed or drops<s.drops or position<s.position or now-s.at>4 then
        guard_sample={at=now,due=now+2,drops=drops,position=position,speed=speed,bad=0}
        return
    end
    local dt=now-s.at
    local fps=number('container-fps',0)
    if fps<=0 then fps=number('estimated-vf-fps',0) end
    local display=number('display-fps',0)
    local rate=fps*speed
    local target=display>0 and math.min(rate,display) or rate
    -- A 120 fps clip on a 60 Hz monitor can legitimately drop half its frames.
    local lost=drops-s.drops-math.max(0,rate-target)*dt
    local overloaded=target>0 and lost>=math.max(3,target*dt*.20)
    if not overloaded and target>0 and position-s.position<dt*speed*.70 then
        -- With frame dropping disabled, require GPU timing evidence as well.
        local passes=mp.get_property_native('vo-passes')
        local ns=0
        for _,pass in ipairs(passes and passes.fresh or {}) do ns=ns+(tonumber(pass.avg or pass.last) or 0) end
        overloaded=ns*target>1.15e9
    end
    s.at,s.due,s.position,s.drops=now,now+1,position,drops
    s.bad=overloaded and s.bad+1 or 0
    if s.bad>=3 then guard_sample=nil;protect_shaders() end
end

function X.profile(name,already_saved,quiet)
    local def=selected_profile(name)
    if not def then toast('Unknown video profile');return end
    local renderer=gp('current-vo','')
    if renderer=='' then renderer=gp('vo','') end
    if def.pipeline and def.pipeline:match('^ArtCNN') and (renderer=='gpu' or renderer=='libmpv') then
        X.processing_error='ArtCNN requires the gpu-next video output.'
        X.processing_error_profile=name;invalidate_status()
        if not quiet then toast(X.processing_error) end
        return false
    end
    if not X.shader_guard_restore() then return false end
    local before=X.processing_snapshot()
    local old_owned,old_ab,old_profile=X.processing_owned,X.ab_saved,prefs.av_profile
    if not X.processing_base then
        X.processing_base=X.processing_snapshot()
        if next(X.profile_original) then X.processing_base.values=X.profile_original end
    end
    local target={values={},shaders={}}
    for k,v in pairs(X.processing_base.values) do target.values[k]=v end
    for k,v in pairs(def.values or {}) do target.values[k]=v end
    local own={};for _,p in ipairs(X.processing_owned) do own[X.key(p)]=true end
    -- A shader explicitly selected in the manager remains user-owned even if
    -- it is also part of the profile being replaced.
    for file,enabled in pairs(type(prefs.kairo_shaders)=='table' and prefs.kairo_shaders or {}) do
        if enabled then own[X.key(X.shader_path(file))]=nil end
    end
    local seen={}
    for _,p in ipairs(mp.get_property_native('glsl-shaders') or {}) do if not own[X.key(path(p))] then
        local actual=X.shader_path(p)
        if not seen[X.key(actual)] then target.shaders[#target.shaders+1]=actual;seen[X.key(actual)]=true end
    end end
    local new_owned={}
    for _,file in ipairs(X.shader_models[def.pipeline] or {}) do
        local full=profile_shader(file)
        if not utils.file_info(full) then
            X.processing_error='Missing shader: '..file..' / reinstall the full package'
            X.processing_error_profile=name
            invalidate_status()
            if not quiet then toast(X.processing_error) end
            return false
        end
        if not seen[X.key(full)] then target.shaders[#target.shaders+1]=full;new_owned[#new_owned+1]=full end
    end
    if not X.processing_restore(target) then
        X.processing_error='Profile unavailable; previous settings restored'
        X.processing_error_profile=name;invalidate_status()
        if not quiet then toast(X.processing_error) end
        return false
    end
    X.processing_owned=new_owned;X.ab_saved=nil;prefs.av_profile=name
    X.processing_error=nil;X.processing_error_profile=nil
    if not already_saved and not save_prefs() then
        X.processing_restore(before)
        X.processing_owned,X.ab_saved,prefs.av_profile=old_owned,old_ab,old_profile
        return false
    end
    if X.media_loaded and not X.audio_only then X.processing_applied_key=media_key() end
    if not quiet then toast('Video profile: '..name) end
    return true
end
function X.processing_start_file()
    X.shader_guard_restore()
    X.shader_paths_reset()
    X.processing_applied_key=nil
    X.processing_error=nil;X.processing_error_profile=nil
    invalidate_status()
end
function X.processing_media_loaded()
    invalidate_status()
    if not X.media_loaded or X.loading_media or X.audio_only or X.ab_saved or X.shader_guard_saved then return end
    local key=media_key()
    if X.processing_applied_key==key then return end
    -- A web resolver or file-local profile may replace renderer options during
    -- loading. Reapply once after those hooks, never on every render/resize.
    if prefs.av_profile~='Original' then
        if not X.profile(prefs.av_profile,true,true) then return false end
    end
    if X.apply_shader_choices then X.apply_shader_choices({}) end
    X.processing_applied_key=key
    return true
end

local function shader_descriptions(file)
    if descriptions[file] then return descriptions[file] end
    local result={}
    local handle=io.open(file,'rb')
    if handle then
        local content=handle:read(1024*1024) or '';handle:close()
        for description in content:gmatch('//!DESC%s+([^\r\n]+)') do
            if #result<32 then result[#result+1]=description:lower() end
        end
    end
    descriptions[file]=result
    return result
end

function X.processing_status()
    local t=mp.get_time()
    if status_cache and t<status_cache.until_t then return status_cache.value end
    local name=prefs.av_profile or 'Original'
    local def=selected_profile(name)
    local renderer=gp('current-vo','')
    local result={selected=name,state='idle',active=false,renderer=renderer,pipeline=def and def.pipeline,
        passes=0,upscale_passes=0,restoration_passes=0,upscaling=false,reason='No video is playing',input_width=gn('video-params/w',0),input_height=gn('video-params/h',0),
        output_width=0,output_height=0}
    local size=mp.get_property_native('osd-dimensions')
    if type(size)=='table' then
        result.output_width=math.max(0,(tonumber(size.w) or 0)-(tonumber(size.ml) or 0)-(tonumber(size.mr) or 0))
        result.output_height=math.max(0,(tonumber(size.h) or 0)-(tonumber(size.mt) or 0)-(tonumber(size.mb) or 0))
    end
    if X.shader_guard_saved then result.state='bypassed';result.reason='Shaders paused for this video'
    elseif X.ab_saved then result.state='bypassed';result.reason='A/B comparison is showing original processing'
    elseif X.loading_media or X.media_loaded==false then result.state='pending';result.reason='Waiting for video output'
    elseif not X.audio_only and result.input_width>0 and result.input_height>0 then
        if not def or name=='Original' then result.state='original';result.reason='Original renderer settings'
        elseif def.pipeline and def.pipeline:match('^ArtCNN') and (renderer=='gpu' or renderer=='libmpv') then
            result.state='unsupported';result.reason='ArtCNN requires the gpu-next video output.'
        elseif X.processing_error and X.processing_error_profile==name then result.state='missing';result.reason=X.processing_error
        elseif renderer~='gpu' and renderer~='gpu-next' and renderer~='libmpv' then
            result.state='unsupported';result.reason='The current video output does not support this processing'
        else
            result.state='active';result.active=true;result.reason='Renderer settings are active'
            for key,value in pairs(def.values or {}) do
                local actual=gp(key)
                if not same_value(actual,value) then
                    result.state='configured';result.active=false;result.reason='Selected profile differs from current renderer settings'
                    break
                end
            end
            local chain=X.shader_models[def.pipeline] or {}
            if result.active and #chain>0 then
                local configured={}
                for _,file in ipairs(mp.get_property_native('glsl-shaders') or {}) do configured[X.key(path(file))]=true end
                local expected={}
                for _,file in ipairs(chain) do
                    local full=profile_shader(file)
                    if not configured[X.key(full)] then
                        result.state='configured';result.active=false;result.reason='Selected shader chain is not loaded';break
                    end
                    for _,description in ipairs(shader_descriptions(full)) do expected[#expected+1]=description end
                end
                if result.active then
                    local passes=mp.get_property_native('vo-passes')
                    if #expected>0 and type(passes)=='table' and type(passes.fresh)=='table' then
                        for _,pass in ipairs(passes.fresh) do
                            local description=type(pass)=='table' and tostring(pass.desc or ''):lower() or ''
                            for _,wanted in ipairs(expected) do
                                if wanted~='' and description:find(wanted,1,true) then
                                    result.passes=result.passes+1
                                    if description:find('upscale%-cnn') or description:find('artcnn',1,true) then
                                        result.upscale_passes=result.upscale_passes+1
                                    end
                                    if description:find('restore%-cnn') then result.restoration_passes=result.restoration_passes+1 end
                                    break
                                end
                            end
                        end
                        if result.passes>0 then
                            result.upscaling=result.upscale_passes>0
                            if result.upscaling then
                                result.reason=result.restoration_passes>0 and 'Upscaling and restoration passes are active' or 'Upscaling passes are active'
                            elseif result.restoration_passes>0 then
                                result.reason=result.output_width<=result.input_width and result.output_height<=result.input_height
                                    and 'Restoration active; no enlargement needed' or 'Restoration active; neural upscaling is not running'
                            else result.reason='Shader render passes are active' end
                        else
                            result.state='inactive';result.active=false
                            result.reason='Selected shaders are not executing for this frame'
                        end
                    else
                        result.state='configured';result.active=false;result.reason='Shader chain is loaded; render-pass status is unavailable'
                    end
                end
            end
        end
    end
    status_cache={value=result,until_t=t+.5}
    return result
end

function X.processing_status_label()
    local state=X.processing_status().state
    if state=='active' then return 'ACTIVE' end
    if state=='original' then return 'ORIGINAL' end
    if state=='bypassed' then return 'BYPASSED' end
    if state=='missing' or state=='unsupported' then return 'UNAVAILABLE' end
    if state=='idle' or state=='pending' then return 'WAITING' end
    return 'SELECTED'
end
function X.compare_toggle()
    if X.shader_guard_saved then
        if X.shader_guard_restore() then toast(X.language_text('シェーダーを再開しました','Shaders resumed')) end
        return
    end
    X.shader_guard_reset()
    if X.ab_saved then
        if X.processing_restore(X.ab_saved) then X.ab_saved=nil;invalidate_status();toast('A/B: selected processing') end
        return
    end
    if not X.processing_base then X.processing_base=X.processing_snapshot() end
    local selected=X.processing_snapshot()
    local target={values=X.processing_base.values,shaders={}}
    local owned=managed_shaders()
    for _,p in ipairs(selected.shaders) do if not owned[X.key(path(p))] then target.shaders[#target.shaders+1]=p end end
    if X.processing_restore(target) then X.ab_saved=selected;invalidate_status();toast('A/B: original settings / Ctrl+B restores processing') end
end
function X.profile_rows()
    local rows={{title='Compare A/B',sub='Toggle original settings and selected processing without restarting playback',value=X.ab_saved and 'ORIGINAL' or 'SELECTED',fn=X.compare_toggle}}
    for _,list in ipairs(X.profile_groups) do for _,def in ipairs(list) do local p=def
        rows[#rows+1]={title=p.name,sub=p.description,value=prefs.av_profile==p.name and X.processing_status_label() or '',fn=function() X.profile(p.name) end}
    end end
    rows[#rows+1]={title='Shader manager',sub='Manage individual bundled and user shaders',value='>',fn=function() set_mode('shaders') end}
    rows[#rows+1]={title='Equalizer',sub='Ten audio bands and normalization settings',value='>',fn=function() set_mode('equalizer') end}
    return rows
end
function X.normalize_apply()
    local exists=false
    for _,f in ipairs(mp.get_property_native('af') or {}) do if f.label=='kairo-normalize' then exists=true end end
    if exists then mp.commandv('af','remove','@kairo-normalize') end
    local selected=prefs.normalization or 'Off'
    if selected=='Track tags' or selected=='Album tags' then
        if not X.replaygain_original then X.replaygain_original=gp('replaygain','no') end
        local value=selected=='Track tags' and 'track' or 'album'
        if mp.set_property('replaygain',value) then X.replaygain_owned=value end
    else
        if X.replaygain_owned and gp('replaygain')==X.replaygain_owned then mp.set_property('replaygain',X.replaygain_original or 'no') end
        X.replaygain_owned=nil
        if selected=='Dynamic' then
            local ok=mp.commandv('af','add','@kairo-normalize:lavfi=[dynaudnorm=f=150:g=15:p=0.95:m=8]')
            if not ok then toast('Dynamic normalization unavailable') end
        end
    end
    dirty=true
end

