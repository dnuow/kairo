X.color_defaults={}
for k,v in pairs(C) do X.color_defaults[k]=v end
X.builtin_palettes=prefs._builtin_palettes;X.builtin_theme_names=prefs._builtin_theme_names;prefs._builtin_palettes=nil;prefs._builtin_theme_names=nil
local function valid(v) return type(v)=='string' and v:match('^%x%x%x%x%x%x$') end
function X.palette_colors(name,original)
    local colors={};local override=not original and prefs.palette_presets[name]
    local legacy=not original and name=='Custom' and prefs.custom_palette or nil
    if name=='Sync to wallpaper' then override=X.wallpaper_colors or X.builtin_palettes.Obsidian end
    local builtin=X.builtin_palettes[name]
    local old=prefs.color_theme
    for k,v in pairs(X.color_defaults) do
        local c=override and override[k] or type(legacy)=='table' and legacy[k] or builtin and builtin[k]
        if not valid(c) then
            if not override and not builtin and name~='Custom' then prefs.color_theme=name;local b=rgb(v);prefs.color_theme=old;c=b:sub(5,6)..b:sub(3,4)..b:sub(1,2) else c=v end
        end
        colors[k]=c:upper()
    end
    return colors
end
function X.theme_background() return valid(C.bg) and C.bg or '000000' end
local applied_background
function X.apply_theme_background()
    local b=rgb(X.visualizer_uses_deep_background and valid(C.deep) and C.deep or X.theme_background())
    local target='#'..b:sub(5,6)..b:sub(3,4)..b:sub(1,2)
    if applied_background==target then return end
    -- mpv 0.37 used "background" for the color. Newer versions use it for a mode.
    if mp.set_property('background-color',target) or mp.set_property('background',target) then
        applied_background=target
    end
end
function X.palette_apply()
    X.palette_revision=(X.palette_revision or 0)+1
    local name=prefs.color_theme
    if X.wallpaper_watch then X.wallpaper_watch(name=='Sync to wallpaper') end
    local colors=X.palette_colors(name)
    if name~='Sync to wallpaper' and not prefs.palette_presets[name] and not X.builtin_palettes[name] and name~='Custom' then colors=X.color_defaults end
    for k,v in pairs(colors) do C[k]=v end
    color_cache={};X.clear_surface_cache();dirty=true
    X.apply_theme_background()
    if X.visualizer_owned and X.visualizer_apply then X.visualizer_apply() end
end
X.palette_apply()
function X.palette_refresh()
    for i=#theme_names,1,-1 do if not X.builtin_theme_names[theme_names[i]] then table.remove(theme_names,i) end end
    local extra={};for name in pairs(prefs.palette_presets) do if not X.builtin_theme_names[name] then extra[#extra+1]=name end end;table.sort(extra);for _,name in ipairs(extra) do theme_names[#theme_names+1]=name end
    if X.search_index_reset then X.search_index_reset() end
end
local function copy(t) if type(t)~='table' then return nil end;local out={};for k,v in pairs(t) do out[k]=v end;return out end
function X.palette_snapshot(name)
    return {name=name,colors=copy(prefs.palette_presets[name]),custom=name=='Custom' and copy(prefs.custom_palette) or nil,active=prefs.color_theme}
end
function X.palette_save(state)
    local previous=X.palette_snapshot(state.name)
    prefs.palette_presets[state.name]=copy(state.colors)
    if state.name=='Custom' then prefs.custom_palette=copy(state.custom) end
    prefs.color_theme=state.active
    if not save_prefs() then
        prefs.palette_presets[state.name]=previous.colors
        if state.name=='Custom' then prefs.custom_palette=previous.custom end
        prefs.color_theme=previous.active
        return false
    end
    X.palette_refresh();X.palette_apply()
    return true
end
function X.palette_record(before)
    if not X.setting_record then return end
    local after=X.palette_snapshot(before.name)
    X.setting_record({{restore=function(forward)
        return X.palette_save(forward and after or before)
    end}})
end
-- Keep surfaces in one hue family, with a separate accent and warm warning.
function X.generate_palette(h,offset,depth,chroma,saturation,light)
    depth,chroma=depth or 1,chroma or 1
    saturation,light=saturation or .71,light or .76
    local function paint(hue,s,l)
        local a=s*math.min(l,1-l)
        local function channel(n)
            local k=(n+hue/30)%12
            return math.floor(255*(l-a*math.max(-1,math.min(k-3,9-k,1)))+.5)
        end
        return string.format('%02X%02X%02X',channel(0),channel(8),channel(4))
    end
    local accent=h+offset
    local function surface(s,l) return paint(h,s*chroma,l*depth) end
    return {black=surface(.26,.035),bg=surface(.25,.073),deep=surface(.26,.115),
        panel=surface(.22,.17),line=surface(.19,.29),edge=surface(.23,.45),
        chrome=surface(.24,.25),jade=paint(accent,saturation,light),pearl=paint(h,.32,.97),
        mute=paint(h,.22,.80),lcd=paint(accent,saturation*.82,light+.09),ink=paint(h,.51,.12),
        amber=paint(36,.9,.72)}
end
local function luminance(hex)
    local function channel(i)
        local v=tonumber(hex:sub(i,i+1),16)/255
        return v<=.04045 and v/12.92 or ((v+.055)/1.055)^2.4
    end
    return .2126*channel(1)+.7152*channel(3)+.0722*channel(5)
end
local function readable(p)
    local threshold=4.5*(luminance(p.panel)+.05)-.05
    return luminance(p.jade)>=threshold and luminance(p.mute)>=threshold
        and luminance(p.pearl)>=threshold and luminance(p.lcd)+.05>=4.5*(luminance(p.ink)+.05)
end
local function distance(a,b)
    if not valid(b) then return math.huge end
    local sum=0
    for i=1,5,2 do sum=sum+(tonumber(a:sub(i,i+1),16)-tonumber(b:sub(i,i+1),16))^2 end
    return sum
end
local function distinct(p,old)
    return not old or (p.bg~=old.bg and distance(p.jade,old.jade)>=45^2
        and distance(p.panel,old.panel)>=12^2)
end
-- Analogous, split-complementary and complementary accents.
local harmonies={25,45,120,150,180}
local function random_palette(previous)
    local phase=math.floor(mp.get_time()*1000000)%360
    for attempt=1,32 do
        local h=(math.random(360)+phase)%360
        local offset=harmonies[math.random(#harmonies)]*(math.random(2)==1 and -1 or 1)+math.random(-9,9)
        local p=X.generate_palette(h,offset,math.random(72,119)/100,math.random(24,165)/100,
            math.random(50,92)/100,math.random(68,81)/100)
        if readable(p) and distinct(p,C) and distinct(p,previous) then return p end
    end
    -- Bounded fallback to the original, contrast-tested lightness range.
    for i=0,11 do
        local p=X.generate_palette(phase+i*30,37)
        if distinct(p,C) and distinct(p,previous) then return p end
    end
    return X.generate_palette(phase,37)
end
function X.roll_palette()
    local before=X.palette_snapshot('Random')
    local colors=random_palette(before.colors)
    if not X.palette_save({name='Random',active='Random',colors=colors}) then return false end
    X.palette_record(before)
    return true
end
function X.palette_create(name,source)
    name=tostring(name or ''):match('^%s*(.-)%s*$')
    if name=='' or #name>80 or name:find('[%c{}\\]') then return false end
    for _,v in ipairs(theme_names) do if v:lower()==name:lower() then return false end end
    if #theme_names>=120 then return false end
    local before=X.palette_snapshot(name)
    if not X.palette_save({name=name,colors=X.palette_colors(source or prefs.color_theme),active=name}) then return false,'save' end
    X.palette_record(before)
    return true
end
function X.palette_manage_rows()
    local rows={{title=X.language_text('新規プリセット','New color preset'),sub=X.language_text('現在の配色を複製','Copy the current palette'),fn=function()
        X.text_input('Preset name','',function(name)
            local ok,err=X.palette_create(name)
            if ok then X.palette_target=prefs.color_theme;set_mode('palette')
            elseif not err then toast('Invalid or duplicate palette name') end
        end)
    end}}
    for _,n in ipairs(theme_names) do
        if n=='Sync to wallpaper' then
            rows[#rows+1]={title=X.ui_text(n),sub=X.ui_text('Follow desktop colors'),palette=X.wallpaper_colors and n or nil,
                fn=function() X.setting_apply(X.setting_specs.color_theme,n) end}
        elseif n=='Random' then rows[#rows+1]={title=n,sub='Generate a new palette',palette=prefs.color_theme=='Random' and n or nil,fn=X.roll_palette}
        else
            rows[#rows+1]={title=n,palette=n,fn=function() X.palette_target=n;set_mode('palette') end}
        end
        rows[#rows].active=n==prefs.color_theme
    end
    return rows
end
function X.palette_apply_current()
    local name=X.palette_target or 'Custom'
    if X.setting_apply(X.setting_specs.color_theme,name) then toast('Palette applied') end
end
function X.palette_rows()
    local rows={};local name=X.palette_target or 'Custom';local colors=X.palette_colors(name)
    local labels={bg='Background',deep='Deep background',panel='Panel surface',edge='Edge',line='Divider',jade='Accent',pearl='Primary text',mute='Secondary text',lcd='Timer background',ink='Timer text',amber='Warning',chrome='Elevated surface',black='Dark contrast'}
    for _,key in ipairs({'bg','deep','panel','edge','line','jade','pearl','mute','lcd','ink','amber','chrome','black'}) do local k=key
        rows[#rows+1]={title=labels[k],sub='Choose color or enter RGB hex',swatch=true,value=colors[k],fn=function() X.palette_begin(k,labels[k],colors[k]);X.palette_edit.target=name end}
    end
    if X.builtin_theme_names[name] then rows[#rows+1]={title='Reset preset',sub='Restore original palette colors',fn=function()
        local before=X.palette_snapshot(name)
        if X.palette_save({name=name,custom={},active=prefs.color_theme}) then X.palette_record(before) end
    end}
    else rows[#rows+1]={title='Delete preset',sub=name,fn=function() set_mode('palette-delete') end} end
    return rows
end
function X.palette_delete_rows()
    local name=X.palette_target;return {{title='Cancel',sub=name,fn=back},{title='Confirm deletion',sub=name,fn=function()
        if not X.builtin_theme_names[name] then
            local before=X.palette_snapshot(name)
            if not X.palette_save({name=name,active=prefs.color_theme==name and 'Obsidian' or prefs.color_theme}) then return end
            X.palette_record(before)
        end
        back();back()
    end}}
end
