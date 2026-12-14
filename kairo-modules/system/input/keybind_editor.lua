-- The input.conf managed block is the only persistent override store.
local file=path('~~/input.conf')
local beginmark='# BEGIN KAIRO KEYBIND EDITOR'
local endmark='# END KAIRO KEYBIND EDITOR'
local function raw()
    local f=io.open(file,'rb');if not f then return '' end
    local s=f:read('*a');f:close();return s
end
local function split(s)
    local a,b=s:find(beginmark,1,true);if not a then return s,{} end
    local c,e=s:find(endmark,b+1,true);if not c then return nil,{},'Invalid managed block' end
    local entries={};for id,k,cmd in s:sub(b+1,c-1):gmatch('# KAIRO ([^\r\n]+)\r?\n([^%s]+)%s+([^\r\n]+)') do entries[#entries+1]={id=id,key=k,cmd=cmd} end
    local tail=s:sub(e+1);tail=tail:gsub('^\r?\n','',1)
    return s:sub(1,a-1)..tail,entries
end
local function command(id) return id:sub(1,1)=='@' and id:sub(2) or 'script-binding kairo/'..id end
local function same(a,b) return type(a)=='string' and type(b)=='string' and a:lower()==b:lower() end
local function keynorm(s)
    s=tostring(s or ''):match('^%s*(.-)%s*$')
    if s=='' or #s>45 or s:find('[%s#;%z\1-\31]') then return nil end
    local mods,seen={},{};local parts={};for p in s:gmatch('[^+]+') do parts[#parts+1]=p end
    if #parts==0 or s:sub(-1)=='+' or s:find('++',1,true) then return nil end
    for i=1,#parts-1 do local m=({ctrl='Ctrl',alt='Alt',shift='Shift',meta='Meta'})[parts[i]:lower()];if not m or seen[m] then return nil end;seen[m]=true end
    for _,m in ipairs({'Ctrl','Alt','Shift','Meta'}) do if seen[m] then mods[#mods+1]=m end end
    local k=parts[#parts];local u=k:upper();local named={ESC=true,ENTER=true,TAB=true,SPACE=true,BS=true,DEL=true,INS=true,HOME=true,END=true,PGUP=true,PGDWN=true,LEFT=true,RIGHT=true,UP=true,DOWN=true}
    if #k==1 and k:match('[%w%p]') then if #mods>0 then k=k:lower() end
    elseif named[u] or (u:match('^F%d+$') and tonumber(u:sub(2))<=24 and tonumber(u:sub(2))>=1) then k=u else return nil end
    mods[#mods+1]=k;return table.concat(mods,'+')
end
X.keybind_normalize=keynorm
local protected={back=true,enter=true,left=true,right=true,up=true,down=true,panel=true,['settings-search']=true}
local reserved={ESC=true,ENTER=true,TAB=true,LEFT=true,RIGHT=true,UP=true,DOWN=true,BS=true,DEL=true,HOME=true,END=true,['CTRL+F']=true,['CTRL+A']=true,['CTRL+C']=true,['CTRL+V']=true,['CTRL+X']=true,['CTRL+Z']=true,['CTRL+Y']=true,['CTRL+SHIFT+Z']=true,['SHIFT+LEFT']=true,['SHIFT+RIGHT']=true}
local function bindings() return mp.get_property_native('input-bindings') or {} end
local function base_commands(text)
    local map={};for line in text:gmatch('[^\r\n]+') do local k,c=line:match('^%s*([^%s#]+)%s+(.+)$');if k then map[k]=c end end;return map
end
local live,baseline,live_commands={},{},{}
local function index_bindings(list)
    local effective,by_command={},{}
    for _,binding in ipairs(list) do
        local key=binding.key
        if type(key)=='string' then
            local old=effective[key]
            if not old or (tonumber(binding.priority) or 0)>=(tonumber(old.priority) or 0) then
                effective[key]=binding
            end
        end
    end
    for key,binding in pairs(effective) do
        local cmd=binding.cmd
        if cmd then
            local group=by_command[cmd] or {}
            group[#group+1]=key
            by_command[cmd]=group
        end
    end
    return by_command
end
local function current(id,default,snapshot)
    local list=snapshot and snapshot.list or bindings()
    local index=snapshot and snapshot.index or index_bindings(list)
    local keys={}
    for i,key in ipairs(index[command(id)] or {}) do keys[i]=key end
    if #list==0 then for k in tostring(default or ''):gmatch('[^ /]+') do keys[#keys+1]=keynorm(k) or k end end
    for k,cmd in pairs(live_commands) do
        for i=#keys,1,-1 do if same(keys[i],k) then table.remove(keys,i) end end
        if cmd==command(id) then keys[#keys+1]=k end
    end
    -- The runtime forced wrappers are reported as script-binding wrappers by mpv.
    local entries;if snapshot then entries=snapshot.entries else local _,e=split(raw());entries=e end;for _,v in ipairs(entries) do
        for i=#keys,1,-1 do if same(keys[i],v.key) then table.remove(keys,i) end end
        if v.id==id and v.cmd==command(id) then keys[#keys+1]=v.key end
    end
    table.sort(keys);return keys
end
local label_cache={};local binding_snapshot
function X.keybind_value(id,default)
    local cached=label_cache[id];local now=mp.get_time()
    if cached and now-cached.time<.75 then return cached.value end
    if not binding_snapshot or now-binding_snapshot.time>=.75 then
        local _,entries=split(raw())
        local list=bindings()
        binding_snapshot={time=now,list=list,index=index_bindings(list),entries=entries}
        label_cache={}
    end
    local keys=current(id,default,binding_snapshot);local value=#keys>0 and table.concat(keys,' / ') or '—';label_cache[id]={time=now,value=value};return value
end
local function apply_key(k,cmd)
    local id='keyedit-'..(k:gsub('.',function(c)return string.format('%02x',c:byte())end))
    mp.remove_key_binding(id);live_commands[k]=cmd
    if cmd and cmd~='' then mp.add_forced_key_binding(k,id,function()
        if X.editing or X.dialog or X.settings_search_edit then return end
        if cmd=='ignore' or (X.transport_command and X.transport_command(cmd)) then return end
        if mp.command then mp.command(cmd) else local args={};for a in cmd:gmatch('%S+') do args[#args+1]=a end;mp.commandv((table.unpack or unpack)(args)) end
    end,{repeatable=false});live[k]=id else live[k]=nil end
end
local function apply(old,entries,original)
    local originals=base_commands(original);local wanted={}
    for _,e in ipairs(entries) do wanted[e.key]=e.cmd end
    for _,e in ipairs(old) do if not wanted[e.key] then
        local cmd=originals[e.key] or baseline[e.key]
        -- A key whose previous native binding is unknown remains unbound until restart.
        apply_key(e.key,cmd or 'ignore')
    end end
    for k,cmd in pairs(wanted) do apply_key(k,cmd) end
end
local function commit(original,old,entries,expected)
    label_cache={};binding_snapshot=nil;if X.search_index_reset then X.search_index_reset() end
    if raw()~=expected then return false,'input.conf changed externally; retry' end
    local nl=expected:find('\r\n',1,true) and '\r\n' or '\n';local result=original
    if #entries>0 then
        if result~='' and result:sub(-1)~='\n' then result=result..nl end
        local lines={beginmark};for _,e in ipairs(entries) do lines[#lines+1]='# KAIRO '..e.id;lines[#lines+1]=e.key..' '..e.cmd end;lines[#lines+1]=endmark;result=result..table.concat(lines,nl)..nl
    end
    local f=io.open(file..'.kairo-tmp','wb');if not f then return false,'Cannot write input.conf' end
    local ok=f:write(result);local closed=f:close();if not ok or not closed then os.remove(file..'.kairo-tmp');return false,'Cannot write input.conf' end
    local previous=io.open(file,'rb');local existed=previous~=nil;if previous then previous:close() end
    local backup=file..'.kairo-backup-'..os.date('%Y%m%d-%H%M%S')..'-'..tostring(math.floor(mp.get_time()*1000));local suffix=0
    while true do local b=io.open(backup,'rb');if not b then break end;b:close();suffix=suffix+1;backup=backup..'-'..suffix end
    if existed and not os.rename(file,backup) then os.remove(file..'.kairo-tmp');return false,'Cannot back up input.conf' end
    if not os.rename(file..'.kairo-tmp',file) then if existed then os.rename(backup,file) end;return false,'Cannot replace input.conf' end
    apply(old,entries,original);X.invalidate();dirty=true
    if X.setting_record and not X.setting_replaying then
        local before,after=old,entries;local expected_state=result
        X.setting_record({{restore=function(forward)
            local current=raw();if current~=expected_state then toast('input.conf changed externally; undo canceled');return false end
            local base,active=split(current);if not base then return false end
            local ok=commit(base,active,forward and after or before,current);if ok then expected_state=raw() end;return ok
        end}})
    end
    return true
end
local function report(ok,err) toast(ok and 'Keybind saved' or (err or 'Keybind update failed')) end
function X.keybind_reset(id)
    local s=raw();local original,old,err=split(s);if not original then return false,err end
    local entries={};for _,e in ipairs(old) do if id and e.id~=id then entries[#entries+1]=e end end
    if #entries==#old then return true end
    return commit(original,old,entries,s)
end
function X.keybind_edit(id,default,key,confirmed)
    if protected[id] then return false,'Core navigation bindings are protected' end
    local newkey=key~='' and keynorm(key) or nil
    if key~='' and not newkey then return false,'Invalid key; use e.g. Ctrl+Shift+J' end
    local s=raw();local original,old,err=split(s);if not original then return false,err end
    local active=current(id,default);local conflict
    if newkey then
        if reserved[newkey:upper()] then return false,'Reserved for navigation or text editing' end
        for _,e in ipairs(old) do if e.id~=id and same(e.key,newkey) then return false,'Already assigned by KAIRO; reset that action first' end end
        for _,b in ipairs(bindings()) do if same(b.key,newkey) and b.cmd~=command(id) and b.cmd~='ignore' then conflict=tostring(b.cmd);baseline[newkey]=baseline[newkey] or conflict end end
        for k,c in pairs(base_commands(original)) do if same(k,newkey) and c~=command(id) and c~='ignore' then conflict=c;baseline[newkey]=c end end
        if conflict and (not confirmed or type(confirmed)=='string' and confirmed~='Conflict: '..conflict) then return false,'Conflict: '..conflict,'conflict' end
    end
    local entries={};local keys={};for _,e in ipairs(old) do if e.id~=id then entries[#entries+1]=e else keys[e.key]=true end end
    for _,k in ipairs(active) do keys[k]=true;baseline[k]=baseline[k] or command(id) end
    for k in pairs(keys) do if not newkey or not same(k,newkey) then entries[#entries+1]={id=id,key=k,cmd='ignore'} end end
    if newkey then entries[#entries+1]={id=id,key=newkey,cmd=command(id)} end
    return commit(original,old,entries,s)
end
function X.open_keybind(id,default,row)
    if protected[id] then toast('Core navigation bindings are protected');return end
    local function submit(key)
        local ok,err,kind=X.keybind_edit(id,default,key,false)
        if kind=='conflict' then X.keybind_pending={id=id,default=default,key=key,description=err};set_mode('keybind-conflict') else report(ok,err) end
    end
    if row then local value=X.keybind_value(id,default);if value=='—' or value:find(' / ',1,true) then value='' end;X.inline_begin(row,value,submit) else X.text_input('Shortcut (empty = unbind)','',submit,false) end
end
function X.keybind_conflict_rows()
    local p=X.keybind_pending;if not p then return {} end
    local description=X.ui_text(p.description)
    return {{title=X.language_text('取消','Cancel'),sub=description,fn=back},{title=X.language_text('上書き','Replace conflicting shortcut'),sub=p.key..' / '..description,fn=function() local ok,err=X.keybind_edit(p.id,p.default,p.key,p.description);X.keybind_pending=nil;back();report(ok,err) end}}
end
local original,entries=split(raw());if original then
    local originals=base_commands(original)
    for _,e in ipairs(entries) do
        baseline[e.key]=originals[e.key]
        if not baseline[e.key] then
            for _,b in ipairs(bindings()) do if same(b.key,e.key) and b.cmd~=e.cmd and b.cmd~='ignore' and not tostring(b.cmd):find('keyedit-',1,true) then baseline[e.key]=b.cmd end end
        end
        if not baseline[e.key] and e.cmd=='ignore' then
            for _,spec in ipairs(X.keybind_specs) do if spec[4]==e.id then for k in spec[3]:gmatch('[^ /]+') do if same(keynorm(k),e.key) then baseline[e.key]=command(e.id) end end end end
        end
    end
    -- mpv loaded these same commands from input.conf; wrappers are required only after live edits.
end
