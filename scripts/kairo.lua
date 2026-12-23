local mp = require 'mp'
local shared = {
    KAIRO_VERSION = true,
    release_ui_defaults = true,
    C = true,
    EN = true,
    H = true,
    JP = true,
    NUM = true,
    THIN = true,
    W = true,
    X = true,
    absolute = true,
    activate = true,
    active_animation = true,
    add = true,
    allowed = true,
    anim = true,
    back = true,
    bevel = true,
    button = true,
    category = true,
    cats = true,
    change = true,
    clamp = true,
    clear_history = true,
    clean_appearance_preferences = true,
    clock = true,
    close_ui = true,
    color_cache = true,
    contains = true,
    current = true,
    dialog = true,
    dirty = true,
    displayval = true,
    draw_confirm = true,
    draw_help = true,
    draw_home = true,
    draw_list = true,
    draw_panel = true,
    draw_perf_report = true,
    draw_settings = true,
    focused = true,
    frame = true,
    gb = true,
    get_list = true,
    gn = true,
    gp = true,
    grad = true,
    hist = true,
    history = true,
    hit = true,
    hits = true,
    home = true,
    hover_id = true,
    hp = true,
    icon = true,
    icon_themes = true,
    idle = true,
    input_mode = true,
    last_frame = true,
    last_height = true,
    last_input = true,
    last_payload = true,
    last_width = true,
    lastmx = true,
    lastmy = true,
    layers = true,
    layout = true,
    list_names = true,
    menu = true,
    mix = true,
    mode = true,
    motion = true,
    move = true,
    mp = true,
    mx = true,
    my = true,
    names = true,
    notice = true,
    notice_until = true,
    num = true,
    offset = true,
    open_media = true,
    opened = true,
    overlay = true,
    pair = true,
    panel_pinned = true,
    path = true,
    pending = true,
    perf = true,
    perf_report = true,
    perf_toggle = true,
    polygon = true,
    pp = true,
    prefs = true,
    previous = true,
    read = true,
    catalog_revision = true,
    sync_prefs_baseline = true,
    recent = true,
    rect = true,
    remember = true,
    render = true,
    rgb = true,
    rowpage = true,
    save_history = true,
    save_prefs = true,
    saved = true,
    sel = true,
    select_cat = true,
    set_mode = true,
    setopt = true,
    settings_focus = true,
    settings_row = true,
    shift = true,
    soft = true,
    stored = true,
    surface_cache = true,
    surface_next = true,
    surface_order = true,
    surface_store = true,
    theme_names = true,
    tick = true,
    toast = true,
    trim_history = true,
    tween = true,
    txt = true,
    ui = true,
    ui_timer = true,
    update_current = true,
    utils = true,
    write = true,
}
local context = setmetatable({}, {
    __index = function(_, key)
        if shared[key] then return nil end
        return _G[key]
    end,
    __newindex = function(t, key, value)
        if not shared[key] then error('Undeclared KAIRO state: '..tostring(key), 2) end
        rawset(t, key, value)
    end
})
local modules = {
    'core/bootstrap',
    'core/storage',
    'core/preferences',
    'core/state_history',
    'library/state',
    'locales/strings',
    'locales/pt',
    'themes/colors',
    'themes/design',
    'themes/typography',
    'render/ass_surfaces',
    'ui/hit_animation',
    'render/bevel',
    'ui/components',
    'themes/icons',
    'library/paths',
    'system/subprocess',
    'library/indexer',
    'library/navigation',
    'library/readings',
    'library/catalog',
    'library/organization',
    'media/preview',
    'media/audio_video',
    'media/artwork',
    'settings/features',
    'media/processing',
    'themes/wallpaper',
    'themes/palette',
    'themes/palette_editor',
    'system/dialogs',
    'core/transfer',
    'media/sleep_timer',
    'media/music_queue',
    'media/soulseek',
    'media/servers',
    'media/server_playback',
    'media/watch_source','media/jams','media/watch_controls','media/watch_playback','media/watch_sync','media/watch_quality','media/jam_subtitles',
    'render/cover_grid',
    'media/preview_cache',
    'settings/schema',
    'settings/descriptions',
    'settings/interaction',
    'pages/media_navigation',
    'pages/home',
    'media/open_subtitles',
    'media/subtitle_search',
    'pages/lists',
    'media/tag_request_windows','media/tag_editor_native','media/tag_editor_ui',
    'media/playlists',
    'media/audio_cd',
    'pages/decks',
    'pages/soulseek',
    'pages/servers',
    'pages/jams','media/sharing','pages/sharing',
    'pages/playback_utilities',
    'ui/navigation',
    'input/scroll',
    'pages/settings',
    'pages/help_confirm',
    'pages/playback',
    'pages/equalizer',
    'pages/profiles',
    'pages/music',
    'pages/library_cards',
    'media/playback_controls','media/seeking',
    'pages/appearance_music_details',
    'input/navigation',
    'render/layout',
    'system/diagnostics',
    'render/frame',
    'input/pointer_tick',
    'media/bookmarks',
    'media/recorder',
    'input/bindings',
    'input/keybind_editor',
    'media/integrations',
    'media/lastfm',
    'system/tray',
    'system/window_icon',
    'system/updater',
    'core/events',
    'core/scheduler',
}

local root, prepared = nil, {}

-- The 0.6.9 updater can install only its old directory name. Release packaging
-- puts the canonical source in that temporary container with an explicit marker.
-- Ordinary starts never load an unmarked legacy tree.
local function migrate_legacy_bridge()
    local legacy = mp.command_native({'expand-path', '~~/kairo-modules/r6.5-system'})
    local marker = legacy..'/.kairo-system-bridge'
    local f = io.open(marker, 'rb')
    if not f then return end
    prepared = {}
    local marker_text = f:read(128) or ''
    f:close()
    local version = marker_text:match('^(%d+%.%d+%.%d+)%s*$')
    if not version then error('KAIRO migration marker is invalid; rerun the KAIRO installer to recover.', 0) end
    local major, minor, patch = version:match('^(%d+)%.(%d+)%.(%d+)$')
    if tonumber(major)==0 and (tonumber(minor)<6 or (tonumber(minor)==6 and tonumber(patch)<10)) then
        error('KAIRO migration requires version 0.6.10 or later.', 0)
    end
    local function require_file(base, relative, lua_source)
        local file = base..'/'..relative
        local input = io.open(file, 'rb')
        if not input then error('KAIRO migration is incomplete: '..relative, 0) end
        local first = input:read(1)
        input:close()
        if not first then error('KAIRO migration file is empty: '..relative, 0) end
        if lua_source then
            local chunk, problem = loadfile(file)
            if not chunk then error('KAIRO migration source is invalid: '..tostring(problem), 0) end
        end
    end
    local function validate_tree(base)
        for _, name in ipairs(modules) do require_file(base, name..'.lua', true) end
        for _, name in ipairs({'settings/descriptions_data.lua', 'locales/pt_help.lua'}) do require_file(base, name, true) end
        for _, name in ipairs({'assets/kairo-tray.exe', 'assets/kairo-sound.exe', 'assets/apply-update.ps1', 'assets/apply-update.sh'}) do require_file(base, name, false) end
    end
    local utils = require 'mp.utils'
    local canonical = root:gsub('[\\/]+$', '')
    local token = tostring(utils.getpid())..'-'..tostring(os.time())
    -- A full installer may have repaired canonical while a failed old update
    -- left a marked container behind. Never let that container downgrade it.
    local existing = io.open(canonical..'/core/bootstrap.lua', 'rb')
    local bridge_ok, bridge_error = pcall(validate_tree, legacy)
    if existing then
        local source = existing:read('*a') or ''
        existing:close()
        local a, b, c = source:match("KAIRO_VERSION%s*=%s*['\"](%d+)%.(%d+)%.(%d+)['\"]")
        local newer = a and (tonumber(a)>tonumber(major) or
            (tonumber(a)==tonumber(major) and tonumber(b)>tonumber(minor)) or
            (tonumber(a)==tonumber(major) and tonumber(b)==tonumber(minor) and tonumber(c)>=tonumber(patch)))
        if (newer or not bridge_ok) and pcall(validate_tree, canonical) then
            local archived = legacy..'.superseded-'..token
            if not utils.file_info(archived) then
                local moved = os.rename(legacy, archived)
                if moved then return end
            end
            -- A running helper may keep a Windows directory open. Canonical is
            -- complete, so leave the old tree intact and try again next start.
            if mp.msg and mp.msg.warn then mp.msg.warn('KAIRO preserved a superseded legacy update at '..legacy) end
            return
        end
    end
    if not bridge_ok then error(bridge_error, 0) end
    f = assert(io.open(legacy..'/core/bootstrap.lua', 'rb'))
    local bootstrap = f:read('*a') or ''
    f:close()
    if bootstrap:match("KAIRO_VERSION%s*=%s*['\"]([^'\"]+)['\"]") ~= version then
        error('KAIRO migration version does not match its bootstrap.', 0)
    end
    local claim_name = '.kairo-system-bridge.claim-'..token
    local claim = legacy..'/'..claim_name
    if utils.file_info(claim) then error('A KAIRO migration claim already exists. Close other instances and rerun the KAIRO installer.', 0) end
    local claimed, problem = os.rename(marker, claim)
    if not claimed then error('KAIRO migration is already in progress; reopen after the other instance finishes. '..tostring(problem), 0) end
    local backup
    if utils.file_info(canonical) then
        backup = canonical..'.before-migration-'..token
        if utils.file_info(backup) then
            os.rename(claim, marker)
            error('KAIRO migration backup already exists: '..backup, 0)
        end
        local moved
        moved, problem = os.rename(canonical, backup)
        if not moved then
            os.rename(claim, marker)
            error('KAIRO could not preserve the existing system directory: '..tostring(problem), 0)
        end
    end
    local moved
    moved, problem = os.rename(legacy, canonical)
    if not moved then
        local restored, restore_problem = true, nil
        if backup then restored, restore_problem = os.rename(backup, canonical) end
        os.rename(claim, marker)
        if not restored then
            error('KAIRO migration failed; preserve backup '..backup..': '..tostring(restore_problem), 0)
        end
        error('KAIRO migration could not move the update into system; previous files remain intact. '..tostring(problem), 0)
    end
    os.remove(canonical..'/'..claim_name)
end

-- Only pure view modules can wait. Keep command bindings, list registrations
-- and mpv event hooks synchronous, including during update migrations.
local views = {
    ['pages/decks'] = {
        'deck_heading','online_rows','online_deck_focus','draw_online_deck',
        'draw_playlist_deck','favorites_rows','draw_favorites_deck','draw_bookmarks_deck',
        'draw_history_deck','draw_playlist_cover','draw_saved_playlists_deck','track_drag_update',
        'draw_saved_tracks_deck',
    },
    ['pages/music'] = {
        'music_back','music_geometry','music_tags','music_tag_list','normalize_lyrics',
        'parse_lrc','music_lyrics','music_queue_data','select_music_pane',
        'music_focus_queue','music_queue_key','music_queue_activate','music_queue_action',
        'music_queue_drag_update','music_queue_drop','music_queue_edit','music_queue_confirm_clear',
        'music_queue_clear_rows','draw_music_queue_clear','music_queue_scroll','music_queue_search_begin',
        'music_lyric_set','music_lyric_scroll','music_lyric_follow','music_queue_pitch',
        'music_queue_window','music_media_options','draw_music_art','draw_music',
        'visualizer_open','visualizer_select','visualizer_move','draw_visualizers',
    },
    ['pages/equalizer'] = {'eq_pointer','draw_equalizer'},
    ['pages/profiles'] = {'profile_open','profile_move','profile_activate','draw_profiles'},
    ['pages/sharing'] = {'sharing_room_icon','share_destination','draw_shared_files'},
    ['pages/appearance_music_details'] = {'draw_theme_preview','music_details_rows','draw_music_details'},
    ['pages/library_cards'] = {'focus_ring','mark_badge','library_offline','draw_album_tracks',
        'card_shape','card_image','draw_cards','draw_coverflow'},
}
-- Windows starts the graphics device concurrently with the script. The first
-- synchronous player command waits for it. Compile the adjacent sources in
-- that interval, but only use them if mpv confirms the same module directory.
local adjacent
if jit and jit.os == 'Windows' and debug and debug.getinfo then
    local profile = debug.getinfo(1,'S').source:match('^@(%a:[/\\].+)[/\\]scripts[/\\]kairo%.lua$')
    if profile then
        adjacent = profile:gsub('\\','/')..'/kairo-modules/system/'
        for _, name in ipairs(modules) do
            if not views[name] then prepared[name] = loadfile(adjacent..name..'.lua','t') end
        end
    end
end
root = mp.command_native({'expand-path', '~~/kairo-modules/system/'})
if root:gsub('\\','/') ~= adjacent then prepared = {} end

migrate_legacy_bridge()

local function load_module(name)
    local file = root..'/'..name..'.lua'
    local chunk, problem
    if setfenv then
        chunk = prepared[name]
        prepared[name] = nil
        if not chunk then chunk, problem = loadfile(file) end
        if chunk then setfenv(chunk, context) end
    else
        chunk, problem = loadfile(file, 't', context)
    end
    if not chunk then error('KAIRO module '..name..': '..tostring(problem), 0) end
    return chunk
end

local function initialize(name)
    local ok, failure = pcall(load_module(name))
    if not ok then error('KAIRO module '..name..': '..tostring(failure), 0) end
end
local function defer_view(name, exports)
    local loaded = false
    local api = context.X
    for _, key in ipairs(exports) do
        local function first_call(...)
            if not loaded then
                initialize(name)
                loaded = true
            end
            local fn = api[key]
            if fn == first_call then error(name..' did not define '..key, 0) end
            return fn(...)
        end
        api[key] = first_call
    end
end
for _, name in ipairs(modules) do
    if views[name] then defer_view(name, views[name]) else initialize(name) end
end
prepared = {}
return context
