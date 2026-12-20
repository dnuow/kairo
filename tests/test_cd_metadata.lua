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
