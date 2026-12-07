function X.feature_changed(key)
    if key=='close_to_tray' and X.tray_bindings then X.tray_bindings() end
    if key=='discord_enabled' or key=='discord_upload_music' or key=='discord_upload_video' or key=='discord_music' or key=='discord_video' then if X.integration_changed then X.integration_changed(key) end end
    if key=='sounds' and X.sound_start then if prefs.sounds=='yes' then X.sound_start() else X.sound_stop() end end
    if key=='osd_enabled' and X.osd_policy then X.osd_policy() end
    if key=='ui_clock' or key=='clock_24h' or key=='clock_seconds' then X.refresh_clock() end
    if key:match('^eq_') then X.apply_eq() end
    if key=='normalization' then X.normalize_apply() end
    if key=='color_theme' then X.palette_apply();if X.visualizer_owned then X.visualizer_apply() end end
    if key=='idle_saving' or key=='ui_refresh' then X.wake() end
    if key=='cache_limit_mb' or key=='cache_max_days' then X.cache_prune(true) end
    if key=='panel_mode' or key=='panel_height' then X.apply_video_margins(mode) end
    if key=='visualizer' or key=='visualizer_quality' or key=='music_mode' then
        if key=='music_mode' and prefs.music_mode=='no' then X.music_session=false end
        X.visualizer_apply();X.apply_video_margins(mode)
    end
    if key=='library_covers' then X.cover_cache={} end
    if key=='library_view' then X.browser.initialized=false end
    
end

