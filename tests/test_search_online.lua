-- Active modules, including the text editor's actual forced bindings.
local root='kairo-modules/system/'
local a,b,c,d='https://a.test','https://b.test','https://c.test','https://d.test'
local initial={a,{url=b,title='B'},c,{url=a},d}
local online={history=initial,format='Automatic',metadata={}}
local keys,fail,prunes={},false,0
local function noop() end
function read(p) if p=='~~/kairo-online.json' then return online end;return {} end
function write(p,value)
    assert(p=='~~/kairo-online.json')
    if fail then return false end
    online=value;return true
end
function path(p) return p end
function gp(_,fallback) return fallback end
function clamp(n,lo,hi) return math.max(lo,math.min(hi,n)) end
toast=noop
history={{web=true,path=a,title='From playback history'}}
mp={get_property_native=function() return {} end,get_property_number=function() return 0 end,
    commandv=noop,set_property=noop,remove_key_binding=noop,add_forced_key_binding=function(k,_,fn) keys[k]=fn end}
local starts=0
X={start_selection=function(ok) if ok then starts=starts+1 end end,language_text=function(_,en) return en end,list_capacity=function() return 2 end,
    cache_prune=function() prunes=prunes+1 end,invalidate=noop,wake=noop}
X.catalog_files=function() return X.library.files end
dofile(root..'pages/media_navigation.lua')
dofile(root..'pages/decks.lua')
sel,offset=4,2
assert(#X.online_rows()==4 and X.online_rows()[1].title==history[1].title)
fail=true
assert(not X.online_remove(b) and X.online.history==initial and prunes==0)
fail=false
for i,url in ipairs({b,d,a,c}) do
    assert(X.online_remove(url))
    local rows=X.online_rows()
    assert(#rows==4-i and sel==math.max(1,#rows) and offset==math.max(0,#rows-2))
    for _,entry in ipairs(online.history) do assert((type(entry)=='table' and entry.url or entry)~=url) end
end
assert(#history==1 and #online.history==0 and prunes==4)
dofile(root..'pages/media_navigation.lua')
assert(#X.online_rows()==0)
online.history={a,b,c,d}
X.online.history=online.history
local old=X.online.history
back=noop;fail=true;X.online_clear_rows()[2].fn();assert(X.online.history==old)
fail=false;X.online_clear_rows()[2].fn();assert(#X.online_rows()==0 and #history==1)

do
    local url='https://www.youtube.com/watch?v=FavoriteCase'
    local jpg='cache/stream-art-abcdef.jpg'
    local file_ready=false
    local requests={}
    local original_paths=X.favorite_paths
    local remove,rename=os.remove,os.rename
    X.library={favorites={[url]=true},favorite_metadata={[url]={title='watch?v=FavoriteCase'}}}
    X.favorite_paths=function() return {url} end
    X.key=function(p) return p:lower() end
    X.hash=function(p) assert(p==url or p==a);return p==url and 'abcdef' or '2222' end
    X.cache_dir='cache';X.info_cache={};X.cache_touch=noop
    X.cached_info=function(p) if file_ready and p==jpg then return {size=160} end end
    prefs={thumbnails='yes'}
    utils={getpid=function() return 42 end,join_path=function(a,b) return a..'/'..b end,
        file_info=function(p) if p==jpg..'.42.part' then return {size=160} end end,
        parse_json=function() return {title='Resolved track',thumbnail='https://image.test/art.jpg',vcodec='none'} end}
    mp.command_native_async=function(spec,fn) requests[#requests+1]={spec=spec,finish=fn} end
    os.remove=noop
    os.rename=function(from,to) assert(from==jpg..'.42.part' and to==jpg);file_ready=true;return true end
    X.library.favorite_metadata[url].title='Saved favorite title'
    assert(X.favorites_rows()[1].title=='Saved favorite title','URL key must preserve case on Windows')
    X.library.favorite_metadata[url].title='watch?v=FavoriteCase'
    assert(X.favorites_rows()[1].title=='www.youtube.com','URL fragment leaked into Favorites title')
    history[2]={path=url,title='Known playback title'}
    assert(X.favorites_rows()[1].title=='Known playback title')
    history[2]=nil
    assert(X.online_art_keys().abcdef,'favorite alone must retain its artwork')
    X.online_display(url,nil,true)
    X.online_display(url,nil,true)
    assert(#requests==1 and requests[1].spec.args[#requests[1].spec.args]==url)
    requests[1].finish(true,{status=0,stdout='fixture response'})
    assert(#requests==2 and requests[2].spec.args[#requests[2].spec.args]=='https://image.test/art.jpg')
    requests[2].finish(true,{status=0})
    local title,art=X.online_display(url,nil,true)
    assert(title=='Resolved track' and art.path==jpg and art.preview_shape=='music-cover')
    assert(X.favorites_rows()[1].title=='Resolved track' and #requests==2 and online.metadata[url].cached_art)
    X.query='resolved track';assert(#X.favorites_rows()==1);X.query='missing';assert(#X.favorites_rows()==0);X.query=nil
    local old_gp,old_hash=gp,X.hash
    local playing='https://soundcloud.com/artist/playlist-child'
    gp=function(k,v) return k=='path' and 'ytdl://'..playing or old_gp(k,v) end
    X.hash=function(p) return p==playing and 'abcdef' or old_hash(p) end
    file_ready=false
    X.online_display(playing,nil,true)
    assert(#requests==3,'A playing playlist child needs artwork without a history entry')
    requests[3].finish(true,{status=0,stdout='fixture response'})
    requests[4].finish(true,{status=0})
    local _,playing_art=X.online_display(playing,nil,true)
    assert(playing_art and playing_art.path==jpg and X.online.metadata[playing].cached_art)
    gp,X.hash=old_gp,old_hash
    requests[3],requests[4]=nil,nil
    local bookmark='ytdl://'..url
    local saved_bookmarks={[bookmark]={{name='Saved moment',time=42}}}
    local old_read,old_write=read,write
    read=function(p) if p=='~~/kairo-bookmarks.json' then return saved_bookmarks end;return old_read(p) end
    write=function(p,value)
        if p=='~~/kairo-bookmarks.json' then return not fail end
        return old_write(p,value)
    end
    idle=function() return true end
    dofile(root..'media/bookmarks.lua')
    X.library.favorites[url]=nil
    assert(X.online_art_keys().abcdef,'an old wrapped bookmark must retain its stream artwork')
    local mark=X.bookmark_rows()[1]
    assert(mark.name=='Saved moment' and mark.time==42 and mark.title=='Resolved track' and mark.stream_url==url)
    online.metadata[url]=nil;file_ready=false
    X.online_display(mark.stream_url,mark.title,true)
    assert(#requests==3 and requests[3].spec.args[#requests[3].spec.args]==url,'bookmark alone must allow a fetch')
    requests[3].finish(true,{status=0,stdout='fixture response'})
    requests[4].finish(true,{status=0})
    fail=true
    assert(not X.bookmark_modify(bookmark,1,nil,nil,true) and X.online_art_keys().abcdef)
    fail=false
    assert(X.bookmark_modify(bookmark,1,nil,nil,true))
    assert(not X.online_art_keys().abcdef and not online.metadata[url],'last reference must release cached metadata')
    read,write=old_read,old_write
    os.remove,os.rename=remove,rename
    X.favorite_paths=original_paths
end

do
    local url='https://personal-records.bandcamp.com/track/vii'
    local cover='https://f4.bcbits.com/img/a3918593338_5.jpg'
    local checks,new_image={},cover
    local old_gp,old_async,old_parse=gp,mp.command_native_async,utils.parse_json
    gp=function(name,default) return name=='path' and 'ytdl://'..url or default end
    utils.parse_json=function() return {title='VII',thumbnail=new_image,vcodec='none'} end
    mp.command_native_async=function(spec,fn) checks[#checks+1]={spec=spec,finish=fn} end
    prefs.thumbnails='no'
    X.online.metadata[url]={cached_art=true}
    assert(not X.online_presence_artwork('ytdl://'..url))
    assert(not X.online_presence_artwork(url) and #checks==1,'Active cover lookups must coalesce')
    checks[1].finish(true,{status=0,stdout='fixture response'})
    assert(X.online_presence_artwork(url)==cover and #checks==1,'Rich Presence should use the public source cover without a file upload')
    X.online.metadata[url]=nil
    new_image=cover..'?token=private'
    X.online_presence_artwork(url)
    checks[2].finish(true,{status=0,stdout='fixture response'})
    assert(not X.online_presence_artwork(url) and #checks==2,'Untrusted cover URLs must stay out of Rich Presence')
    assert(not X.online_presence_artwork('https://bandcamp.com.example.org/track/vii') and #checks==2)
    gp,mp.command_native_async,utils.parse_json=old_gp,old_async,old_parse
end

local commands={}
local version='mpv 0.42.0'
gp=function(key,fallback) return key=='mpv-version' and version or fallback end
mp.set_property=function(key) assert(key~='ytdl-format','online format leaked to the whole player') end
mp.commandv=function(...)
    commands[#commands+1]={...}
    return true
end
update_current=noop;save_history=noop;X.online_display=noop
local twitch='https://www.twitch.tv/sample'
X.online.format='Audio only'
assert(X.online_load(twitch,true))
assert(commands[#commands][3]=='append' and commands[#commands][5]=='ytdl-format=bestaudio/best,vid=no')
X.online.format='Up to 720p'
assert(X.online_load(twitch,true))
local select_format=commands[#commands][5]
assert(select_format=='ytdl-format=best[height<=?720]/bestvideo[height<=?720]+bestaudio/bestvideo[height<=?720]')
X.online.format='Automatic'
assert(X.online_load('https://twitch.tv.example/audio',true))
assert(#commands[#commands]==3)
assert(starts==0,'Adding URLs must not resume playback')
assert(X.online_load('https://clips.twitch.tv/sample',false))
assert(starts==1,'Opening a URL should play immediately')
assert(commands[#commands][3]=='replace' and commands[#commands][5]=='ytdl-format=best/bestvideo+bestaudio/bestvideo')
version='mpv 0.37.0'
assert(X.online_load(twitch,true))
assert(#commands[#commands]==4 and commands[#commands][4]:match('^ytdl%-format=best/'))

dofile(root..'pages/settings.lua')
allowed,stored={},{}
dofile(root..'pages/lists.lua')
mode='global-search';prefs={language='English only'}
X.library={files={},favorite_metadata={}}
X.visit_search_records=function() end
local favorite_paths=X.favorite_paths
X.favorite_paths=function() return {} end
X.search_text_key=function(v) return v:lower() end
X.sort_catalog_rows=function(rows,cmp) table.sort(rows,cmp);return rows end
X.ui_text=function(v) return v end
X.key=function(p) return p end
X.open_library=noop;X.bookmark_open=noop
cats={};history={{title='abcd',path='/1'},{title='abc',path='/2'}}
assert(#X.global_search_rows()==6)
X.inline_search_begin(true)
for letter in ('abcd'):gmatch('.') do keys[letter]() end
assert(X.global_query=='abcd' and #X.global_results==1)
keys['Ctrl+z']()
assert(X.inline_setting.text=='abc' and X.global_query=='abc' and #X.global_results==2)
keys['Ctrl+y']()
assert(X.inline_setting.text=='abcd' and #X.global_results==1)
X.settings_clear_text()
assert(X.global_query=='' and #X.global_search_rows()==6)
keys['Ctrl+z']()
assert(X.global_query=='abcd' and #X.global_search_rows()==1)
keys.DOWN()
assert(not X.inline_setting and sel==1 and input_mode=='keyboard')
X.global_search_prompt();keys.TAB()
assert(not X.inline_setting and X.global_query=='abcd')
-- The indexed fast path keeps original filenames and still includes favorites
-- outside the catalog (for example, online streams).
X.library.files={'/Media/Title.mp4','/not-a-favorite.mp4'}
X.library.favorites={['/media/title.mp4']=true,['https://example.org/stream']=true}
X.library.favorite_paths={['/media/title.mp4']='/media/title.mp4'}
X.records_source=X.library.files
X.records_rev=0
X.records_by_key={['/media/title.mp4']={path='/Media/Title.mp4'}}
local favorites=favorite_paths()
assert(#favorites==2 and favorites[1]=='/Media/Title.mp4' and favorites[2]=='https://example.org/stream')

-- Cross two retention passes before encountering the best hit.
local records={}
for i=1,2200 do
    local title=string.format('Signal %04d',i)
    records[i]={title=title,hay=title,key=tostring(i),path='/'..i}
end
records[2201]={title='Signal',hay='Signal',key='exact',path='/exact'}
X.library.files=records
X.visit_search_records=function(visit)
    for _,rec in ipairs(records) do visit(rec.path,rec.key,rec.title,rec.kind,rec.artist,rec.album,rec.hay:lower()) end
end
X.schedule_catalog_work=function(work,valid,done)
    assert(valid())
    done(work(noop))
end
X.global_query='signal'
X.global_search_build(X.global_query)
assert(#X.global_results==1000)
assert(X.global_results[1].title=='Signal')
assert(X.global_results[1000].title=='Signal 0999')
-- Authenticated server favorites must retain the sanitized server metadata.
do
    mode='favorite-actions'
    local uri='kairo-media://Source_A7/Item_aZ9'
    local signed='https://media.example/stream?token=synthetic-secret'
    local current=uri
    local safe={title='Server track',artist='Server artist',album='Server album',kind='audio'}
    X.library={favorites={},favorite_paths={},favorite_metadata={}}
    X.key=function(p) return p end
    X.save_library=function() return true end
    X.media_server_metadata=function(p) return p==uri and safe or nil end
    X.tags=function() return {title='Indexed track'} end
    X.media_kind=function() return 'Music' end
    X.music_tags=function() return {title=signed,artist=signed,album=signed} end
    absolute=function(p) return p end
    idle=function() return false end
    gp=function(key,fallback) return key=='path' and current or key=='media-title' and signed or fallback end
    for _,kind in ipairs({'audio','video'}) do
        safe.kind=kind;X.audio_only=kind=='audio'
        assert(X.favorite(uri))
        local meta=X.favorite_saved_metadata(uri)
        assert(meta.title==safe.title and meta.artist==safe.artist and meta.album==safe.album,
            'Embedded stream URLs must not replace sanitized server favorite metadata')
        assert(meta.kind==(kind=='audio' and 'music' or 'video'))
        assert(X.library.favorite_paths[uri]==uri and X.is_favorite(uri),
            'Server favorite paths must preserve the exact opaque identifier')
        assert(X.favorite(uri) and not X.library.favorite_metadata[uri])
    end
    X.save_library=function() return false end
    assert(not X.favorite(uri) and not X.library.favorite_paths[uri],
        'A failed server favorite save must roll back its path and metadata')
    X.save_library=function() return true end
    current='/fixture/local.flac';X.audio_only=true
    X.music_tags=function() return {title='Embedded track',artist='Embedded artist',album='Embedded album'} end
    assert(X.favorite(current))
    local meta=X.favorite_saved_metadata(current)
    assert(meta.title=='Embedded track' and meta.artist=='Embedded artist' and meta.album=='Embedded album',
        'Local favorites must retain their existing embedded-tag behavior')
end
print('Recent stream persistence/rollback, safe server favorites, live search editing and capped ranking passed')
