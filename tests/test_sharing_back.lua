-- Exercise the actual Back stack and sharing actions with a fake local peer.
local function noop() end
local function run(origin,action)
    local preview,closed,stopped
    local env=setmetatable({mode=origin,sel=3,offset=2,hits={},prefs={},list_names={},
        path=function(p) return p end,read=function() return {} end,toast=noop,
        idle=function() return true end,gb=function() return false end,
        io={open=function(name)
            if name:match('%.stop$') then stopped=true end
            return {write=function() return true end,close=function() return true end}
        end},os={time=function() return 1 end,remove=noop,rename=function() return true end},
        utils={getpid=function() return 5 end,format_json=function() return '{}' end,parse_json=function()
            return {files={{path='/music/song.flac',size=1024,stamp='ok'}}}
        end},
        mp={register_script_message=noop,get_time=function() return 1 end,
            set_property_bool=noop,set_property=noop,add_periodic_timer=function() return {kill=noop} end,
            command_native_async=function(opts,done)
                if opts.args[2]=='--share-preview' then preview=done else closed=done end
                return 1
            end},
        X={invalidate=noop,motion_ms=function() return 0 end,shown={},icon_shown={},apply_video_margins=noop,
            browser={stack={}},snapshot=function() return {album='Test'} end,
            restore=function(state) assert(state.album=='Test') end,jam_room=noop,
            file_dialog=function(_,_,_,cb) cb('/music/song.flac') end,
            basename=function() return 'song.flac' end,dirname=function() return '/music' end}
    },{__index=_G})
    for _,name in ipairs({'ui/navigation','input/navigation','pages/home','media/sharing'}) do
        assert(loadfile('kairo-modules/system/'..name..'.lua','t',env))()
    end
    local X=env.X
    local function choose(title)
        for _,row in ipairs(X.sharing_rows()) do if row.title==title then row.fn();return end end
        error('Missing sharing action '..title)
    end
    if origin=='home' then X.share_open();choose('Send media')
    else X.share_selection({'/music/song.flac'}) end
    assert(env.mode=='sharing-send')
    if action~='checking' then preview(true,{status=0,stdout='ok'}) end
    if action=='start' or action=='stop' or action=='ended' then
        choose('Start sharing')
        assert(env.mode=='sharing-files')
        if action=='stop' then choose('Stop sharing');assert(stopped)
        elseif action=='ended' then closed()
        else env.back();assert(not stopped,'Back must keep sharing active') end
    else
        X.mouse_back()
        if action=='checking' then preview(true,{status=0,stdout='ok'}) end
    end
    if origin=='home' then
        assert(env.mode=='sharing','Expected Media Sharing, got '..env.mode)
        assert(X.sharing_rows()[1].title=='Send media')
        if action=='start' then
            choose('Send media');assert(env.mode=='sharing-files')
            choose('Stop sharing');assert(env.mode=='sharing')
        end
        env.back()
    end
    assert(env.mode==origin and env.sel==3 and env.offset==2,'Lost previous page or selection')
end
for _,origin in ipairs({'home','library'}) do
    for _,action in ipairs({'start','checking','review','stop','ended'}) do run(origin,action) end
end
print('Send media Back restores the lobby or library and preserves active sends')
