-- Regression tests for Track B1: scrollbar short-pane safety, grid base offset,
-- stale scroll_drag refresh/cancel, and Tag Editor collection_focus clearing.
local function noop() end
W, H, shift = 960, 540, 0
input_mode, mode, sel, offset = 'keyboard', 'saved-playlists', 4, 0
hits, anim, prefs, C, list_names = {}, {}, {}, {}, {['saved-playlists']=true, ['tag-editor']=true}
mx, my, hover_id, dirty, opened = -100, -100, nil, false, 0
mp = {
    get_time = function() return 1 end,
    get_osd_size = function() return W, H end,
    get_property_native = function() return {x = 300, y = 130} end,
    get_property = function() return '' end,
    get_property_number = function(_, d) return d or 0 end,
    get_property_bool = function(_, d) return d or false end,
}
utils = {file_info = function() return {is_file = true} end}
X = {
    menu_size = function() return W, H end,
    basename = function() return 'track.flac' end,
    language_text = function(_, en) return en end,
    wrap_readable = function(note) return {note} end,
    label = noop, row_surface = noop, role_soft = noop, inline_field = noop,
    inline_begin = function(row, text, commit) X.inline_setting = {row = row, text = text, commit = commit} end,
    settings_search_finish = function() X.inline_setting = nil end,
    list_capacity = function() return X.list_geometry and X.list_geometry.count or 6 end,
    apply_video_margins = noop,
    tag_editor_backend = {
        protocol = 'kairo-atomic-tags-v1', verified = true,
        supports = function() return true end,
        inspect = function(_, done) done({file_token = string.rep('a', 16), values = {TITLE = {'Original'}}}) end,
        commit = function() error('unexpected write') end,
    },
}
function clamp(v, a, b) return math.max(a, math.min(v, b)) end
function set_mode(m) mode = m; sel, offset = 1, 0 end
function frame() return 0, 0 end
rect, bevel, icon, mix = noop, noop, noop, noop

dofile('kairo-modules/system/ui/hit_animation.lua')
dofile('kairo-modules/system/input/scroll.lua')
dofile('kairo-modules/system/render/layout.lua')
dofile('kairo-modules/system/media/tag_editor_ui.lua')
X.scrollbar_thumb = noop

-- 1. Short scrollbar (h <= 22): must never divide by zero / produce NaN or invert.
local last_pos = 0
X.scrollbars, hits = {}, {}
X.scrollbar('short', 0, 100, 10, 22, 10, 2, 0, function(v) last_pos = v end)
assert(X.scrollbars.short and X.scrollbars.short.thumb == 22)
X.scroll_drag = X.scrollbars.short
X.scroll_drag.anchor = 0
X.scroll_drag_to(10)
assert(last_pos == 0 and last_pos == last_pos, 'h == 22 scrollbar produced NaN or moved')

X.scrollbars, hits = {}, {}
X.scrollbar('shorter', 0, 100, 10, 14, 10, 2, 0, function(v) last_pos = v end)
assert(X.scrollbars.shorter and X.scrollbars.shorter.thumb == 14)
X.scroll_drag = X.scrollbars.shorter
X.scroll_drag.anchor = 0
X.scroll_drag_to(15)
assert(last_pos == 0 and last_pos == last_pos, 'h < 22 scrollbar produced NaN or inverted')

-- 2. Stale scroll_drag cancels when the scrollbar disappears on redraw.
X.scrollbars, hits = {}, {}
X.scrollbar('shrinking', 0, 100, 10, 100, 20, 5, 0, function(v) last_pos = v end)
X.scroll_drag = X.scrollbars.shrinking
X.scroll_drag.anchor = 0
X.scrollbars = {other = {id = 'other', y = 10, h = 100, thumb = 22, total = 10, count = 5, setter = noop}}
X.scroll_drag_to(90)
assert(X.scroll_drag == nil, 'stale scroll_drag should cancel when scrollbar vanishes')

-- 3. Saved Playlists grid with base = 3 keeps sel in 4..#data space.
mode = 'saved-playlists'
input_mode = 'keyboard'
sel, offset = 4, 0
local count, lines, scroll_to = X.layout.grid(2, 3, 2, 3)
assert(sel == 4 and offset == 0, '2 playlists must keep sel == 4, got ' .. tostring(sel))
sel = 5
X.layout.grid(2, 3, 2, 3)
assert(sel == 5, 'second playlist must stay selected at 5, got ' .. tostring(sel))

-- 9 playlists in a 3x2 grid (6 visible): scrolling down reaches the last playlist (idx 9 -> data 12).
sel, offset = 12, 0
X.list_geometry = {mode = mode, count = 6, columns = 3, step = 3, fixed = 3, min_sel = 4}
X.scroll_selection(12, 6, 3)
assert(offset == 3, 'grid scroll_selection with fixed=3 must advance offset to 3, got ' .. tostring(offset))
X.layout.grid(9, 3, 2, 3)
assert(sel == 12 and offset == 3, 'last playlist must remain selectable at 12, got sel=' .. tostring(sel) .. ' offset=' .. tostring(offset))

-- 4. Tag Editor status() clears collection_focus so Esc does not land on Discard.
assert(X.tag_editor_open('C:/track.flac'))
X.draw_tag_editor()
X.pointer_target(300, 130).fn()
X.inline_setting.text = 'Changed'
X.inline_setting.commit('Changed')
X.settings_search_finish()
X.collection_focus = 'soft2'
X.collection_focus_key = 'open-folder'
X.tag_editor_back()
assert(X.collection_focus == nil and X.collection_focus_key == nil, 'Discard prompt must clear collection_focus')
