-- Exercise identification without a drive or sending any requests.
local function noop() end
local env=setmetatable({X={wake=noop},prefs={thumbnails='no'},package={config=string.char(92)},
    require=function(name) assert(name=='ffi');return {cdef=noop} end,
    mp={add_hook=noop,register_event=noop}},{__index=_G})
local file='kairo-modules/system/media/audio_cd.lua'
if setfenv then local fn=assert(loadfile(file));setfenv(fn,env);fn()
else assert(loadfile(file,'t',env))() end
local function up(fn,key)
    for i=1,80 do
        local name,value=debug.getupvalue(fn,i)
        if name==key then return value end
    end
    error(key)
end
local scan=up(env.X.open_audio_cd,'scan')
local lookup=up(up(scan,'identify_disc'),'lookup')
local match=up(lookup,'match_disc')
local apply=up(lookup,'apply_tags')
local disc={id='disc',toc='layout',{len=75*937},{len=75*681},{len=75*544}}
local tracks={{title='First',length=937050},{title='Second',length=680990},{title='Third',length=544010}}
local release={title='Album',artist='Artist',media={{tracks=tracks}}}
local data={releases={release}}
local info,source=match(disc,data)
assert(source=='Track timings')
assert(apply(disc,info) and disc[2].title=='Second' and disc[1].artist=='Artist')
assert(not apply({toc='other'},info))
data.releases[2]={title='Unrelated album',media={{tracks=tracks}}}
assert(not match(disc,data),'ambiguous timings')
data.releases[2]=nil
tracks[1].length=943000
assert(not match(disc,data),'different track length')
release.media[1].discs={{id='disc'}}
info,source=match(disc,data)
assert(source=='Disc ID' and info.album=='Album')
assert(not match(disc,{releases={}}))
print('CD metadata, cache identity and ambiguous results OK')

-- Older cache entries may have a disc ID instead of a release UUID.
local group='12345678-1234-1234-1234-123456789abc'
local pressing='23456789-1234-1234-1234-123456789abc'
local fetch=up(apply,'fetch_cover')
local find=up(fetch,'cover_group')
local function result(id,artist)
    return {id=id,title='Kénôse',['artist-credit']={{name=artist or 'Deathspell Omega'}}}
end
local results={['release-groups']={result(group)}}
assert(find(results,'Deathspell Omega','Kénôse')==group)
assert(not find(results,'Other','Kénôse'))
assert(not find(results,'Deathspell Omega','Different album'))
assert(not find({['release-groups']={result(group),result(pressing)}},'Deathspell Omega','Kénôse'))
local pending,timers,stored={},{}
env.prefs.thumbnails='yes'
env.KAIRO_VERSION='test'
env.mp.get_time=function() return 42 end
env.mp.add_timeout=function(_,fn) timers[#timers+1]=fn end
env.mp.command_native_async=function(spec,cb) pending[#pending+1]={args=spec.args,cb=cb} end
env.utils={getpid=function() return 1 end,file_info=noop,parse_json=function() return results end}
env.write=function(_,v) stored=v end
env.os={remove=noop}
local discs=up(scan,'discs')
local function mount()
    local d={root='E:',image='test.jpg',cache='test.json',toc='abc',{}, {}, {}}
    discs[d.root]=d
    return d
end
local stub={toc='abc',album='Kénôse (EP)',tracks={{artist='Deathspell Omega',title='I'},
    {title='II'},{title='III'}},release={id='disc-id'}}
local cd=mount()
assert(apply(cd,stub))
fetch(cd)
assert(#timers==1 and #pending==0)
timers[1]()
local function url(i) return pending[i].args[#pending[i].args] end
assert(url(1):find('K%C3%A9n%C3%B4se%22',1,true) and url(1):find('Deathspell%20Omega',1,true))
pending[1].cb(true,{status=0,stdout='fixture'})
assert(stored.release['release-group'].id==group and stored.album=='Kénôse (EP)')
assert(url(2):find('/release-group/'..group..'/front-500',1,true))
pending[2].cb(true,{status=22})
assert(url(3):find('https://itunes.apple.com/search?',1,true)==1)
pending[3].cb(true,{status=22})
assert(not cd.requested and cd.cover_retry>42)
local other=mount()
pending={}
stored.release.id=pressing
assert(apply(other,stored))
assert(url(1):find('/release/'..pressing..'/front-500',1,true))
pending[1].cb(true,{status=22})
assert(url(2):find('/release-group/'..group..'/front-500',1,true))
mount()
pending[2].cb(true,{status=22})
assert(#pending==2 and #timers==2,'stale cover jobs must not retry after a disc change')
print('CD artwork fallback, identity, URL encoding and retries OK')

pending={};timers={}
local again=mount()
stub.release=nil
assert(apply(again,stub))
timers[1]()
pending[1].cb(true,{status=22})
assert(url(2):find('term=Deathspell%20Omega%20K%C3%A9n%C3%B4se&',1,true))
local function item(artist,url)
    return {artistName=artist,collectionName='Kénôse - EP',artworkUrl100=url}
end
local artist='Deathspell Omega'
local host='https://is1-ssl.mzstatic.com/image/thumb/'
local url100=host..'Music115/v4/abcdef/100x100bb.jpg'
local choose=up(fetch,'catalog_cover')
local other=item(artist,url100)
other.collectionName='Another album'
assert(not choose({results={other}},artist,'Kénôse'))
assert(not choose({results={item('Other artist',url100)}},artist,'Kénôse'))
assert(not choose({results={item(artist,'https://is1-ssl.mzstatic.com.evil.example/image/thumb/x/100x100bb.jpg')}},artist,'Kénôse'))
assert(not choose({results={item(artist,url100),item(artist,host..'other/100x100bb.jpg')}},artist,'Kénôse'))
results={results={item(artist,url100)}}
pending[2].cb(true,{status=0,stdout='fixture'})
assert(url(3)==host..'Music115/v4/abcdef/600x600bb.jpg')
print('CD catalog fallback, exact credits, ambiguity and trusted artwork host OK')
