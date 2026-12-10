local module='kairo-modules/system/media/servers.lua'

local function fixture(windows)
    local f={jobs={},jsons={},serial=0,events={},request_count=0}
    local env=setmetatable({X={},mode='online-media',sel=1,offset=0}, {__index=_G})
    env.package={config=windows and '\\\n;\n?\n!\n-\n' or '/\n;\n?\n!\n-\n'}
    env.path=function(value) return value:gsub('^~~/','/fixture/') end
    env.clamp=function(value,low,high) return math.max(low,math.min(high,value)) end
    env.read=function() return {media_helper={'/fixture/python','/fixture/peer.py'}} end
    env.utils={
        format_json=function(value)
            f.request_count=f.request_count+1
            local key='request-'..f.request_count
            f.jsons[key]=value
            return key
        end,
        parse_json=function(value) return f.jsons[value] end,
        get_env_list=function() return {'PATH=/fixture/bin','KAIRO_MEDIA_REQUEST=stale','KEEP=value'} end,
        file_info=function() return {} end,
    }
    env.mp={
        command_native_async=function(spec,callback)
            f.serial=f.serial+1;f.jobs[f.serial]={spec=spec,callback=callback}
            return f.serial
        end,
        abort_async_command=function(id) f.jobs[id].aborted=true end,
        register_event=function(name,callback) f.events[name]=callback end,
    }
    env.set_mode=function(target)
        if env.X.media_servers_leave then env.X.media_servers_leave(target) end
        env.mode=target;env.sel=1;env.offset=0
    end
    env.X.settings_search_finish=function() env.X.inline_setting=nil end
    env.X.media_server_play=function(source,item,append) f.played={source=source,item=item,append=append} end
    local chunk
    if setfenv then chunk=assert(loadfile(module));setfenv(chunk,env)
    else chunk=assert(loadfile(module,'t',env)) end
    chunk()
    f.X=env.X;f.env=env
    function f:reply(id,data)
        self.jsons.reply=data
        self.jobs[id].callback(true,{status=0,stdout='reply',stderr='private diagnostic'})
    end
    function f:request(id)
        local spec=self.jobs[id].spec
        if spec.stdin_data then return self.jsons[spec.stdin_data] end
        for _,value in ipairs(spec.env or {}) do
            local key=value:match('^KAIRO_MEDIA_REQUEST=(.*)$')
            if key then return self.jsons[key] end
        end
    end
    return f
end

for _,windows in ipairs({false,true}) do
    local f=fixture(windows)
    assert(f.serial==0,'Loading the module must not start a helper or network request')
    local response
    f.X.media_server_request({action='test',source={password='private-password'}},function(data) response=data end)
    local spec=f.jobs[1].spec
    assert(#spec.args==3 and spec.args[3]=='--media-request','Helper override must preserve its argv')
    assert(not table.concat(spec.args,' '):find('private-password',1,true),'Credentials must not enter command arguments')
    assert(f:request(1).config_dir=='/fixture/','Each request must use the active profile')
    if windows then
        assert(spec.stdin_data==nil,'Windows helper requests must not depend on unsupported subprocess stdin')
        local count=0
        for _,value in ipairs(spec.env) do
            if value:match('^KAIRO_MEDIA_REQUEST=') then count=count+1;assert(value~='KAIRO_MEDIA_REQUEST=stale') end
        end
        assert(count==1 and spec.env[1]=='PATH=/fixture/bin','Environment handoff must replace only the request variable')
    else assert(spec.stdin_data and spec.env==nil,'Linux requests should use stdin') end
    f:reply(1,{ok=true,connected=true})
    assert(response.connected,'Successful requests must return structured data')
end

do
    local f=fixture(false)
    f.X.media_servers_open()
    assert(f.X.media_servers.loading)
    local source={id='source-a',name='Music',type='webdav',url='https://media.example/library/'}
    f.X.media_server_open(source)
    assert(f.jobs[1].aborted,'Opening a server must cancel a previous list request')
    f:reply(1,{ok=true,sources={{id='stale'}}})
    assert(#f.X.media_servers.sources==0,'Late results must not replace a different navigation request')
    f:reply(2,{ok=true,items={{id='album',kind='folder',title='Album'}},offset=0,total=201,next_offset=100})
    assert(not f.X.media_servers.loading and f.X.media_servers.items[1].id=='album')
    f.X.media_server_enter(f.X.media_servers.items[1])
    assert(f:request(3).container=='album' and f:request(3).offset==0)
    f:reply(3,{ok=true,items={{id='track',kind='audio',title='Track'}},offset=0,total=1})
    assert(f.X.media_servers_back(),'Folder back must remain within the server browser')
    assert(f:request(4).container==nil)
    f:reply(4,{ok=true,items={{id='album',kind='folder',title='Album'}},offset=0,total=201,next_offset=100})
    f.X.media_server_page(1)
    assert(f:request(5).offset==100 and #f.X.media_servers.items==0,'Pages should replace, rather than accumulate, the catalog')
    f:reply(5,{ok=true,items={{id='last',kind='folder',title='Last'}},offset=100,total=201,next_offset=200})
    f.X.media_server_search('artist')
    assert(f:request(6).action=='search' and f:request(6).query=='artist' and f:request(6).offset==0)
    f.env.set_mode('online-media')
    assert(f.jobs[6].aborted,'Leaving a browse view must cancel its outstanding request')
    f:reply(6,{ok=true,items={{id='late',kind='audio'}},offset=0})
    assert(#f.X.media_servers.items==0,'A late page must not repopulate an abandoned search')
end

do
    local f=fixture(false)
    local error
    f.X.media_server_request({action='list'},function(_,message) error=message end)
    f.jobs[1].callback(false,{status=1,stdout='private diagnostic',stderr='private diagnostic'})
    assert(error and not error:find('private diagnostic',1,true),'Raw helper failures must stay out of the interface')
    f.X.media_servers.edit={values={password='private-password'}}
    f.env.mode='media-server-edit'
    f.env.set_mode('online-media')
    assert(f.X.media_servers.edit==nil,'Leaving the editor must discard transient credentials')
end

do
    local f=fixture(false)
    f.X.media_server_open({id='upnp',name='Stereo',type='upnp'})
    f:reply(1,{ok=true,items={{id='album',kind='folder',title='Album'}},offset=100,total=500,next_offset=200})
    f.X.media_server_search('Evening')
    assert(f:request(2).offset==100,'UPnP page filtering must stay on the page the user is viewing')
    f:reply(2,{ok=true,items={},offset=100,total=500,next_offset=200,search_scope='page'})
    assert(f.X.media_servers.search_scope=='page','Limited server search scope must reach the interface')
    local playlist={id='station',kind='playlist',title='Station playlist'}
    f.X.media_server_enter(playlist)
    assert(not f.played and f.serial==3 and f:request(3).container=='station',
        'Remote playlists must browse through the authenticated helper')
    assert(f.X.media_servers.search_scope=='playlist','Playlist search must not retain UPnP page-only scope')
    local video={id='station-stream',kind='video',title='Station'}
    f:reply(3,{ok=true,items={video},offset=0,total=1,search_scope='playlist'})
    f.X.media_server_enter(video)
    assert(f.played and f.played.item==video and f.serial==3,'Resolved HLS video rows must play directly')
end

print('Media-server request and navigation checks passed')
