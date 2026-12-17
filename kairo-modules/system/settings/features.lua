function X.feature_changed(key)
    if key=='music_crossfade' and X.crossfade_changed then X.crossfade_changed() end
    if key=='music_auto_dj' and X.music_auto_dj_changed then X.music_auto_dj_changed() end
    if key=='hide_completed_recent' or key=='library_completed' then X.recent_offset=0 end
    if key=='shader_protection' and X.shader_guard_restore then X.shader_guard_restore() end
    if key=='watch_quality' and X.watch_quality_changed then X.watch_quality_changed() end
    if key=='pause_video_in_menus' and prefs[key]~='yes' then X.cancel_menu_pause() end
    if key=='close_to_tray' and X.tray_bindings then X.tray_bindings() end
    if key=='discord_tmpfiles' or key=='discord_enabled' or key=='discord_music_cover_upload' or key=='discord_artwork' or key=='discord_video_thumbnail_upload' or key=='discord_music' or key=='discord_video' then if X.integration_changed then X.integration_changed(key) end end
    if key=='sounds' and X.sound_start then if prefs.sounds=='yes' then X.sound_start() else X.sound_stop() end end
    if key=='timeline_threads' or key=='preview_mode' then X.timeline_sheet_stop();X.timeline_sheet_start() end
    if key=='timeline_preview' or key=='thumbnails' or key=='timeline_interval' then
        if X.timeline_sheet_start then X.timeline_sheet_start() end
    end
    if key=='osd_enabled' and X.osd_policy then X.osd_policy() end
    if key=='ui_clock' or key=='clock_24h' or key=='clock_seconds' then X.refresh_clock() end
    if key:match('^eq_') then X.apply_eq() end
    if key=='normalization' then X.normalize_apply() end
    if key=='color_theme' then X.palette_apply() end
    if key=='menu_gpu' and X.menu_gpu_reset then X.menu_gpu_reset(true);if X.clear_measure_cache then X.clear_measure_cache() end;X.wake() end
    if key=='idle_saving' or key=='ui_refresh' then X.wake() end
    if key=='cache_limit_mb' or key=='cache_max_days' then X.cache_prune(true) end
    if key=='panel_mode' or key=='panel_height' then X.apply_video_margins(mode) end
    if key=='visualizer' or key=='visualizer_quality' or key=='music_mode' then
        X.visualizer_apply();X.apply_video_margins(mode)
    end
    if key=='library_covers' then X.cover_cache={};X.cover_results={} end
    if key=='library_view' then X.browser.initialized=false end
    
end

