local current
local MAX_JSON=8*1024*1024

function X.watch_source_url(value)
    if type(value)~='string' then return end
    value=value:gsub('^ytdl://','')
    if #value>16384 or value:find('[%c%s]') then return end
    local authority=value:match('^https?://([^/?#]+)')
    if authority and not authority:find('@',1,true) then return value end
end

function X.watch_source_identity(value)
    if X.media_server_is_uri and X.media_server_is_uri(value) then return value end
    return X.watch_source_url(value)
end

local private_query={token=true,access_token=true,auth=true,authorization=true,password=true,
    signature=true,sig=true,policy=true,key=true,api_key=true,jwt=true,session=true,
    expires=true,hdnts=true,hdnea=true}

function X.watch_direct_url(value)
    local url=X.watch_source_url(value)
    if not url or #url>2048 or url:find('\\',1,true) then return end
    local domain,rest=url:match('^https://([A-Za-z0-9.-]+)([/?][^#]*)')
    if not domain then
        domain=url:match('^https://([A-Za-z0-9.-]+)$')
        if domain then rest='' else return end
    end
    domain=domain:lower()
    local tld=domain:match('%.([a-z][a-z0-9-]+)$')
    if not tld or not domain:match('^[a-z0-9]') or domain:find('..',1,true) or domain:find('.-',1,true)
        or domain:find('-.',1,true) or #domain>253 or domain:sub(-1)=='-'
        or tld=='localhost' or tld=='local' or tld=='internal' or tld=='lan' or tld=='home'
        or domain:sub(-10)=='.home.arpa' then return end
    local query=rest:match('%?(.*)$') or ''
    for pair in query:gmatch('[^&;]+') do
        local key=pair:match('^([^=]+)') or ''
        local name=key:lower():gsub('%%(%x%x)',function(hex) return string.char(tonumber(hex,16)) end)
        if private_query[name] or name:match('^x%-amz%-') or name:match('^x%-goog%-') then return end
    end
    return 'https://'..domain..rest,domain
end

local session_approvals={}
local approvals_file=path('~~/kairo-jam-sites.json')

-- Only validated Watch Together links carry a URL. Music Jams pass a host only.
local function popular_video(site,url)
    local route=url:sub(#site+9)
    local path=route:match('^[^?]*')
    if site=='youtube.com' or site=='www.youtube.com' or site=='m.youtube.com' or site=='music.youtube.com' then
        if path=='/watch' then return route:match('[?&]v=[%w_-]+')~=nil end
        return path:match('^/shorts/[%w_-]+$') or path:match('^/live/[%w_-]+$')
    elseif site=='youtu.be' then return path:match('^/[%w_-]+$')
    elseif site=='vimeo.com' or site=='www.vimeo.com' then return path:match('^/%d+$')
    elseif site=='player.vimeo.com' then return path:match('^/video/%d+$')
    elseif site=='clips.twitch.tv' then return path:match('^/[%w_-]+$')
    elseif site=='twitch.tv' or site=='www.twitch.tv' then
        return path:match('^/videos/%d+$') or path:match('^/[%w_]+/clip/[%w_-]+$')
    end
end

function X.watch_site_approved(site,link)
    if link then
        local valid,domain=X.watch_direct_url(link)
        if valid~=link or domain~=site then return false end
        local policy=prefs and prefs.watch_trust_sites
        if policy=='Trust all sites' or policy=='Popular video links' and popular_video(site,link) then return true end
    end
    return session_approvals[site] or read(approvals_file)[site]==true
end

function X.watch_approve_site(site)
    local _,domain=X.watch_direct_url('https://'..site)
    if domain~=site then return false end
    session_approvals[site]=true
    local saved=read(approvals_file)
    if saved[site] then return true end
    saved[site]=true
    return write(approvals_file,saved)
end

function X.watch_clear_site_approvals()
    read(approvals_file)
    if not write(approvals_file,{}) then
        toast(X.language_text('許可を保存できませんでした','Could not save site approvals'))
        return
    end
    session_approvals={}
    toast(X.language_text('共有サイトの許可をリセットしました','Shared site approvals cleared'))
end

function X.watch_source_title(url,value)
    local remote=X.media_server_metadata and X.media_server_metadata(url)
    if remote then return remote.title end
    url=X.watch_source_url(url)
    if not url then return value end
    if type(value)=='string' and value:match('%S') and not value:find('://',1,true)
        and not value:find('[%c]') and value~=url:match('/([^/]+)$')
        and value~=url:match('/([^/?#]+)[?#]') then return value end
    return url:match('^https?://([^/?#]+)') or 'Online video'
end

local function selected_tracks()
    local video,audio
    for _,track in ipairs(mp.get_property_native('track-list') or {}) do
        if track.selected and not track.image and not track.albumart then
            if track.type=='video' and not video then video=track
            elseif track.type=='audio' and not audio then audio=track end
            if video and audio then break end
        end
    end
    return video,audio
end

local function options(name)
    local value=mp.get_property_native('file-local-options/'..name)
    if value==nil then value=mp.get_property_native(name) end
    return value
end

local function live_info(info,hls_live)
    if info and (info.is_live==true or info.live_status=='is_live' or info.live_status=='is_upcoming') then return true end
    local value=tostring(gp('metadata/by-key/ytdl_is_live',gp('metadata/by-key/is_live',''))):lower()
    if value=='true' or value=='yes' or value=='1' then return true end
    if hls_live~=nil then return hls_live end
    return not gb('seekable',false)
end

function X.watch_source_capabilities()
    local live=live_info(current and current.info,current and current.hls_live)
    return not live and gb('seekable',false) and not gb('partially-seekable',false)
        and gn('duration',0)>0 and not (current and current.hls_pending),live
end

local function header_set(headers,name,value)
    if type(name)~='string' or not name:match("^[%w!#$%%&'*+.^_`|~-]+$") or #name>80
        or type(value)~='string' or #value>8192 or value:find('[%c]') then return false end
    headers[name:lower()]={name=name,value=value}
    return true
end

local function effective_headers(info,format)
    local headers={}
    local fields=not (info and info.kairo_media_server) and options('http-header-fields') or {}
    for _,field in ipairs(type(fields)=='table' and fields or {}) do
        local name,value
        if type(field)=='string' then name,value=field:match('^([^:]+):%s*(.*)$') end
        if not name then return end
        local key=name:lower()
        local sensitive=key=='cookie' or key=='authorization' or key=='proxy-authorization'
        local inherited=info and format and gb('option-info/http-header-fields/set-locally',false)
            and not gb('option-info/http-header-fields/set-from-commandline',false)
        if not (sensitive and inherited) and not header_set(headers,name,value) then return end
    end
    for _,pair in ipairs({{'User-Agent','user-agent'},{'Referer','referrer'}}) do
        local value=options(pair[2])
        if type(value)=='string' and value~='' and not header_set(headers,pair[1],value) then return end
    end
    for _,data in ipairs({info or {},format or {}}) do
        for name,value in pairs(type(data.http_headers)=='table' and data.http_headers or {}) do
            if not header_set(headers,name,value) then return end
        end
    end
    if gb('option-info/user-agent/set-from-commandline',false) then
        local value=options('user-agent')
        if type(value)=='string' and not header_set(headers,'User-Agent',value) then return end
    end
    local keys,result={},{}
    for key in pairs(headers) do keys[#keys+1]=key end
    table.sort(keys)
    if #keys>64 then return end
    for _,key in ipairs(keys) do
        local h=headers[key]
        result[#result+1]=h.name..': '..h.value..'\r\n'
    end
    local text=table.concat(result)
    if #text<=32768 then return text,headers end
end

local function cookie_host(url)
    return url:match('^https?://([^/?#:]+)')
end

local function cookie_matches(domain,url)
    local host=cookie_host(url)
    domain=type(domain)=='string' and domain:lower():gsub('^%.','')
    if not host or not domain or domain=='' then return false end
    host=host:lower()
    return host==domain or host:sub(-#domain-1)=='.'..domain
end

local function cookies_for(url,info,format)
    if info and info.kairo_media_server then return '' end
    local lines={}
    local function append(name,value,domain,cookie_path,secure,expires)
        if type(name)~='string' or not name:match("^[%w!#$%%&'*+.^_`|~-]+$")
            or type(value)~='string' or value:find('[%c;]') or #value>8192
            or not cookie_matches(domain,url) or (secure and not url:match('^https:'))
            or expires and expires>0 and expires<os.time() then return end
        cookie_path=type(cookie_path)=='string' and cookie_path or '/'
        if domain:find('[%c;]') or cookie_path:find('[%c;]') then return end
        lines[#lines+1]=name..'='..value..'; domain='..domain..'; path='..cookie_path..';'..(secure and ' secure;' or '')..'\n'
    end
    local raw=format and format.cookies or info and info.cookies
    if type(raw)=='string' and #raw<=65536 and not raw:find('[%c]') then
        local cookie
        local function finish()
            if cookie then append(cookie.name,cookie.value,cookie.domain,cookie.path,cookie.secure,tonumber(cookie.expires)) end
        end
        for part in raw:gmatch('[^;]+') do
            local name,value=part:match('^%s*([^=%s]+)%s*=%s*(.-)%s*$')
            if name then
                local key=name:lower()
                if cookie and (key=='domain' or key=='path' or key=='expires' or key=='max-age') then cookie[key]=value
                else finish();cookie={name=name,value=value,domain=cookie_host(url)} end
            elseif cookie and part:lower():match('^%s*secure%s*$') then cookie.secure=true end
        end
        finish()
    end
    local files={}
    if options('cookies')==true then files[#files+1]=options('cookies-file') end
    local raw_options=mp.get_property_native('ytdl-raw-options') or {}
    if type(raw_options.cookies)=='string' then files[#files+1]=raw_options.cookies end
    for _,file in ipairs(files) do
        local data
        if type(file)=='string' and file:sub(1,9)=='memory://' then data=file:sub(10)
        elseif type(file)=='string' and file~='' then
            local f=io.open(path(file),'rb')
            if f then data=f:read(1024*1024+1);f:close() end
        end
        if data and #data<=1024*1024 then
            for line in data:gmatch('[^\r\n]+') do
                line=line:gsub('^#HttpOnly_','')
                if line:sub(1,1)~='#' then
                    local domain,subdomains,cookie_path,secure,expires,name,value=line:match('^([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t([^\t]+)\t(.*)$')
                    if domain and (subdomains=='TRUE' or cookie_host(url)==domain) then
                        append(name,value,domain,cookie_path,secure=='TRUE',tonumber(expires))
                    end
                end
            end
        end
    end
    local text=table.concat(lines)
    if #text<=65536 then return text end
end

local function input(url,info,format)
    url=X.watch_source_url(url)
    if not url or info and info.has_drm or format and format.has_drm then return end
    local headers=effective_headers(info,format)
    local cookies=cookies_for(url,info,format)
    if not headers or not cookies then return end
    local proxy=options('http-proxy')
    if proxy=='' then proxy=nil end
    if proxy and (type(proxy)~='string' or #proxy>16384 or proxy:find('[%c%s]') or not proxy:match('^https?://')) then return end
    return {url=url,headers=headers,cookies=cookies,proxy=proxy,format_id=format and format.format_id}
end

local function split(value,separator)
    local result,start,i={},1,1
    while i<=#value do
        if value:sub(i,i)=='%' then
            local length,finish=value:match('^%%(%d+)%%()',i)
            length=tonumber(length)
            if length and finish+length-1<=#value then i=finish+length
            else i=i+1 end
        elseif value:sub(i,i)==separator then
            result[#result+1]=value:sub(start,i-1);i=i+1;start=i
        else i=i+1 end
    end
    result[#result+1]=value:sub(start)
    return result
end

local function unquote(value)
    local length,start=value:match('^%%(%d+)%%()')
    length=tonumber(length)
    if length and start+length-1==#value then return value:sub(start) end
    return value
end

local function edl_selection(target,kind,track)
    if not target:match('^edl://') or not track then return end
    local counts,stream,chosen={video=0,audio=0},{}
    for _,entry in ipairs(split(target:sub(7),';')) do
        local fields=split(entry,',')
        if fields[1]=='!new_stream' then stream={}
        elseif fields[1]=='!delay_open' then
            for _,field in ipairs(fields) do
                local media=field:match('^media_type=(%a+)$')
                if counts[media] then
                    counts[media]=counts[media]+1
                    if media==kind and counts[media]==track.id then chosen=stream end
                end
            end
        elseif fields[1] and fields[1]:sub(1,1)~='!' and fields[1]~='' then
            stream.url=unquote(fields[1])
        end
    end
    return chosen and chosen.url
end

local function formats(info)
    local result,seen={},{}
    local function add(value)
        if type(value)~='table' then return end
        if type(value.requested_formats)=='table' then for _,v in ipairs(value.requested_formats) do add(v) end end
        local key=type(value.url)=='string' and value.url..'\n'..tostring(value.format_id)
        if key then
            local entry=seen[key]
            if not entry then entry={};result[#result+1]=entry;seen[key]=entry end
            for name,data in pairs(value) do if entry[name]==nil then entry[name]=data end end
        end
    end
    for _,key in ipairs({'requested_formats','requested_downloads','formats'}) do
        for _,value in ipairs(type(info[key])=='table' and info[key] or {}) do add(value) end
    end
    add(info)
    return result
end

local function in_target(target,url)
    return type(url)=='string' and (target==url or target:find('%'..#url..'%'..url,1,true)~=nil)
end

local function format_url(format)
    local protocol=tostring(format.protocol or '')
    if type(format.fragments)=='table' and #format.fragments>0 and not protocol:match('^m3u8') then return end
    return X.watch_source_url(format.url)
end

local function choose_format(info,target,kind,track,wanted,refresh)
    local opened=edl_selection(target,kind,track)
    local choices={}
    for _,format in ipairs(formats(info)) do
        local codec=format[kind=='video' and 'vcodec' or 'acodec']
        local url=format_url(format)
        if url and codec~='none' and (wanted and format.format_id==wanted
            or refresh and not wanted and codec~=nil
            or not wanted and (opened and opened==url or not opened and in_target(target,url))) then
            choices[#choices+1]=format
        end
    end
    if #choices==1 then return choices[1] end
    local matches={}
    for _,format in ipairs(choices) do
        local title=format.format or format.format_note
        if track and title and track.title and (track.title==title or track.title:sub(1,#title+7)==title..' muxed-') then
            matches[#matches+1]=format
        end
    end
    if #matches==1 then return matches[1] end
    if opened and #choices>0 then return choices[1] end
    if refresh and not wanted then
        local requested=info.requested_formats or info.requested_downloads or {info}
        local preferred={}
        for _,format in ipairs(formats({requested_formats=requested})) do
            if format[kind=='video' and 'vcodec' or 'acodec']~='none' and format_url(format) then
                preferred[#preferred+1]=format
            end
        end
        if #preferred==1 then return preferred[1] end
    end
end

local function belongs(info,original,target)
    if not info then return false end
    if X.watch_source_url(info.webpage_url)==original or X.watch_source_url(info.original_url)==original then return true end
    for _,format in ipairs(formats(info)) do
        if in_target(target,format.url) or in_target(target,format.manifest_url) then return true end
    end
    return false
end

local function descriptor(record,info,refresh)
    if info and (info.has_drm or info._type=='playlist' or info.entries) then return end
    local target=record.refreshed and record.refreshed.url or record.stream
    if record.refreshed then info={title=record.refreshed.title,http_headers=record.refreshed.headers,kairo_media_server=true} end
    local video,audio=record.video,record.audio
    if not video and not (record.server and audio) and not record.audio_only then return end
    local source={original=record.original,identity=record,info_id=info and info.id}
    if info and (target:match('^edl://') or refresh) then
        local previous=refresh and record.source
        local vf
        if not record.audio_only then
            vf=choose_format(info,target,'video',video,previous and previous.video.format_id,refresh)
            if not vf then return end
            source.video=input(vf.url,info,vf)
        end
        if audio and not audio.external then
            local af=choose_format(info,target,'audio',audio,previous and previous.audio and previous.audio.format_id,refresh)
            if not af and vf and vf.acodec and vf.acodec~='none' then af=vf end
            if not af then return end
            source.audio=input(af.url,info,af)
        end
    elseif X.watch_source_url(target) then
        local format
        if info then
            for _,f in ipairs(formats(info)) do if f.url==target then format=f;break end end
        end
        if not record.audio_only then
            source.video=input(target,info,format)
            source.video_index=video and video['ff-index']
        end
        source.direct_mapping=true
        if audio and not audio.external then
            source.audio=input(target,info,format)
            source.audio_index=audio['ff-index']
        end
    end
    if audio and audio.external then
        local url=audio['external-filename']
        if record.server then
            local registered=record.external_audio
            if not registered then return end
            source.audio=input(registered.url,{kairo_media_server=true,http_headers=registered.headers})
        else
            local format
            if info then for _,f in ipairs(formats(info)) do if f.url==url then format=f;break end end end
            source.audio=input(url,format and info or {},format or {})
        end
    end
    if (not source.video and not record.audio_only) or (audio and not source.audio) then return end
    local previous=record.source
    local primary=source.video or source.audio
    local previous_primary=previous and (previous.video or previous.audio)
    if refresh and previous and previous.direct_mapping and previous_primary.format_id==primary.format_id
        and (not source.audio or audio.external or source.audio.url==primary.url) then
        source.direct_mapping=true
        source.video_index=previous.video_index
        if source.audio and source.audio.url==primary.url and not audio.external then
            source.audio_index=previous.audio_index
        end
    end
    source.live=live_info(info,record.hls_live)
    source.can_seek=not source.live and gb('seekable',false) and not gb('partially-seekable',false) and gn('duration',0)>0
    source.title=X.watch_source_title(record.original,info and info.title or gp('media-title',''))
    return source
end

local function needs_hls_check(record,source)
    if record.hls_checked or not source then return false end
    local info=record.info
    if info and (type(info.is_live)=='boolean' or info.live_status=='is_live' or info.live_status=='is_upcoming'
        or info.live_status=='not_live' or info.live_status=='was_live') then return false end
    local primary=source.video or source.audio
    local target=primary.url:match('^[^?#]+') or ''
    return target:lower():match('%.m3u8$')~=nil or gp('file-format',''):lower():find('hls',1,true)~=nil
end

local function cancel(record)
    if not record then return end
    record.request=nil
    if record.timeout then record.timeout:kill();record.timeout=nil end
    if record.job then mp.abort_async_command(record.job);record.job=nil end
end

function X.watch_source_cancel()
    local record=current;current=nil;cancel(record)
end

local function source_record(p)
    local original=X.watch_source_identity(p)
    if not original then return end
    local stream=gp('stream-open-filename','')
    if #stream>MAX_JSON then return end
    local id=mp.get_property_number('playlist/'..gn('playlist-pos',-1)..'/id')
    local video,audio=selected_tracks()
    local selection=tostring(video and video.id)..'/'..tostring(audio and audio.id)
        ..'/'..tostring(video and video.title)..'/'..tostring(audio and audio.title)
        ..'/'..tostring(audio and audio['external-filename'])
    local hook=mp.get_property_native('user-data/mpv/ytdl/json-subprocess-result')
    local json=type(hook)=='table' and hook.status==0 and type(hook.stdout)=='string'
        and #hook.stdout<=MAX_JSON and hook.stdout or nil
    if current and current.original==original and current.id==id and current.stream==stream
        and current.selection==selection and current.json==json then return current end
    X.watch_source_cancel()
    local info=json and utils.parse_json(json)
    if type(info)~='table' then info=nil end
    if info and not belongs(info,original,stream) then info=nil end
    local active=X.media_server_active and X.media_server_active(original)
    if active then info={title=active.source.title,http_headers=active.source.headers,kairo_media_server=true} end
    local server=X.media_server_is_uri and X.media_server_is_uri(original)
    current={original=original,id=id,stream=stream,selection=selection,video=video,audio=audio,json=json,info=info,
        audio_only=not video and audio~=nil and not server,server=server}
    local source=descriptor(current,info)
    if needs_hls_check(current,source) then current.probe_source=source;current.hls_pending=true
    else current.source=source end
    return current
end

local function source_result(record)
    if record and record.source then
        record.source.can_seek,record.source.live=X.watch_source_capabilities()
        return record.source,record
    end
    return nil,record
end

function X.watch_source_get(p)
    return source_result(source_record(p))
end

-- Use the extractor's webpage URL. The resolved stream URL and any request
-- credentials stay on the host, even for sites with separate audio and video.
local function direct_source(record,audio)
    local info=record and record.info
    local track=record and (audio and record.audio or not audio and record.video)
    if not info or record.server or not track or track.external or info.has_drm or info.entries
        or (info.availability and info.availability~='public') then return end
    local extractor=info.extractor_key or info.extractor
    if type(extractor)~='string' or extractor=='' or extractor:lower()=='generic' then return end
    if not X.watch_source_capabilities() then return end
    return X.watch_direct_url(info.webpage_url)
end

function X.watch_direct_source(p,audio,with_fallback)
    local allowed=X.watch_direct_url(p)
    if not allowed and not with_fallback then return end
    local record=source_record(p)
    if not record and not allowed then return end
    local direct,site
    if allowed then direct,site=direct_source(record,audio) end
    if not with_fallback then return direct,site end
    if direct then return direct end
    -- One stack-local source decision: the host fallback uses the same
    -- just-read playback/source snapshot, even when no stream is usable.
    local source,identity=source_result(record)
    return nil,source,identity,true
end

function X.watch_resolver_path()
    local executable=mp.get_property_native('user-data/mpv/ytdl/path')
    if type(executable)=='string' and executable~='' and not executable:find('%c') then return executable end
    local opts=mp.get_property_native('script-opts') or {}
    local configured=opts['ytdl_hook-ytdl_path']
    if type(configured)=='string' and configured~='' then return configured:match('^[^;]+') end
    local name=package.config:sub(1,1)=='\\' and 'yt-dlp.exe' or 'yt-dlp'
    local runtime=read(path('~~/kairo-runtime.json'))
    local dir=type(runtime)=='table' and type(runtime.mpv)=='string' and X.dirname(runtime.mpv)
    if dir and utils.file_info(utils.join_path(dir,name)) then return utils.join_path(dir,name) end
    if utils.file_info(path('~~/'..name)) then return path('~~/'..name) end
    return name
end

local function source_request(record,start,callback)
    local token={}
    record.request=token
    local completed=false
    local function finish(result,err)
        completed=true
        if current~=record or record.request~=token then return end
        record.request=nil;record.job=nil
        if record.timeout then record.timeout:kill();record.timeout=nil end
        callback(result,err)
    end
    local job=start(finish)
    if completed then return end
    record.job=job
    record.timeout=mp.add_timeout(25,function()
        if current~=record or record.request~=token then return end
        if record.job then mp.abort_async_command(record.job) end
        finish(nil,'The media server did not respond in time.')
    end)
end

local function finish_source(record,source,callback)
    if not source then callback(nil,'unsupported');return end
    if not needs_hls_check(record,source) then
        record.source=source;record.probe_source=nil;record.hls_pending=nil
        callback(source);return
    end
    record.hls_pending=true
    local headers={}
    local primary=source.video or source.audio
    for line in primary.headers:gmatch('[^\r\n]+') do
        local name,value=line:match('^([^:]+):%s*(.*)$')
        if name then headers[name]=value end
    end
    local cookies={}
    for line in primary.cookies:gmatch('[^\n]+') do cookies[#cookies+1]=line:match('^[^;]+') end
    if #cookies>0 then
        local key='Cookie'
        for name in pairs(headers) do if name:lower()=='cookie' then key=name;break end end
        headers[key]=(headers[key] and headers[key]..'; ' or '')..table.concat(cookies,'; ')
    end
    source_request(record,function(done)
        return X.media_server_request({action='inspect-media',url=primary.url,headers=headers},done)
    end,function(result,err)
        if not result then callback(nil,err);return end
        if result.is_hls and type(result.is_live)~='boolean' then callback(nil,'unsupported');return end
        record.hls_checked=true;record.hls_live=nil
        if result.is_hls then record.hls_live=result.is_live end
        record.probe_source=nil;record.hls_pending=nil
        source.live=live_info(record.info,record.hls_live)
        source.can_seek=not source.live and gb('seekable',false) and not gb('partially-seekable',false) and gn('duration',0)>0
        record.source=source
        callback(source)
    end)
end

local function server_source(record,callback)
    local audio=record.audio
    if not audio or not audio.external or record.external_audio then
        finish_source(record,descriptor(record,nil),callback);return
    end
    local url=X.watch_source_url(audio['external-filename'])
    if not url then callback(nil,'unsupported');return end
    source_request(record,function(done)
        return X.media_server_proxy_input(record.original,url,done)
    end,function(result,err)
        if not result then callback(nil,err);return end
        record.external_audio=result
        finish_source(record,descriptor(record,nil),callback)
    end)
end

function X.watch_source_refresh(p,callback)
    local record=source_record(p)
    if not record or record.info and record.info.has_drm then callback(nil,'unsupported');return end
    if record.job or record.request then callback(nil,'busy');return end
    if record.server then
        source_request(record,function(done) return X.media_server_resolve(p,done) end,function(result,err)
            if not result then callback(nil,err);return end
            record.refreshed=result
            server_source(record,callback)
        end)
        return
    end
    if record.probe_source then finish_source(record,record.probe_source,callback);return end
    if not record.info and X.watch_source_url(record.stream) then
        finish_source(record,descriptor(record,nil),callback);return
    end
    local args={X.watch_resolver_path(),'--ignore-config','--no-cache-dir','--no-playlist','--simulate',
        '--dump-single-json','--no-warnings','--socket-timeout','10','--retries','1','--extractor-retries','1'}
    local ids={}
    local source=record.source
    for _,entry in ipairs(source and {source.video or source.audio,source.audio} or {}) do
        local id=entry and entry.format_id
        if type(id)=='string' and id:match('^[%w_.%-]+$') and (#ids==0 or ids[1]~=id) then ids[#ids+1]=id end
    end
    local selector=#ids>0 and table.concat(ids,'+') or gp('ytdl-format','')
    if selector=='' or selector=='ytdl' then selector=record.audio_only and 'bestaudio/best' or 'bestvideo*+bestaudio/best' end
    args[#args+1]='--format';args[#args+1]=selector
    local _,headers=effective_headers()
    for _,header in pairs(headers or {}) do
        local sensitive=header.name:lower()=='cookie' or header.name:lower()=='authorization'
        local inherited=record.info and gb('option-info/http-header-fields/set-locally',false)
            and not gb('option-info/http-header-fields/set-from-commandline',false)
        if not (sensitive and inherited) then
            args[#args+1]='--add-header';args[#args+1]=header.name..': '..header.value
        end
    end
    local cookies=cookies_for(record.original,nil,nil)
    local cookie_values={}
    for line in (cookies or ''):gmatch('[^\n]+') do cookie_values[#cookie_values+1]=line:match('^[^;]+') end
    if #cookie_values>0 then
        args[#args+1]='--add-header';args[#args+1]='Cookie: '..table.concat(cookie_values,'; ')
    end
    local raw=mp.get_property_native('ytdl-raw-options') or {}
    for _,key in ipairs({'username','password','video-password','proxy','geo-verification-proxy','extractor-args'}) do
        local value=raw[key]
        if type(value)=='string' and #value<=8192 and not value:find('%c') then
            args[#args+1]='--'..key;args[#args+1]=value
        end
    end
    args[#args+1]='--';args[#args+1]=record.original
    local job
    job=mp.command_native_async({name='subprocess',args=args,playback_only=false,
        capture_stdout=true,capture_stderr=true,capture_size=MAX_JSON},function(ok,result)
        if current~=record or record.job~=job then return end
        record.job=nil
        if record.timeout then record.timeout:kill();record.timeout=nil end
        local info=ok and result and result.status==0 and type(result.stdout)=='string'
            and #result.stdout<=MAX_JSON and utils.parse_json(result.stdout)
        local source
        if type(info)=='table' and (not record.info or not record.info.id or info.id==record.info.id) then
            source=descriptor(record,info,true)
        end
        if source then record.info=info;finish_source(record,source,callback)
        else callback(nil) end
    end)
    record.job=job
    record.timeout=mp.add_timeout(25,function()
        if current~=record or record.job~=job then return end
        record.job=nil;record.timeout=nil;mp.abort_async_command(job);callback(nil)
    end)
end

mp.register_event('start-file',X.watch_source_cancel)
mp.register_event('shutdown',X.watch_source_cancel)
