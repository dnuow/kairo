"""Exercise Jams in disposable mpv profiles, locally or over a test relay."""
import argparse
from array import array
import base64
from contextlib import contextmanager
import json
import math
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from unittest import mock
from urllib.error import HTTPError
from urllib.request import Request, urlopen
import wave
import zlib

from tools.kairo_jam_relay import GUEST_LEASE, MAX_GUESTS, Handler, Relay, RequestError, Room
from tools.kairo_jams_peer import expand_invite, make_invite

ROOT = Path(__file__).resolve().parents[1]
MPV = shutil.which("mpv.exe") or shutil.which("mpv")
DRIVER = """
local root=os.getenv('JAM_FIXTURE')
local role=os.getenv('JAM_ROLE')
local direct_fixture=os.getenv('JAM_DIRECT_FIXTURE')
local util=require'mp.utils'
local function mark(name,text)
    local file=assert(io.open(root..'/'..name,'wb'))
    file:write(text or 'ok');file:close()
end
local function read_marker(name)
    local file=io.open(root..'/'..name,'rb')
    if not file then return end
    local value=file:read('*a');file:close();return value
end
-- A busy renderer can delay the script's seek/restart notifications beyond
-- the old fixed acknowledgement window without changing the command's owner.
if role=='guest' and os.getenv('JAM_DELAY_WATCH_EVENTS') then
    local register=mp.register_event
    mp.register_event=function(name,callback)
        if name=='seek' or name=='playback-restart' then
            return register(name,function(event)
                mp.add_timeout(tonumber(os.getenv('JAM_DELAY_WATCH_EVENTS')),function() callback(event) end)
            end)
        end
        return register(name,callback)
    end
end
local native=mp.command_native_async
local starts=0
local before_outage
local watch=os.getenv('JAM_WATCH')=='1'
local host_loads=0
local watch_menu_pause
local encoder_starts=0
local host_timing_enabled=role=='host' and os.getenv('JAM_HOST_TIMING')=='1'
local host_timing_origin=mp.get_time()
local host_timing_X,host_encoder_start
local observe_watch_state=role=='guest' and os.getenv('JAM_WATCH_STATE_PROBE')=='1'
local state_request_sequence,state_reply,observed_watch_state=0,nil,nil
local function packed(...) return {n=select('#',...),...} end
local fixture_setup
local subtitle_properties={'speed','sid','secondary-sid','sub-visibility','secondary-sub-visibility',
    'sub-delay','secondary-sub-delay','sub-pos','secondary-sub-pos'}
local function apply_subtitle_properties(values)
    for _,name in ipairs(subtitle_properties) do
        if values[name]~=nil then mp.set_property_native(name,values[name]) end
    end
end
local setup_path=os.getenv('JAM_SOURCE_SETUP')
if setup_path then
    local file=assert(io.open(setup_path,'rb'))
    local setup=assert(util.parse_json(file:read('*a')));file:close()
    fixture_setup=setup
    mp.add_hook('on_load',5,function()
        if mp.get_property('path')~=setup.url then return end
        if setup.headers then mp.set_property_native('file-local-options/http-header-fields',setup.headers) end
        if setup.user_agent then mp.set_property('file-local-options/user-agent',setup.user_agent) end
        if setup.referrer then mp.set_property('file-local-options/referrer',setup.referrer) end
        if setup.title then mp.set_property('file-local-options/force-media-title',setup.title) end
        if setup.vid then mp.set_property('file-local-options/vid',tostring(setup.vid)) end
        if setup.aid then mp.set_property('file-local-options/aid',tostring(setup.aid)) end
        if setup.opened_url then mp.set_property('stream-open-filename',setup.opened_url) end
        if setup.metadata then
            mp.set_property_native('user-data/mpv/ytdl/json-subprocess-result',
                {status=0,stdout=util.format_json(setup.metadata)})
        end
        if setup.resolver_executable then
            mp.set_property('user-data/mpv/ytdl/path',setup.resolver_executable)
        end
    end)
end
mp.command_native_async=function(spec,callback)
    local args=spec.args or {}
    local encoder_index
    local delay=tonumber(os.getenv('JAM_DELAY_STATE'))
    if delay and role=='guest' and spec.name=='subprocess' and args[#args] and args[#args]:match('/state$') then
        local done=callback
        callback=function(...)
            local reply=packed(...)
            mp.add_timeout(delay,function() done((table.unpack or unpack)(reply,1,reply.n)) end)
        end
    end
    if observe_watch_state and spec.name=='subprocess' and args[#args]
        and args[#args]:match('/state$') then
        local method
        for i,arg in ipairs(args) do if arg=='--request' then method=args[i+1] end end
        if method=='GET' then
            state_request_sequence=state_request_sequence+1
            local request={started=mp.get_time(),sequence=state_request_sequence}
            local done=callback
            callback=function(...)
                request.received=mp.get_time()
                local previous=state_reply;state_reply=request
                local result=packed(pcall(done,...))
                state_reply=previous
                if not result[1] then error(result[2],0) end
                return (table.unpack or unpack)(result,2,result.n)
            end
        end
    end
    if fixture_setup and args[1]==fixture_setup.resolver_executable then
        table.insert(args,2,fixture_setup.resolver_script)
    end
    if role=='host' and spec.name=='subprocess' then
        for _,arg in ipairs(args) do
            if arg=='-hls_segment_filename' then
                encoder_starts=encoder_starts+1
                encoder_index=encoder_starts
                if host_timing_enabled then
                    local room=host_timing_X and host_timing_X.jam_room()
                    local encoder=room and room.encoder or {}
                    host_encoder_start={seconds=mp.get_time()-host_timing_origin,
                        epoch=room and room.epoch,produced_end=encoder.produced_end,
                        published_end=encoder.published_end}
                end
                mark('encoder-'..encoder_starts,util.format_json(args))
                break
            end
        end
    end
    if encoder_index then
        local done=callback
        callback=function(ok,result)
            mark('encoder-result-'..encoder_index,util.format_json({ok=ok,result=result}))
            if done then done(ok,result) end
        end
    end
    if role=='guest' and spec.name=='subprocess' then
        if args[#args] and args[#args]:match('/state$') and read_marker('offline') then
            mp.add_timeout(.05,function() callback(false,nil) end)
            return -1
        end
        local video,copy=false,false
        for _,arg in ipairs(args) do
            if arg:find('jam_volume%-stream=') then video=true end
            if arg=='--script-opts-append=jam_volume-copy=yes' then copy=true end
        end
        if video or copy or (args[#args] and args[#args]:match('/live%.m3u8$')) then
            starts=starts+1
            if os.getenv('JAM_STUCK_COPY')=='1' and copy then
                -- Keep the decoder, metadata and starting position but never release startup pause.
                for i,arg in ipairs(args) do
                    if arg=='--script-opts-append=jam_volume-copy=yes' then
                        args[i]='--script-opts-append=jam_volume-copy=no'
                    end
                end
                mark('held-copy',tostring(starts))
            end
            if direct_fixture and args[#args]:match('^https://') then
                table.insert(args,2,'--script='..root..'/direct-source.lua')
            end
            table.insert(args,2,'--ao=null')
            if video then table.insert(args,2,'--vo=null') end
            table.insert(args,2,'--script='..root..'/decoded.lua')
            table.insert(args,2,'--script-opts=jam_probe_index='..starts)
            table.insert(args,2,'--log-file='..root..'/listener-'..starts..'.log')
        end
    end
    return native(spec,callback)
end
local c=dofile(mp.command_native({'expand-path','~~/scripts/kairo.lua'}))
local X=c.X
if os.getenv('JAM_STUCK_COPY')=='1' then
    local set_pause=mp.set_property_bool
    mp.set_property_bool=function(key,val)
        local r=X.jam_room()
        if r and r.native_music and r.music_copy_id and key=='pause' and not val then
            mark('held-copy',tostring(starts));return true
        end
        return set_pause(key,val)
    end
    local log=X.activity_log
    X.activity_log=function(area,event,detail,level)
        log(area,event,detail,level)
        if area=='Jams' and event=='Switching to live audio' then mark('audio-reason',detail) end
    end
end
host_timing_X=X
if observe_watch_state then
    local function fields(source,names)
        if type(source)~='table' then return end
        local result={}
        for _,name in ipairs(names) do
            local value=source[name]
            if type(value)=='string' or type(value)=='boolean' or type(value)=='number'
                and value==value and math.abs(value)<1e9 then result[name]=value end
        end
        return result
    end
    local update=X.watch_playback_update
    X.watch_playback_update=function(room,received,...)
        if received and state_reply and type(room.state)=='table' then
            local state=room.state
            local safe=fields(state,{'epoch','status','state_age_ms'})
            safe.clock=fields(state.clock,{'source_start','offset','presentation_position','paused','version'})
            safe.track=fields(state.track,{'duration'})
            safe.watch=fields(state.watch,{'speed'})
            safe.quality=fields(state.quality,{'mode','profile','reason','width','height','fps','video_kbps','audio_kbps'})
            observed_watch_state={room=room,raw=state,state=safe,received=state_reply.received,
                request_seconds=state_reply.received-state_reply.started,sequence=state_reply.sequence}
        end
        return update(room,received,...)
    end
    _G.kairo_watch_probe_observation=function()
        local seen=observed_watch_state
        local room=X.jam_room()
        if not seen or room~=seen.room or room.state~=seen.raw then return end
        local now=mp.get_time()
        local state,clock=room.state,room.state.clock or {}
        local target=tonumber(clock.presentation_position)
        if target then
            target=target/1000
            if clock.paused~=true and state.status=='playing' and not room.offline then
                local speed=math.max(.25,math.min(4,(tonumber((state.watch or {}).speed) or 1000)/1000))
                target=target+math.max(0,math.min(2,now-(room.track_at or now)
                    +(tonumber(state.state_age_ms) or 0)/1000))*speed
            end
            local duration=(tonumber((state.track or {}).duration) or 0)/1000
            target=duration>0 and math.max(0,math.min(duration,target)) or math.max(0,target)
        end
        return {state=seen.state,request_seconds=seen.request_seconds,
            receipt_age_seconds=now-seen.received,request_sequence=seen.sequence,
            predicted_target_seconds=target}
    end
end
local prior_watch_session,restore_probe
local passed={}
if role=='guest' then
    local enter=X.watch_playback_enter
    local attached=false
    local enter_room=X.room_playback_enter
    X.room_playback_enter=function(room,music)
        if music and not prior_watch_session then
            prior_watch_session={path=mp.get_property('path'),position=mp.get_property_number('time-pos')}
        end
        return enter_room(room,music)
    end
    if os.getenv('JAM_HEALTH_PROBE') then
        -- Simulate a lost output endpoint with real decoding still in progress.
        -- Only the test player sees this, the OS device remains untouched.
        local number,command=c.gn,mp.commandv
        c.gn=function(key,default)
            if key=='audio-out-params/samplerate' and read_marker('lose-output') then return default end
            return number(key,default)
        end
        mp.commandv=function(name,...)
            if name=='ao-reload' and read_marker('lose-output') then
                os.remove(root..'/lose-output')
                mark('reloaded-output',tostring(mp.get_property_bool('mute')))
            end
            return command(name,...)
        end
    end
    local music_source=X.room_music_source
    X.room_music_source=function(room,url)
        if not attached then attached=true;dofile(root..'/decoded.lua') end
        starts=starts+1
        kairo_probe_reset(starts)
        mark('native-music-player',tostring(util.getpid()))
        return music_source(room,url)
    end
    X.watch_playback_enter=function(room)
        if not attached then
            attached=true;starts=1
            dofile(root..'/decoded.lua')
            mark('native-watch-player',tostring(util.getpid()))
        end
        if not room.native_watch then
            -- Native decoding can finish before the next consume timer tick.
            -- Publish its room address before the main player starts loading it.
            mark('guest-url',room.url)
            passed['guest-url']=true
            -- enter is idempotent; retain the first saved session if later
            -- stream updates attach to the same native Watch player again.
            prior_watch_session={path=mp.get_property('path'),playlist=mp.get_property_native('playlist'),
                index=mp.get_property_number('playlist-pos'),position=mp.get_property_number('time-pos'),
                speed=mp.get_property_number('speed')}
            mark('prior-watch-session',util.format_json(prior_watch_session))
        end
        return enter(room)
    end
end
mp.register_event('seek',function()
    if restore_probe and mp.get_property('path')==restore_probe.path then
        restore_probe.seek=true;restore_probe.restarted=false;restore_probe.stable_at=nil
    end
end)
mp.register_event('playback-restart',function()
    if restore_probe and mp.get_property('path')==restore_probe.path
        and (restore_probe.seek or (restore_probe.position or 0)<=0) then
        restore_probe.restarted=true;restore_probe.stable_at=nil
    end
end)
local function once(key,value)
    if not passed[key] then passed[key]=true;mark(key,value) end
end
local languages={'English only','Japanese only','EN / JP','JP / EN','Português'}
local sizes={{1920,1080},{700,430},{450,720}}
local function draw_room()
    c.hits={};X.draw_jams()
    local controls={}
    for _,control in ipairs(c.hits) do controls[control.id]=control end
    return controls
end
local function check_lobby(video)
    local rows=c.get_list()
    assert(#rows==2,'Each lobby must have exactly Start and Join')
    assert(rows[1].e==(video and 'Start watching' or 'Start Jam'))
    assert(rows[2].e==(video and 'Join room' or 'Join Jam'))
    local controls=draw_room()
    assert(controls.row1 and controls.row2 and not controls.row3,'Lobby controls are missing or mixed')
    assert(not controls['jam-copy-invite'] and not controls['jam-play-pause']
        and not controls['jam-watch-seek'] and not controls['jam-offer'],
        'Another kind of room leaked into this lobby')
end
local function inspect_room_modes(r)
    if passed['room-ui'] then return end
    local expected=r.watch and 'watch-together' or 'jams'
    if r.watch and role=='guest' then
        assert(c.mode=='panel','Joining video must land on the normal player surface')
        X.jam_open(true)
    elseif role=='guest' then
        assert(c.mode=='music','Joining a Music Jam must open the Music player')
        X.jam_open()
    else
        assert(c.mode==expected,'Joined invite must route to its actual room kind')
        local origin=watch and 'panel' or 'music'
        c.back()
        assert(c.mode==origin,'Back must return to the playback that opened the room')
        X.jam_open(r.watch)
    end
    for _,language in ipairs(languages) do
        c.prefs.language=language
        for _,size in ipairs(sizes) do
            assert(c.layout(size[1],size[2]))
            local controls=draw_room()
            assert(#c.get_list()==0 and not controls['scroll-jams'],'Room tabs must leave the playback queue in the player')
            if r.watch then
                assert(not controls['jam-offer'] and not controls['jam-queue-switch'],
                    'Watch Together must not expose music queue actions')
                assert(X.jam_music_media()==nil,'A video room must not replace the Music canvas')
            end
            for _,control in ipairs(c.hits) do
                assert(control.x>=0 and control.y>=0 and control.x+control.w<=c.W
                    and control.y+control.h<=c.H,language..': '..tostring(control.id)
                    ..' room control is outside '..c.W..'x'..c.H..': '
                    ..control.x..','..control.y..','..control.w..','..control.h)
            end
            if not r.watch and role=='guest' then
                local player=assert(controls['jam-music-player'],'Room must offer a route back to the Music player')
                player.fn();assert(c.mode=='music')
                c.hits={};X.draw_music()
                local music={}
                for _,control in ipairs(c.hits) do music[control.id]=control end
                assert(music['music-jams'] and music['volume-control'] and music['music-jam-leave'])
                assert(not music['music-stop'] and not music['music-queue-clear-all'] and not music['music-auto-dj']
                    and not music['music-repeat'] and not music['music-shuffle'] and not music['music-favorite']
                    and not music['speed-control'] and not music['music-queue-url'],
                    'Guest Music exposed actions for the local player or queue')
                for _,control in ipairs(c.hits) do
                    assert(control.x>=0 and control.y>=0 and control.x+control.w<=c.W
                        and control.y+control.h<=c.H,language..': guest Music control is outside the viewport: '..control.id)
                    if not r.state.interactive then
                        -- Rows may offer Copy title. Mutation controls must stay unavailable.
                        local track=control.id:match('^music%-track')
                        assert(not control.id:match('^jam%-music%-row%-')
                            and (not track or (control.id:match('^music%-track%d+$') and control.context_provider))
                            and control.id~='jam-music-add' and control.id~='jam-music-seek',
                            'Read-only guests must not expose shared queue mutations or seeking')
                    end
                end
                if not r.state.interactive then
                    for _,item in ipairs(r.state.queue) do
                        local actions=X.jam_guest_context_actions(r,item.id)
                        for i=1,4 do
                            assert(actions[i] and actions[i].enabled()==false and actions[i].fn()==false,'guest queue mutation')
                        end
                    end
                end
                local details=X.music_details_rows()
                for i,key in ipairs({'title','artist','album'}) do
                    local value=r.state.track and r.state.track[key]
                    if key=='artist' then value=X.music_tag_list(value) end
                    local expected=value and value:find('%S') and value or '—'
                    assert(details[i].sub==expected,
                        'Guest details must use the shared track metadata: '..key)
                end
                assert((music['jam-music-toggle']~=nil)==(X.jam_can_control(r) and true or false),
                    'Guest Music transport disagreed with the room permissions')
                assert(X.music_queue_geometry and X.music_queue_geometry.total==#r.state.queue,'Music must render the shared queue')
                assert(music['pane-lyrics'] or X.music_lyric_geometry,'Guests must have access to shared lyrics')
                X.jam_open()
            end
            X.jam_open(not r.watch)
            assert(c.mode==(r.watch and 'jams' or 'watch-together'))
            assert(c.layout(size[1],size[2]));check_lobby(not r.watch)
            c.back();assert(c.mode==expected and X.jam_room()==r)
        end
    end
    X.jam_open(not r.watch)
    c.get_list()[2].fn()
    assert(c.mode=='jam-switch' and X.jam_room()==r,'Changing room kind requires a replacement choice')
    local choices=c.get_list()
    assert(#choices==2 and choices[1].e=='Cancel' and choices[2].e=='End session and continue')
    choices[1].fn()
    assert(c.mode==(r.watch and 'jams' or 'watch-together') and X.jam_room()==r,
        'Cancel must preserve the existing room')
    c.back();assert(c.mode==expected and X.jam_room()==r)
    if r.watch and role=='guest' then X.jam_show_video() end
    if not r.watch and role=='guest' then c.back();assert(c.mode=='music') end
    once('room-ui')
end
local function record_host_timing(room)
    if not host_timing_enabled or not room.watch then return end
    local function number(value,divisor)
        if type(value)=='number' and value==value and math.abs(value)<1e9 then
            return value/(divisor or 1)
        end
    end
    local sync,encoder=room.watch_sync or {},room.encoder or {}
    local feedback=sync.feedback or {}
    local started=host_encoder_start or {}
    local snapshot={seconds=number(mp.get_time()-host_timing_origin),epoch=number(room.epoch),
        source_seconds=number(mp.get_property_number('time-pos')),speed=number(mp.get_property_number('speed')),
        physical_pause=mp.get_property_bool('pause',false),requested_pause=sync.paused==true,held=sync.held==true,
        guests=number(room.guest_count),feedback_count=number(feedback.count),ready_count=number(feedback.ready),
        guest_min_seconds=number(feedback.min_position,1000),guest_max_seconds=number(feedback.max_position,1000),
        guest_buffer_seconds=number(feedback.min_buffer_ms,1000),guest_starved=feedback.starved==true,
        encoder_starts=encoder_starts,encoder_job=encoder.job~=nil,encoder_frozen=encoder.frozen==true,
        encoder_finished=encoder.finished==true,upload_job=encoder.upload~=nil and encoder.upload~=false,
        produced_end_seconds=number(encoder.produced_end),published_end_seconds=number(encoder.published_end),
        produced_age_seconds=encoder.produced_at and number(mp.get_time()-encoder.produced_at),
        encoder_started_seconds=number(started.seconds),encoder_start_epoch=number(started.epoch),
        start_produced_end_seconds=number(started.produced_end),start_published_end_seconds=number(started.published_end)}
    local data=util.format_json(snapshot)
    if not data then return end
    local target=root..'/host-timing'
    local file=io.open(target..'.tmp','wb')
    if not file then return end
    local written=file:write(data)
    local closed=file:close()
    if written and closed and not os.rename(target..'.tmp',target) then
        if os.remove(target) then os.rename(target..'.tmp',target) end
    end
end
local function serve()
    local room=X.jam_room()
    if not room then return end
    record_host_timing(room)
    if watch_menu_pause then
        assert(not mp.get_property_bool('pause') and not X.menu_paused_path,
            'Opening Watch Together must keep video playing when menu pausing is enabled')
        c.prefs.pause_video_in_menus=watch_menu_pause;watch_menu_pause=nil
    end
    inspect_room_modes(room)
    local selected_tracks=read_marker('select-tracks')
    if selected_tracks then
        os.remove(root..'/select-tracks')
        local tracks=assert(util.parse_json(selected_tracks))
        if tracks.vid then mp.set_property('vid',tostring(tracks.vid)) end
        if tracks.aid then mp.set_property('aid',tostring(tracks.aid)) end
        apply_subtitle_properties(tracks)
    end
    local seek_to=read_marker('seek-to')
    if seek_to then
        os.remove(root..'/seek-to')
        mp.commandv('seek',assert(tonumber(seek_to)),'absolute','exact')
    end
    for index=1,4 do
        local marker='capture-state-'..index
        if read_marker(marker) and not passed[marker] then
            once(marker)
            mark('host-state-'..index,util.format_json({path=mp.get_property('path'),
                playlist=mp.get_property_native('playlist'),position=mp.get_property_number('time-pos'),
                duration=mp.get_property_number('duration'),seekable=mp.get_property_bool('seekable'),
                mode=c.mode,loads=host_loads,room=room.id,pause=mp.get_property_bool('pause'),
                vid=mp.get_property('vid'),aid=mp.get_property('aid'),speed=mp.get_property_number('speed'),
                watch=room.watch and X.jam_watch_state and X.jam_watch_state() or nil}))
        end
    end
    if room.direct_url or room.encoder and room.encoder.sent_list then
        if not passed.invite then
            mark('invite.tmp',room.invite)
            assert(os.rename(root..'/invite.tmp',root..'/invite'))
            passed.invite=true
        end
        once('host-playing')
    end
    if room.guest_count==1 then once('host-sees-guest') end
    if read_marker('interactive') and not room.interactive then X.jam_toggle_queue() end
    if read_marker('pause') and not passed.pause then once('pause');X.transport_command('set pause yes') end
    if read_marker('resume') and not passed.resume then once('resume');X.transport_command('set pause no') end
    if read_marker('seek') and not passed.seek then once('seek');mp.commandv('seek',15,'absolute','exact') end
    if os.getenv('JAM_FORMATS') and read_marker('rapid-skip') and not passed.rapid then
        passed.rapid=true
        mp.commandv('playlist-play-index',1)
        mp.add_timeout(.25,function() mp.commandv('playlist-play-index',2) end)
        mp.add_timeout(.50,function() mp.commandv('playlist-play-index',0) end)
    end
    if os.getenv('JAM_FORMATS') and read_marker('advance') then
        os.remove(root..'/advance')
        mp.commandv('playlist-next','force')
    end
    if read_marker('skip') and not passed.skip then once('skip');mp.commandv('playlist-play-index',1) end
    if read_marker('play-offer') and not passed.offer_played then
        once('offer_played')
        mp.commandv('playlist-play-index',mp.get_property_number('playlist-count')-1)
    end
end
local function consume()
    local room=X.jam_room()
    if not room then if passed.joined then once('guest-ended') end;return end
    once('joined')
    once('guest-url',room.url)
    if room.watch and mp.get_property_number('video-params/w',0)>0 then once('video-before-song') end
    if room.native_music and os.getenv('JAM_HEALTH_PROBE') then
        if room.listener_ready and room.native_audio.loaded then
            once('healthy-'..starts,X.jam_audio_diagnostics(room))
            if room.music_copy_id and room.audio_info then
                once('copy-'..room.audio_info.codec,tostring(room.audio_info.samplerate))
            end
            -- mpv 0.37 crashes when a lavfi metadata field is queried as a nested property.
            local signal=mp.get_property_native('af-metadata/signal')
            local peak=tonumber(signal and signal['lavfi.astats.Overall.Peak_level'])
            if peak and peak>-80 then
                once('pcm-'..starts,tostring(peak))
                if c.mode=='music' and not room.watch and room.state.track and room.state.track.title=='Alpha.wav' then
                    once('song-after-video',tostring(peak))
                end
                if room.music_copy_id and room.audio_info then
                    local key='signal-'..room.audio_info.codec
                    if passed[key]~=starts then mark(key,tostring(starts));passed[key]=starts end
                end
            end
        end
        if passed.retried and room.listener_ready and read_marker('reloaded-output') then
            once('output-restored',tostring(mp.get_property_bool('mute')))
        end
        if read_marker('reconnect-audio') and not passed.retried then
            passed.retried=true;X.jam_reconnect_audio()
        end
        if read_marker('disable-audio') and not passed.disabled then
            passed.disabled=true;mp.set_property('aid','no')
        end
        if passed.disabled and room.listener_ready and mp.get_property_number('aid') then once('audio-restored') end
    end
    if room.listener_ready and not room.watch and room.state.status=='playing' then
        if room.audio_info and room.audio_info.codec~='' and room.audio_info.samplerate>0 then once('guest-format') end
        local guest=X.integration_guest()
        if guest and not guest.paused and guest.meta and guest.meta.title==room.state.track.title
            and guest.duration>0 and X.integration_media_kind()=='music' then once('guest-integrations') end
    end
    if direct_fixture then
        if c.mode=='watch-source-confirm' then
            assert(not room.listener,'The shared site opened before approval')
            if not passed['awaiting-site-approval'] then
                for _,size in ipairs({{700,430},{480,790}}) do
                    assert(c.layout(size[1],size[2]));c.hits={};X.draw_shared_site_prompt()
                    local actions=0
                    for _,control in ipairs(c.hits) do
                        if control.id=='row1' or control.id=='row2' then actions=actions+1 end
                    end
                    assert(actions==2,'Site approval must show both choices')
                end
            end
            once('awaiting-site-approval')
            if read_marker('approve-site') then c.get_list()[1].fn() end
        end
        if read_marker('switch-room') and not passed.switched then
            once('switched')
            X.jam_leave()
            mp.add_timeout(.5,function() X.jam_join(read_marker('switch-room')) end)
        end
        if room.state and room.state.direct_url and room.listener then
            once('direct-listener-'..room.id)
        end
        return
    end
    inspect_room_modes(room)
    if os.getenv('JAM_DELAY_STATE') then
        if room.offline then once('delayed-offline')
        elseif passed['delayed-offline'] and room.listener_ready then once('delayed-resumed',tostring(starts)) end
    end
    if room.offline and not room.listener and not before_outage then
        before_outage=starts
        once('disconnected')
    end
    if room.watch and read_marker('watch-outage') and not passed.watch_drop then
        once('watch_drop')
        mark('offline')
        mp.add_timeout(2,function() os.remove(root..'/offline') end)
    end
    local state=room.state
    for _,action in ipairs({'pause','play','seek','next','previous'}) do
        local marker='control-'..action
        if read_marker(marker) and not passed[marker] and X.jam_can_control(room) and not room.editing then
            once(marker)
            if action=='pause' then
                c.set_mode('music')
                assert(c.layout(700,430))
                c.hits={}
                local control_id='jam-music-toggle'
                X.draw_music()
                for _,control in ipairs(c.hits) do
                    if control.id==control_id then control.fn(control.x+control.w/2);break end
                end
            else X.jam_control(action,15) end
        end
    end
    if read_marker('reject-seek') and not passed['seek-rejected'] then
        assert(room.watch and room.state.track.can_seek==false and room.state.track.live)
        c.set_mode('watch-together');assert(c.layout(700,430))
        local controls=draw_room()
        assert(not controls['jam-watch-seek'],'A live stream must not expose a seek hit region')
        assert(not room.editing)
        X.jam_control('seek',15)
        assert(not room.editing,'A live stream must reject keyboard/programmatic seeking')
        once('seek-rejected')
    end
    if room.cover and room.cover.ready then
        once('guest-cover')
        if read_marker('zoom-cover') and not passed['zoomed-cover'] then
            c.set_mode('music');assert(c.layout(700,650))
            local function draw(id)
                c.hits={};X.icons={};X.draw_music()
                for _,hit in ipairs(c.hits) do if hit.id==id then return hit end end
                error('Missing cover control '..id)
            end
            local open=draw('music-cover')
            assert(not open.export_path,'Guest artwork must not expose a temporary playback file')
            open.fn()
            local close=draw('music-cover-close')
            assert(X.music_cover_zoom and #X.icons==1 and X.icons[1].file==room.cover.path
                and X.icons[1].size>open.w,'Zoom must enlarge the current guest bitmap')
            close.fn()
            assert(not X.music_cover_zoom)
            draw('music-cover')
            once('zoomed-cover')
        end
    end
    local reorder_current=read_marker('reorder-current')
    if reorder_current and state.interactive and not room.editing and not passed['drag-current'] then
        local idx=assert(tonumber(reorder_current))
        local item=state.queue[idx]
        if item and item.place=='current' then
            c.set_mode('music');assert(c.layout(700,650));c.hits={};X.draw_music()
            local grip
            for _,control in ipairs(c.hits) do
                if control.id=='music-track'..idx..'-drag' then grip=control end
            end
            assert(grip,'Current track must have a drag handle').fn()
            local g=X.music_queue_geometry
            assert(g.offset==0 and g.count>=#state.queue)
            X.music_queue_drop(grip.x+2,g.top+#state.queue*g.pitch)
            once('drag-current')
        end
    end
    local delete_current=read_marker('delete-current')
    if delete_current and state.interactive and not room.editing and not passed['remove-current'] then
        local idx=assert(tonumber(delete_current))
        local item=state.queue[idx]
        if item and item.place=='current' then
            c.set_mode('music');assert(c.layout(700,650));c.hits={};X.draw_music()
            local remove
            for _,control in ipairs(c.hits) do
                if control.id=='music-track'..idx..'-remove' then remove=control end
            end
            assert(remove,'Current track must have a Remove button').fn()
            once('remove-current')
        end
    end
    if read_marker('offer-track') and state.interactive and state.can_offer and not passed.offered then
        once('offered')
        c.set_mode('music');assert(c.layout(700,430));c.hits={};X.draw_music()
        local add
        for _,control in ipairs(c.hits) do if control.id=='jam-music-add' then add=control end end
        local original,open=X.jam_music_media,X.soulseek_open
        local song={title='Track',artist='Guest Artist',album='Guest Album'}
        local query
        X.jam_music_media=function() return room,song,0,180 end
        X.soulseek_open=function(text) query=text end
        for _,expected in ipairs({'Guest Artist Guest Album','Guest Artist Track'}) do
            c.hits={};X.draw_music()
            query=nil
            for _,control in ipairs(c.hits) do if control.id=='music-jam-soulseek' then control.fn() end end
            if room.transport then
                assert(c.mode=='sharing-files' and query==nil,'Originals and search must be separate choices')
                for _,row in ipairs(X.sharing_rows()) do
                    if row.title=='Find on Soulseek' then row.fn() end
                end
                c.back()
            end
            assert(query==expected and X.jam_room()==room,'Guest Soulseek search uses the current release')
            song.album=nil
        end
        X.jam_music_media,X.soulseek_open=original,open
        assert(not X.soulseek.configured,'The isolated guest should have no Soulseek credentials')
        X.soulseek_open('Guest Artist Guest Album')
        assert(c.mode=='soulseek' and X.soulseek.library_query=='Guest Artist Guest Album')
        c.back()
        assert(c.mode=='music' and X.jam_room()==room,'Back from Soulseek must restore the guest player')
        local filter=c.prefs.library_filter
        c.prefs.library_filter='Video'
        assert(add,'Interactive Music player must offer Add track').fn()
        assert(c.mode=='library' and X.jam_room()==room,'Add track must open the full Library')
        assert(X.browser.view=='music' and X.browser.nav==X.nav_index('music') and X.query=='',
            'Guest Add track must open Library > Music without a stale filter')
        assert(X.library_active_filter()=='All' and c.prefs.library_filter=='Video')
        c.prefs.library_filter=filter
        X.context={path=os.getenv('JAM_OFFER_SOURCE') or root..'/Delta from guest.wav'}
        for _,action in ipairs(X.context_rows(true)) do
            local action_title=os.getenv('JAM_OFFER_PLAY')=='1' and 'Play' or 'Add to queue'
            if action.title==action_title then
                action.fn()
                assert(c.mode=='library' and X.jam_room()==room,'Queueing must preserve Library browsing')
                once('added-through-library')
                break
            end
        end
        X.context=nil
        c.back()
        assert(passed['added-through-library'])

    end
    if read_marker('volume-test') and not passed.volume then
        once('volume')
        mp.set_property_number('volume',7)
        mp.set_property_bool('mute',true)
    end
    if state.status=='paused' and ((room.native_watch or room.native_music) and mp.get_property_bool('pause') or not room.listener) then once('guest-paused') end
    if os.getenv('JAM_COPY_PROBE')=='1' then
        for _,row in ipairs(state.queue) do
            if row.place=='next' and room.music_copies and room.music_copies[row.id] then once('next-copy-ready');break end
        end
        if os.getenv('JAM_STUCK_COPY')=='1' and read_marker('held-copy') and not room.music_copy_id
            and room.listener_ready then once('fallback-playing',tostring(starts)) end
        if room.music_copy_id then
            if room.music_copy_remote then once('using-progressive',tostring(starts))
            else once('using-local-copy',tostring(starts)) end
            once('using-copy',tostring(starts))
            if read_marker('copy-outage') and not passed.copy_drop then
                once('copy_drop')
                mark('offline')
                mp.add_timeout(3,function() os.remove(root..'/offline') end)
            end
        end
    elseif not os.getenv('JAM_QUEUE_EDIT') and not room.watch and state.interactive and state.status=='playing' and not room.offline and state.queue and #state.queue>=3 then
        if not passed.add then
            once('add');X.jam_queue('add',state.queue[1].id)
        elseif #state.queue==4 and not passed.move then
            once('move')
            c.set_mode('music');assert(c.layout(700,650));c.hits={};X.draw_music()
            local grip
            for _,control in ipairs(c.hits) do if control.id=='music-track2-drag' then grip=control end end
            assert(grip,'Guest queue must show a reorder grip for an upcoming track').fn()
            local g=assert(X.music_queue_geometry)
            assert(g.count>=4,'Fixture must fit all rows')
            X.music_queue_drop(grip.x+2,g.top+4*g.pitch)

        elseif #state.queue==4 and state.queue[2].title=='Gamma' and state.queue[4].title=='Beta' and not passed.queue then
            once('queue')
        end
    end
    if read_marker('reconnect-test') and passed.queue and read_marker('decoded-1') and not passed.drop then
        once('drop')
        mark('offline')
        mp.add_timeout(3,function() os.remove(root..'/offline') end)
    end
    if before_outage and not room.offline and room.listener and read_marker('decoded-'..starts) and starts>before_outage then
        once('reconnected')
    end
end
local function open_watch_from_playback()
    c.set_mode('panel')
    assert(not mp.get_property_bool('pause'))
    if os.getenv('JAM_RENDER_ASS')=='1' then c.prefs.watch_host_fonts='yes' end
    watch_menu_pause=c.prefs.pause_video_in_menus
    c.prefs.pause_video_in_menus='yes'
    local target
    for _,language in ipairs(languages) do
        c.prefs.language=language
        for _,size in ipairs(sizes) do
            assert(c.layout(size[1],size[2]))
            c.hits={}
            c.draw_panel()
            local buttons={}
            for _,item in ipairs(c.hits) do buttons[item.id]=item end
            target=assert(buttons['panel-watch-together'],language..': Watch Together is missing')
            local queue=assert(buttons['panel-playlist'])
            assert(target.x>20 and target.x+target.w<queue.x and target.y>=0
                and target.y+target.h<=X.playback_header_height(),language..': Watch Together overlaps the header')
        end
    end
    local source,path_pos,started_at=mp.get_property('path'),mp.get_property_number('time-pos') or 0,mp.get_time()
    local playlist_id=mp.get_property_native('playlist/'..mp.get_property_number('playlist-pos')..'/id')
    target.fn()
    assert(c.mode=='watch-together' and not X.jam_room(),'Playback must open the video lobby before sharing')
    assert(not mp.get_property_bool('pause'),'The Watch Together button paused the video')
    for _,language in ipairs(languages) do
        c.prefs.language=language
        for _,size in ipairs(sizes) do
            assert(c.layout(size[1],size[2]));check_lobby(true)
        end
    end
    c.back()
    local position=mp.get_property_number('time-pos') or 0
    assert(c.mode=='panel' and mp.get_property('path')==source
        and mp.get_property_native('playlist/'..mp.get_property_number('playlist-pos')..'/id')==playlist_id
        and position>=path_pos-.1 and position<=path_pos+(mp.get_time()-started_at)+.5
        and not mp.get_property_bool('pause'),'Back must preserve the playing file and normal elapsed position')
    target.fn()
end
local function join_from_online_media()
    c.set_mode('online-media')
    local target
    for _,language in ipairs(languages) do
        c.prefs.language=language
        for _,size in ipairs(sizes) do
            target=nil
            assert(c.layout(size[1],size[2]));c.hits={};X.draw_online_deck()
            for _,control in ipairs(c.hits) do if control.id=='soft4' then target=control end end
            assert(target and target.x>=0 and target.y>=0 and target.x+target.w<=c.W
                and target.y+target.h<=c.H,language..': Watch Together entry is missing or outside the viewport')
        end
    end
    target.fn()
    assert(c.mode=='watch-together');check_lobby(true)
    local text_input=X.text_input
    local prompted=false
    X.text_input=function(_,initial,callback)
        assert(initial=='');prompted=true;X.text_input=text_input
        callback(os.getenv('JAM_INVITE'))
    end
    c.get_list()[2].fn()
    assert(prompted,'Join room did not request an invite')
end
if role=='host' then
    mp.register_event('file-loaded',function()
        host_loads=host_loads+1
        mark('host-loaded-'..host_loads)
        if host_loads==1 and fixture_setup then
            for _,subtitle in ipairs(fixture_setup.subtitles or {}) do
                mp.commandv('sub-add',subtitle.path,'auto',subtitle.title or '',subtitle.lang or '')
            end
            apply_subtitle_properties(fixture_setup.properties or {})
        end
        if not passed.started then
            once('started')
            if watch then open_watch_from_playback()
            else c.set_mode('music');X.jam_open() end
            if os.getenv('JAM_NATIVE')=='1' then
                c.get_list()[1].fn()
                assert(c.mode==(watch and 'watch-together' or 'jams'),'Start must remain in its own room flow')
            else X.jam_start(os.getenv('JAM_RELAY'),watch) end
        end
    end)
else
    if os.getenv('JAM_PRELOAD_FILES') then
        local prepared=false
        mp.register_event('file-loaded',function()
            if prepared then return end
            prepared=true;mp.set_property_bool('pause',true);mp.set_property_number('speed',1.25)
            mp.commandv('seek','5','absolute','exact')
            if os.getenv('JAM_PRELOAD_VISUALIZER') then
                c.prefs.visualizer=os.getenv('JAM_PRELOAD_VISUALIZER');c.prefs.music_mode='yes'
                X.audio_only=true;c.set_mode('music')
                mark('prior-visualizer',mp.get_property('lavfi-complex',''))
            end
        end)
    end
    mp.add_timeout(.4,join_from_online_media)
end
mp.add_periodic_timer(.15,function()
    if read_marker('exit') then
        if passed.leaving then return end
        passed.leaving=true
        X.jam_leave()
        mp.add_timeout(role=='host' and 3.5 or 1,function() mp.commandv('quit') end)
        return
    end
    if read_marker('leave-room') and not passed.left_room then
        restore_probe=prior_watch_session and {path=prior_watch_session.path,position=prior_watch_session.position}
        passed.left_room=true;X.jam_leave()
    end
    if role=='guest' and read_marker('rejoin-room') then
        os.remove(root..'/rejoin-room')
        X.jam_join(os.getenv('JAM_INVITE'))
    end
    if role=='host' and read_marker('open-song') and not passed.song then
        passed.song=true
        mp.commandv('loadfile',root..'/Alpha.wav','replace')
    end
    if role=='host' then serve() else consume() end
    if restore_probe and restore_probe.restarted and not X.jam_room() and not X.watch_restoring()
        and mp.get_property('path')==restore_probe.path and mp.get_property_bool('pause')
        and not mp.get_property_bool('seeking',false) then
        -- file-loaded initiates an asynchronous exact restore seek. Its frame
        -- is ready only after playback-restart, then must remain stationary.
        local position=mp.get_property_number('time-pos')
        if type(position)=='number' then
            if not restore_probe.stable_at or math.abs(position-(restore_probe.last_position or position))>.01 then
                restore_probe.stable_at=mp.get_time()
            elseif mp.get_time()-restore_probe.stable_at>=.3 then
                once('restored-session',util.format_json({path=mp.get_property('path'),playlist=mp.get_property_native('playlist'),
                    index=mp.get_property_number('playlist-pos'),position=position,pause=mp.get_property_bool('pause'),
                    speed=mp.get_property_number('speed'),seeking=false,playback_restarted=true}))
            end
            restore_probe.last_position=position
        end
    end
    if os.getenv('JAM_WATCH_PROBE')=='1' then
        local room=X.jam_room()
        mark('watch-state',util.format_json({speed=mp.get_property_number('speed'),
            pause=mp.get_property_bool('pause'),position=mp.get_property_number('time-pos'),
            interactive=room and room.state and room.state.interactive or false,
            can_control=room and X.jam_can_control(room) or false,
            watch=room and (role=='host' and X.jam_watch_state() or room.state.watch) or nil}))
    end
end)
"""
DECODED = """
local root=os.getenv('JAM_FIXTURE')
local index=(mp.get_property_native('script-opts') or {}).jam_probe_index or 1
local count,audio_ready=0,false
function kairo_probe_reset(i)
    index=i;count=0;audio_ready=false
end
local video_loads=0
local video_pauses=0
local decoder_seeks=0
mp.register_event('seek',function() decoder_seeks=math.min(1000000,decoder_seeks+1) end)
if os.getenv('JAM_SUBTITLE_PROBE')=='1' or os.getenv('JAM_WATCH_PROBE')=='1' or os.getenv('JAM_COPY_PROBE')=='1' then
    mp.add_periodic_timer(.1,function()
        local command=io.open(root..'/child-command','rb')
        if command then
            local value=require('mp.utils').parse_json(command:read('*a'));command:close()
            if type(value)=='table' and os.remove(root..'/child-command') then
                mp.commandv(unpack(value))
            end
        end
        local names={'path','time-pos','demuxer-start-time','sid','secondary-sid','sub-text','sub-text/ass',
            'secondary-sub-text','sub-start','sub-end','secondary-sub-start','secondary-sub-end',
            'sub-visibility','secondary-sub-visibility','sub-delay','secondary-sub-delay',
            'sub-pos','secondary-sub-pos','pause','speed','save-position-on-quit','user-data/kairo-watch-interactive',
            'lavfi-complex','aid','audio-codec-name','audio-params/samplerate','audio-out-params/samplerate','current-ao',
            'seeking','paused-for-cache','demuxer-cache-duration'}
        local snapshot={['decoder-seek-count']=decoder_seeks}
        for _,name in ipairs(names) do
            local value=mp.get_property_native(name)
            local kind=type(value)
            if kind=='string' or kind=='boolean' or kind=='number' and value==value and math.abs(value)<math.huge then
                snapshot[name]=value
            end
        end
        -- The old index survives stop until the next load starts. An idle
        -- tick in that gap must not overwrite the last per-file observation.
        if not snapshot.path or snapshot.path=='' then return end
        local observe=rawget(_G,'kairo_watch_probe_observation')
        if observe then snapshot['watch-observation']=observe() end
        local payload=require('mp.utils').format_json(snapshot)
        if not payload then return end
        local target=root..'/subtitle-state-'..index
        local file=io.open(target..'.tmp','wb')
        if not file then return end
        local written=file:write(payload)
        local closed=file:close()
        if written and closed and not os.rename(target..'.tmp',target) then
            -- Windows cannot replace a snapshot while the Python reader holds
            -- it open. Keep the prior snapshot and retry on the next tick.
            if os.remove(target) then os.rename(target..'.tmp',target) end
        end
    end)
end
mp.register_event('file-loaded',function()
    local width=mp.get_property_number('video-params/w')
    if not width then return end
    video_loads=video_loads+1
    local marker=root..'/video-'..index..'-'..video_loads
    local policy=assert(io.open(marker..'-save-position','wb'))
    policy:write(tostring(mp.get_property_bool('save-position-on-quit')));policy:close()
    local file=assert(io.open(marker..'.tmp','wb'))
    file:write(tostring(width)..'x'..tostring(mp.get_property_number('video-params/h')));file:close()
    assert(os.rename(marker..'.tmp',marker))
    local height=mp.get_property_number('video-params/h',0)
    local fps=mp.get_property_number('container-fps')
    local rate=fps and fps>0 and fps<math.huge and string.format(',"fps":%.6f',fps) or ''
    file=assert(io.open(root..'/video-info-'..index..'-'..video_loads,'wb'))
    file:write(string.format('{"width":%d,"height":%d%s}',width,height,rate));file:close()
end)
mp.observe_property('pause','bool',function(_,paused)
    if video_loads>0 then
        if paused then video_pauses=video_pauses+1 end
        if video_pauses>0 then
            local state=paused and 'paused' or 'resumed'
            local file=assert(io.open(root..'/video-'..state..'-'..index..'-'..video_pauses,'wb'));file:close()
        end
    end
end)
mp.observe_property('eof-reached','bool',function(_,ended)
    if ended and video_loads>0 then
        local file=assert(io.open(root..'/video-eof-'..index,'wb'));file:close()
    end
end)
local function check_volume()
    if mp.get_property_number('volume')==7 and mp.get_property_bool('mute') then
        local file=assert(io.open(root..'/volume-'..index,'wb'))
        file:close()
    end
end
mp.register_event('file-loaded',check_volume)
mp.observe_property('volume','number',check_volume)
mp.observe_property('mute','bool',check_volume)
mp.observe_property('time-pos','number',function(_,t)
    if not t then return end
    count=count+1
    if count==8 then
        local file=assert(io.open(root..'/decoded-'..index,'wb'))
        file:write(tostring(t));file:close()
    end
end)
-- Audio can open after video or while playback is paused. Observe decoder
-- and output independently instead of betting on a particular clock tick.
local function check_audio()
    if audio_ready then return end
    local hz=mp.get_property_number('audio-params/samplerate')
    local out=mp.get_property_number('audio-out-params/samplerate')
    local ao=mp.get_property('current-ao')
    if not hz or hz<=0 or not out or out<=0 or not ao or ao=='' then return end
    local file=assert(io.open(root..'/audio-'..index,'wb'))
    file:write(tostring(hz));file:close()
    audio_ready=true
end
for _,name in ipairs({'audio-params/samplerate','audio-out-params/samplerate','current-ao'}) do
    mp.observe_property(name,'native',check_audio)
end
mp.register_event('playback-restart',check_audio)
"""


def api(url, body=None):
    payload = json.dumps(body).encode() if body is not None else None
    req = Request(url, data=payload, headers={"Content-Type": "application/json"})
    with urlopen(req, timeout=6) as result:
        return json.load(result)


def make_tone(track, frequency, seconds):
    pattern = array("h", (int(1300*math.sin(2*math.pi*frequency*n/8000)) for n in range(8000)))
    with wave.open(str(track), "wb") as tone:
        tone.setparams((1, 2, 8000, 0, "NONE", "not compressed"))
        tone.writeframes(pattern.tobytes()*seconds)


def make_cover(target, rgb=(44, 133, 104)):
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    header = struct.pack(">IIBBBBB", 16, 16, 8, 2, 0, 0, 0)
    rows = (b"\x00" + bytes(rgb)*16)*16
    target.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                       + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


class WindowsProcessHandles:
    """Read-only process enumeration with retained, PID-reuse-safe handles."""
    def __init__(self):
        import ctypes
        from ctypes import wintypes

        self.ctypes, self.types = ctypes, wintypes
        self.kernel = kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.K32EnumProcesses.argtypes = (ctypes.POINTER(wintypes.DWORD), wintypes.DWORD,
                                           ctypes.POINTER(wintypes.DWORD))
        kernel.K32EnumProcesses.restype = wintypes.BOOL
        kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
        kernel.OpenProcess.restype = wintypes.HANDLE
        kernel.QueryFullProcessImageNameW.argtypes = (wintypes.HANDLE, wintypes.DWORD,
                                                     wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD))
        kernel.QueryFullProcessImageNameW.restype = wintypes.BOOL
        kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
        kernel.WaitForSingleObject.restype = wintypes.DWORD
        kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
        kernel.CloseHandle.restype = wintypes.BOOL

    def pids(self):
        values = (self.types.DWORD * 4096)()
        used = self.types.DWORD()
        size = self.ctypes.sizeof(values)
        if not self.kernel.K32EnumProcesses(values, size, self.ctypes.byref(used)):
            raise self.ctypes.WinError(self.ctypes.get_last_error())
        if used.value >= size:
            raise AssertionError("Fixture process snapshot exceeded 4096 entries")
        return values[:used.value // self.ctypes.sizeof(self.types.DWORD)]

    def image(self, pid):
        # Other users' processes may be inaccessible; only retain a handle after
        # its image has been verified as this fixture's private executable.
        handle = self.kernel.OpenProcess(0x101000, False, pid)  # SYNCHRONIZE | QUERY_LIMITED_INFORMATION
        if not handle:
            return None
        name = self.ctypes.create_unicode_buffer(32768)
        length = self.types.DWORD(len(name))
        if not self.kernel.QueryFullProcessImageNameW(handle, 0, name, self.ctypes.byref(length)):
            self.close(handle)
            return None
        return handle, name.value

    def wait(self, handle, milliseconds):
        result = self.kernel.WaitForSingleObject(handle, milliseconds)
        if result not in (0, 258):  # WAIT_OBJECT_0, WAIT_TIMEOUT
            raise self.ctypes.WinError(self.ctypes.get_last_error())
        return result == 0

    def close(self, handle):
        self.kernel.CloseHandle(handle)


class FixtureHelperProcesses:
    def __init__(self, executable, api=None):
        self.executable, self.api = executable, api or WindowsProcessHandles()
        self.handles = []
        expected = os.path.normcase(os.path.realpath(executable))
        try:
            for pid in self.api.pids():
                image = self.api.image(pid)
                if image is None:
                    continue
                handle, filename = image
                if os.path.normcase(os.path.realpath(filename)) == expected:
                    self.handles.append((pid, handle))
                else:
                    self.api.close(handle)
        except BaseException:
            self.close()
            raise

    def close(self):
        for _, handle in self.handles:
            self.api.close(handle)
        self.handles.clear()

    def wait_and_release(self, timeout=5):
        # A onefile helper has two processes. mpv's exit only waits for its
        # direct child; retain handles before exit and await both identities.
        deadline = time.monotonic() + timeout
        pending = []
        try:
            for pid, handle in self.handles:
                remaining = max(0, math.ceil((deadline - time.monotonic()) * 1000))
                if not self.api.wait(handle, remaining):
                    pending.append(pid)
        finally:
            self.close()
        if pending:
            raise AssertionError(f"Fixture helper still running after {timeout}s: "
                                 f"pids={pending[:8]}, total={len(pending)}")
        try:
            self.executable.unlink(missing_ok=True)
        except PermissionError as error:
            raise AssertionError("Captured fixture helper processes exited, but the copied "
                                 f"executable is still locked (winerror={getattr(error, 'winerror', None)})") from error


@contextmanager
def player(root, role, **params):
    root.mkdir(parents=True, exist_ok=True)
    cfg = root / "config"
    cfg.mkdir()
    shutil.copytree(ROOT / "scripts", cfg / "scripts")
    shutil.copytree(ROOT / "kairo-modules", cfg / "kairo-modules",
                    ignore=shutil.ignore_patterns("kairo-jams-peer", "kairo-jams-peer.exe"))
    copied_helper = None
    if params.get("JAM_NATIVE") == "1":
        asset = "kairo-jams-peer.exe" if os.name == "nt" else "kairo-jams-peer"
        copied_helper = cfg / "kairo-modules" / "system" / "assets" / asset
        shutil.copy2(os.environ["KAIRO_JAMS_TEST_PEER"], copied_helper)
    helper = os.getenv("KAIRO_MEDIA_TEST_HELPER")
    media_helper = [helper] if helper else [sys.executable, str(ROOT / "tools" / "kairo_jams_peer.py")]
    (cfg / "kairo-runtime.json").write_text(json.dumps({"mpv": MPV, "ffmpeg": shutil.which("ffmpeg"),
                                                       "media_helper": media_helper}))
    (cfg / "kairo-preferences.json").write_text(json.dumps({"ui": {
        "auto_update_check": "no", "discord_enabled": "no", "lastfm_enabled": "no",
        "music_mode": "no", "sounds": "no", "restore_playback": "no"
    }}))
    driver = root / "driver.lua"
    driver.write_text(DRIVER, encoding="utf-8")
    (root / "decoded.lua").write_text(DECODED, encoding="utf-8")
    if params.get("JAM_DIRECT_FIXTURE"):
        hook = """
mp.add_hook('on_load', 2, function()
    if not mp.get_property('path', ''):match('^https://soundcloud%.com/') then return end
    mp.set_property('file-local-options/ytdl', 'no')
    mp.set_property('stream-open-filename', os.getenv('JAM_DIRECT_FIXTURE'))
end)
"""
        (root / "direct-source.lua").write_text(hook, encoding="utf-8")
    media = []
    make_cover(root / "cover.png")
    if role == "host" and params.get("JAM_SOURCE_URL"):
        media.append(params["JAM_SOURCE_URL"])
    elif role == "host" and params.get("JAM_WATCH") == "1":
        clip = root / "Watch fixture.mkv"
        subprocess.run([shutil.which("ffmpeg"), "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=960x540:rate=24",
                        "-f", "lavfi", "-i", "sine=frequency=440", "-t", params.get("JAM_VIDEO_DURATION", "36"), "-threads", "2",
                        "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac", str(clip)], check=True, timeout=30)
        media.append(str(clip))
    elif role == "host" and params.get("JAM_FORMATS"):
        for codec, ext, rate in [("flac","flac",44100),("libmp3lame","mp3",32000),
                                 ("aac","m4a",44100),("libopus","opus",48000)]:
            track=root/("fixture."+ext)
            subprocess.run([shutil.which("ffmpeg"), "-v", "error", "-f", "lavfi", "-i",
                            f"sine=frequency=440:sample_rate={rate}", "-t","45","-c:a",codec,str(track)],
                           check=True,timeout=30)
            media.append(str(track))
    elif role == "host":
        for title, frequency in (("Alpha",440), ("Beta",550), ("Gamma",660)):
            track = root / f"{title}.wav"
            make_tone(track, frequency, int(params.get("JAM_MUSIC_DURATION", "120")))
            media.append(str(track))
    else:
        make_tone(root / "Delta from guest.wav", 730, 30)
        if params.get("JAM_PRELOAD_FILES"):
            media.extend(json.loads(params["JAM_PRELOAD_FILES"]))
    tmp = root / "spool"
    tmp.mkdir()
    env = dict(os.environ, JAM_FIXTURE=root.as_posix(), JAM_ROLE=role, TEMP=str(tmp), TMPDIR=str(tmp), **params)
    process = subprocess.Popen(
        [MPV, "--config-dir="+str(cfg), "--load-scripts=no", "--ao=null", "--vo=null",
         "--idle=yes", "--force-window=no", "--loop-file="+params.get("JAM_LOOP_FILE", "inf" if role == "host" else "no"),
         "--script="+str(driver), "--log-file="+str(root/"player.log"),
         "--script-opts-append=kairo_jams-track_copies=" + ("yes" if params.get("JAM_COPY_PROBE") else "no"),
         *(["--af=@signal:lavfi=[astats=metadata=1:reset=1]"] if params.get("JAM_HEALTH_PROBE") else []),
         *(["--ytdl=no"] if params.get("JAM_SOURCE_SETUP") else []),
         *(["--script="+str(root/"direct-source.lua")] if params.get("JAM_DIRECT_FIXTURE") else []),
         *(["--playlist-start=1", "--pause"] if params.get("JAM_PRELOAD_FILES") else []), *media],
        env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        yield
    except Exception:
        if output := os.getenv("KAIRO_TEST_LOG_DIR"):
            artifact = Path(output) / (root.parent.name + "-" + role)
            artifact.mkdir(parents=True, exist_ok=True)
            for item in root.iterdir():
                if item.is_file() and (item.suffix in (".log", ".lua")
                                       or item.name.startswith(("encoder-", "host-state-", "subtitle-state-", "watch-state", "child-command"))):
                    try:
                        shutil.copy2(item, artifact / item.name)
                    except OSError as error:
                        print(f"Could not preserve {role} {item.name}: {error}", file=sys.stderr)
        for result in sorted(root.glob("encoder-result-*")):
            print(f"\n{role} encoder result:\n" + result.read_text(encoding="utf-8", errors="replace"), file=sys.stderr)
        for probe in sorted(root.glob("subtitle-state-*")):
            if probe.suffix == ".tmp":
                continue
            try:
                print(f"\n{role} {probe.name}:\n" + probe.read_text(encoding="utf-8", errors="replace"), file=sys.stderr)
            except OSError as error:
                print(f"\n{role} {probe.name} unavailable: {error}", file=sys.stderr)
        for listener in sorted(root.glob("listener-*.log"))[-1:]:
            try:
                print(f"\n{role} listener log:\n" + "\n".join(
                    listener.read_text(encoding="utf-8", errors="replace").splitlines()[-60:]
                ), file=sys.stderr)
            except OSError as error:
                print(f"\n{role} listener log unavailable: {error}", file=sys.stderr)
        if (root / "player.log").exists():
            lines = (root / "player.log").read_text(encoding="utf-8", errors="replace").splitlines()
            # A script may have stopped long before the media fetcher times out.
            fatal = [line for line in lines[:-60] if "[f][driver]" in line]
            print(f"\n{role} player log:\n" + "\n".join(fatal + lines[-60:]), file=sys.stderr)
        raise
    finally:
        helper_processes = None
        try:
            if os.name == "nt" and copied_helper:
                helper_processes = FixtureHelperProcesses(copied_helper)
        finally:
            # Still shut down mpv if process enumeration itself fails.
            try:
                (root / "exit").touch()
                try:
                    process.wait(6)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(3)
            finally:
                if helper_processes:
                    helper_processes.wait_and_release()


def send_seek(host, seconds):
    # The Lua driver polls this file. Publish only a complete number.
    pending = host / "seek-to.tmp"
    pending.write_text(str(seconds), encoding="ascii")
    pending.replace(host / "seek-to")


def wait_until(predicate, label, timeout=20):
    end = time.monotonic()+timeout
    while time.monotonic()<end:
        if value := predicate():
            return value
        time.sleep(.12)
    raise AssertionError(f"Timed out waiting for {label}")


class Presence(unittest.TestCase):
    def test_unique_listeners_expire_and_do_not_extend_the_room_lease(self):
        room = Room(touched=0)
        self.assertEqual(room.guest_count(0, "invalid"), 0)
        first, second = "first-listener-000", "second-listener-00"
        self.assertEqual(room.guest_count(0, first), 1)
        self.assertEqual(room.guest_count(1, second), 2)
        self.assertEqual(room.guest_count(2, second), 2)
        self.assertEqual(room.guest_count(GUEST_LEASE), 1)
        self.assertEqual(room.guest_count(GUEST_LEASE + 2), 0)
        self.assertEqual(room.touched, 0)

    def test_presence_is_bounded_per_room(self):
        room = Room()
        for i in range(MAX_GUESTS + 1):
            room.guest_count(0, f"listener-{i:08}")
        self.assertEqual(len(room.guests), MAX_GUESTS)
        self.assertNotIn(f"listener-{MAX_GUESTS:08}", room.guests)


class FixtureCleanup(unittest.TestCase):
    class Processes:
        def __init__(self, images, exited=()):
            self.images, self.exited = images, set(exited)
            self.closed, self.waits = [], []

        def pids(self):
            return self.images

        def image(self, pid):
            image = self.images[pid]
            return (pid, str(image)) if image is not None else None

        def wait(self, handle, milliseconds):
            self.waits.append((handle, milliseconds))
            return handle in self.exited

        def close(self, handle):
            self.closed.append(handle)

    def test_waits_for_both_onefile_processes_but_not_other_copies(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            helper, unrelated = root / "host" / "kairo-jams-peer.exe", root / "other" / "kairo-jams-peer.exe"
            for path in (helper, unrelated):
                path.parent.mkdir()
                path.touch()
            processes = self.Processes({10: helper, 11: helper, 12: unrelated, 13: None}, exited=(10, 11))
            tracker = FixtureHelperProcesses(helper, processes)
            self.assertEqual(tracker.handles, [(10, 10), (11, 11)])
            self.assertEqual(processes.closed, [12])
            tracker.wait_and_release()
            self.assertEqual([handle for handle, _ in processes.waits], [10, 11])
            self.assertTrue(all(0 <= delay <= 5000 for _, delay in processes.waits))
            self.assertEqual(processes.closed, [12, 10, 11])
            self.assertFalse(helper.exists())
            self.assertTrue(unrelated.exists())

    def test_live_child_fails_with_one_shared_deadline_and_keeps_executable(self):
        with tempfile.TemporaryDirectory() as tmp:
            helper = Path(tmp) / "kairo-jams-peer.exe"
            helper.touch()
            processes = self.Processes({10: helper, 11: helper}, exited=(10,))
            tracker = FixtureHelperProcesses(helper, processes)
            with mock.patch.object(time, "monotonic", side_effect=(100, 101, 106)):
                with self.assertRaisesRegex(AssertionError, r"still running after 5s: pids=\[11\]"):
                    tracker.wait_and_release()
            self.assertEqual(processes.waits, [(10, 4000), (11, 0)])
            self.assertEqual(processes.closed, [10, 11])
            self.assertTrue(helper.exists())

    def test_file_lock_after_process_exit_is_not_ignored(self):
        with tempfile.TemporaryDirectory() as tmp:
            helper = Path(tmp) / "kairo-jams-peer.exe"
            helper.touch()
            processes = self.Processes({10: helper}, exited=(10,))
            tracker = FixtureHelperProcesses(helper, processes)
            with mock.patch.object(Path, "unlink", side_effect=PermissionError(13, "locked")):
                with self.assertRaisesRegex(AssertionError, "processes exited.*executable is still locked"):
                    tracker.wait_and_release()
            self.assertEqual(processes.closed, [10])
            self.assertTrue(helper.exists())


class CompactInvite(unittest.TestCase):
    def test_ticket_round_trip_keeps_endpoint_relay_and_guest_key(self):
        relay = b"https://use1-1.relay.n0.iroh.link./"
        original = bytes(33) + bytes((1, 0, len(relay))) + relay
        ticket = "endpoint" + base64.b32encode(original).decode().lower().rstrip("=")
        guest = base64.urlsafe_b64encode(bytes(range(16))).decode().rstrip("=")
        invite = make_invite(ticket, guest)
        self.assertTrue(invite.startswith("KJ2-"))
        self.assertEqual(len(invite), 76)
        self.assertEqual(expand_invite(invite), (ticket, guest))
        self.assertIsNone(expand_invite("KJ9-" + invite[4:]))
        self.assertIsNone(expand_invite(invite[:64]))
        self.assertIsNone(expand_invite("KJ2-!!!!"))
        self.assertIsNone(make_invite("endpointmalformed", guest))
        self.assertIsNone(make_invite(ticket, "short"))
        invalid_region = base64.urlsafe_b64encode(bytes(48) + b".").decode().rstrip("=")
        self.assertIsNone(expand_invite("KJ2-" + invalid_region))
        alternate = b"https://unknown1.relay.n0.iroh.link./"
        other_ticket = "endpoint" + base64.b32encode(bytes(33) + bytes((1, 0, len(alternate))) + alternate).decode().lower().rstrip("=")
        self.assertTrue(make_invite(other_ticket, guest).startswith("KJ2-"))
        self.assertEqual(expand_invite(make_invite(other_ticket, guest)), (other_ticket, guest))


@unittest.skipUnless(MPV and shutil.which("curl") and shutil.which("ffmpeg"),"mpv, curl and FFmpeg required")
class Jams(unittest.TestCase):
    def test_audio_probe_recognizes_late_audio_after_video(self):
        with tempfile.TemporaryDirectory(prefix="kairo-late-audio-") as tmp:
            root = Path(tmp)
            clip = root / "test.mkv"
            subprocess.run([shutil.which("ffmpeg"), "-v", "error", "-f", "lavfi", "-i",
                            "testsrc2=size=160x90:rate=24", "-f", "lavfi", "-i",
                            "sine=frequency=660:sample_rate=48000", "-t", "4",
                            "-c:v", "mpeg4", "-c:a", "pcm_s16le", str(clip)], check=True)
            probe = root / "probe.lua"
            probe.write_text(DECODED + """
mp.add_periodic_timer(.05,function()
    if count>10 and mp.get_property('aid')=='no' and not audio_ready then
        local f=assert(io.open(root..'/delayed','wb'));f:close()
        mp.set_property('aid','1')
    end
    if audio_ready then mp.commandv('quit') end
end)
""", encoding="utf-8")
            subprocess.run([MPV, "--no-config", "--vo=null", "--ao=null", "--aid=no",
                            "--script="+str(probe), str(clip)], check=True, timeout=15,
                           env=dict(os.environ, JAM_FIXTURE=tmp))
            for name in ("decoded-1", "delayed", "video-1-1"):
                self.assertTrue((root/name).exists(), name)
            self.assertEqual((root/"audio-1").read_text(), "48000")

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_native_music_switches_codecs_without_transcoding(self):
        with tempfile.TemporaryDirectory(prefix="kairo-audio-formats-") as tmp:
            host, guest = Path(tmp)/"host", Path(tmp)/"guest"
            with player(host,"host",JAM_NATIVE="1",JAM_COPY_PROBE="1",JAM_FORMATS="1"):
                wait_until((host/"invite").exists,"host invite",35)
                with player(guest,"guest",JAM_NATIVE="1",JAM_INVITE=(host/"invite").read_text(),
                            JAM_COPY_PROBE="1",JAM_HEALTH_PROBE="1"):
                    formats = [("FLAC",44100),("MP3",32000),("AAC",44100),("OPUS",48000)]
                    for codec,hz in formats:
                        if codec!="FLAC":
                            (host/"advance").touch()
                        marker=guest/("copy-"+codec)
                        wait_until(marker.exists,"native "+codec+" playback",30)
                        self.assertEqual(int(marker.read_text()),hz)
                        wait_until((guest/("signal-"+codec)).exists, codec+" PCM signal", 8)
                    (guest/"signal-FLAC").unlink()
                    (host/"rapid-skip").touch()
                    wait_until((guest/"signal-FLAC").exists, "FLAC signal after three rapid skips", 30)
                    self.assertFalse(list(guest.glob("listener-*.log")))

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_live_cd_quality_matches_source_samples(self):
        with tempfile.TemporaryDirectory(prefix="kairo-jam-pcm-") as tmp:
            root = Path(tmp)
            host, guest, track = root/"host", root/"guest", root/"source.wav"
            subprocess.run([shutil.which("ffmpeg"), "-v", "error", "-f", "lavfi", "-i",
                            "anoisesrc=duration=45:sample_rate=44100:seed=12", "-ac", "2",
                            "-c:a", "pcm_s16le", str(track)], check=True, timeout=15)
            with player(host, "host", JAM_NATIVE="1", JAM_SOURCE_URL=str(track)):
                wait_until((host/"invite").exists, "host invite", 30)
                with player(guest, "guest", JAM_NATIVE="1", JAM_HEALTH_PROBE="1",
                            JAM_INVITE=(host/"invite").read_text()):
                    wait_until((guest/"pcm-1").exists, "guest decoded samples", 25)
                    self.assertIn("PCM_S16LE 44100 Hz", (guest/"healthy-1").read_text())
                    url = (guest/"guest-url").read_text()
                    state = api(url+"/state")
                    self.assertEqual(state["live_pcm"], ["s16le", 44100, 2])
                    with urlopen(url+"/audio/"+state["epoch"]+"/live.pcm", timeout=8) as response:
                        samples = response.read(44100*4*3)
                    self.assertEqual(len(samples), 44100*4*3)
                    with wave.open(str(track), "rb") as original:
                        self.assertGreaterEqual(original.readframes(original.getnframes()).find(samples), 0)

    def test_native_music_output_reconnect_and_session_restore(self):
        with Relay(("127.0.0.1", 0)) as relay, tempfile.TemporaryDirectory(prefix="kairo-native-audio-") as tmp:
            server = threading.Thread(target=relay.serve_forever, daemon=True)
            server.start()
            try:
                root = Path(tmp)
                host, guest = root/"host", root/"guest"
                queue = [root/"prior1.wav", root/"prior2.wav"]
                for f in queue:
                    make_tone(f, 350, 30)
                with player(host, "host", JAM_RELAY=f"http://127.0.0.1:{relay.server_port}"):
                    wait_until((host/"invite").exists, "host invite", 35)
                    with player(guest, "guest", JAM_INVITE=(host/"invite").read_text(),
                                JAM_PRELOAD_FILES=json.dumps(list(map(str, queue))), JAM_HEALTH_PROBE="1"):
                        wait_until((guest/"healthy-1").exists, "native decoder, output and clock", 30)
                        self.assertTrue((guest/"native-music-player").exists())
                        self.assertFalse(list(guest.glob("listener-*.log")))
                        wait_until((guest/"pcm-1").exists, "non-silent PCM", 8)
                        encoder = json.loads((host/"encoder-1").read_bytes())
                        self.assertEqual(encoder[encoder.index("-c:a")+1], "aac")
                        self.assertEqual(encoder[encoder.index("-b:a")+1], "320k")
                        (guest/"disable-audio").touch()
                        wait_until((guest/"audio-restored").exists, "guest audio reselected", 10)
                        (guest/"reconnect-audio").touch()
                        wait_until((guest/"healthy-2").exists, "manual recovery in same room", 20)
                        wait_until((guest/"pcm-2").exists, "audio after reconnect", 8)
                        (guest/"volume-test").touch()
                        wait_until((guest/"volume-2").exists, "mute and volume", 8)
                        (guest/"lose-output").touch()
                        wait_until((guest/"output-restored").exists, "lost endpoint recovered", 12)
                        self.assertEqual((guest/"output-restored").read_text(), "true")
                        self.assertEqual((guest/"reloaded-output").read_text(), "true")
                        (guest/"leave-room").touch()
                        wait_until((guest/"restored-session").exists, "local session restored", 15)
                        previous=json.loads((guest/"restored-session").read_text())
                        self.assertEqual([entry["filename"] for entry in previous["playlist"]], list(map(str,queue)))
                        self.assertEqual(previous["index"],1)
                        self.assertTrue(previous["pause"])
                        self.assertAlmostEqual(previous["position"],5,delta=.25)
                        self.assertAlmostEqual(previous["speed"],1.25)
            finally:
                relay.shutdown()
                server.join()

    def test_cover_upload_recovers_after_a_transient_failure(self):
        attempts = []

        class InterruptedCover(Handler):
            def dispatch_request(self):
                if self.command == "PUT" and "/cover/" in self.path:
                    attempts.append(self.path.rsplit("/", 1)[-1])
                    if len(attempts) == 1:
                        raise RequestError(503)
                return super().dispatch_request()

        with Relay(("127.0.0.1", 0)) as relay, tempfile.TemporaryDirectory(prefix="kairo-cover-retry-") as tmp:
            relay.RequestHandlerClass = InterruptedCover
            server = threading.Thread(target=relay.serve_forever, daemon=True)
            server.start()
            host, guest = Path(tmp)/"host", Path(tmp)/"guest"
            try:
                with player(host, "host", JAM_RELAY=f"http://127.0.0.1:{relay.server_port}"):
                    wait_until((host/"invite").exists, "host delivering audio", 30)
                    with player(guest, "guest", JAM_INVITE=(host/"invite").read_text()):
                        wait_until((guest/"decoded-1").exists, "guest decoding audio", 30)
                        wait_until((guest/"guest-cover").exists, "guest artwork after a failed upload", 10)
                        (guest/"zoom-cover").touch()
                        wait_until((guest/"zoomed-cover").exists, "open and close guest cover", 8)
                        url = (guest/"guest-url").read_text()
                        state = api(url+"/state")
                        self.assertTrue(state["has_cover"])
                        self.assertEqual(attempts, [str(state["track"]["id"])] * 2)
                        with urlopen(url+f"/cover/{state['track']['id']}", timeout=6) as response:
                            self.assertEqual(len(response.read()), 144*144*4)
            finally:
                relay.shutdown()
                server.join()

    def test_real_players_queue_transport_and_reconnect(self):
        with Relay(("127.0.0.1", 0)) as relay, tempfile.TemporaryDirectory(prefix="kairo-jams-") as tmp:
            server = threading.Thread(target=relay.serve_forever, daemon=True)
            server.start()
            try:
                root = Path(tmp)
                self.exercise(root, f"http://127.0.0.1:{relay.server_port}")
            finally:
                relay.shutdown()
                server.join()

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_bundled_iroh_players_and_reconnect(self):
        with tempfile.TemporaryDirectory(prefix="kairo-jams-iroh-") as tmp:
            self.exercise(Path(tmp), None)

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_interactive_guest_can_move_and_remove_the_playing_track(self):
        with tempfile.TemporaryDirectory(prefix="kairo-jam-queue-edit-") as tmp:
            root = Path(tmp)
            host, guest = root/"host", root/"guest"
            with player(host, "host", JAM_NATIVE="1"):
                wait_until((host/"invite").exists, "native Jam", 30)
                with player(guest, "guest", JAM_NATIVE="1", JAM_QUEUE_EDIT="1",
                            JAM_INVITE=(host/"invite").read_text()):
                    wait_until((guest/"decoded-1").exists, "guest audio")
                    wait_until((guest/"guest-format").exists, "guest audio format", 10)
                    wait_until((guest/"guest-integrations").exists, "guest music for Discord and Last.fm", 10)
                    url = (guest/"guest-url").read_text()
                    (host/"interactive").touch()
                    def interactive():
                        state = api(url+"/state")
                        return state if state["interactive"] else None
                    state = wait_until(interactive, "interactive queue")
                    track_id = state["track"]["id"]
                    epoch = state["epoch"]
                    (guest/"reorder-current").write_text("1")
                    wait_until(lambda: api(url+"/state")["queue"][-1]["place"]=="current",
                               "current track moved to the end")
                    after = api(url+"/state")
                    self.assertEqual(after["track"]["id"], track_id)
                    self.assertEqual(after["epoch"], epoch)
                    (guest/"delete-current").write_text(str(len(after["queue"])))
                    wait_until(lambda: all(row["id"]!=track_id for row in api(url+"/state")["queue"]),
                               "the regular Remove button removes the playing track")

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_guest_library_play_starts_the_uploaded_track_without_leaving(self):
        with tempfile.TemporaryDirectory(prefix="kairo-jam-library-play-") as tmp:
            root = Path(tmp)
            host, guest = root/"host", root/"guest"
            with player(host, "host", JAM_NATIVE="1"):
                wait_until((host/"invite").exists, "native Jam", 30)
                with player(guest, "guest", JAM_NATIVE="1", JAM_OFFER_PLAY="1", JAM_QUEUE_EDIT="1",
                            JAM_INVITE=(host/"invite").read_text()):
                    wait_until((guest/"decoded-1").exists, "guest audio")
                    url = (guest/"guest-url").read_text()
                    original = api(url+"/state")["queue"]
                    (host/"interactive").touch()
                    (guest/"offer-track").touch()
                    wait_until(lambda: api(url+"/state").get("track", {}).get("title")=="Delta from guest",
                               "host plays the guest's Library selection", 30)
                    wait_until((guest/"decoded-2").exists, "guest plays the new track")
                    rows = api(url+"/state")["queue"]
                    self.assertEqual((rows[1]["title"], rows[1]["place"]), ("Delta from guest", "current"))
                    self.assertEqual(rows[0]["place"], "past")
                    self.assertEqual(rows[0]["id"], original[0]["id"])
                    self.assertEqual(rows[2:], original[1:], "All upcoming queue entries must stay upcoming")
                    self.assertFalse((guest/"guest-ended").exists())

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_guest_m4a_with_long_metadata_plays_at_the_queue_boundary(self):
        with tempfile.TemporaryDirectory(prefix="kairo-jams-m4a-") as tmp:
            root = Path(tmp)
            host, guest = root / "host", root / "guest"
            first, offered = root / "Host track.wav", root / "Guest song.m4a"
            make_tone(first, 440, 55)
            metadata = root / "track.ffmeta"
            embedded = root / "embedded.png"
            make_cover(embedded, (210, 35, 30))
            make_cover(root / "Guest song.png")
            artist_prefix = "a" * 159
            metadata.write_text(";FFMETADATA1\nartist=" + artist_prefix + "\U0001f3b5" + "b" * 40_000 + "\n", encoding="utf-8")
            subprocess.run([shutil.which("ffmpeg"), "-v", "error", "-f", "lavfi", "-i", "sine=frequency=730",
                            "-f", "ffmetadata", "-i", str(metadata), "-i", str(embedded),
                            "-map", "0:a:0", "-map", "2:v:0", "-map_metadata", "1", "-t", "30",
                            "-c:a", "alac", "-c:v", "mjpeg", "-disposition:v:0", "attached_pic",
                            str(offered)], check=True, timeout=15)
            with player(host, "host", JAM_NATIVE="1", JAM_SOURCE_URL=str(first), JAM_LOOP_FILE="no"):
                wait_until((host / "invite").exists, "host Music Jam", 35)
                with player(guest, "guest", JAM_NATIVE="1", JAM_SUBTITLE_PROBE="1", JAM_OFFER_SOURCE=offered.as_posix(),
                            JAM_INVITE=(host / "invite").read_text()):
                    wait_until((guest / "decoded-1").exists, "guest decoding the host track", 30)
                    url = (guest / "guest-url").read_text()
                    (host / "interactive").touch()
                    (guest / "offer-track").touch()
                    row = wait_until(lambda: next((row for row in api(url + "/state")["queue"]
                                                  if row["title"] == "Guest song"), None), "guest M4A queued", 30)
                    # Advance by reaching the preceding track's end.
                    send_seek(host, 49)

                    def playing_offer():
                        state = api(url + "/state")
                        current = state.get("track") or {}
                        if current.get("id") != row["id"] or state["status"] != "playing":
                            return None
                        for sample in guest.glob("subtitle-state-*"):
                            try:
                                decoded = json.loads(sample.read_text(encoding="utf-8"))
                            except (OSError, ValueError):
                                continue
                            if (decoded.get("path", "").endswith((f"/audio/{state['epoch']}/live.m3u8",
                                                                f"/audio/{state['epoch']}/live.ts",
                                                                f"/audio/{state['epoch']}/live.pcm"))
                                    and (decoded.get("time-pos") or 0) > 1):
                                return current

                    current = wait_until(playing_offer, "guest decoding the offered M4A", 25)
                    self.assertEqual(current["title"], "Guest song")
                    self.assertEqual(current["artist"], artist_prefix)
                    shared = next((host / "spool").glob("kairo-jam-*-track-*.mka"))

                    def audio_hash(path):
                        return subprocess.check_output([shutil.which("ffmpeg"), "-v", "error", "-i", str(path),
                                                        "-map", "0:a:0", "-c", "copy", "-f", "hash", "-"],
                                                       text=True, timeout=10).strip()

                    self.assertEqual(audio_hash(shared), audio_hash(offered),
                                     "The shared copy must contain the original audio packets")
                    wait_until(lambda: api(url + "/state").get("has_cover"), "offered track's cover", 12)
                    with urlopen(url + f"/cover/{current['id']}", timeout=6) as response:
                        cover = response.read()
                    middle = ((144 // 2) * 144 + 144 // 2) * 4
                    blue, green, red, alpha = cover[middle:middle+4]
                    self.assertGreater(red, 180)
                    self.assertLess(max(blue, green), 65)
                    self.assertEqual(alpha, 255)

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_delayed_state_prefers_live_audio_over_progressive_copy(self):
        with tempfile.TemporaryDirectory(prefix="kairo-delayed-jam-") as tmp:
            host, guest = Path(tmp)/"host", Path(tmp)/"guest"
            with player(host, "host", JAM_NATIVE="1", JAM_COPY_PROBE="1", JAM_MUSIC_DURATION="50"):
                wait_until((host/"invite").exists, "native Jam", 30)
                with player(guest, "guest", JAM_NATIVE="1", JAM_COPY_PROBE="1", JAM_HEALTH_PROBE="1",
                            JAM_DELAY_STATE="1.25", JAM_INVITE=(host/"invite").read_text()):
                    wait_until((guest/"pcm-1").exists, "live audio under delayed polling", 30)
                    wait_until((guest/"healthy-1").exists, "guest clock running", 8)
                    (guest/"offline").touch()
                    wait_until((guest/"delayed-offline").exists, "delayed control outage", 8)
                    time.sleep(3)
                    (guest/"offline").unlink()
                    wait_until((guest/"delayed-resumed").exists, "still playing after control outage", 10)
                    self.assertEqual((guest/"delayed-resumed").read_text(), "1")
                    self.assertFalse((guest/"using-copy").exists())
                    self.assertFalse((guest/"next-copy-ready").exists())

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_paused_decoder_with_metadata_falls_back_to_live_audio(self):
        with tempfile.TemporaryDirectory(prefix="kairo-stalled-copy-") as tmp:
            host, guest = Path(tmp)/"host", Path(tmp)/"guest"
            with player(host, "host", JAM_NATIVE="1", JAM_COPY_PROBE="1", JAM_MUSIC_DURATION="40"):
                wait_until((host/"invite").exists, "native Jam", 30)
                with player(guest, "guest", JAM_NATIVE="1", JAM_COPY_PROBE="1",
                            JAM_STUCK_COPY="1", JAM_INVITE=(host/"invite").read_text()):
                    wait_until((guest/"held-copy").exists, "paused copy", 25)
                    wait_until((guest/"fallback-playing").exists, "automatic live audio recovery", 16)
                    held = (guest/"held-copy").read_text()
                    recovered = (guest/"fallback-playing").read_text()
                    self.assertEqual(int(recovered), int(held)+1)
                    reason = (guest/"audio-reason").read_text()
                    self.assertIn("Progressive copy | Decoder paused", reason)
                    self.assertNotIn("http", reason)
                    stalled = json.loads((guest/("subtitle-state-"+held)).read_text())
                    self.assertTrue(stalled["pause"])
                    self.assertTrue(stalled["audio-codec-name"])
                    self.assertNotEqual(stalled["aid"], "no")
                    def moving():
                        try:
                            data = json.loads((guest/("subtitle-state-"+recovered)).read_text())
                            return data.get("time-pos", 0) > 0 and data.get("pause") is False
                        except (OSError, ValueError):
                            return False
                    wait_until(moving, "recovered guest player advances")

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_progressive_music_copy_serves_ranges_and_seeks_in_the_same_player(self):
        with tempfile.TemporaryDirectory(prefix="kairo-jams-progressive-") as tmp:
            root = Path(tmp)
            host, guest = root / "host", root / "guest"
            with player(host, "host", JAM_NATIVE="1", JAM_COPY_PROBE="1"):
                wait_until((host/"invite").exists, "native Jam", 30)
                with player(guest, "guest", JAM_NATIVE="1", JAM_COPY_PROBE="1", JAM_INVITE=(host/"invite").read_text()):
                    wait_until((guest/"using-progressive").exists, "guest started a seekable HTTP copy", 25)
                    url = (guest/"guest-url").read_text()
                    state = api(url+"/state")
                    track = state["track"]["id"]
                    size = state["track_copies"][str(track)]
                    with urlopen(Request(url+f"/track/{track}", headers={"Range":"bytes=0-31"}), timeout=6) as response:
                        self.assertEqual(response.status, 206)
                        self.assertEqual(response.headers["Content-Range"], f"bytes 0-31/{size}")
                        self.assertEqual(response.read()[:4], b"\x1aE\xdf\xa3")
                    with self.assertRaises(HTTPError) as rejected:
                        urlopen(Request(url+f"/track/{track}", headers={"Range":f"bytes={size}-"}), timeout=6)
                    self.assertEqual(rejected.exception.code, 416)
                    child = (guest/"using-progressive").read_text()
                    probe = guest/("subtitle-state-"+child)

                    def sample():
                        try:
                            return json.loads(probe.read_text())
                        except (OSError, ValueError):
                            return {}

                    wait_until(lambda: sample().get("time-pos", 0)>0 and sample().get("pause") is False,
                               "progressive player starts audio")
                    (host/"interactive").touch()
                    (guest/"control-seek").touch()
                    def aligned():
                        value=sample().get("time-pos", 0)
                        host_pos=api(url+"/state")["track"]["position"]/1000
                        return value>=14.5 and abs(host_pos-value)<.8
                    wait_until(aligned, "same progressive player follows a seek and stays aligned")

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_bundled_iroh_cached_track_keeps_playing_after_a_brief_drop(self):
        with tempfile.TemporaryDirectory(prefix="kairo-jams-copy-") as tmp:
            root = Path(tmp)
            host, guest = root / "host", root / "guest"
            with player(host, "host", JAM_NATIVE="1", JAM_COPY_PROBE="1", JAM_MUSIC_DURATION="28"):
                wait_until((host / "invite").exists, "native Jam", 30)
                with player(guest, "guest", JAM_NATIVE="1", JAM_COPY_PROBE="1", JAM_INVITE=(host / "invite").read_text()):
                    wait_until((guest / "next-copy-ready").exists, "upcoming track cached before playback", 30)
                    url = (guest / "guest-url").read_text()
                    self.assertIn("track_copies", api(url + "/state"))
                    (host / "interactive").touch()
                    wait_until(lambda: api(url + "/state")["interactive"], "guest playback controls")
                    (guest / "control-next").touch()
                    child = wait_until(lambda: (guest / "using-local-copy").read_text() or None
                                       if (guest / "using-local-copy").exists() else None, "guest playing the temporary copy")
                    probe = guest / ("subtitle-state-" + child)

                    def position():
                        try:
                            state = json.loads(probe.read_text())
                            path = state.get("path", "")
                            if "-receive-" in path and path.endswith(".mka"):
                                return state.get("time-pos", 0)
                        except (OSError, ValueError):
                            pass
                        return 0

                    wait_until(position, "local file decoding")
                    (guest / "control-seek").touch()
                    start = wait_until(lambda: position() if abs(position() - 15) < 1.2 else None,
                                       "seek applied within the same local copy decoder")
                    (guest / "copy-outage").touch()
                    wait_until((guest / "offline").exists, "short guest outage began")
                    self.assertTrue(wait_until(lambda: position() > start + 1.5, "copy kept playing through the outage", 3))
                    self.assertTrue((guest / "offline").exists())
                    (guest / "exit").touch()
                self.assertFalse(list((guest / "spool").glob("*-receive-*.mka")))

    def test_open_song_during_watch_keeps_guest_and_plays_music(self):
        with Relay(("127.0.0.1", 0)) as relay, tempfile.TemporaryDirectory() as tmp:
            server = threading.Thread(target=relay.serve_forever, daemon=True)
            server.start()
            try:
                host, guest = Path(tmp)/"host", Path(tmp)/"guest"
                with player(host, "host", JAM_RELAY=f"http://127.0.0.1:{relay.server_port}", JAM_WATCH="1"):
                    wait_until((host/"invite").exists, "video invite", 35)
                    make_tone(host/"Alpha.wav", 660, 35)
                    with player(guest, "guest", JAM_INVITE=(host/"invite").read_text(), JAM_HEALTH_PROBE="1"):
                        wait_until((guest/"video-before-song").exists, "guest decoded video", 25)
                        (host/"open-song").touch()
                        wait_until((guest/"song-after-video").exists, "guest music view and PCM", 25)
                        self.assertGreater(float((guest/"song-after-video").read_text()), -80)
            finally:
                relay.shutdown()
                server.join()

    def test_watch_together_decodes_and_resumes_in_the_same_player(self):
        with Relay(("127.0.0.1", 0)) as relay, tempfile.TemporaryDirectory(prefix="kairo-watch-") as tmp:
            server = threading.Thread(target=relay.serve_forever, daemon=True)
            server.start()
            try:
                self.exercise_watch(Path(tmp), f"http://127.0.0.1:{relay.server_port}")
            finally:
                relay.shutdown()
                server.join()

    def test_watch_together_recovers_after_media_fetch_failure(self):
        unavailable, failed = threading.Event(), threading.Event()

        class InterruptedMedia(Handler):
            def audio(self, room, host, epoch, name, body, now):
                if not host and self.command == "GET" and unavailable.is_set():
                    failed.set()
                    raise RequestError(503)
                return super().audio(room, host, epoch, name, body, now)

        with Relay(("127.0.0.1", 0)) as relay, tempfile.TemporaryDirectory(prefix="kairo-watch-outage-") as tmp:
            relay.RequestHandlerClass = InterruptedMedia
            server = threading.Thread(target=relay.serve_forever, daemon=True)
            server.start()
            host, guest = Path(tmp)/"host", Path(tmp)/"guest"
            try:
                with player(host, "host", JAM_WATCH="1", JAM_VIDEO_DURATION="90",
                            JAM_RELAY=f"http://127.0.0.1:{relay.server_port}"):
                    wait_until((host/"invite").exists, "host sharing video", 30)
                    with player(guest, "guest", JAM_INVITE=(host/"invite").read_text(), JAM_WATCH_PROBE="1"):
                        wait_until((guest/"video-1-1").exists, "guest decoded hosted video", 25)
                        url = (guest/"guest-url").read_text()
                        epoch = api(url+"/state")["epoch"]

                        def decoded():
                            try:
                                return json.loads((guest / "subtitle-state-1").read_text())
                            except (OSError, ValueError):
                                return {}

                        unavailable.set()
                        wait_until(failed.is_set, "actual media request interrupted")
                        time.sleep(2)
                        unavailable.clear()
                        progress = None

                        def resumed():
                            nonlocal progress
                            state, probe = api(url+"/state"), decoded()
                            position = probe.get("time-pos")
                            path = probe.get("path", "")
                            key = (path, probe.get("decoder-seek-count"))
                            if (state.get("status") != "playing" or state.get("clock", {}).get("paused") is not False
                                    or probe.get("pause") is not False or probe.get("seeking") is True
                                    or not isinstance(position, (int, float))
                                    or not path.endswith("/audio/"+state["epoch"]+"/live.m3u8")):
                                progress = None
                                return False
                            if progress is None or progress[0] != key or position < progress[1]:
                                progress = (key, position)
                            return position > progress[1]+2

                        wait_until(resumed,
                                   "same player continued after delivery resumed", 20)
                        self.assertEqual(api(url+"/state")["epoch"], epoch)
                        self.assertFalse((guest/"listener-2.log").exists())
            finally:
                unavailable.clear()
                relay.shutdown()
                server.join()

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_bundled_iroh_watch_together(self):
        with tempfile.TemporaryDirectory(prefix="kairo-watch-iroh-") as tmp:
            self.exercise_watch(Path(tmp), None)

    @unittest.skipUnless(os.getenv("KAIRO_JAMS_TEST_PEER"), "packaged Iroh helper is required")
    def test_direct_music_and_watch_share_site_approval_between_rooms(self):
        with tempfile.TemporaryDirectory(prefix="kairo-direct-iroh-") as tmp:
            root = Path(tmp)
            media = root / "source.mkv"
            subprocess.run([shutil.which("ffmpeg"), "-v", "error", "-f", "lavfi", "-i",
                            "testsrc2=size=320x180:rate=24", "-f", "lavfi", "-i", "sine=frequency=440",
                            "-t", "40", "-c:v", "libx264", "-preset", "ultrafast",
                            "-c:a", "aac", str(media)], check=True, timeout=30)
            url = "https://soundcloud.com/kairo-fixture/public-track"
            setup = root / "source.json"
            setup.write_text(json.dumps({
                "url": url, "opened_url": str(media),
                "metadata": {"webpage_url": url, "original_url": url, "extractor_key": "Soundcloud",
                             "title": "Public track fixture", "availability": "public", "is_live": False},
            }), encoding="utf-8")
            opts = dict(JAM_NATIVE="1", JAM_SOURCE_URL=url, JAM_SOURCE_SETUP=str(setup))
            music, watch, guest = root / "music", root / "watch", root / "guest"

            def marker_json(path):
                try:
                    return json.loads(path.read_text())
                except (OSError, ValueError):
                    return {}

            with player(music, "host", **opts), player(watch, "host", JAM_WATCH="1", **opts):
                wait_until((music/"invite").exists, "host sharing a public track", 30)
                wait_until((watch/"invite").exists, "host sharing a public video", 30)
                with player(guest, "guest", JAM_NATIVE="1", JAM_INVITE=(music/"invite").read_text(),
                            JAM_DIRECT_FIXTURE=str(media), JAM_WATCH_PROBE="1"):
                    wait_until((guest/"awaiting-site-approval").exists, "guest sees first-time site approval")
                    self.assertFalse((guest/"listener-1.log").exists())
                    (guest/"approve-site").touch()
                    wait_until(lambda: (guest/"config/kairo-jam-sites.json").exists(), "saved site approval")
                    self.assertEqual(marker_json(guest/"config/kairo-jam-sites.json"), {"soundcloud.com": True})
                    child = guest/"subtitle-state-1"
                    wait_until(lambda: marker_json(child).get("time-pos", 0) > 0, "guest decodes online audio")
                    (music/"pause").touch()
                    wait_until(lambda: marker_json(child).get("pause") is True, "music guest follows pause")
                    (music/"seek").touch()
                    wait_until(lambda: abs(marker_json(child).get("time-pos", 0)-15) < 1, "music guest follows seek")
                    (guest/"switch-room").write_text((watch/"invite").read_text())
                    wait_until((guest/"video-1-1").exists, "saved approval opens the video in the next room", 25)
                    self.assertEqual((guest/"video-1-1").read_text(), "320x180")
                    self.assertFalse((music/"encoder-1").exists())
                    self.assertFalse((watch/"encoder-1").exists())

    def exercise_watch(self, root, base):
        host, guest = root/"host", root/"guest"
        host_opts = {"JAM_RELAY":base} if base else {"JAM_NATIVE":"1"}
        guest_opts = {} if base else {"JAM_NATIVE":"1"}
        with player(host, "host", JAM_WATCH="1", **host_opts):
            wait_until((host/"invite").exists,"host sharing video",30)
            invite = (host/"invite").read_text()
            if not base:
                self.assertTrue(invite.startswith("KJ2-"), "Watch Together must publish a KJ2 invite")
            with player(guest, "guest", JAM_INVITE=invite, JAM_WATCH_PROBE="1", **guest_opts):
                wait_until((guest/"video-1-1").exists,"guest decoded hosted video",25)
                self.assertTrue((guest/"native-watch-player").exists(), "Watch must attach to the existing guest player")
                url = (guest/"guest-url").read_text()
                def decoded():
                    try:
                        return json.loads((guest/"subtitle-state-1").read_text())
                    except (OSError, ValueError):
                        return {}
                self.assertEqual(api(url+"/state")["media_kind"], "video")
                self.assertFalse(api(url+"/state")["can_offer"])
                self.assertEqual((guest/"video-1-1").read_text(), "960x540")
                wait_until(lambda: decoded().get("pause") is False, "guest joined the shared presentation clock")
                epoch = api(url+"/state")["epoch"]
                (guest/"watch-outage").touch()
                wait_until((guest/"watch_drop").exists, "short state connection interruption started")
                wait_until(lambda: not (guest/"offline").exists() and decoded().get("pause") is False,
                           "same guest player recovered its state connection")
                self.assertEqual(api(url+"/state")["epoch"], epoch)
                state = api(url+"/state")
                self.assertFalse(state["interactive"])
                self.assertFalse(state.get("playback_controls", False))
                with self.assertRaises(HTTPError) as denied:
                    api(url+"/queue", {"action": "pause", "id": state["track"]["id"],
                                       "revision": state["revision"]})
                self.assertEqual(denied.exception.code, 403)
                (host/"pause").touch()
                wait_until(lambda: api(url+"/state")["status"] == "paused" and decoded().get("pause") is True,
                           "guest playback to follow the host's pause")
                def aligned_pause():
                    state, probe = api(url+"/state"), decoded()
                    position, start = probe.get("time-pos"), probe.get("demuxer-start-time")
                    if (probe.get("pause") is not True or probe.get("seeking")
                            or not isinstance(position, (int, float)) or not isinstance(start, (int, float))):
                        return None
                    clock = state["clock"]
                    source = position + start - clock["offset"]/1000 + clock["source_start"]/1000
                    if state["status"] == "paused" and abs(source-clock["presentation_position"]/1000)<.1:
                        return probe, source
                paused, paused_source = wait_until(aligned_pause, "guest paused on the shared frame")
                time.sleep(1.6)
                _, held_source = wait_until(aligned_pause, "guest retained the shared frame", 3)
                self.assertLess(abs(held_source-paused_source), .1)
                self.assertEqual(api(url+"/state")["epoch"], epoch, "Pause retains the existing buffered stream")
                (host/"resume").touch()
                wait_until(lambda: api(url+"/state")["status"] == "playing" and decoded().get("pause") is False,
                           "same guest player resumes the retained stream")
                wait_until(lambda: decoded().get("time-pos", 0)>paused["time-pos"]+1, "resumed HLS timestamps advance")
                self.assertEqual(api(url+"/state")["epoch"], epoch)
                seeking_at=time.monotonic()
                previous_loads=len(list(guest.glob('video-info-1-*')))
                send_seek(host, 20)
                def sought():
                    state, probe=api(url+"/state"), decoded()
                    return (state["epoch"] != epoch and len(list(guest.glob('video-info-1-*')))>previous_loads
                            and isinstance(probe.get("time-pos"), (int, float))
                            and probe.get("path", "").endswith("/audio/"+state["epoch"]+"/live.m3u8"))
                wait_until(sought,"same main guest player decoded after a normal timeline seek",25)
                print(f'Watch seek to decoded frame: {time.monotonic()-seeking_at:.2f}s')
                self.assertGreaterEqual(api(url+"/state")["track"]["position"], 18_000)
                self.assertFalse((guest/"listener-1.log").exists(), "Watch must not spawn a separate video player")
                (host/"exit").touch()
                wait_until((guest/"guest-ended").exists,"guest noticed the room end")

    def exercise(self, root, base):
        host, guest = root/"host", root/"guest"
        host_opts = {"JAM_RELAY":base} if base else {"JAM_NATIVE":"1"}
        guest_opts = {} if base else {"JAM_NATIVE":"1"}
        with player(host, "host", **host_opts):
            wait_until((host/"invite").exists,"host delivering AAC audio",30)
            invite = (host/"invite").read_text()
            if not base:
                self.assertTrue(invite.startswith("KJ2-"), f"Unexpected invite format ({len(invite)} characters)")
                self.assertLessEqual(len(invite), 100)
            with player(guest, "guest", JAM_INVITE=invite, **guest_opts):
                wait_until((guest/"decoded-1").exists,"native guest decoding",30)
                url = (guest/"guest-url").read_text()
                state = api(url+"/state")
                self.assertEqual(state["guest_count"], 1)
                self.assertEqual(state["track"]["duration"], 120_000)
                self.assertGreater(state["track"]["position"], 0)
                wait_until((guest/"guest-cover").exists,"guest rendered host artwork")
                with urlopen(url+f"/cover/{state['track']['id']}", timeout=6) as response:
                    self.assertEqual(len(response.read()), 144*144*4)
                wait_until((host/"host-sees-guest").exists,"host saw a connected guest")
                (guest/"volume-test").touch()
                wait_until((guest/"volume-1").exists,"Jam audio player applied volume and mute")
                self.assertFalse(state["interactive"])
                self.assertEqual(state["status"], "playing")
                self.assertEqual([row["title"] for row in state["queue"]], ["Alpha", "Beta", "Gamma"])
                with self.assertRaises(HTTPError) as denied:
                    api(url+"/queue", {"action":"add", "revision":state["revision"], "id":state["queue"][0]["id"]})
                with denied.exception as response:
                    self.assertEqual(response.code, 403)
                with self.assertRaises(HTTPError) as denied:
                    api(url+"/queue", {"action":"pause", "revision":state["revision"], "id":state["track"]["id"]})
                self.assertEqual(denied.exception.code, 403)
                if not base:
                    with self.assertRaises(HTTPError) as denied_create:
                        api(url.split("/api/jams/")[0]+"/api/jams/rooms", {})
                    with denied_create.exception as response:
                        self.assertEqual(response.code, 404)
                (host/"interactive").touch()
                wait_until((guest/"queue").exists,"guest append and reorder")
                (guest/"reconnect-test").touch()
                wait_until((guest/"reconnected").exists,"native guest reconnection")
                wait_until((guest/"volume-2").exists,"volume and mute persisted on reconnect")
                (guest/"control-pause").touch()
                wait_until((guest/"guest-paused").exists,"guest button paused the host and the stream")
                self.assertEqual(api(url+"/state")["guest_count"], 1)
                (guest/"control-play").touch()
                wait_until((guest/"decoded-3").exists,"guest resumed on new stream")
                (guest/"control-seek").touch()
                wait_until((guest/"decoded-4").exists,"guest decoded after host seek")
                self.assertGreaterEqual(api(url+"/state")["track"]["position"], 15_000)
                (guest/"control-next").touch()
                wait_until((guest/"decoded-5").exists,"guest decoded new track")
                self.assertEqual(api(url+"/state")["queue"][1]["place"], "current")
                if not base:
                    (guest/"offer-track").touch()
                    wait_until(lambda: any(row["title"]=="Delta from guest" for row in api(url+"/state")["queue"]),
                               "an audio file from the guest joined the host queue",30)
                    (host/"play-offer").touch()
                    wait_until((guest/"decoded-6").exists,"audio from the guest-owned track")
                    state = api(url+"/state")
                    self.assertEqual(state["track"]["title"], "Delta from guest")
                    # Some FFmpeg builds include one 1024-sample AAC frame of encoder priming.
                    self.assertAlmostEqual(state["track"]["duration"], 30_000, delta=22)
                state = api(url+"/state")
                current = next(index for index, row in enumerate(state["queue"]) if row["place"] == "current")
                previous = state["queue"][current-1]["id"]
                (guest/"control-previous").touch()
                wait_until(lambda: api(url+"/state")["track"]["id"] == previous, "guest skipped to previous track")
                (host/"exit").touch()
                wait_until((guest/"guest-ended").exists,"guest noticed host closing")
        self.assertFalse(list((host/"spool").glob("kairo-jam-*")))
        self.assertFalse(list((guest/"spool").glob("kairo-jam-*")))
        self.assertNotIn("kairo-jam-", (host/"config"/"kairo-history.json").read_text())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", type=Path)
    parser.add_argument("--guest", type=Path)
    args, other = parser.parse_known_args()
    if args.host:
        with player(args.host, "host", JAM_RELAY=os.environ["JAM_RELAY"]):
            wait_until((args.host/"invite").exists,"host streaming",30)
            (args.host/"interactive").touch()
            print("Host ready", flush=True)
            wait_until((args.host/"exit").exists,"release test host",600)
    elif args.guest:
        with player(args.guest, "guest", JAM_INVITE=os.environ["JAM_INVITE"]):
            (args.guest/"reconnect-test").touch()
            wait_until((args.guest/"queue").exists,"cross-network queue append and move",40)
            wait_until((args.guest/"reconnected").exists,"cross-network reconnect and audio decode",40)
            print("Guest decoded audio, edited the queue and decoded audio again after reconnect", flush=True)
    else:
        unittest.main(argv=[__file__,*other])


if __name__ == "__main__":
    main()
