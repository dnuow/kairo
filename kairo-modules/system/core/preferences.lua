hist, saved = read(hp), read(pp)
history={}
for _,v in ipairs(hist) do if type(v)=='table' and type(v.path)=='string' then history[#history+1]=v end end
prefs=type(saved.ui)=='table' and saved.ui or {}
stored=type(saved.options)=='table' and saved.options or {}
local defaults={playlist_export_paths="Portable",pinned_folders={},music_library_view="Albums",minimize_to_tray="no",close_to_tray="no",auto_update_check="yes",osd_enabled='yes',osd_duration=1500,osd_opacity=90,osd_position='Top center',library_filter='All',library_read_tags='yes',cache_limit_mb=500,cache_max_days=90,normalization='Off',panel_mode='Reserved',panel_opacity=100,close_return='Context',close_playlist='Keep',ui_scale=100,text_scale=100,font_weight='Original',font_ui='Zen Kaku Gothic New',font_timer='D-DIN',font_technical='IBM Plex Sans',font_media='Zen Kaku Gothic New',appearance_preview='yes',eq_enabled='no',eq_preset='Flat',eq_preamp=0,eq_headroom='yes',av_profile='Original',discord_enabled='no',lrclib_enabled='yes',lastfm_enabled='no',lastfm_session='',lastfm_user='',discord_music='yes',discord_video='yes',discord_music_details='{title}',discord_music_state='{artist}',discord_video_details='{title}',discord_video_state='Watching video',discord_artwork='yes',discord_music_cover_upload='Follow RPC',discord_video_thumbnail_upload='Follow RPC',discord_music_image='',discord_video_image='',music_mode='yes',visualizer='Off',visualizer_quality='Balanced',library_preview_size='Small',library_layout='Cards',library_covers='yes',thumbnail_engine='Auto',motion=180,language='JP / EN',auto_panel='yes',hide=2500,resume='yes',history='yes',history_limit=40,capture='subtitles',record_format='mkv',screenshot_dir='',record_dir='',seek=5,volume_step=2,ui_clock='yes',clock_seconds='no',clock_24h='yes',idle_saving='yes',timeline_fps=30,ui_refresh='Adaptive',gradient_quality='Smooth',icon_style='Universal',color_theme='Emerald',bevel_strength=50,icon_size=40,icon_color='Original',icon_opacity=100,sounds='no',sound_style='Crystal',sound_volume=100,thumbnails='yes',thumbnail_position=20,library_sort='Title',library_recursive='yes',library_limit=50000,library_view='Series',library_progress='yes',library_resume='yes',library_completed=95,timeline_preview='yes',timeline_interval=10,timeline_threads=2,timeline_chapters='yes',timeline_bookmarks='yes',seek_live='yes',panel_height=18,timer_style="Classic",timer_visible="yes",material="Metallic",motion_style="Fluid",density="Comfortable"}
release_ui_defaults={["music_library_view"]="Albums",["minimize_to_tray"]="no",["close_to_tray"]="no",["auto_update_check"]="yes",["lrclib_enabled"]="yes",["lastfm_enabled"]="no",["lastfm_session"]="",["lastfm_user"]="",["ui_refresh"]="Adaptive",["font_weight"]="Original",["sound_volume"]=100,["thumbnails"]="yes",["thumbnail_position"]=20,["library_sort"]="Title",["library_recursive"]="yes",["library_limit"]=50000,["library_view"]="Series",["appearance_preview"]="yes",["library_progress"]="yes",["library_resume"]="yes",["library_completed"]=95,["timeline_preview"]="yes",["timeline_interval"]=10,["timeline_threads"]=2,["timeline_chapters"]="yes",["timeline_bookmarks"]="yes",["seek_live"]="yes",["panel_height"]=18,["timer_style"]="Classic",["discord_video"]="yes",["timer_visible"]="yes",["material"]="Metallic",["discord_music_state"]="{artist}",["motion"]=140,["motion_style"]="Fluid",["density"]="Compact",["discord_music_image"]="",["discord_video_image"]="",["music_mode"]="yes",["visualizer"]="Off",["auto_hide"]="yes",["library_preview_size"]="Small",["library_layout"]="Cards",["library_covers"]="yes",["thumbnail_engine"]="Auto",["language"]="English only",["auto_panel"]="yes",["hide"]=2500,["volume_step"]=2,["clock_seconds"]="yes",["clock_24h"]="yes",["idle_saving"]="yes",["timeline_fps"]=60,["osd_enabled"]="yes",["icon_style"]="Universal",["color_theme"]="Olive",["bevel_strength"]=75,["icon_size"]=40,["history_limit"]=40,["capture"]="subtitles",["record_format"]="mkv",["screenshot_dir"]="",["record_dir"]="",["ui_clock"]="yes",["sound_style"]="Crystal",["sounds"]="yes",["seek"]=5,["icon_color"]="Original",["eq_4000"]=0,["gradient_quality"]="Smooth",["eq_8000"]=0,["eq_500"]=0,["eq_250"]=0,["font_ui"]="Zen Kaku Gothic New",["visualizer_quality"]="Balanced",["discord_artwork"]="yes",["discord_video_state"]="Watching video",["discord_video_details"]="{title}",["resume"]="yes",["eq_31"]=0,["discord_music_details"]="{title}",["discord_music"]="yes",["av_profile"]="Original",["eq_headroom"]="yes",["eq_preamp"]=0,["eq_preset"]="Flat",["history"]="yes",["eq_enabled"]="no",["font_media"]="Zen Kaku Gothic New",["eq_62"]=0,["font_technical"]="IBM Plex Sans",["osd_duration"]=1500,["osd_opacity"]=90,["osd_position"]="Top center",["cache_limit_mb"]=500,["library_filter"]="All",["font_timer"]="D-DIN",["library_read_tags"]="yes",["eq_16000"]=0,["cache_max_days"]=90,["normalization"]="Off",["eq_125"]=0,["panel_mode"]="Overlay",["eq_1000"]=0,["panel_opacity"]=80,["close_return"]="Context",["eq_2000"]=0,["close_playlist"]="Keep",["icon_opacity"]=100,["ui_scale"]=100,["text_scale"]=100}
release_option_defaults={["sub-margin-y"]=35,["volume"]=67.67,["slang"]="jpn,eng",["audio-channels"]="auto-safe",["sub-auto"]="exact",["dscale"]="mitchell",["sub-ass-override"]="no",["hwdec"]="auto-safe",["keep-open"]="yes",["save-position-on-quit"]="yes",["sub-font"]="Yu Gothic",["audio-pitch-correction"]="yes",["screenshot-format"]="png",["scale"]="ewa_lanczossharp",["sub-font-size"]=40,["loop-playlist"]="no",["ontop"]="no",["border"]="yes",["loop-file"]="no",["sub-border-size"]=2,["deband"]="yes",["cscale"]="ewa_lanczos",["sub-shadow-offset"]=0,["interpolation"]="no",["video-sync"]="audio"}
for k,v in pairs(release_ui_defaults) do if defaults[k]~=nil then defaults[k]=v end end
fresh_preferences=next(prefs)==nil and next(stored)==nil
if prefs.library_view==nil then prefs.library_view=({Files='All media',Folder='Folders',Series='Series'})[prefs.library_group] end
prefs.library_group=nil
if prefs.music_mode=="Auto" then prefs.music_mode="yes" end
if prefs.music_mode=="Manual" then prefs.music_mode="no" end
for _,f in ipairs({31,62,125,250,500,1000,2000,4000,8000,16000}) do defaults['eq_'..f]=0 end
if prefs.auto_hide==nil then prefs.auto_hide=prefs.auto_panel=='no' and 'no' or 'yes' end
-- The visible music/video artwork policies replace the older upload booleans.
-- Do not copy those persisted defaults into the new policies; explicit Off choices are retained.
for k,v in pairs(defaults) do if prefs[k]==nil then prefs[k]=v end end
if type(prefs.pinned_folders)~='table' then prefs.pinned_folders={} end
if not ({Compact=true,Small=true,Medium=true,Large=true,['Extra Large']=true})[prefs.library_preview_size] then prefs.library_preview_size='Small' end
prefs.home_layout=nil
if prefs.playback_dock_revision~=1 then if tonumber(prefs.panel_height)==24 then prefs.panel_height=18 end;prefs.playback_dock_revision=1 end
prefs.timer_opacity_mode=nil;prefs.timer_opacity=nil
function clean_appearance_preferences(p)
    if p.library_view=='Continue watching' then p.library_view='Continue' end
    if p.icon_color=='Jade' or p.icon_color~=nil and p.icon_color~='Original' and p.icon_color~='Monochrome' then p.icon_color='Original' end
    if p.playback_layout=='Minimal' then p.timer_visible='no' end
    p.playback_layout=nil;p.timer_contrast=nil;p.lcd_gap=nil
    return p
end
clean_appearance_preferences(prefs)
if prefs.typography_revision~=4 then if prefs.font_timer=='Arial' then prefs.font_timer='D-DIN' end;prefs.typography_revision=4 end
prefs.music_layout=nil
if prefs.library_limit_revision~=2 then if tonumber(prefs.library_limit)==10000 then prefs.library_limit=50000 end;prefs.library_limit_revision=2 end
if prefs.gradient_revision~=2 then if prefs.gradient_quality=='Balanced' then prefs.gradient_quality='Smooth' end;prefs.gradient_revision=2 end
icon_themes={'Universal'}
theme_names={'Emerald','Silver','Amber','Sakura','Marine','Graphite','Cobalt','Indigo','Amethyst','Burgundy','Copper','Sepia','Olive','Glacier','Teal','Obsidian','Pearl','Rosewood','Custom'}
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
if not valid_theme then prefs.color_theme='Emerald' end
prefs.icon_pack=nil;prefs.detailed_icons=nil;prefs.icon_theme=nil
function save_prefs() write(pp,{ui=prefs,options=stored}) end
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
