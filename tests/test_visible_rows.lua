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

mode='soulseek'
X.soulseek.visible_results[1]={title='Disc',username='Peer',files={1,2},formats={MP3=true,FLAC=true}}
assert(X.soulseek_rows(1,1)[1].codec=='FLAC / MP3')
assert(X.soulseek_rows(1,1)[1].codec=='FLAC / MP3')
mode='soulseek-transfer'
local files={}
for i=1,4000 do
    files[i]={name='Track '..i,remote='file'..i,phase='active',bytes=2,size=4}
end
files[3002].size=0
X.soulseek.transfer={id='batch'}
X.soulseek.download_status={batch={files=files}}
local calls=0
X.soulseek_transfer_options=function()
    calls=calls+1
    return {}
end
assert(#X.soulseek_items()==4000)
rows=X.soulseek_rows(3001,3012)
assert(calls==12 and not rows[3000] and not rows[3013])
assert(rows[3001].progress==.5 and rows[3002].progress==nil)
mode='soulseek-downloads'
X.soulseek_downloads=function() return files end
local opened
X.soulseek_open_transfer=function(job) opened=job end
rows=X.soulseek_rows(120,120)
rows[120].fn()
assert(opened==files[120] and not rows[119] and not rows[121])
