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
    {name='Anime SD',description='ArtCNN C4F16 luma doubling for lower-resolution animation.',pipeline='ArtCNN 16',values=anime_values},
    {name='Anime HD',description='Moderate scaling and debanding, without a neural shader.',values=anime_values},
    {name='ArtCNN 16',description='Official v1.6.2 C4F16 neutral luma doubler.',pipeline='ArtCNN 16',values=anime_values},
    {name='ArtCNN 32',description='Official v1.6.2 C4F32 neutral luma doubler.',pipeline='ArtCNN 32',values=anime_values},
    {name='ArtCNN 16 DS',description='Denoising and sharpening model; compare with the neutral model.',pipeline='ArtCNN 16 DS',values=anime_values},
    {name='ArtCNN 16 DN',description='Denoising and softening model for noisy sources.',pipeline='ArtCNN 16 DN',values=anime_values},
    {name='Anime4K A',description='Official v4.0.1 chain A: restoration and upscaling.',pipeline='Anime4K A',values=anime_values},
    {name='Anime4K B',description='Official v4.0.1 chain B: softer restoration and upscaling.',pipeline='Anime4K B',values=anime_values},
    {name='Anime4K C',description='Official v4.0.1 chain C: denoising and upscaling.',pipeline='Anime4K C',values=anime_values}
}) do X.profile_defs[#X.profile_defs+1]=def end
X.processing_owned={}
function X.processing_snapshot()
    local state={values={},shaders={}}
    for _,k in ipairs(X.profile_keys) do state.values[k]=gp(k) end
    for _,p in ipairs(mp.get_property_native('glsl-shaders') or {}) do state.shaders[#state.shaders+1]=p end
    return state
end
function X.processing_restore(state)
    local before=X.processing_snapshot()
    for k,v in pairs(state.values) do
        if not mp.set_property(k,tostring(v)) then
            for old,value in pairs(before.values) do mp.set_property(old,value) end
            return false
        end
    end
    if not mp.set_property_native('glsl-shaders',state.shaders) then
        for k,v in pairs(before.values) do mp.set_property(k,v) end
        mp.set_property_native('glsl-shaders',before.shaders);return false
    end
    dirty=true;return true
end
function X.profile(name,already_saved)
    local def
    for _,p in ipairs(X.profile_defs) do if p.name==name then def=p end end
    if not def then toast('Unknown video profile');return end
    if not X.processing_base then
        X.processing_base=X.processing_snapshot()
        if next(X.profile_original) then X.processing_base.values=X.profile_original end
    end
    local target={values=def.values or X.processing_base.values,shaders={}}
    local own={};for _,p in ipairs(X.processing_owned) do own[X.key(p)]=true end
    local seen={}
    for _,p in ipairs(mp.get_property_native('glsl-shaders') or {}) do if not own[X.key(path(p))] then target.shaders[#target.shaders+1]=p;seen[X.key(path(p))]=true end end
    local new_owned={}
    for _,file in ipairs(X.shader_models[def.pipeline] or {}) do
        local full=path('~~/kairo-shaders/'..file)
        if not utils.file_info(full) then toast('Missing shader: '..file..' / reinstall the full package');return end
        if not seen[X.key(full)] then target.shaders[#target.shaders+1]=full;new_owned[#new_owned+1]=full end
    end
    if not X.processing_restore(target) then toast('Profile unavailable; previous settings restored');return end
    X.processing_owned=new_owned;X.ab_saved=nil;prefs.av_profile=name
    if not already_saved and not save_prefs() then return false end
    toast('Video profile: '..name)
    return true
end
function X.compare_toggle()
    if X.ab_saved then
        if X.processing_restore(X.ab_saved) then X.ab_saved=nil;toast('A/B: selected processing') end
        return
    end
    if not X.processing_base then X.processing_base=X.processing_snapshot() end
    local selected=X.processing_snapshot()
    local target={values=X.processing_base.values,shaders={}}
    local owned={}
    for _,p in ipairs(X.processing_owned) do owned[X.key(p)]=true end
    for p in pairs(type(prefs.kairo_shaders)=='table' and prefs.kairo_shaders or {}) do owned[X.key(p)]=true end
    for _,p in ipairs(selected.shaders) do if not owned[X.key(path(p))] then target.shaders[#target.shaders+1]=p end end
    if X.processing_restore(target) then X.ab_saved=selected;toast('A/B: original settings / Ctrl+B restores processing') end
end
function X.profile_rows()
    local rows={{title='Compare A/B',sub='Toggle original settings and selected processing without restarting playback',value=X.ab_saved and 'ORIGINAL' or 'SELECTED',fn=X.compare_toggle}}
    for _,def in ipairs(X.profile_defs) do local p=def
        rows[#rows+1]={title=p.name,sub=p.description,value=prefs.av_profile==p.name and 'ACTIVE' or '',fn=function() X.profile(p.name) end}
    end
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

