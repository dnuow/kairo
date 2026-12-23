local root='kairo-modules/system/pages/'
local tags={title='First; Second',album='Side A; Side B',track=2,disc=1,
    artist='A; B;AC/DC',composer='; 甲 ; ;乙; ',genre='Electronic;Art Pop;Indietronica;Shibuya-Kei'}
X={jam_music_media=function() end}
function gp(_,default) return default end
dofile(root..'music.lua')
dofile(root..'appearance_music_details.lua')
X.music_tags=function() return tags end
local rows=X.music_details_rows()
assert(rows[1].sub==tags.title and rows[3].sub==tags.album)
assert(rows[2].sub=='A, B, AC/DC' and rows[8].sub=='甲, 乙')
assert(rows[5].sub=='2' and rows[6].sub=='1')
assert(rows[7].sub=='Electronic, Art Pop, Indietronica, Shibuya-Kei')
assert(tags.artist=='A; B;AC/DC' and tags.genre=='Electronic;Art Pop;Indietronica;Shibuya-Kei')
tags.artist=nil;tags.albumartist='A;B';tags.genre=' ; ; '
rows=X.music_details_rows()
assert(rows[2].sub=='A, B' and rows[7].sub=='—')
tags.artist='A;B'
X.jam_music_media=function() return {},tags end
rows=X.music_details_rows()
assert(#rows==4 and rows[2].sub=='A, B' and tags.artist=='A;B')
tags.artist='';tags.album='  '
rows=X.music_details_rows()
assert(rows[1].sub=='First; Second' and rows[2].sub=='—' and rows[3].sub=='—')
assert(tags.artist=='' and tags.album=='  ')
print('Music list tags use readable separators without changing stored metadata')
