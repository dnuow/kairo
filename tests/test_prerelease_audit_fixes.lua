-- Regression checks for pre-release audit fixes:
-- favorites/progress cache invalidation, observed property repaint & false-boolean caching,
-- apply_video_margins readability/jam invalidation, mouse_back on language-priority-input,
-- and non-canvas icon sprite fallback bounds.
local root='kairo-modules/system/'
local function load_into(file,env)
    if setfenv then
        local chunk=assert(loadfile(file))
        setfenv(chunk,env)
        chunk()
    else
        assert(loadfile(file,'t',env))()
    end
end

-- 1. X.favorite_paths invalidates on equal-count favorite swap (favorites_rev).
do
    local env=setmetatable({
        history={},prefs={},
        mp={get_time=function() return 1 end,get_property=function() return '' end,
            get_property_native=function() return {} end,set_property_native=function() end,
            observe_property=function() end,commandv=function() end},
        utils={file_info=function() return nil end},
        X={
            library={files={},favorites={},favorite_paths={},favorite_metadata={}},
            index_rev=1,
            key=function(p) return p:lower() end,
            save_library=function() return true end,
            invalidate=function() end,
            sort_catalog_rows=function(rows,cmp) table.sort(rows,cmp);return rows end,
            online_media_url=function() return nil end,
            tags=function() return {title='T'} end,
            media_kind=function() return 'Music' end,
            language_text=function(_,e) return e end,
            audio_extensions={},
        },
        path=function(p) return p end,
        read=function() return {} end,
        absolute=function(p) return p end,
        gp=function() return '' end,
        gb=function(_,d) return d end,
        gn=function(_,d) return d end,
        idle=function() return true end,
        toast=function() end,
        label=function(_,e) return e end,
    },{__index=_G})
    load_into(root..'pages/media_navigation.lua',env)
    assert(env.X.favorite('/music/a.flac'))
    local p1=env.X.favorite_paths()
    assert(#p1==1 and p1[1]=='/music/a.flac')
    -- Equal-count swap: unfavorite A, favorite B without bumping index_rev.
    assert(env.X.favorite('/music/a.flac'))
    assert(env.X.favorite('/music/b.flac'))
    local p2=env.X.favorite_paths()
    assert(#p2==1 and p2[1]=='/music/b.flac','equal-count favorite swap must invalidate favorite_paths cache')
end

-- 2. X.home_history invalidates when X.progress_rev bumps on in-place library.progress mutation.
do
    local env=setmetatable({
        history={{path='/movies/film.mkv',pos=0,duration=0}},
        prefs={hide_completed_recent='yes',library_completed=95},
        path=function(p) return p end,
        write=function() return true end,
        toast=function() end,
    },{__index=_G})
    load_into(root..'library/state.lua',env)
    env.X.library={progress={}}
    env.X.index_rev=1;env.X.progress_rev=0
    env.X.key=function(p) return p:lower() end
    load_into(root..'pages/home.lua',env)
    assert(#env.X.home_history()==1)
    env.X.library.progress['/movies/film.mkv']={pos=0,duration=0,completed=true}
    env.X.progress_dirty=true
    assert(env.X.save_progress())
    assert(#env.X.home_history()==0,'home_history must invalidate after save_progress bumps progress_rev')
end

-- 3. events.lua wakes & marks dirty on observed loop-file / ab-loop changes, and
--    scheduler.lua obs_b does NOT fall through to gb() when cached boolean is false.
do
    local observers,gb_calls,wakes={},0,0
    local env=setmetatable({
        prefs={music_mode='yes'},stored={},mode='music',dirty=false,
        mp={
            get_time=function() return 1 end,
            register_event=function() end,
            observe_property=function(name,_,fn) observers[name]=observers[name] or {};observers[name][#observers[name]+1]=fn end,
            get_property_native=function() return {} end,
            set_property=function() end,set_property_number=function() end,commandv=function() end,
        },
        X={
            osd_policy=function() end,apply_eq=function() end,normalize_apply=function() end,
            remember_tags=function() end,audio_file=function() return false end,
            cancel_menu_pause=function() end,defer_playback_save=function() end,
            osd_observe=function() end,watch_media=function() return nil end,
            preview_buffer_changed=function() end,
            wake=function() wakes=wakes+1 end,
        },
        gp=function() return '' end,
        gn=function(_,d) return d end,
        gb=function(_,d) gb_calls=gb_calls+1;return d end,
        idle=function() return false end,remember=function() end,set_mode=function() end,
        update_current=function() end,absolute=function(p) return p end,
    },{__index=_G})
    load_into(root..'core/events.lua',env)
    env.dirty=false;wakes=0
    for _,fn in ipairs(observers['loop-file']) do fn('loop-file','inf') end
    assert(env.dirty and wakes>=1,'loop-file observer must set dirty and wake UI')
    -- Prime pause/paused-for-cache/seeking to false and verify obs_prop returns false without calling gb.
    for _,fn in ipairs(observers['pause']) do fn('pause',false) end
    for _,fn in ipairs(observers['paused-for-cache']) do fn('paused-for-cache',false) end
    for _,fn in ipairs(observers['seeking']) do fn('seeking',false) end
    gb_calls=0
    assert(env.X.obs_prop('pause',false,env.gb)==false)
    assert(env.X.obs_prop('paused-for-cache',false,env.gb)==false)
    assert(env.X.obs_prop('seeking',false,env.gb)==false)
    assert(gb_calls==0,'observed false booleans must not fall through to gb()')
end

-- 4. apply_video_margins recalculates when X.osd_w changes at identical W, H (e.g., 1280x720 -> 1920x1080).
do
    local set_calls=0
    local env
    env=setmetatable({
        W=960,H=540,
        prefs={visualizer='Spectrum',panel_mode='Docked',panel_height=18},
        mp={set_property_number=function() set_calls=set_calls+1 end},
        idle=function() return false end,
        clamp=function(v,a,b) return math.max(a,math.min(v,b)) end,
        X={
            osd_w=1280,audio_only=true,visualizer_owned='vis',palette_revision=1,
            apply_theme_background=function() end,
            music_geometry=function()
                local dock=env.X.osd_w==1280 and 88 or 80
                return {dock=dock,viewport={x=10,y=10,w=400,h=300-dock}}
            end,
        },
    },{__index=_G})
    load_into(root..'media/playback_controls.lua',env)
    env.X.apply_video_margins('music')
    assert(set_calls>0)
    local first=set_calls
    -- Same inputs -> memoized (0 mpv calls).
    env.X.apply_video_margins('music')
    assert(set_calls==first,'unchanged margins should be memoized')
    -- Resize to 1920x1080 keeps W=960, H=540 but shifts X.osd_w -> must recompute margins!
    env.X.osd_w=1920
    env.X.apply_video_margins('music')
    assert(set_calls>first,'osd_w change must invalidate apply_video_margins cache')
end

-- 5. X.mouse_back() exits language-priority-input instead of leaving modal stuck.
do
    local backed,finished=0,0
    local env
    env=setmetatable({
        mode='language-priority-input',
        X={
            inline_setting={row={}},
            settings_search_finish=function() finished=finished+1;env.X.inline_setting=nil end,
            wake=function() end,
        },
        back=function() backed=backed+1 end,
        idle=function() return true end,
    },{__index=_G})
    load_into(root..'ui/navigation.lua',env)
    env.X.mouse_back()
    assert(finished==1 and backed==1,'mouse_back on language-priority-input must finish inline edit and navigate back')
end

print('Pre-release audit regression checks passed')
