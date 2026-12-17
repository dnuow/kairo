-- Exercise the registered Music bindings against mpv-style stable playlist IDs.
local keys,entries,commands={},{},{}
local function noop() end
for i=1,60 do
    entries[i]={id=100+i,current=i==40,title=(i==2 or i>=40 and i<=50) and 'hit' or 'other'}
end
mode='music';prefs={};allowed={};stored={};list_names={}
function clamp(v,a,b) return math.min(b,math.max(a,v)) end
function idle() return false end
function gn(name) return name=='playlist-count' and #entries or name=='playlist-pos' and 39 or -1 end
function gb() return false end
toast=noop
mp={add_key_binding=function(_,name,fn) keys[name]=fn end,add_forced_key_binding=noop,
    register_script_message=noop,observe_property=noop,register_event=noop,add_periodic_timer=noop,add_timeout=noop,get_time=function() return 1 end,
    get_property_native=function() return entries end,
    commandv=function(cmd,index) commands[#commands+1]=cmd..':'..index;return true end}
X={query='hit',music_queue_searching=true,wake=noop,sound=noop,jam_music_media=noop,
    queue_track_title=function(row) return row.title end,language_text=function(_,e) return e end}
local root='kairo-modules/system/'
dofile(root..'pages/music.lua')
dofile(root..'input/navigation.lua')
dofile(root..'input/bindings.lua')
X.music_geometry=function() return {} end
X.start_selection=function(ok) return ok end
local function paint()
    local rows,index=X.music_queue_data()
    local off=X.music_queue_window(index,5,true,rows)
    X.music_queue_offset=off
    X.music_queue_geometry={count=5,offset=off,total=#rows}
end
paint()
assert(#X.music_queue_data()==12)
keys.panel()
paint()
local remove=keys['history-remove-item']
remove()
keys.enter()
assert(#commands==0,'Current match must not delete or play another entry: '..table.concat(commands,','))
assert(X.music_queue_selected==2)
keys.down()
paint()
keys.enter()
assert(commands[1]=='playlist-play-index:40')
paint()
remove()
assert(commands[2]=='playlist-remove:40')
-- Same-length reorder, duplicate labels. Do not use the replacement slot.
entries[41],entries[48]=entries[48],entries[41]
X.music_queue_cache=nil
remove();keys.enter()
assert(#commands==2)
paint()
assert(X.music_queue_selected==10 and X.music_queue_offset==5)
keys.enter()
assert(commands[3]=='playlist-play-index:47')
X.music_queue_offset=0
paint()
remove();keys.enter()
assert(#commands==3,'Scrolled-out focus must be inert')
keys.panel();keys.panel();paint()
assert(X.music_queue_selected==2 and X.music_queue_offset==0)
X.query='missing'
keys.enter();remove();paint()
assert(#commands==3 and not X.music_queue_selected)
X.query='other'
paint()
assert(X.music_queue_selected==1)
X.music_cover_zoom=true
keys.enter();remove()
assert(#commands==3)
X.music_cover_zoom=nil
X.music_queue_geometry.count=0
keys.enter();remove()
assert(#commands==3)
print('Filtered queue focus passed')
