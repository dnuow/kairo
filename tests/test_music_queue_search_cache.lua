-- Use the real queue and reading matcher, with deterministic playlist events.
local function chunk(file,env)
    if setfenv then local fn=assert(loadfile(file));setfenv(fn,env);return fn end
    return assert(loadfile(file,'t',env))
end
local root='kairo-modules/system/'
local function noop() end
local hikari='\227\129\178\227\129\139\227\130\138'
local sakura='\227\129\149\227\129\143\227\130\137'
local entries,pending={},{}
for i=1,1200 do
    entries[i]={id=i,title='Other',filename='/queue/'..i..'.flac'}
end
entries[1].title=hikari
entries[2].title=hikari
entries[3].title=sakura
entries[4].title='Hikari literal'
entries[5].title='Saku literal'

local env=setmetatable({X={},mode='music',prefs={}}, {__index=_G})
local X=env.X
env.path=function(p) return p:gsub('^~~/','') end
env.gn=function(name)
    return name=='playlist-pos' and 0 or name=='playlist-count' and #entries or -1
end
env.idle=function() return false end
env.mp={get_property_native=function(name) assert(name=='playlist');return entries end}
X.query='';X.music_queue_searching=true;X.index_rev=1
X.wake=noop;X.jam_music_media=noop
X.library={titles={}}
X.queue_track_title=function(row) return X.library.titles[row.id] or row.title end
X.schedule_catalog_work=function(work,current,finish)
    local worker=coroutine.create(function()
        return work(function() coroutine.yield() end)
    end)
    local function step()
        if not current() then return end
        local ok,result=coroutine.resume(worker)
        assert(ok,result)
        if coroutine.status(worker)=='dead' then finish(result)
        else pending[#pending+1]=step end
    end
    pending[#pending+1]=step
end
local function tick()
    local task=table.remove(pending,1)
    assert(task,'missing scheduled queue work')
    task()
end
chunk(root..'library/navigation.lua',env)()
chunk(root..'library/readings.lua',env)()
local alias=assert(X.reading_alias)
local alias_calls=0
X.reading_alias=function(...)
    alias_calls=alias_calls+1
    return alias(...)
end
chunk(arg and arg[1] or root..'pages/music.lua',env)()

local function ids(rows)
    local value={}
    for i,row in ipairs(rows) do value[i]=row.id end
    return table.concat(value,',')
end
local function select(q,want)
    X.query=q
    local rows,_,_,working=X.music_queue_data()
    local steps=0
    while working do
        assert(#rows==0,'pending work must not return stale matches')
        steps=steps+1;assert(steps<300,'queue search did not finish')
        tick()
        rows,_,_,working=X.music_queue_data()
    end
    assert(ids(rows)==want,'wrong ordered stable IDs for '..q..': '..ids(rows))
end
local function playlist_event()
    -- media/music_queue.lua clears the snapshot even on same-length edits.
    X.music_queue_cache=nil
end

select('hikari','1,2,4')
assert(alias_calls==3)
select('hikar','1,2,4')
select('saku','3,5')
assert(alias_calls==3,'warm aliases must not be rebuilt across queries')
select(sakura,'3')
select('does not exist','')

entries[1],entries[3]=entries[3],entries[1]
playlist_event()
select('hikari','2,1,4')
entries[3].title=sakura
playlist_event()
select('hikari','2,4')

-- Replacing the library/profile must invalidate the normalized title even
-- with the same query, count, revision and playlist position.
X.library={titles={[2]='Profile song'}}
select('hikari','4')
X.library.titles[2]=hikari
X.index_rev=X.index_rev+1
select('hikari','2,4')

-- A replacement reading engine cannot reuse row aliases or cached results.
select('rotated','')
X.reading_alias=function(text)
    if text:find(sakura,1,true) then return 'rotated' end
    return alias(text)
end
select('rotated','3,1')

-- A different snapshot cancels pending preparation without publishing rows
-- from the retired playlist or handing hidden results to keyboard actions.
X.query='hikari'
playlist_event()
local rows,_,_,working=X.music_queue_data()
assert(working and #rows==0)
entries[2].title='Renamed'
X.library={titles={[1]='English song',[3]='English song'}}
playlist_event()
select('hikari','4')
assert(X.music_queue_cache.literal,'ASCII-only prepared search keeps prefix narrowing')
select('hikari lit','4')

-- Model a cold dictionary split across bounded reads. Two supersessions
-- must preserve bytes already parsed, never expose partial results and
-- never leave a handle open between cooperative callbacks.
local _,guard
for i=1,64 do
    local name,value=debug.getupvalue(X.draw_music,i)
    if name=='queue_view_current' then guard=value;break end
    if not name then break end
end
assert(guard,'expected the painted row generation guard')
local painted=X.music_queue_data()
X.music_queue_offset=0
assert(guard(painted,0))
env.clamp=function(n,lo,hi) return math.max(lo,math.min(hi,n)) end
local kanji='\230\161\156'
local dict=('\229\164\162'..string.rep(' unused',24000)..'\n')..kanji..' :'..sakura..'\n'
local open_count,bytes=0,0
env.io={open=function(path,mode)
    assert(path==root..'assets/readings.dat' and mode=='rb')
    open_count=open_count+1
    local handle,offset={},0
    function handle:seek(whence,to)
        assert(whence=='set')
        offset=to;return to
    end
    function handle:read(limit)
        assert(limit<=65536,'reading dictionary must consume bounded chunks')
        local data=dict:sub(offset+1,offset+limit)
        bytes=bytes+#data;offset=offset+#data
        return #data>0 and data or nil
    end
    function handle:close() open_count=open_count-1 end
    return handle
end}
X.reading_alias=alias
X.unload_readings()
X.library={titles={}}
entries[1].title=kanji
entries[2].title='Hikari literal'
entries[3].title='Other'
playlist_event()
X.query='sakura'
local cold,_,_,busy=X.music_queue_data()
assert(busy and #cold==0 and not guard(painted,0))
while X.music_queue_cache.preparing do tick() end
cold,_,_,busy=X.music_queue_data()
assert(busy and #cold==0)
tick()
assert(bytes>0 and bytes<#dict and open_count==0)

-- A different filter and same-length reorder each retire their work. A
-- stale focused row must not dispatch Enter or Delete while either waits.
X.query='hikari'
cold,_,_,busy=X.music_queue_data()
assert(busy and #cold==0)
local commands=0
env.mp.commandv=function() commands=commands+1 end
X.music_queue_focus=true;X.music_queue_selected=1;X.music_queue_selected_id=3
X.music_queue_offset=0;X.music_queue_geometry={offset=0,count=5,rows=painted}
X.music_queue_activate();X.music_queue_edit('remove')
assert(commands==0 and X.music_queue_selected_id==3)
entries[1],entries[4]=entries[4],entries[1]
playlist_event()
select('sakura','3')
X.music_queue_activate();X.music_queue_edit('remove')
assert(not guard(painted,0),'ready results must not reactivate painted targets from another query')
X.music_queue_geometry={offset=0,count=0,pending=true}
local visible,index=X.music_queue_data()
assert(X.music_queue_window(index,5,true,visible)==0 and X.music_queue_selected_id==3)
assert(commands==0 and bytes==#dict and open_count==0,
    'superseded work must reuse parsed bytes and close each file chunk')
print('Music queue search aliases, revision, profiles, stable IDs and cold slices passed')
