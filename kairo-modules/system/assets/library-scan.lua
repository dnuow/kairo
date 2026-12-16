-- Runs only in the headless batch reader. The hook holds the demuxer open
-- while we collect metadata, even with --frames=0. Never emit file paths.
local utils=require 'mp.utils'
local fields={title='title',artist='artist',album='album',date='year',year='year',
    genre='genre',style='style',mood='mood',bpm='bpm',tbpm='bpm',key='musical_key',initialkey='musical_key',
    tkey='musical_key',key_confidence='key_confidence',originaldate='originaldate',albumartist='albumartist',album_artist='albumartist',
    track='track',tracknumber='track',disc='disc',discnumber='disc',partofset='disc'}
local function merge(out,metadata)
    for key,value in pairs(metadata or {}) do
        local field=fields[key:lower()]
        if field and type(value)=='string' and value~='' and #value<=4096 then
            out[field]=value
        end
    end
end

local function collect()
    local pos=mp.get_property_number('playlist-pos')
    if not pos or pos<0 then return end
    local tags={has_art=false}
    local audio,video=false,false
    for _,track in ipairs(mp.get_property_native('track-list') or {}) do
        if track.type=='audio' and not audio then
            audio=true
            merge(tags,track.metadata)
        elseif track.type=='video' then
            if track.albumart or track.image then tags.has_art=true else video=true end
        end
    end
    if not audio and not video then return end
    merge(tags,mp.get_property_native('metadata'))
    local duration=mp.get_property_number('duration')
    if duration and duration>0 and duration<1e9 then tags.duration=duration end
    local json=utils.format_json({index=pos+1,tags=tags,audio=audio,video=video})
    if json then io.stdout:write(json,'\n');io.stdout:flush() end
end
mp.add_hook('on_preloaded',50,function() pcall(collect) end)
