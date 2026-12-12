local env=setmetatable({X={},path=function(s) return s:sub(4) end},{__index=_G})
assert(loadfile('kairo-modules/system/library/readings.lua','t',env))()
local X=env.X
for _,pair in ipairs({
    {'椎名林檎','shiina ringo'},{'林檎の唄','ringo no uta'},{'リンゴ','ringo'},
    {'りんご','ringo'},{'林檎','りんご'},{'リンゴ','りんご'},{'東京事変','tokyo jihen'},
    {'初音ミク','hatsune miku'},{'米津玄師','yonezu kenshi'},{'がっこう','gakkou'},
    {'シーナ','shiina'},{'宇多田ヒカル','utada hikaru'},{'藤井風','fujii kaze'}
}) do
    local record={}
    for i=1,2 do assert(X.reading_matches(pair[1],X.reading_query(pair[2]),record),pair[2]) end
end
assert(not X.reading_matches('椎名林檎','ringo missing'))
assert(not X.reading_matches('abc','ringo'))
print('Offline Japanese search checks passed')
