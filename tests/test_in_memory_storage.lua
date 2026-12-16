-- Regression tests for desktop KAIRO's shared Lua in-memory storage layer.
-- Run with: lua tests/test_in_memory_storage.lua  OR  luajit tests/test_in_memory_storage.lua
local mem = dofile('tests/in_memory_storage.lua')

local checks = 0
local function check(cond, msg)
    checks = checks + 1
    assert(cond, msg)
end

-- 1. Corrupted primary recovers from .bak and commits cleanly
do
    local store = mem.new({
        ['/cfg/state.json'] = '{broken',
        ['/cfg/state.json.bak'] = '{"value":1}',
    })
    local s = store:session()
    local loaded = s.read('/cfg/state.json')
    check(loaded.value == 1, 'Should recover value=1 from .bak')
    local ok = s.write('/cfg/state.json', {value = 2})
    check(ok == true, 'Write after .bak recovery should succeed')
    check(s.read('/cfg/state.json').value == 2, 'Reloaded value should be 2')
end

-- 2. Stale writer rejection across two concurrent sessions
do
    local store = mem.new({['/cfg/state.json'] = {value = 10}})
    local s1 = store:session()
    local s2 = store:session()
    check(s1.read('/cfg/state.json').value == 10, 's1 sees 10')
    check(s2.read('/cfg/state.json').value == 10, 's2 sees 10')
    check(s1.write('/cfg/state.json', {value = 20}) == true, 's1 commits 20')
    local ok, reason = s2.write('/cfg/state.json', {value = 99})
    check(ok == false and reason == 'File changed in another session', 's2 stale write must be rejected')
    check(s1.read('/cfg/state.json').value == 20, 'Primary remains 20')
    check(mem.decode_json(store.files['/cfg/state.json.bak']).value == 10, 'Backup keeps previous valid generation 10')
end

-- 3. Virtual io.open (read/write/lines) + file_info + remove + simulated write failure
do
    local store = mem.new()
    local s = store:session()
    local wf = assert(s.io_open('/mem/list.m3u', 'w'))
    wf:write('#EXTM3U\n', '/music/01.flac\n', '/music/02.flac\n')
    check(wf:close() == true, 'Virtual write close succeeds')
    check(s.file_info('/mem/list.m3u').size > 20, 'file_info reports byte size')

    local rf = assert(s.io_open('/mem/list.m3u', 'r'))
    local lines = {}
    for line in rf:lines() do lines[#lines + 1] = line end
    rf:close()
    check(#lines == 3 and lines[2] == '/music/01.flac', 'Virtual lines() reads all lines')

    store.fail_writes = true
    local ok = s.write('/mem/fail.json', {a = 1})
    check(ok == false, 'Simulated write failure returns false')
    check(s.remove('/mem/list.m3u') == true and s.file_info('/mem/list.m3u') == nil, 'remove deletes virtual file')
end

print('PASS: test_in_memory_storage.lua (' .. checks .. ' checks)')
