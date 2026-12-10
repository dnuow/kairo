local options={path='',stream=''}
require('mp.options').read_options(options,'jam_volume')
if options.path=='' then return end

local previous
mp.add_periodic_timer(.12,function()
    local file=io.open(options.path,'rb')
    if not file then return end
    local value=file:read(80)
    file:close()
    if value==previous then return end
    local volume,mute=(value or ''):match('^(%d+%.%d+) ([01])\n$')
    if not volume then return end
    previous=value
    mp.set_property_number('volume',tonumber(volume))
    mp.set_property_bool('mute',mute=='1')
end)

if options.stream=='' then return end

local active,desired,retry_at
local function update_watch()
    local file=io.open(options.path..'.watch','rb')
    local value=file and file:read(32)
    if file then file:close() end
    if value=='paused\n' then
        desired=nil
        mp.set_property_bool('pause',true)
        return
    end
    local epoch=value and value:match('^([1-9]%d*)\n$')
    if not epoch or #epoch>9 then return end
    local resumed=desired~=epoch
    desired=epoch
    if active~=epoch or retry_at and mp.get_time()>=retry_at then
        active=epoch
        retry_at=nil
        mp.commandv('loadfile',options.stream..epoch..'/live.m3u8','replace')
        mp.set_property_bool('pause',false)
    elseif resumed then
        mp.set_property_bool('pause',false)
    end
end
mp.register_event('end-file',function(event)
    if event.reason=='error' or event.reason=='eof' then retry_at=mp.get_time()+1 end
end)
-- keep-open retains an ended stream without emitting end-file. Remember the
-- retry while paused too; update_watch only reloads once the host is playing.
mp.observe_property('eof-reached','bool',function(_,ended)
    if ended then retry_at=mp.get_time()+1 end
end)
mp.add_periodic_timer(.12,update_watch)
mp.add_key_binding('ESC','close-watch',function() mp.commandv('quit','0') end)
mp.add_key_binding('q','quit-watch',function() mp.commandv('quit','0') end)
mp.add_key_binding('f','fullscreen-watch',function() mp.commandv('cycle','fullscreen') end)
