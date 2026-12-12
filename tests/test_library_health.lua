-- No real files are read. Exercise the production scanner with a fake clock.
local timer,delay
local count,stamp,listing=0,1,0
local X={library={roots={'/music'},media={},files={},added={}},failed={},index_rev=0}
local env=setmetatable({X=X,prefs={library_recursive='yes'},toast=function() end,
    mp={get_time=function() return 1 end,add_timeout=function(t,f) delay,timer=t,f end},
    utils={file_info=function(path)
        if path=='/music' then return {is_dir=true,mtime=stamp} end
        if path=='/missing' then return end
        return {is_file=true,size=1024}
    end,
    join_path=function(dir,name) return dir..'/'..name end,
    readdir=function(_,kind)
        listing=listing+1
        return kind=='dirs' and {} or {'song.flac','cover.png','ignore'}
    end}}, {__index=_G})
local function load(name)
    local path='kairo-modules/system/library/'..name..'.lua'
    if setfenv then local f=assert(loadfile(path));setfenv(f,env);f()
    else assert(loadfile(path,'t',env))() end
end
load('paths');load('indexer')
X.key=function(file) return file end
local files=X.library.files
X.check_library_health()
local stale=timer
X.check_library_health()
assert(not X.health_check)
X.check_library_health()
local current=X.health_check
stale()
assert(X.health_check==current and not X.health_report)
X.check_library_health()
for i=1,100000 do
    local file='/music/'..i..'.flac'
    files[i]=file
    X.library.media[file]={title='Track'}
    if i==50000 or i==100000 then
        local start=os.clock()
        X.check_library_health()
        while X.health_check do timer() end
        assert(X.health_report.count==i and #X.health_report.metadata==0)
        print(string.format('Library health %d synthetic files %.3f s',i,os.clock()-start))
    end
end
X.library.files={'/music/song.flac','/second/song.flac','/missing'}
X.failed['/music/song.flac']=true
X.check_library_health();timer()
local h=X.health_report
assert(#h.duplicates==2 and #h.metadata==2 and #h.missing==1 and #h.art==1)
X.library_add_downloads=function(root,added)
    assert(root=='/music' and #added==1 and added[1]=='/music/song.flac')
    count=count+1
    return true
end
X.toggle_folder_monitor()
timer();timer();timer()
assert(listing==2 and count==0 and delay==30)
timer();timer()
assert(listing==2 and count==0)
X.library.files={}
X.bump_index()
stamp=2
timer();timer()
assert(count==1 and listing==4 and not X.health_report)
X.toggle_folder_monitor();timer()
assert(not X.folder_monitor)
local names={}
for i=1,1024 do names[i]='cover.png' end
names[1025]='song.flac'
env.utils.readdir=function(_,kind) return kind=='files' and names or {} end
X.toggle_folder_monitor()
timer();assert(count==1 and delay==.01)
timer();assert(count==1 and delay==.01)
timer();assert(count==2)
X.toggle_folder_monitor()
timer()
assert(not X.folder_monitor)

X.commit_preference_values=function(changes) env.prefs.watch_folders=changes.watch_folders;return true end
X.toggle_folder_monitor()
assert(env.prefs.watch_folders=='yes')
X.folder_monitor=nil
X.toggle_folder_monitor(true)
local current=X.folder_monitor
assert(current)
X.toggle_folder_monitor(true)
assert(X.folder_monitor==current)
X.toggle_folder_monitor()
assert(env.prefs.watch_folders=='no')
X.toggle_folder_monitor(true)
assert(not X.folder_monitor)
