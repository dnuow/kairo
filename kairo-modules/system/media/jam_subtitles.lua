-- Share decoded text cues, never subtitle paths or media-server addresses.
local banks,owner,identity,timer,pending={},nil,nil,nil,nil
local MAX_TIME=7*24*60*60*1000
local MAX_CUES,MAX_TEXT,ROLE_BYTES=24,2048,6144

local function clipped(value,limit)
    if type(value)~='string' then return '' end
    if #value<=limit then return value end
    local end_at=limit
    while end_at>0 and value:byte(end_at+1) and value:byte(end_at+1)>=128
        and value:byte(end_at+1)<192 do end_at=end_at-1 end
    return value:sub(1,end_at)
end

local function title(value,fallback)
    if type(value)~='string' or value=='' or value:find('[%c/\\?#]') then return fallback end
    return clipped(value,160)
end

local function language(value)
    return type(value)=='string' and #value<=32 and value:match('^[%w_%-]+$') and value or ''
end

local function selected(role)
    local name=role=='primary' and 'sid' or 'secondary-sid'
    local id=mp.get_property_number(name)
    if not id or id<=0 then return end
    for _,track in ipairs(X.track_list and X.track_list() or mp.get_property_native('track-list') or {}) do
        if track.type=='sub' and track.id==id then return track end
    end
end

-- Share only the selected ASS script. Keep font attachments, comments and
-- project metadata local. The ordinary cue feed remains available throughout.
local layout_limit=4*1024*1024
local curl=package.config:sub(1,1)=='\\' and 'curl.exe' or 'curl'
local function layout_text(raw)
    if type(raw)~='string' or #raw>layout_limit or raw:find('%z') then return end
    local lines,section,count={'[Script Info]'},'',0
    for line in raw:gsub('^\239\187\191',''):gmatch('[^\r\n]+') do
        -- Vector masks on anime signs can exceed 90 KiB in one event.
        -- Keep the script bound and the smaller metadata/style limit.
        local dialogue=section=='[events]' and line:match('^Dialogue:')
        if #line>(dialogue and 128*1024 or 32768) then return end
        if line:sub(1,1)=='[' then
            section=line:lower()
            if section=='[v4+ styles]' or section=='[v4 styles]' or section=='[events]' then
                lines[#lines+1]=line
            end
        elseif section=='[script info]' then
            local key=line:match('^([%a ]+):')
            if key and (key=='ScriptType' or key=='WrapStyle' or key=='ScaledBorderAndShadow'
                or key:match('^PlayRes[XY]$') or key:match('^LayoutRes[XY]$')) then lines[#lines+1]=line end
        elseif section=='[v4+ styles]' or section=='[v4 styles]' then
            if line:match('^Style:') or line:match('^Format:') then lines[#lines+1]=line end
        elseif section=='[events]' then
            if dialogue then count=count+1;lines[#lines+1]=line
            elseif line:match('^Format:') then lines[#lines+1]=line end
        end
    end
    if count>0 and count<=15000 then return table.concat(lines,'\n')..'\n' end
end

local function layout_job(args,callback)
    return mp.command_native_async({name='subprocess',args=args,playback_only=false,
        capture_stdout=true,capture_stderr=true,capture_size=layout_limit+1},function(ok,res)
        callback(ok and res and res.status==0 and res.stdout or nil)
    end)
end

local function transfer(r,role,id,callback,body,compressed)
    local args={curl,'--disable','--fail','--silent','--globoff','--max-time','15',
        '--max-filesize',tostring(layout_limit),'--header','X-Kairo-Subtitle: '..id}
    if compressed then args[#args+1]='--compressed' end
    local file
    if body then
        local win=package.config:sub(1,1)=='\\'
        local dir=os.getenv(win and 'TEMP' or 'TMPDIR') or (win and path('~~/') or '/tmp')
        file=utils.join_path(dir,'kairo-layout-'..utils.getpid()..'-'..role..'-'..math.random(100000000)..'.ass')
        if utils.file_info(file) then return end
        local f=io.open(file,'wb')
        if not f then return end
        local ok=f:write(body)
        if not f:close() or not ok then os.remove(file);return end
        args[#args+1]='--upload-file';args[#args+1]=file
    end
    args[#args+1]=r.url..'/layout/'..r.state.epoch..'/'..role
    return layout_job(args,function(raw)
        if file then os.remove(file) end
        callback(raw)
    end)
end

function X.jam_send_layouts(r,file,ffmpeg)
    if not file or not r.state.epoch or r.state.epoch=='' then return end
    local now=mp.get_time()
    r.caption_status=r.host_caption and 'Rendered by host' or nil
    for _,role in ipairs({'primary','secondary'}) do
        local bank=banks[role]
        if role=='primary' and bank and r.host_caption and (bank.sent or bank.extracting or bank.failed) then
            bank.sent=nil;bank.extracting=nil;bank.layout=nil;bank.tries=0;bank.attempts=0;bank.failed=nil
        end
        if role=='primary' and bank and not r.host_caption then r.caption_status='Text subtitles' end
        local track=bank and (role~='primary' or not r.host_caption) and selected(role)
        if track and track.id==bank.id and (track.codec=='ass' or track.codec=='ssa') then
            local source=track.external and track['external-filename'] or file
            local index=track.external and 0 or track['ff-index']
            if role=='primary' then
                r.caption_status=bank.sent and 'Original layout' or bank.failed and 'Text fallback' or 'Loading layout'
            end
            if not bank.extracting and now>=(bank.retry or 0) and type(index)=='number' and type(source)=='string'
                and not source:find('://',1,true) and not source:match('^[/\\][/\\]') then
                bank.extracting=true;bank.attempts=(bank.attempts or 0)+1
                local args={ffmpeg(),'-nostdin','-v','error','-protocol_whitelist','file','-i',source,
                    '-map','0:'..index,'-map_metadata','-1','-c:s','copy','-fs',tostring(layout_limit+1),'-f','ass','pipe:1'}
                bank.job=layout_job(args,function(raw)
                    bank.job=nil
                    if banks[role]~=bank then return end
                    bank.layout=layout_text(raw)
                    if not raw and bank.attempts<3 then
                        bank.extracting=false;bank.retry=mp.get_time()+2*bank.attempts
                    elseif not bank.layout then bank.failed=true end
                end)
            end
            if bank.layout and not bank.job and (bank.tries or 0)>=5 and now>=(bank.retry or 0)+45 then
                bank.tries=0
            end
            if bank.layout and not bank.job and now>=(bank.retry or 0) and (bank.tries or 0)<5 then
                bank.tries=(bank.tries or 0)+1
                bank.retry=now+math.min(15,2^(bank.tries-1))
                bank.failed=bank.tries>=3
                bank.job=transfer(r,role,track.id,function(reply)
                    bank.job=nil
                    if reply then bank.layout=nil;bank.sent=true end
                end,bank.layout)
            end
        end
    end
end

function X.watch_layout(s,role,track,offset)
    local r=s.room
    s.layouts=s.layouts or {}
    if not track or type(r.state.layouts)~='table' or r.state.layouts[role]~=track.id then
        s.layouts[role]=nil;return
    end
    local entry=s.layouts[role]
    if not entry or entry.id~=track.id or entry.item~=s.item then
        entry={id=track.id,item=s.item,tries=0};s.layouts[role]=entry
    end
    if entry.epoch~=r.state.epoch then
        entry.epoch=r.state.epoch;entry.tries=0;entry.retry=nil
    end
    if entry.tries>=5 and not entry.job and not entry.raw and mp.get_time()>=(entry.retry or 0)+45 then
        entry.tries=0
    end
    if not entry.raw and not entry.job and entry.tries<5 and mp.get_time()>=(entry.retry or 0) then
        entry.tries=entry.tries+1
        entry.job=transfer(r,role,track.id,function(raw)
            entry.job=nil;entry.retry=mp.get_time()+math.min(12,2^(entry.tries-1))
            entry.raw=layout_text(raw)
        end,nil,entry.tries%2==1)
    end
    if not entry.raw then return end
    -- Preserve relative animation timings, including signs already on screen
    -- when the host seeks. The player applies the source-to-stream offset.
    return entry.raw,offset/1000
end

local function clear()
    for _,bank in pairs(banks) do
        if bank.job then mp.abort_async_command(bank.job) end
    end
    banks={};owner=nil;identity=nil
    if timer then timer:kill();timer=nil end
    if pending then pending:kill();pending=nil end
end

function X.jam_layout_stop(r)
    if owner==r then clear() end
end

local function capture()
    local room=X.jam_room and X.jam_room()
    if not room or room.role~='host' or not room.watch then clear();return end
    local path=mp.get_property('path','')
    local file=path..'\n'..tostring(mp.get_property_number('playlist/'..mp.get_property_number('playlist-pos',-1)..'/id'))
    if owner~=room or identity~=file then banks={};owner=room;identity=file end
    local position=mp.get_property_number('time-pos',0)*1000
    for _,role in ipairs({'primary','secondary'}) do
        local prefix=role=='primary' and '' or 'secondary-'
        local track=selected(role)
        if not track then banks[role]=nil
        else
            local key=tostring(track.id)..'\n'..tostring(track['external-filename'])..'\n'..tostring(track.title)
            local bank=banks[role]
            if not bank or bank.key~=key then
                bank={key=key,id=track.id,title=title(track.title,role=='primary' and 'Subtitles' or 'Secondary subtitles'),
                    lang=language(track.lang),cues={}}
                banks[role]=bank
            end
            local delay=mp.get_property_number(prefix..'sub-delay',0)*1000
            local text=mp.get_property(prefix..'sub-text',''):gsub('\r\n','\n'):gsub('\r','\n')
                :gsub('[%z\1-\8\11\12\14-\31\127]','')
            text=clipped(text,MAX_TEXT)
            local start=mp.get_property_number(prefix..'sub-start')
            local finish=mp.get_property_number(prefix..'sub-end')
            if text~='' and start then
                start=math.floor(start*1000+.5)
                finish=finish and math.floor(finish*1000+.5) or math.floor(position-delay+1000)
                if start>=-300000 and finish>start and finish<=MAX_TIME+300000 then
                    local previous=bank.cues[#bank.cues]
                    if previous and previous.start==start and previous.text==text then previous['end']=finish
                    else bank.cues[#bank.cues+1]={start=start,['end']=finish,text=text} end
                end
            end
            local kept={}
            for _,cue in ipairs(bank.cues) do
                if cue['end']+delay>=position-30000 and cue.start+delay<=position+30000 then kept[#kept+1]=cue end
            end
            while #kept>MAX_CUES do table.remove(kept,1) end
            bank.cues=kept
        end
    end
end

local function changed()
    if pending or not owner then return end
    pending=mp.add_timeout(0,function() pending=nil;capture() end)
end

function X.jam_subtitle_snapshot(room)
    if not room or not room.watch or room.role~='host' then return end
    capture()
    if not timer then timer=mp.add_periodic_timer(.1,capture) end
    local result={epoch=tostring(room.epoch or 0)}
    local any=false
    for _,role in ipairs({'primary','secondary'}) do
        local bank=banks[role]
        if bank and (role~='primary' or not room.host_caption) then
            local cues,bytes={},0
            for i=#bank.cues,1,-1 do
                local cue=bank.cues[i]
                if bytes+#cue.text>ROLE_BYTES then break end
                table.insert(cues,1,{start=cue.start,['end']=cue['end'],text=cue.text})
                bytes=bytes+#cue.text
            end
            result[role]={id=bank.id,title=bank.title,lang=bank.lang,cues=cues}
            any=true
        end
    end
    return any and result or nil
end

for _,role in ipairs({'','secondary-'}) do
    for _,property in ipairs({'sub-text','sub-start','sub-end'}) do
        mp.observe_property(role..property,'native',changed)
    end
end
mp.register_event('start-file',clear)
mp.register_event('shutdown',clear)
