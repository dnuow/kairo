-- Shared in-memory storage layer for KAIRO desktop Lua tests.
-- Mirrors kairo-modules/system/core/storage.lua semantics (generations, .bak recovery,
-- stale-writer rejection, virtual io.open, and utils.file_info) with zero disk I/O.
local M = {}

local function clone(value)
    if type(value) ~= 'table' then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = clone(v) end
    return copy
end

local function is_array(t)
    local n = 0
    for k in pairs(t) do
        if type(k) ~= 'number' or k <= 0 or math.floor(k) ~= k then return false end
        if k > n then n = k end
    end
    return n > 0
end

-- Minimal deterministic JSON encoder/decoder for pure Lua 5.4 & LuaJIT tests (no mpv required).
local function escape_str(s)
    return '"' .. s:gsub('[\\"\n\r\t]', {
        ['\\'] = '\\\\', ['"'] = '\\"', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
    }) .. '"'
end

function M.encode_json(v)
    local t = type(v)
    if v == nil then return 'null' end
    if t == 'boolean' then return v and 'true' or 'false' end
    if t == 'number' then return tostring(v) end
    if t == 'string' then return escape_str(v) end
    if t == 'table' then
        if is_array(v) then
            local parts = {}
            for i = 1, #v do parts[i] = M.encode_json(v[i]) end
            return '[' .. table.concat(parts, ',') .. ']'
        else
            local keys = {}
            for k in pairs(v) do keys[#keys + 1] = tostring(k) end
            table.sort(keys)
            local parts = {}
            for i = 1, #keys do
                local k = keys[i]
                parts[i] = escape_str(k) .. ':' .. M.encode_json(v[k])
            end
            return '{' .. table.concat(parts, ',') .. '}'
        end
    end
    return nil
end

function M.decode_json(s)
    if type(s) ~= 'string' then return nil end
    local pos = 1
    local len = #s
    local function skip()
        while pos <= len and s:sub(pos, pos):match('%s') do pos = pos + 1 end
    end
    local parse_value
    local function parse_string()
        pos = pos + 1 -- skip opening "
        local out = {}
        while pos <= len do
            local ch = s:sub(pos, pos)
            if ch == '"' then pos = pos + 1; return table.concat(out) end
            if ch == '\\' then
                local nxt = s:sub(pos + 1, pos + 1)
                local map = {n = '\n', r = '\r', t = '\t', ['\\'] = '\\', ['"'] = '"', ['/'] = '/'}
                if not map[nxt] then return nil end
                out[#out + 1] = map[nxt]
                pos = pos + 2
            else
                out[#out + 1] = ch
                pos = pos + 1
            end
        end
        return nil
    end
    local function parse_number()
        local m = s:match('^-?%d+%.?%d*[eE]?[+-]?%d*', pos)
        if not m then return nil end
        pos = pos + #m
        return tonumber(m)
    end
    local function parse_array()
        pos = pos + 1
        local arr = {}
        skip()
        if s:sub(pos, pos) == ']' then pos = pos + 1; return arr end
        while pos <= len do
            local v, ok = parse_value()
            if not ok then return nil end
            arr[#arr + 1] = v
            skip()
            local ch = s:sub(pos, pos)
            if ch == ']' then pos = pos + 1; return arr end
            if ch ~= ',' then return nil end
            pos = pos + 1
        end
        return nil
    end
    local function parse_object()
        pos = pos + 1
        local obj = {}
        skip()
        if s:sub(pos, pos) == '}' then pos = pos + 1; return obj end
        while pos <= len do
            skip()
            if s:sub(pos, pos) ~= '"' then return nil end
            local k = parse_string()
            if not k then return nil end
            skip()
            if s:sub(pos, pos) ~= ':' then return nil end
            pos = pos + 1
            local v, ok = parse_value()
            if not ok then return nil end
            obj[k] = v
            skip()
            local ch = s:sub(pos, pos)
            if ch == '}' then pos = pos + 1; return obj end
            if ch ~= ',' then return nil end
            pos = pos + 1
        end
        return nil
    end
    parse_value = function()
        skip()
        if pos > len then return nil, false end
        local ch = s:sub(pos, pos)
        if ch == '"' then local v = parse_string(); return v, v ~= nil end
        if ch == '{' then local v = parse_object(); return v, v ~= nil end
        if ch == '[' then local v = parse_array(); return v, v ~= nil end
        if s:sub(pos, pos + 3) == 'true' then pos = pos + 4; return true, true end
        if s:sub(pos, pos + 4) == 'false' then pos = pos + 5; return false, true end
        if s:sub(pos, pos + 3) == 'null' then pos = pos + 4; return nil, true end
        if ch == '-' or ch:match('%d') then local v = parse_number(); return v, v ~= nil end
        return nil, false
    end
    local val, ok = parse_value()
    skip()
    if not ok or pos <= len then return nil end
    return val
end

--- Create a shared in-memory virtual filesystem + JSON store.
--- Multiple sessions (contexts) can attach to the same store to test stale-writer rejection.
function M.new(initial_files)
    local backing = {
        files = {},
        writes = 0,
        fail_writes = false,
    }
    if initial_files then
        for k, v in pairs(initial_files) do
            backing.files[k] = type(v) == 'table' and M.encode_json(v) or tostring(v)
        end
    end

    local function valid_json(raw)
        if type(raw) == 'string' then
            local v = M.decode_json(raw)
            if type(v) == 'table' then return v end
        end
        return nil
    end

    --- Open an independent player session bound to this in-memory backing store.
    function backing:session()
        local generation, verified = {}, {}
        local s = {}

        function s.read(p)
            local raw = backing.files[p]
            if raw == nil then raw = false end
            local val = valid_json(raw)
            if generation[p] == nil and not p:find('%.sending%-') then
                generation[p] = raw
                verified[p] = val ~= nil
            end
            val = val or valid_json(backing.files[p .. '.bak']) or {}
            return clone(val)
        end

        function s.write(p, d, encoded)
            backing.writes = backing.writes + 1
            if backing.fail_writes then return false, 'Simulated write failure' end
            local bytes = encoded or M.encode_json(d)
            if not bytes then return false, 'JSON encoding failed' end
            local raw = backing.files[p]
            if raw == nil then raw = false end
            if raw == bytes and (generation[p] == nil or generation[p] == raw) then
                generation[p] = bytes
                verified[p] = true
                return true
            end
            if generation[p] ~= nil and generation[p] ~= raw then
                return false, 'File changed in another session'
            end
            local backup_current = raw and (verified[p] or valid_json(raw) ~= nil)
            if raw and not backup_current and not valid_json(backing.files[p .. '.bak']) then
                return false, 'Invalid file and backup'
            end
            if backup_current then
                backing.files[p .. '.bak'] = raw
            end
            backing.files[p] = bytes
            generation[p] = bytes
            verified[p] = true
            return true
        end

        function s.io_open(p, mode)
            mode = mode or 'r'
            if mode:sub(1, 1) == 'w' then
                local buf = {}
                return {
                    write = function(_, ...)
                        for i = 1, select('#', ...) do buf[#buf + 1] = tostring(select(i, ...)) end
                        return true
                    end,
                    close = function()
                        if backing.fail_writes then return false end
                        backing.files[p] = table.concat(buf)
                        return true
                    end,
                }
            end
            local content = backing.files[p]
            if not content then return nil end
            return {
                read = function(_, fmt)
                    if fmt == '*a' or fmt == 'a' or fmt == nil then return content end
                    return content
                end,
                lines = function()
                    local items = {}
                    for line in (content .. '\n'):gmatch('(.-)\r?\n') do items[#items + 1] = line end
                    if items[#items] == '' then table.remove(items) end
                    local i = 0
                    return function() i = i + 1; return items[i] end
                end,
                close = function() return true end,
            }
        end

        function s.file_info(p)
            local content = backing.files[p]
            if not content then return nil end
            return {size = #content, is_file = true, is_dir = false}
        end

        function s.remove(p)
            local existed = backing.files[p] ~= nil
            backing.files[p] = nil
            return existed
        end

        return s
    end

    function backing:snapshot()
        return clone(self.files)
    end

    return backing
end

return M
