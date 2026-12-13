local cover='/media/cover.jpg'
local specific='/media/Second.jpg'
local files={[cover]=true,[specific]=true}
prefs={library_covers='yes'}
X={library={artwork={}},cover_cache={},
    key=function(path) return path end,
    cached_info=function(path) return files[path] and {} end,
    dirname=function(path) return path:match('^(.*)/[^/]+$') or '' end,
    media_kind=function(path) return path:match('%.flac$') and 'Music' or 'Movies' end,
    metadata=function() return 'Collection',nil,1 end,
    tags=function() return {artist='Artist',album='Album'} end}
mp={get_time=function() return 1 end}
utils={join_path=function(x,y) return x..'/'..y end,readdir=function() return {'cover.jpg','Second.jpg'} end}
dofile('kairo-modules/system/media/artwork.lua')
local first='/media/First.mp4'
assert(X.cover_source({path=first})==cover)
assert(X.cover_source({path=first,library_preview=true})==nil,'Individual video reused a cached folder image')
assert(X.cover_source({path='/media/Second.mp4',library_preview=true})==specific,'Exact sidecar should be retained')
assert(X.cover_source({path=first,art_key='series:Collection',library_preview=true})==cover,'Collection artwork should stay shared')
assert(X.cover_source({path='/media/Song.flac',library_preview=true})==cover,'Album artwork should stay shared')
X.library.artwork[first]=cover
X.reset_cover_lookup()
assert(X.cover_source({path=first,library_preview=true})==cover,'Explicit per-file artwork should take priority')
assert(X.cover_source({path=first,strict_cover=true})==cover,'Strict lookup must retain explicit artwork')
assert(X.cover_source({path='/media/Second.mp4',strict_cover=true})==specific,'Strict lookup must retain exact sidecars')
assert(X.cover_source({path='/media/Song.flac',strict_cover=true})==cover,'Strict lookup must retain named album covers')
X.library.artwork={};files[cover]=nil;files[specific]=nil
local avatar='/media/discord-avatar.png';files[avatar]=true
utils.readdir=function() return {'discord-avatar.png'} end
X.reset_cover_lookup()
assert(X.cover_source({path=first})==avatar,'Ordinary local artwork lookup behavior should stay unchanged')
assert(X.cover_source({path=first,strict_cover=true})==nil,'Strict lookup must not reuse arbitrary cached folder images')
assert(not X.cover_source({path='/media/Song.flac'}))
assert(not X.cover_source({path=first,preview_shape='music-cover'}))
-- Unrelated manual artwork must not force a blocking directory walk.
mode='library'
mp.register_script_message=function() end
mp.get_script_name=function() return 'art-test' end
mp.commandv=function() end
mp.add_timeout=function() return {kill=function() end} end
path=function(value) return value end
X.library.artwork={['album:custom']=avatar}
utils.readdir=function() error('Synchronous directory read') end
dofile('kairo-modules/system/media/artwork.lua')
X.reset_cover_lookup()
local custom={path='/media/manual.flac',art_key='album:custom',preview_shape='library-square'}
assert(not X.wait_album(custom) and X.cover_source(custom)==avatar)
assert(X.wait_album({path='/media/other.flac',art_key='album:other',preview_shape='library-square'}))
assert(#X.album_pending==1)
print('Library artwork lookup checks passed')
