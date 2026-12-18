-- Exact installed Lua. Player commands, mailbox bytes and requests are all mocked.
local prefix='kairo-modules/system/'
local function noop() end
local function world()
  local local_calls,remote_calls={},{}
  local payload,mail,poll,complete
  local X={shown={},icon_shown={},wake=noop,abort_thumbnail=noop,reset_osd_overlay=noop,trim_memory=noop,
           language_text=function(_,en)return en end,ui_text=function(s)return s end}
  local e=setmetatable({
    X=X,update_current=noop,save_history=noop,mode='music',anim={},hits={},overlay={update=noop},list_names={},
    prefs={close_to_tray='no',minimize_to_tray='no'},
    package={config=string.char(92)..'/fake-windows'},require=function(name)assert(name=='mp.options');return {read_options=noop}end,
    mp={
      register_script_message=noop,register_event=noop,observe_property=noop,set_property_native=noop,set_property_bool=noop,set_property=noop,
      add_forced_key_binding=noop,remove_key_binding=noop,get_time=function()return 10 end,get_property_native=noop,
      commandv=function(...)local_calls[#local_calls+1]=table.concat({...},' ');return true end,
      command=function(c)local_calls[#local_calls+1]=c end,
      add_periodic_timer=function(_,fn)poll=fn;return{kill=noop}end,
      command_native_async=function(spec,fn)
        if spec.args[1]=='curl.exe' then
          assert(payload and spec.args[#spec.args]=='https://fixture.invalid/room/queue')
          remote_calls[#remote_calls+1]={action=payload.action,id=payload.id,revision=payload.revision}
          fn(true,{status=0,stdout='{}'..string.char(10)..'202'})
        elseif spec.args[1]:match('kairo%-tray%.exe$') then complete=fn
        else error('Unexpected mock subprocess: '..spec.args[1]) end
        return 1
      end,
    },
    utils={getpid=function()return 42 end,file_info=function()return{}end,
           format_json=function(v)payload=v;return 'synthetic-payload'end,parse_json=function()return{}end},
    toast=noop,idle=function()return false end,path=function(p)return p end,
    gn=function(_,d)return d end,gp=function(_,d)return d end,gb=function(_,d)return d end,
    clamp=function(x,l,h)return math.min(h,math.max(l,x))end,
    io={open=function()return{seek=noop,close=noop,read=function()local s=mail;mail='';return s end}end},
    os=setmetatable({remove=noop},{__index=os}),
  },{__index=_G})
  for _,m in ipairs({'media/jams','media/watch_playback','input/navigation','system/tray'}) do
    assert(loadfile(prefix..m..'.lua','t',e))()
  end
  local function set_room(r)
    for i=1,24 do
      local k=debug.getupvalue(X.jam_room,i)
      if k=='room' then debug.setupvalue(X.jam_room,i,r);return end
      if not k then break end
    end
    error('no room upvalue')
  end
  local function reset()
    for _,a in ipairs({local_calls,remote_calls})do for i=#a,1,-1 do a[i]=nil end end
  end
  return {X=X,calls=local_calls,requests=remote_calls,reset=reset,room=set_room,
       start=function()assert(X.tray_start());mail='h';poll();assert(X.tray_hidden)end,
       tick=function(s)mail=s;poll()end,
       restore=function(s)mail=s or '';complete(true,{status=0});assert(not X.tray_hidden and not X.tray_session)end}
end
local function guest(allowed,is_native)
  return {watch=false,role='guest',native_music=is_native,url='https://fixture.invalid/room',listener=true,track_at=10,
    state={interactive=true,playback_controls=allowed,status='paused',revision=42,
      track={id=16,position=3000,duration=90000},queue={{id=15,place='past',title='Previous synthetic'},
        {id=16,place='current',title='Current synthetic'},{id=17,place='next',title='Next synthetic'}}}}
end
local function rs(label,v)
 local p={}
 for _,e in ipairs(v.requests)do p[#p+1]=e.action..'@'..e.id..'/'..e.revision end
 print(label..': local=['..table.concat(v.calls,', ')..']; room=['..table.concat(p,', ')..']')
end
local function same_room_calls(v,first,second)
 assert(#v.calls==0 and #v.requests==(second and 2 or 1),'Jam transport must not target the local queue')
 assert(v.requests[1].action==first and v.requests[1].id==16 and v.requests[1].revision==42)
 if second then assert(v.requests[2].action==second and v.requests[2].id==16 and v.requests[2].revision==42)end
end
for _,native in ipairs({true,false}) do
  local f=world();f.room(guest(true,native));assert(f.X.jam_can_control(f.X.jam_room()))
  -- Same public Jam handler wired to adjacent Prev and Next in the Music dock.
  f.X.jam_control('previous');f.X.jam_control('next');same_room_calls(f,'previous','next')
  f.reset();f.start();f.tick('bnp');rs(native and 'native guest tray Previous/Next/Play' or 'legacy guest tray Previous/Next/Play',f)
  assert(#f.calls==0,'Jam tray Previous/Next bypassed the room and targeted the local queue')
  assert(#f.requests==3 and f.requests[1].action=='previous' and f.requests[2].action=='next' and f.requests[3].action=='play')
  f.reset();f.restore('n');rs('pending Next drained as the tray helper closes',f)
  same_room_calls(f,'next')
end
local f=world();f.room(guest(false,true));assert(not f.X.jam_can_control(f.X.jam_room()))
f.start();f.tick('bnp');rs('guest without host playback permission',f)
assert(#f.calls==0 and #f.requests==0,'disabled Jam transport must leave both queues unchanged')
f.reset();f.room(nil);f.restore('bn');rs('room left before final mailbox drain',f)
assert(#f.calls==2 and f.calls[1]=='playlist-prev weak' and f.calls[2]=='playlist-next weak' and #f.requests==0)
local l=world();l.start();l.tick('bn');rs('not in a room',l)
assert(#l.calls==2 and #l.requests==0);l.restore()
for _,block in ipairs({'offline','noninteractive','waiting','no-track'}) do
 local t=world();local r=guest(true,true)
 if block=='offline' then r.offline=true
 elseif block=='noninteractive' then r.state.interactive=false
 elseif block=='waiting' then r.state.status='waiting'
 else r.state.track=nil end
 t.room(r);assert(not t.X.jam_can_control(t.X.jam_room()))
 t.start();t.tick('bn')
 assert(#t.calls==0 and #t.requests==0,block)
 t.restore()
end
local host=world()
local hr=guest(true,true);hr.role='host';host.room(hr);host.start();host.tick('bnp')
assert(table.concat(host.calls,';')=='playlist-prev weak;playlist-next weak;cycle pause' and #host.requests==0)
host.restore()
local watch=world()
local wr=guest(false,false);wr.watch=true
watch.room(wr);assert(watch.X.watch_playback_enter(wr) and watch.X.watch_media()==wr)
watch.start();watch.tick('bn');watch.restore('n')
assert(#watch.calls==0 and #watch.requests==0,'Watch remains host-controlled')
print('Guest and baseline tray routing passed')
