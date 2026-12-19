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
    env.X.browser={view='series'}
    env.X.open_library=function() env.set_mode('library') end
    env.X.nav_index=function(view) return view end
    env.X.nav_to=function(view) env.X.browser.view=view;env.X.media_servers_reload() end
    env.X.media_server_play=function(source,item,append) f.played={source=source,item=item,append=append} end
    function f:load(file)
        local chunk
        if setfenv then chunk=assert(loadfile(file));setfenv(chunk,env)
        else chunk=assert(loadfile(file,'t',env)) end
        chunk()
    end
    f:load(module)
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
        -- mpv 0.41's convert_environ() writes each UTF-16 string terminator,
        -- but leaves its final allocated code unit uninitialized. Model that
        -- nonzero allocator tail so this test cannot pass by heap luck.
        local wide={}
        for _,entry in ipairs(spec.env) do
            for i=1,#entry do wide[#wide+1]=entry:byte(i) end
            wide[#wide+1]=0
        end
        wide[#wide+1]=0xA5A5
        local terminated=false
        for i=1,#wide-1 do
            if wide[i]==0 and wide[i+1]==0 then terminated=true;break end
        end
        assert(terminated,'Windows helper environment must end in two explicit NUL code units')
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
    assert(f.serial==3 and f.X.media_servers.items[1].id=='album','Back should reuse the recently loaded parent')
    f.X.media_server_page(1)
    assert(f:request(4).offset==100 and #f.X.media_servers.items==0,'Pages should replace, rather than accumulate, the catalog')
    f:reply(4,{ok=true,items={{id='last',kind='folder',title='Last'}},offset=100,total=201,next_offset=200})
    f.X.media_server_search('artist')
    assert(f:request(5).action=='search' and f:request(5).query=='artist' and f:request(5).offset==0)
    f.env.set_mode('online-media')
    assert(f.jobs[5].aborted,'Leaving a browse view must cancel its outstanding request')
    f:reply(5,{ok=true,items={{id='late',kind='audio'}},offset=0})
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

do
    local f=fixture(false)
    f.X.media_server_open({id='small-pages',name='Stereo',type='upnp'})
    local folder={id='album',kind='folder',title='Album'}
    f:reply(1,{ok=true,items={folder},offset=0,total=250,next_offset=20})
    f.X.media_server_page(1)
    assert(f:request(2).offset==20,'Next page must use the server offset')
    f:reply(2,{ok=true,items={folder},offset=20,total=250,next_offset=40})
    f.X.media_server_page(1)
    f:reply(3,{ok=true,items={folder},offset=40,total=250,next_offset=60})
    f.X.media_server_page(-1)
    assert(f.serial==3 and f.X.media_servers.page_offset==20,'Previous must revisit the cached page at the real offset')
    f.X.media_server_enter(folder)
    assert(f:request(4).offset==0 and #f.X.media_servers.page_history==0,'Folder pages need their own offset history')
    f:reply(4,{ok=true,items={},offset=0,total=0})
    assert(f.X.media_servers_back())
    assert(f.serial==4 and f.X.media_servers.page_offset==20,'Back from a folder must restore the cached parent page')
    f.X.media_server_search('Evening')
    assert(f:request(5).offset==20,'Filtering a UPnP page must preserve its offset')
    f:reply(5,{ok=true,items={},offset=20,total=250,next_offset=40,search_scope='page'})
    f.X.media_server_page(-1)
    assert(f:request(6).offset==0,'Filtering a page must preserve its previous page')
    f:reply(6,{ok=true,items={},offset=0,total=250,next_offset=20,search_scope='page'})
    assert(f.X.media_servers_back())
    assert(f.serial==6 and f.X.media_servers.page_offset==20)
    f.X.media_server_page(-1)
    assert(f.serial==6 and f.X.media_servers.page_offset==0,'Back from search must restore an independent parent offset history')
    f.X.media_server_refresh()
    assert(f:request(7).offset==0,'Refresh must bypass the cached page')
end

do
    local f=fixture(false)
    f.X.media_server_open({id='paged-search',name='Videos',type='jellyfin'})
    f:reply(1,{ok=true,items={},offset=0,total=80,next_offset=20})
    f.X.media_server_page(1)
    f:reply(2,{ok=true,items={},offset=20,total=80,next_offset=40})
    f.X.media_server_search('Evening')
    assert(f:request(3).offset==0 and #f.X.media_servers.page_history==0,'A new server search must reset page history')
    f:reply(3,{ok=true,items={},offset=0,total=0})
    assert(f.X.media_servers_back())
    assert(f.serial==3 and f.X.media_servers.page_offset==20)
    f.X.media_server_page(-1)
    assert(f.serial==3 and f.X.media_servers.page_offset==0,'Returning from search must restore the cached source page history')
end

for _,target in ipairs({'library','media-server-browser','media-server-discover'}) do
    local f=fixture(false)
    if target=='library' then f.X.media_servers_open()
    elseif target=='media-server-discover' then f.X.media_servers_discover()
    else f.X.media_server_open({id='source',name='Library',type='webdav'}) end
    local initial=f:request(1)
    f.env.set_mode('media-server-edit')
    assert(f.jobs[1].aborted,'Opening an editor must cancel its parent read')
    f.env.set_mode('media-server-remove')
    f.env.set_mode('media-server-edit')
    assert(f.serial==1,'A nested remove dialog must not restart the parent read')
    f.env.set_mode(target)
    assert(f.serial==2 and f.X.media_servers.loading,'Cancelling an editor must resume its interrupted parent read')
    assert(f:request(2).action==initial.action and f:request(2).source_id==initial.source_id,
        'Resuming must request the original list, source or discovery')
    f:reply(1,{ok=true,sources={{id='stale'}},items={{id='stale'}}})
    assert(f.X.media_servers.loading and #f.X.media_servers.sources==0 and #f.X.media_servers.items==0,
        'An aborted read must not overwrite its replacement')
    f:reply(2,{ok=true,sources={{id='fresh'}},items={{id='fresh'}},offset=0})
    local rows=target=='library' and f.X.media_servers.sources
        or target=='media-server-discover' and f.X.media_servers.discovered or f.X.media_servers.items
    assert(not f.X.media_servers.loading and rows[1].id=='fresh','The resumed result must populate the restored view')
end

do
    local f=fixture(false)
    f.X.media_servers_open()
    f:reply(1,{ok=true,sources={{id='source'}}})
    f.env.set_mode('media-server-edit')
    f.env.set_mode('library')
    assert(f.serial==1,'Closing an editor must retain an already loaded source list without another helper')
end

do
    local f=fixture(false)
    local source={id='source',name='Music and video',type='webdav'}
    f.X.media_server_open(source)
    local folder={id='folder',kind='folder',title='Season one'}
    f:reply(1,{ok=true,items={folder}})
    f.X.media_server_enter(folder)
    f:reply(2,{ok=true,items={{id='one',kind='video',title='Episode one'}}})
    f.X.media_server_search('episode')
    local items={}
    for i=1,12 do items[i]={id='video-'..i,kind='video',title='Episode '..i} end
    f:reply(3,{ok=true,items=items,total=24,next_offset=12})
    f.env.sel=8;f.env.offset=4
    f.X.ui_stack={{mode='online-media'}}
    assert(f.X.media_server_remember_browse(source))
    f.env.set_mode('clean')
    f.X.ui_stack={}
    f.X.media_server_parse=function() return 'source' end
    f.X.media_server_browse_error('kairo-media://source/video-8','Server unavailable')
    f.X.library={path_key_revision=1}
    f:load('kairo-modules/system/library/navigation.lua')
    f:load('kairo-modules/system/media/playback_controls.lua')
    f.env.prefs={close_return='Context',close_playlist='Keep'}
    f.env.gp=function() return 'kairo-media://source/video-8' end
    f.env.mp.set_property=function() end
    f.env.mp.commandv=function(action) assert(action=='stop') end
    f.env.update_current=f.env.mp.set_property
    f.env.save_history=f.env.mp.set_property
    f.X.cancel_menu_pause=f.env.mp.set_property
    f.X.abort_thumbnail=f.env.mp.set_property
    f.X.return_library=true
    f.X.close_media()
    f.X.finish_close_media(f.X.close_target)
    local state=f.X.media_servers
    assert(f.env.mode=='media-server-browser' and f.serial==3,
        'Returning from playback must restore the page without starting a scan or network request')
    assert(f.X.browser.view=='series' and f.X.ui_stack[1].mode=='online-media',
        'Closing a server video should return to its original browser and preserve the other Library tab')
    assert(state.source.id=='source' and state.container=='folder' and state.query=='episode')
    assert(f.env.sel==8 and f.env.offset==4 and state.items==items and state.next_offset==12,
        'Playback return lost the selected item, scroll, cached items or next-page cursor')
    assert(state.error=='Server unavailable' and #state.trail==2,
        'Unavailable playback must preserve an actionable error and the parent folder history')
    f.X.media_server_refresh()
    assert(f:request(4).query=='episode' and f:request(4).container=='folder',
        'Retry must target the same folder and visible search')
    f:reply(4,{ok=false,error='Still offline'})
    assert(state.items==items and f.env.sel==8 and f.env.offset==4,
        'A failed retry must retain the cached browsing position')
    assert(f.X.media_servers_back() and state.query=='' and state.container=='folder',
        'Back after playback must still restore the parent search context')
end

do
    local f=fixture(false)
    f.env.toast=function() end
    f.X.ui_text=function(value) return value end
    f.env.prefs={media_server_download_dir='/music'}
    local source={id='living-room'}
    local item={kind='audio',id='track'}
    f.X.media_server_download(source,item)
    f.X.media_server_download(source,item)
    assert(f.serial==1 and f.X.media_servers.download_count==1,'Duplicate click started a second download')
    f:reply(1,{ok=false,error='Network unavailable'})
    assert(f.X.media_servers.download_count==0)
    f.X.media_server_download(source,item)
    assert(f.serial==2 and f:request(2).destination=='/music')
    f:reply(2,{ok=true,name='Track.flac'})
    assert(f.X.media_servers.download_count==0 and not next(f.X.media_servers.downloads))
end

do
    local f=fixture(true)
    local address=f.X.jellyfin_address
    assert(address('localhost')=='http://localhost:8096')
    assert(address('localhost:8096')=='http://localhost:8096')
    assert(address('127.0.0.1:9123/web/index.html#!/home')=='http://127.0.0.1:9123/')
    assert(address('[::1]:8010/jelly/web/')=='http://[::1]:8010/jelly/')
    assert(address('https://example.org/tunnel/web/index.html?x=1#!/home')=='https://example.org/tunnel/?x=1')
    assert(address('https://localhost:8920/jellyfin/')=='https://localhost:8920/jellyfin/')
    assert(address('https://example.org/music?signature=abc')=='https://example.org/music?signature=abc')
    assert(address('localhost.example.org:8096')=='localhost.example.org:8096')
    assert(address('localhost@other.host:8096')=='localhost@other.host:8096')
end

do
    local f=fixture(true)
    local source={id='server'}
    local saved
    f.env.toast=function(message) f.message=message end
    f.X.ui_text=function(message) return message end
    f.X.media_server_library_add=function(s,items) assert(s==source);saved=items;return true end
    f.X.media_server_import_library(source,'album')
    assert(f:request(1).action=='library-items' and f:request(1).container=='album')
    f.X.media_server_import_library(source,'another')
    assert(f.serial==1 and f.message=='Import already in progress')
    f.X.media_server_cancel_import()
    f:reply(1,{ok=true,items={{id='late'}}})
    assert(f.jobs[1].aborted and not saved)
    f.X.media_server_import_library(source)
    f:reply(2,{ok=true,items={},limited=true})
    assert(f.message:find('limit') and not saved)
    f.X.media_server_import_library(source,'folder')
    local items={}
    for i=1,601 do items[i]={id=tostring(i),kind='audio'} end
    f:reply(3,{ok=true,items=items})
    assert(#saved==601 and not f.X.media_servers.server_import)
end

do
    local f=fixture(true)
    local X,e=f.X,f.env
    local pending,store={},{}
    e.mp.get_time=function() return 5 end
    e.mp.add_hook=function() end
    e.mp.observe_property=function() end
    e.mp.add_timeout=function(t,fn) if t<1 then pending[#pending+1]=fn end;return {} end
    e.toast=function(t) f.message=t end
    e.write=function(k,v) store[k]=v;return true end
    local read=e.read
    e.read=function(k) return store[k] or read(k) end
    X.library={server_media={}}
    X.hash=function(v) return tostring(#v) end
    X.save_library=function() return not f.fail end
    X.bump_index=function() end
    X.invalidate=function() end
    X.ui_text=function(v) return v end
    f:load('kairo-modules/system/media/server_playback.lua')
    local src={name='Home',id='source-a',url='http://127.0.0.1:8096'}
    local function track(id,name) return {id=id,title=name or id,kind='audio'} end
    local function rec(id) return X.library.server_media[X.media_server_uri(src,id)] end
    local function reply(items) f:reply(f.serial,{ok=true,items=items}) end
    local function step() table.remove(pending,1)() end
    local album=X.media_server_library_record(X.media_server_uri(src,'song'),{
        kind='audio',album_id='release1',albumartist='Various',artist='Singer'})
    assert(album.album_id=='release1' and album.albumartist=='Various' and album.artist=='Singer')
    local dav={name='Music',id='source-dav',type='webdav',url='https://example.org'}
    local files={}
    for i=1,3 do
        files[i]={id='dav'..i,title=i..'.flac',kind='audio',folder='Music',folder_key=i<3 and 'one' or 'two',stamp='v1'}
    end
    assert(X.media_server_library_add(dav,files))
    assert(f:request(f.serial).action=='dav-tags' and #f:request(f.serial).ids==2)
    reply({{id='dav1',stamp='v1',title='First',artist='A',album='Set',albumartist='Both',track=1},
           {id='dav2',stamp='v1',title='Second',artist='B',album='Set',albumartist='Both',track=2}})
    step()
    assert(#f:request(f.serial).ids==1)
    reply({{id='dav3',stamp='v1'}});step()
    local first=X.library.server_media[X.media_server_uri(dav,'dav1')]
    assert(first.title=='First' and first.track==1 and first.albumartist=='Both')
    local before=f.serial
    assert(X.media_server_library_add(dav,files) and before==f.serial)
    assert(X.library.server_media[X.media_server_uri(dav,'dav1')].album=='Set')
    assert(X.media_server_library_add(src,{track('manual')}))
    -- A manual import publishes playable pages before the final folder.
    local function davrec(id) return X.library.server_media[X.media_server_uri(dav,id)] end
    local now=5
    e.mp.get_time=function() return now end
    X.media_server_import_library(dav)
    reply({track('early'),{id='next',kind='folder'}})
    assert(davrec('early') and X.media_servers.server_import)
    step()
    reply({track('middle'),{id='last',kind='folder'}})
    assert(not davrec('middle'))
    step()
    now=9
    reply({track('late'),{id='empty',kind='folder'}})
    assert(davrec('late') and X.media_servers.server_import)
    step()
    local invalidated=false
    X.invalidate=function() invalidated=true end
    reply({})
    assert(invalidated)
    X.invalidate=function() end
    assert(davrec('middle') and davrec('late') and f.message:find('Added to Library'))
    assert(not X.media_servers.server_import)
    local S=X.media_servers
    S.source=dav;S.items={track('visible')};S.container='exact'
    X.media_server_import_library(dav,'exact')
    assert(davrec('visible'))
    reply({track('visible')})
    assert(f.message:find('Added to Library'))
    S.query='global';S.items={track('outside')}
    X.media_server_import_library(dav,'exact')
    assert(not davrec('outside'))
    X.media_server_cancel_import()
    S.source=nil;S.container=nil;S.query=''
    X.media_server_import_library(dav)
    f.fail=true
    reply({track('rollback'),{id='next',kind='folder'}})
    assert(not davrec('rollback') and not S.server_import and davrec('early'))
    f.fail=false
    X.media_server_import_library(dav)
    reply({{id='album-dir',kind='folder'}});step()
    assert(f:request(f.serial).container=='album-dir')
    local late=f.serial
    f.fail=true
    assert(not X.media_server_unlink(dav.id) and X.media_servers.server_import)
    f.fail=false
    assert(X.media_server_unlink(dav.id) and not X.media_servers.server_import)
    f:reply(late,{ok=true,items=files})
    assert(not X.library.server_media[X.media_server_uri(dav,'dav1')] and rec('manual'))
    X.media_server_set_sync(src,true)
    reply({{id='first',kind='folder'},{id='last',kind='folder'}})
    reply({track('one'),track('two')});step()
    X.media_server_cancel_import()
    assert(not rec('one'))
    X.media_server_sync(src)
    assert(f:request(f.serial).container=='last')
    reply({track('three')});step()
    assert(rec('one') and rec('three') and rec('manual'))
    X.media_server_sync(src)
    f:reply(f.serial,{ok=false,error='Connection refused'})
    assert(rec('two') and X.server_offline(src.id))
    X.media_server_sync(src)
    reply({track('one','Renamed'),track('three')})
    assert(not X.server_offline(src.id))
    assert(rec('one').title=='Renamed' and not rec('two') and rec('manual'))
    X.media_server_library_remove(X.media_server_uri(src,'one'))
    X.media_server_sync(src)
    reply({track('one'),track('three')})
    assert(not rec('one') and rec('three'))
    f.fail=true
    X.media_server_sync(src);reply({track('four')})
    assert(rec('three') and not rec('four'))
    f.fail=false
    X.media_server_set_sync(src,false)
    assert(not X.media_server_sync_status(src.id) and rec('three'))
    X.media_server_set_sync(src,true,'music')
    assert(f:request(f.serial).container=='music')
    reply({track('album')});step()
    X.media_server_interval(src,6)
    assert(X.library.server_sync[src.id].hours==6)
    X.media_server_pause_sync(src.id)
    local serial=f.serial
    assert(not X.media_servers.sync_timer)
    f:load(module)
    assert(not X.media_servers.sync_timer)
    X.media_server_sync(src,true)
    assert(f.serial==serial and X.media_server_sync_status(src.id)=='Paused')
    X.media_server_sync(src,false)
    assert(not X.library.server_sync[src.id].paused)
    X.media_server_pause_sync(src.id)
    X.media_server_set_sync(src,true,'movies')
    reply({track('new')});step()
    assert(f:request(f.serial).container=='movies')
    reply({});assert(rec('album') and not rec('new'))
    X.media_server_sync(src)
    if f:request(f.serial).container=='music' then reply({track('new')});step() end
    reply({track('film')});step()
    assert(rec('new') and rec('film') and not rec('album') and rec('manual'))
    f.fail=true
    X.media_server_interval(src,24)
    X.media_server_pause_sync(src.id)
    assert(X.library.server_sync[src.id].hours==6 and not X.library.server_sync[src.id].paused)
end

print('Media-server request and navigation checks passed')
