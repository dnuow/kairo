local options={path=''}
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
