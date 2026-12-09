-- Drive the player in a separate configuration for documentation captures.
local mp=require'mp'
local utils=require'mp.utils'
local source=assert(os.getenv('KAIRO_CAPTURE_SOURCE'))
local demo=assert(os.getenv('KAIRO_CAPTURE_LIBRARY'))
local meta_dir=assert(os.getenv('KAIRO_CAPTURE_META'))
local c=dofile(source..'/scripts/kairo.lua')
local function snapshot(name)
    local f=assert(io.open(meta_dir..'/'..name..'-app.json','wb'))
    f:write(assert(utils.format_json({scene=name,mode=c.mode,version=c.KAIRO_VERSION,language=c.prefs.language,theme=c.prefs.color_theme,ui_scale=c.prefs.ui_scale,text_scale=c.prefs.text_scale,panel_mode=c.prefs.panel_mode,panel_opacity=c.prefs.panel_opacity,eq_preset=c.prefs.eq_preset,eq_enabled=c.prefs.eq_enabled,profile=c.prefs.av_profile,osd=mp.get_property_native('osd-dimensions'),media_path=mp.get_property('path'),position=mp.get_property_number('time-pos'),duration=mp.get_property_number('duration'),library_count=#c.X.library.files,icon_count=#c.X.icons,category=c.category,selection=c.sel})))
    f:close()
end
mp.register_script_message('capture-scene',function(name)
    local themes={playback='Obsidian',home='Indigo',library='Emerald',settings='Olive',profiles='Sakura',equalizer='Glacier'}
    c.prefs.color_theme=assert(themes[name])
    c.prefs.language=({home='EN / JP',equalizer='Português'})[name] or 'English only'
    c.X.palette_apply()
    c.input_mode='keyboard';c.hover_id=nil;c.sel=1;c.offset=0
    if name=='playback' then
        c.panel_pinned=true;c.set_mode('panel')
    elseif name=='home' then
        c.panel_pinned=false;c.set_mode('home')
    elseif name=='library' then
        c.X.ensure_library()
        if #c.X.library.roots==0 then c.X.library.roots={demo};c.X.save_library();c.X.scan() end
        c.X.open_library()
    elseif name=='settings' then
        c.set_mode('settings')
        for i,cat in ipairs(c.cats)do if cat.e=='Interface' then c.X.settings_category(i,'rows');c.settings_row=1;break end end
    elseif name=='profiles' then
        c.set_mode('profiles');c.sel=6
    elseif name=='equalizer' then
        c.X.eq_preset('Warm');c.X.eq_band=3;c.set_mode('equalizer')
    else error('Unknown capture scene: '..tostring(name)) end
    c.dirty=true;c.X.wake()
    mp.add_timeout(1,function()snapshot(name)end)
end)
mp.register_script_message('capture-refresh-metadata',function(name)snapshot(name)end)

mp.register_script_message('capture-integrations',function(language,position,name)
    c.prefs.language=language
    c.input_mode='keyboard';c.hover_id=nil;c.sel=1;c.offset=0
    c.set_mode('settings')
    for i,cat in ipairs(c.cats)do
        if cat.e=='Integrations' then
            c.X.settings_category(i,'rows');c.offset=0
            local target=(position=='music' or position=='help') and 'Upload local music covers' or 'Discord artwork status'
            for j,r in ipairs(cat.rows)do if r.e==target then c.settings_row=j;break end end
            c.rowpage(cat.rows);if position=='help' then c.X.setting_info(cat.rows[c.settings_row]) end;break
        end
    end
    c.dirty=true;c.X.wake()
    mp.add_timeout(.8,function()
        snapshot(name)
        local rows={};local cat=c.cats[c.category]
        for i=c.offset+1,math.min(#cat.rows,c.offset+c.X.settings_capacity())do
            local r=cat.rows[i]
            rows[#rows+1]={index=i,key=r.k,title=r.e,localized=c.X.ui_text(r.e),value=r.value and r.value() or (r.k and c.prefs[r.k])}
        end
        local f=assert(io.open(meta_dir..'/'..name..'-rows.json','wb'));f:write(assert(utils.format_json(rows)));f:close()
        local a=assert(io.open(meta_dir..'/'..name..'.ass-events','wb'));a:write(c.overlay.data or '');a:close()
    end)
end)
