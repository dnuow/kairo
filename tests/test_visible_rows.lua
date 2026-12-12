list_names={}
local folder={files={},queued={}}
local server={items={},source={id='x',url='demo'}}
X={soulseek={configured=true,visible_results={},folder=folder},media_servers=server,
    ui_text=function(t)return t end,hash=function(v)return v end,
    media_server_art=function(_,v)return {cover=v.cover} end}
dofile('kairo-modules/system/pages/soulseek.lua')
dofile('kairo-modules/system/pages/servers.lua')
for i=1,50 do
    folder.files[i]={name=i..' Song.flac',filename='dir/'..i,ext='flac',size=100}
    server.items[i]={kind='audio',title='Track '..i}
end
mode='soulseek-folder'
local rows=X.soulseek_rows(20,22)
assert(not rows[19] and not rows[23] and rows[20].display=='Song')
X.soulseek_download=function(f,items) assert(f==folder and items[1]==folder.files[21]) end
rows[21].fn()
folder.queued['dir/21']=true
assert(X.soulseek_rows(21,21)[21].key=='Queued')
mode='media-server-browser'
rows=X.media_server_rows(20,22)
assert(not rows[19] and not rows[23] and rows[22].item==server.items[22])
X.media_server_enter=function(item) assert(item==server.items[20]) end
rows[20].fn()
