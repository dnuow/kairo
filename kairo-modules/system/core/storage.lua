-- Keep the generation loaded by this player so a stale instance cannot replace
-- a newer save. false represents a missing primary file.
local generation,verified={},{}
-- Keep a compact generation token for large JSON documents on Windows.
-- The final under-lock comparison still checks the exact bytes read at save.
local function token(raw) return raw end

local function contents(p)
    local f=io.open(p,'rb')
    if not f then return false end
    local raw=f:read('*a');f:close()
    return raw
end
local function valid(raw)
    if raw then
        local value=utils.parse_json(raw)
        if type(value)=='table' then return value end
    end
end
local local_prefs,initial_prefs
function sync_prefs_baseline(ui,options)
    if not local_prefs then return end
    local clean={}
    for k,v in pairs(ui or {}) do
        if k~='_builtin_palettes' and k~='_builtin_theme_names' then clean[k]=v end
    end
    local encoded=utils.format_json({ui=clean,options=options or {}})
    if encoded then local_prefs=encoded end
end
local runtime_cache
function read(p,decode)
    local is_runtime=p:match('[/\\]kairo%-runtime%.json$')~=nil
    if is_runtime and runtime_cache and runtime_cache.path==p then
        local info=utils.file_info and utils.file_info(p)
        if info and info.size==runtime_cache.size and info.mtime==runtime_cache.mtime then
            local copy={}
            for k,v in pairs(runtime_cache.value) do copy[k]=v end
            return copy
        end
    end
    local raw=contents(p)
    local value=raw and type(decode)=='function' and decode(raw) or valid(raw)
    if generation[p]==nil and not p:find('%.sending%-') then
        generation[p]=token(raw);verified[p]=value~=nil
        if p==pp and value then local_prefs=raw;initial_prefs=raw end
    end
    value=value or valid(contents(p..'.bak'))
    if p==pp and not value and not raw and generation[p]==false then
        local_prefs='{"ui":{},"options":{}}';initial_prefs=false
    end
    value=value or {}
    -- Resolve bundled tools from the current profile even after a drive change.
    if value.variant=='portable' and is_runtime then
        local root=p:match('^(.*[/\\])portable_config[/\\]kairo%-runtime%.json$')
        if root then value.mpv=root..'mpv.exe';value.ffmpeg=root..'ffmpeg.exe' end
    end
    if is_runtime and raw then
        local info=utils.file_info and utils.file_info(p)
        if info then
            local saved={}
            for k,v in pairs(value) do saved[k]=v end
            runtime_cache={path=p,size=info.size,mtime=info.mtime,value=saved}
        end
    end
    return value
end

local is_win=package.config:sub(1,1)=='\\'
local has_ffi,ffi=pcall(require,'ffi')
local acquire,atomic_move,atomic_replace
if has_ffi and is_win then
    ffi.cdef[[
        int __stdcall MultiByteToWideChar(unsigned int,unsigned long,const char*,int,unsigned short*,int);
        int __stdcall MoveFileExW(const unsigned short*,const unsigned short*,unsigned long);
        int __stdcall ReplaceFileW(const unsigned short*,const unsigned short*,const unsigned short*,unsigned long,void*,void*);
        void* __stdcall CreateMutexA(void*,int,const char*);
        unsigned long __stdcall WaitForSingleObject(void*,unsigned long);
        int __stdcall ReleaseMutex(void*);
    ]]
    local kernel=ffi.load('kernel32')
    local ok,hash=pcall(function()
        ffi.cdef[[int __stdcall CryptHashCertificate2(const unsigned short*,unsigned long,void*,const char*,unsigned long,unsigned char*,unsigned long*);]]
        local crypto=ffi.load('crypt32')
        local algorithm=ffi.new('unsigned short[7]',{83,72,65,50,53,54,0}) -- SHA256
        local function digest(raw)
            local bytes=ffi.new('unsigned char[32]')
            local size=ffi.new('unsigned long[1]',32)
            if crypto.CryptHashCertificate2(algorithm,0,nil,raw,#raw,bytes,size)~=0 and size[0]==32 then
                return #raw..':'..ffi.string(bytes,32)
            end
        end
        if digest('') then return digest end
    end)
    if ok and hash then
        token=function(raw)
            if raw and #raw>=262144 then
                local digest=hash(raw)
                if digest then return {sha256=digest} end
            end
            return raw
        end
    end
    ffi.cdef[[int __stdcall CloseHandle(void*);]]
    local function wide(s)
        local count=kernel.MultiByteToWideChar(65001,0,s,-1,nil,0)
        if count<=0 then return end
        local buf=ffi.new('unsigned short[?]',count)
        if kernel.MultiByteToWideChar(65001,0,s,-1,buf,count)>0 then return buf end
    end
    atomic_move=function(source,dest)
        local from,to=wide(source),wide(dest)
        return from and to and kernel.MoveFileExW(from,to,9)~=0
    end
    atomic_replace=function(dest,source,backup)
        local d,s,b=wide(dest),wide(source),wide(backup)
        return d and s and b and kernel.ReplaceFileW(d,s,b,0x2,nil,nil)~=0
    end
    acquire=function(wait_ms)
        local h=kernel.CreateMutexA(nil,0,'Local\\KAIRO-JSON-write-v1')
        if h==nil then return end
        local result=kernel.WaitForSingleObject(h,wait_ms)
        if result~=0 and result~=128 then kernel.CloseHandle(h);return end
        return function() kernel.ReleaseMutex(h);kernel.CloseHandle(h) end
    end
end

-- Only a verified, large primary file has a content digest. Never attach
-- pending metadata to a backup, a missing file or a best-effort timestamp.
local catalog,changes
function catalog_revision(p,sidecar)
    local value=generation[p]
    if verified[p] and type(value)=='table' then
        if sidecar then catalog,changes=p,sidecar end
        if p~=catalog then return end
        return (value.sha256:gsub('.',function(c) return string.format('%02x',c:byte()) end))
    end
end
local function unchanged(p,raw)
    local previous=generation[p]
    if type(previous)~='table' then return previous==nil or previous==raw end
    local current=token(raw)
    return type(current)=='table' and current.sha256==previous.sha256
end

local function stage(file,bytes)
    local f=io.open(file,'wb')
    if not f then return false end
    local written=f:write(bytes)
    local closed=f:close()
    return written and closed
end

local function replace(p,tmp,raw,backup_current)
    if backup_current then
        if atomic_replace and raw and atomic_replace(p,tmp,p..'.bak') then return true end
        local backup=tmp..'.backup'
        local saved=stage(backup,raw) and atomic_move(backup,p..'.bak')
        os.remove(backup)
        if not saved then return false end
    end
    return atomic_move(tmp,p)
end

local function save_failed(p,reason)
    if X and X.activity_log then
        local label=p==hp and 'History' or 'Player data'
        X.activity_log('Storage','Save failed',label..' | '..reason,'error')
    end
    return false,reason
end
-- Separate mpv processes can serialize the same history with different key
-- order. Only reconcile flat history records, preserving order and all fields.
local function same_history(before,after)
    if type(before)~='string' or type(after)~='string' then return false end
    if not before:match('^%s*%[') or not after:match('^%s*%[') then return false end
    local a,b=valid(before),valid(after)
    if not a or not b or #a~=#b then return false end
    for i,left in ipairs(a) do
        local right=b[i]
        if type(left)~='table' or type(right)~='table' or type(left.path)~='string' then return false end
        for k,v in pairs(left) do if v~=right[k] then return false end end
        for k in pairs(right) do if left[k]==nil then return false end end
    end
    return true
end
-- Preferences can contain lists and palettes. Compare each setting as a
-- unit, independent of object key order, keeping array order significant.
local function same_value(a,b)
    if a==b then return true end
    if type(a)~='table' or type(b)~='table' then return false end
    for k,v in pairs(a) do if not same_value(v,b[k]) then return false end end
    for k in pairs(b) do if a[k]==nil then return false end end
    return next(a)~=nil or utils.format_json(a)==utils.format_json(b)
end

-- A window keeps its own last submitted values, even after saving alongside
-- changes it hasn't applied at runtime. Never replay those stale values.
local function reconcile_prefs(base,raw,bytes,intent)
    if raw==bytes then return raw end
    local disk,wanted=valid(raw),valid(bytes)
    if not disk or not wanted then return end
    if same_value(wanted,disk) then return raw end
    if base==raw then return bytes end
    local before=valid(base)
    if not before then return end
    local changed=false
    for _,section in ipairs({'ui','options'}) do
        local old,current,edits=before[section] or {},disk[section],wanted[section]
        if type(old)~='table' or type(current)~='table' or type(edits)~='table' then return end
        -- A removed field may indicate a profile reset. Don't merge over it.
        for k in pairs(old) do if current[k]==nil or edits[k]==nil then return end end
        local merged={}
        for k,v in pairs(current) do merged[k]=v end
        for k,v in pairs(edits) do
            local selected=intent and intent.section==section and intent.key==k
            if (selected or not same_value(v,old[k])) and not same_value(v,current[k]) then
                if not selected and not same_value(current[k],old[k]) then return end
                merged[k]=v
                changed=true
            end
        end
        disk[section]=merged
    end
    if not changed then return raw end
    return utils.format_json(disk)
end
function write(p,d,encoded,intent,retried)
    local bytes=encoded or utils.format_json(d)
    if not bytes then return save_failed(p,'JSON encoding failed') end
    local raw=contents(p)
    local previous=generation[p]
    local matches=unchanged(p,raw)
    local submitted
    if p==pp then
        submitted=bytes
        if raw and local_prefs then
            if initial_prefs and raw==initial_prefs then
                local disk,wanted=valid(raw),valid(bytes)
                if disk and wanted and same_value(wanted,disk) then bytes=raw end
            else
                local merged=reconcile_prefs(local_prefs,raw,bytes,intent)
                if not merged then return save_failed(p,'File changed in another session') end
                bytes=merged
                matches=true
            end
        end
    end
    -- Re-read the current generation before accepting a format-only rewrite.
    -- The mutex/flock path still compares the exact current bytes before commit.
    if p==hp and not matches and same_history(previous,raw) then
        previous=token(raw);generation[p]=previous;verified[p]=true;matches=true
    end
    if raw==bytes and matches then
        generation[p]=not submitted and previous or token(bytes);verified[p]=true
        if submitted then local_prefs=submitted end
        return true
    end
    local tmp=p..'.tmp.'..utils.getpid()
    if not stage(tmp,bytes) then os.remove(tmp);return save_failed(p,'Could not write temporary file') end
    local ok=false
    local wait_ms=(p:match("kairo%-preferences%.json$") or p:match("kairo%-queue%.json$")) and 40 or 0
    if matches then
        local backup_current=raw and (verified[p] or valid(raw)~=nil)
        if raw and not backup_current and not valid(contents(p..'.bak')) then
            os.remove(tmp);mp.msg.warn('Cannot recover either stored generation: '..p);return save_failed(p,'Invalid file and backup')
        end
        if acquire then
            local release=acquire(wait_ms)
            if release then
                local ran,result=pcall(function()
                    if contents(p)~=raw then return false end
                    -- The catalog and playback updates are one snapshot. A
                    -- stale player must not supersede either half of it.
                    local other=p==catalog and changes or p==changes and catalog
                    if other and not unchanged(other,contents(other)) then return false end
                    if not replace(p,tmp,raw,backup_current) then return false end
                    if p==catalog and generation[changes] then
                        -- The new catalog already includes the updates. If
                        -- interrupted here, its revision rejects the old file.
                        if os.remove(changes) then generation[changes]=false;verified[changes]=false end
                        os.remove(changes..'.bak')
                    end
                    return true
                end)
                release();ok=ran and result
            end
        elseif not is_win then
            -- flock releases on process exit, including after an interrupted save.
            -- POSIX rename replaces an existing destination atomically.
            local expected=tmp..'.expected'
            if not raw or stage(expected,raw) then
                local script=[[
                    set -eu
                    exec 9>"$1.lock"
                    flock -n 9
                    if [ "$4" = yes ]; then cmp -s "$1" "$3"; else test ! -e "$1"; fi
                    if [ "$5" = yes ]; then
                        cp -- "$1" "$2.backup"
                        mv -f -- "$2.backup" "$1.bak"
                    fi
                    mv -f -- "$2" "$1"
                ]]
                local res=mp.command_native({name='subprocess',playback_only=false,
                    args={'sh','-c',script,'kairo',p,tmp,expected,raw and 'yes' or 'no',backup_current and 'yes' or 'no'}})
                ok=res and res.status==0
            end
            os.remove(expected);os.remove(tmp..'.backup')
        else
            -- Standard Lua Windows builds use the same named mutex as LuaJIT.
            local expected=tmp..'.expected'
            if not raw or stage(expected,raw) then
                local function literal(v) return "'"..v:gsub("'","''").."'" end
                local script="$ErrorActionPreference='Stop';$p="..literal(p)..";$t="..literal(tmp)..";$e="..literal(expected)..";"..
                    "$m=New-Object Threading.Mutex($false,'Local\\KAIRO-JSON-write-v1');try{try{$got=$m.WaitOne("..wait_ms..")}catch [Threading.AbandonedMutexException]{$got=$true};if(!$got){exit 1};"..
                    (raw and "if(![IO.File]::Exists($p) -or (Get-FileHash -LiteralPath $p).Hash -ne (Get-FileHash -LiteralPath $e).Hash){exit 1};" or "if([IO.File]::Exists($p)){exit 1};")..
                    (raw and ("[IO.File]::Replace($t,$p,"..(backup_current and "($p+'.bak')" or "$null")..")") or "[IO.File]::Move($t,$p)")..
                    "}finally{if($got){$m.ReleaseMutex()};$m.Dispose()}"
                local res=mp.command_native({name='subprocess',playback_only=false,args={'powershell.exe','-NoProfile','-NonInteractive','-Command',script}})
                ok=res and res.status==0
            end
            os.remove(expected)
        end
    end
    os.remove(tmp)
    if ok then
        generation[p]=token(bytes);verified[p]=true
        if submitted then local_prefs=submitted end
    else
        local changed=not matches or contents(p)~=raw
        -- Another window may have saved between the read and the lock.
        -- Recompute against its exact new bytes once, after releasing the lock.
        if submitted and changed and matches and not retried then
            return write(p,d,submitted,intent,true)
        end
        mp.msg.warn('Could not commit state (write failure or concurrent change): '..p)
        return save_failed(p,changed and 'File changed in another session' or 'File busy or replacement failed')
    end
    return ok
end
