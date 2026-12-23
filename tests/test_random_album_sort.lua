-- Verify Random sort order for albums/library: stable until reshuffled,
-- reshuffles on demand, and preserves track order inside an album.
local root = 'kairo-modules/system/'
local now = 10
mp = {
    get_time = function() return now end,
    get_property = function() return '' end,
    get_property_number = function(_, d) return d or 0 end,
    get_property_bool = function(_, d) return d or false end,
    add_timeout = function() return {kill = function() end} end,
    add_periodic_timer = function() return {kill = function() end} end,
}
utils = {file_info = function() return nil end}
prefs = {
    library_sort = 'Random',
    library_filter = 'All',
    library_layout = 'Cards',
    music_library_view = 'Albums',
    library_completed = 95,
    language = 'English',
}
history = {}
mode, sel, offset, dirty = 'library', 1, 0, false
clamp = function(v, a, b) return math.max(a, math.min(v, b)) end
X = {
    library = {
        roots = {'C:/Music'},
        files = {},
        media = {},
        progress = {},
        favorites = {},
        overrides = {},
        artwork = {},
        added = {},
    },
    browser = {view = 'music', focus = 'content', stack = {}},
    query = '',
    ensure_library = function() end,
    language_text = function(_, en) return en end,
    ui_text = function(s) return s end,
    search_text_key = string.lower,
    reading_query = function() return nil end,
    reading_matches = function() return false end,
}

dofile(root .. 'library/paths.lua')
dofile(root .. 'library/navigation.lua')
dofile(root .. 'render/layout.lua')
dofile(root .. 'library/catalog.lua')

for i = 1, 20 do
    local p1 = string.format('C:/Music/Album%02d/01.flac', i)
    local p2 = string.format('C:/Music/Album%02d/02.flac', i)
    X.library.files[#X.library.files + 1] = p1
    X.library.files[#X.library.files + 1] = p2
    X.library.media[X.key(p1)] = {title = 'Track 1', artist = 'Artist', album = string.format('Album %02d', i), track = 1, disc = 1}
    X.library.media[X.key(p2)] = {title = 'Track 2', artist = 'Artist', album = string.format('Album %02d', i), track = 2, disc = 1}
end
X.bump_index()

local function titles(rows)
    local out = {}
    for i, r in ipairs(rows) do out[i] = r.title end
    return table.concat(out, '|')
end

X.library_random_seed = 12345
X.invalidate()
local first = X.library_rows()
assert(#first == 20, 'expected 20 albums, got ' .. tostring(#first))
local seq1 = titles(first)

-- Same seed stays stable across re-query (e.g. opening an album and going Back).
X.invalidate()
local again = X.library_rows()
assert(titles(again) == seq1, 'random album order must stay stable until reshuffled')

-- Reshuffling produces a different order and resets sel/offset.
sel, offset = 7, 5
now = 25
X.shuffle_library_order()
assert(sel == 1 and offset == 0, 'reshuffle must reset selection and scroll offset')
local shuffled = X.library_rows()
assert(#shuffled == 20 and titles(shuffled) ~= seq1, 'reshuffle must produce a new album order')

-- Opening an album keeps normal track order even while library_sort == 'Random'.
X.browser.album = first[1].art_key:sub(7)
X.invalidate()
local tracks = X.library_rows()
assert(#tracks == 2 and tracks[1].track == 1 and tracks[2].track == 2, 'tracks inside an album must stay in track order')

-- Keep the clock fixed. Rapid clicks must still change the first visible album.
X.browser.album = nil
for _, count in ipairs({20, 2, 1}) do
    while #X.library.files > 2 * count do table.remove(X.library.files) end
    X.bump_index()
    local previous = X.library_rows()
    for i = 1, 64 do
        X.shuffle_library_order()
        local rows = X.library_rows()
        assert(#rows == count and (count == 1 or rows[1].title ~= previous[1].title))
        local seen = {}
        for _, row in ipairs(rows) do
            assert(not seen[row.title])
            seen[row.title] = true
        end
        X.invalidate()
        assert(titles(X.library_rows()) == titles(rows), 'Back must preserve the shuffled order')
        previous = rows
    end
end
