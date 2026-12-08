local media_exts={
    mkv=true,mp4=true,avi=true,webm=true,mov=true,m4v=true,ts=true,m2ts=true,
    mpg=true,mpeg=true,wmv=true,flv=true,ogv=true,
    mp3=true,flac=true,wav=true,m4a=true,ogg=true,opus=true,aac=true,wma=true,aiff=true,alac=true
}
local audio_exts={mp3=true,flac=true,wav=true,m4a=true,ogg=true,opus=true,aac=true,wma=true,aiff=true,alac=true}

function X.scan_finish(message,problem)
    X.scan_busy=false;X.scan_stage=nil;X.scan_problem=problem
    X.scan_discovered=nil;X.scan_tag_done=nil;X.scan_tag_total=nil
    X.bump_index();X.invalidate();toast(message)
end

function X.scan_tags(files,cap,summary,upgrade_album_order)
    if prefs.library_read_tags=='no' then return false end
    local paths={}
    local media_table=X.library.media or {}
    for i=1,#files do
        local p=files[i]
        if type(p)=='string' and audio_exts[p:lower():match('%.([^%.\\/]+)$') or ''] then
            local key=X.key(p)
            local cached=media_table[key]
            if not (cached and cached.album_order_read and (cached.fingerprint or cached.fast_sig)) then
                paths[#paths+1]=p
                if #paths>=cap then break end
            end
        end
    end
    if #paths==0 then return false end
    X.scan_stage='tags';X.scan_tag_done=0;X.scan_tag_total=#paths;X.invalidate()
    local batch_size=250
    local batch_idx=0
    local failed=false
    local cursor=1
    local function run_batch()
        if cursor>#paths then
            X.cover_cache={};X.thumb_paths={}
            if not failed then
                X.library.tag_repair_pending=nil
                if upgrade_album_order then X.library.album_order_revision=1 end
            end
            local saved_ok=X.save_library()
            X.scan_finish(not saved_ok and 'Library index could not be saved' or failed and 'Some music tags could not be read' or summary,failed and 'Music tag scan incomplete' or nil)
            return
        end
        local stop_i=math.min(#paths,cursor+batch_size-1)
        local slice={}
        for i=cursor,stop_i do slice[#slice+1]=paths[i] end
        cursor=stop_i+1
        batch_idx=batch_idx+1
        local manifest=path('~~/kairo-scan-'..os.time()..'-'..math.floor(mp.get_time()*1000)..'-'..math.random(100000,999999)..'.json')
        local encoded=utils.format_json({files=slice})
        local f=encoded and io.open(manifest,'wb')
        if not f then X.scan_finish('Files indexed; music tags could not be read','Music tag scan could not be started');return end
        local ok=f:write(encoded);local closed=f:close()
        if not ok or not closed then os.remove(manifest);X.scan_finish('Files indexed; music tags could not be read','Music tag scan could not be started');return end
        X.scan_manifest=manifest
        local code=[[ [Console]::OutputEncoding=New-Object System.Text.UTF8Encoding($false)
$ErrorActionPreference='Stop'
$job=Get-Content -LiteralPath ]]..X.psquote(manifest)..[[ -Raw -Encoding UTF8 | ConvertFrom-Json
$items=@($job.files)
$tags=@{}
try {
    $shell=New-Object -ComObject Shell.Application
    $folders=@{}
    $probe=Get-Command ffprobe.exe -ErrorAction SilentlyContinue
    $reader=if($probe){'ffprobe-v4'}else{'windows-v3'}
    foreach($file in $items){
        try {
            $info=Get-Item -LiteralPath $file -ErrorAction Stop
            $signature=([string]$info.Length)+':'+([string]$info.LastWriteTimeUtc.Ticks)+':'+$reader
            $dir=[IO.Path]::GetDirectoryName($file)
            if(-not $folders.ContainsKey($dir)){$folders[$dir]=$shell.NameSpace($dir)}
            $folder=$folders[$dir]
            $item=if($folder){$folder.ParseName([IO.Path]::GetFileName($file))}else{$null}
            $tag=@{album_order_read=$true;track='0';disc='0'}
            if($item){
                $artist=$item.ExtendedProperty('System.Music.Artist')
                if($artist -is [Array]){$artist=$artist -join ', '}
                $tag.title=[string]$item.ExtendedProperty('System.Title')
                $tag.artist=[string]$artist
                $tag.album=[string]$item.ExtendedProperty('System.Music.AlbumTitle')
                $tag.year=[string]$item.ExtendedProperty('System.Media.Year')
                $track=$item.ExtendedProperty('System.Music.TrackNumber')
                $disc=$item.ExtendedProperty('System.Music.PartOfSet')
                if($track){$tag.track=[string]$track}
                if($disc){$tag.disc=[string]$disc}
            }
            if($probe -and ($tag.track -eq '0' -or $tag.disc -eq '0' -or (!$tag.title -and !$tag.artist))){
                try {
                    $json=& $probe.Source -v quiet -show_entries 'format_tags:stream=codec_type:stream_disposition=attached_pic' -of json -- $file
                    if($LASTEXITCODE -eq 0){
                        $details=$json | ConvertFrom-Json
                        $native=$details.format.tags
                        $tag.has_art=(@($details.streams | Where-Object {$_.codec_type -eq 'video' -and $_.disposition.attached_pic -eq 1}).Count -gt 0)
                        foreach($entry in @(@('title','title'),@('artist','artist'),@('album','album'),@('date','year'),@('track','track'),@('tracknumber','track'),@('disc','disc'),@('discnumber','disc'),@('partofset','disc'))){
                            $value=$native.($entry[0]);if($value){$key=$entry[1];$tag[$key]=[string]$value}
                        }
                    }
                } catch {}
            }
            $tags[$file]=$tag
            $tags[$file]['fingerprint']=$signature
        } catch {}
    }
} catch {throw}
ConvertTo-Json -InputObject @{media=$tags} -Depth 6 -Compress
]]
        X.ps(code,function(ok2,out,err)
            os.remove(manifest);X.scan_manifest=nil
            local data=ok2 and utils.parse_json(out)
            if type(data)=='table' and type(data.media)=='table' then
                for p,tags in pairs(data.media) do
                    if type(tags)=='table' then
                        local key=X.key(p);local previous=X.library.media[key] or {}
                        for k,v in pairs(tags) do if type(v)=='string' and v~='' or type(v)=='number' and v>0 or type(v)=='boolean' then previous[k]=v end end
                        X.library.media[key]=previous
                    end
                end
            else
                failed=true
                mp.msg.warn('KAIRO music tag batch failed: '..tostring(err or 'invalid response'))
            end
            X.scan_tag_done=stop_i
            if batch_idx%4==0 then X.save_library() end
            X.bump_index();X.invalidate()
            mp.add_timeout(.01,run_batch)
        end)
    end
    run_batch()
    return true
end

function X.scan(only_root)
    X.ensure_library()
    if X.scan_busy then toast('Indexing already in progress');return end
    if #X.library.roots==0 then toast('Add a library folder first');return end
    local target_roots={}
    for _,r in ipairs(X.library.roots) do
        if not only_root or X.key(r)==X.key(only_root) then target_roots[#target_roots+1]=r end
    end
    if #target_roots==0 then toast('Root is not configured');return end
    X.scan_busy=true;X.scan_stage='files';X.scan_problem=nil;X.scan_discovered=0;X.invalidate()
    toast(only_root and 'Rescanning selected root' or 'Discovering media files')
    local cap=clamp(tonumber(prefs.library_limit) or 50000,100,100000)
    local recursive=prefs.library_recursive=='yes'
    local sep=package.config:sub(1,1)
    local queue,qhead={},1
    local missing={}
    for _,r in ipairs(target_roots) do
        local info=utils.file_info(r)
        if info and info.is_dir then queue[#queue+1]=r else missing[#missing+1]=r end
    end
    local discovered,seen_disc={},{}
    local limited=false
    local function finish_discovery()
        local files,seen={},{}
        local function append(p)
            if type(p)=='string' then
                local k=X.key(p)
                if not seen[k] then files[#files+1]=p;seen[k]=true end
            end
        end
        local missing_keys={}
        for _,m in ipairs(missing) do missing_keys[X.key(m)]=true end
        for _,p in ipairs(X.library.files) do
            local keep_unscanned=only_root and not X.inside(p,only_root)
            local keep_offline=false
            for _,m in ipairs(missing) do if X.inside(p,m) then keep_offline=true;break end end
            if keep_unscanned or keep_offline then append(p) end
        end
        for _,p in ipairs(discovered) do
            if #files>=cap then limited=true;break end
            append(p)
        end
        local now=os.time()
        for _,p in ipairs(files) do
            local k=X.key(p)
            if not X.library.added[k] then X.library.added[k]=now end
        end
        X.library.files=files
        X.library.scan={updated=now,count=#files,missing=#missing,limited=limited}
        local saved_ok=X.save_library()
        local summary='Indexed '..#files..' media files'
        if limited then summary=summary..' ('..X.ui_text('file limit reached')..')' end
        if #missing>0 then summary=summary..' ('..#missing..' '..X.ui_text('unavailable paths retained')..')' end
        if not saved_ok then
            X.scan_finish('Index could not be saved','Library index could not be saved');return
        end
        if not X.scan_tags(files,cap,summary) then
            X.scan_finish(summary,nil)
        end
    end
    local last_ui=0
    local function step()
        local start=mp.get_time()
        while qhead<=#queue and not limited do
            local dir=queue[qhead];qhead=qhead+1
            local prefix=dir:gsub('[\\/]+$','')
            local fs=utils.readdir(dir,'files')
            if fs then
                for i=1,#fs do
                    local name=fs[i]
                    local ext=name:lower():match('%.([^%.]+)$')
                    if ext and media_exts[ext] then
                        local full=prefix..sep..name
                        local k=X.key(full)
                        if not seen_disc[k] then
                            seen_disc[k]=true
                            discovered[#discovered+1]=full
                            if #discovered>=cap then limited=true;break end
                        end
                    end
                end
            end
            if recursive and not limited then
                local ds=utils.readdir(dir,'dirs')
                if ds then
                    for i=1,#ds do
                        local d=ds[i]
                        if d~='.' and d~='..' then queue[#queue+1]=prefix..sep..d end
                    end
                end
            end
            local now_t=mp.get_time()
            if now_t-start>=.008 then
                X.scan_discovered=#discovered
                if now_t-last_ui>=.2 then last_ui=now_t;dirty=true end
                mp.add_timeout(.001,step)
                return
            end
        end
        finish_discovery()
    end
    mp.add_timeout(.001,step)
end
