local function run_case(code,scenario)
    local state={now=100, idle=false, network=false, seeking=false, cached=false,
        path='C:/tmp/test-audio.m4a', drive=3, audio=true, kernel_calls=0, released=0}
    local E=setmetatable({}, {__index=_G})
    E._G=E
    E.jit={os='Windows'}
    E.require=function(k)
        assert(k=='ffi')
        return {cdef=function() end,cast=function(_,v) return v end,load=function()
            return {GetCurrentProcess=function() return -1 end,GetDriveTypeA=function() return state.drive end,
                SetProcessWorkingSetSize=function(handle,low,high)
                    assert(handle==-1 and low==-1 and high==-1)
                    state.kernel_calls=state.kernel_calls+1;return 1
                end}
        end}
    end
    local timers={}
    E.mp={get_time=function() return state.now end,
         add_periodic_timer=function(n,f) timers[n]=f;return {} end,add_timeout=function() end,
         add_key_binding=function() end,observe_property=function() end}
    E.X={media_loaded=true,library={files={}},music_queue_cache={},playlist_view={},audio_file=function() return state.audio end,
         jam_room=function() return state.room,state.joining,state.watch_opening end,
         clear_surface_cache=function() end,clear_measure_cache=function() end,
         release_playlist_rows=function() state.released=state.released+1 end}
    E.prefs={ui_clock='no'}
    E.idle=function() return state.idle end
    E.set_mode=function(m) E.mode=m end
    E.tick=function() end
    E.last_input=100
    E.gb=function(k,d)
       local keys={['demuxer-via-network']='network',['seeking']='seeking',['paused-for-cache']='cached'}
       local target=keys[k]
       if target and state[target]~=nil then return state[target] end
       return d
    end
    E.gp=function(k,d) if k=='path' then return state.path end return d end
    E.clamp=function(n,a,b) return math.min(math.max(n,a),b) end
    assert(load(code,'@scheduler','t',E))()
    local f=assert(timers[2])
    E.X.tray_session={hidden_at=100}
    E.X.tray_hidden=true
    E.mode='library'
    local function tick_at(n) state.now=n;f() end
    scenario(E.X,state,tick_at,E)
end
local function verify(candidate)
    run_case(candidate,function(X,s,tick)
      tick(104.9);assert(s.kernel_calls==0 and X.tray_session.hidden_at==100)
      tick(105);assert(s.kernel_calls==1 and s.released==1 and X.tray_session.hidden_at==nil and X.music_queue_cache==nil)
      tick(109);tick(110);assert(s.kernel_calls==1 and s.released==1)
      X.tray_session={hidden_at=110};tick(115);tick(134.9);assert(s.kernel_calls==1)
      tick(135);assert(s.kernel_calls==2 and s.released==2)
    end)
    local blockers={
      function(X,s) X.tray_hidden=false end,
      function(X,s) X.tray_session.hidden_at=nil end,
      function(X,s) X.media_loaded=false end,
      function(X,s) X.loading_media=1 end,
      function(X,s) X.buffering=true end,
      function(X,s) X.recording=true end,
      function(X,s) X.scan_busy=true end,
      function(X,s) X.thumb_job={} end,
      function(X,s) X.resize_until=120 end,
      function(X,s) s.network=true end,
      function(X,s) s.network=nil end,
      function(X,s) s.seeking=true end,
      function(X,s) s.cached=true end,
      function(X,s) s.audio=false end,
      function(X,s) s.room={} end,
      function(X,s) s.joining=true end,
      function(X,s) s.watch_opening=true end,
      function(X,s) s.path='https://test.invalid/audio' end,
      function(X,s) s.path=[[\\host\share\file.m4a]] end,
      function(X,s) s.path='relative.m4a' end,
      function(X,s) s.drive=4 end,
      function(X,s) s.drive=0 end,
    }
    for i,block in ipairs(blockers) do
        run_case(candidate,function(X,s,tick)
            block(X,s);tick(105);tick(107)
            assert(s.kernel_calls==0 and s.released==0,'trim under forbidden case '..i)
        end)
    end
    return #blockers
end
local file=assert(io.open('kairo-modules/system/core/scheduler.lua','rb'))
local code=file:read('*a');file:close()
assert(verify(code)==22)
print('Tray trim: acknowledged hide, 5-second delay, one-shot and 30-second cooldown, 22 excluded states verified')
