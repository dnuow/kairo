X.release=KAIRO_VERSION
for _,option in ipairs({'auto-window-resize','keepaspect-window'}) do
    local ok,err=mp.set_property(option,'no')
    if not ok then mp.msg.warn('KAIRO: could not disable '..option..': '..tostring(err)) end
end
X.eq_freqs={31,62,125,250,500,1000,2000,4000,8000,16000}
X.eq_labels={'31','62','125','250','500','1k','2k','4k','8k','16k'}
X.eq_presets={Flat={0,0,0,0,0,0,0,0,0,0},Warm={2,3,2,1,0,0,-1,-1,-2,-2},Vocal={-2,-2,-1,0,2,3,3,1,-1,-2},Bass={5,4,3,1,0,0,0,-1,-1,-1},Classical={0,0,0,0,0,0,1,2,2,1}}
X.eq_names={'Flat','Warm','Vocal','Bass','Classical','Custom'}
X.eq_band=1
X.profile_defs={
    {name='Original',description='Use the picture settings you had before choosing a KAIRO profile.',values=nil},
    {name='Efficient',description='Reduce GPU load on laptops or when large videos drop frames.',values={scale='bilinear',dscale='bilinear',cscale='bilinear',deband='no',interpolation='no',['video-sync']='audio'}},
    {name='Balanced',description='Keep everyday video clear with moderate GPU use.',values={scale='spline36',dscale='mitchell',cscale='spline36',deband='no',interpolation='no',['video-sync']='audio'}},
    {name='Anime',description='Sharpen line work and smooth subtle color bands in animation.',values={scale='ewa_lanczossharp',dscale='mitchell',cscale='ewa_lanczos',deband='yes',['deband-iterations']=1,['deband-threshold']=24,interpolation='no',['video-sync']='audio'}},
    {name='Cinema',description='Smooth bands in skies and shadows while keeping the original film motion.',values={scale='ewa_lanczos',dscale='mitchell',cscale='ewa_lanczos',deband='yes',['deband-iterations']=1,['deband-threshold']=32,interpolation='no',['video-sync']='audio'}}
}
X.profile_keys={'scale','dscale','cscale','deband','deband-iterations','deband-threshold','interpolation','video-sync'}
X.profile_original={}
X.cover_cache={}
X.shader_files=nil
X.audio_only=false
function X.apply_eq()
    local filters=mp.get_property_native('af') or {}
    local exists=false
    for _,f in ipairs(filters) do if f.label=='kairo-eq' then exists=true end end
    if prefs.eq_enabled~='yes' then
        if exists then mp.commandv('af','remove','@kairo-eq') end
        X.eq_active=false;dirty=true;return
    end
    local graph={}
    local maxgain=0
    for _,frequency in ipairs(X.eq_freqs) do maxgain=math.max(maxgain,tonumber(prefs['eq_'..frequency]) or 0) end
    local preamp=clamp(tonumber(prefs.eq_preamp) or 0,-18,0)
    if prefs.eq_headroom=='yes' then preamp=math.min(preamp,-maxgain) end
    graph[#graph+1]=string.format('volume=%.2fdB',preamp)
    for _,frequency in ipairs(X.eq_freqs) do
        local gain=clamp(tonumber(prefs['eq_'..frequency]) or 0,-12,12)
        if gain~=0 then graph[#graph+1]=string.format('equalizer=f=%d:t=o:w=1:g=%.2f',frequency,gain) end
    end
    local ok=mp.commandv('af','add','@kairo-eq:lavfi=['..table.concat(graph,',')..']')
    X.eq_active=ok and true or false
    if not ok then toast('Equalizer unavailable; original audio filters kept') end
    dirty=true
end
function X.eq_preset(name)
    local values=X.eq_presets[name]
    if not values then return end
    for i,f in ipairs(X.eq_freqs) do prefs['eq_'..f]=values[i] end
    prefs.eq_preset=name;prefs.eq_enabled='yes';X.apply_eq();save_prefs()
end
function X.eq_flush()
    if X.eq_apply_timer then X.eq_apply_timer:kill();X.eq_apply_timer=nil end
    if X.eq_save_timer then X.eq_save_timer:kill();X.eq_save_timer=nil end
    X.apply_eq();save_prefs()
end
function X.eq_schedule_apply()
    if not X.eq_apply_timer then
        X.eq_apply_timer=mp.add_timeout(.07,function() X.eq_apply_timer=nil;X.apply_eq() end)
    end
    if X.eq_save_timer then X.eq_save_timer:kill() end
    X.eq_save_timer=mp.add_timeout(.35,function() X.eq_save_timer=nil;save_prefs() end)
end
function X.eq_set_band(index,value,immediate)
    local freq=X.eq_freqs[index];if not freq then return end
    local key='eq_'..freq
    local next_v=clamp(math.floor(value+.5),-12,12)
    if prefs[key]==next_v and prefs.eq_enabled=='yes' then return end
    prefs[key]=next_v;prefs.eq_preset='Custom';prefs.eq_enabled='yes';dirty=true
    if immediate then X.eq_flush() else X.eq_schedule_apply() end
end
function X.eq_adjust(index,delta)
    local key='eq_'..X.eq_freqs[index]
    X.eq_set_band(index,(tonumber(prefs[key]) or 0)+delta,false)
end
function X.shaders()
    if X.shader_files then return X.shader_files end
    local rows={}
    for _,dir in ipairs({path('~~/kairo-modules/system/assets/video'),path('~~/kairo-shaders'),path('~~/shaders')}) do
        for _,name in ipairs(utils.readdir(dir,'files') or {}) do if name:lower():match('%.glsl$') or name:lower():match('%.hook$') then
            rows[#rows+1]={name=name,path=utils.join_path(dir,name)}
        end end
    end
    for name in pairs(X.compatible_shader_files or {}) do
        local file=path('~~/kairo-shaders/'..name)
        if not utils.file_info(file) and X.shader_path and utils.file_info(X.shader_path(file)) then
            rows[#rows+1]={name=name,path=file}
        end
    end
    table.sort(rows,function(a,b)
        local ka,kb=a.name:match('^KAIRO_')~=nil,b.name:match('^KAIRO_')~=nil
        if ka~=kb then return ka end
        return a.name:lower()<b.name:lower()
    end)
    X.shader_files=rows;return rows
end
local shader_cache
function X.refresh_shaders()
    X.shader_files=nil
    shader_cache=nil
    if X.shader_paths_reset then X.shader_paths_reset() end
    sel,offset=1,0
    dirty=true
    toast(X.ui_text('Shaders')..'  ·  '..#X.shaders())
end
function X.shader_rows()
    local files=X.shaders()
    local chain=X.shader_guard_saved and X.shader_guard_saved.chain or mp.get_property_native('glsl-shaders') or {}
    local suspended=X.shader_guard_saved
    local signature=(suspended and 'paused:' or '')..table.concat(chain,'\0')
    local renderer=gp('current-vo','')
    if renderer=='' then renderer=gp('vo','') end
    if shader_cache and shader_cache.files==files and shader_cache.chain==signature
        and shader_cache.renderer==renderer and shader_cache.language==prefs.language then
        return shader_cache.rows
    end
    local active,descriptions,kept={},{},{}
    if suspended then
        for _,p in ipairs(suspended.kept) do kept[X.key(path(p))]=true end
    end
    for _,p in ipairs(chain) do active[X.key(path(p))]=true end
    for _,profile in ipairs(X.profile_defs or {}) do
        local model=profile.pipeline and X.shader_models[profile.pipeline]
        if model and #model==1 and not descriptions[model[1]] then descriptions[model[1]]=profile.description end
    end
    local rows={}
    rows.enabled={}
    for _,entry in ipairs(files) do local item=entry
        local actual=X.shader_path and X.shader_path(item.path) or item.path
        local applied=active[X.key(actual)] or active[X.key(item.path)]
        local paused=suspended and applied and not (kept[X.key(actual)] or kept[X.key(item.path)])
        if applied then rows.enabled[#rows.enabled+1]=#rows+1 end
        local supported,reason=true,nil
        if X.shader_supported then supported,reason=X.shader_supported(actual) end
        local family=item.name:match('^KAIRO_') and 'KAIRO' or item.name:match('^Anime4K') and 'Anime4K' or item.name:match('^ArtCNN') and 'ArtCNN'
        local purpose=family and item.name:gsub('%.glsl$',''):gsub('^'..family..'_?',''):gsub('_',' ')
        rows[#rows+1]={title=purpose and (family..'  ·  '..purpose) or item.name,
            sub=not supported and reason or descriptions[item.name] or purpose and X.ui_text(applied and 'Active shader' or 'Enable shader') or item.path,value=paused and X.ui_text('Paused') or applied and 'ON' or not supported and 'UNAVAILABLE' or 'OFF',fn=function()
            local enabled=not applied
            if enabled and not supported then toast(reason);return end
            if X.shader_guard_restore and not X.shader_guard_restore() then return end
            local ok=mp.commandv('change-list','glsl-shaders',enabled and 'append' or 'remove',actual)
            if not enabled and actual~=item.path then mp.commandv('change-list','glsl-shaders','remove',item.path) end
            if ok then
                if type(prefs.kairo_shaders)~='table' then prefs.kairo_shaders={} end
                prefs.kairo_shaders[item.path]=enabled or nil;save_prefs();dirty=true
            else toast('Shader unavailable with current video output') end
        end}
    end
    rows[#rows+1]={title='Disable KAIRO shader choices',sub='Keep shaders selected elsewhere in your configuration',value='Reset',fn=function()
        if X.shader_guard_restore and not X.shader_guard_restore() then return end
        for p in pairs(type(prefs.kairo_shaders)=='table' and prefs.kairo_shaders or {}) do
            local actual=X.shader_path and X.shader_path(p) or p
            mp.commandv('change-list','glsl-shaders','remove',actual)
            if actual~=p then mp.commandv('change-list','glsl-shaders','remove',p) end
        end
        prefs.kairo_shaders={};save_prefs();dirty=true
    end}
    shader_cache={files=files,chain=signature,renderer=renderer,language=prefs.language,rows=rows}
    return rows
end
local function moving_video(track)
    return track.type=='video' and not track.image and not track.albumart
end
function X.playing_video_track()
    for _,track in ipairs(mp.get_property_native('track-list') or {}) do
        if track.selected and moving_video(track) then return true end
    end
    return false
end
-- Music System loads the cover from its own cache. Avoid probing sidecars
-- and decoding a second, hidden video plane underneath it for local songs.
function X.prepare_music_output(file)
    if prefs.music_mode~='yes' or file:match('^%a[%w+.-]*://') then return end
    local ext=file:match('%.([%w]+)$')
    if not ext or not X.audio_extensions[ext:lower()] then return end
    local window=gp('force-window','')
    if window~='yes' and window~='immediate' then return end
    if gp('audio-display','')~='embedded-first' or gp('cover-art-auto','')~='exact' then return end
    if mp.set_property('file-local-options/audio-display','no') then
        mp.set_property('file-local-options/cover-art-auto','no')
    end
end
function X.audio_file()
    local audio,video=false,false
    for _,t in ipairs(mp.get_property_native('track-list') or {}) do
        if t.type=='audio' then audio=true end
        if moving_video(t) then video=true end
    end
    return audio and not video
end
X.visualizer_names={'Off','Spectrum','Mirror','Waveform','Stereo','Spectrogram'}
function X.visualizer_graph(kind,aid)
    local high=prefs.visualizer_quality=='High'
    local width,height,fps=high and 1280 or 768,high and 320 or 192,high and 30 or 24
    local size=width..'x'..height
    local palette=X.palette_colors(prefs.color_theme)
    local accent,bg=palette.jade or C.jade,palette.deep or C.deep
    local filter
    if kind=='Spectrum' or kind=='Mirror' then
        -- Group FFT bins into visible columns before scaling to the display.
        local bins=high and 128 or 96
        local h=kind=='Mirror' and height/2 or height
        filter=string.format('showfreqs=s=%dx%d:r=%d:mode=bar:ascale=cbrt:fscale=log:win_size=2048:averaging=3:colors=white|white',bins,h,fps)
        if kind=='Mirror' then filter=filter..',split[top][bottom];[bottom]vflip[reflection];[top][reflection]vstack' end
    elseif kind=='Waveform' or kind=='Stereo' then
        filter='showwaves=s='..size..':r='..fps..':colors=white|white:draw=full:scale=sqrt:mode='..
            (kind=='Stereo' and 'p2p:split_channels=1' or 'cline')
    elseif kind=='Spectrogram' then
        filter='showspectrum=s='..size..':slide=scroll:mode=combined:color=intensity:scale=log:fscale=log:fps='..fps
    else return nil end
    -- A luminance ramp preserves quieter traces and lifts peaks toward pearl.
    local function color(i)
        local from=tonumber(bg:sub(i,i+1),16)
        local to=tonumber(accent:sub(i,i+1),16)
        return string.format("min(val,192)*%.6f+%d+max(val-192,0)*%.6f",(to-from)/192,from,(255-to)/90)
    end
    filter=filter..",format=gray,format=rgb24,lutrgb=r='"..color(1).."':g='"..color(3).."':b='"..color(5).."'"
    if kind=='Spectrum' or kind=='Mirror' then filter=filter..',scale='..size..':flags=neighbor' end
    -- Keep resampling and stereo conversion on the analysis branch only.
    return string.format('[aid%d]asplit=2[ao][kairo_vis];[kairo_vis]aformat=sample_rates=48000:channel_layouts=stereo,%s,setsar=1,format=yuv420p[vo]',aid,filter)
end
function X.visualizer_restore()
    if X.visualizer_owned then
        if gp('lavfi-complex','')==X.visualizer_owned then
            if not mp.set_property('lavfi-complex',X.visualizer_previous or '') then
                toast('Visualizer could not be stopped')
                return
            end
            -- mpv hands the audio track to lavfi and can leave aid=no on detach.
            -- Restore that exact track only while the original file is still loaded.
            if X.media_loaded and X.visualizer_input and gp('path')==X.visualizer_file and not gn('aid') then
                -- The option may still equal the previous id even though the
                -- active track is gone. Force an actual selection change.
                mp.set_property('aid','no')
                if not mp.set_property('aid',tostring(X.visualizer_input)) then toast('Could not restore audio track') end
            end
        end
        X.visualizer_owned,X.visualizer_input,X.visualizer_file=nil,nil,nil
        if X.apply_video_margins then X.apply_video_margins(mode) end
    end
end
function X.visualizer_apply()
    if not X.audio_only or prefs.music_mode=='no' and not X.music_session and mode~='music' or prefs.visualizer=='Off' then X.visualizer_restore();dirty=true;return end
    local aid=gn('aid') or (X.visualizer_owned and X.visualizer_input)
    if not aid then for _,t in ipairs(mp.get_property_native('track-list') or {}) do if t.type=='audio' then aid=t.id;break end end end
    if not aid then return end
    local old=gp('lavfi-complex','')
    if old~='' and old~=X.visualizer_owned then toast('Visualizer skipped: a custom audio/video graph is active');return end
    local graph=X.visualizer_graph(prefs.visualizer,aid)
    if not graph or graph==old then return end
    if not X.visualizer_owned then X.visualizer_previous=old end
    local ok=mp.set_property('lavfi-complex',graph)
    if ok then X.visualizer_owned=graph;X.visualizer_input=aid;X.visualizer_file=gp('path');if X.apply_video_margins then X.apply_video_margins(mode) end else toast('Visualizer could not be started') end
    dirty=true
end
function X.visualizer_cycle()
    local names=X.visualizer_names;local index=1
    for i,n in ipairs(names) do if prefs.visualizer==n then index=i end end
    prefs.visualizer=names[index%#names+1];save_prefs();X.visualizer_apply()
end
function X.music_open()
    if X.jam_music_media() then set_mode('music');return end
    if not idle() and not X.audio_only then toast('Music view is available for audio-only media');return end
    set_mode('music');X.visualizer_apply()
end
