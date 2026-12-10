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
print('Library artwork lookup checks passed')
