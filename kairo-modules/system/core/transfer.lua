local function safe_export_prefs(src)
    local out={}
    for k,v in pairs(src or {}) do
        if k~='lastfm_session' and k~='lastfm_user' then out[k]=v end
    end
    return out
end
function X.preference_data(data)
    if type(data)~='table' or type(data.ui)~='table' or type(data.options)~='table' then return nil,'Invalid preferences structure' end
    if data.kind and data.kind~='kairo-preferences' then return nil,'This file is not a preferences export' end
    local result={ui={},options={}}
    local ui=safe_export_prefs(data.ui);X.clean_appearance_preferences(ui)
    local function valid(spec,value)
        if spec.text_entry then return type(value)=='string' and #value<=256 and not value:find('[%c]') end
        if spec.language_priority then return X.language_priority_parse(value)~=nil end
        if spec.font then return X.valid_font(value) end
        if spec.min then return type(value)=='number' and value==value and value>=spec.min and value<=spec.max end
        if spec.values then for _,v in ipairs(spec.values) do if value==v then return true end end;return false end
        return type(value)==type(spec.default)
    end
    for key,spec in pairs(X.setting_specs or {}) do
        local target=spec.ui and result.ui or result.options
        local value=(spec.ui and ui or data.options)[key]
        if key=='color_theme' and type(ui.palette_presets)=='table' and type(ui.palette_presets[value])=='table' then result.ui.color_theme=value;value=nil end
        if value~=nil then if not valid(spec,value) then return nil,'Invalid value: '..key end;target[key]=value end
    end
    for _,f in ipairs(X.eq_freqs) do
        local key='eq_'..f;local v=data.ui[key]
        if v~=nil then if type(v)~='number' or v~=v or v< -12 or v>12 then return nil,'Invalid equalizer gain' end;result.ui[key]=v end
    end
    result.ui.music_layout=nil
    result.ui.lastfm_enabled=nil;result.ui.lastfm_session=nil;result.ui.lastfm_user=nil;result.ui.discord_enabled=nil;result.ui.discord_tmpfiles=nil;result.ui.discord_upload_music=nil;result.ui.discord_music_cover_upload=nil;result.ui.discord_upload_video=nil;result.ui.discord_video_thumbnail_upload=nil;result.ui.lrclib_enabled=nil
    result.ui.home_layout=nil
    if data.ui.eq_preset then local found=false;for _,name in ipairs(X.eq_names) do if data.ui.eq_preset==name then found=true end end;if not found then return nil,'Invalid equalizer preset' end;result.ui.eq_preset=data.ui.eq_preset end
    if data.ui.custom_palette then
        if type(data.ui.custom_palette)~='table' then return nil,'Invalid palette' end
        result.ui.custom_palette={}
        for key,v in pairs(data.ui.custom_palette) do
            if X.color_defaults[key] then
                if type(v)~='string' or not v:match('^%x%x%x%x%x%x$') then return nil,'Invalid palette color' end
                result.ui.custom_palette[key]=v:upper()
            end
        end
    end
    if data.ui.palette_presets~=nil then
        if type(data.ui.palette_presets)~='table' then return nil,'Invalid color presets' end
        result.ui.palette_presets={};local count=0
        for name,colors in pairs(data.ui.palette_presets) do
            count=count+1;if count>120 or type(name)~='string' or #name<1 or #name>80 or name:find('[%c{}\\]') or type(colors)~='table' then return nil,'Invalid color preset' end
            local clean={};for k,v in pairs(colors) do if not X.color_defaults[k] or type(v)~='string' or not v:match('^%x%x%x%x%x%x$') then return nil,'Invalid preset color' end;clean[k]=v:upper() end
            result.ui.palette_presets[name]=clean
        end
    end
    if data.ui.kairo_shaders then
        if type(data.ui.kairo_shaders)~='table' then return nil,'Invalid shader preferences' end
        result.ui.kairo_shaders={}
        local known={};for _,entry in ipairs(X.shaders()) do known[X.key(entry.path)]=entry.path end
        for file,enabled in pairs(data.ui.kairo_shaders) do if type(file)=='string' and enabled==true and known[X.key(file)] then result.ui.kairo_shaders[known[X.key(file)]]=true end end
    end
    return result
end
function X.library_data(data)
    if type(data)~='table' or data.kind and data.kind~='kairo-library' then return nil,'Invalid library export' end
    data=data.library or data
    if type(data.roots)~='table' or type(data.files)~='table' or #data.files>100000 or #data.roots>500 then return nil,'Invalid library index' end
    local result={path_key_revision=data.path_key_revision==1 and 1 or nil,roots={},files={},added={},overrides={},artwork={},media={},favorites={},favorite_paths={},favorite_metadata={},progress={},server_media={}}
    local function number(v) local n=tonumber(v);return n and n==n and n>=0 and n<1000000000000 and n or 0 end
    for _,k in ipairs({'roots','files'}) do
        for _,p in ipairs(data[k]) do
            if type(p)~='string' or p=='' or #p>32768 or p:find('%z') or p:match('^%a[%w+.-]*://') then return nil,'Invalid local media path' end
            result[k][#result[k]+1]=absolute(p)
        end
    end
    for _,k in ipairs({'added','overrides','artwork','media','favorites','favorite_paths','favorite_metadata','progress'}) do
        if data[k] and type(data[k])~='table' then return nil,'Invalid index field: '..k end
        for key,v in pairs(data[k] or {}) do if type(key)=='string' and #key<65536 then
            if k=='added' and type(v)=='number' and v==v and v>=0 then result[k][key]=v
            elseif k=='artwork' and type(v)=='string' and not v:find('%z') then result[k][key]=v
            elseif k=='favorites' and v==true then result[k][key]=true
            elseif k=='favorite_paths' and type(v)=='string' and #v<=32768 and not v:find('%z') then result[k][key]=v
            elseif k=='favorite_metadata' and type(v)=='table' then local e={};for _,f in ipairs({'title','artist','album','kind'}) do if type(v[f])=='string' and #v[f]<=4096 then e[f]=v[f] end end;result[k][key]=e
            elseif k=='progress' and type(v)=='table' then
                result[k][key]={pos=number(v.pos),duration=number(v.duration),completed=v.completed==true,updated=number(v.updated)}
            elseif (k=='overrides' or k=='media') and type(v)=='table' then
                local entry={}
                for _,f in ipairs({'title','kind','series','season','episode','artist','album','year','track'}) do
                    local value=v[f]
                    if value~=nil then
                        if f=='season' or f=='episode' or f=='track' then
                            value=tonumber(value);if not value or value~=value or value<0 or value>=1000000 then return nil,'Invalid numeric metadata' end;entry[f]=math.floor(value)
                        elseif f=='year' and type(value)=='number' and value==value and math.abs(value)<1000000 then entry[f]=value
                        elseif type(value)=='string' and #value<=4096 then
                            if f=='kind' and not ({Auto=true,Movies=true,Series=true,Music=true})[value] then return nil,'Invalid media type' end
                            entry[f]=value
                        else return nil,'Invalid text metadata' end
                    end
                end
                if type(v.has_art)=='boolean' then entry.has_art=v.has_art end
                if type(v.fingerprint)=='string' and #v.fingerprint<1024 then entry.fingerprint=v.fingerprint end
                result[k][key]=entry
            end
        end end
    end
    if data.server_media and type(data.server_media)~='table' then return nil,'Invalid server media' end
    for uri,item in pairs(data.server_media or {}) do
        local entry=X.media_server_library_record and X.media_server_library_record(uri,item)
        if entry then result.server_media[uri]=entry end
    end
    return result
end
function X.apply_shader_choices(previous)
    if X.shader_guard_restore and not X.shader_guard_restore() then return end
    local selected=type(prefs.kairo_shaders)=='table' and prefs.kairo_shaders or {}
    local function resolved(file) return X.shader_path and X.shader_path(file) or path(file) end
    for file in pairs(previous or {}) do if not selected[file] then
        mp.commandv('change-list','glsl-shaders','remove',resolved(file))
        if resolved(file)~=file then mp.commandv('change-list','glsl-shaders','remove',file) end
    end end
    local active={};for _,file in ipairs(mp.get_property_native('glsl-shaders') or {}) do active[X.key(path(file))]=true end
    for file,enabled in pairs(selected) do if enabled then
        local actual=resolved(file)
        if not X.shader_supported or X.shader_supported(actual) then
            if actual~=file and active[X.key(path(file))] then
                mp.commandv('change-list','glsl-shaders','remove',file);active[X.key(path(file))]=nil
            end
            if not active[X.key(actual)] and utils.file_info(actual) then
                mp.commandv('change-list','glsl-shaders','append',actual);active[X.key(actual)]=true
            end
        end
    end end
end
function X.transfer(kind,operation)
    X.file_dialog(operation=='export' and ('Export '..kind) or ('Import '..kind),'KAIRO JSON|*.json|All files|*.*',operation=='export',function(file)
        if not file then return end
        if operation=='export' then
            local data=kind=='library' and {schema=1,kind='kairo-library',library=X.library} or {schema=1,kind='kairo-preferences',ui=safe_export_prefs(prefs),options=stored}
            if write(file,data) then toast('Export saved') else toast('Export could not be saved') end
            return
        end
        local info=utils.file_info(file)
        if not info or info.size>32*1024*1024 then toast('Import file missing or larger than 32 MB');return end
        local f=io.open(file,'rb');if not f then toast('Import file could not be read');return end
        local text=f:read('*a');f:close()
        local data=utils.parse_json(text)
        local valid,err
        if kind=='library' then valid,err=X.library_data(data) else valid,err=X.preference_data(data) end
        if not valid then toast(err or 'Import validation failed');return end
        X.import_pending={kind=kind,data=valid};set_mode('import-confirm')
    end)
end
function X.import_rows()
    local pending=X.import_pending;if not pending then return {} end
    return {
        {title='Cancel import',sub='Keep current data',fn=function() X.import_pending=nil;set_mode('settings') end},
        {title=pending.kind=='library' and 'Merge library index' or 'Import validated preferences',sub='A backup of current data is written first',value='Confirm',fn=function()
            if pending.kind=='library' then
                if X.scan_busy then toast('Wait for indexing to finish');return end
                if not write(path('~~/kairo-library-pre-import.json'),X.library) then toast('Backup failed; import canceled');return end
                local data=pending.data
                X.migrate_path_keys(data)
                local function copy(src)
                    local out=setmetatable({},getmetatable(src))
                    for k,v in pairs(src) do out[k]=v end
                    return out
                end
                local merged=copy(X.library)
                for _,k in ipairs({'roots','files'}) do
                    local values,seen=copy(X.library[k]),{}
                    for _,p in ipairs(values) do seen[X.key(p)]=true end
                    for _,p in ipairs(data[k]) do if not seen[X.key(p)] then values[#values+1]=p;seen[X.key(p)]=true end end
                    merged[k]=values
                end
                for _,k in ipairs({'added','overrides','artwork','media','favorites','favorite_paths','favorite_metadata','progress','server_media'}) do
                    local values=copy(X.library[k] or {})
                    for key,v in pairs(data[k]) do if values[key]==nil then values[key]=v end end
                    merged[k]=values
                end
                -- Progress is already in the merged index. The live progress
                -- store is merged by timestamp at startup and retains its own save lifecycle.
                if not write(path('~~/kairo-library.json'),merged) then toast('Library import could not be saved');return end
                X.library=merged;X.playback_tags_dirty=false;X.pending_tags=nil;X.bump_index()
                X.open_library();X.invalidate()
            else
                if not write(path('~~/kairo-preferences-pre-import.json'),{ui=safe_export_prefs(prefs),options=stored}) then toast('Backup failed; import canceled');return end
                local previous_shaders=type(prefs.kairo_shaders)=='table' and prefs.kairo_shaders or {}
                if not X.commit_preference_values(pending.data.ui,pending.data.options) then return end
                X.setting_undo_stack={};X.setting_redo_stack={}
                for key in pairs(pending.data.ui) do
                    if key~='cache_limit_mb' and key~='cache_max_days' then X.feature_changed(key) end
                end
                if prefs.history=='no' then current=nil;X.history_candidate=nil end
                X.palette_refresh();X.palette_apply();X.apply_eq();X.normalize_apply();X.visualizer_apply()
                local profile_ok=X.profile(prefs.av_profile,true)
                X.apply_shader_choices(previous_shaders);X.update_font_options();X.search_index_reset()
                set_mode('settings')
                if not profile_ok then
                    X.import_pending=nil;toast('Preferences imported; video profile unavailable');return
                end
            end
            X.import_pending=nil;toast('Import complete')
        end}
    }
end
