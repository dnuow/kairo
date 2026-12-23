hist, saved = read(hp), read(pp)
history={}
for _,v in ipairs(hist) do if type(v)=='table' and type(v.path)=='string' then history[#history+1]=v end end
-- Decoded arrays keep their JSON array marker, so assigning named settings
-- to a saved [] silently drops them on the next save.
local function settings_map(values)
    local result={}
    if type(values)=='table' then
        for k,v in pairs(values) do
            if type(k)=='string' then result[k]=v end
        end
    end
    return result
end
prefs,stored=settings_map(saved.ui),settings_map(saved.options)
-- Initial values and the corresponding Settings reset values share this table.
release_ui_defaults={
    -- Playback and music
    resume='yes', seek=5, volume_step=2, close_return='Context', close_playlist='Keep',
    playlist_export_paths='Portable', watch_quality='Auto', watch_host_fonts='no', watch_trust_sites='Popular video links', discord_tmpfiles='yes', music_mode='yes', music_auto_dj='no', music_crossfade=0, music_library_view='Albums', visualizer='Off',
    visualizer_quality='Balanced', normalization='Off', av_profile='Original', shader_protection='yes', eq_enabled='no',
    eq_headroom='yes', eq_preamp=0, eq_preset='Flat',
    -- Library and media history
    library_view='All media', library_sort='Title', library_filter='All', library_layout='Cards',
    library_preview_size='Small', library_recursive='yes', library_limit=50000, library_read_tags='yes',
    library_covers='yes', media_server_layout='Cards', media_server_download_dir='', library_progress='yes', library_resume='yes', library_completed=95,
    history='yes', history_delay=30, hide_completed_recent='no', history_limit=60, thumbnails='yes', thumbnail_engine='Auto', thumbnail_position=20,
    cache_limit_mb=384, cache_max_days=60,
    -- Timeline and capture
    timeline_preview='yes', preview_mode='Adaptive', timeline_interval=15, timeline_threads=1, timeline_fps=60,
    timeline_chapters='yes', timeline_bookmarks='yes', seek_live='yes', capture='subtitles',
    record_format='mkv', screenshot_dir='', record_dir='',
    -- Interface and appearance
    language='English only', matrix_presentation='Hanging panel', pause_video_in_menus='no',
    panel_height=18, panel_mode='Overlay', panel_opacity=90, auto_panel='yes', auto_hide='yes',
    right_click_back='no',
    hide=2000, ui_refresh='Adaptive', menu_gpu='no', idle_saving='yes', ui_clock='yes', clock_seconds='no',
    clock_24h='yes', timer_visible='yes', timer_style='Classic', material='Metallic', motion=120,
    motion_style='Fluid', density='Compact', scrollbars='Auto-hide', color_theme='Obsidian', gradient_quality='Smooth',
    bevel_strength=75, icon_style='Universal', icon_size=40, icon_color='Original', icon_opacity=100,
    appearance_preview='yes', font_ui='Zen Kaku Gothic New', font_media='Zen Kaku Gothic New',
    font_timer='D-DIN', font_technical='IBM Plex Sans', font_weight='Original', ui_scale=100,
    text_scale=100, osd_enabled='yes', osd_duration=1500, osd_opacity=90, osd_position='Top center',
    sounds='no', sound_style='Crystal', sound_volume=35,
    -- Integration and system preferences
    lrclib_enabled='no', lastfm_enabled='no', lastfm_session='', lastfm_user='', discord_enabled='no',
    discord_music='yes', discord_video='yes', discord_artwork='yes',
    discord_music_cover_upload='Follow RPC', discord_video_thumbnail_upload='Follow RPC',
    discord_music_details='{title}', discord_music_state='{artist} / {album}', discord_video_details='{title}',
    discord_video_state='Watching video', discord_music_image='', discord_video_image='',
    minimize_to_tray='no', close_to_tray='no', auto_update_check='yes', auto_update_install='yes',
}
for _,f in ipairs({31,62,125,250,500,1000,2000,4000,8000,16000}) do
    release_ui_defaults['eq_'..f]=0
end
if prefs.library_view==nil then prefs.library_view=({Files='All media',Folder='Folders',Series='Series'})[prefs.library_group] end
prefs.library_group=nil
if prefs.music_mode=="Auto" then prefs.music_mode="yes" end
if prefs.music_mode=="Manual" then prefs.music_mode="no" end
if prefs.auto_hide==nil then prefs.auto_hide=prefs.auto_panel=='no' and 'no' or 'yes' end
-- The visible music/video artwork policies replace the older upload booleans.
-- Do not copy those persisted defaults into the new policies; explicit Off choices are retained.
if type(prefs.pinned_folders)~='table' then prefs.pinned_folders={} end
if not ({['Extra Dense']=true,Dense=true,Compact=true,Small=true,Medium=true,Large=true,['Extra Large']=true})[prefs.library_preview_size] then prefs.library_preview_size='Small' end
if prefs.matrix_presentation~='Full window' then prefs.matrix_presentation='Hanging panel' end
if prefs.pause_video_in_menus~='yes' then prefs.pause_video_in_menus='no' end
if prefs.right_click_back~='yes' then prefs.right_click_back='no' end
prefs.home_layout=nil
prefs.playback_dock_revision=1
prefs.timer_opacity_mode=nil;prefs.timer_opacity=nil
function clean_appearance_preferences(p)
    if p.library_view=='Continue watching' then p.library_view='Continue' end
    if p.icon_color=='Jade' or p.icon_color~=nil and p.icon_color~='Original' and p.icon_color~='Monochrome' then p.icon_color='Original' end
    if p.timer_visible==nil and p.playback_layout=='Minimal' then p.timer_visible='no' end
    p.playback_layout=nil;p.timer_contrast=nil;p.lcd_gap=nil
    return p
end
clean_appearance_preferences(prefs)
for k,v in pairs(release_ui_defaults) do if prefs[k]==nil then prefs[k]=v end end
prefs.typography_revision=4
prefs.music_layout=nil
prefs.library_limit_revision=2
prefs.gradient_revision=2
icon_themes={'Universal'}
theme_names={'Obsidian','Emerald','Silver','Amber','Sakura','Marine','Graphite','Cobalt','Indigo','Amethyst','Burgundy','Copper','Sepia','Olive','Glacier','Teal','Pearl','Rosewood','Aubergine','Midnight Gold','Petrol','Ochre','Dusk','Sea Glass','Custom','Random'}
if package.config:sub(1,1)=='\\' then table.insert(theme_names,1,'Sync to wallpaper') end
prefs._builtin_palettes={
    Cobalt={bg='090F1C',deep='111C2D',panel='1A2A41',edge='466387',line='2E4562',jade='83ACEE',pearl='E7EFFB',mute='A4B6CF',lcd='C4D9FA',ink='13243D',amber='E8C88E',chrome='3F5E87',black='050913'},
    Indigo={bg='100E20',deep='1C1930',panel='292442',edge='615982',line='403957',jade='A9A2E9',pearl='EFECFC',mute='B8B1D1',lcd='DED9FA',ink='24203B',amber='E9C488',chrome='514976',black='0A0815'},
    Amethyst={bg='150E1D',deep='23162F',panel='322240',edge='715581',line='50385D',jade='C09ADB',pearl='F4EBF9',mute='C4B0CF',lcd='E5D0F1',ink='32213D',amber='E6C38D',chrome='674C78',black='0B0712'},
    Burgundy={bg='190D14',deep='2A1520',panel='3C202C',edge='855361',line='5E3846',jade='D28F9F',pearl='F8EAF0',mute='CDB0BB',lcd='EBC7D1',ink='3D202A',amber='EAC18B',chrome='774754',black='10070B'},
    Copper={bg='19110D',deep='2A1C16',panel='3A2920',edge='88634B',line='624534',jade='D7A578',pearl='F8EFE6',mute='CDB7A4',lcd='F2D6BB',ink='3B271B',amber='F1CF80',chrome='815A41',black='0D0906'},
    Sepia={bg='181510',deep='282319',panel='383125',edge='84765A',line='5B503C',jade='C9B27B',pearl='F5F0E4',mute='C5BA9F',lcd='ECE0BB',ink='37301E',amber='E6BF77',chrome='77694E',black='0D0B08'},
    Olive={bg='12150C',deep='1D2515',panel='293321',edge='63744B',line='465337',jade='A9C47B',pearl='EDF2E3',mute='B4C0A1',lcd='DDE9BE',ink='28351A',amber='E3BF80',chrome='596B42',black='090D06'},
    Glacier={bg='0C1419',deep='15252E',panel='203540',edge='527B89',line='365766',jade='95C9D9',pearl='EAF5F8',mute='ABC5CE',lcd='D5EFF4',ink='19323D',amber='EBCB91',chrome='456E7D',black='060C10'},
    Teal={bg='091713',deep='122922',panel='1B3A32',edge='478479',line='305E53',jade='83CBB9',pearl='E8F7F1',mute='A6C9BF',lcd='C9ECE0',ink='17382D',amber='E6C68B',chrome='397568',black='050F0C'},
    Obsidian={bg='08090B',deep='121417',panel='1C1F23',edge='4A5059',line='30353C',jade='A6B0BE',pearl='F0F2F5',mute='ACB2BC',lcd='D9DEE6',ink='20262D',amber='E1BB79',chrome='3B414A',black='040507'},
    Pearl={bg='26292F',deep='333840',panel='454B55',edge='78828D',line='59636E',jade='B9CBDD',pearl='F9FBFF',mute='CAD2DD',lcd='E8EDF2',ink='303A45',amber='F4D19A',chrome='6B7684',black='171A20'},
    Rosewood={bg='1B1114',deep='2B1D22',panel='3C2A30',edge='88626C',line='60434B',jade='D0A0AA',pearl='F8EDF0',mute='CEB7BD',lcd='F0D5DB',ink='3C2930',amber='E8C58D',chrome='7B5863',black='10090C'},
    ['Midnight Gold']={bg='090E1C',deep='11192D',panel='1E2840',edge='6E7791',line='3A4867',jade='EEC476',pearl='FFF4DF',mute='BFC9DF',lcd='F2D898',ink='272232',amber='F2A374',chrome='394969',black='050814'},
    Aubergine={bg='180F19',deep='29192A',panel='382439',edge='755871',line='563A54',jade='E1A9C6',pearl='FFF2F6',mute='D6B9CA',lcd='F8DBE6',ink='371D2A',amber='EEC694',chrome='67435B',black='100910'},
    Petrol={bg='08151B',deep='11232C',panel='19333E',edge='446B79',line='2E505F',jade='86CBE2',pearl='EFFAFF',mute='ABC7D5',lcd='C8E5EF',ink='122F40',amber='EDB87D',chrome='325B6A',black='040A10'},
    Dusk={bg='10111E',deep='1C1E32',panel='2C2D47',edge='787996',line='484B6B',jade='F3B398',pearl='FFF3EB',mute='CBC6DC',lcd='FFD8BD',ink='38232B',amber='F3CB87',chrome='535779',black='090A13'},
    ['Sea Glass']={bg='091717',deep='102625',panel='1D3937',edge='54847E',line='345753',jade='A7DEC2',pearl='F1FFF7',mute='B3D2C8',lcd='CDFADE',ink='13342B',amber='F3CA8C',chrome='406963',black='04100F'},
    Ochre={bg='17130C',deep='2C2418',panel='3D3221',edge='86734A',line='5B4A2B',jade='EAC779',pearl='FFF7E6',mute='D0BFA2',lcd='F4E4B9',ink='392D17',amber='EEBF75',chrome='6B5534',black='0F0C05'},
}
prefs._builtin_theme_names={};for _,name in ipairs(theme_names) do prefs._builtin_theme_names[name]=true end
local validated={};if type(prefs.palette_presets)=='table' then for name,colors in pairs(prefs.palette_presets) do if type(name)=='string' and #name>0 and #name<=80 and not name:find('[%c{}\\]') and type(colors)=='table' then local clean={};for k,v in pairs(colors) do if C[k] and type(v)=='string' and v:match('^%x%x%x%x%x%x$') then clean[k]=v:upper() end end;validated[name]=clean end end end
prefs.palette_presets=validated
local extra={};for name in pairs(prefs.palette_presets) do if not prefs._builtin_theme_names[name] then extra[#extra+1]=name end end;table.sort(extra);for _,name in ipairs(extra) do theme_names[#theme_names+1]=name end
local valid_icon=false
for _,v in ipairs(icon_themes) do if prefs.icon_style==v then valid_icon=true end end
if not valid_icon then prefs.icon_style='Universal' end
local valid_theme=false
for _,v in ipairs(theme_names) do if prefs.color_theme==v then valid_theme=true end end
if not valid_theme then prefs.color_theme=release_ui_defaults.color_theme end
prefs.icon_pack=nil;prefs.detailed_icons=nil;prefs.icon_theme=nil
if sync_prefs_baseline then sync_prefs_baseline(prefs,stored) end
function save_prefs(edit)
    local intent
    if edit then intent={section=edit.ui and 'ui' or 'options',key=edit.k} end
    local ok,reason=write(pp,{ui=prefs,options=stored},nil,intent)
    if not ok then
        if reason=='File changed in another session' then
            toast(X.language_text('別のウィンドウで設定が変更されました。開き直してください','Preferences changed in another window. Reopen KAIRO.'))
        elseif reason=='File busy or replacement failed' then
            toast(X.language_text('設定ファイルを更新できません。再試行してください','Cannot replace preferences file. Try again.'))
        else toast('Preferences could not be saved') end
    end
    return ok
end

function gp(k,d) return mp.get_property(k,d) end
function gn(k,d) return mp.get_property_number(k,d) end
function gb(k,d) return mp.get_property_bool(k,d) end
function idle() return gb('idle-active',true) end
function clock(t)
    t=math.max(0,math.floor(tonumber(t) or 0))
    return t>=3600 and string.format('%d:%02d:%02d',math.floor(t/3600),math.floor(t/60)%60,t%60) or string.format('%02d:%02d',math.floor(t/60),t%60)
end
function absolute(s)
    if s:match('^%a:') or s:match('^[/\\]') or s:match('^%a[%w+.-]*://') then return s end
    return utils.join_path(gp('working-directory',''),s)
end
