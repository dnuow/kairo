-- The peer receives only the paths authorized for its current role.
local src=assert(io.open('kairo-modules/system/media/sharing.lua','rb'))
local code=src:read('*a');src:close()
local function noop() end
local function same(p) return p end
local room,fail,defer,pending,saved
local env=setmetatable({mode='sharing-files',list_names={},path=same,absolute=same,
    prefs={},toast=noop,read=function() return {} end,
    write=function(_,opts) if fail then return false end;saved=opts;return true end,
    set_mode=noop,
    mp={get_time=function() return 0 end,add_timeout=noop,command_native_async=noop,
        add_periodic_timer=function() return {kill=noop} end},
    utils={format_json=function() return '{}' end,getpid=function() return 5 end},
    io={open=function() return {write=function() return true end,close=function() return true end} end},
    os={remove=noop,rename=function() return true end,time=function() return 1 end},
    X={key=same,basename=same,jam_room=function() return room end,
       index_records=function(cb) if defer then pending=cb else cb() end end,
       library={media={a={album='One'},c={album='Two'},d={album='Two'}},overrides={b={album='One'}}},
       library_album_for_track=function(p)
           local first=p=='a' or p=='b' or p=='unrelated'
           return {members=first and {'a','b','a','unrelated','https://remote'} or {'c','d'}}
       end}},{__index=_G})
local follow,get_out=assert(load(code..'\nreturn follow,function() return outgoing end','sharing','t',env))()
local X=env.X
local function make(role)
    room={role=role,path='a',state={track={id=1}},share_key='test',url='http://test/key',transport={stem=role}}
    X.share_room_started(room)
end
local function choose(title)
    for _,row in ipairs(X.sharing_rows()) do if row.title==title then row.fn();return end end
    error('Missing row '..title)
end
make('host')
assert(not room.sharing,'No sharing before explicit consent')
X.share_room(room)
local s=room.sharing
fail=true;choose('Always share my albums');fail=nil
assert(not saved and not s.config.paths,'Failed settings write must not publish')
choose('Always allow track downloads')
assert(#s.config.paths==1)
choose('Always share my albums')
assert(saved.host_albums and not saved.host_music and not saved.guest_albums)
assert(table.concat(s.config.paths)== 'ab','Tagged peers only, without duplicates')
local batch=s.config.paths
room.path='b';room.state.track.id=2;follow(s)
assert(s.config.paths==batch,'Changing tracks must preserve live download IDs')
s.current=2
choose('Share this track');follow(s)
assert(table.concat(s.config.paths)=='b')
choose('Share this track');follow(s)
assert(not s.config.paths,'A manual revoke must stick')
room.path='unrelated';room.state.track.id=3;follow(s)
assert(table.concat(s.config.paths)=='unrelated','No automatic folder-wide sharing')
defer=true
room.path='c';room.state.track.id=4;follow(s)
assert(not s.config.paths and pending,'Revoke previous album before waiting for an index')
local stale=pending
room.path='a';room.state.track.id=5;follow(s)
stale();assert(not s.config.paths)
choose('Stop sharing');pending();follow(s)
assert(not s.config.paths and not saved.host_albums,'Stop must cancel pending consent')
defer=false
choose('Always share my albums')
make('host');follow(room.sharing)
assert(table.concat(room.sharing.config.paths)=='ab','Next host session must inherit opt-in')
make('guest');X.share_room(room)
local calls=0
local function ready() calls=calls+1 end
X.prepare_jam_original('a',room,ready)
assert(calls==1 and not get_out(),'Host consent must not grant guest permissions')
choose('Always share my albums')
defer=true
X.prepare_jam_original('a',room,ready)
choose('Always share my albums')
choose('Always share my albums')
pending()
assert(not get_out() and calls==2,'Revoked scans cannot publish even after a new opt-in')
defer=false
X.prepare_jam_original('a',room,ready)
assert(table.concat(get_out().config.paths)=='ab' and saved.guest_albums)
X.prepare_jam_original('b',room,ready)
assert(#get_out().config.paths==2)
choose('Share songs I add')
assert(not get_out() and not saved.guest_albums and saved.guest_music)
X.prepare_jam_original('a',room,ready)
assert(table.concat(get_out().config.paths)=='a')
print('Automatic album consent, roles, revocation, stale scans and membership passed')
