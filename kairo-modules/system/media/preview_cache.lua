X.cache_index=read(path('~~/kairo-cache-index.json'))
if type(X.cache_index)=='table' and next(X.cache_index) and X.cache_size==nil then
    local total=0
    for _,entry in pairs(X.cache_index) do
        if type(entry)=='table' then total=total+(tonumber(entry.size) or 0) end
    end
    X.cache_size=total
end
local hex_to_byte={}
for b=0,255 do hex_to_byte[string.format('%02x',b)]=string.char(b) end
X.preview_seeks=read(path('~~/kairo-preview-seeks.json'))
if type(X.preview_seeks)~='table' then X.preview_seeks={} end
X.thumb_serial=0
-- Only skip embedded extraction on a current, conclusive local scan.
local function no_embedded(item,info)
    if item.stream_art_key or item.still_image or item.server_art or not info or not info.size or not info.mtime then return false end
    local tags=X.library and X.library.media and X.library.media[X.key(item.path)]
    if not tags or tags.has_art~=false then return false end
    local signature=table.concat({info.size,info.mtime,''},':')
    return tags.fingerprint==signature..'flac-v1' or tags.fingerprint==signature..'demux-v1'
end
function X.thumb_path(item)
    if item.server_art then
        local token='server-cover:'..tostring(item.server_art.source)..':'..tostring(item.server_art.address or '')..':'..tostring(item.server_art.cover)..':'..tostring(item.preview_shape)
        if X.thumb_paths[token] then return X.thumb_paths[token] end
        local p=utils.join_path(X.cache_dir,'thumb-'..X.hash(token)..'.bgra')
        local slot=X.thumb_paths.slot or 1
        if X.thumb_paths[slot] then X.thumb_paths[X.thumb_paths[slot]]=nil end
        X.thumb_paths[slot]=token;X.thumb_paths.slot=slot%2048+1
        X.thumb_paths[token]=p;return p
    end
    local artwork=not item.stream_art_key and X.cover_source and X.cover_source(item)
    local music=item.preview_shape=='music-cover'
    local media=music and item.path or artwork or item.path
    local info=item.album_info or X.cached_info(media)
    local shared=music and artwork and no_embedded(item,info)
    if shared then media=artwork;info=X.cached_info(media) end
    local nw,nh=X.thumb_dims(item);local version=item.preview_shape=='music-cover' and 'cover5-320x320' or nw==160 and nh==90 and 'fit2' or 'fit4-'..nw..'x'..nh
    local position=music and 0 or item.preview_time or prefs.thumbnail_position
    if not artwork and not music and item.art_key and item.art_key:match('^album:') then
        version=version..'-album-art';position=0
    elseif item.library_preview and not artwork and not music and item.preview_time==nil then
        version=version..'-library-seek-v2';position=X.library_frame_percent(item)
    end
    local token=table.concat({version,media,tostring(info and info.size or ''),tostring(info and info.mtime or ''),tostring(position)},':')
    if shared then token='folder:'..token
    elseif music and artwork then local artwork_info=X.cached_info(artwork);token=token..':'..artwork..':'..tostring(artwork_info and artwork_info.size or '')..':'..tostring(artwork_info and artwork_info.mtime or '') end
    if X.thumb_paths[token] then return X.thumb_paths[token] end
    local prefix=item.stream_art_key and ('stream-thumb-'..item.stream_art_key..'-') or 'thumb-'
    local p=utils.join_path(X.cache_dir,prefix..X.hash(token)..'.bgra')
    local slot=X.thumb_paths.slot or 1
    if X.thumb_paths[slot] then X.thumb_paths[X.thumb_paths[slot]]=nil end
    X.thumb_paths[slot]=token;X.thumb_paths.slot=slot%2048+1
    X.thumb_paths[token]=p;return p
end
function X.cache_touch(p,w,h,bytes)
    local key=X.basename(p);local now=os.time();local size=bytes or (w or 160)*(h or 90)*4;local previous=X.cache_index[key]
    if previous and previous.size==size and now-(tonumber(previous.access) or 0)<120 then return end
    if X.cache_size then X.cache_size=X.cache_size+size-(tonumber(previous and previous.size) or 0) end
    X.cache_index[key]={access=now,size=size};X.cache_index_dirty=true
end
local function stream_cache_key(name)
    return name:match('^stream%-art%-(%x+)%.jpg$') or name:match('^stream%-thumb%-(%x+)%-%x+%.bgra$')
end
function X.cache_measure()
    local files,total={},0
    for _,name in ipairs(utils.readdir(X.cache_dir,'files') or {}) do if name:match('^thumb%-%x+%.bgra$') or stream_cache_key(name) or name:match('^cd%-cover%-%x+%.jpg$') or name:match('^cd%-cover%-%x+%.jpg%.%d+%.part$') or name:match('^web%-cover%-%x+%.jpg$') or name:match('^stream%-art%-%x+%.jpg%.%d+%.part$') then
        local full=utils.join_path(X.cache_dir,name);local info=utils.file_info(full)
        if info then
            local index=X.cache_index[name] or {}
            total=total+(info.size or 0)
            files[#files+1]={name=name,path=full,size=info.size or 0,access=tonumber(index.access) or info.mtime or 0}
        end
    end end
    return total,files
end
function X.cache_prune(force)
    if not force and (X.settings_search_edit or X.palette_drag or X.drag or X.control_drag or X.eq_drag or X.resize_until) then return end
    local now=mp.get_time()
    if not force and now-(X.last_cache_check or -100)<60 then return end
    local limit=clamp(tonumber(prefs.cache_limit_mb) or 500,16,4096)*1024*1024
    if not force and X.cache_size and X.cache_size<=limit and now-(X.last_cache_check or -100)<1800 then
        if X.cache_index_dirty and now-(X.last_index_flush or 0)>=180 then
            X.last_index_flush=now
            X.cache_index_dirty=not write(path('~~/kairo-cache-index.json'),X.cache_index)
        end
        return
    end
    X.last_cache_check=now
    local size,files=X.cache_measure()
    local days=clamp(tonumber(prefs.cache_max_days) or 90,0,365)
    local online_keys=X.online_art_keys and X.online_art_keys()
    if online_keys and X.thumb_job and X.thumb_job.item.stream_art_key and not online_keys[X.thumb_job.item.stream_art_key] then
        X.abort_thumbnail()
    end
    local protected={}
    for _,t in ipairs(X.thumbs) do
        protected[t.path]=true
        if t.item.stream_art_key or t.item.still_image then protected[t.item.path]=true end
    end
    if X.thumb_job then protected[X.thumb_job.path]=true end
    if size>limit then table.sort(files,function(a,b) return a.access<b.access end) end
    local kept={}
    for _,f in ipairs(files) do
        local key=stream_cache_key(f.name)
        local orphaned=key and online_keys and not online_keys[key]
        local expired=not key and days>0 and os.time()-f.access>days*86400
        local partial=f.name:match('^stream%-art%-%x+%.jpg%.%d+%.part$') or f.name:match('^cd%-cover%-%x+%.jpg%.%d+%.part$')
        local obsolete=f.name:match('^web%-cover%-%x+%.jpg$') or partial and os.time()-f.access>3600
        if orphaned then
            for id,overlay_key in pairs(X.shown) do
                if overlay_key:sub(1,#f.path+1)==f.path..':' then mp.commandv('overlay-remove',tostring(id));X.shown[id]=nil end
            end
        end
        if orphaned or obsolete or not partial and not protected[f.path] and (expired or size>limit) then
            if os.remove(f.path) then size=size-f.size;X.cache_index[f.name]=nil;X.thumb_state[f.path]=nil;X.info_cache[f.path]=nil else kept[f.name]=true end
        else kept[f.name]=true end
    end
    for name in pairs(X.cache_index) do if not kept[name] then X.cache_index[name]=nil end end
    X.cache_size=size;X.last_index_flush=now
    X.cache_index_dirty=not write(path('~~/kairo-cache-index.json'),X.cache_index)
    dirty=true
end
function X.abort_thumbnail()
    local job=X.thumb_job;if not job then return end
    X.thumb_job=nil;X.busy=false;job.canceled=true
    if job.id then pcall(job.server_request and X.cancel_server_request or mp.abort_async_command,job.id) end
    os.remove(job.temp..'.tmp')
    if job.input then os.remove(job.input) end
    if job.resume_batch then job.resume_batch() end
end
-- UI, Discord and Jam requests share one retry budget per cover.
function X.cover_ready_to_retry(p)
    local deadline=X.cover_retry and X.cover_retry[p]
    return type(deadline)=='number' and mp.get_time()>=deadline
end

function X.make_thumb(item,p)
    if not X.busy and X.failed[p] and item.preview_shape=='music-cover' and X.cover_ready_to_retry(p) then
        X.failed[p]=nil;X.cover_retry[p]=true
    end
    if X.busy or X.failed[p] then return end
    X.thumb_serial=X.thumb_serial+1
    local nw,nh=X.thumb_dims(item)
    local job={path=p,item=item,temp=p..'.work'..X.thumb_serial}
    X.thumb_job=job;X.busy=true
    local function mark_failed(fp)
        X.failed_count=(X.failed_count or 0)+1;if X.failed_count>512 then X.failed={};X.failed_count=1 end
        X.failed[fp]=true
    end
    local function done(ok,res)
        if job.input then os.remove(job.input) end
        if job.canceled or X.thumb_job~=job then os.remove(job.temp..'.tmp');return end
        X.thumb_job=nil;X.busy=false
        if ok and res and res.status==0 and X.thumb_ok(job.temp..'.tmp',nw,nh) then
            os.remove(p);X.thumb_state[p]=os.rename(job.temp..'.tmp',p) and true or false
            if X.thumb_state[p] then
                if X.cover_retry then X.cover_retry[p]=nil end
                X.info_cache[p]=nil;X.cache_touch(p,nw,nh);X.cache_prune() else mark_failed(p) end
        else mark_failed(p);os.remove(job.temp..'.tmp');if item.preview_shape=='music-cover' then X.cover_retry=X.cover_retry or {};if not X.cover_retry[p] then X.cover_retry[p]=mp.get_time()+30 end end end
        dirty=true;if X.wake then X.wake('background') end
        if job.resume_batch then job.resume_batch() end
    end
    if item.server_art then
        local art=item.server_art
        job.server_request=true
        job.id=X.media_server_request({action='artwork',source_id=art.source,cover_id=art.cover},function(result)
            job.server_request=nil
            if job.canceled or X.thumb_job~=job then return end
            local hex=result and result.cover
            if type(hex)~='string' or #hex>2097152 or #hex%2~=0 or not hex:match('^%x+$')
                or not ({jpg=true,png=true,webp=true})[result.extension] then return done(false) end
            job.input=job.temp..'.'..result.extension
            local file=io.open(job.input,'wb')
            if not file then return done(false) end
            local written=file:write((hex:lower():gsub('%x%x',hex_to_byte)))
            local closed=file:close()
            if not written or not closed then return done(false) end
            X.thumbnail_process({path=job.input,still_image=true,preview_shape=item.preview_shape,server_cover=true},
                job.temp,done,job)
        end)
        return
    end
    local cover=X.cover_source(item)
    local album=item.art_key and item.art_key:match('^album:')
    local function bad_frame(file)
        local f=io.open(file,'rb');if not f then return false end
        local count,dark,bright=0,0,0
        local min_l,max_l=255,0
        for yy=2,8 do
            local y=math.floor(nh*yy/10)
            local row=f:seek('set',y*nw*4) and f:read(nw*4) or ''
            for xx=2,8 do
                local offset=math.floor(nw*xx/10)*4
                local b,g,r=row:byte(offset+1,offset+3)
                if r then
                    count=count+1
                    local peak=math.max(r,g,b)
                    local lum=math.floor(.299*r+.587*g+.114*b)
                    if peak<=22 then dark=dark+1 end
                    if lum>=246 then bright=bright+1 end
                    if lum<min_l then min_l=lum end
                    if lum>max_l then max_l=lum end
                end
            end
        end
        f:close()
        if count==0 then return false end
        if dark/count>.86 then return true end
        if bright/count>.92 then return true end
        if (max_l-min_l)<=8 then return true end
        return false
    end
    local offsets={23,43,13}
    local function try_video_candidate(attempt,best_temp,best_ok,best_res)
        if job.canceled or X.thumb_job~=job then
            if best_temp then os.remove(best_temp..'.tmp') end
            return done(false,nil)
        end
        if attempt>#offsets then
            if best_temp then job.temp=best_temp;return done(best_ok,best_res) end
            return done(false,nil)
        end
        local base_pct=X.library_frame_percent(item)
        local retry={};for k,v in pairs(item) do retry[k]=v end
        retry.library_percent=18+(base_pct-18+offsets[attempt])%65
        local cand=p..'.work'..X.thumb_serial..'.c'..attempt
        job.temp=cand
        job.id=X.thumbnail_process(retry,cand,function(ok2,res2)
            if job.canceled or X.thumb_job~=job then
                os.remove(cand..'.tmp');if best_temp then os.remove(best_temp..'.tmp') end
                return done(ok2,res2)
            end
            if ok2 and res2 and res2.status==0 and X.thumb_ok(cand..'.tmp',nw,nh) then
                if not bad_frame(cand..'.tmp') then
                    if best_temp then os.remove(best_temp..'.tmp') end
                    job.temp=cand;return done(ok2,res2)
                elseif not best_temp then
                    return try_video_candidate(attempt+1,cand,ok2,res2)
                end
            end
            os.remove(cand..'.tmp')
            return try_video_candidate(attempt+1,best_temp,best_ok,best_res)
        end,job)
    end
    local function finish_video(ok,res)
        if job.canceled or X.thumb_job~=job then return done(ok,res) end
        if item.library_preview and item.preview_time==nil and not album and ok and res and res.status==0 and X.thumb_ok(job.temp..'.tmp',nw,nh) and bad_frame(job.temp..'.tmp') then
            return try_video_candidate(1,job.temp,ok,res)
        end
        done(ok,res)
    end
    local function folder_fallback()
        if job.canceled or X.thumb_job~=job then return done(false,nil) end
        if not cover then return done(false,nil) end
        os.remove(job.temp..'.tmp')
        job.id=X.thumbnail_process({path=cover,still_image=true,preview_shape=item.preview_shape},job.temp,function(ok,res)
            if job.canceled or X.thumb_job~=job or not album or
                ok and res and res.status==0 and X.thumb_ok(job.temp..'.tmp',nw,nh) then
                return done(ok,res)
            end
            os.remove(job.temp..'.tmp')
            job.id=X.thumbnail_process(item,job.temp,done,job)
        end,job)
    end
    if (item.preview_shape=='music-cover' or album) and no_embedded(item,X.cached_info(item.path)) then
        if not cover then return done(false) end
        job.id=X.thumbnail_process({path=cover,still_image=true,preview_shape=item.preview_shape},job.temp,done,job)
    elseif item.preview_shape=='music-cover' then
        job.id=X.thumbnail_process(item,job.temp,function(ok,res) if job.canceled or X.thumb_job~=job then return done(ok,res) end;if ok and res and res.status==0 and X.thumb_ok(job.temp..'.tmp',nw,nh) then return done(ok,res) end;folder_fallback() end,job)
    elseif cover then folder_fallback()
    else job.id=X.thumbnail_process(item,job.temp,finish_video,job) end
end
-- The core uploads bitmaps independently of the Lua renderer. Keep at most
-- one upload outstanding per slot and let the next render choose its latest row.
local unpack_args=table.unpack or unpack
local uploads={}
local desired={}
local function upload_library_bitmap(id,key,args)
    if uploads[id] then return end
    local source=args[5]..":"
    uploads[id]=key
    X.shown[id]=key
    mp.command_native_async(args,function(ok)
        uploads[id]=nil
        -- A newer position for this bitmap is already wanted. Keep the
        -- completed upload visible until overlay-add replaces it in place.
        if ok and X.shown[id]==key and desired[id] and desired[id]~=key
            and desired[id]:sub(1,#source)==source then
            dirty=true;if X.wake then X.wake('background') end
            return
        end
        if not ok or X.shown[id]~=key or desired[id]~=key then
            if not X.shown[id] or X.shown[id]==key then
                mp.commandv('overlay-remove',tostring(id))
                X.shown[id]=nil
            end
            if ok or desired[id]~=key then dirty=true;if X.wake then X.wake('background') end end
        end
    end)
end
local function submit(wanted,id,key,file,off,x,y,dw,dh,nw,nh,stride)
    if X.canvas_picture and X.canvas_picture(id,key,file,off,x,y,dw,dh,nw,nh,stride) then
        -- Icons follow thumbnails on the same native canvas, including clipped pieces.
        X.canvas_thumb_slots=X.canvas_thumb_slots or {}
        X.canvas_thumb_slots[id]=true
        return
    end
    wanted[id]=key
    if X.shown[id]==key then return end
    local args={'overlay-add',tostring(id),tostring(x),tostring(y),file,tostring(off),'bgra',tostring(nw),tostring(nh),tostring(stride or nw*4),tostring(dw),tostring(dh)}
    if mode=='library' or uploads[id] then upload_library_bitmap(id,key,args)
    else
        local ok,ret=pcall(mp.commandv,unpack_args(args))
        if ok and ret then X.shown[id]=key else wanted[id]=nil end
    end
end
-- One silent clip per hover. Keep the still in the normal cache and
-- read frames by offset, so no decoded video buffers live on the Lua heap.
local hover,hover_serial=nil,0
local hover_seconds,hover_fps=15,12
-- Most recently used first. Three full 256x144 clips occupy at most 76 MiB.
local clips={}
local function discard_clip(c)
    if c.discarded then return end
    c.discarded=true
    for i,v in ipairs(clips) do if v==c then table.remove(clips,i);break end end
    if c.expiry then c.expiry:kill() end
    if c.deadline then c.deadline:kill() end
    if c.request then mp.abort_async_command(c.request);c.request=nil end
    c.frames=0
    os.remove(c.file)
end
local function release_clip(job)
    local c=job.clip
    job.clip=nil;job.offset=nil
    if c and not c.discarded then
        c.expiry=mp.add_timeout(60,function() discard_clip(c) end)
    end
end
local function stop_hover(cancel_active)
    local job=hover
    if not job then return end
    hover=nil
    if job.timer then job.timer:kill() end
    if cancel_active and job.clip and job.clip.request then discard_clip(job.clip) end
    release_clip(job)
end
function X.suspend_card_hover() stop_hover(true) end
local function clear_hover_cache()
    stop_hover()
    while #clips>0 do discard_clip(clips[#clips]) end
end
if mp.register_event then mp.register_event('shutdown',clear_hover_cache) end
local function hover_enabled()
    return input_mode=='mouse' and prefs.thumbnails=='yes'
        and not (X.quitting or X.tray_hidden or X.window_minimized or X.loading_media or X.buffering or X.resize_until
            or X.track_drag or X.music_queue_drag or X.scroll_drag or X.export_drag or X.drag or X.library_popup or X.dropdown
            or X.popup_image_bounds or X.dialog or X.editing
            or (X.settings_search_edit and not (X.inline_setting and X.inline_setting.row==X.inline_search_row
                and (mode=='playlist' or mode=='global-search'))))
        and X.motion_ms()>0
end
local function on_target(job)
    return hover_enabled() and mode==job.mode and hover_id==job.id
end
local function acquire_clip(job)
    local item=job.item
    local duration=tonumber(item.duration) or 0
    local percent=item.library_preview and X.library_frame_percent(item) or tonumber(prefs.thumbnail_position) or 20
    local start=tonumber(item.preview_time) or math.min(duration*percent/100,duration-hover_seconds)
    start=math.max(0,start)
    local length=duration>start and math.min(hover_seconds,duration-start) or hover_seconds
    local source=utils.file_info(item.path)
    if not source then return end
    local key=table.concat({item.path,source.size or 0,source.mtime or 0,job.still,job.source_size,start,length},'\0')
    for i,c in ipairs(clips) do
        if c.key==key then
            local info=utils.file_info(c.file)
            if c.request or (info and info.size==c.frames*c.bytes) then
                if c.expiry then c.expiry:kill();c.expiry=nil end
                table.remove(clips,i);table.insert(clips,1,c)
                return c
            end
            discard_clip(c);break
        end
    end
    -- A new miss takes priority over finishing a previous hover.
    for i=#clips,1,-1 do if clips[i].request then discard_clip(clips[i]) end end
    if #clips>=3 then discard_clip(clips[#clips]) end
    local runtime=read(path('~~/kairo-runtime.json'))
    hover_serial=hover_serial+1
    local clip={key=key,frames=0,bytes=job.w*job.h*4,
        file=utils.join_path(X.cache_dir,'hover-'..utils.getpid()..'-'..hover_serial..'.tmp')}
    table.insert(clips,1,clip)
    local size=job.w..':'..job.h
    -- Use blend's one-based frame counter. T can use the input time base
    -- with the single-frame second source, ending the fade in eight frames.
    local last=math.max(2,math.floor(length*hover_fps+.5))
    local graph="[0:V:0]fps="..hover_fps..",scale="..size..":force_original_aspect_ratio=decrease,"..
        "pad="..size..":(ow-iw)/2:(oh-ih)/2,setsar=1,format=yuv444p[v];"..
        "[1:v]scale="..size..",setsar=1,format=yuv444p[s];"..
        "[v][s]blend=all_expr='B+(A-B)*clip(min(N-1,"..last.."-N)*0.5,0,1)'"
    -- Pace the single decoder during playback.
    local args={runtime.ffmpeg or 'ffmpeg','-nostdin','-loglevel','error','-y',
        '-protocol_whitelist','file','-threads','2','-ss',tostring(start),'-readrate','1.5','-t',tostring(length),'-i',item.path,
        '-f','rawvideo','-pix_fmt','bgra','-video_size',job.source_size,'-i',job.still,
        '-filter_complex_threads','1','-filter_complex',graph,'-an','-sn','-frames:v',tostring(hover_seconds*hover_fps),
        '-pix_fmt','bgra','-threads','1','-flush_packets','1','-f','rawvideo',clip.file}
    -- Windows canvas pictures use an exclusive reader. The Library's tile
    -- uploader supports shared reads, but standalone pictures need a closed clip.
    clip.wait_closed=X.canvas_live and mode~='library'
    if clip.wait_closed then
        for i,arg in ipairs(args) do
            if arg=='-readrate' then table.remove(args,i);table.remove(args,i);break end
        end
    end
    clip.deadline=mp.add_timeout(hover_seconds+7,function() discard_clip(clip) end)
    clip.request=mp.command_native_async({name='subprocess',args=args,playback_only=false},function(ok,res)
        if clip.discarded then os.remove(clip.file);return end
        clip.request=nil;clip.deadline:kill()
        local info=ok and res and res.status==0 and utils.file_info(clip.file)
        if not info or info.size<2*clip.bytes or info.size%clip.bytes~=0 then discard_clip(clip);return end
        clip.frames=info.size/clip.bytes
    end)
    return clip
end
local function begin_hover(job)
    if hover~=job then return end
    if not on_target(job) then stop_hover();return end
    local clip=acquire_clip(job)
    if not clip then return end
    job.clip=clip
    local began,progress=nil,mp.get_time()
    job.timer=mp.add_periodic_timer(1/hover_fps,function()
        if hover~=job then return end
        if not on_target(job) then stop_hover();dirty=true;X.wake('background');return end
        local now=mp.get_time()
        local frame=began and math.floor((now-began)*hover_fps+.5) or 0
        -- Only poll when the next complete frame isn't known to be on disk.
        if clip.request and clip.wait_closed then return end
        if clip.request and clip.frames<=math.max(1,frame) then
            local info=utils.file_info(clip.file)
            local n=info and math.floor(info.size/clip.bytes) or 0
            if n>clip.frames then clip.frames=n;progress=now end
            if now-progress>6 then discard_clip(clip)
            elseif clip.frames<=math.max(1,frame) then return end
        end
        if clip.frames<2 or frame>=clip.frames then
            job.timer:kill();release_clip(job)
        else
            began=began or now
            job.offset=frame*clip.bytes
        end
        dirty=true;X.wake('background')
    end)
end
local function hover_frame(blocked)
    local target
    if not blocked and hover_id and hover_enabled() then
        -- Reuse the active row/card hit area, including its title, on every page.
        local bounds
        for i=#hits,1,-1 do
            if hits[i].id==hover_id then bounds=hits[i];break end
        end
        for _,t in ipairs(X.thumbs) do
            local item=t.item
            if t.ready and not t.direct and item and item.path and not (item.still_image or item.stream_art_key
                or item.server_cover or item.art_key) and t.nw and t.nh and t.nw*9==t.nh*16 then
                local x,y=t.x+t.w/2,t.y+t.h/2
                if t.hover_card==hover_id or (bounds and x>=bounds.x and x<bounds.x+bounds.w
                    and y>=bounds.y and y<bounds.y+bounds.h) then target=t;break end
            end
        end
    end
    if not target then stop_hover();return end
    local file=target.item.path
    if hover and (hover.mode~=mode or hover.id~=hover_id or hover.still~=target.path or hover.item.path~=file) then stop_hover() end
    if not hover then
        if not (file:match('^%a:[/\\]') or file:match('^/[^/]')) then return end
        if X.media_kind(file)=='Music' then return end
        local job={id=hover_id,mode=mode,still=target.path,item=target.item,
            w=math.min(target.nw,256),h=math.min(target.nh,144),source_size=target.nw..'x'..target.nh}
        hover=job
        job.timer=mp.add_timeout(.4,function() begin_hover(job) end)
    elseif hover.offset then
        return target,{item=target.item,path=hover.clip.file,offset=hover.offset,direct=true,
            x=target.x,y=target.y,w=target.w,h=target.h,nw=hover.w,nh=hover.h}
    end
end
function X.sync_thumbs(blocked)
    X.canvas_thumb_slots=nil
    local target,frame=hover_frame(blocked)
    local sw,sh=X.osd_w,X.osd_h;if not sw or sw<=0 or not sh or sh<=0 then return end
    local wanted,best,priority={},nil,-math.huge
    local grid=mode=='library' and X.upload_cover_grid and not uploads[63] and (frame or #X.thumbs>=2 or #X.thumbs==1 and (prefs.menu_gpu=='yes' or X.thumbs[1].flow)) and #X.thumbs<=42 and {}
    desired=wanted
    local clipped
    local reserved=(X.popup_image_bounds or X.osd_image_bounds) and {}
    if not blocked and prefs.thumbnails=='yes' then
        for i,t in ipairs(X.thumbs) do
            -- Keep the animated tile in its normal grid slot. A separate
            -- picture layer can disappear under the grid during a redraw.
            local animated=t==target and frame and grid and X.canvas_live and not reserved
            -- Only the native grid can share an open decoder output. Keep
            -- the poster during popups until the standalone reader can open it.
            local writing=X.canvas_live and hover and hover.clip and hover.clip.request
            if t==target and not animated and not writing then t=frame end
            local x,y,dw,dh=X.fit_preview(t,sw,sh);local id=20+i;local off=t.offset or 0
            wanted[t.path]=true
            local nw,nh=t.nw or select(1,X.thumb_dims(t.item)),t.nh or select(2,X.thumb_dims(t.item))
            local parts=(X.popup_image_bounds or X.osd_image_bounds)
                and X.visible_bitmap(x,y,dw,dh,nw,nh,off,t.stride,sw,sh)
            if not parts or #parts>0 then
                if t.direct or t.ready or (t.ready==nil and X.thumb_cached(t.path,nw,nh)) then
                    if not t.direct then X.cache_touch(t.path,nw,nh) end
                    local key=table.concat({t.path,off,x,y,dw,dh},':')
                    if parts then
                        clipped=clipped or {}
                        for _,v in ipairs(parts) do
                            v.file=t.path
                            v.key=table.concat({key,v.offset,v.x,v.y,v.w,v.h,v.nw,v.nh,v.stride},':')
                            clipped[#clipped+1]=v
                        end
                    elseif animated then
                        local source=frame.path..':'..frame.offset
                        grid[#grid+1]={id=id,key=source..':'..key,source=source,path=frame.path,offset=frame.offset,
                            x=x,y=y,w=frame.nw,h=frame.nh,dw=dw,dh=dh,still=t}
                    elseif grid and not t.direct and off==0 and not t.stride and (t.flow or t.item.preview_shape=='library-square'
                        or prefs.menu_gpu=='yes' and (t.item.preview_shape=='library-frame' or t.item.preview_shape=='library-poster')) then
                        grid[#grid+1]={id=id,key=key,path=t.path,flow=t.flow,stage=t.flow and t or nil,x=x,y=y,w=nw,h=nh,dw=dw,dh=dh}
                    else
                        if reserved then reserved[id]=true end
                        submit(wanted,id,key,t.path,off,x,y,dw,dh,nw,nh,t.stride)
                    end
                elseif not X.failed[t.path] or t.item.preview_shape=='music-cover' and X.cover_ready_to_retry(t.path) then
                    -- Only one worker is available. Keep the best visible request without sorting the grid.
                    local rank=t.item.preview_time~=nil and 300 or t.item.path==X.priority_path and 200 or 100-i
                    if rank>priority then best,priority=t,rank end
                end
            end
        end
    end
    if grid and #grid>0 and not X.upload_cover_grid(grid,wanted,sw,sh) then
        for _,t in ipairs(grid) do
            if reserved then reserved[t.id]=true end
            local still=t.still
            if still then
                submit(wanted,t.id,table.concat({still.path,0,t.x,t.y,t.dw,t.dh},':'),still.path,0,t.x,t.y,t.dw,t.dh,still.nw,still.nh)
            else
                submit(wanted,t.id,t.key,t.path,0,t.x,t.y,t.dw,t.dh,t.w,t.h)
            end
        end
    end
    -- A batched grid releases its individual slots. Fill those holes first,
    -- even on 42-cover pages, without replacing the grid itself in slot 63.
    if clipped then
        local id=21
        for _,v in ipairs(clipped) do
            while wanted[id] or reserved[id] do id=id+1 end
            submit(wanted,id,v.key,v.file,v.offset,v.x,v.y,v.w,v.h,v.nw,v.nh,v.stride)
            id=id+1
        end
    end
    -- Discord owns its background cover request and cancels it on track/policy
    -- changes; an unrelated page must not continually abort and restart it.
    if X.thumb_job and X.thumb_job.prefetched and not wanted[X.thumb_job.path] and (best or blocked or X.loading_media or not idle() and not gb('pause',false)) then
        X.abort_thumbnail()
    end
    if X.thumb_job and X.thumb_job.bulk and not wanted[X.thumb_job.path] and (best or X.buffering or X.loading_media) then
        X.abort_thumbnail()
    end
    if X.thumb_job and not X.thumb_job.bulk and not X.thumb_job.prefetched and not X.thumb_job.item.discord_artwork and not X.thumb_job.item.jam_artwork and not wanted[X.thumb_job.path] then
        local obsolete=X.thumb_job.item.preview_time~=nil
        local urgent=best and best.item.preview_time~=nil
        if obsolete or urgent or X.thumb_job.item.server_art or mode=='clean' or mode=='library' or prefs.thumbnails~='yes' then X.abort_thumbnail() end
    end
    for id in pairs(X.shown) do if not wanted[id] then mp.commandv('overlay-remove',tostring(id));X.shown[id]=nil end end
    if blocked or X.loading_media or X.opening or X.pause_thumbs or X.busy then return end
    if best then
        X.make_thumb(best.item,best.path)
    elseif prefs.thumbnails=='yes' and X.scan_stage~='files' and (idle() or gb('pause',false)) then
        -- Never walk speculative directories in the paint call. A new page
        -- invalidates the work, and visible requests always get precedence.
        local items=X.prefetch_thumbs
        if not items or #items==0 then return end
        local i=0
        local function next_item()
            if X.quitting or X.buffering or X.loading_media or X.busy or X.tray_hidden
                or X.prefetch_thumbs~=items or X.scan_stage=='files' or prefs.thumbnails~='yes'
                or not (idle() or gb('pause',false)) then return end
            i=i+1
            local item=items[i]
            if X.wait_album and X.wait_album(item) then return end
            local p=X.thumb_path(item)
            local nw,nh=X.thumb_dims(item)
            if not wanted[p] and not X.failed[p] and not X.thumb_cached(p,nw,nh) then
                X.make_thumb(item,p)
                if X.thumb_job then X.thumb_job.prefetched=true end
            elseif i<#items then mp.add_timeout(.012,next_item) end
        end
        mp.add_timeout(.045,next_item)
    end
end
function X.toggle_cover_batch()
    if X.cover_batch then
        X.cover_result={message="Cover caching stopped",count=X.cover_batch.ready+X.cover_batch.failed}
        X.cover_batch=nil
        if X.thumb_job and X.thumb_job.bulk then X.abort_thumbnail() end
        X.invalidate();return
    end
    if prefs.thumbnails~='yes' or prefs.library_covers~='yes' then toast('Enable thumbnails and library covers');return end
    local job={cursor=1,seen={},ready=0,failed=0}
    X.cover_result=nil
    X.cover_batch=job;X.invalidate()
    X.index_records(function(records)
        local rev=X.index_rev
        local function finish(message)
            X.cover_result={message=message,count=job.ready+job.failed}
            X.cover_batch=nil;X.invalidate()
            toast(X.ui_text(message)..'  '..job.ready..' / '..(job.ready+job.failed))
        end
        local function step()
            if X.cover_batch~=job or X.quitting then return end
            if X.index_rev~=rev or prefs.thumbnails~='yes' or prefs.library_covers~='yes' then finish('Cover caching stopped');return end
            if X.busy or X.buffering or X.loading_media or X.scan_busy then mp.add_timeout(.2,step);return end
            local started=mp.get_time()
            while job.cursor<=#records and mp.get_time()-started<.004 do
                local rec=records[job.cursor]
                if rec.kind=='Music' and not job.seen[rec.album_key] then
                    local item={path=rec.path,art_key='album:'..rec.album_key,library_preview=true,preview_shape='library-square'}
                    local file=X.thumb_path(item)
                    local w,h=X.thumb_dims(item)
                    if X.thumb_ok(file,w,h) then job.ready=job.ready+1
                    elseif X.failed[file] then job.failed=job.failed+1
                    else
                        if X.cache_size==nil then X.cache_size=select(1,X.cache_measure()) end
                        if X.cache_size+w*h*4>(tonumber(prefs.cache_limit_mb) or 500)*1048576 then finish('Cover cache limit reached');return end
                        X.make_thumb(item,file)
                        -- Yield to visible requests before starting another album.
                        if X.thumb_job then
                            X.thumb_job.bulk=true
                            X.thumb_job.resume_batch=function() mp.add_timeout(.01,step) end
                        else mp.add_timeout(.01,step) end
                        return
                    end
                    job.seen[rec.album_key]=true
                end
                job.cursor=job.cursor+1
            end
            if mode=='library' and X.browser.group=='Artwork' then dirty=true end
            if job.cursor>#records then finish('Album cover pass complete')
            else mp.add_timeout(.03,step) end
        end
        mp.add_timeout(.15,step)
    end)
end

function X.clear_cache()
    clear_hover_cache()
    if X.release_cover_grid then X.release_cover_grid() end
    X.cover_batch=nil
    if X.reset_cover_lookup then X.reset_cover_lookup() end
    X.abort_thumbnail()
    for _,file in ipairs(utils.readdir(X.cache_dir,'files') or {}) do if file:match('^thumb%-%x+%.bgra$') or file:match('^thumb%-%x+%.bgra%.work') or stream_cache_key(file) or file:match('^cd%-cover%-%x+%.jpg$') or file:match('^web%-cover%-%x+%.jpg$') then os.remove(utils.join_path(X.cache_dir,file)) end end
    X.cache_index={};X.cache_size=0;X.info_cache={};X.info_keys={};X.info_next=1;X.cover_cache={};X.cover_results={};X.cover_retry={};X.failed={};X.thumb_paths={};X.thumb_state={};X.ffmpeg_missing=false;X.use_bundled_thumbs=false
    X.cache_index_dirty=not write(path('~~/kairo-cache-index.json'),X.cache_index)
    for id in pairs(X.shown) do mp.commandv('overlay-remove',tostring(id));X.shown[id]=nil end
    dirty=true;toast('Thumbnail cache cleared; media files kept')
end
function X.cache_rows()
    if X.cache_size==nil then X.cache_size=select(1,X.cache_measure()) end
    return {
        {title='Cache usage',sub=string.format('%.1f MB / %d MB',X.cache_size/1048576,tonumber(prefs.cache_limit_mb) or 500),value='Refresh',fn=function() X.cache_size=select(1,X.cache_measure());dirty=true end},
        {title='Apply cache limit now',sub='Evict least recently used previews; keep visible images',value='Clean',fn=function() X.cache_prune(true);toast('Cache limit applied') end},
        {title='Clear all previews',sub='Keep the media, history, favorites and artwork choices',value='Clear',fn=X.clear_cache},
        {title='Cache settings',sub='Maximum size and maximum age',value='>',fn=function() X.open_settings('Library') end}
    }
end

function X.regenerate_library_preview(r)
    local item=r.thumb;if not item or not item.path then return end
    if X.cover_source(item) then toast('Reset the custom cover before generating a video frame');return end
    local key=X.key(item.path);local previous=X.library_frame_percent(item)
    local next_value=18+math.random(0,64)
    if math.abs(next_value-previous)<10 then next_value=18+(previous-18+29)%65 end
    local old_value=X.preview_seeks[key]
    local count=0;for _ in pairs(X.preview_seeks) do count=count+1 end
    if count>=4096 and not X.preview_seeks[key] then toast('Preview override limit reached');return end
    X.preview_seeks[key]=next_value
    if not write(path('~~/kairo-preview-seeks.json'),X.preview_seeks) then X.preview_seeks[key]=old_value;toast('Could not save preview selection');return end
    X.abort_thumbnail();X.clear_images();X.thumb_paths={};X.failed={};X.invalidate();dirty=true;X.wake()
    toast('Preview refreshed')
end
