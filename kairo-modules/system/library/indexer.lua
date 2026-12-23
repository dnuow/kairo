local media_exts,audio_exts=X.media_extensions,X.audio_extensions
local unread_tags={}

function X.library_audio_extension(file)
    local ext=file:lower():match('%.([^%.\\/]+)$')
    return ext and audio_exts[ext] and ext or nil
end

function X.library_add_downloads(folder,files,source_message,known)
    if X.scan_busy then toast('Indexing already in progress');return false end
    X.ensure_library()
    local library=X.library
    local seen,new_files={},{}
    -- A watcher already owns a revision-checked index. Do not rebuild
    -- it for every new album or mutate it before a successful save.
    if not known then
        for _,p in ipairs(library.files) do seen[X.key(p)]=true end
    end
    for _,p in ipairs(files) do
        local key=X.key(p)
        if not seen[key] and not (known and known[key]) then seen[key]=true;new_files[#new_files+1]=p end
    end
    if #new_files==0 then return true end
    local limit=clamp(tonumber(prefs.library_limit) or 50000,100,100000)
    if #library.files+#new_files>limit then toast('Library file limit reached');return false end
    local covered=false
    for _,root in ipairs(library.roots) do
        if X.key(root)==X.key(folder) or (prefs.library_recursive=='yes' and X.inside(folder,root)) then
            covered=true;break
        end
    end
    if not covered then library.roots[#library.roots+1]=folder end
    local added,now={},os.time()
    for _,p in ipairs(new_files) do
        library.files[#library.files+1]=p
        local key=X.key(p)
        if not library.added[key] then library.added[key]=now;added[#added+1]=key end
    end
    if not X.save_library(true) then
        for _=1,#new_files do table.remove(library.files) end
        if not covered then table.remove(library.roots) end
        for _,key in ipairs(added) do library.added[key]=nil end
        return false
    end
    local message=source_message or 'Soulseek files added to Library'
    X.bump_index();X.invalidate()
    X.scan_busy=true
    if not X.scan_tags(new_files,#new_files,message,false,true) then
        X.scan_finish(message)
    end
    return true
end

local native_posix=package.config:sub(1,1)~="\\"
local function read_posix_tags(slice,done,signatures)
    local media,errors={},0
    local cursor=1
    local function step()
        local start=mp.get_time()
        while cursor<=#slice do
            local entry=slice[cursor]
            cursor=cursor+1
            local info=utils.file_info(entry.path)
            if not info then
                errors=errors+1
            else
                local signature=signatures and signatures[cursor-1] or table.concat({info.size,info.mtime,'ffprobe-posix-v2'},':')
                if (native_posix and not signatures) or entry.fingerprint~=signature then
                    local args={'ffprobe','-v','error','-show_entries','format=duration:format_tags:stream=codec_type:stream_tags:stream_disposition=attached_pic','-of','json','--',entry.path}
                    mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true},function(ok,res)
                        if not ok or not res or res.error_string=='init' or res.status==-3 or res.status==127 then
                            done(nil,'ffprobe could not start',true)
                            return
                        end
                        local details=res.status==0 and utils.parse_json(res.stdout)
                        if type(details)=='table' then
                            local fields={}
                            local function merge(tags)
                                for k,v in pairs(tags or {}) do fields[k:lower()]=v end
                            end
                            local art=false
                            for _,stream in ipairs(details.streams or {}) do
                                if stream.codec_type=='audio' then merge(stream.tags) end
                                if stream.disposition and stream.disposition.attached_pic==1 then art=true end
                            end
                            merge(details.format and details.format.tags)
                            media[entry.path]={title=fields.title,artist=fields.artist,album=fields.album,year=fields.date or fields.year,
                                genre=fields.genre,style=fields.style,mood=fields.mood,bpm=fields.bpm or fields.tbpm,
                                musical_key=fields.initialkey or fields.key or fields.tkey,key_confidence=fields.key_confidence,
                                originaldate=fields.originaldate,albumartist=fields.albumartist or fields.album_artist,
                                track=fields.track or fields.tracknumber,disc=fields.disc or fields.discnumber or fields.partofset,
                                duration=tonumber(details.format and details.format.duration),has_art=art,album_order_read=true,fingerprint=signature}
                        else
                            errors=errors+1
                        end
                        step()
                    end)
                    return
                end
            end
            if mp.get_time()-start>=.004 then mp.add_timeout(0,step);return end
        end
        done({media=media,errors=errors})
    end
    step()
end

-- Linux mp.utils file times can have only second resolution. GNU stat returns
-- subsecond modification and change times, including for same-size tag edits.
local function probe_batch(slice,done)
    if not native_posix then read_posix_tags(slice,done);return end
    local args={'stat','-L','--printf','%s:%y:%z\\n','--'}
    for _,entry in ipairs(slice) do args[#args+1]=entry.path end
    mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true},function(ok,res)
        local signatures={}
        if ok and res and res.status==0 then
            for stamp in res.stdout:gmatch('[^\r\n]+') do signatures[#signatures+1]='ffprobe-linux-v3:'..stamp end
        end
        read_posix_tags(slice,done,#signatures==#slice and signatures or nil)
    end)
end

function X.scan_finish(message,problem)
    if X.activity_log then
        X.activity_log('Library',problem and 'Scan incomplete' or 'Scan finished',
            string.format('%d discovered | %d tags processed',X.scan_discovered or 0,X.scan_tag_done or 0)..
            (X.scan_started_at and ' | '..math.floor(mp.get_time()-X.scan_started_at)..' seconds' or ''),problem and 'warn' or 'info')
    end
    X.scan_started_at=nil
    X.scan_busy=false;X.scan_stage=nil;X.scan_problem=problem
    X.scan_discovered=nil;X.scan_tag_done=nil;X.scan_tag_total=nil
    X.bump_index();X.invalidate();toast(message)
end

-- Read FLAC metadata without starting a separate process. Only read
-- STREAMINFO and bounded Vorbis comments; seek past pictures and audio.
local flac_fields={TITLE='title',ARTIST='artist',ALBUM='album',DATE='year',YEAR='year',
    GENRE='genre',STYLE='style',MOOD='mood',BPM='bpm',TBPM='bpm',KEY='musical_key',INITIALKEY='musical_key',
    KEY_CONFIDENCE='key_confidence',ORIGINALDATE='originaldate',ALBUMARTIST='albumartist',ALBUM_ARTIST='albumartist',
    TRACKNUMBER='track',TRACK='track',DISCNUMBER='disc',DISC='disc',PARTOFSET='disc'}
local function read_flac_blocks(f)
    local size=f:seek('end')
    f:seek('set',0)
    if f:read(4)~='fLaC' then return end
    local tags={album_order_read=true,has_art=false,track='0',disc='0'}
    local comments=false
    for block=1,128 do
        local flag,a,b,c=f:read(4):byte(1,4)
        local kind,len=flag%128,a*65536+b*256+c
        local finish=f:seek()+len
        if finish>=size or kind==127 then return end
        if block==1 then
            if kind~=0 or len~=34 then return end
            local info=f:read(34)
            local x,y,z,t,p,q,r,s=info:byte(11,18)
            local rate=x*4096+y*16+math.floor(z/16)
            if rate==0 then return end
            local samples=(((t%16*256+p)*256+q)*256+r)*256+s
            if samples>0 then tags.duration=samples/rate end
        elseif kind==0 then return
        elseif kind==6 then tags.has_art=true
        elseif kind==4 then
            if comments or len>1048576 then return end
            comments=true
            local bytes=f:read(len)
            local pos=1
            local function uint()
                local i,j,k,l=bytes:byte(pos,pos+3)
                pos=pos+4
                return i+j*256+k*65536+l*16777216
            end
            local vendor=uint()
            pos=pos+vendor
            local count=uint()
            if count>4096 then return end
            for _=1,count do
                local length=uint()
                local stop=pos+length-1
                if stop>len then return end
                if length<=8192 then
                    local key,value=bytes:sub(pos,stop):match('^([^=]+)=(.+)$')
                    local field=key and flac_fields[key:upper()]
                    if field and not value:find('%z') then
                        if field=='artist' and tags.artist then value=tags.artist..', '..value end
                        if (field=='genre' or field=='style' or field=='mood') and tags[field] then
                            value=tags[field]..';'..value
                        end
                        if #value<=8192 then tags[field]=value end
                    end
                end
                pos=stop+1
            end
        end
        if not f:seek('set',finish) then return end
        if flag>=128 then
            local frame=f:read(2)
            if not comments or not frame or #frame<2 or frame:byte(1)~=255 or math.floor(frame:byte(2)/2)~=124 then return end
            return tags
        end
    end
end

local function read_native_flac(entry)
    local file=entry.path
    if not file:lower():match('%.flac$') then return end
    local info=utils.file_info(file)
    if not info or not info.is_file or not info.mtime or not info.size then return end
    local signature=table.concat({info.size,info.mtime,'flac-v1'},':')
    -- mpv exposes whole seconds on some systems. For a file scanned
    -- immediately after an edit, recheck the metadata before trusting it.
    if entry.fingerprint==signature then return false end
    local f=io.open(file,'rb')
    if not f then return end
    local ok,tags=pcall(read_flac_blocks,f)
    f:close()
    if not ok or not tags then return end
    if info.mtime>=os.time()-1 or type(entry.fingerprint)=='string' and entry.fingerprint:sub(1,#signature+1)==signature..':' then
        local h=5381
        for _,field in ipairs({'title','artist','album','year','track','disc','genre','style','mood','bpm','musical_key','key_confidence','originaldate','albumartist','duration','has_art'}) do
            local value=tostring(tags[field] or '')..'\0'
            for i=1,#value do h=(h*33+value:byte(i))%4294967296 end
        end
        local recent=signature..':'..string.format('%08x',h)
        if entry.fingerprint==recent then
            if info.mtime>=os.time()-1 then return false end
            -- Promote the unchanged entry without discarding cached tags.
            return {partial=true,fingerprint=signature}
        end
        if info.mtime>=os.time()-1 then signature=recent end
    end
    tags.fingerprint=signature
    return tags
end

local function read_windows_tools(slice,direct,accept_batch)
    local manifest=path('~~/kairo-scan-'..os.time()..'-'..math.floor(mp.get_time()*1000)..'-'..math.random(100000,999999)..'.json')
    local encoded=utils.format_json({files=slice})
    local f=encoded and io.open(manifest,'wb')
    local ok=f and f:write(encoded)
    local closed=f and f:close()
    if not ok or not closed then
        if f then os.remove(manifest) end
        accept_batch({media=direct,errors=#slice,unread={slice[1].path}})
        return
    end
    X.scan_manifest=manifest
    local code=[=[ [Console]::OutputEncoding=New-Object System.Text.UTF8Encoding($false)
$ErrorActionPreference='Stop'
$manifest=]=]..X.psquote(manifest)..[=[;
$job=Get-Content -LiteralPath $manifest -Raw -Encoding UTF8 | ConvertFrom-Json
$items=@($job.files)
$tags=@{}
$unread=New-Object 'System.Collections.Generic.List[string]'
function Read-KairoFFmetadata([string]$text){
    $text=$text.Replace("`r`n","`n")
    if(!$text.StartsWith(";FFMETADATA1`n")){return $null}
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $line=New-Object System.Text.StringBuilder
    $escaped=$false
    foreach($character in $text.ToCharArray()){
        if($character -eq "`n" -and !$escaped){
            $lines.Add($line.ToString());[void]$line.Clear()
        } else {
            [void]$line.Append($character)
        }
        if($escaped){$escaped=$false}else{$escaped=($character -eq '\')}
    }
    if($line.Length -gt 0){$lines.Add($line.ToString())}
    $global=@{};$audio=@{};$section=$global
    foreach($line in $lines){
        if(!$line -or $line.StartsWith(';') -or $line.StartsWith('#')){continue}
        if($line -match '^\[.*\]$'){
            $section=if($line -eq '[STREAM]'){$audio}else{$null}
            continue
        }
        if($null -eq $section){continue}
        $key=New-Object System.Text.StringBuilder
        $value=New-Object System.Text.StringBuilder
        $part=$key;$escaped=$false;$equals=$false
        foreach($character in $line.ToCharArray()){
            if($escaped){[void]$part.Append($character);$escaped=$false}
            elseif($character -eq '\'){$escaped=$true}
            elseif(!$equals -and $character -eq '='){$part=$value;$equals=$true}
            else{[void]$part.Append($character)}
        }
        if($equals -and !$escaped){$section[$key.ToString()]=$value.ToString()}
    }
    foreach($key in $global.Keys){$audio[$key]=$global[$key]}
    return $audio
}
function Invoke-KairoTagReader([string]$binary,[string[]]$arguments){
    $process=New-Object System.Diagnostics.Process
    try {
        $start=New-Object System.Diagnostics.ProcessStartInfo
        $start.FileName=$binary
        $start.Arguments=($arguments | ForEach-Object {
            '"'+([regex]::Replace([regex]::Replace($_,'(\\*)"','$1$1\"'),'(\\+)$','$1$1'))+'"'
        }) -join ' '
        $start.UseShellExecute=$false;$start.CreateNoWindow=$true
        $start.RedirectStandardOutput=$true;$start.RedirectStandardError=$true
        $start.StandardOutputEncoding=New-Object System.Text.UTF8Encoding($false)
        $start.StandardErrorEncoding=New-Object System.Text.UTF8Encoding($false)
        $process.StartInfo=$start
        if(!$process.Start()){return $null}
        $stdout=$process.StandardOutput.ReadToEndAsync()
        $stderr=$process.StandardError.ReadToEndAsync()
        if(!$process.WaitForExit(15000)){$process.Kill();[void]$process.WaitForExit(1000);return $null}
        if(!$stdout.Wait(1000) -or !$stderr.Wait(1000) -or $process.ExitCode -ne 0){return $null}
        $output=$stdout.Result;$diagnostics=$stderr.Result
        if($output.Length -gt 1048576 -or $diagnostics.Length -gt 1048576){return $null}
        return @{stdout=$output;stderr=$diagnostics}
    } finally {$process.Dispose()}
}
function Read-KairoFFmpeg([string]$binary,[string]$file){
    $result=Invoke-KairoTagReader $binary @('-nostdin','-hide_banner','-nostats','-i',$file,'-map','0:a:0','-map_metadata','0','-c','copy','-t','0','-f','ffmetadata','pipe:1')
    if(!$result){return $null}
    $metadata=Read-KairoFFmetadata $result.stdout
    if($null -eq $metadata){return $null}
    $inputLog=($result.stderr -split '(?m)^Stream mapping:\r?$')[0]
    if($inputLog -notmatch '(?m)^  Stream #0:[^\r\n]*: Audio:[^\r\n]*, [1-9]\d* Hz(?:,|$)'){return $null}
    $durationMatch=[regex]::Match($inputLog,'(?m)^  Duration: (\d+):([0-5]\d):([0-5]\d(?:\.\d+)?),')
    $duration=$null
    if($durationMatch.Success){
        $duration=3600*[double]$durationMatch.Groups[1].Value+60*[double]$durationMatch.Groups[2].Value+[double]::Parse($durationMatch.Groups[3].Value,[Globalization.CultureInfo]::InvariantCulture)
    }
    return @{tags=$metadata;duration=$duration;has_art=($inputLog -match '(?m)^  Stream #0:[^\r\n]*: Video:[^\r\n]*\(attached pic\)')}
}
try {
    $shell=$null
    try {$shell=New-Object -ComObject Shell.Application} catch {}
    $folders=@{}
    $probe=$null;$ffmpeg=$null
    try {
        $runtimeFile=Join-Path ([IO.Path]::GetDirectoryName($manifest)) 'kairo-runtime.json'
        $runtime=Get-Content -LiteralPath $runtimeFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if($runtime.variant -eq 'portable'){
            $ffmpeg=Join-Path (Split-Path (Split-Path $runtimeFile)) 'ffmpeg.exe'
        }elseif($runtime.ffmpeg){
            if(Test-Path -LiteralPath $runtime.ffmpeg -PathType Leaf){$ffmpeg=[string]$runtime.ffmpeg}
            $candidate=Join-Path ([IO.Path]::GetDirectoryName([string]$runtime.ffmpeg)) 'ffprobe.exe'
            if(Test-Path -LiteralPath $candidate -PathType Leaf){$probe=$candidate}
        }
    } catch {}
    if(!$probe){
        $command=Get-Command ffprobe.exe -ErrorAction SilentlyContinue
        if($command){$probe=$command.Source}
    }
    if(!$ffmpeg){
        $command=Get-Command ffmpeg.exe -ErrorAction SilentlyContinue
        if($command){$ffmpeg=$command.Source}
    }
    $reader=if($probe){'ffprobe-v8'}elseif($ffmpeg){'ffmpeg-v2'}else{'windows-v7'}
    foreach($entry in $items){
        try {
            $file=$entry.path
            $info=Get-Item -LiteralPath $file -ErrorAction Stop
            $prefix=([string]$info.Length)+':'+([string]$info.LastWriteTimeUtc.Ticks)+':'
            $signature=$prefix+$reader
            if($entry.fingerprint -eq $signature){continue}
            $tag=@{}
            $read=$false
            try {
                $dir=[IO.Path]::GetDirectoryName($file)
                if($shell -and -not $folders.ContainsKey($dir)){$folders[$dir]=$shell.NameSpace($dir)}
                $folder=$folders[$dir]
                $item=if($folder){$folder.ParseName([IO.Path]::GetFileName($file))}else{$null}
                if($item){
                    $length=$item.ExtendedProperty('System.Media.Duration')
                    if($length){$tag.duration=[double]$length/10000000}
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
                    $read=($tag.duration -gt 0)
                    foreach($field in @('title','artist','album','year','track','disc')){
                        $value=[string]$tag[$field]
                        if(![string]::IsNullOrWhiteSpace($value) -and $value -ne '0'){$read=$true}
                    }
                }
            } catch {}
            $native=$null;$native_read=$false
            if($probe){
                try {
                    $result=Invoke-KairoTagReader $probe @('-v','error','-show_entries','format=duration:format_tags:stream=codec_type:stream_tags:stream_disposition=attached_pic','-of','json','--',$file)
                    if($result){
                        $details=$result.stdout | ConvertFrom-Json
                        $audio=$details.streams | Where-Object {$_.codec_type -eq 'audio'} | Select-Object -First 1
                        if($audio){
                            $read=$true;$native_read=$true
                            if($details.format.duration -as [double]){$tag.duration=[double]$details.format.duration}
                            $native=@{}
                            foreach($fields in @($audio.tags,$details.format.tags)){
                                foreach($field in $fields.PSObject.Properties){$native[$field.Name]=$field.Value}
                            }
                            $tag.has_art=(@($details.streams | Where-Object {$_.codec_type -eq 'video' -and $_.disposition.attached_pic -eq 1}).Count -gt 0)
                        }
                    }
                } catch {}
            }
            if(!$native_read -and $ffmpeg){
                try {
                    $details=Read-KairoFFmpeg $ffmpeg $file
                    if($details){
                        $native=$details.tags;$read=$true;$native_read=$true
                        $signature=$prefix+'ffmpeg-v2'
                        if($details.duration -gt 0){$tag.duration=$details.duration}
                        $tag.has_art=$details.has_art
                    }
                } catch {}
            }
            foreach($entry in @(@('genre','genre'),@('style','style'),@('mood','mood'),@('bpm','bpm'),@('tbpm','bpm'),
                @('key','musical_key'),@('initialkey','musical_key'),@('tkey','musical_key'),@('key_confidence','key_confidence'),
                @('originaldate','originaldate'),@('album_artist','albumartist'),@('albumartist','albumartist'),@('title','title'),@('artist','artist'),@('album','album'),@('year','year'),@('date','year'),@('track','track'),@('tracknumber','track'),@('disc','disc'),@('discnumber','disc'),@('partofset','disc'))){
                $value=$native.($entry[0]);if($value){$key=$entry[1];$tag[$key]=[string]$value}
            }
            if(!$read){$unread.Add($file);continue}
            if($native_read){
                $tag.album_order_read=$true
                if(!$tag.track){$tag.track='0'}
                if(!$tag.disc){$tag.disc='0'}
                $tag.fingerprint=$signature
            } else {
                $tag.partial=$true
                if($probe -or $ffmpeg){$unread.Add($file)}
                else {$tag.album_order_read=$true;$tag.fingerprint=$signature}
            }
            $tags[$file]=$tag
        } catch {$unread.Add($file)}
    }
} catch {throw}
ConvertTo-Json -InputObject @{media=$tags;errors=$unread.Count;unread=$unread.ToArray()} -Depth 6 -Compress
]=]
    X.ps(code,function(ok2,out,err)
        os.remove(manifest);X.scan_manifest=nil
        local data=ok2 and utils.parse_json(out)
        if not data or type(data.media)~='table' then
            data={media={},errors=#slice}
            data.unread={slice[1].path}
            mp.msg.warn('KAIRO music tag batch failed: '..tostring(err or 'invalid response'))
        end
        for file,tags in pairs(direct) do data.media[file]=tags end
        accept_batch(data,err)
    end)
end

-- One background mpv per group of changed files. Limit both command length
-- (Windows CreateProcess) and captured JSON. Files stay separate argv entries.
local formats='mp3,flac,wav,mov,mp4,m4a,3gp,3g2,mj2,ogg,aac,asf,aiff,matroska,webm,ape,wv,ac3,eac3,dts,avi,mpegts,mpeg,mpegvideo,flv,dsf,tta,amr,alac'
local function read_headers(worker,binary,entries,direct,finish)
    local cursor=1
    local function next_group()
        if cursor>#entries then finish();return end
        local args={binary,'--no-config','--load-scripts=no','--osc=no','--ytdl=no',
            '--access-references=no','--autoload-files=no','--sub-auto=no','--audio-file-auto=no',
            '--cover-art-auto=no','--demuxer=lavf','--demuxer-lavf-o=protocol_whitelist=file,format_whitelist=%'..#formats..'%'..formats,
            '--vo=null','--ao=null','--frames=0','--demuxer-readahead-secs=0','--cache=no',
            '--msg-level=all=no','--no-input-terminal','--script='..worker,'--'}
        local first,bytes=cursor,0
        while cursor<=#entries do
            local file=entries[cursor].path
            if cursor>first and bytes+#file+3>24000 then break end
            args[#args+1]=file
            bytes=bytes+#file+3
            cursor=cursor+1
        end
        local timer
        local id=mp.command_native_async({name='subprocess',args=args,playback_only=false,
            capture_stdout=true,capture_stderr=true,capture_size=8388608},function(_,result)
            if timer then timer:kill() end
            -- One corrupt file can give the entire process a nonzero exit.
            -- Accept each complete result independently and retry only misses.
            for line in (result and result.stdout or ''):gmatch('[^\r\n]+') do
                local row=utils.parse_json(line)
                local i=type(row)=='table' and tonumber(row.index)
                local entry=i and i>=1 and first+i<=cursor and entries[first+i-1]
                if entry and type(row.tags)=='table' then
                    local tags=row.tags
                    if entry.video and row.video and tags.duration then
                        -- Keep titles and series detection based on filenames.
                        direct[entry.path]={partial=true,duration=tags.duration,fingerprint=entry.signature}
                    elseif not entry.video and row.audio then
                        tags.fingerprint=entry.signature
                        tags.album_order_read=true
                        direct[entry.path]=tags
                    end
                end
            end
            next_group()
        end)
        timer=mp.add_timeout(15+(cursor-first)*.25,function() mp.abort_async_command(id) end)
    end
    next_group()
end

local function read_media_batch(slice,done)
    local direct,pending,external,index={},{},{},1
    local worker=path('~~/kairo-modules/system/assets/library-scan.lua')
    local enabled=utils.file_info(worker)
    local windows=package.config:sub(1,1)=='\\'
    local function finish()
        for _,entry in ipairs(pending) do
            if not entry.video and not direct[entry.path] then external[#external+1]=entry end
        end
        if #external==0 then done({media=direct,errors=0})
        elseif windows then read_windows_tools(external,direct,done)
        else
            probe_batch(external,function(data,err,stop)
                data=data or {media={},errors=#external}
                for file,tags in pairs(direct) do data.media[file]=tags end
                done(data,err,stop)
            end)
        end
    end
    local function classify(entry)
        local file=entry.path
        if entry.ext=='flac' and (windows or enabled) then
            local tags=read_native_flac(entry)
            if tags~=nil then
                if tags then direct[file]=tags end
                return
            end
        end
        local info=enabled and utils.file_info(file)
        if not info or not info.is_file or not info.size or not info.mtime then
            if not entry.video then external[#external+1]=entry end
            return
        end
        entry.signature=table.concat({info.size,info.mtime,'demux-v1'},':')
        if entry.fingerprint~=entry.signature or info.mtime>=os.time()-1 then
            pending[#pending+1]=entry
        end
    end
    local function step()
        local start=mp.get_time()
        while index<=#slice do
            classify(slice[index])
            index=index+1
            if index<=#slice and mp.get_time()-start>=.004 then mp.add_timeout(0,step);return end
        end
        if #pending==0 then finish();return end
        local runtime=read(path('~~/kairo-runtime.json')) or {}
        local binary=type(runtime.mpv)=='string' and runtime.mpv~='' and runtime.mpv or (windows and 'mpv.exe' or 'mpv')
        read_headers(worker,binary,pending,direct,finish)
    end
    step()
end

function X.scan_tags(files,cap,summary,upgrade_album_order,check_changes,force)
    local music=prefs.library_read_tags~='no'
    local paths={}
    local media_table=X.library.media or {}
    for i=1,#files do
        local p=files[i]
        local ext=type(p)=='string' and p:lower():match('%.([^%.\\/]+)$')
        if ext and media_exts[ext] and (audio_exts[ext] and music or not audio_exts[ext] and check_changes) then
            local key=X.key(p)
            local cached=media_table[key]
            if check_changes or not (cached and cached.album_order_read and (cached.fingerprint or cached.fast_sig)) then
                paths[#paths+1]=p
                if #paths>=cap then break end
            end
        end
    end
    if #paths==0 then return false end
    X.scan_stage='tags';X.scan_tag_done=0;X.scan_tag_total=#paths;X.invalidate()
    local batch_size=250
    local checkpoint=mp.get_time()+15
    local failed=false
    local first_failed
    local unsaved_tags=false
    local cursor=1
    local function run_batch()
        if cursor>#paths then
            X.cover_cache={};X.thumb_paths={}
            if not failed then
                if X.library.tag_repair_pending or upgrade_album_order then unsaved_tags=true end
                X.library.tag_repair_pending=nil
                if upgrade_album_order then X.library.album_order_revision=1 end
            end
            local saved_ok=not unsaved_tags or X.save_library()
            local warning='Some music tags could not be read'
            if first_failed then
                local name=first_failed:match('[^/\\]+$') or first_failed
                warning=(X.ui_text and X.ui_text(warning) or warning)..' · '..name
                if X.activity_log then X.activity_log('Library',warning) end
            end
            X.scan_finish(not saved_ok and 'Library index could not be saved' or failed and warning or summary,failed and 'Music tag scan incomplete' or nil)
            return
        end
        local stop_i=math.min(#paths,cursor+batch_size-1)
        local slice={}
        for i=cursor,stop_i do
            local file=paths[i]
            local cached=media_table[X.key(file)]
            local ext=X.library_audio_extension(file)
            local reuse=not force and cached and (not ext or (cached.album_order_read and cached.dj_read))
            slice[#slice+1]={path=file,ext=ext,video=not ext,fingerprint=reuse and cached.fingerprint or nil}
        end
        cursor=stop_i+1
        local function accept_batch(data,err,stop)
            if type(data)=='table' and type(data.media)=='table' then
                if (tonumber(data.errors) or 0)>0 then
                    failed=true
                    first_failed=first_failed or (data.unread and data.unread[1])
                    for _,file in ipairs(data.unread or {}) do unread_tags[X.key(file)]=true end
                end
                for file,tags in pairs(data.media) do
                    local key=X.key(file)
                    local record=media_table[key] or {}
                    if not tags.partial then unread_tags[key]=nil end
                    if tags.partial then
                        record.fingerprint=nil;record.fast_sig=nil
                    else
                        for _,field in ipairs({'title','artist','album','year','disc','track','genre','style','mood','bpm','musical_key','key_confidence','originaldate','albumartist','has_art','fast_sig','duration'}) do record[field]=nil end
                    end
                    for field,value in pairs(tags) do
                        if field~='partial' and value~='' then record[field]=value end
                    end
                    if not tags.partial and tags.album_order_read then record.dj_read=true end
                    media_table[key]=record
                    unsaved_tags=true
                end
                -- Publish the new catalog once at completion; batch checkpoints save tags only.
            else
                failed=true
                mp.msg.warn('KAIRO music tag batch failed: '..tostring(err or 'invalid response'))
                if stop then cursor=#paths+1 end
            end
            X.scan_tag_done=stop_i
            -- Each checkpoint serializes the entire library, even when only
            -- one batch changed. Bound checkpoint frequency on fast disks.
            if unsaved_tags and cursor<=#paths and mp.get_time()>=checkpoint then
                unsaved_tags=not X.save_library(true)
                checkpoint=mp.get_time()+15
            end
            X.invalidate()
            mp.add_timeout(.001,run_batch)
        end
        read_media_batch(slice,accept_batch)
    end
    run_batch()
    return true
end

local scan_discovery
function X.scan(only_root)
    X.ensure_library()
    if X.scan_busy then toast('Indexing already in progress');return end
    local library=X.library
    local roots,previous_files,added=library.roots,library.files,library.added
    if #roots==0 then toast('Add a library folder first');return end
    local roots_snapshot,target_roots={},{}
    local only_key=only_root and X.key(only_root)
    for i,r in ipairs(roots) do
        roots_snapshot[i]=r
        if not only_key or X.key(r)==only_key then target_roots[#target_roots+1]=r end
    end
    if #target_roots==0 then toast('Root is not configured');return end
    local job={}
    scan_discovery=job
    X.scan_started_at=mp.get_time()
    X.scan_busy=true;X.scan_stage='files';X.scan_problem=nil;X.scan_discovered=0;X.invalidate()
    toast(only_root and 'Rescanning selected root' or 'Discovering media files')
    local cap=clamp(tonumber(prefs.library_limit) or 50000,100,100000)
    local recursive=prefs.library_recursive=='yes'
    local sep=package.config:sub(1,1)
    local queue,qhead,qtail={},1,0
    local function push(dir) qtail=qtail+1;queue[qtail]=dir end
    local missing,missing_count={},0
    local discovered,discovered_keys,seen_disc={},{},{}
    local files,seen,scanned_files,new_added={},{},{},{}
    local limited=false
    local function append(p,k)
        if seen[k] then return end
        seen[k]=true;files[#files+1]=p
        if seen_disc[k] then scanned_files[#scanned_files+1]=p end
        if not added[k] then new_added[#new_added+1]=k end
    end
    local function retained(k)
        if only_key and k~=only_key and k:sub(1,#only_key+1)~=only_key..'/' then return true end
        if missing_count==0 then return false end
        -- X.key uses slash-separated keys. Check each ancestor instead of
        -- comparing every existing track with every disconnected root.
        repeat
            if missing[k] then return true end
            k=k:match('^(.+)/[^/]*$') or (k:sub(1,1)=='/' and '')
        until not k
        return false
    end
    local function cancel()
        scan_discovery=nil
        X.scan_finish('Library changed during scan; rescan to refresh','Library scan interrupted')
    end
    local function commit()
        for i,r in ipairs(roots) do if r~=roots_snapshot[i] then cancel();return end end
        scan_discovery=nil
        local now=os.time()
        -- Keep playback/favorite changes made during discovery. Only this
        -- job's membership, scan status and new timestamps are committed here.
        local previous_scan,inserted,old_false=library.scan,0,{}
        for _,k in ipairs(new_added) do
            if not added[k] then
                if added[k]==false then old_false[k]=true end
                added[k]=now
                inserted=inserted+1;new_added[inserted]=k
            end
        end
        library.files=files
        library.scan={updated=now,count=#files,missing=missing_count,limited=limited}
        -- This flag saves the catalog without the separate progress write.
        -- Never roll back a catalog which was saved but whose progress failed.
        if not X.save_library(true) then
            library.files,library.scan=previous_files,previous_scan
            for i=1,inserted do
                local k=new_added[i]
                if old_false[k] then added[k]=false else added[k]=nil end
            end
            X.scan_finish('Index could not be saved','Library index could not be saved');return
        end
        X.bump_index()
        if X.save_progress then
            X.progress_dirty=true
            if not X.save_progress() then
                X.scan_finish('Playback progress could not be saved','Playback progress could not be saved');return
            end
        end
        local summary='Indexed '..#files..' media files'
        if limited then summary=summary..' ('..X.ui_text('file limit reached')..')' end
        if missing_count>0 then summary=summary..' ('..missing_count..' '..X.ui_text('unavailable paths retained')..')' end
        if not X.scan_tags(scanned_files,cap,summary,nil,true) then
            X.scan_finish(summary,nil)
        end
    end
    local phase,cursor,names,dir,prefix='roots',1
    local last_ui=0
    local function step()
        if scan_discovery~=job or X.quitting or not X.scan_busy then return end
        if X.library~=library or library.files~=previous_files or library.added~=added
            or library.roots~=roots or #roots~=#roots_snapshot then cancel();return end
        if phase=='commit' then commit();return end
        local start,work=mp.get_time(),0
        repeat
            work=work+1
            if phase=='roots' then
                local root=target_roots[cursor]
                if root then
                    cursor=cursor+1
                    local info=utils.file_info(root)
                    if info and info.is_dir then push(root)
                    else missing[X.key(root)]=true;missing_count=missing_count+1 end
                else phase,cursor='directory',1 end
            elseif phase=='directory' then
                if qhead>qtail or limited then
                    phase,cursor,names,queue=(not only_key and missing_count==0) and 'discovered' or 'retained',1,nil,nil
                else
                    dir=queue[qhead];queue[qhead]=nil;qhead=qhead+1
                    prefix=dir:gsub('[\\/]+$','')
                    names=utils.readdir(dir,'files') or {}
                    phase,cursor='files',1
                end
            elseif phase=='children' then
                names=utils.readdir(dir,'dirs') or {}
                phase,cursor='dirs',1
            else
                -- Like the folder monitor, yield inside a flat directory,
                -- not just between directories. Also bound the final merge.
                local source=phase=='retained' and previous_files or phase=='discovered' and discovered or names
                local last=math.min(#source,cursor+127)
                for i=cursor,last do
                    local p=source[i]
                    if phase=='files' then
                        if media_exts[p:lower():match('%.([^%.]+)$')] then
                            local full=prefix..sep..p
                            local k=X.key(full)
                            if not seen_disc[k] then
                                local at=#discovered+1
                                seen_disc[k]=true;discovered[at]=full;discovered_keys[at]=k
                                if at>=cap then limited=true;break end
                            end
                        end
                    elseif phase=='dirs' then
                        if p~='.' and p~='..' then push(prefix..sep..p) end
                    elseif phase=='retained' then
                        if type(p)=='string' then
                            local k=X.key(p)
                            if retained(k) then append(p,k) end
                        end
                    else
                        if #files>=cap then limited=true;break end
                        append(p,discovered_keys[i])
                    end
                end
                work=work+math.max(0,last-cursor)
                cursor=last+1
                if cursor>#source or (phase=='files' and limited) or (phase=='discovered' and #files>=cap) then
                    if phase=='files' then phase=recursive and not limited and 'children' or 'directory'
                    elseif phase=='dirs' then phase='directory'
                    elseif phase=='retained' then phase='discovered'
                    else
                        if cursor<=#source then limited=true end
                        phase='commit'
                    end
                    cursor,names=1,nil
                end
            end
        until phase=='commit' or work>=4096 or mp.get_time()-start>=.004
        X.scan_discovered=#discovered
        local now=mp.get_time()
        if now-last_ui>=.2 then last_ui=now;dirty=true end
        mp.add_timeout(.001,step)
    end
    mp.add_timeout(.001,step)
end

function X.reload_files(files,force)
    if X.scan_busy then toast('Indexing already in progress');return end
    X.reset_cover_lookup()
    X.info_cache={};X.info_keys={};X.info_next=1;X.failed={};X.thumb_paths={}
    X.scan_busy=true
    if not X.scan_tags(files,#files,'Library selection reloaded',false,true,force) then
        X.scan_busy=false;X.invalidate();toast('Library selection reloaded')
    end
end

function X.reload_page(rows,first,count)
    local files,seen={},{}
    for i=first,math.min(#rows,first+count-1) do
        local row=rows[i]
        for _,file in ipairs(row.members or {row.path}) do
            if not seen[file] then seen[file]=true;files[#files+1]=file end
        end
    end
    X.reload_files(files,false)
end

function X.rescan_all()
    X.scan()
end

-- These checks never remove entries. A disconnected drive can look empty.
function X.check_library_health()
    if X.health_check then
        X.health_check=nil
        X.invalidate()
        toast('Library check stopped')
        return
    end
    if X.scan_busy then toast('Indexing already in progress');return end
    local files=X.library.files
    local report={missing={},metadata={},duplicates={},art={},count=0}
    local seen,index={},1
    X.health_check=report
    report.total=#files
    X.invalidate()
    local redraw=mp.get_time()+.25
    local function step()
        if X.quitting or X.health_check~=report then return end
        if files~=X.library.files then X.health_check=nil;X.invalidate();return end
        local start=mp.get_time()
        while index<=#files do
            local file=files[index]
            local info=utils.file_info(file)
            if not info or not info.is_file then
                table.insert(report.missing,file)
            else
                local key=X.key(file)
                local tags=X.library.media[key]
                if unread_tags[key] or (prefs.library_read_tags~='no' and X.library_audio_extension(file)
                    and (not tags or not tags.title or tags.title=='')) then
                    table.insert(report.metadata,file)
                end
                if X.failed and X.failed[file] then table.insert(report.art,file) end
                local id=X.basename(file):lower()..'\0'..tostring(info.size)
                if seen[id] then
                    if seen[id]~=true then table.insert(report.duplicates,seen[id]);seen[id]=true end
                    table.insert(report.duplicates,file)
                else seen[id]=file end
            end
            report.count=index;index=index+1
            if index%128==0 or mp.get_time()-start>=.004 then
                if mp.get_time()>=redraw then
                    redraw=mp.get_time()+.25
                    if X.browser and X.browser.group=='Library health' then X.invalidate() end
                end
                mp.add_timeout(.01,step);return
            end
        end
        X.health_check=nil;X.health_report=report
        X.invalidate();dirty=true
        toast('Library check complete')
    end
    mp.add_timeout(0,step)
end

-- Session-only, opt-in discovery. Poll directory timestamps, never every
-- track, and yield to foreground scans. Edits and removals use Rescan.
function X.toggle_folder_monitor(resume)
    if resume==true and (X.folder_monitor or prefs.watch_folders~='yes' or #X.library.roots==0) then return end
    if not X.folder_monitor and #X.library.roots==0 then toast('Add a library folder first');return end
    if resume~=true and X.commit_preference_values and not X.commit_preference_values({watch_folders=X.folder_monitor and 'no' or 'yes'}) then return end
    if X.folder_monitor then
        X.folder_monitor=nil;X.invalidate();return
    end
    local stamps,queue,cursor,scan={},nil,1,nil
    local known,revision,index={},nil,1
    X.folder_monitor=stamps
    -- Resuming the watcher changes only the management status. Keep the
    -- visible catalog and any in-flight row build until discovery adds files.
    if resume~=true or (X.browser and X.browser.view=='manage' and X.browser.group=='Folders and indexing') then
        X.invalidate()
    end
    local function poll()
        if X.quitting or X.folder_monitor~=stamps then return end
        if X.scan_busy then mp.add_timeout(2,poll);return end
        -- One incremental lookup table per catalog revision, never one
        -- traversal of the entire library per album directory.
        if revision~=X.index_rev then
            known,revision,index,scan={},X.index_rev,1,nil
        end
        local catalog=X.library.files
        if index<=#catalog then
            for i=index,math.min(index+511,#catalog) do known[X.key(catalog[i])]=true end
            index=index+512
            mp.add_timeout(.01,poll);return
        end
        if not queue then
            queue={};cursor=1
            for _,root in ipairs(X.library.roots) do queue[#queue+1]={root,root,0} end
        end
        local budget=mp.get_time()+.004
        local dirs_done=0
        while dirs_done<16 do
            local item=queue[cursor]
            if not item then queue=nil;mp.add_timeout(30,poll);return end
            cursor=cursor+1
            dirs_done=dirs_done+1
            local dir,root,depth=item[1],item[2],item[3]
            local configured=false
            for _,path in ipairs(X.library.roots) do if path==root then configured=true;break end end
            local recursive=prefs.library_recursive=='yes'
            if configured and (depth==0 or recursive) then
                local info=utils.file_info(dir)
                local entry=stamps[dir]
                if info and info.is_dir then
                    if not entry or entry.time~=info.mtime or entry.recursive~=recursive then
                        if not scan or scan.dir~=dir or scan.time~=info.mtime or scan.recursive~=recursive then
                            local names=utils.readdir(dir,'files')
                            local dirs=recursive and utils.readdir(dir,'dirs') or {}
                            if names then
                                scan={dir=dir,time=info.mtime,recursive=recursive,names=names,dirs=dirs,files={},next=1}
                            else scan=nil end
                        end
                        if scan then
                            -- A flat music folder can have tens of thousands of
                            -- names. Yield during filtering, not just between folders.
                            local last=math.min(#scan.names,scan.next+511)
                            for i=scan.next,last do
                                local name=scan.names[i]
                                if media_exts[name:lower():match('%.([^%.]+)$')] then
                                    local file=utils.join_path(dir,name)
                                    if not known[X.key(file)] then scan.files[#scan.files+1]=file end
                                end
                            end
                            if last<#scan.names then
                                scan.next=last+1
                                cursor=cursor-1
                                mp.add_timeout(.01,poll);return
                            end
                            local files=scan.files
                            entry={time=info.mtime,children=scan.dirs,recursive=recursive}
                            stamps[dir]=entry
                            if #files>0 then
                                if X.library_add_downloads(root,files,'New media added to Library',known) then
                                    for _,file in ipairs(files) do known[X.key(file)]=true end
                                    revision,index=X.index_rev,#catalog+1
                                else
                                    stamps[dir]=nil
                                end
                            end
                        end
                    end
                    if recursive and entry and depth<32 then
                        local first=item[4] or 1
                        local last=math.min(#entry.children,first+511)
                        for i=first,last do
                            local child=entry.children[i]
                            if child~='.' and child~='..' and #queue<50000 then
                                queue[#queue+1]={utils.join_path(dir,child),root,depth+1}
                            end
                        end
                        if last<#entry.children and #queue<50000 then
                            item[4]=last+1;cursor=cursor-1
                        end
                    end
                else stamps[dir]=nil end
            end
            scan=nil
            if mp.get_time()>=budget then break end
        end
        mp.add_timeout(.015,poll)
    end
    mp.add_timeout(0,poll)
end
