local function load_module(name,env)
    local chunk
    if setfenv then chunk=assert(loadfile(name));setfenv(chunk,env)
    else chunk=assert(loadfile(name,'t',env)) end
    chunk()
end

local function fixture()
    local f={now=10,commands={},sent={},observers={},events={},keys={},sub_id=10,
        props={path='/media/second.mkv',playlist={{filename='/media/first.mkv',title='First'},
            {filename='/media/second.mkv',title='Second'}},['playlist-pos']=1,['time-pos']=42,
            speed=1.25,pause=false,aid=2,sid=false,['secondary-sid']=false,
            ['sub-delay']=.2,['secondary-sub-delay']=-.3,['sub-visibility']=true,
            ['secondary-sub-visibility']=false,['sub-pos']=90,['secondary-sub-pos']=5,
            ['keep-open']='yes',idle='yes',seekable=true,['track-list']={}}}
    local env=setmetatable({X={},mode='panel'}, {__index=_G})
    local function put(key,value)
        if (key=='aid' or key=='sid' or key=='secondary-sid') and value=='no' then value=false end
        f.props[key]=value
        if f.observers[key] then f.observers[key](key,value) end
        return true
    end
    env.mp={get_time=function() return f.now end,
        get_property_native=function(key) return f.props[key] end,
        get_property_number=function(key,default)
            if f.props[key]==nil then return default,'property unavailable' end
            return tonumber(f.props[key]) or default
        end,
        set_property_native=put,set_property=put,set_property_bool=put,
        observe_property=function(name,_,callback) f.observers[name]=callback end,
        register_event=function(name,callback) f.events[name]=callback end,
        add_forced_key_binding=function(key,name,callback) f.keys[name]={key=key,fn=callback} end,
        remove_key_binding=function(name) f.keys[name]=nil end,
        command_native=function(args)
            if args.name=='loadfile' then args={args.name,args.url,args.flags,-1,args.options} end
            f.commands[#f.commands+1]=args
            if args[1]=='loadfile' then
                if args[3]=='replace' then f.props.playlist={};f.props.path=args[2];f.props['playlist-pos']=0 end
                f.props.playlist[#f.props.playlist+1]={filename=args[2],title=args[5] and args[5]['force-media-title']}
                return true
            end
        end,
        commandv=function(...)
            local args={...};f.commands[#f.commands+1]=args
            if args[1]=='sub-add' then
                f.sub_id=f.sub_id+1
                f.props['track-list'][#f.props['track-list']+1]={type='sub',id=f.sub_id,
                    external=true,['external-filename']=args[2]}
            elseif args[1]=='playlist-clear' then f.props.playlist={}
            elseif args[1]=='stop' then f.props.path=nil
            elseif args[1]=='playlist-play-index' then
                local index=tonumber(args[2]);f.props['playlist-pos']=index;f.props.path=f.props.playlist[index+1].filename
            elseif args[1]=='seek' then
                f.props['time-pos']=tonumber(args[2])
                if not f.delay_seek_events then
                    if f.events.seek then f.events.seek() end
                    if f.events['playback-restart'] then f.events['playback-restart']() end
                end
            end
            return true
        end}
    env.gp=function(key,default) if f.props[key]==nil then return default end;return tostring(f.props[key]) end
    env.gn=env.mp.get_property_number
    env.gb=function(key,default) if f.props[key]==nil then return default end;return f.props[key] end
    env.idle=function() return f.props.path==nil end
    env.clamp=function(value,low,high) return math.max(low,math.min(high,value)) end
    env.update_current=function() f.updated=(f.updated or 0)+1 end
    env.save_history=function() f.saved=(f.saved or 0)+1 end
    env.set_mode=function(value) env.mode=value end
    env.toast=function(value) f.toast=value end
    env.X.cancel_menu_pause=function() end
    env.X.jam_room=function() return f.room end
    env.X.jam_can_control=function(r) return r.state.interactive end
    env.X.jam_control=function(action,value) f.sent[#f.sent+1]={action=action,value=value} end
    env.X.jam_watch_change=function(value) f.sent[#f.sent+1]={settings=value} end
    env.X.ui_text=function(value) return value end
    env.X.jam_leave=function(restore)
        f.left_restore=restore;local r=f.room;f.room=nil;env.X.watch_playback_stop(r,restore)
    end
    load_module('kairo-modules/system/media/watch_playback.lua',env)
    f.X=env.X;f.env=env
    f.room={watch=true,role='guest',url='http://127.0.0.1:1234/api/jams/room/guest',state={
        epoch='7',status='playing',interactive=true,track={id=4,title='Shared video',duration=120000,position=34000,can_seek=true},
        clock={source_start=30000,offset=10000,presentation_position=34000,paused=false},
        watch={speed=1500,aid=1,sid=2,secondary_sid=3,sub_delay=200,secondary_sub_delay=-300,
            sub_visibility=true,secondary_sub_visibility=true,sub_pos=100,secondary_sub_pos=0,
            audio_tracks={{id=1}},subtitle_tracks={{id=2},{id=3}}}}}
    function f:load()
        self.X.watch_playback_enter(self.room);self.X.watch_playback_update(self.room,true)
        if self.room.watch and self.commands[1] and self.commands[1][1]=='loadfile' then
            local opts=self.commands[1][5]
            for _,key in ipairs({'align-x','align-y','pan-x','pan-y','margin-ratio-left','margin-ratio-right'}) do
                assert(opts['video-'..key]=='0','Guest video inherited '..key)
            end
        end
        self.props['time-pos']=2;self.props['demuxer-start-time']=12;self.props['demuxer-cache-duration']=1.2
        self.props['track-list']={{type='audio',id=1}}
        assert(self.X.watch_playback_loaded())
    end
    return f
end

do
    local f=fixture()
    f.room.state.direct_url='https://www.youtube.com/watch?v=fixture'
    f.X.watch_direct_url=function(url) return url,'www.youtube.com' end
    f.X.watch_site_approved=function() return true end
    f:load()
    assert(f.commands[1][5].vid=='auto' and f.commands[1][5]['ytdl-format']=='bestvideo+bestaudio/best')
    f.now=f.now+7
    f.X.watch_playback_update(f.room,true)
    f.now=f.now+2
    f.X.watch_playback_update(f.room,true)
    local retry=f.commands[#f.commands]
    assert(retry[1]=='loadfile' and retry[5].hwdec=='no' and retry[5]['ytdl-format']:match('^best%[ext=mp4%]'))
    f.events['end-file']({reason='error'})
    assert(f.room.link_failed and f.env.mode=='watch-together','An unreadable link keeps recovery actions visible')
    local count=#f.commands
    f.now=f.now+8;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==count,'A failed link must not cause a reload loop')
    f.X.watch_retry_link(f.room)
    assert(not f.room.link_failed and #f.commands==count+1)
    f.room.state.direct_url=nil;f.room.state.epoch='8'
    f.X.watch_playback_update(f.room,true)
    assert(f.commands[#f.commands][2]:find('/audio/8/',1,true),'Host streaming replaces guest direct playback')
end

do
    local f=fixture();f.X.watch_playback_enter(f.room);f.X.watch_playback_update(f.room,true)
    local value=f.X.watch_playback_feedback(f.room)
    assert(value.ready==false and value.buffer_ms==0,
        'An unavailable mpv cache property has an extra error return and must remain a safe scalar')
    assert(f.updated==1 and f.saved==1 and f.X.watch_native_guest())
    assert(f.commands[1][5]['save-position-on-quit']=='no' and f.commands[1][5]['ab-loop-a']=='no',
        'Ephemeral streams must not enter native watch-later state or inherit a local A/B loop')
    assert(f.commands[1][5]['keep-open']=='yes' and f.commands[1][5]['keep-open-pause']=='no',
        'Old-stream EOF must retain the guest window without manufacturing a shared pause')
    assert(f.commands[1][1]=='loadfile' and f.commands[1][3]=='replace',
        'Watch must load the existing player rather than spawn another process')
end

for _,live in ipairs({false,true}) do
    local f=fixture();f.room.state.track.live=live
    f.X.watch_playback_enter(f.room);f.X.watch_playback_update(f.room,true)
    local options=f.commands[1][5]
    assert(options['demuxer-lavf-o']=='live_start_index='..(live and '-4' or '0')..',seg_max_retry=3,max_reload=120',
        'A buffered file must retain its first published frame while live streams keep their existing start position')
end

do
    local f=fixture()
    f.env.mode='sharing-files'
    local stack={'watch-together'}
    f.X.ui_stack=stack
    f:load()
    assert(f.env.mode=='sharing-files' and f.X.ui_stack==stack,
        'The first streaming frame must preserve the guest original-file review')
end

do
    local f=fixture();f:load()
    f.props['cache-speed']=1000000
    for i=1,4 do
        f.now=f.now+.5
        assert(not f.X.watch_playback_feedback(f.room).delivery_kbps,'Old hosts keep the exact wire format')
    end
    f.room.state.delivery_feedback=true
    assert(f.X.watch_playback_feedback(f.room).delivery_kbps==8000)
    f.props['cache-speed']=0;f.now=f.now+4
    assert(not f.X.watch_playback_feedback(f.room).delivery_kbps)
end

do
    local f=fixture();f.room.state_roundtrip=.8;f:load()
    local _,_,position=f.X.watch_media()
    assert(math.abs(position-34.6)<.01,'Include response transit at the actual playback speed')
    f.room.state.status='buffering';f.room.state.clock.paused=true
    f.room.state.clock.presentation_position=34600
    assert(not f.X.watch_playback_feedback(f.room).ready,'Slow relay needs a refill before release')
    f.props['demuxer-cache-duration']=2.2
    assert(f.X.watch_playback_feedback(f.room).ready,'Release once the slow route has sufficient reserve')
    f.props['demuxer-cache-duration']=1.2;f.now=f.now+3.1
    assert(f.X.watch_playback_feedback(f.room).ready,'A slow refill cannot extend the bounded wait')
end

do
    local f=fixture();f:load()
    local room,track,position,duration=f.X.watch_media()
    assert(room==f.room and track.id==4 and position==34 and duration==120)
    assert(#f.sent==0 and f.props.speed==1.5 and not f.props.pause,
        'Applying shared state must not forward commands back to the host')
    assert(f.X.watch_playback_feedback(room).ready)
    f.env.mode='library';f.X.watch_keybindings()
    assert(f.keys['watch-native-quit-q'] and not f.keys['watch-native-pause'],
        'Menu navigation keeps safe quit handling while releasing playback shortcuts')
    f.env.mode='panel';f.X.watch_keybindings()
    f.observers.sid('sid',false);assert(#f.sent==0,'mpv reports disabled tracks as false, not the string no')
    for _,action in ipairs({'seek','pause','speed','settings','next'}) do
        assert(f.X.watch_command(action) and f.toast=='Host controls playback')
    end
    local _,_,position_after=f.X.watch_media()
    assert(position_after==34 and #f.sent==0, 'Guest commands must leave the room timeline unchanged')
    f.env.mp.set_property_native('speed',2)
    assert(#f.sent==0 and f.props.speed==1.5 and f.toast=='Host controls playback')
    room.state.epoch='8';room.state.clock.source_start=44000;room.state.clock.presentation_position=44000
    f.X.watch_playback_update(room,true)
    assert(f.commands[#f.commands][1]=='loadfile' and f.commands[#f.commands][2]:find('/audio/8/',1,true))
end

do
    local f=fixture();f:load()
    f.room.state.watch.aid=1
    f.props['audio-params/samplerate']=48000
    f.props['audio-out-params/samplerate']=nil
    f.X.activity_log=function() end
    for i=1,5 do
        f.now=f.now+1
        f.X.watch_playback_update(f.room,true)
    end
    local retries=0
    for _,command in ipairs(f.commands) do
        if command[1]=='ao-reload' then retries=retries+1 end
    end
    assert(retries==1,'Watch retries a missing audio output once per load')
end

do
    local f=fixture();f:load()
    local r=f.room
    r.watch=false
    assert(f.X.room_playback_enter(r,true) and r.native_music and not r.native_watch)
    assert(f.X.room_music_source(r,'/tmp/one.flac'))
    assert(f.X.room_music_source(r,'/tmp/two.flac'))
    f.props.path='/tmp/one.flac'
    assert(f.X.watch_playback_start(),'A late start from the previous song must not leave the room')
    f.props.path='/tmp/two.flac'
    assert(f.X.watch_playback_start() and f.X.watch_playback_loaded())
    r.watch=true
    assert(f.X.watch_playback_enter(r) and r.native_watch and not r.native_music)
    f.room=nil;f.X.watch_playback_stop(r)
    assert(not f.X.watch_native_guest() and f.X.watch_restoring() and f.props.pause)
    assert(#f.props.playlist==2 and f.props.playlist[1].filename=='/media/first.mkv'
        and f.props.path=='/media/second.mkv' and f.props['playlist-pos']==1,
        'Leaving restores the previous ordered queue and selected file')
    assert(f.X.watch_playback_loaded()==false and not f.X.watch_restoring())
    assert(f.props.pause and f.props['time-pos']==42 and f.props.speed==1.25
        and f.props['secondary-sub-visibility']==false,'Restoration resumes at the prior time paused with local preferences')
    assert(f.X.watch_is_transient(r.url..'/audio/7/live.m3u8'),'Late stream events must remain excluded from history')
end

do
    local f=fixture();f:load()
    f.props['eof-reached']=true
    f.env.mp.set_property_native('pause',true)
    assert(#f.sent==0 and f.props.pause==false, 'Guest pause must return to the host state')
    f.keys['watch-native-pause'].fn()
    assert(#f.sent==0 and f.toast=='Host controls playback', 'Guest keyboard transport must stay locked')
end

do
    local f=fixture();f:load();f.now=12
    f.room.state.clock.presentation_position=35500
    f.props['demuxer-cache-duration']=1.5
    local before=#f.commands
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before and f.props['time-pos']==2 and not f.props.pause,
        'Catching up must not consume the whole recovery buffer and create another stall')
    f.props['demuxer-cache-duration']=2.2;f.props.seeking=true;f.now=12.25
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before and not f.X.watch_playback_feedback(f.room).ready,
        'An in-flight decoder seek must finish before correction or readiness')
    f.props.seeking=false;f.props['paused-for-cache']=true;f.now=12.5
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before,'Cache recovery must not be replaced by another drift seek')
    f.props['paused-for-cache']=false;f.now=12.75
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and f.props['time-pos']==3.5,
        'A buffered forward correction remains available with a readiness reserve')
end


do
    local f=fixture();f:load();f.now=12;f.delay_seek_events=true
    f.room.state.clock.presentation_position=35500;f.props['demuxer-cache-duration']=3
    local before=#f.commands
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and f.X.watch_internal_seek(),
        'The room must retain ownership of an outstanding decoder correction')
    f.now=13;f.events['playback-restart']()
    assert(f.X.watch_internal_seek(), 'An older load restart must not acknowledge an unobserved seek')
    f.events.seek()
    assert(#f.commands==before+1 and not f.toast and f.X.watch_internal_seek(),
        'A late notification for our correction must not deny or launch another seek')
    f.props['time-pos']=2;f.now=14;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and not f.X.watch_playback_feedback(f.room).ready,
        'An unfinished correction must not overlap with another correction or report readiness')
    f.events['playback-restart']()
    assert(not f.X.watch_internal_seek(), 'The decoded restart must complete ownership of the correction')
    f.now=14.25;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+2, 'Normal drift correction must resume after decoder acknowledgement')
end


do
    local f=fixture();f.props.seekable=false
    f.X.watch_playback_enter(f.room);f.X.watch_playback_update(f.room,true)
    f.props['demuxer-start-time']=12;f.props['time-pos']=0
    f.props['demuxer-cache-duration']=1
    f.props['demuxer-cache-state']={['seekable-ranges']={{start=0,['end']=1}},['cache-end']=1}
    local before=#f.commands
    f.X.watch_playback_loaded();f.now=12
    assert(#f.commands==before and not f.X.watch_internal_seek(),
        'An initial HLS target outside the seekable cache must not wait for nonexistent decoder events')
    f.props['demuxer-cache-duration']=3
    f.props['demuxer-cache-state']={['seekable-ranges']={{start=0,['end']=3}},['cache-end']=3}
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and f.props['time-pos']==2 and not f.X.watch_internal_seek(),
        'Initial alignment must become available after the target reaches the seekable cache')
end

do
    local f=fixture();f:load();f.now=12
    f.room.state.status='paused';f.room.state.clock.paused=true
    f.room.state.clock.source_start=375;f.room.state.clock.presentation_position=8167
    f.props['time-pos']=4.396333;f.props['demuxer-start-time']=9.978667
    f.props.seekable=false;f.props['demuxer-cache-duration']=3.02
    f.props['demuxer-cache-state']={['cache-end']=8.2,
        ['seekable-ranges']={{start=4.3,['end']=7.416333}}}
    local before=#f.commands
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and math.abs(f.props['time-pos']-7.266333)<.000001 and f.props.pause,
        'A paused HLS guest must advance within its seekable cache even when cache-end includes later decoder packets')
    assert(not f.X.watch_playback_feedback(f.room).ready and #f.sent==0,
        'An intermediate frame must not release the host or submit a playback control')
    f.now=12.25;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1,
        'Consuming the buffered step must wait for refill instead of seeking repeatedly at the cache edge')
    f.props['demuxer-cache-state']['cache-end']=10.266333
    f.now=12.5;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and not f.X.watch_internal_seek(),
        'A newer cache end must not seek outside the actual seekable ranges')
    f.props['demuxer-cache-state']['seekable-ranges'][1]['end']=10.266333
    f.now=12.75;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+2 and math.abs(f.props['time-pos']-7.813333)<.000001 and f.props.pause,
        'Refill must reach the authoritative paused frame without resuming or reloading the stream')
end

do
    local f=fixture();f:load();f.now=12
    local key='file-local-options/hr-seek-demuxer-offset'
    f.props['hr-seek-demuxer-offset']=.25
    f.room.state.status='paused';f.room.state.clock.paused=true
    f.room.state.clock.presentation_position=38625
    f.props['time-pos']=9
    f.X.watch_playback_update(f.room,true)
    assert(f.props['time-pos']==6.625 and f.props[key]==nil)
    f.props['time-pos']=6.75;f.now=12.3
    f.X.watch_playback_update(f.room,true)
    assert(f.props['time-pos']==6.625 and f.props.pause and tonumber(f.props[key])>=1.5,
        'An overshot HLS pause must decode earlier while retaining the exact shared frame')
    f.now=12.6;f.X.watch_playback_update(f.room,true)
    assert(tonumber(f.props[key])==.25,'Settling on the frame restores the previous seek offset')
end

for _,observed in ipairs({{jump=.469,buffer=.958333},{jump=1.115,buffer=1.333333}}) do
    local f=fixture();f:load();f.now=12
    f.room.state.status='buffering';f.room.state.clock.paused=true
    f.props['demuxer-cache-duration']=observed.buffer
    f.props['demuxer-cache-state']={['cache-end']=2+observed.buffer+.5}
    f.X.watch_playback_update(f.room,true)
    local before=#f.commands
    f.room.state.status='playing';f.room.state.clock.paused=false
    f.room.state.clock.presentation_position=34000+observed.jump*1000
    f.now=12.25;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before and f.props['time-pos']==2 and not f.props.pause,
        'Resume correction must retain the demuxer reserve instead of counting frames already in the decoder')
    assert(#f.sent==0,'Deferring a buffer-consuming correction must not send a shared control')
    f.room.state.status='buffering';f.room.state.clock.paused=true
    f.room.state.clock.presentation_position=34000
    f.now=13;f.X.watch_playback_update(f.room,true)
    f.props['demuxer-cache-duration']=observed.jump+.65
    f.props['demuxer-cache-state']={['cache-end']=2+observed.jump+1.15}
    f.room.state.status='playing';f.room.state.clock.paused=false
    f.room.state.clock.presentation_position=34000+observed.jump*1000
    f.now=13.25;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and math.abs(f.props['time-pos']-2-observed.jump)<.000001,
        'A resumed forward correction remains available once the demuxer reserve can survive it')
end

local function deferred_resume()
    local f=fixture();f.room.state.watch.speed=1000;f:load();f.now=12
    f.room.state.status='buffering';f.room.state.clock.paused=true
    f.props['demuxer-cache-duration']=.9
    f.X.watch_playback_update(f.room,true)
    f.room.state.status='playing';f.room.state.clock.paused=false
    f.room.state.clock.presentation_position=34500
    f.now=12.25
    local before=#f.commands
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before and not f.props.pause,
        'A resumed clock must leave a half-second correction pending until its reserve is available')
    return f,before
end

do
    local f,before=deferred_resume()
    for _,blocked in ipairs({'low_buffer','seeking','cache_pause'}) do
        f.props['demuxer-cache-duration']=blocked=='low_buffer' and 1.09 or 1.2
        f.props.seeking=blocked=='seeking';f.props['paused-for-cache']=blocked=='cache_pause'
        f.now=f.now+.25;f.X.watch_playback_update(f.room,true)
        assert(#f.commands==before and not f.props.pause,
            'A deferred resume must keep the existing correction safeguards: '..blocked)
    end
    f.props.seeking=false;f.props['paused-for-cache']=false;f.now=f.now+.25
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and f.props['time-pos']==2.5 and #f.sent==0,
        'The first safe refill after resume must align the guest without another shared pause')
    f.now=f.now+1.25;f.room.state.clock.presentation_position=35000
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1,
        'Completing a deferred resume must not turn later small clock drift into repeated seeks')
end

do
    local f,before=deferred_resume()
    f.props['time-pos']=2.45;f.now=12.5
    f.X.watch_playback_update(f.room,true)
    f.props['demuxer-cache-duration']=1.2;f.room.state.clock.presentation_position=34950;f.now=13.5
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before,
        'Reaching the resumed frame through normal playback must clear deferred alignment')
end

do
    local f,before=deferred_resume()
    f.room.state.status='paused';f.room.state.clock.paused=true
    f.props['demuxer-cache-duration']=.1;f.now=12.5
    f.X.watch_playback_update(f.room,true)
    assert(f.props.pause and #f.commands==before,
        'A new shared pause must hold the player while its target is still unavailable')
    f.room.state.clock.presentation_position=34000;f.now=12.75
    f.X.watch_playback_update(f.room,true)
    f.room.state.status='playing';f.room.state.clock.paused=false;f.now=13
    f.X.watch_playback_update(f.room,true)
    f.props['demuxer-cache-duration']=1.2;f.room.state.clock.presentation_position=34500;f.now=14.25
    f.X.watch_playback_update(f.room,true)
    assert(not f.props.pause and #f.commands==before,
        'A new aligned pause and resume must discard the prior deferred correction')
end

do
    local f=deferred_resume()
    f.room.state.epoch='8';f.room.state.clock.source_start=60000;f.room.state.clock.presentation_position=60000
    f.now=12.5;f.X.watch_playback_update(f.room,true)
    f.props['demuxer-start-time']=10;f.props['time-pos']=0
    f.X.watch_playback_loaded()
    local before=#f.commands
    f.props['demuxer-cache-duration']=1.2;f.room.state.clock.presentation_position=60500;f.now=14
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before,
        'A replacement stream must not inherit deferred alignment from the prior epoch')
end

do
    local f=fixture();f.room.state.watch.speed=1000;f:load();f.now=12
    f.props['demuxer-cache-duration']=.9
    f.room.state.clock.presentation_position=35200
    local before=#f.commands
    for _=1,80 do
        f.X.watch_playback_update(f.room,true)
        assert(f.props.speed==1.025,'A buffered guest beyond the hard-seek threshold must retain bounded soft catch-up')
        f.props['time-pos']=f.props['time-pos']+f.props.speed*.25
        f.room.state.clock.presentation_position=f.room.state.clock.presentation_position+250
        f.now=f.now+.25
    end
    local _,_,position=f.X.watch_media()
    assert(math.abs(f.room.state.clock.presentation_position/1000-position-.7)<.000001
        and #f.commands==before and #f.sent==0,
        'A 1.2-second lag must improve over twenty seconds without consuming the cache in a hard seek or forwarding controls')
end

for _,blocked in ipairs({'low_buffer','seeking','cache_pause','pause'}) do
    local f=fixture();f.room.state.watch.speed=1000;f:load();f.now=12
    f.room.state.clock.presentation_position=35200
    f.props['demuxer-cache-duration']=blocked=='low_buffer' and .599 or .9
    f.props.seeking=blocked=='seeking';f.props['paused-for-cache']=blocked=='cache_pause'
    if blocked=='pause' then f.room.state.clock.paused=true end
    local before=#f.commands
    f.X.watch_playback_update(f.room,true)
    assert(f.props.speed==1 and #f.commands==before,
        'Large-drift catch-up must wait for cache, decoder recovery and the host pause: '..blocked)
    assert(f.props.pause==(blocked=='pause'),'Soft correction must preserve the authoritative pause state')
end

do
    local f=fixture();f:load();f.now=12
    f.props['demuxer-cache-duration']=.9
    f.room.state.clock.presentation_position=34500
    f.X.watch_playback_update(f.room,true)
    assert(math.abs(f.props.speed-1.5*1.025)<.000001,
        'Small forward drift keeps the existing correction relative to shared speed')
    f.props['demuxer-cache-duration']=.2
    f.now=12.1;f.X.watch_playback_update(f.room,true)
    assert(math.abs(f.props.speed-1.5*1.025)<.000001,
        'Extending large-drift correction must not add a new cache threshold to existing small-drift behavior')
    f.room.state.clock.presentation_position=33500;f.props['demuxer-cache-duration']=0
    f.now=12.25;f.X.watch_playback_update(f.room,true)
    assert(math.abs(f.props.speed-1.5*.975)<.000001,
        'Slowing a slightly ahead guest keeps the existing backward correction')
    f.room.state.clock.presentation_position=34000
    f.now=12.5;f.X.watch_playback_update(f.room,true)
    assert(f.props.speed==1.5,'An aligned guest returns to the exact shared speed')
    f.room.state.track.live=true;f.room.state.clock.presentation_position=35500
    f.now=12.75;f.X.watch_playback_update(f.room,true)
    assert(f.props.speed==1.5,'Live playback does not acquire source-position catch-up')
end

do
    local f=fixture();f:load();f.now=12
    f.room.state.clock.presentation_position=35500
    f.props['demuxer-cache-duration']=3
    f.props['demuxer-cache-state']={['cache-end']=2.9}
    local before=#f.commands
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before,'A shorter known cache edge must still bound a playing correction')
    f.room.state.clock.presentation_position=32500
    f.props['demuxer-cache-duration']=0;f.props['demuxer-cache-state']={['cache-end']=2}
    f.now=12.25;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and f.props['time-pos']==.5,
        'Preserving the forward reserve must not suppress an existing backward correction')
end

do
    local f=fixture();f:load();f.now=12
    f.room.state.status='buffering';f.room.state.clock.paused=true
    f.room.state.clock.presentation_position=34500
    f.props['demuxer-cache-duration']=.4
    local before=#f.commands
    for _=1,10 do f.X.watch_playback_update(f.room,true);f.now=f.now+.24 end
    assert(#f.commands==before and f.props.pause,
        'A held frame must wait for a buffered target instead of repeating out-of-buffer seeks')
    f.props['demuxer-cache-duration']=1.2
    f.X.watch_playback_update(f.room,true)
    assert(f.props['time-pos']==2.5 and f.props.pause,'The shared paused frame aligns after data arrives')
    f.room.state.epoch='8';f.room.state.clock.source_start=60000;f.room.state.clock.presentation_position=60000
    f.props['demuxer-cache-duration']=0
    f.X.watch_playback_update(f.room,true)
    f.props['demuxer-start-time']=10;f.props['time-pos']=2
    f.X.watch_playback_loaded()
    assert(f.props['time-pos']==0,
        'Explicit new-epoch source alignment must not be suppressed by the automatic correction guard')
end

do
    local f=fixture();f:load();f.now=12
    f.room.state.status='buffering';f.room.state.clock.paused=true
    f.room.state.clock.source_start=250;f.room.state.clock.presentation_position=8042
    f.props['time-pos']=.063;f.props['demuxer-start-time']=14.978667
    f.props['demuxer-cache-duration']=3
    local before=#f.commands
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and math.abs(f.props['time-pos']-2.813333)<.000001 and f.props.pause,
        'A readiness hold aligns its buffered target even when drift plus future reserve exceeds the cache cap')
    f.props['demuxer-cache-duration']=.249667
    assert(not f.X.watch_playback_feedback(f.room).ready and f.props.pause,
        'Consuming the alignment buffer keeps the guest paused until normal readiness refills')
    f.props['demuxer-cache-duration']=.7
    assert(f.X.watch_playback_feedback(f.room).ready and f.props.pause,
        'Refilled readiness alone does not unpause the authoritative shared clock')
    f.room.state.status='playing';f.room.state.clock.paused=false
    f.now=12.25;f.X.watch_playback_update(f.room,true)
    assert(not f.props.pause and #f.sent==0,'The shared clock releases the aligned guest without a new control')
end

do
    local f=fixture();f:load();f.now=12
    f.room.state.status='paused';f.room.state.clock.paused=true
    f.room.state.clock.source_start=250;f.room.state.clock.presentation_position=4708
    f.props['time-pos']=1.313;f.props['demuxer-start-time']=9.978667
    f.props['demuxer-cache-duration']=3.008
    local before=#f.commands
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before,'Without an end timestamp, the shorter reported cache remains a conservative limit')
    f.props['demuxer-cache-state']={['cache-end']=4.779333}
    f.now=12.25;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and math.abs(f.props['time-pos']-4.479333)<.000001 and f.props.pause,
        'A held correction includes the buffered decoder lead omitted from demuxer-cache-duration')
    f.props['time-pos']=1.313;f.props['demuxer-cache-state']={['cache-end']=4.3}
    f.now=12.5;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1,'A known cache end before the target must still block an out-of-buffer correction')
end

do
    local f=fixture();f:load();f.now=12
    f.room.state.status='paused';f.room.state.clock.paused=true
    f.room.state.clock.presentation_position=36875
    f.props['demuxer-cache-duration']=3.008
    local before=#f.commands
    f.props.seeking=true
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before,'A deliberate pause must still wait for an in-flight seek')
    f.props.seeking=false;f.now=12.25
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and math.abs(f.props['time-pos']-4.875)<.001 and f.props.pause,
        'A deliberate shared pause aligns to an available frame without requiring future playback reserve')
    assert(f.sent[1]==nil,'Paused-frame alignment must not issue another shared control')
end

do
    local f=fixture();f:load();f.now=12
    f.room.state.status='paused';f.room.state.clock.paused=true
    f.room.state.track.duration=35000;f.room.state.clock.presentation_position=34900
    f.props['demuxer-cache-duration']=1
    f.X.watch_playback_update(f.room,true)
    assert(math.abs(f.props['time-pos']-2.9)<.001 and f.props.pause,
        'A paused frame near EOF must not wait for a reserve beyond the source duration')
end

do
    local f=fixture();f:load();f.now=12
    f.props['paused-for-cache']=true;f.props['demuxer-cache-duration']=0
    local before=#f.commands
    for _,t in ipairs({12,15,21.9}) do f.now=t;f.X.watch_playback_update(f.room,true) end
    assert(#f.commands==before,'Brief stalls must not cause another stream load')
    f.now=22.1;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and f.commands[#f.commands][1]=='loadfile','Empty stuck decoder reopens once')
    assert(#f.sent==0,'Guest recovery must not seek the host')
end

do
    local f=fixture();f:load();f.now=12
    f.props['demuxer-cache-state']={eof=true,['cache-end']=2.3}
    f.props['demuxer-cache-duration']=.3
    local feedback=f.X.watch_playback_feedback(f.room)
    assert(not feedback.ready and feedback.starved,
        'A prematurely ended HLS demuxer is not a ready guest, even before buffered frames drain')
    local before=#f.commands
    f.X.watch_playback_update(f.room,true);f.now=12.5
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before,'A failed stream retry retains its bounded delay')
    f.now=13.01;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and f.commands[#f.commands][1]=='loadfile'
        and f.commands[#f.commands][2]:find('/audio/7/',1,true) and f.room.state.epoch=='7',
        'A prematurely ended stream reloads the same epoch in the existing player')
    assert(#f.sent==0,'Delivery recovery must not request a shared seek or change quality')
end

do
    local f=fixture();f:load();f.now=12
    f.props['demuxer-cache-state']={eof=true,['cache-end']=2.3};f.props['demuxer-cache-duration']=.3
    local before=#f.commands
    f.X.watch_playback_update(f.room,true)
    f.props['demuxer-cache-state']={eof=false};f.props['demuxer-cache-duration']=1.2
    f.now=13.01;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before and f.X.watch_playback_feedback(f.room).ready,
        'Demuxer recovery during the retry grace period cancels a now-unnecessary reload')
end

do
    local f=fixture();f:load();f.now=12
    f.room.state.status='paused';f.room.state.clock.paused=true
    f.props['demuxer-cache-state']={eof=true,['cache-end']=2.3};f.props['demuxer-cache-duration']=.3
    local before=#f.commands
    f.X.watch_playback_update(f.room,true);f.now=14;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before and f.props.pause,
        'A deliberately paused frame stays loaded if the stopped producer reaches demuxer EOF')
    f.room.state.status='buffering'
    f.X.watch_playback_update(f.room,true);f.now=15.01;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1 and f.commands[#f.commands][1]=='loadfile',
        'A readiness hold still recovers premature EOF without waiting for its clock to resume')
end

do
    local f=fixture();f:load();f.now=12
    f.room.state.track.duration=35050
    f.props['demuxer-cache-state']={eof=true,['cache-end']=3}
    f.props['demuxer-cache-duration']=.3
    local before=#f.commands
    f.X.watch_playback_update(f.room,true);f.now=14;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before and not f.X.watch_playback_feedback(f.room).starved,
        'A complete finite stream includes frames already handed to decoders when checking its end')
    f.room.state.track.duration=120000;f.props['demuxer-cache-state']={eof=true}
    f.now=15;f.X.watch_playback_update(f.room,true);f.now=17;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before,
        'Without a cache-end timestamp, demuxer EOF alone cannot prove a truncated source')
end

do
    local f=fixture();f:load();f.now=12
    f.props['eof-reached']=true;f.props['demuxer-cache-duration']=0
    assert(not f.X.watch_playback_feedback(f.room).ready,
        'Drained decoder EOF far before the source end must not be reported as ready')
    f.room.state.track.duration=34050
    local before=#f.commands
    f.X.watch_playback_update(f.room,true);f.now=14;f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before and f.X.watch_playback_feedback(f.room).ready,
        'The actual final source frame stays loaded without a delivery retry')
end

do
    local f=fixture();f:load()
    f.props.path='/media/new-choice.mkv'
    local count=#f.commands
    assert(f.X.watch_playback_start()==false and f.left_restore==false)
    assert(f.props.path=='/media/new-choice.mkv' and #f.commands==count,
        'Opening a different file leaves the room without restoring over that choice')
end

do
    local f=fixture()
    f.room.state.subtitles={
        primary={id=2,title='English',cues={{start=33000,['end']=37000,text='A & <literal>'}}},
        secondary={id=3,title='Japanese',cues={{start=33000,['end']=37000,text='日本語'}}}}
    f:load()
    assert(type(f.props.sid)=='number' and type(f.props['secondary-sid'])=='number'
        and f.props.sid~=f.props['secondary-sid'],'Both text subtitle roles need independent native tracks')
    local documents={}
    for _,command in ipairs(f.commands) do if command[1]=='sub-add' then documents[#documents+1]=command[2] end end
    assert(#documents==2 and documents[1]:find('A &amp; &lt;literal&gt;',1,true))
    assert(documents[1]:find('00:00:01.200',1,true) and documents[2]:find('00:00:00.700',1,true),
        'Source timestamps and independent delays must map onto the loaded HLS clock')
    assert(#f.sent==0,'Loading two subtitle tracks must not echo track selection commands')
end

do
    local f=fixture();f:load()
    local text,hits={},{}
    f.env.prefs={panel_opacity=80};f.env.C={pearl='white',black='black'}
    f.env.txt=function(_,_,value) text[#text+1]=value end
    f.env.hit=function(id) hits[id]=true end
    f.X.closed_track=function() end
    load_module('kairo-modules/system/media/playback_controls.lua',f.env)
    f.props.speed=1.5375;f.room.state.interactive=false
    f.X.panel_controls(0,0,400,false)
    assert(text[2]=='SPEED 1.50x' and hits['volume-control'] and not hits['speed-control'],
        'The player bar shows shared speed, hides drift correction, and keeps local volume in host-only rooms')
    f.room.state.interactive=true;f.X.panel_controls(0,0,400,false)
    assert(hits['speed-control'],'Interactive rooms expose the normal shared speed slider')
end

do
    local f=fixture();f.room.state.watch.speed=1000;f:load()
    if f.X.watch_internal_seek() then f.events.seek() end
    f.now=12;f.delay_seek_events=true
    f.room.state.clock.presentation_position=35200
    f.props['demuxer-cache-duration']=3
    local before=#f.commands
    f.X.watch_playback_update(f.room,true)
    assert(#f.commands==before+1,'A buffered guest should issue its alignment correction')
    assert(f.X.watch_internal_seek(),'The correction remains pending until its native event arrives')
    f.now=13.2
    f.events.seek()
    assert(#f.commands==before+1 and f.toast==nil,
        'A delayed correction notification must not be mistaken for guest input or cause a seek loop')
    f.events['playback-restart']()
    assert(not f.X.watch_internal_seek(),'The restart after the delayed event clears the pending correction')
end

print('Native Watch: main-player loading, source clock, controls, subtitles, queue restoration and history guards passed')

do
    -- All read/play commands here are mocks. Assign native playlist-entry IDs
    -- to mirror mpv's runtime restore identity; no fixture media actually opens.
    local function restore_fixture(kind, mode)
        local f=fixture()
        if mode=='shared-path' then
            f.props.playlist[2].filename='room-audio-fixture'
            f.props.path=f.props.playlist[2].filename
        end
        if kind=='music' then
            f.room.watch=false
            assert(f.X.room_playback_enter(f.room,true))
            assert(f.X.room_music_source(f.room,'room-audio-fixture'))
            f.env.mp.command_native({name='loadfile',url='room-audio-fixture',flags='replace',options={}})
        else f:load() end
        local native=f.env.mp.command_native
        local next_id=200
        f.env.mp.command_native=function(cmd)
            local result=native(cmd)
            if cmd.name=='loadfile' and cmd.flags=='append' and result then
                local index=#f.props.playlist-1
                next_id=next_id+1
                f.props['playlist/'..index..'/id']=next_id
                f.props.playlist[index+1].id=next_id
                if mode~='property' then return {playlist_entry_id=next_id} end
            end
            return result
        end
        local command=f.env.mp.commandv
        if mode=='refused' then
            f.env.mp.commandv=function(name,...)
                if name=='playlist-play-index' then return false end
                return command(name,...)
            end
        end
        f.displaced=f.props.path
        local r=f.room
        f.room=nil
        f.X.watch_playback_stop(r,true)
        return f
    end
    for _,kind in ipairs({'music','watch'}) do
        local failure=restore_fixture(kind)
        local saved=failure.X.watch_saved_session()
        assert(saved and #saved.queue==2 and saved.index==1 and saved.position==42,
            'resume/quit may read the rebuilt native queue while the restore is pending')
        saved.queue[1].filename='modified fixture'
        assert(failure.props.playlist[1].filename~='modified fixture','saved queue stays detached')
        failure.events['end-file']({reason='stop',playlist_entry_id=180})
        assert(failure.X.watch_restoring(),'late room stop must not consume the restored entry')
        failure.props.path=failure.displaced
        assert(failure.X.watch_playback_loaded()==false and failure.X.watch_restoring(),
            'late room file-loaded must not consume the pending restore')
        failure.props.path=nil
        failure.events['end-file']({reason='error',playlist_entry_id=202})
        assert(not failure.X.watch_restoring() and not failure.X.watch_saved_session(),
            'failed intended entry must release restoration state')
        assert(#failure.props.playlist==2,'failed restore must not clear the saved playback queue')
        failure.props.path='/fixture/new-media'
        failure.props.pause=false;failure.props['time-pos']=0
        assert(failure.X.watch_playback_loaded()==false and not failure.props.pause and failure.props['time-pos']==0,
            'a different file after failure must not inherit the old seek or pause')

        local wrong=restore_fixture(kind)
        wrong.props['playlist/1/id']=300
        wrong.props.pause=false;wrong.props['time-pos']=0
        assert(wrong.props.path=='/media/second.mkv')
        assert(wrong.X.watch_playback_loaded()==false and not wrong.X.watch_restoring() and
            not wrong.props.pause and wrong.props['time-pos']==0,
            'reopening the same path at another playlist ID must not consume the old seek')

        local success=restore_fixture(kind,'property')
        assert(success.X.watch_playback_loaded()==false and not success.X.watch_restoring() and
            success.props.pause and success.props['time-pos']==42,
            'the intended loaded entry still receives the exact pause and position')

        local redirect=restore_fixture(kind)
        redirect.events['end-file']({reason='redirect',playlist_entry_id=202,playlist_insert_id=301})
        assert(redirect.X.watch_restoring(),'a known redirect must transfer the pending entry identity')
        redirect.props['playlist/1/id']=301
        redirect.props.path='/fixture/redirected-media'
        assert(redirect.X.watch_playback_loaded()==false and not redirect.X.watch_restoring() and
            redirect.props.pause and redirect.props['time-pos']==42,
            'redirected expected entry retains the legitimate restoration')

        if kind=='music' then
            local shared=restore_fixture(kind,'shared-path')
            assert(shared.props.path==shared.displaced)
            assert(shared.X.watch_playback_loaded()==false and not shared.X.watch_restoring()
                and shared.props.pause and shared.props['time-pos']==42,
                'same URL is still a valid saved entry when its new playlist ID matches')
        end

        local refused=restore_fixture(kind,'refused')
        assert(not refused.X.watch_restoring() and #refused.props.playlist==2,
            'a refused playlist selection leaves the saved queue but no stale restore gate')
    end
    print('Music and Watch recovery: scoped restore, terminal failure, stale events, redirect, and no accidental seek passed')
end
