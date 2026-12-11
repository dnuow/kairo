-- A redraw must not rescan a playlist. Reordering with the same length,
-- changing the Library index, filtering and receiving new room state must.
local calls,changed,guest=0
local entries={{id=1,title='One',current=true},{id=2,title='Two'}}
local function noop() end
X={query='',index_rev=1}
X.queue_track_title=function(row) return row.title end
X.match=function(title) return title:find(X.query,1,true)~=nil end
X.language_text=function(_,e) return e end
X.jam_music_media=function() return guest end
prefs={language='English only'}
allowed={};stored={}
mode='music'
gn=function(key) return key=='playlist-count' and #entries or 0 end
path=function(name) return name end
read=function() return {} end
mp={observe_property=function(key,kind,fn)
    assert(key=='playlist' and kind=='none')
    changed=fn
end,register_event=noop,add_periodic_timer=noop,add_timeout=noop,
get_property_native=function(name)
    assert(name=='playlist')
    calls=calls+1
    return entries
end}
dofile('kairo-modules/system/media/music_queue.lua')
dofile('kairo-modules/system/pages/music.lua')
dofile('kairo-modules/system/pages/lists.lua')
local rows=X.music_queue_data()
assert(rows[1].title=='One' and X.music_queue_data()==rows and calls==1)
mode='playlist'
local deck=get_list()
assert(#deck==2 and get_list()==deck and calls==2)
entries={{id=2,title='Two',current=true},{id=1,title='One'}}
changed()
assert(get_list()[1].title=='Two' and X.playlist_view.title=='Two')
assert(X.music_queue_data()[1].id==2)
entries[1].title='Second'
X.index_rev=X.index_rev+1
assert(get_list()[1].title=='Second' and X.music_queue_data()[1].title=='Second')
X.query='One'
assert(#get_list()==1 and #X.music_queue_data()==1)
mode='music'
X.query=''
guest={state={queue={{id=8,place='past',title='First'},{id=9,place='current',title='Second'},
    {id=10,place='next',title='Third'},{id=11,place='unavailable',title='Missing'}}}}
local all,index,movable=X.music_queue_data()
assert(index==1 and movable==3 and all[2].current and X.music_queue_data()==all)
X.query='Third'
local filtered,current=X.music_queue_data()
assert(#filtered==1 and filtered[1].id==10 and current==1)
guest.state.queue={{id=10,place='current',title='Third'}}
local last,now=X.music_queue_data()
assert(last[1].current and now==0)
print('Queue redraws, playlist events, metadata, guest snapshots and filtering passed')
