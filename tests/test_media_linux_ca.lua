local module='kairo-modules/system/media/servers.lua'
local paths,variables,runtime={},{},{}
local spec
local env=setmetatable({
    X={},package={config='/'},
    os={getenv=function(key) return variables[key] end,clock=os.clock},
    path=function(value) return value end,
    read=function() return runtime end,
    utils={
        format_json=function(payload) return payload.source.password end,
        get_env_list=function() return {'PATH=/fixture/bin','KEEP=value'} end,
        file_info=function(file)
            if file:match('/kairo%-jams%-peer$') then return {is_file=true} end
            return paths[file]
        end,
    },
    mp={
        register_event=function() end,
        command_native_async=function(request) spec=request end,
    },
},{__index=_G})
local chunk
if setfenv then chunk=assert(loadfile(module));setfenv(chunk,env)
else chunk=assert(loadfile(module,'t',env)) end
chunk()

local function request()
    spec=nil
    env.X.media_server_request({action='test',source={password='private-password'}},function() end)
    assert(spec.stdin_data=='private-password' and not table.concat(spec.env or {},' '):find('private-password',1,true))
    return spec.env
end
local pem={is_file=true,size=512}
local fedora='/etc/pki/tls/certs/ca-bundle.crt'
assert(request()==nil)
paths['/etc/ssl/certs/ca-certificates.crt']={is_file=true,size=0}
paths[fedora]=pem
assert(table.concat(request(),'|')=='PATH=/fixture/bin|KEEP=value|SSL_CERT_FILE='..fedora)
paths[fedora]=nil
local extracted='/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem'
paths[extracted]=pem
assert(request()[3]=='SSL_CERT_FILE='..extracted)
paths['/usr/lib/ssl/cert.pem']=pem
assert(request()==nil,'Preserve the working default bundle')
paths['/usr/lib/ssl/cert.pem']={is_file=true,size=0}
assert(request()[3]=='SSL_CERT_FILE='..extracted)
for _,key in ipairs({'SSL_CERT_FILE','SSL_CERT_DIR'}) do
    variables[key]='/private/ca'
    assert(request()==nil,'Keep explicit OpenSSL trust settings')
    variables[key]=nil
end
runtime.media_helper='custom'
assert(request()==nil,'A custom helper controls its own trust settings')
