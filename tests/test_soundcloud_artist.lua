X={}
local url,metadata
gp=function(key) assert(key=='path');return url end
mp={get_time=function() return 1 end, get_property_native=function(key)
    assert(key=='metadata')
    return metadata
end}
dofile('kairo-modules/system/pages/music.lua')
local function artist(path,credit,profile)
    url=path
    metadata={ARTIST=credit,Uploader=profile}
    X.music_tag_cache=nil
    return X.music_tags().artist
end
local track='https://soundcloud.com/profile/song'
assert(artist(track,nil,'さめ')=='さめ')
assert(artist(track,'Artist','Label')=='Artist')
assert(artist('https://on.soundcloud.com/a','  ','Profile')=='Profile')
assert(artist(track,nil,' ')==nil)
assert(artist('https://notsoundcloud.com/a',nil,'Other')==nil)
assert(artist('/music/song.flac',nil,'Other')==nil)
