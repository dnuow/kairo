function X.add_folder()
    if X.dialog or X.scan_busy then return end;X.dialog=true
    X.ps([[Add-Type -AssemblyName System.Windows.Forms
[Console]::OutputEncoding=New-Object System.Text.UTF8Encoding($false)
$d=New-Object System.Windows.Forms.FolderBrowserDialog
$d.Description=]]..X.psquote(X.ui_text('KAIRO / Add media folder'))..'\n'..[[
if($d.ShowDialog() -eq 'OK'){[Console]::WriteLine($d.SelectedPath)}
$d.Dispose()]],function(ok,out)
        X.dialog=false;local p=out:gsub('[\r\n]+$','');if not ok or p=='' then return end
        for _,r in ipairs(X.library.roots) do if X.key(r)==X.key(p) then X.scan(r);return end end
        X.library.roots[#X.library.roots+1]=p;X.save_library();X.scan()
    end)
end
function X.key(p) return p:gsub('\\','/'):gsub('/+$',''):lower() end
function X.inside(p,root)
    local a,b=X.key(p),X.key(root)
    return a==b or a:sub(1,#b+1)==b..'/'
end
function X.progress(p)
    local v=X.library.progress[X.key(p)]
    if v then return v end
    for _,h in ipairs(history) do if X.key(h.path)==X.key(p) then return h end end
    return {}
end
function X.capture_progress(done)
    if prefs.library_progress~='yes' then return end
    local p=X.playing or (current and current.path);if not p or p:match('^%a[%w+.-]*://') then return end
    p=absolute(p)
    local pos=X.play_pos or (current and current.pos) or gn('time-pos',0)
    local duration=X.play_duration or (current and current.duration) or gn('duration',0)
    if duration<=0 then return end
    local key=X.key(p);local completed=done or pos/duration*100>=(tonumber(prefs.library_completed) or 95)
    local old=X.library.progress[key]
    if old and math.abs((tonumber(old.pos) or 0)-pos)<.5 and math.abs((tonumber(old.duration) or 0)-duration)<.5 and (old.completed==true)==(completed==true) then return end
    X.library.progress[key]={pos=pos,duration=duration,updated=os.time(),completed=completed}
    X.progress_dirty=true
end
function X.snapshot()
    local b=X.browser
    return {view=b.view,folder=b.folder,group=b.group,season=b.season,album=b.album,query=X.query,sel=sel,offset=offset,focus=b.focus,nav=b.nav}
end
function X.restore(s)
    for _,k in ipairs({'view','folder','group','season','album','focus','nav'}) do X.browser[k]=s[k] end
    X.query=s.query or '';sel=s.sel or 1;offset=s.offset or 0;X.invalidate()
end
function X.route(view,folder,group,season,album)
    local b=X.browser;b.stack[#b.stack+1]=X.snapshot()
    b.view=view;b.folder=folder;b.group=group;b.season=season;b.album=album;b.focus='content'
    X.invalidate();sel=1;offset=0;anim={}
end
function X.nav_to(i)
    local b=X.browser;b.stack[#b.stack+1]=X.snapshot()
    b.nav=i;b.view=X.nav[i][2];b.folder=nil;b.group=nil;b.season=nil;b.album=nil
    if i<=X.nav_offset then X.nav_offset=i-1 elseif i>X.nav_offset+7 then X.nav_offset=i-7 end
    b.focus='content';X.query='';sel=1;offset=0;X.invalidate()
    if b.view=='search' then X.search() end
end
function X.browser_back()
    local b=X.browser
    if #b.stack>0 then X.restore(table.remove(b.stack)) elseif not X.ui_back() then set_mode(idle() and 'home' or 'clean') end
end
function X.open_library()
    if mode=='library' then return end
    local saved_view=X.browser.saved
    set_mode('library')
    X.browser.saved=saved_view
    if not X.browser.initialized then
        X.browser.initialized=true
        local desired=2;for i,v in ipairs(X.nav) do if v[1]==prefs.library_view then desired=i end end
        X.browser.nav=desired;X.browser.view=X.nav[desired][2]
    elseif X.browser.saved then X.restore(X.browser.saved) end
end
function X.match(v) return X.query=='' or tostring(v):lower():find(X.query:lower(),1,true)~=nil end
function X.play(p)
    if mode=='library' then X.browser.saved=X.snapshot() end
    X.return_library=true
    local v=X.progress(p)
    if prefs.library_resume=='yes' and not v.completed and (tonumber(v.pos) or 0)>0 then
        update_current();save_history();pending={path=p,pos=v.pos};mp.commandv('loadfile',p,'replace')
    else recent({path=p,pos=0});X.return_library=true end
end
function X.favorite(p)
    if not p then toast('Select a media file first');return end
    local key=X.key(p);X.library.favorites[key]=not X.library.favorites[key] or nil
    X.save_library();X.invalidate()
end
function X.remove_root(root)
    if X.scan_busy then toast('Wait for indexing to finish');return end
    local roots={}
    for _,r in ipairs(X.library.roots) do if X.key(r)~=X.key(root) then roots[#roots+1]=r end end
    X.library.roots=roots
    local files={}
    for _,p in ipairs(X.library.files) do
        for _,r in ipairs(roots) do if X.inside(p,r) then files[#files+1]=p;break end end
    end
    X.library.files=files;X.save_library();X.browser_back();X.invalidate()
    toast('Folder removed from library; files were kept')
end
function X.metadata(p)
    local title=X.title(p);local group,ep=X.series(p,title)
    local season=tonumber(title:match('[Ss](%d+)[Ee]%d+'))
    local dir=X.dirname(p);local folder=X.basename(dir)
    local ds=folder:match('^[Ss]eason%s*(%d+)') or folder:match('^[Ss](%d+)$') or folder:match('シーズン%s*(%d+)')
    if ds then season=season or tonumber(ds);if not ep then group=X.basename(X.dirname(dir)) end end
    return group,ep,season or 1
end
function X.natural(s)
    return s:lower():gsub('%d+',function(n) return string.format('%012d',tonumber(n) or 0) end)
end
function X.sort()
    local choices={'Title','Title Z-A','Episode','Progress','Recently watched'}
    local i=1;for n,v in ipairs(choices) do if prefs.library_sort==v then i=n end end
    prefs.library_sort=choices[i%#choices+1];save_prefs();sel=1;offset=0;X.invalidate()
end
