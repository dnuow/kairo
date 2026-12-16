-- Saved-playlist behavior with in-memory storage and file dialogs.
-- Run from the repository root: lua tests/test_playlists.lua
local checks = 0
local function check(condition, message)
    checks = checks + 1
    assert(condition, message)
end
local function clone(value)
    if type(value) ~= 'table' then return value end
    local result = {}
    for key, item in pairs(value) do result[key] = clone(item) end
    return result
end
local function fixture(initial, windows)
    local f = {saved = clone(initial or {}), commands = {}, messages = {}, files = {}, writes = 0, stack = {}}
    local env = setmetatable({
        X = {start_selection=function(ok) if ok then f.starts=(f.starts or 0)+1 end end}, prefs = {playlist_export_paths = 'Portable'},
        mode = 'saved-playlists', sel = 1, offset = 0,
        package = {config = windows and '\\\n;\n?\n!\n-' or '/\n;\n?\n!\n-'},
        path = function(value) return value:gsub('^~~/', '/config/') end,
        read = function() return clone(f.saved) end,
        write = function(filename, data, encoded)
            f.writes = f.writes + 1
            if f.fail_save then return false end
            if encoded then f.export = {path = filename, text = encoded}
            else f.saved = clone(data) end
            return true
        end,
        absolute = function(value)
            if value:match('^%a:') or value:match('^[/\\]') or value:match('^%a[%w+.-]*://') then return value end
            return '/music/' .. value
        end,
        utils = {join_path = function(a, b) return a .. '/' .. b end},
        toast = function(value) f.messages[#f.messages + 1] = value end,
        mp = {
            get_property_native = function() return f.queue or {} end,
            commandv = function(...)
                f.commands[#f.commands + 1] = {...}
                return not f.fail_load
            end,
        },
        io = {open = function(filename)
            local lines = f.files[filename]
            if not lines then return nil end
            return {close = function() f.closed = true end, lines = function()
                local index = 0
                return function() index = index + 1; return lines[index] end
            end}
        end},
    }, {__index = _G})
    f.env = env
    env.set_mode = function(value) f.stack[#f.stack + 1] = env.mode; env.mode = value end
    env.back = function() env.mode = table.remove(f.stack) or 'saved-playlists' end
    env.X.text_input = function(_, suggestion, callback)
        f.suggestion = suggestion
        if f.answer ~= nil then callback(f.answer) end
    end
    env.X.file_dialog = function(_, _, _, callback) callback(f.file) end
    env.X.language_text = function(_, english) return english end
    env.X.queue_track_title = function(entry) return entry.title or env.X.basename(entry.filename) end
    for _, name in ipairs({'library/paths', 'media/playlists'}) do
        local source = 'kairo-modules/system/' .. name .. '.lua'
        local chunk
        if setfenv then chunk = assert(loadfile(source)); setfenv(chunk, env)
        else chunk = assert(loadfile(source, 't', env)) end
        chunk()
    end
    function f.action(title)
        for _, row in ipairs(env.X.saved_playlist_rows()) do
            if row.title == title then row.fn(); return end
        end
        error('Missing playlist action: ' .. title .. ' in ' .. env.mode)
    end
    return f
end

do
    local f = fixture()
    f.answer = '   '; f.action('Create playlist')
    check(f.writes == 0, 'Blank names must not create a playlist')
    f.answer = '  Música 日本語  '; f.action('Create playlist')
    check(#f.saved == 1 and f.saved[1].name == 'Música 日本語', 'Create trims only surrounding whitespace')
    check(f.env.mode == 'saved-tracks' and #f.saved[1].items == 0, 'Create opens the empty saved list')
    f.action('Playlist options'); f.answer = 'Renamed'; f.action('Rename')
    check(f.saved[1].name == 'Renamed', 'Rename persists')
    f.action('Delete playlist'); f.action('Cancel')
    check(#f.saved == 1, 'Cancel deletion preserves the saved list')
    f.action('Delete playlist'); f.action('Delete playlist')
    check(#f.saved == 0 and f.env.mode == 'saved-playlists', 'Confirmed deletion returns to saved lists')
end

do
    local f = fixture({{name = 'Original', items = {}}})
    f.action('Original'); f.action('Playlist options')
    f.fail_save = true; f.answer = 'Unsaved'; f.action('Rename')
    check(f.saved[1].name == 'Original', 'Failed save leaves persisted data intact')
    check(f.env.X.playlist_heading() == 'Original', 'Failed save leaves active state intact')
    check(f.messages[#f.messages] == 'Could not save playlists', 'Failed save is visible')
end

do
    local f = fixture()
    f.env.X.save_queue_as_playlist()
    check(f.writes == 0 and f.messages[#f.messages] == 'Queue is empty', 'An empty queue cannot be saved')
    f.queue = {{filename = 'first.flac', title = 'First'}, {filename = '/music/second.flac', title = 'Second'}}
    f.answer = 'Queue snapshot'; f.env.X.save_queue_as_playlist()
    check(#f.saved[1].items == 2 and f.saved[1].items[1].path == '/music/first.flac', 'Queue save resolves relative filenames')
    f.action('Play all')
    check(#f.commands == 2 and f.commands[1][3] == 'replace' and f.commands[2][3] == 'append', 'Play all replaces once then appends')
    check(f.starts==1,'Play all starts playback once')
    f.commands = {}; f.action('Add to queue')
    check(f.starts==1,'Appending leaves pause alone')
    check(#f.commands == 2 and f.commands[1][3] == 'append' and f.commands[2][3] == 'append', 'Append preserves the active queue')
    local function track(index)
        local row = f.env.X.saved_playlist_rows()[3 + index]
        check(row and row.title == 'Second', 'Expected the second track at its current position')
        return row
    end
    f.commands = {}
    local original = track(2)
    original.fn()
    check(#f.commands == 1 and f.commands[1][2] == '/music/second.flac' and f.commands[1][3] == 'replace', 'Track click plays the selected file')
    original.enqueue()
    check(#f.commands == 2 and f.commands[2][2] == '/music/second.flac' and f.commands[2][3] == 'append', 'Enqueue appends the selected file')
    check(original.move(1) and f.saved[1].items[1].title == 'Second' and f.env.sel == 4, 'Drag up persists order and selection')
    local writes = f.writes
    check(not original.move(nil) and f.writes == writes, 'A stale drag cannot remove a different track')
    check(track(1).move(2) and f.saved[1].items[2].title == 'Second' and f.env.sel == 5, 'Drag down persists order and selection')
    check(track(2).move(nil), 'Trash removes the current track')
    check(#f.saved[1].items == 1 and f.saved[1].items[1].title == 'First', 'Remove affects only the selected track')
    check(#f.env.X.saved_playlist_rows() == 4, 'Rows are refreshed after a saved-list mutation')
end

do
    local f = fixture({{name = 'Existing', items = {{path = '/music/original.flac', title = 'Original'}}}})
    f.env.X.pick_playlist({'new.flac'}); f.action('Existing')
    check(#f.saved == 1 and #f.saved[1].items == 2, 'Picker adds to an existing playlist')
    check(f.saved[1].items[2].path == '/music/new.flac', 'Picker resolves relative paths')
    f.env.X.pick_playlist({'another.flac'}); f.answer = 'New'; f.action('Create playlist')
    check(#f.saved == 2 and #f.saved[2].items == 1, 'Picker can create a playlist containing its pending tracks')
end

for _, windows in ipairs({false, true}) do
    local track = windows and 'C:\\Music\\Album\\faixa.flac' or '/music/album/faixa.flac'
    local destination = windows and 'c:\\music\\album\\mix.m3u8' or '/music/album/mix.m3u8'
    local f = fixture({{name = 'Export', items = {{path = track, title = 'Olá\n日本語'}, {path = 'https://example.org/a.flac', title = 'Stream'}}}}, windows)
    f.action('Export'); f.action('Playlist options'); f.file = destination; f.action('Export playlist')
    check(f.export.text:find('\n./faixa.flac\n', 1, true) ~= nil, 'Portable export uses a relative path inside its folder')
    check(f.export.text:find('\nhttps://example.org/a.flac\n', 1, true) ~= nil, 'Portable export preserves URLs')
    check(f.export.text:find('#EXTINF:-1,Olá 日本語\n', 1, true) ~= nil, 'Export removes line breaks from titles and preserves Unicode')
    f.env.prefs.playlist_export_paths = 'Absolute'; f.action('Export playlist')
    check(f.export.text:find('\n' .. track .. '\n', 1, true) ~= nil, 'Absolute export retains the original path')
end

do
    local f = fixture({{name = 'Bad path', items = {{path = '/music/bad\npath.flac', title = 'Track'}}}})
    f.action('Bad path'); f.action('Playlist options'); f.file = '/music/output'; f.action('Export playlist')
    check(f.export == nil and f.messages[#f.messages] == 'Path contains a line break', 'Export rejects paths that would inject M3U lines')
end

do
    local f = fixture()
    f.file = '/lists/mix.m3u8'; f.answer = 'Imported'
    f.files[f.file] = {'\239\187\191#EXTM3U', '#EXTINF:-1,Faixa 日本語', 'track.flac\r', 'https://example.org/live', '/absolute/track.flac'}
    f.action('Import playlist')
    check(f.closed and #f.saved[1].items == 3, 'Import closes the file and reads all entries')
    check(f.saved[1].items[1].path == '/lists/track.flac' and f.saved[1].items[1].title == 'Faixa 日本語', 'Import resolves local paths and EXTINF titles')
    check(f.saved[1].items[2].path == 'https://example.org/live' and f.saved[1].items[3].path == '/absolute/track.flac', 'Import preserves URLs and absolute paths')
    check(f.suggestion == 'mix', 'Import suggests the playlist filename')
    f = fixture(); f.file = '/lists/live.m3u8'; f.answer = 'Should not save'
    f.files[f.file] = {'#EXTM3U', '#EXT-X-VERSION:3', 'segment.ts'}; f.action('Import playlist')
    check(f.writes == 0 and f.closed and f.messages[#f.messages] == 'Open HLS streams with Online Media', 'HLS imports are redirected without saving stream segments')
end

print('Saved-playlist checks passed: ' .. checks)
