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
    {name='Original',description='Restore the renderer values captured before a KAIRO profile.',values=nil},
    {name='Efficient',description='Lower-cost scaling for laptops and large resolutions.',values={scale='bilinear',dscale='bilinear',cscale='bilinear',deband='no',interpolation='no',['video-sync']='audio'}},
    {name='Balanced',description='Clean scaling with moderate rendering cost.',values={scale='spline36',dscale='mitchell',cscale='spline36',deband='no',interpolation='no',['video-sync']='audio'}},
    {name='Anime',description='Sharp upscaling and gentle debanding for animation.',values={scale='ewa_lanczossharp',dscale='mitchell',cscale='ewa_lanczos',deband='yes',['deband-iterations']=1,['deband-threshold']=24,interpolation='no',['video-sync']='audio'}},
    {name='Cinema',description='Smooth scaling and debanding without frame interpolation.',values={scale='ewa_lanczos',dscale='mitchell',cscale='ewa_lanczos',deband='yes',['deband-iterations']=1,['deband-threshold']=32,interpolation='no',['video-sync']='audio'}}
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
function X.profile(name)
    local def
    for _,p in ipairs(X.profile_defs) do if p.name==name then def=p end end
    if not def then return end
    if not next(X.profile_original) then
        for _,k in ipairs(X.profile_keys) do X.profile_original[k]=gp(k) end
    end
    local before={}
    for _,k in ipairs(X.profile_keys) do before[k]=gp(k) end
    local values=def.values or X.profile_original
    for k,v in pairs(values) do
        if not mp.set_property(k,tostring(v)) then
            for old,value in pairs(before) do mp.set_property(old,value) end
            toast('Profile unavailable on this renderer; previous values restored');return
        end
    end
    prefs.av_profile=name;save_prefs();dirty=true;toast('Video profile: '..name)
end
function X.profile_rows()
    local rows={}
    for _,def in ipairs(X.profile_defs) do local p=def
        rows[#rows+1]={title=p.name,sub=p.description,value=prefs.av_profile==p.name and 'ACTIVE' or '',fn=function() X.profile(p.name) end}
    end
    rows[#rows+1]={title='Shaders',sub='Toggle bundled and existing local GLSL shaders',value='>',fn=function() set_mode('shaders') end}
    rows[#rows+1]={title='Equalizer',sub='Ten audio bands, presets and automatic headroom',value='>',fn=function() set_mode('equalizer') end}
    return rows
end
function X.shaders()
    if X.shader_files then return X.shader_files end
    local rows={}
    for _,dir in ipairs({path('~~/kairo-shaders'),path('~~/shaders')}) do
        for _,name in ipairs(utils.readdir(dir,'files') or {}) do if name:lower():match('%.glsl$') or name:lower():match('%.hook$') then
            rows[#rows+1]={name=name,path=utils.join_path(dir,name)}
        end end
    end
    table.sort(rows,function(a,b) return a.name:lower()<b.name:lower() end)
    X.shader_files=rows;return rows
end
function X.shader_rows()
    local active={}
    for _,p in ipairs(mp.get_property_native('glsl-shaders') or {}) do active[X.key(path(p))]=true end
    local rows={}
    for _,entry in ipairs(X.shaders()) do local item=entry
        rows[#rows+1]={title=item.name,sub=item.path,value=active[X.key(item.path)] and 'ON' or 'OFF',fn=function()
            local enabled=not active[X.key(item.path)]
            local ok=mp.commandv('change-list','glsl-shaders',enabled and 'append' or 'remove',item.path)
            if ok then
                if type(prefs.kairo_shaders)~='table' then prefs.kairo_shaders={} end
                prefs.kairo_shaders[item.path]=enabled or nil;save_prefs();dirty=true
            else toast('Shader unavailable with current video output') end
        end}
    end
    rows[#rows+1]={title='Disable KAIRO shader choices',sub='Keep shaders selected elsewhere in your configuration',value='Reset',fn=function()
        for p in pairs(type(prefs.kairo_shaders)=='table' and prefs.kairo_shaders or {}) do mp.commandv('change-list','glsl-shaders','remove',p) end
        prefs.kairo_shaders={};save_prefs();dirty=true
    end}
    rows[#rows+1]={title='Refresh shader list',sub='Read files from kairo-shaders and shaders',value='↻',fn=function() X.shader_files=nil;dirty=true end}
    return rows
end
function X.audio_file()
    local audio,video=false,false
    for _,t in ipairs(mp.get_property_native('track-list') or {}) do
        if t.type=='audio' then audio=true end
        if t.type=='video' and not t.image and not t.albumart then video=true end
    end
    return audio and not video
end
function X.visualizer_graph(kind,aid)
    local high=prefs.visualizer_quality=='High';local size=high and '1280x320' or '768x192';local fps=high and '30' or '24'
    local palette=X.palette_colors(prefs.color_theme);local accent=palette.jade or C.jade;local bg=palette.deep or C.deep
    local filter
    if kind=='Spectrum' then filter='showfreqs=s='..size..':r='..fps..':mode=bar:ascale=sqrt:fscale=log:colors=white'
    elseif kind=='Waveform' then filter='showwaves=s='..size..':r='..fps..':mode=line:colors=white'
    elseif kind=='Spectrogram' then filter='showspectrum=s='..size..':slide=scroll:mode=combined:color=intensity:scale=log:fps='..fps
    else return nil end
    local function color(i) local from=tonumber(bg:sub(i,i+1),16);local to=tonumber(accent:sub(i,i+1),16);return string.format("val*%.6f+%d",(to-from)/255,from) end
    filter=filter..",format=gray,format=rgb24,lutrgb=r='"..color(1).."':g='"..color(3).."':b='"..color(5).."'"
    return string.format('[aid%d]asplit=2[ao][kairo_vis];[kairo_vis]%s,format=yuv420p[vo]',aid,filter)
end
function X.visualizer_restore()
    if X.visualizer_owned then
        if gp('lavfi-complex','')==X.visualizer_owned then mp.set_property('lavfi-complex',X.visualizer_previous or '') end
        X.visualizer_owned=nil;if X.apply_video_margins then X.apply_video_margins(mode) end
    end
end
function X.visualizer_apply()
    if not X.audio_only or prefs.music_mode=='no' or prefs.music_mode=='Manual' and mode~='music' or prefs.visualizer=='Off' then X.visualizer_restore();dirty=true;return end
    local aid=gn('aid')
    if not aid then for _,t in ipairs(mp.get_property_native('track-list') or {}) do if t.type=='audio' then aid=t.id;break end end end
    if not aid then return end
    local old=gp('lavfi-complex','')
    if old~='' and old~=X.visualizer_owned then toast('Visualizer skipped: a custom audio/video graph is active');return end
    local graph=X.visualizer_graph(prefs.visualizer,aid)
    if not graph or graph==old then return end
    if not X.visualizer_owned then X.visualizer_previous=old end
    local ok=mp.set_property('lavfi-complex',graph)
    if ok then X.visualizer_owned=graph;if X.apply_video_margins then X.apply_video_margins(mode) end else toast('Visualizer could not be started') end
    dirty=true
end
function X.visualizer_cycle()
    local names={'Off','Spectrum','Waveform','Spectrogram'};local index=1
    for i,n in ipairs(names) do if prefs.visualizer==n then index=i end end
    prefs.visualizer=names[index%#names+1];save_prefs();X.visualizer_apply()
end
function X.music_open()
    if not idle() and not X.audio_only then toast('Music view is available for audio-only media');return end
    set_mode('music');X.visualizer_apply()
end
