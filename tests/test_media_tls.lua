local reply,log,received
X={activity_log=function(_,message) log=message end}
function read() return {media_helper='fixture'} end
function path(p) return p end
utils={format_json=function() return '{}' end,get_env_list=function() return {} end,
    parse_json=function(value) return {ok=false,error=value} end}
mp={register_event=function() end,command_native_async=function(_,callback) reply=callback;return 1 end}
dofile('kairo-modules/system/media/servers.lua')

local function check(message,expected)
    X.media_server_request({action='test'},function(_,err) received=err end)
    reply(true,{status=0,stdout=message})
    assert(received==message and log=='Test connection '..expected)
end
check('TLS name mismatch. Use the hostname on the certificate in the server URL.','TLS hostname mismatch')
check('Untrusted TLS certificate. Check that this device trusts the issuing CA.','untrusted TLS certificate')
check('TLS issuer unavailable. private.host','TLS issuer unavailable')
print('Media TLS diagnostics distinguish causes and omit provider details from logs')
