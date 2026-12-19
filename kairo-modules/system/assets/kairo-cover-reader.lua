-- Loaded once on demand. mpv gives this script its own thread and event queue.
local mp=require 'mp'
utils=require 'mp.utils'
prefs={library_covers='yes'}
X={album_reader=true,library={artwork={}},cached_info=utils.file_info,media_kind=function() return 'Music' end}
function X.dirname(p)
    if package.config:sub(1,1)==string.char(92) then p=p:gsub(string.char(92),'/') end
    return p:match('^(.*)/[^/]+$') or ''
end
dofile(mp.command_native({'expand-path','~~/kairo-modules/system/media/artwork.lua'}))
mp.register_script_message('album-read',function(sender,id,data)
    local result={}
    for i,item in ipairs(utils.parse_json(data) or {}) do
        local cover=X.cover_source(item)
        local meta=utils.file_info(cover or item.path)
        result[i]={cover or false,meta or false}
    end
    local payload=utils.format_json(result)
    mp.commandv('script-message-to',sender,'album-ready',id,payload or '[]')
end)
mp.commandv('script-message','album-reader-started',mp.get_script_name())
