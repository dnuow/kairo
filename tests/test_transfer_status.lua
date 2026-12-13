-- A quiet progress file still needs one warning, then silence until recovery.
local file=assert(io.open('kairo-modules/system/media/sharing.lua','rb'))
local source=file:read('*a');file:close()
local clock,raw,decoded,events=0,'initial',0,{}
local job={id='a',size=512000,done=1024,status='Downloading',speed=1024}
local data={message='Connected',jobs={job}}
local env=setmetatable({
    mode='sharing-transfers',list_names={},path=function(p) return p end,read=function() return {} end,
    X={activity_log=function(_,event) events[#events+1]=event end},
    mp={get_time=function() return clock end},
    utils={parse_json=function() decoded=decoded+1;return data end},
    io={open=function() return {read=function() return raw end,close=function() end} end},
    clock=function(s) return tostring(math.floor(s)) end,
},{__index=_G})
local poll,status=assert(load(source..'\nreturn load_status,download_status','sharing','t',env))()
local s={stem='fixture',config={jobs={a={}}}}
poll(s)
clock=9;poll(s)
assert(#events==1 and decoded==1)
clock=10;poll(s)
assert(events[2]=='No download progress for 10 seconds')
local label,eta,rate=status(s,job)
assert(label=='Waiting for data' and eta=='' and rate==0)
clock=30;poll(s)
assert(#events==2 and decoded==1)
job.done=2048;raw='progress';poll(s)
assert(events[3]=='Download resumed')
label,eta,rate=status(s,job)
assert(label=='Downloading' and eta~='' and rate==1024)
raw='disconnect';data.message='Reconnecting';poll(s)
clock=50;poll(s)
assert(status(s,job)=='Reconnecting' and #events==3)
print('Transfer stall, recovery and reconnect status passed')
