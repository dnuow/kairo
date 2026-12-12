local now,stats,lists,hashes=0,0,0,0
local files,entries={},{}
local modules='kairo-modules/system/media/'
X={library={artwork={},media={}},thumb_paths={},cache_dir='/cache',failed={},thumb_state={},info_cache={},
   key=function(p) return p end,
   dirname=function(p) return p:match('^(.*)/[^/]+$') or '' end,
   media_kind=function() return 'Music' end,
   cached_info=function(p) stats=stats+1;return files[p] end,
   hash=function(key) hashes=hashes+1;return key end,
   thumb_dims=function() return 320,320 end}
prefs={library_covers='yes',thumbnail_position=20}
mp={get_time=function() return now end}
utils={join_path=function(dir,name) return dir..'/'..name end,
       readdir=function(dir) lists=lists+1;return entries[dir] end}
path=function(p) return p end
read=function() return {} end
dofile(modules..'artwork.lua')
dofile(modules..'preview_cache.lua')
local function track(i)
    return {path='/music/record/'..i..'.flac',preview_shape='music-cover'}
end
local cover='/music/record/cover.jpg'
files[cover]={size=999,mtime=4}
entries['/music/record']={'cover.jpg','song.flac'}
for i=1,1000 do assert(X.cover_source(track(i))==cover) end
assert(lists==1 and stats==1,'Folder art should be located once per directory')
for i=1,1000 do assert(X.cover_source(track(i))==cover) end
assert(lists==1 and stats==1)
now=14
assert(X.cover_source(track(1001))==cover)
files[cover]=nil;entries['/music/record']={'song.flac'}
now=16
assert(not X.cover_source(track(1001)),'A recently visited track must respect the directory expiry')
for i=1,1000 do assert(not X.cover_source(track(i))) end
assert(lists==2 and stats==1,'No parent probes for a missing music cover')
files['/music/cover.jpg']={size=123,mtime=4}
assert(not X.cover_source(track(1002)),'Parent artwork must not leak into an unrelated album')
assert(X.cover_source({path='/music/record/CD 1/2.flac',preview_shape='music-cover'})==nil)
files['/music/cover.jpg']=nil
entries['/music/record']={'cover.jpg','2.png'}
files[cover]={size=123,mtime=4};files['/music/record/2.png']={size=777,mtime=4}
X.cover_cache={}
assert(X.cover_source(track(2))=='/music/record/2.png')
for i=1,4 do
    local p=track(i).path
    files[p]={size=10,mtime=20}
    X.library.media[p]={has_art=false,fingerprint='10:20:flac-v1'}
end
local shared=X.thumb_path(track(1))
assert(shared==X.thumb_path(track(3)) and hashes==1)
assert(shared~=X.thumb_path(track(2)),'Sidecar must win over shared artwork')
local tags=X.library.media[track(4).path]
tags.has_art=true
assert(shared~=X.thumb_path(track(4)),'Embedded artwork must stay track-specific')
tags.has_art=false;tags.fingerprint='10:19:flac-v1'
assert(shared~=X.thumb_path(track(4)),'Stale scan must not suppress extraction')
files[cover].mtime=5
assert(shared~=X.thumb_path(track(1)),'The shared key must change with the image')
local calls={}
X.thumbnail_process=function(item) calls[#calls+1]=item.path end
X.make_thumb(track(1),X.thumb_path(track(1)))
assert(#calls==1 and calls[1]==cover)
X.busy=false;X.thumb_job=nil
X.make_thumb(track(4),X.thumb_path(track(4)))
assert(#calls==2 and calls[2]==track(4).path)
clamp=function(v,lo,hi) return math.max(lo,math.min(hi,v)) end
X.cache_size=499*1048576;X.last_cache_check=0;now=123
X.cache_measure=function() error('Under-budget cache should not be rescanned every minute') end
X.cache_prune()
print('Thumbnail reuse, invalidation, extraction and pruning checks passed')
