-- Run from the repository root: lua tests/test_discord_artwork.lua
-- Every subprocess and upload is a fixture; no media or image leaves this test.
local checks=0
local function check(value,message) checks=checks+1;assert(value,message) end
local function clone(value)
    if type(value)~='table' then return value end
    local result={};for k,v in pairs(value) do result[k]=clone(v) end;return result
end
local function load_module(name,env)
    local file='kairo-modules/system/'..name..'.lua'
    local chunk
    if setfenv then chunk=assert(loadfile(file));setfenv(chunk,env)
    else chunk=assert(loadfile(file,'t',env)) end
    return chunk()
end

local function fixture(options)
    options=options or {}
    local f={jobs={},aborted={},removed={},renames={},responses={},timers={},refreshes=0,thumb_requests=0,
        now=1000,wall=1700000000,path='/music/track.flac',thumb='/cache/current.bgra',
        meta={artist='bermei.inazawa',album='Campanella',title='2001年10月、徹夜焼肉の帰りに見上げた秋空より降ってきたメロディ。'},
        runtime=options.runtime or {},idle=false,files={},kind='music',thumb_aborts=0,digest=string.rep('a',64)}
    f.files[f.path]={size=40000,mtime=123,is_file=true}
    f.files[f.thumb]={size=320*320*4,mtime=123,is_file=true}
    local env=setmetatable({
        X={},C={},dirty=false,
        prefs={discord_enabled='yes',discord_music='yes',discord_video='yes',discord_music_cover_upload='Follow RPC',
            discord_video_thumbnail_upload='Follow RPC',discord_artwork='no',discord_music_image='',discord_video_image='',
            library_covers='yes',thumbnail_position=20,thumbnail_engine='Auto',thumbnails='yes',sounds='no'},
        package={config=options.windows and '\\\n;\n?\n!\n-' or '/\n;\n?\n!\n-'},
        path=function(value) return (value:gsub('^~~/','/config/')) end,
        absolute=function(value) return value:match('^[/\\]') and value or '/music/'..value end,
        idle=function() return f.idle end,
        gp=function(key,default) if key=='path' then return f.path end;return default end,
        gn=function(key,default) if key=='duration' then return 180 end;return default end,
        gb=function(_,default) return default end,
        clamp=function(v,a,b) return math.max(a,math.min(b,v)) end,
        read=function(file) return file:find('kairo-runtime.json',1,true) and clone(f.runtime) or {} end,
        write=function() return true end,
        os={time=function() return f.wall end,remove=function(file) f.removed[#f.removed+1]=file;f.files[file]=nil;return true end,
            rename=function(from,to) f.files[to]=f.files[from];f.files[from]=nil;f.renames[#f.renames+1]={from,to};return f.files[to]~=nil end},
        utils={file_info=function(file) return f.files[file] end,getpid=function() return 42 end,
            join_path=function(a,b) return a..'/'..b end,readdir=function() return {} end,
            parse_json=function(value) return clone(f.responses[value]) end,format_json=function() return '{}' end},
        mp={get_time=function() return f.now end,
            get_property_native=function(key)
                if key=='track-list' then return f.kind=='video' and {{type='audio'},{type='video'}} or {{type='audio'}} end
            end,
            command_native_async=function(spec,callback)
                if spec.args[#spec.args]:match('^https://litter%.catbox%.moe/') then
                    f.probes=(f.probes or 0)+1
                    callback(true,{status=0,stdout=f.probe or '200 image/jpeg 1234'})
                    return 9999
                end
                local id=#f.jobs+1;f.jobs[id]={spec=spec,callback=callback};return id
            end,
            abort_async_command=function(id) f.aborted[#f.aborted+1]=id end,
            add_periodic_timer=function(interval,callback) f.timers[#f.timers+1]={interval=interval,callback=callback};return {} end,
        },
    },{__index=_G})
    f.env=env
    env.X={failed={},music_tags=function() return f.meta end,thumb_path=function() return f.thumb end,
        thumb_dims=function(item) if item.preview_shape=='music-cover' then return 320,320 end;return 160,90 end,
        thumb_ok=function(file,w,h) return f.files[file] and f.files[file].size==w*h*4 end,
        make_thumb=function(item,file)
            f.thumb_requests=f.thumb_requests+1;f.thumb_item=item;env.X.busy=true;env.X.thumb_job={item=item,path=file}
        end,
        abort_thumbnail=function() f.thumb_aborts=f.thumb_aborts+1;env.X.thumb_job=nil;env.X.busy=false end,
        ui_text=function(value) return value end,wake=function() end,
        discord_worker={ready=true,native=false,file='/fake-rpc/mail',status='/fake-rpc/status'},
        integration_states={discord='Activity accepted'},media_loaded=true,
    }
    load_module('media/integrations',env)
    load_module('settings/features',env)
    -- Only the transport refresh is replaced; artwork selection/cache are real.
    f.discord_tick=env.X.discord_tick
    env.X.discord_tick=function() f.refreshes=f.refreshes+1 end
    env.X.discord_publish=function() end
    function f.local_art() return env.X.discord_local_artwork(f.kind,f.path) end
    function f.presence() return env.X.presence_artwork(f.kind,f.meta,f.path) end
    function f.advance(seconds) f.now=f.now+seconds;f.wall=f.wall+seconds end
    function f.response(data)
        local token='json-'..tostring(#f.jobs)..'-'..tostring(f.wall)
        f.responses[token]=data;return token
    end
    function f.complete(id,ok,result)
        local job=assert(f.jobs[id]);job.callback(ok,result or {status=ok and 0 or 1})
    end
    function f.encode(id,success,digest)
        local args=f.jobs[id].spec.args
        if success then f.files[args[#args]]={size=1234,is_file=true} end
        f.complete(id,success,{status=success and 0 or -1,error_string=success and nil or 'init',
            stdout=success and ('SHA256='..(digest or f.digest)..'\n') or nil})
    end
    function f.upload(id,url) f.complete(id,true,{status=0,stdout=(url or 'https://litter.catbox.moe/abc123.jpg')..'\n'}) end
    function f.public_reply(id,data) f.complete(id,true,{status=0,stdout=f.response(data)}) end
    function f.next_track(name,digest,kind)
        env.X.integration_track_end()
        f.kind=kind or f.kind;f.path='/fixture/'..name;f.thumb='/cache/'..name..'.bgra';f.digest=digest or f.digest
        f.files[f.path]={size=30000,mtime=123,is_file=true}
        f.files[f.thumb]={size=f.kind=='music' and 320*320*4 or 160*90*4,mtime=123,is_file=true}
        env.X.integration_track_start()
    end
    return f
end

do
    local f=fixture()
    f.env.prefs.discord_tmpfiles='yes'
    f.presence();f.encode(1,true);f.complete(2,false,{status=22,stdout='\n503'})
    check(table.concat(f.jobs[3].spec.args,' '):find('filename=cover.jpg',1,true),'anonymous backup name')
    f.public_reply(3,{status='success',data={url='https://tmpfiles.org/abc/cover.jpg'}})
    local url='https://tmpfiles.org/dl/'..(f.wall+300)..'.f0ea/abc/cover.jpg'
    f.complete(4,true,{status=0,stdout='href="'..url..'"'})
    f.complete(5,true,{status=0,stdout='200 image/jpeg 1234'})
    check(f.presence()==url,'temporary verified backup')
    f.advance(250);f.presence();f.encode(6,true)
    check(f.jobs[7].spec.args[#f.jobs[7].spec.args]=='https://tmpfiles.org/abc/cover.jpg','refresh without reupload')
end

do
    local f=fixture()
    local env,X=f.env,f.env.X
    env.mp.add_hook=function() end;env.mp.observe_property=function() end;env.mp.register_event=function() end
    X.library={server_media={},artwork={}}
    X.album_number=tonumber;X.hash=function() return 'ab12' end
    load_module('media/server_playback',env)
    local source={id='home',url='https://private.invalid'}
    local item={id='song',kind='audio',title='Server song',artist='Server artist',duration=40,cover='cover_token'}
    f.path=X.media_server_uri(source,item)
    X.media_server_uri(source,{id='song',duration=0})
    local art=X.media_server_playback_art(f.path)
    check(art and art.server_art.cover=='cover_token' and art.preview_shape=='music-cover','Server art survives sparse playback metadata')
    env.prefs.discord_music_cover_upload='Off'
    f.presence();check(#f.jobs==0,'Disabled uploads apply to server covers')
    env.prefs.discord_music_cover_upload='Follow RPC'
    f.presence();f.encode(1,true)
    local args=table.concat(f.jobs[2].spec.args,' ')
    check(not args:find('private.invalid',1,true) and not args:find('cover_token',1,true) and not args:find(f.path,1,true),'Server credentials stay local')
    f.upload(2);check(f.presence()=='https://litter.catbox.moe/abc123.jpg','Server covers use the normal Discord policy')
    env.prefs.lastfm_enabled='yes';env.prefs.lastfm_session='fixture'
    env.mp.get_property_number=function() return 0 end
    f.meta={};env.clock=tostring
    local queued=0
    env.io={open=function(file,mode)
        if mode=='wb' then return {write=function() f.files[file]={};queued=queued+1;return true end,close=function() return true end} end
    end}
    load_module('media/lastfm',env)
    local tick=f.timers[#f.timers].callback
    local function seconds(n) for i=1,n do f.advance(1);tick() end end
    seconds(6)
    local request=table.concat(f.jobs[3].spec.args,' ')
    check(request:find('track.updateNowPlaying',1,true) and request:find('artist=Server artist',1,true)
        and request:find('duration=40',1,true) and not request:find(f.path,1,true),'Last.fm uses server tags and catalog duration')
    env.gb=function(k) return k=='pause' end;seconds(25)
    check(queued==0,'Server pause does not count')
    env.gb=function() return false end;seconds(45)
    check(queued==1,'Server audio scrobbles once')
end

-- Real integration ticks, with the primary player idle and all endpoints mocked.
do
    local f=fixture()
    local env=f.env
    local X,prefs=env.X,env.prefs
    f.idle=true
    X.media_loaded=false
    prefs.discord_music_details='{title}'
    prefs.discord_music_state='{artist}'
    prefs.lastfm_enabled='yes'
    prefs.lastfm_session='fixture'
    local r={listener=1,listen_epoch='1',state={epoch='1',status='playing'}}
    local track={id=10,title='Guest song',artist='Guest artist',album='Guest album'}
    X.jam_music_media=function() return r,track,22,40 end
    local queued=0
    env.io={open=function(file,mode)
        if mode=='wb' then
            return {write=function() f.files[file]={};queued=queued+1;return true end,close=function() return true end}
        end
    end}
    env.clock=tostring
    env.mp.register_event=function() end
    load_module('media/lastfm',env)
    local tick=f.timers[#f.timers].callback
    local function seconds(n)
        for i=1,n do f.advance(1);tick() end
    end
    seconds(6)
    check(not X.integration_media_kind() and #f.jobs==0,'No guest playback before audio starts')
    r.listener_ready=true
    f.discord_tick(f.now)
    local act=X.discord_activity
    check(act.type==2 and act.details==track.title and act.state==track.artist,'Guest presence uses shared music tags')
    check(act.timestamps.start==f.wall-22 and act.timestamps['end']==f.wall+18,'Guest timeline uses room time')
    check(X.discord_artwork_status()~='Waiting for playback' and f.thumb_requests==0,'Never upload unrelated local artwork')
    seconds(5)
    local args=table.concat(f.jobs[1].spec.args,' ')
    check(args:find('track.updateNowPlaying',1,true) and args:find('artist=Guest artist',1,true),'Guest Last.fm now playing')
    r.state.status='paused'
    f.discord_tick(f.now)
    check(not X.discord_activity.timestamps,'Pause freezes Discord')
    seconds(25)
    r.state.status='playing';r.listener_ready=false
    seconds(25)
    check(queued==0,'Paused and buffering time excluded')
    r.listener_ready=true
    seconds(17)
    check(queued==1,'One scrobble at half of actual listening time')
    seconds(24)
    check(queued==1,'No duplicate scrobble')
    track.id=11
    seconds(5)
    check(#f.jobs==2,'New queue item with same tags starts a fresh listen')
    prefs.discord_artwork='yes'
    f.discord_tick(f.now)
    check(#f.jobs==3 and X.discord_artwork_status()=='Looking for public artwork','Guest artwork lookup')
    f.public_reply(3,{results={{artistName=track.artist,collectionName=track.album,artworkUrl100='https://example.org/guest.jpg'}}})
    f.discord_tick(f.now)
    check(X.discord_activity.assets.large_image=='https://example.org/guest.jpg','Matching public guest artwork')
    X.jam_music_cover=function() return '/shared/album.bgra',144 end
    f.files['/shared/album.bgra']={size=144*144*4}
    prefs.discord_music_cover_upload='Off'
    f.discord_tick(f.now)
    check(#f.jobs==3,'Guest upload Off keeps the public cover')
    prefs.discord_music_cover_upload='Follow RPC'
    f.discord_tick(f.now)
    check(f.jobs[4].spec.args[11]=='144x144' and f.jobs[4].spec.args[13]=='/shared/album.bgra','Encode the actual shared cover')
    f.encode(4,true);f.upload(5)
    f.discord_tick(f.now)
    check(X.discord_activity.assets.large_image=='https://litter.catbox.moe/abc123.jpg','Jam cover takes priority over public lookup')
    r=nil
    check(not X.integration_media_kind(),'Leaving Jam restores idle player')
end

-- The new visible policy deliberately supersedes the indistinguishable old
-- persisted default; an explicit choice in the new policy is never overwritten.
for _,seed in ipairs({{}, {discord_upload_music='no',discord_upload_video='no'}, {discord_upload_music='yes',discord_upload_video='yes'},
    {discord_music_cover_upload='Off',discord_upload_music='yes'},
    {discord_music_cover_upload='Follow RPC',discord_upload_music='no'},
    {discord_video_thumbnail_upload='Off',discord_upload_video='yes'},
    {discord_video_thumbnail_upload='Follow RPC',discord_upload_video='no'}}) do
    local saved=clone(seed)
    local env=setmetatable({hp='/history',pp='/prefs',C={},mp={},
        read=function(file) return file=='/prefs' and {ui=saved,options={}} or {} end}, {__index=_G})
    load_module('core/preferences',env)
    check(env.prefs.discord_music_cover_upload==(seed.discord_music_cover_upload or 'Follow RPC'),'new policy defaults and explicit Off')
    check(env.prefs.discord_video_thumbnail_upload==(seed.discord_video_thumbnail_upload or 'Follow RPC'),'video policy follows RPC by default and preserves explicit Off')
    check(env.prefs.discord_enabled=='no','RPC itself remains off by default')
end

-- Fresh values and the Settings reset fallback match; explicitly stored templates
-- survive load/save/reopen, including an intentional blank and the old artist-only default.
do
    local mem=dofile('tests/in_memory_storage.lua')
    local format='{artist} / {album}'
    local function open(backing)
        local f=fixture();local env=f.env;local X=env.X
        local session=backing:session()
        env.hp='/test/history.json';env.pp='/test/kairo-preferences.json'
        env.read=session.read;env.write=session.write
        load_module('core/preferences',env)
        env.release_option_defaults={}
        X.font_options=function() return {} end;X.font_roles={};X.profile_defs={}
        load_module('settings/schema',env)
        return env
    end
    local fresh=mem.new()
    local env=open(fresh)
    check(env.prefs.discord_music_details=='{title}' and env.X.setting_specs.discord_music_details.default=='{title}',
        'music presence starts with the song title on fresh and reset settings')
    check(env.prefs.discord_music_state==format and env.release_ui_defaults.discord_music_state==format,
        'fresh music presence has the visible artist and album default')
    check(env.prefs.discord_enabled=='no' and env.prefs.discord_video_state=='Watching video',
        'fresh preference still does not enable Discord or alter video formatting')
    check(env.X.setting_specs.discord_music_state.default==format,'Settings reset restores the same music format')
    local fallback=fixture().env
    fallback.stored={};fallback.theme_names={};fallback.release_ui_defaults={};fallback.release_option_defaults={}
    fallback.X.font_options=function() return {} end;fallback.X.font_roles={};fallback.X.profile_defs={}
    load_module('settings/schema',fallback)
    check(fallback.X.setting_specs.discord_music_state.default==format,'schema fallback also uses the slash')
    check(env.save_prefs(),'default save succeeds')
    local raw=fresh.files[env.pp]
    check(type(raw)=='string' and raw:find(format,1,true) and open(fresh).prefs.discord_music_state==format,
        'serialization and reopen preserve the spaced slash')
    for _,preset in ipairs({'{artist}','{artist} · {album}','{album} — {artist}',''}) do
        local saved=mem.new({[env.pp]={ui={discord_music_state=preset},options={}}})
        local prior=open(saved)
        check(prior.prefs.discord_music_state==preset,'load preserves explicit format')
        check(prior.save_prefs() and open(saved).prefs.discord_music_state==preset,'save and reopen preserve explicit format')
    end
end

-- Use the real playback tick and payload, substituting only the cover-selection
-- result and the fixture's transport so no Discord session or media is involved.
do
    local f=fixture()
    local env,X=f.env,f.env.X
    local gp,gn,gb,idle=env.gp,env.gn,env.gb,env.idle
    env.hp='/fixture/history';env.pp='/fixture/preferences'
    env.read=function() return {} end
    load_module('core/preferences',env)
    env.gp,env.gn,env.gb,env.idle=gp,gn,gb,idle
    local prefs=env.prefs
    prefs.discord_enabled='yes'
    local mode=prefs.discord_music_state
    local image='neutral-art'
    X.presence_artwork=function() return image end
    local function payload(artist,album,template,expected,tooltip)
        f.meta={title='Example song',artist=artist,album=album}
        prefs.discord_music_state=template
        X.discord_signature=nil
        f.discord_tick(f.now)
        local activity=X.discord_activity
        check(activity.type==2 and activity.details=='Example song','Discord Listening and song title preserved')
        check(activity.state==expected,'unexpected visible state: '..activity.state)
        check((activity.assets and activity.assets.large_image)==image,'presence keeps selected artwork')
        check((activity.assets and activity.assets.large_text)==tooltip,'album tooltip remains deduplicated')
    end
    payload('Example artist','Example album',mode,'Example artist / Example album')
    image=nil
    payload('Example artist','Example album',mode,'Example artist / Example album')
    image='neutral-art'
    payload('Example artist','',mode,'Example artist')
    payload(' ','Example album',mode,'Example album')
    payload('','',mode,'Listening')
    payload('Example artist','Example album','{artist}','Example artist','Example album')
    payload('Example artist','Example album','{artist} · {album}','Example artist · Example album')
    payload('Example artist','Example album','{album} — {artist}','Example album — Example artist')
    payload('Example artist','Example album','','Listening','Example album')
end

-- Preferences imports can change ordinary settings but must not replace the
-- local sharing policy. Exercise validation and the actual confirmation action.
for _,case in ipairs({{current='Off',incoming='Follow RPC'},{current='Follow RPC',incoming='Off'}}) do
    local f=fixture();local env=f.env;local X=env.X
    local function noop() end
    env.prefs.discord_music_cover_upload=case.current
    env.prefs.discord_video_thumbnail_upload=case.current
    env.stored={};env.theme_names={};env.release_ui_defaults={};env.release_option_defaults={}
    env.mp.set_property=function() return true end
    X.font_options=function() return {} end;X.font_roles={};X.profile_defs={}
    load_module('settings/schema',env)
    X.clean_appearance_preferences=function(value) return value end
    X.eq_freqs={};X.eq_names={}
    X.palette_refresh=noop;X.palette_apply=noop;X.apply_eq=noop;X.normalize_apply=noop;X.visualizer_apply=noop;X.profile=function() return true end
    X.feature_changed=noop;X.update_font_options=noop;X.search_index_reset=noop
    env.save_prefs=function() f.saved=clone(env.prefs);return true end
    env.set_mode=noop;env.toast=noop
    load_module('core/transfer',env)
    local data,err=X.preference_data({kind='kairo-preferences',ui={discord_music_cover_upload=case.incoming,discord_video_thumbnail_upload=case.incoming,
        discord_enabled='no',language='Português'},options={}})
    check(data~=nil,'ordinary preferences import validates: '..tostring(err))
    X.import_pending={kind='preferences',data=data}
    X.import_rows()[2].fn()
    check(env.prefs.discord_music_cover_upload==case.current and f.saved.discord_music_cover_upload==case.current,
        'confirmed import preserves the local music upload choice')
    check(env.prefs.discord_video_thumbnail_upload==case.current and f.saved.discord_video_thumbnail_upload==case.current,
        'confirmed import preserves the local video upload choice')
    check(env.prefs.discord_enabled=='yes' and env.prefs.language=='Português',
        'confirmed import preserves RPC choice while applying the ordinary language setting')
end

for _,disable in ipairs({
    function(f) f.env.prefs.discord_enabled='no' end,
    function(f) f.env.prefs.discord_music='no' end,
    function(f) f.env.prefs.discord_music_cover_upload='Off' end,
    function(f) f.idle=true end,
    function(f) f.env.X.media_loaded=false end,
    function(f) f.env.X.loading_media=1 end,
    function(f) f.env.X.discord_worker.ready=false end,
    function(f) f.env.X.integration_states.discord='Connecting' end,
}) do
    local f=fixture();disable(f);f.presence()
    check(#f.jobs==0 and f.thumb_requests==0,'no upload before enabled music playback and accepted RPC')
end
do
    local f=fixture();f.kind='video';f.path='/video/movie.mkv';f.files[f.path]={size=10000,is_file=true}
    f.files[f.thumb].size=160*90*4;f.local_art()
    check(#f.jobs==1,'video thumbnails follow enabled RPC and video activity by default')
    check(f.jobs[1].spec.args[11]=='160x90','video upload encodes the existing160x90 thumbnail')
    f.env.prefs.discord_video_thumbnail_upload='Off';f.env.X.feature_changed('discord_video_thumbnail_upload')
    check(f.aborted[#f.aborted]==1,'video Off cancels its encoder through the visible policy')
    f.encode(1,true);f.local_art()
    check(#f.jobs==1,'video Off prevents a late encoder callback or a new upload')
end

do
    local f=fixture({runtime={ffmpeg='C:/Program Files/KAIRO/ffmpeg.exe'},windows=true})
    f.presence()
    check(#f.jobs==1 and f.jobs[1].spec.args[1]=='C:/Program Files/KAIRO/ffmpeg.exe','configured FFmpeg path is a single argument')
    local args=f.jobs[1].spec.args
    check(args[11]=='320x320' and args[13]==f.thumb,'encodes the cached 320x320 BGRA cover')
    local command=table.concat(args,'\n')
    check(command:find('-c:v\ncopy\n-frames:v\n1\n-f\nhash\n-hash\nsha256\npipe:1',1,true),
        'the existing encoder also hashes raw cached pixels through stream copy')
    for _=1,10 do f.presence() end
    check(#f.jobs==1,'repeated ticks do not start duplicate encoders')
    f.encode(1,true)
    check(#f.jobs==2 and f.jobs[2].spec.args[1]=='curl.exe','encoder success starts one upload')
    local upload=table.concat(f.jobs[2].spec.args,'\n')
    check(upload:find('time=24h',1,true) and upload:find('https://litterbox.catbox.moe/resources/internals/api.php',1,true),'existing Litterbox endpoint and 24-hour expiry')
    check(not upload:find(f.path,1,true) and upload:find('fileToUpload=@/config/kairo-cache/discord-art-',1,true),'uploads only a generated image filename')
    f.presence()
    check(f.env.X.discord_artwork_status()=='Uploading artwork','status distinguishes the active upload stage')
    f.env.prefs.discord_music_cover_upload='Off';f.env.X.feature_changed('discord_music_cover_upload')
    check(f.aborted[#f.aborted]==2,'disable aborts the active curl child, not the completed encoder')
    f.upload(2)
    check(f.refreshes==0,'late canceled upload cannot publish artwork')
    check(f.files[args[#args]]==nil,'temporary JPEG is removed after cancellation')
end
for _,windows in ipairs({false,true}) do
    local f=fixture({windows=windows});f.local_art()
    check(f.jobs[1].spec.args[1]==(windows and 'ffmpeg.exe' or 'ffmpeg'),'PATH encoder fallback is platform appropriate')
end

do
    local f=fixture();f.presence();f.encode(1,true);f.upload(2)
    local url='https://litter.catbox.moe/abc123.jpg'
    check(f.refreshes==1 and f.presence()==url,'success caches and refreshes current artwork')
    for _=1,20 do check(f.presence()==url,'cached cover remains selected') end
    check(#f.jobs==2,'cached cover prevents uploads every tick')
    f.advance(86300);check(f.presence()==url and #f.jobs==2,'24-hour URL remains cached until renewal margin')
    f.advance(41);f.presence();check(#f.jobs==3,'expiring URL renews instead of remaining stale')
end
do
    local f=fixture();f.presence();f.encode(1,false)
    check(#f.jobs==1 and f.env.X.discord_artwork_status()=='Artwork encoding failed','missing encoder never starts curl and has a distinct status')
    f.advance(299);f.presence();check(#f.jobs==1,'encoding failure has a five-minute retry backoff')
    f.advance(1);f.presence();check(#f.jobs==2,'encoder retry resumes after the backoff')
end
do
    local f=fixture();f.presence();f.encode(1,true);f.complete(2,false,{status=28,stderr='timeout'})
    check(f.env.X.discord_artwork_status()=='Artwork upload timed out','network failure has an upload-specific status')
    f.advance(299);f.presence();check(#f.jobs==2,'upload failure does not repeat every tick')
end
do
    local f=fixture()
    f.env.path=function(v) return (v:gsub('^~~/','C:/test, one; two/')) end
    f.presence();f.encode(1,true)
    local args=table.concat(f.jobs[2].spec.args,' ')
    check(args:find('--retry 1',1,true) and args:find('fileToUpload=@"C:/test, one; two/',1,true),'One bounded retry and quoted multipart file')
    f.complete(2,true,{status=0,stdout='https://litter.catbox.moe/art.jpg\r\n\n200'})
    check(f.presence()=='https://litter.catbox.moe/art.jpg','Validated host response with HTTP status')
end
for _,bad in ipairs({'200 text/html 1234','404 image/jpeg 1234','200 image/jpeg 1',''}) do
    local f=fixture()
    f.probe=bad
    f.env.prefs.discord_artwork='yes';f.meta.cover_url='https://example.org/fallback.jpg'
    f.presence();f.encode(1,true);f.upload(2)
    check(f.probes==1 and f.presence()==f.meta.cover_url,'Unavailable images fall back to public artwork')
end
for _,pair in ipairs({{429,'Artwork service rate limited'},{503,'Artwork service unavailable'},{403,'Artwork service rejected the upload'}}) do
    local f=fixture();f.presence();f.encode(1,true)
    f.complete(2,true,{status=22,stdout='\n'..pair[1]})
    check(f.env.X.discord_artwork_status()==pair[2]..' (HTTP '..pair[1]..')','HTTP failure status without response body')
end
do
    local f=fixture();f.kind='video';f.path='/video/movie.mkv';f.files[f.path]={size=10000,is_file=true}
    f.files[f.thumb].size=160*90*4
    f.presence();f.encode(1,true);f.complete(2,true,{status=22,stdout='\n412'})
    f.advance(14);f.presence();check(#f.jobs==2,'412 respects upload spacing')
    f.advance(1);f.presence();check(#f.jobs==3 and f.jobs[3].spec.args[1]==f.jobs[2].spec.args[1],'retry without encoding again')
    f.complete(3,true,{status=22,stdout='\n412'})
    f.advance(119);f.presence()
    check(#f.jobs==3 and f.env.X.discord_artwork_status()=='Artwork service rejected the upload (HTTP 412)','bounded retry and diagnostic')
    f.advance(1);f.presence()
    check(#f.jobs==4,'retry after two minutes if the rejected video is still playing')
end
do
    local f=fixture();f.presence();f.encode(1,true);f.complete(2,true,{status=22,stdout='\n412'})
    f.next_track('other.flac');f.advance(20);f.presence()
    check(#f.jobs==3 and f.jobs[3].spec.args[1]==f.jobs[1].spec.args[1],'new track cancels pending retry')
end
do
    local f=fixture();f.presence();f.encode(1,true);f.complete(2,true,{status=22,stdout='\n412'})
    f.advance(16);f.presence();f.upload(3)
    check(f.presence()=='https://litter.catbox.moe/abc123.jpg','successful second attempt verified')
end
for _,digest in ipairs({'','bad',string.rep('g',64),string.rep('a',63),string.rep('a',65)}) do
    local f=fixture();f.presence();f.encode(1,true,digest)
    check(#f.jobs==1 and f.env.X.discord_artwork_status()=='Artwork encoding failed',
        'missing/malformed digest never permits an upload or an assumed album match')
end

-- A viable local image keeps its identity while preparing; unrelated catalog
-- art is only eligible when local uploading is disabled, absent or has failed.
do
    local f=fixture();f.env.prefs.discord_artwork='yes';f.meta.cover_url='https://example.org/another-edition.jpg'
    check(f.presence()==nil and #f.jobs==1,'pending local encode uses neutral artwork instead of a different public edition')
    f.encode(1,true)
    check(f.presence()==nil and #f.jobs==2 and f.env.X.discord_artwork_status()=='Uploading artwork',
        'active local upload continues to suppress the unrelated catalog cover')
    f.upload(2)
    check(f.presence()=='https://litter.catbox.moe/abc123.jpg','successful local cover takes priority over the public URL')
end
for _,failure in ipairs({'missing','encode','upload'}) do
    local f=fixture();f.env.prefs.discord_artwork='yes';f.meta.cover_url='https://example.org/fallback.jpg'
    if failure=='missing' then f.files[f.thumb]=nil;f.env.X.failed[f.thumb]=true
    else f.presence();f.encode(1,failure=='upload');if failure=='upload' then f.complete(2,false,{status=28}) end end
    check(f.presence()=='https://example.org/fallback.jpg' and f.env.X.discord_artwork_status()=='Using public artwork',
        failure..': available public fallback is selected only after local artwork is absent or failed')
end

for _,phase in ipairs({'encode','upload'}) do
    local f=fixture();f.presence()
    if phase=='upload' then f.encode(1,true) end
    local active=#f.jobs
    f.env.X.integration_track_end();f.path='/music/next.flac';f.files[f.path]={size=20000,is_file=true};f.env.X.integration_track_start()
    check(f.aborted[#f.aborted]==active,'track transition aborts active '..phase)
    if phase=='upload' then f.upload(active) else f.encode(active,true) end
    check(f.refreshes==0 and #f.jobs==active,'late '..phase..' callback cannot affect the next track')
end
do
    local f=fixture();f.presence();f.encode(1,true)
    f.env.prefs.discord_enabled='no';f.env.X.feature_changed('discord_enabled');f.upload(2)
    check(f.aborted[#f.aborted]==2 and f.env.X.discord_worker==nil and f.refreshes==0,'RPC-off cancels current upload and prevents stale refresh')
end
do
    local f=fixture();f.presence();f.path='/music/changed-without-event.flac';f.encode(1,true)
    check(#f.jobs==1 and f.refreshes==0,'path validation prevents a stale encoder launching curl even without an event')
end
do
    local f=fixture();f.files[f.thumb]=nil;f.presence();f.presence()
    check(f.thumb_requests==1 and f.thumb_item.preview_shape=='music-cover' and f.thumb_item.discord_artwork,'uses one existing thumbnail-pipeline request')
    f.env.prefs.discord_music_cover_upload='Off';f.env.X.feature_changed('discord_music_cover_upload')
    check(f.thumb_aborts==1,'turning music upload off cancels its pending thumbnail work')
end

-- Public URLs, identifiers, and search matches do not require an upload.
do
    local f=fixture();f.env.prefs.discord_music_cover_upload='Off';f.env.prefs.discord_artwork='yes'
    f.meta.cover_url='invalid';f.meta.artwork_url=' https://example.org/cover.jpg '
    check(f.presence()=='https://example.org/cover.jpg' and #f.jobs==0,'later valid metadata URL survives an invalid first field')
    check(f.env.X.discord_artwork_status()=='Using public artwork','public image has an accurate status')
    f.meta.artwork_url=nil;f.meta.musicbrainz_albumid='------------------------------------';f.meta.musicbrainz_releaseid='12345678-1234-1234-1234-123456789abc'
    check(f.presence()=='https://coverartarchive.org/release/12345678-1234-1234-1234-123456789abc/front-250','valid secondary MusicBrainz ID survives an invalid first ID')
end
do
    local f=fixture();f.path='https://personal-records.bandcamp.com/track/vii';f.env.prefs.discord_artwork='yes'
    f.env.X.online_presence_artwork=function(p)
        check(p==f.path,'Rich Presence uses the original stream URL')
        return 'https://f4.bcbits.com/img/a3918593338_5.jpg'
    end
    check(f.presence()=='https://f4.bcbits.com/img/a3918593338_5.jpg' and #f.jobs==0,
        'An official Bandcamp cover takes precedence over a catalog lookup')
end

do
    local f=fixture();f.kind='video';f.path='https://www.youtube.com/watch?v=abcdefghijk';f.env.prefs.discord_artwork='yes'
    check(f.presence()=='https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg' and #f.jobs==0,'YouTube thumbnail needs no search or upload')
    f.path='https://example.org/watch?v=abcdefghijk'
    check(f.presence()==nil and #f.jobs==0,'unrelated URL query is not mistaken for a YouTube ID')
end
do
    local f=fixture();f.env.prefs.discord_music_cover_upload='Off';f.env.prefs.discord_artwork='yes';f.presence()
    check(#f.jobs==1 and table.concat(f.jobs[1].spec.args,' '):find('entity=album',1,true),'public search starts with one album request')
    f.public_reply(1,{results={
        {artistName='Someone Else',collectionName='Campanella',artworkUrl100='https://example.org/wrong.jpg'},
        {artistName='bermei.inazawa',collectionName='Campanella',artworkUrl100='https://example.org/100x100bb.jpg'},
    }})
    check(f.presence()=='https://example.org/600x600bb.jpg','matching result wins over an unrelated first result')
    check(f.refreshes==1 and #f.jobs==1,'valid public result is cached and refreshes only once')
end
do
    local f=fixture();f.env.prefs.discord_music_cover_upload='Off';f.env.prefs.discord_artwork='yes';f.presence()
    f.public_reply(1,{results={}})
    check(#f.jobs==2 and table.concat(f.jobs[2].spec.args,' '):find('entity=song',1,true),'empty album result uses only the existing song fallback')
    f.public_reply(2,{results={}})
    check(#f.jobs==2 and f.refreshes==1,'negative lookup completes once and requests one activity refresh')
    f.presence();check(f.env.X.discord_artwork_status()=='Public artwork not found','missing release shows artwork not found')
    f.advance(599);for _=1,5 do f.presence() end
    check(#f.jobs==2,'negative public lookup is cached for ten minutes')
    f.advance(1);f.presence();check(#f.jobs==3,'public lookup retries after the bounded cache interval')
end

do
    local f=fixture()
    local X=f.env.X
    f.path='kairo-media://home/track'
    X.media_server_is_uri=function() return true end
    X.media_server_playback_art=function() return {path='server-cover',preview_shape='music-cover',
        server_art={source='home',cover='art'}} end
    local thumb_path=X.thumb_path
    load_module('media/preview_cache',f.env)
    X.thumb_path=thumb_path
    f.files[f.thumb]=nil
    local count,respond=0
    X.media_server_request=function(_,cb) count=count+1;respond=cb;return count end
    local function status() return select(2,X.discord_local_artwork('music',f.path)) end
    status();check(count==1,'Discord requests server cover in background')
    respond(nil)
    f.advance(29)
    check(status()=='Waiting to retry server cover' and count==1,'Failed server fetch respects delay')
    f.advance(2);status();status()
    check(count==2,'One shared retry without visible artwork')
    respond(nil);f.advance(60)
    check(status()=='Could not load server cover' and count==2,'No endless server cover requests')
    X.media_server_playback_art=function() end
    check(status()=='No server cover available','Missing server metadata is distinct from a failed request')
end

-- The visible-page pruner must leave RPC-owned work alone, while its existing
-- treatment of unrelated UI thumbnails remains unchanged.
for _,case in ipairs({{mode='clean',thumbnails='yes'},{mode='library',thumbnails='yes'},
    {mode='music',thumbnails='no'},{mode='music',thumbnails='yes',keep_ui=true}}) do
    local f=fixture();local X=f.env.X
    X.thumbs={};X.shown={};X.osd_w=1920;X.osd_h=1080
    f.env.mode=case.mode;f.env.prefs.thumbnails=case.thumbnails
    load_module('media/preview_cache',f.env)
    local job={path='/cache/background.bgra',temp='/cache/background.work',id=77,
        item={path=f.path,preview_shape='music-cover',discord_artwork='music'}}
    X.thumb_job=job;X.busy=true
    for _=1,5 do X.sync_thumbs(false) end
    check(X.thumb_job==job and #f.aborted==0,case.mode..'/'..case.thumbnails..': page pruning preserves one RPC cover job')
    f.env.prefs.discord_music_cover_upload='Off';X.feature_changed('discord_music_cover_upload')
    check(X.thumb_job==nil and not X.busy and f.aborted[1]==77,'policy Off directly cancels the retained background job')
    X.thumb_job={path='/cache/ui.bgra',temp='/cache/ui.work',id=78,item={path=f.path}};X.busy=true
    X.sync_thumbs(false)
    check((X.thumb_job~=nil)==(case.keep_ui or false),'unrelated UI job keeps its shipped pruning behavior')
end
for _,stop in ipairs({'discord_enabled','discord_music'}) do
    local f=fixture();f.files[f.thumb]=nil;f.presence()
    f.env.prefs[stop]='no';f.env.X.feature_changed(stop)
    check(f.thumb_aborts==1,stop..': directly cancels the current background cover extraction')
end

local function upvalue(fn,wanted)
    for index=1,100 do
        local name,value=debug.getupvalue(fn,index)
        if not name then break end
        if name==wanted then return value end
    end
    error('Missing cache upvalue '..wanted)
end
local function count_keys(values) local n=0;for _ in pairs(values) do n=n+1 end;return n end
do
    local f=fixture();f.presence();f.encode(1,true);f.upload(2)
    local cache=upvalue(f.env.X.discord_local_artwork,'artwork_cache')
    local original_expiry=cache[f.thumb].expires
    f.advance(1);f.next_track('same-cover-second.flac')
    check(f.presence()==nil and #f.jobs==3,'a different track path can establish image identity inside the15-second HTTP interval')
    f.encode(3,true,string.rep('A',64))
    check(#f.jobs==3 and f.presence()=='https://litter.catbox.moe/abc123.jpg','identical actual pixels reuse the uploaded URL without another POST')
    check(cache[f.thumb].expires==original_expiry,'content reuse preserves the original 24-hour expiry')
    check(count_keys(upvalue(upvalue(f.env.X.discord_local_artwork,'start_upload'),'artwork_content_cache'))==1,
        'identical covers from different paths share one bounded content entry')
end
do
    local f=fixture();f.presence();f.encode(1,true);f.upload(2)
    f.advance(1);f.next_track('different-edition.flac',string.rep('b',64))
    f.env.prefs.discord_artwork='yes';f.meta.cover_url='https://example.org/catalog.jpg'
    f.presence();local jpeg=f.jobs[3].spec.args[#f.jobs[3].spec.args];f.encode(3,true)
    check(#f.jobs==3 and f.files[jpeg]~=nil,'different pixels with the same album metadata retain one prepared JPEG while HTTP is throttled')
    for _=1,10 do check(f.presence()==nil,'throttled local image keeps neutral artwork') end
    check(#f.jobs==3,'waiting ticks neither re-encode the JPEG nor start catalog requests')
    f.advance(13);f.presence();check(#f.jobs==3,'HTTP wait respects the remaining interval')
    f.advance(1);f.presence();check(#f.jobs==4,'existing tick starts exactly one POST when its interval expires')
    f.upload(4,'https://litter.catbox.moe/different.jpg')
    check(f.presence()=='https://litter.catbox.moe/different.jpg' and f.files[jpeg]==nil,
        'different actual cover gets its own URL and temporary JPEG cleanup')
end
do
    local f=fixture();f.presence();f.encode(1,true);f.upload(2)
    f.advance(86401);f.next_track('expired-same-cover.flac');f.presence();f.encode(3,true)
    check(#f.jobs==4,'expired identical content requires a fresh POST rather than reusing a dead URL')
    f.upload(4,'https://litter.catbox.moe/renewed.jpg')
    check(f.presence()=='https://litter.catbox.moe/renewed.jpg','new upload replaces expired content correctly')
end
do
    local f=fixture();f.presence();f.encode(1,true);f.upload(2)
    f.advance(16);f.next_track('same-digest-video.mkv',string.rep('a',64),'video');f.presence();f.encode(3,true)
    check(#f.jobs==4,'different artwork kind and dimensions cannot reuse a music content entry')
    f.upload(4,'https://litter.catbox.moe/video.jpg')
    local content=upvalue(upvalue(f.env.X.discord_local_artwork,'start_upload'),'artwork_content_cache')
    check(content['music:320x320:bgra:'..string.rep('a',64)].url=='https://litter.catbox.moe/abc123.jpg'
        and content['video:160x90:bgra:'..string.rep('a',64)].url=='https://litter.catbox.moe/video.jpg',
        'validated content identity explicitly retains kind and image dimensions')
end
do
    local f=fixture();f.presence();f.encode(1,true);f.complete(2,false,{status=28})
    local cache=upvalue(f.env.X.discord_local_artwork,'artwork_cache');local retry=cache[f.thumb].retry
    f.advance(1);f.next_track('same-failed-cover.flac');f.presence();f.encode(3,true)
    check(#f.jobs==3 and cache[f.thumb].retry==retry,'identical failed artwork preserves its original shared retry deadline')
end
for _,kind in ipairs({'music','video'}) do
    local f=fixture();f.next_track('first-'..kind,string.rep('a',64),kind)
    f.presence();f.encode(1,true);f.upload(2)
    f.advance(1);f.next_track('waiting-'..kind,string.rep('b',64));f.presence();f.encode(3,true)
    local jpeg=f.jobs[3].spec.args[#f.jobs[3].spec.args]
    local policy=kind=='music' and 'discord_music_cover_upload' or 'discord_video_thumbnail_upload'
    f.env.prefs[policy]='Off';f.env.X.feature_changed(policy)
    check(f.files[jpeg]==nil,'explicit '..kind..' Off removes its throttled prepared JPEG')
    f.advance(30);f.presence()
    check(#f.jobs==3,'explicit '..kind..' Off prevents later HTTP after the wait interval')
end
do
    local f=fixture();f.presence();f.encode(1,true);f.upload(2)
    f.files[f.thumb].mtime=124;f.digest=string.rep('b',64)
    check(f.presence()==nil and #f.jobs==3,'changed cached pixels invalidate the thumbnail-path alias')
    f.files[f.thumb].mtime=125;f.encode(3,true)
    check(#f.jobs==3 and f.refreshes==1,'a cache rewrite during encoding cannot publish stale image identity')
end
do
    local f=fixture()
    for index=1,260 do
        f.thumb='/cache/cover-'..index..'.bgra';f.files[f.thumb]={size=320*320*4,is_file=true}
        f.digest=string.format('%064x',index)
        f.advance(16);f.local_art();local id=#f.jobs;f.encode(id,true);f.upload(id+1)
    end
    check(count_keys(upvalue(f.env.X.discord_local_artwork,'artwork_cache'))<=256,'uploaded-image cache remains bounded at 256 entries')
    check(count_keys(upvalue(upvalue(f.env.X.discord_local_artwork,'start_upload'),'artwork_content_cache'))<=256,
        'actual-content URL cache remains bounded at256 entries')
end
do
    local f=fixture();f.env.prefs.discord_music_cover_upload='Off';f.env.prefs.discord_artwork='yes';f.presence()
    f.env.X.integration_track_end();f.path='/music/new.flac';f.env.X.integration_track_start()
    f.public_reply(1,{results={}})
    check(#f.jobs==1 and f.aborted[#f.aborted]==1 and f.refreshes==0,'canceled lookup cannot launch its song fallback or refresh another track')
end
do
    local f=fixture();f.env.prefs.discord_music_cover_upload='Off';f.env.prefs.discord_artwork='yes';f.presence()
    f.env.prefs.discord_artwork='no';f.env.X.feature_changed('discord_artwork');f.public_reply(1,{results={}})
    check(#f.jobs==1 and f.aborted[#f.aborted]==1,'public-artwork switch cancels only the pending lookup')
end

-- Reuse the real cover-source/hash/cache pipeline, rather than assuming that
-- the Discord thumbnail key matches the one used by the music page.
for _,source in ipairs({'embedded','sidecar','override'}) do
    local f=fixture();local X=f.env.X
    X.cache_dir='/cache';X.thumb_paths={};X.thumb_state={};X.thumbs={};X.cover_cache={};X.cover_results={};X.cache_size=0;X.last_cache_check=f.now
    X.cached_info=f.env.utils.file_info;X.library={artwork={}};X.info_cache={}
    X.key=function(value) return value end
    X.dirname=function(value) return value:match('^(.*)/[^/]*$') or '' end
    X.basename=function(value) return value:match('[^/]+$') or value end
    X.metadata=function() return 'album','',1 end
    X.tags=function() return f.meta end
    if source=='sidecar' then f.files['/music/cover.jpg']={size=100,mtime=1,is_file=true} end
    if source=='override' then X.library.artwork[f.path]='/covers/custom.png';f.files['/covers/custom.png']={size=100,mtime=1,is_file=true} end
    load_module('media/preview',f.env);load_module('media/artwork',f.env);load_module('media/preview_cache',f.env)
    local item={path=f.path,duration=0,silent_preview=true,preview_shape='music-cover'}
    local ui_thumb=X.thumb_path(item)
    f.files[ui_thumb]={size=320*320*4,mtime=2,is_file=true}
    f.local_art()
    check(f.jobs[1].spec.args[13]==ui_thumb,source..': upload reuses the actual music-page BGRA cache key')
    if source~='embedded' then check(X.cover_source(item)==(source=='sidecar' and '/music/cover.jpg' or '/covers/custom.png'),source..': actual cover selection is retained') end
end

do
    local f=fixture()
    check(#f.timers==1 and f.timers[1].interval==1,'artwork work adds no timer to the existing one-second Discord tick')
end
print('Discord artwork checks passed: '..checks)
