-- The Kitsunekko index is searched locally. Network and archive work runs off the UI thread.
local page='online-subs'
local win=package.config:sub(1,1)=='\\'
local sources={
    {'Kitsunekko','japanese/','ja','日本語','Japanese'},
    {'Kitsunekko','','en','英語','English'},
    {'Kitsunekko','chinese/','zh','中国語','Chinese'},
    {'Kitsunekko','korean/','ko','韓国語','Korean'},
}
local token=os.getenv('JIMAKU_API_KEY')
if token and token:match('^[%w%._~+/=-]+$') then sources[5]={'Jimaku',nil,'ja','日本語','Japanese'} end
local state,cache,serial,loaded=nil,{},0,{}
local formats={srt=true,ass=true,ssa=true,vtt=true}
local function tr(j,e) return X.language_text(j,e) end
local function ext(name) return name:lower():match('%.(%w+)$') end
local function encode(s) return (s:gsub('[^%w%.%-%_~]',function(c) return string.format('%%%02X',c:byte()) end)) end
local function decode(s) return (s:gsub('%%(%x%x)',function(v) return string.char(tonumber(v,16)) end)) end
local function clean(s) return (s:gsub('&quot;','"'):gsub('&#0?39;',"'"):gsub('&apos;',"'"):gsub('&lt;','<'):gsub('&gt;','>'):gsub('&amp;','&'):gsub('[%c]',' ')) end
local function fold(s) return (s:lower():gsub('[%p%s]','')) end
local function tmp(suffix)
    serial=serial+1
    return path('~~/kairo-sub-'..utils.getpid()..'-'..serial..'.'..suffix)
end
local function remove_zip(s)
    if s.zip then os.remove(s.zip);s.zip=nil end
end
local function cancel(s)
    if not s then return end
    s.generation=s.generation+1
    if s.job then mp.abort_async_command(s.job);s.job=nil end
end
local function reset()
    cancel(state)
    if state then remove_zip(state) end
    state=nil
    for _,p in ipairs(loaded) do os.remove(p) end
    loaded={}
end
mp.register_event('start-file',reset)
mp.register_event('shutdown',reset)
local function valid(s)
    return s==state and mode==page and s.media==gp('path') and not idle()
end
local function show(s,rows)
    s.rows=rows;sel=1;offset=0;dirty=true;X.wake()
end
local function row(title,sub,fn,value)
    return {title=title,sub=sub,fn=fn,value=value or '',raw_title=true}
end
local function message(s,text,fn)
    show(s,{row(text,s.source[1]..'  ·  '..s.query,fn or function() end)})
end
local function failure(s,text,retry)
    show(s,{row(text,tr('もう一度試す','Try again'),retry)})
end
local function run(s,args,done,input,cleanup)
    cancel(s)
    local gen=s.generation
    s.job=mp.command_native_async({name='subprocess',args=args,stdin_data=input,playback_only=false,
        capture_stdout=true,capture_stderr=true,capture_size=5*1024*1024},function(ok,res)
        if gen~=s.generation or not valid(s) then if cleanup then cleanup() end;return end
        s.job=nil
        if not ok or not res or res.status~=0 then
            if cleanup then cleanup() end
            done(nil,res and res.status)
        else done(res.stdout or '') end
    end)
end
local function fetch(s,url,done,zip,auth)
    local args={win and 'curl.exe' or 'curl','-q','-fsS','--globoff','--proto','=https','--connect-timeout','6',
        '--max-time','22','--max-filesize',zip and '16777216' or '4194304'}
    local input
    if auth then
        args[#args+1]='-H';args[#args+1]='@-';input='Authorization: '..token..'\n'
    end
    if zip then args[#args+1]='-o';args[#args+1]=zip end
    args[#args+1]=url
    run(s,args,done,input,zip and function() os.remove(zip) end)
end
local function attach(s,name,data)
    if not valid(s) then return end
    local suffix=ext(name)
    if not formats[suffix] or not data or #data>4194304 or data:find('%z')
        or not (data:find('%d+:%d+.-%-%->') or data:lower():find('dialogue:')) then
        failure(s,tr('字幕を読み込めません','Could not read subtitle'),s.retry);return
    end
    local file=tmp(suffix)
    local f=io.open(file,'wb')
    local written=f and f:write(data)
    if f and not f:close() then written=nil end
    if not written then os.remove(file);failure(s,tr('保存できません','Could not save subtitle'),s.retry);return end
    local ok=mp.commandv('sub-add',file,s.secondary and 'cached' or 'auto',name,s.source[3])
    local id
    if ok then
        for _,track in ipairs(mp.get_property_native('track-list') or {}) do
            if track.type=='sub' and track.external and (track['external-filename'] or ''):gsub('\\','/')==file:gsub('\\','/') then id=track.id end
        end
    end
    if not id then os.remove(file);failure(s,tr('字幕を追加できません','Could not add subtitle'),s.retry);return end
    loaded[#loaded+1]=file
    if s.secondary and gp('sid')==tostring(id) then mp.set_property('sid',s.primary or 'no') end
    if not mp.set_property(s.secondary and 'secondary-sid' or 'sid',tostring(id)) then
        failure(s,tr('字幕を選択できません','Could not select subtitle'),s.retry);return
    end
    mp.set_property('sub-visibility','yes')
    if s.secondary then mp.set_property('secondary-sub-visibility','yes') end
    remove_zip(s);state=nil;close_ui();toast(tr('字幕を追加しました','Subtitle loaded')..'  ·  '..name)
end

-- Read a selected ZIP member by index. Never unpack archive paths onto disk.
local function archive(s,index,done)
    local args
    if win then
        local code=[[
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z=[IO.Compression.ZipFile]::OpenRead(]]..X.psquote(s.zip)..[[)
try {
 if($z.Entries.Count -gt 2000){throw 'Archive too large'}
 $i=]]..tostring(index or -1)..'\n'..[[
 $out=[Console]::OpenStandardOutput()
 if($i -lt 0){
  $names=@($z.Entries | ForEach-Object {if($_.Length -le 4194304){$_.FullName}else{''}})
  $bytes=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $names -Compress))
  $out.Write($bytes,0,$bytes.Length)
 }else{
  $e=$z.Entries[$i]
  if($e.Length -gt 4194304){throw 'File too large'}
  $stream=$e.Open()
  try { $buf=New-Object byte[] 32768; $sum=0
   while(($n=$stream.Read($buf,0,$buf.Length)) -gt 0){
    $sum+=$n;if($sum -gt 4194304){throw 'File too large'};$out.Write($buf,0,$n)
   }
  }finally{$stream.Dispose()}
 }
}finally{$z.Dispose()}
]]
        args={'powershell.exe','-NoProfile','-NonInteractive','-Command',code}
    else
        args={'python3','-c',[[
import json,sys,zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
 entries=z.infolist()
 if len(entries)>2000: sys.exit(1)
 i=int(sys.argv[2])
 if i<0: print(json.dumps([e.filename if e.file_size<=4194304 else '' for e in entries]))
 else:
  with z.open(entries[i]) as f: sys.stdout.buffer.write(f.read(4194305))
]],s.zip,tostring(index or -1)}
    end
    run(s,args,done)
end

local function kitsu(s,body,folder)
    local root='subtitles/'..s.source[2]
    local items={}
    for ref,title in body:gmatch('<a href="([^"]+)"[^>]*>%s*<strong>(.-)</strong>') do
        local dir=ref:match('^/dirlist%.php%?dir=([^&]+)$')
        if dir and not folder then
            local raw=decode(dir)
            if raw:sub(1,#root)==root and raw:sub(#root+1):match('^[^/]+/$') then
                items[#items+1]={name=clean(title),url='https://kitsunekko.net/dirlist.php?dir='..encode(raw)}
            end
        elseif folder and ref:sub(1,#root)==root then
            local url=clean(ref):gsub('[^/]+',encode)
            items[#items+1]={name=clean(title),url='https://kitsunekko.net/'..url}
        end
    end
    return items
end
local function jimaku(body,folder)
    local items={}
    for _,item in ipairs(utils.parse_json(body) or {}) do
        if type(item.name)=='string' then
            if folder and type(item.url)=='string' and item.url:match('^https://jimaku%.cc/[^%s]+$') then
                items[#items+1]={name=item.name,url=item.url}
            elseif not folder and type(item.id)=='number' then
                items[#items+1]={name=item.name,alias=item.japanese_name or item.english_name,
                    url='https://jimaku.cc/api/entries/'..item.id..'/files'}
            end
        end
    end
    return items
end
local function busy(s,fn)
    s.retry=fn
    message(s,tr('読み込み中...','Loading...'))
end
local files,push
local function choose(s,item)
    local function retry() choose(s,item) end
    if not s.job and s.rows[1] and s.rows[1].rank then push(s) end
    busy(s,retry)
    local function finish(data)
        if data then attach(s,item.name,data)
        else failure(s,tr('取得できません','Download failed'),retry) end
    end
    if item.index then archive(s,item.index,finish);return end
    if ext(item.name)~='zip' then fetch(s,item.url,finish);return end
    local file=tmp('zip')
    fetch(s,item.url,function(data)
        if not data then failure(s,tr('取得できません','Download failed'),retry);return end
        remove_zip(s);s.zip=file
        archive(s,nil,function(json)
            local items={}
            for i,name in ipairs(json and utils.parse_json(json) or {}) do
                if type(name)=='string' and formats[ext(name)] and not name:find('__MACOSX',1,true) then
                    items[#items+1]={name=clean(name),index=i-1}
                end
            end
            if #items==0 then failure(s,tr('対応する字幕がありません','No supported subtitles in ZIP'),retry);return end
            files(s,items,item.name,true)
        end)
    end,file)
end
files=function(s,items,folder,inside)
    local rows={}
    for _,item in ipairs(items) do
        local kind=ext(item.name)
        if formats[kind] or kind=='zip' and not inside then
            local _,episode=X.series(item.name,X.title(item.name):gsub('[%.%_]',' '):gsub('%s*%b()',''),'')
            local match=s.episode and episode==s.episode
            local detail=(match and (tr('話数一致','Episode match')..'  ·  ') or '')..folder
            local r=row(item.name,detail,function() choose(s,item) end,kind:upper())
            r.rank=match and 0 or kind=='zip' and 2 or 1
            rows[#rows+1]=r
        end
    end
    table.sort(rows,function(a,b) if a.rank==b.rank then return a.title<b.title end return a.rank<b.rank end)
    if #rows==0 then
        local location=(X.soulseek_cache_label and X.soulseek_cache_label(folder)) or folder
        rows[1]=row(tr('対応する字幕がありません','No supported subtitles'),location,back)
    end
    show(s,rows)
end
local function directory(s,item)
    local function retry() directory(s,item) end
    busy(s,retry)
    local api=not s.source[2]
    fetch(s,item.url,function(body)
        if not body then failure(s,tr('一覧を取得できません','Could not fetch files'),retry);return end
        files(s,api and jimaku(body,true) or kitsu(s,body,true),item.name)
    end,nil,api)
end
push=function(s)
    s.stack[#s.stack+1]={rows=s.rows,sel=sel,offset=offset}
end
local function results(s,items,api)
    local q=fold(s.query)
    local rows={}
    for _,item in ipairs(items) do
        local name=fold(item.name)
        if api or name:find(q,1,true) or X.reading_matches and X.reading_matches(item.name,q) then
            local detail=s.source[1]..'  ·  '..tr(s.source[4],s.source[5])
            if type(item.alias)=='string' then detail=detail..'  ·  '..item.alias end
            local r=row(item.name,detail,function() push(s);directory(s,item) end)
            r.rank=name==q and 0 or name:sub(1,#q)==q and 1 or 2
            rows[#rows+1]=r
        end
    end
    table.sort(rows,function(a,b) if a.rank==b.rank then return a.title<b.title end return a.rank<b.rank end)
    if #rows==0 then rows[1]=row(tr('該当なし','No matches'),s.query,X.sub_search) end
    show(s,rows)
end
local function search(s)
    cancel(s);remove_zip(s);s.stack={}
    local dir=s.source[2]
    if dir and cache[dir] and mp.get_time()-cache[dir].at<1800 then results(s,cache[dir].items);return end
    local function retry() search(s) end
    busy(s,retry)
    local url=dir and 'https://kitsunekko.net/dirlist.php?dir='..encode('subtitles/'..dir)
        or 'https://jimaku.cc/api/entries/search?query='..encode(s.query)
    fetch(s,url,function(body)
        if not body then failure(s,tr('検索できません','Search failed'),retry);return end
        local items=dir and kitsu(s,body) or jimaku(body)
        if dir then
            if #items==0 then failure(s,tr('一覧を取得できません','Could not fetch catalog'),retry);return end
            cache[dir]={at=mp.get_time(),items=items}
        end
        results(s,items,not dir)
    end,nil,not dir)
end
function X.sub_open()
    if idle() then toast(tr('先に動画を開いてください','Open a video first'));return end
    local p=gp('path','')
    local title=p:find('://',1,true) and gp('media-title','') or X.title(p)
    if title:find('://',1,true) then title='' end
    title=title:gsub('%b[]',''):gsub('%b()',''):gsub('[%._]',' '):match('^%s*(.-)%s*$')
    local series,episode=X.series(p,title,'')
    if state then cancel(state);remove_zip(state) end
    state={source=sources[1],generation=0,media=p,secondary=mode=='secondary',primary=gp('sid','no'),
        query=episode and series or title,episode=episode,stack={}}
    set_mode(page);search(state)
end
function X.sub_rows()
    if not state or not valid(state) then return {row(tr('動画が変わりました','Video changed'),'',back)} end
    return state.rows or {}
end
function X.sub_search()
    local s=state
    if not s or not valid(s) then return end
    if s.job then
        cancel(s)
        message(s,tr('もう一度試す','Try again'),s.retry)
    end
    X.text_input('Search subtitles',s.query,function(v)
        if valid(s) then s.query=v:match('^%s*(.-)%s*$');search(s) end
    end)
end
function X.sub_back()
    local s=state
    if not s then return end
    cancel(s)
    local prev=table.remove(s.stack)
    if s.zip and #s.stack<2 then remove_zip(s) end
    if prev then
        s.rows=prev.rows;sel=prev.sel;offset=prev.offset;dirty=true;X.wake();return true
    end
    state=nil
end
function X.sub_buttons(add)
    local s=state
    if not s or not valid(s) then return end
    add('検索','Search',X.sub_search,'primary')
    local label=s.source[1]..'  ·  '..s.source[3]:upper()
    add(label,label,function()
        for i,src in ipairs(sources) do if src==s.source then s.source=sources[i%#sources+1];break end end
        search(s)
    end,'mode')
end
