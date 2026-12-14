local calls,finished={},0
X={}
prefs={thumbnail_engine='Auto'}
path=function(p) return p end
read=function() return {} end
mp={command_native_async=function(cmd,callback)
    calls[#calls+1]={args=table.concat(cmd.args,' '),callback=callback}
    return #calls
end}
dofile('kairo-modules/system/media/preview.lua')
local valid=false
X.thumb_ok=function() return valid end
local function done() finished=finished+1 end
local item={library_preview=true,library_percent=48,path='episode.mkv',preview_shape='library-frame'}
local tmp=os.tmpname()
os.remove(tmp)
local job={}
X.thumbnail_process(item,tmp,done,job)
assert(calls[1].args:find('--hr-seek=no',1,true) and calls[1].args:find('--start=48%',1,true))
assert(calls[1].args:find('thumbnail=n=12',1,true))
calls[1].callback(true,{status=0})
assert(job.id==2 and not calls[2].args:find('--hr-seek=no',1,true))
calls[2].callback(true,{status=0})
assert(finished==1)
valid=true
X.thumbnail_process(item,tmp,done,{})
calls[3].callback(true,{status=0})
assert(finished==2 and #calls==3)
job={}
X.thumbnail_process(item,tmp,done,job)
job.canceled=true
calls[4].callback(false,nil)
assert(#calls==4 and finished==3)
item.path='https://example.invalid/movie'
X.thumbnail_process(item,tmp,done,{})
assert(not calls[5].args:find('--cache=no',1,true))
item.path='episode.mkv'
item.duration=100
X.thumbnail_process(item,tmp,done,{})
assert(calls[6].args:find('ffmpeg',1,true) and calls[6].args:find('-ss 48',1,true))
print('Library preview fast seek, fallback, cancellation and engine selection passed')
