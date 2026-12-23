function setopt(k,v)
    local ok,err=mp.set_property(k,tostring(v)); if not ok then toast('Unavailable: '..k); return false end; return true
end
local function opt(j,e,k,values,default,persist) return {j=j,e=e,k=k,values=values,default=default,persist=persist~=false} end
function num(j,e,k,a,b,step,default,persist) local t=opt(j,e,k,nil,default,persist); t.min=a;t.max=b;t.step=step;return t end
function ui(j,e,k,values,default) local t=opt(j,e,k,values,default,true); t.ui=true;return t end
local function uin(j,e,k,a,b,step,default) local t=num(j,e,k,a,b,step,default,true);t.ui=true;return t end
local function act(j,e,fn,value) return {j=j,e=e,action=fn,value=value,read_only=fn==nil} end
local theme_row=ui('配色','Color theme','color_theme',theme_names,'Obsidian')
local remaining,theme_list,last_theme={}
local function randomize_theme()
    local list=table.concat(theme_names,'\0')
    if #remaining==0 or theme_list~=list or last_theme~=prefs.color_theme then
        remaining={}
        theme_list=list
        for _,name in ipairs(theme_names) do
            if name~='Random' and name~='Sync to wallpaper' and name~=prefs.color_theme and (name~='Custom' or prefs.custom_palette or prefs.palette_presets[name]) then
                remaining[#remaining+1]=name
            end
        end
    end
    if #remaining==0 then return end
    -- Mix in the click time so fresh Lua sessions don't repeat the same sequence.
    local i=1+(math.random(#remaining)+math.floor(mp.get_time()*1000000))%#remaining
    if X.setting_choose(theme_row,remaining[i]) then
        last_theme=table.remove(remaining,i)
        toast(last_theme)
    end
end
local yn={'no','yes'}
X.library_layout_setting=ui('表示形式','Library layout','library_layout',{'Cards','Gallery','Tiles','List','Details','Cover flow'},'Cards')
X.library_sort_setting=ui('並び順','Sort order','library_sort',{'Title','Title Z-A','Episode','Progress','Recently watched','Random'},'Title')
X.library_preview_setting=ui('プレビューサイズ','Preview size','library_preview_size',{'Extra Dense','Dense','Compact','Small','Medium','Large','Extra Large'},'Small')
cats={
 {j='映像',e='Video',rows={
    act('映像プリセット','Video profiles',function() set_mode('profiles') end),
    act('シェーダー','Shader manager',function() set_mode('shaders') end),
    ui('シェーダー負荷対策','Shader performance protection','shader_protection',yn,'yes'),
    opt('ハードウェア復号','Hardware decoding','hwdec',{'auto-safe','auto','d3d11va','d3d11va-copy','nvdec','nvdec-copy','vulkan','vulkan-copy','qsv','no'},'auto-safe'),
    opt('拡大処理','Upscaling','scale',{'ewa_lanczossharp','ewa_lanczos','spline36','bilinear'},'spline36'),
    opt('縮小処理','Downscaling','dscale',{'mitchell','hermite','spline36','bilinear'},'mitchell'),
    opt('色差補間','Chroma scaling','cscale',{'ewa_lanczos','spline36','bilinear'},'spline36'),
    opt('階調補正','Debanding','deband',yn,'no'),
    opt('映像同期','Video sync','video-sync',{'audio','display-resample'},'audio'),
    opt('フレーム補間','Interpolation','interpolation',yn,'no'),
    opt('インターレース解除','Deinterlace','deinterlace',yn,'no',false),
    num('明るさ','Brightness','brightness',-100,100,5,0,false),
    num('コントラスト','Contrast','contrast',-100,100,5,0,false),
    num('彩度','Saturation','saturation',-100,100,5,0,false),
    num('ガンマ','Gamma','gamma',-100,100,5,0,false),
    opt('画面比率','Aspect ratio','video-aspect-override',{'-1','4:3','16:9','2.35:1'},'-1',false),
    opt('回転','Rotation','video-rotate',{'0','90','180','270'},'0',false),
    num('拡大率','Zoom','video-zoom',-1,2,.1,0,false)}},
 {j='音声',e='Audio',rows={
    ui('音量正規化','Volume normalization','normalization',{'Off','Track tags','Album tags','Dynamic'},'Off'),
    num('音量','Volume','volume',0,100,5,70),
    opt('消音','Mute','mute',yn,'no',false),
    opt('音程補正','Pitch correction','audio-pitch-correction',yn,'yes'),
    opt('出力チャンネル','Channels','audio-channels',{'auto-safe','stereo','5.1','7.1'},'auto-safe'),
    num('音声同期','Audio delay (s)','audio-delay',-5,5,.05,0,false),
    opt('言語優先','Audio language preference','alang',nil,'jpn,ja,eng,en,por,pt'),
    act('音声トラック','Audio tracks',function() set_mode('audio') end),
    act('外部音声','Load audio file',function() open_media('audio') end),
    act('出力機器','Audio device',function() set_mode('devices') end)}},
 {j='字幕',e='Subtitles',rows={
    opt('字幕表示','Visible','sub-visibility',yn,'yes',false),
    opt('書体','Font','sub-font',{'Yu Gothic','M PLUS 1p','Segoe UI','Arial','MS Gothic'},'M PLUS 1p'),
    num('文字サイズ','Font size','sub-font-size',16,80,2,40),
    num('字幕倍率','Subtitle scale','sub-scale',.5,2,.1,1,false),
    num('縁取り','Outline','sub-border-size',0,6,.5,2),
    num('影','Shadow','sub-shadow-offset',0,5,.5,0),
    num('表示位置','Position (%)','sub-pos',0,100,5,100,false),
    num('下余白','Bottom margin','sub-margin-y',0,120,5,35),
    num('字幕同期','Subtitle delay (s)','sub-delay',-5,5,.1,0,false),
    opt('ASSスタイル','ASS style override','sub-ass-override',{'no','yes','force','scale'},'no'),
    opt('言語優先','Language preference','slang',nil,'eng,en,por,pt,jpn,ja'),
    opt('自動読込','External subtitle autoload','sub-auto',{'no','exact','fuzzy','all'},'all'),
    act('字幕トラック','Subtitle tracks',function() set_mode('subtitles') end),
    act('副字幕トラック','Secondary subtitles',function() set_mode('secondary') end),
    act('字幕を検索','Find subtitles',function() X.sub_open() end),
    act('外部字幕','Load subtitle file',function() open_media('sub') end)}},
 {j='再生',e='Playback',rows={
    act('スリープタイマー','Sleep timer',function() X.sleep_open() end,function() return X.sleep_status() end),
    num('再生速度','Speed','speed',.25,3,.05,1,false),
    opt('単曲リピート','Loop file','loop-file',{'no','inf'},'no'),
    opt('全曲リピート','Loop playlist','loop-playlist',{'no','inf'},'no'),
    opt('再生終了時','Keep open','keep-open',{'no','yes','always'},'yes'),
    opt('終了時に保存','Save position','save-position-on-quit',yn,'yes'),
    ui('履歴から再開','Resume from history','resume',yn,'yes'),
    uin('早送り間隔','Seek step (s)','seek',1,30,1,5),
    uin('音量調整幅','Volume step','volume_step',1,10,1,2),
    ui('終了後の画面','Close media destination','close_return',{'Context','Home','Library'},'Context'),
    ui('プレイリスト書き出しパス','Playlist export paths','playlist_export_paths',{'Portable','Absolute'},'Portable'),
    ui('再生一覧の保持','Queue on close media','close_playlist',{'Keep','Clear'},'Keep'),
    ui('移動中シーク','Seek while dragging','seek_live',yn,'yes'),
    ui('プレビュー','Timeline previews','timeline_preview',yn,'yes'),
    ui('プレビュー生成方式','Preview generation','preview_mode',{'Adaptive','Background','On-demand'},'Adaptive'),
    uin('プレビューのデコードスレッド数','Preview decoder threads','timeline_threads',1,2,1,1),
    uin('プレビュー間隔','Preview interval (s)','timeline_interval',5,60,5,15),
    ui('チャプター表示','Chapter markers','timeline_chapters',yn,'yes'),
    ui('ブックマーク表示','Bookmark markers','timeline_bookmarks',yn,'yes')}},
 {j='表示',e='Interface',rows={
    ui('表示言語','Interface language','language',{'JP / EN','EN / JP','English only','Japanese only','Português'},'English only'),
    ui('アプリの表示形式','App presentation','matrix_presentation',{'Hanging panel','Full window'},'Hanging panel'),
    ui('メニュー中は動画を一時停止','Pause video in menus','pause_video_in_menus',yn,'no'),
    ui('画面更新頻度','Interface refresh rate','ui_refresh',{'Adaptive','30 FPS','60 FPS','120 FPS','144 FPS','165 FPS','240 FPS','360 FPS','500 FPS','600 FPS'},'Adaptive'),
    uin('動作時間','Animation (ms)','motion',0,500,20,120),
    ui('省電力','Reduce idle UI work','idle_saving',yn,'yes'),
    ui('時計表示','Header clock','ui_clock',yn,'yes'),
    ui('24時間表示','24-hour clock','clock_24h',yn,'yes'),
    ui('秒表示','Show clock seconds','clock_seconds',yn,'no'),
    ui('自動操作表示','Hover controls','auto_panel',yn,'yes'),
    ui('自動非表示','Auto-hide controls','auto_hide',yn,'yes'),
    ui('右クリックで戻る','Right-click goes back','right_click_back',yn,'no'),
    uin('非表示までの時間','Hide delay (ms)','hide',1000,10000,500,2000),
    ui('パネル表示','Panel placement','panel_mode',{'Reserved','Overlay'},'Overlay'),
    uin('パネル不透明度','Panel opacity (%)','panel_opacity',30,100,5,90),
    uin('パネル高さ','Panel height (%)','panel_height',16,30,2,18),
    ui('操作音','Navigation sounds','sounds',yn,'no'),
    ui('音色','Sound style','sound_style',{'Crystal','Soft'},'Crystal'),
    uin('操作音量','UI sound volume (%)','sound_volume',0,100,5,35),
    opt('最前面表示','Always on top','ontop',yn,'no'),
    opt('ウィンドウ枠','Window border','border',yn,'yes'),
    act('全画面','Fullscreen',function() X.toggle_fullscreen() end)}},
 {j='外観',e='Appearance',rows={
    uin('UI倍率','Interface scale (%)','ui_scale',80,120,5,100),
    act('カスタム配色','Color presets',function() set_mode('palette-presets') end),
    theme_row,
    act('テーマをランダムに変更','Randomize theme',randomize_theme),
    uin('アイコンサイズ','Icon size','icon_size',24,44,2,40),
    ui('アイコン配色','Icon coloration','icon_color',{'Original','Monochrome'},'Original'),
    uin('アイコン不透明度','Icon opacity (%)','icon_opacity',50,100,10,100),
    uin('立体感','Bevel intensity (%)','bevel_strength',0,100,5,75),
    ui('グラデーション','Gradient quality','gradient_quality',{'Fast','Balanced','Smooth'},'Smooth'),
    ui('素材','Surface material','material',{'Metallic','Glass','Matte'},'Metallic'),
    ui('動作','Motion style','motion_style',{'Fluid','Classic','Instant'},'Fluid'),
    ui('スクロールバー','Scrollbars','scrollbars',{'Auto-hide','Always','Hidden'},'Auto-hide'),
    ui('表示密度','Density','density',{'Comfortable','Compact'},'Compact'),
    ui('時間表示','Timer visibility','timer_visible',yn,'yes'),
    ui('時間表示の形式','Timer style','timer_style',{'Classic','Glass','Recessed'},'Classic'),
    ui('プレビュー','Live theme preview','appearance_preview',yn,'yes')}},
 {j='書体',e='Typography',rows={
    ui('操作書体','Interface font','font_ui',X.font_options(),'Zen Kaku Gothic New'),
    ui('時間表示書体','Timer font','font_timer',X.font_options(),'D-DIN'),
    ui('技術情報書体','Technical font','font_technical',X.font_options(),'IBM Plex Sans'),
    ui('作品名書体','Media title font','font_media',X.font_options(),'Zen Kaku Gothic New'),
    ui('文字の太さ','Font weight','font_weight',{'Original','Thin','Light','Regular','Bold'},'Original'),
    uin('文字倍率','Text size (%)','text_scale',80,120,5,100),
    act('書体一覧更新','Refresh installed fonts',function() X.scan_fonts(true) end,function() return tostring(#X.font_inventory) end),
    act('書体見本','Typeface preview',function() X.open_fonts(1) end),
    act('書体組合せ','Typography presets',function() X.open_fonts(5) end)}},
 {j='保存',e='Capture',rows={
    opt('画像形式','Image format','screenshot-format',{'png','jpg','webp'},'png'),
    ui('撮影範囲','Capture mode','capture',{'subtitles','video','window'},'subtitles'),
    ui('録画形式','Recording format','record_format',{'mkv','mp4','ts'},'mkv'),
    act('保存先フォルダ','Screenshot folder',function() X.pick_screenshot_dir() end,function() return (prefs.screenshot_dir and prefs.screenshot_dir~='') and X.basename(prefs.screenshot_dir) or 'Default' end),
    act('録画先フォルダ','Recordings folder',function() X.pick_recordings_dir() end,function() return (prefs.record_dir and prefs.record_dir~='') and X.basename(prefs.record_dir) or 'Default' end),
    act('保存フォルダを開く','Open screenshot folder',function() X.open_screenshot_folder() end),
    act('録画フォルダを開く','Open recordings folder',function() X.open_recordings_folder() end)}},
 {j='履歴',e='History',rows={
    ui('履歴を記録','Record local history','history',yn,'yes'),
    uin('履歴に追加するまでの再生秒数','Add to Recent Media after (s)','history_delay',0,300,1,30),
    ui('再生済みの項目を最近の再生から除く','Remove finished items from Recent Media','hide_completed_recent',yn,'no'),
    uin('保存件数','History limit','history_limit',10,100,10,60),
    ui('サムネイル','Thumbnails','thumbnails',yn,'yes'),
    uin('画像抽出位置','Thumbnail position (%)','thumbnail_position',5,80,5,20),
    act('画像キャッシュ消去','Clear thumbnail cache',X.clear_cache),
    act('最近の再生','Recent media',function() set_mode('history') end),
    act('履歴を消去','Clear history',function() X.history_clear_origin='settings';set_mode('confirm') end)}},
 {j='ライブラリ',e='Library',rows={
    ui('初期表示','Default view','library_view',{'All media','Series','Movies','Music','Artists','Albums','Recently added','Folders','Favorites','Continue'},'All media'),
    ui('音楽ライブラリ','Music browsing','music_library_view',{'Albums','Tracks'},'Albums'),
    X.library_layout_setting,
    X.library_preview_setting,
    X.library_sort_setting,
    ui('絞り込み','Media filter','library_filter',{'All','Video','Music','Local files','Media servers','Unwatched','In progress','Watched'},'All'),
    act('ライブラリ','Media library',X.open_library),
    act('メディアサーバー','Media servers',function() X.media_servers_open() end),
    ui('サーバー表示形式','Media server layout','media_server_layout',{'Cards','List'},'Cards'),
    act('サーバーの保存先','Server download location',function() X.media_server_download_location() end,
        function() local dir=prefs.media_server_download_dir;return dir and dir~='' and dir or 'Choose folder' end),
    act('フォルダ追加','Add library folder',X.add_folder),
    act('管理','Manage library',function() X.open_library();X.nav_to(X.nav_index('manage')) end),
    act('索引更新','Rescan library',X.rescan_all),
    ui('進捗記録','Track library progress','library_progress',yn,'yes'),
    ui('続きから再生','Resume library media','library_resume',yn,'yes'),
    uin('視聴済み','Completed at (%)','library_completed',80,100,1,95),
    ui('サブフォルダ','Include subfolders','library_recursive',yn,'yes'),
    uin('索引上限','Library file limit','library_limit',1000,100000,1000,50000),
    ui('音楽タグ読込','Read music tags','library_read_tags',yn,'yes'),
    ui('ローカルカバー','Local cover art','library_covers',yn,'yes'),
    ui('画像生成','Thumbnail engine','thumbnail_engine',{'Auto','FFmpeg','Bundled mpv'},'Auto'),
    uin('キャッシュ上限','Preview cache limit (MB)','cache_limit_mb',16,4096,16,384),
    uin('保存日数','Preview maximum age (days)','cache_max_days',0,365,5,60),
    act('キャッシュ管理','Manage preview cache',function() set_mode('cache') end),
    act('索引の書出','Export library',function() X.transfer('library','export') end),
    act('索引の読込','Import library',function() X.transfer('library','import') end)}},
 {j='音楽',e='Music',rows={
    ui('音楽画面を自動で開く','Open music player automatically','music_mode',yn,'yes'),
    ui('自動選曲','Auto DJ','music_auto_dj',yn,'no'),
    uin('クロスフェード（秒）','Crossfade (seconds)','music_crossfade',0,10,1,0),
    act('音楽プレーヤー','Open music player',function() set_mode('music') end),
    ui('可視化','Visualizer','visualizer',X.visualizer_names,'Off'),
    ui('描画品質','Visualizer quality','visualizer_quality',{'Balanced','High'},'Balanced'),
    act('イコライザー','Equalizer',function() set_mode('equalizer') end),
    ui('EQの自動ヘッドルーム調整','EQ automatic headroom','eq_headroom',yn,'yes'),
    uin('プリアンプ','EQ preamp (dB)','eq_preamp',-18,0,1,0)}},
 {j='情報',e='System',rows={
    {j='KAIRO バージョン',e='KAIRO version',value=function() return X.build_version and X.build_version() or KAIRO_VERSION end,read_only=true,system_only=true},
    ui('自動更新確認','Auto-check updates','auto_update_check',yn,'yes'),
    ui('待機中に自動更新','Install updates when idle','auto_update_install',yn,'yes'),
    act('更新を確認','Check for updates',function() X.update_action() end,function() return X.update_status_text and X.update_status_text() or '' end),
    act('GitHub から同期','Sync from GitHub',function() X.github_sync() end,function() return X.github_sync_status and X.github_sync_status() or 'Sync now' end),
    act('操作ログ','Activity log',function() set_mode('activity-log') end),
    ui('最小化時に格納','Minimize to tray','minimize_to_tray',yn,'no'),
    ui('閉じる時に格納','Close to tray','close_to_tray',yn,'no'),
    act('トレイに格納','Hide to tray',function() X.tray_start() end),
    act('復号設定','Configured decoder',nil,function() return X.hwdec_label(gp('hwdec','auto-safe')) end),
    act('ハードウェア復号','Active decoder',nil,function()
        if idle() then return 'No media' end
        if X.audio_only then return 'Audio only' end
        local v=gp('hwdec-current','no')
        if v=='no' or v=='' then return 'Software (CPU)' end
        local api=gp('hwdec-interop','')
        return api~='' and (v..' ('..api..')') or v
    end),
    act('再生エンジン','Playback engine',nil,function() return gp('mpv-version','unknown') end),
    act('全設定初期化','Reset all settings',function() X.request_all_reset() end),
    act('設定の書出','Export preferences',function() X.transfer('preferences','export') end),
    act('設定の読込','Import preferences',function() X.transfer('preferences','import') end),
    act('統計情報','Playback statistics',function() set_mode(idle() and 'home' or 'clean'); mp.commandv('script-binding','stats/display-stats-toggle') end),
    act('設定フォルダ','Open config folder',function() X.open_folder(path('~~/'),false) end)}}
}

X.keybind_specs={
 {'Play / Pause','再生／停止','Space','@cycle pause','Pause or resume media.'},
 {'Mute','消音','M','@cycle mute','Toggle audio mute.'},
 {'Volume up','音量を上げる','','@add volume 5','Raise volume by 5 points.'},
 {'Volume down','音量を下げる','','@add volume -5','Lower volume by 5 points.'},
 {'Fullscreen','全画面','F11 / F','fullscreen','Toggle fullscreen.'},
 {'Next in playlist','次の項目','N / Ctrl+Right','@playlist-next','Skip to the next item in the playlist.'},
 {'Previous in playlist','前の項目','B / Ctrl+Left','@playlist-prev','Return to the previous item in the playlist.'},
 {'Seek backward 30s','30秒戻し','Shift+Left','@seek -30','Jump backward 30 seconds.'},
 {'Seek forward 30s','30秒送り','Shift+Right','@seek 30','Jump forward 30 seconds.'},
 {'Frame step forward','コマ送り','.','@frame-step','Advance playback by one video frame.'},
 {'Frame step backward','コマ戻し',',','@frame-back-step','Step backward by one video frame.'},
 {'Decrease speed','減速','[','@multiply speed 0.9','Decrease playback speed by 10%.'},
 {'Increase speed','加速',']','@multiply speed 1.1','Increase playback speed by 10%.'},
 {'Reset speed','標準速度','BS','@set speed 1','Reset playback speed to 1.0x.'},
 {'A-B loop','A-B ループ','L','ab-loop','Set start/end loop points or clear the active A-B loop.'},
 {'Toggle subtitles','字幕表示','V','@cycle sub-visibility','Toggle subtitle visibility.'},
 {'Next subtitle track','字幕切替','J','@cycle sub','Cycle through available subtitle tracks.'},
 {'Next audio track','音声切替','A','@cycle audio','Cycle through available audio tracks.'},
 {'Subtitles earlier','字幕を早める','','@add sub-delay -0.1','Advance subtitles by 100 ms.'},
 {'Subtitles later','字幕を遅らせる','','@add sub-delay 0.1','Delay subtitles by 100 ms.'},
 {'Reset subtitle timing','字幕同期をリセット','','@set sub-delay 0','Reset the timing offset for subtitles.'},
 {'Audio earlier','音声を早める','','@add audio-delay -0.1','Advance audio by 100 ms.'},
 {'Audio later','音声を遅らせる','','@add audio-delay 0.1','Delay audio by 100 ms.'},
 {'Reset audio timing','音声同期をリセット','','@set audio-delay 0','Reset the timing offset for audio.'},
 {'Screenshot','画面保存','F12 / S','capture','Capture the current media.'},
 {'Record clip','録画開始／停止','Ctrl+R','record-clip','Start or stop lossless recording of the active media or stream.'},
 {'Main menu','メニュー','F2','menu','Open or dismiss Matrix. In Library, open item actions.'},
 {'Open media','ファイル','Ctrl+O','open','Open a local media file.'},
 {'Open URL','URL','Ctrl+U','url','Open media from a URL.'},
 {'Media library','ライブラリ','Ctrl+L','library','Open the indexed library.'},
 {'Global search','検索','Ctrl+K','global-search','Search indexed media, bookmarks, favorites, history, playlist and settings.'},
 {'Recent media','最近の再生','F3 / Ctrl+H','history','Open recently played media.'},
 {'Queue','キュー','Ctrl+P','playlist','Open the current playback queue.'},
 {'Music player','音楽','Ctrl+M','music','Open the dedicated music interface.'},
 {'Audio tracks','音声トラック','Ctrl+A','audio','Choose an audio track.'},
 {'Subtitle tracks','字幕トラック','Ctrl+J','subtitles','Choose a subtitle track.'},
 {'Equalizer','イコライザー','Ctrl+E','equalizer','Open the equalizer.'},
 {'Video profiles','映像プリセット','Ctrl+Shift+P','profiles','Open audiovisual profiles.'},
 {'Compare processing','処理比較','Ctrl+B','compare-processing','Toggle comparison with original video processing.'},
 {'Bookmarks','ブックマーク','Ctrl+Shift+B','bookmarks','Open bookmarks for the current media.'},
 {'Add bookmark','ブックマーク追加','Ctrl+Alt+B','add-bookmark','Save a named timestamp in the current media.'},
 {'Favorite','お気に入り','Ctrl+D','favorite','Toggle the current media as a favorite.'},
 {'Media information','メディア情報','Ctrl+I','media-info','Inspect the current media and rendering properties.'},
 {'Playback statistics','統計情報','I','@script-binding stats/display-stats-toggle','Toggle mpv playback and rendering statistics.'},
 {'Settings','設定','Ctrl+,','settings','Open Settings from any screen.'},
 {'Guide','操作ガイド','F1','help','Open the integrated Guide.'},
 {'Close media','再生終了','Ctrl+W','close-media','Close the active media without exiting KAIRO.'},
 {'Save and quit','保存して終了','Q','@quit-watch-later','Save the position and exit the player.'},
}
function X.binding_label(id,fallback)
    local list=mp.get_property_native('input-bindings')
    if type(list)~='table' or #list==0 then return fallback end
    local active={}
    for _,b in ipairs(list) do
        local key=b.key;local priority=tonumber(b.priority) or 0
        if type(key)=='string' and (not active[key] or priority>active[key].priority) then active[key]={priority=priority,cmd=tostring(b.cmd or '')} end
    end
    local keys={}
    for key,b in pairs(active) do
        local name=b.cmd:match('^script%-binding%s+[^%s/]+/([^%s]+)')
        if (id:sub(1,1)=='@' and b.cmd==id:sub(2)) or (id:sub(1,1)~='@' and name==id) then keys[#keys+1]=key end
    end
    table.sort(keys)
    return #keys>0 and table.concat(keys,' / ') or '—'
end
local shortcuts={j='キー操作',e='Keybinds',rows={}}
for _,b in ipairs(X.keybind_specs) do
    local name,j,default,id,help=b[1],b[2],b[3],b[4],b[5]
    shortcuts.rows[#shortcuts.rows+1]={j=j,e=name,keybind=id,action=function() X.open_keybind(id,default) end,value=function() return X.keybind_value and X.keybind_value(id,default) or X.binding_label(id,default) end,key_help=help,default_key=default}
end
table.insert(cats,6,shortcuts)

table.insert(cats,{j='画面表示',e='OSD',rows={ui('画面表示','Playback OSD','osd_enabled',yn,'yes'),uin('表示時間','OSD duration (ms)','osd_duration',500,5000,250,1500),ui('表示位置','OSD position','osd_position',{'Top center','Top right','Center','Bottom center'},'Top center'),uin('不透明度','OSD opacity (%)','osd_opacity',40,100,5,90)}})
local function text_setting(j,e,k,default)
    local r={j=j,e=e,k=k,default=default,ui=true,persist=true,text_entry=true}
    r.action=function() X.inline_begin(r,tostring(prefs[k] or default),function(v) if #v<=256 and not v:find('[%c]') then X.setting_apply(r,v) else toast('Invalid integration text') end end,256) end
    return r
end
local integration_rows={
    ui('Discord 連携','Discord Rich Presence','discord_enabled',yn,'no'),
    {j='Discord 接続状態',e='Discord status',read_only=true,value=function() return X.integration_status('discord') end},
    ui('音楽の表示','Discord music activity','discord_music',yn,'yes'),
    ui('ローカルのアルバム画像を送信','Upload local music covers','discord_music_cover_upload',{'Follow RPC','Off'},'Follow RPC'),
    text_setting('音楽の詳細','Music presence details','discord_music_details','{title}'),
    text_setting('音楽の状態','Music presence state','discord_music_state','{artist} / {album}'),
    text_setting('音楽の代替画像','Music fallback artwork','discord_music_image',''),
    ui('動画の表示','Discord video activity','discord_video',yn,'yes'),
    ui('ローカル動画の画像を送信','Upload local video thumbnails','discord_video_thumbnail_upload',{'Follow RPC','Off'},'Follow RPC'),
    text_setting('動画の詳細','Video presence details','discord_video_details','{title}'),
    text_setting('動画の状態','Video presence state','discord_video_state','Watching video'),
    text_setting('動画の代替画像','Video fallback artwork','discord_video_image',''),
    ui('公開画像の使用','Discord public artwork','discord_artwork',yn,'yes'),
    ui('予備の画像送信先','Discord fallback uploads to tmpfiles.org','discord_tmpfiles',yn,'yes'),
    {j='Discord 画像の状態',e='Discord artwork status',read_only=true,value=function() return X.discord_artwork_status() end},
    ui('LRCLIB 歌詞','LRCLIB lyrics','lrclib_enabled',yn,'no'),
    ui('Last.fm スクロブル','Last.fm scrobbling','lastfm_enabled',yn,'no'),
    act('Last.fm アカウント','Last.fm account',function() X.lastfm_toggle_account() end,function() return X.lastfm_account_label and X.lastfm_account_label() or 'Connect' end),
    {j='Last.fm 状態',e='Last.fm status',read_only=true,value=function() return X.lastfm_status and X.lastfm_status() or '' end},
    act('配信画質','Streaming quality',function() set_mode('online-format') end,function() return X.online_format_label and X.online_format_label() or '' end),
    act('yt-dlp 状態','yt-dlp status',function() X.online_check() end,function() return X.online and X.online.status or X.language_text('未確認','Not checked') end),
    act('yt-dlp 更新','Update yt-dlp',function() X.online_update() end,function() return X.online and X.online.updating and X.language_text('更新中…','Updating…') or X.language_text('更新','Update') end)
}
table.insert(cats,{j='外部サービス',e='Integrations',rows=integration_rows})
table.insert(cats,{j='共有',e='Sharing',rows={
    ui('ホスト側で字幕を描画','Render embedded ASS on host','watch_host_fonts',yn,'no'),
    ui('共有画質','Watch Together quality','watch_quality',{'Auto','High','Balanced','Low','Economy'},'Auto'),
    ui('視聴ルームのサイト許可','Watch Together site access','watch_trust_sites',{'Ask for new sites','Popular video links','Trust all sites'},'Popular video links'),
    act('サイトの許可をリセット','Clear shared site approvals',function() X.watch_clear_site_approvals() end),
}})
local byname={};for _,cat in ipairs(cats) do byname[cat.e]=cat end
if package.config:sub(1,1)=='\\' and X.menu_gpu_seek then
    table.insert(byname.Interface.rows,ui('メニューのハードウェアアクセラレーション','Menu hardware acceleration','menu_gpu',yn,'no'))
end
if package.config:sub(1,1)=='\\' then
    local system=byname.System.rows
    for i,r in ipairs(system) do
        if r.k=='minimize_to_tray' then
            table.insert(system,i,act('Windows 起動時にトレイに格納','Start with Windows in tray',
                function() X.startup_toggle() end,function() return X.startup_label() end))
            break
        end
    end
end
local music=byname.Music.rows
local function take(rows,name) for i,r in ipairs(rows) do if r.e==name then return table.remove(rows,i) end end end
local function move_row(src,dst,name) local r=take(src,name);if r then dst[#dst+1]=r end end
local audio=byname.Audio.rows
move_row(music,audio,'EQ automatic headroom');move_row(music,audio,'EQ preamp (dB)')
move_row(byname.Library.rows,music,'Music browsing')
move_row(integration_rows,music,'LRCLIB lyrics')
local music_order={'Open music player','Open music player automatically','Music browsing','LRCLIB lyrics','Equalizer','Visualizer','Visualizer quality'}
local organized={};for _,name in ipairs(music_order) do local r=take(music,name);if r then organized[#organized+1]=r end end
for _,r in ipairs(music) do organized[#organized+1]=r end;byname.Music.rows=organized
local function arrange(name,names)
    local rows=byname[name].rows;local out={};for _,n in ipairs(names) do local r=take(rows,n);if r then out[#out+1]=r end end;for _,r in ipairs(rows) do out[#out+1]=r end;byname[name].rows=out
end
arrange('Video',{'Video profiles','Shader manager','Shader performance protection','Hardware decoding','Upscaling','Downscaling','Chroma scaling','Debanding','Deinterlace','Video sync','Interpolation','Aspect ratio','Rotation','Zoom','Brightness','Contrast','Saturation','Gamma'})
arrange('Audio',{'Volume','Mute','Audio device','Channels','Audio language preference','Audio tracks','Load audio file','Audio delay (s)','Pitch correction','Volume normalization','EQ preamp (dB)','EQ automatic headroom'})
arrange('Subtitles',{'Visible','Language preference','Subtitle tracks','Secondary subtitles','External subtitle autoload','Load subtitle file','Font','Font size','Subtitle scale','Outline','Shadow','ASS style override','Position (%)','Bottom margin','Subtitle delay (s)'})
arrange('Playback',{'Speed','Sleep timer','Seek step (s)','Volume step','Seek while dragging','Timeline previews','Preview generation','Preview interval (s)','Preview decoder threads','Chapter markers','Bookmark markers','Loop file','Loop playlist','Keep open','Save position','Resume from history','Close media destination','Queue on close media'})
arrange('Interface',{'Interface language','App presentation','Pause video in menus','Interface refresh rate','Menu hardware acceleration','Animation (ms)','Reduce idle UI work','Header clock','24-hour clock','Show clock seconds','Hover controls','Auto-hide controls','Hide delay (ms)','Panel placement','Panel opacity (%)','Panel height (%)','Right-click goes back','Navigation sounds','Sound style','UI sound volume (%)','Always on top','Window border','Fullscreen'})
arrange('Appearance',{'Color theme','Randomize theme','Color presets','Surface material','Bevel intensity (%)','Gradient quality','Icon size','Icon coloration','Icon opacity (%)','Interface scale (%)','Density','Scrollbars','Motion style','Timer visibility','Timer style','Live theme preview'})
arrange('Library',{'Default view','Music browsing','Library layout','Preview size','Sort order','Media filter','Media library','Add library folder','Media servers','Media server layout','Server download location','Manage library','Rescan library','Track library progress','Resume library media','Completed at (%)','Include subfolders','Library file limit','Read music tags','Local cover art','Thumbnail engine','Preview cache limit (MB)','Preview maximum age (days)','Manage preview cache','Export library','Import library'})
arrange('History',{'Record local history','Add to Recent Media after (s)','Remove finished items from Recent Media','History limit','Recent media','Clear history','Thumbnails','Thumbnail position (%)','Clear thumbnail cache'})
local order={'Playback','Video','Audio','Subtitles','Music','Library','Sharing','History','Interface','Appearance','Typography','OSD','Keybinds','Capture','Integrations','System'}
local sorted={};for _,name in ipairs(order) do if byname[name] then sorted[#sorted+1]=byname[name];byname[name]=nil end end
for _,cat in ipairs(cats) do if byname[cat.e] then sorted[#sorted+1]=cat end end;cats=sorted
X.setting_specs={};for _,cat in ipairs(cats) do for _,r in ipairs(cat.rows) do if r.k then X.setting_specs[r.k]=r end end end
for _,cat in ipairs(cats) do
    for _,r in ipairs(cat.rows) do
        if r.ui and release_ui_defaults[r.k]~=nil then r.default=release_ui_defaults[r.k] end
    end
end
X.setting_specs.slang.language_priority=true
X.setting_specs.alang.language_priority=true
function X.language_priority_parse(value)
    if type(value)~='string' or #value>512 then return nil end
    local list,seen={},{}
    for token in (value..','):gmatch('(.-),') do
        local code=token:match('^%s*(.-)%s*$'):lower()
        if not code:match('^%a%a%a?$') and not code:match('^%a%a%a?%-[%w%-]+$') then return nil end
        if #code>35 or code:find('--',1,true) or code:sub(-1)=='-' then return nil end
        code=({en='eng',ja='jpn',jp='jpn',pt='por'})[code] or code
        if not seen[code] then list[#list+1]=code;seen[code]=true end
        if #list>32 then return nil end
    end
    return #list>0 and list or nil
end
for _,key in ipairs(X.font_roles) do X.setting_specs[key].font=true end
X.setting_specs['audio-device']={ui=false,default='auto'}
X.setting_specs.eq_enabled={ui=true,values={'no','yes'},default='no'}
X.setting_specs.av_profile={ui=true,values={},default='Original'};for _,p in ipairs(X.profile_defs) do X.setting_specs.av_profile.values[#X.setting_specs.av_profile.values+1]=p.name end
allowed={}; for _,cat in ipairs(cats) do for _,r in ipairs(cat.rows) do if r.k and r.persist and not r.ui then allowed[r.k]=true end end end
-- Let mpv apply its configuration and command-line options. Only explicit
-- changes saved from KAIRO take precedence when returning to the player.
for k,v in pairs(stored) do if allowed[k] and (type(v)=='number' or type(v)=='string') then setopt(k,v) end end
local function getval(r)
    if r.value then return tostring(r.value()) end
    if not r.k then return '>' end
    if r.ui then return prefs[r.k] end
    if r.step then return gn(r.k,r.default) end
    return gp(r.k,tostring(r.default))
end
local subtitle_modes={
    no={'オフ','Off','Desativado'}, exact={'完全一致','Exact match','Correspondência exata'},
    fuzzy={'部分一致','Fuzzy match','Correspondência parcial'}, all={'すべて','All files','Todos os arquivos'}
}
local value_labels={yes='On',no='Off',inf='Infinite',png='PNG',webp='WebP',
    ['auto-safe']='Automatic (safe)',stereo='Stereo',audio='Audio',['display-resample']='Display resample',
    ewa_lanczossharp='EWA LanczosSharp',ewa_lanczos='EWA Lanczos',spline36='Spline36',
    bilinear='Bilinear',mitchell='Mitchell',hermite='Hermite',
    ['-1']='Original',jpg='JPEG',subtitles='With subtitles',video='Video only',window='Window + UI'}
function X.setting_value_label(r,v)
    if r.k=='sub-auto' and subtitle_modes[v] then
        local label=subtitle_modes[v]
        return prefs.language=='Português' and label[3] or X.language_text(label[1],label[2])
    end
    if r.k=='language' then return v=='Japanese only' and '日本語のみ' or tostring(v) end
    if r.k=='hwdec' then return X.hwdec_label(v) end
    if type(v)=='number' then return string.format('%.2f',v):gsub('0+$',''):gsub('%.$','') end
    local lbl=value_labels[v] or tostring(v)
    if r.font or r.k=='color_theme' and lbl~='Sync to wallpaper' then return lbl end
    return X.ui_text(lbl)
end
function displayval(r) return X.setting_value_label(r,getval(r)) end
function X.setting_value(r) return getval(r) end
function X.setting_choose(r,v)
    if r.language_priority then local a=X.language_priority_parse(v);if not a then return false end;return X.setting_apply(r,table.concat(a,',')) end
    if r.step then
        local n=tonumber(v);if not n then toast('Enter a valid number');return end
        local cur=tonumber(getval(r)) or r.default
        return change(r,(clamp(n,r.min,r.max)-cur)/r.step)
    elseif r.values then
        for _,a in ipairs(r.values) do if tostring(a)==tostring(v) then
            return X.setting_apply(r,a)
        end end
    end
end
function change(r,delta,reset)
    if r and r.keybind and reset then local ok,err=X.keybind_reset(r.keybind);toast(ok and "Shortcut restored" or err);return end
    if not r or not r.k then return end
    local v=getval(r); local new=r.default
    if not reset then
        if r.language_priority or r.text_entry then X.setting_select(r);return end
        if r.step then new=clamp((tonumber(v) or r.default)+delta*r.step,r.min,r.max); new=math.floor(new*100+.5)/100
        else local i=0; for n,a in ipairs(r.values) do if tostring(a)==tostring(v) then i=n; break end end; new=r.values[(i-1+delta)%#r.values+1] end
    end
    return X.setting_apply(r,new)
end
X.setting_undo_stack={};X.setting_redo_stack={}
function X.setting_record(entries)
    if X.setting_replaying or #entries==0 then return end
    X.setting_undo_stack[#X.setting_undo_stack+1]=entries
    if #X.setting_undo_stack>100 then table.remove(X.setting_undo_stack,1) end
    X.setting_redo_stack={}
end
-- All staged runtime and preference changes share the same save outcome.
function X.commit_preference_values(ui_values,options,volatile,allow_unavailable,edit)
    local previous_ui,previous_options,previous_live={},{},{}
    local failed,changed_disk=0,false
    local function apply(values,persist)
        for key,value in pairs(values or {}) do
            local old=gp(key)
            if old==nil or not setopt(key,value) then
                failed=failed+1
                if not allow_unavailable then return false end
            else
                previous_live[key]=old
                if persist then
                    previous_options[#previous_options+1]={key,stored[key]}
                    stored[key]=value
                    changed_disk=true
                end
            end
        end
        return true
    end
    local applied=apply(options,true) and apply(volatile,false)
    if applied then
        for key,value in pairs(ui_values) do
            previous_ui[#previous_ui+1]={key,prefs[key]}
            prefs[key]=value
            changed_disk=true
        end
        if not changed_disk or save_prefs(edit) then return true,failed end
    end
    for _,entry in ipairs(previous_ui) do prefs[entry[1]]=entry[2] end
    for _,entry in ipairs(previous_options) do stored[entry[1]]=entry[2] end
    for key,value in pairs(previous_live) do
        if not mp.set_property(key,value) then mp.msg.warn('Could not restore option: '..key) end
    end
    return false,failed
end
local function apply_settings(entries,forward,reset,allow_unavailable)
    local ui_values,options,volatile={},{},{}
    for _,entry in ipairs(entries) do
        local r=entry.row
        local values=r.ui and ui_values or r.persist and options or volatile
        if forward then values[r.k]=entry.after else values[r.k]=entry.before end
    end
    -- Only the control the user just edited can supersede a newer value.
    local edit=not reset and #entries==1 and entries[1].row or nil
    local ok,failed=X.commit_preference_values(ui_values,options,volatile,allow_unavailable,edit)
    if not ok then return false,failed end
    for key in pairs(ui_values) do
        if not reset or (key~='cache_limit_mb' and key~='cache_max_days') then X.feature_changed(key) end
        if key=='history_limit' and not reset then trim_history();save_history() end
        if key=='history' and prefs[key]=='no' then current=nil;X.history_candidate=nil end
    end
    if X.search_index_reset then X.search_index_reset() end
    if #entries~=1 or entries[1].row.k~='library_preview_size' then X.invalidate() end
    dirty=true
    return true,failed
end
function X.setting_undo(redo)
    local from=redo and X.setting_redo_stack or X.setting_undo_stack
    local to=redo and X.setting_undo_stack or X.setting_redo_stack
    local entries=from[#from]
    if not entries then toast(redo and 'Nothing to redo' or 'Nothing to undo');return false end
    X.setting_replaying=true
    -- Dedicated editors record a single custom operation. Category edits are
    -- committed as one transaction, even when they include native properties.
    local ok
    if entries[1].restore then ok=entries[1].restore(redo)
    else ok=apply_settings(entries,redo,entries.category_reset) end
    X.setting_replaying=false
    if not ok then return false end
    table.remove(from);to[#to+1]=entries
    toast(redo and 'Setting redone' or 'Setting undone')
    return true
end
function X.apply_font_group(values)
    local changes={}
    for _,key in ipairs(X.font_roles) do
        local row=X.setting_specs[key]
        local before=getval(row)
        if values[key] and before~=values[key] then
            changes[#changes+1]={row=row,before=before,after=values[key]}
        end
    end
    if #changes==0 then return true end
    if not apply_settings(changes,true) then return false end
    X.setting_record(changes)
    X.update_font_options()
    return true
end
function X.setting_apply(r,new)
    if r.k=='color_theme' and new=='Random' then return X.roll_palette() end
    local old=getval(r)
    if tostring(old)==tostring(new) then
        if r==X.library_sort_setting and new=='Random' and X.shuffle_library_order then
            X.shuffle_library_order()
            return true
        end
        -- The selected value may be different in another running window.
        if r.ui or r.persist and stored[r.k]~=nil then return save_prefs(r) end
        return true
    end
    local entries={{row=r,before=old,after=new}}
    if not apply_settings(entries,true) then return false end
    if r==X.library_sort_setting and new=='Random' and X.shuffle_library_order then X.shuffle_library_order()
    elseif mode=='library' and r==X.library_sort_setting then sel=1;offset=0 end
    X.setting_record(entries)
    return true
end
function X.setting_reset_group(entries)
    if #entries==0 then return true,0 end
    local ok,failed=apply_settings(entries,true,true,true)
    if not ok then return false end
    for i=#entries,1,-1 do
        local entry=entries[i]
        if tostring(getval(entry.row))==tostring(entry.before) then table.remove(entries,i) end
    end
    entries.category_reset=true
    X.setting_record(entries)
    return failed==0,failed
end

function X.hwdec_label(v)
    return ({
        ['auto-safe']='Automatic (safe)',
        auto='Automatic (all)',
        d3d11va='Direct3D 11',
        ['d3d11va-copy']='D3D11 (copy-back)',
        nvdec='NVIDIA NVDEC',
        ['nvdec-copy']='NVDEC (copy-back)',
        vulkan='Vulkan Video',
        ['vulkan-copy']='Vulkan (copy-back)',
        qsv='Intel QuickSync',
        no='Software (CPU)'
    })[v] or tostring(v)
end
