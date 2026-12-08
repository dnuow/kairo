local cover_cache_n,cover_res_n=0,0
local function cover_source_uncached(item)
    if prefs.library_covers~='yes' or item.preview_time~=nil then return nil end
    local file=item.path;if not file or file:match('^%a[%w+.-]*://') then return nil end
    local group,_,season=X.metadata(file);local tags=X.tags(file)
    for _,key in ipairs({item.art_key or X.key(file),X.key(file),'season:'..group..':'..season,'series:'..group,'album:'..tags.artist..'\n'..tags.album,'artist:'..tags.artist,'folder:'..X.key(X.dirname(file))}) do
        local selected=X.library.artwork[key];if selected and utils.file_info(selected) then return selected end
    end
    local dir=X.dirname(file)
    if type(X.cover_cache[file])=='string' and utils.file_info(X.cover_cache[file]) then return X.cover_cache[file] end
    local dirs={dir,X.dirname(dir)}
    local stem=file:gsub('%.[^%.\\/]+$','')
    local candidates={stem..'.jpg',stem..'.jpeg',stem..'.png',stem..'.webp'}
    for _,folder in ipairs(dirs) do if folder~='' then
        for _,name in ipairs({'cover.jpg','cover.png','cover.jpeg','cover.webp','folder.jpg','folder.png','front.jpg','front.png','artwork.jpg','artwork.png','album.jpg','album.png','poster.jpg','poster.png'}) do candidates[#candidates+1]=utils.join_path(folder,name) end
    end end
    for _,p in ipairs(candidates) do
        if utils.file_info(p) then
            if cover_cache_n>=256 then X.cover_cache={};cover_cache_n=0 end
            if not X.cover_cache[file] then cover_cache_n=cover_cache_n+1 end
            X.cover_cache[file]=p;return p
        end
    end
    if dir~='' then
        local entries=utils.readdir(dir,'files')
        if type(entries)=='table' then
            local preferred,any_img=nil,nil
            for i=1,#entries do
                local n=entries[i]
                local low=n:lower()
                if low:match('%.png$') or low:match('%.jpe?g$') or low:match('%.webp$') then
                    if not any_img then any_img=n end
                    if not preferred and (low:find('cover',1,true) or low:find('front',1,true) or low:find('folder',1,true) or low:find('album',1,true) or low:find('art',1,true) or low:find('poster',1,true) or low:find('scan',1,true)) then
                        preferred=n
                    end
                end
            end
            local chosen=preferred or any_img
            if chosen then
                local full=utils.join_path(dir,chosen)
                if cover_cache_n>=256 then X.cover_cache={};cover_cache_n=0 end
                if not X.cover_cache[file] then cover_cache_n=cover_cache_n+1 end
                X.cover_cache[file]=full;return full
            end
        end
    end
    X.cover_cache[file]=nil;return nil
end
function X.cover_source(item)
    if item.preview_time~=nil or prefs.library_covers~='yes' then return nil end
    X.cover_results=X.cover_results or {}
    local key=(item.path or '')..':'..(item.art_key or '')
    local now=mp.get_time();local cached=X.cover_results[key]
    if cached and now-cached.time<2 then return cached.path end
    if cover_res_n>=256 then X.cover_results={};cover_res_n=0 end
    if not cached then cover_res_n=cover_res_n+1 end
    local selected=cover_source_uncached(item);X.cover_results[key]={time=now,path=selected};return selected
end
function X.cover_convert(item,p,done)
    if X.failed[p] then return end
    local artwork=X.cover_source(item);if not artwork then if done then done(false,{status=1}) end;return end
    X.busy=true
    return X.thumbnail_process({path=artwork,preview_time=0,preview_shape=item.preview_shape},p,done)
end

local is_win=package.config:sub(1,1)=='\\'
local curl_bin=is_win and 'curl.exe' or 'curl'
local online_covers={}
local online_pending={}

local function url_hash(s)
    local h=5381
    for i=1,#s do h=(h*33+s:byte(i))%4294967296 end
    return string.format('%08x',h)
end

local function find_ytdlp()
    local rt=read(path('~~/kairo-runtime.json'))
    if type(rt)=='table' and type(rt.mpv)=='string' and rt.mpv~='' then
        local dir=rt.mpv:gsub('[\\/][^\\/]+$','')
        local cand=utils.join_path(dir,is_win and 'yt-dlp.exe' or 'yt-dlp')
        if utils.file_info(cand) then return cand end
    end
    return is_win and 'yt-dlp.exe' or 'yt-dlp'
end

local function yt_id_from(url)
    if type(url)~='string' then return nil end
    return url:match('[?&]v=([%w_%-]+)') or url:match('youtu%.be/([%w_%-]+)') or url:match('youtube%.com/shorts/([%w_%-]+)') or url:match('^ytdl://([%w_%-]+)$')
end

local function download_cover_url(img_url,dst,key,fallback_fn)
    if type(img_url)~='string' or not img_url:match('^https?://') then
        if fallback_fn then fallback_fn() else online_covers[key]=false;online_pending[key]=nil end
        return
    end
    mp.command_native_async({name='subprocess',playback_only=false,args={curl_bin,'-fsSL','-m','10','-A','Mozilla/5.0','-o',dst,img_url}},function(ok,res)
        local info=utils.file_info(dst)
        if ok and res and res.status==0 and info and (info.size or 0)>512 then
            online_covers[key]=dst
            online_pending[key]=nil
            dirty=true
        else
            os.remove(dst)
            if fallback_fn then fallback_fn() else online_covers[key]=false;online_pending[key]=nil end
        end
    end)
end

local function fetch_soundcloud_oembed(url,dst,key,fallback_fn)
    mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,args={curl_bin,'-fsSLG','-m','8','https://soundcloud.com/oembed','--data-urlencode','format=json','--data-urlencode','url='..url}},function(ok,res)
        local data=ok and res and res.status==0 and utils.parse_json(res.stdout or '')
        local thumb=type(data)=='table' and type(data.thumbnail_url)=='string' and data.thumbnail_url or nil
        if thumb and thumb~='' then
            thumb=thumb:gsub('%-large%.','-t500x500.')
            download_cover_url(thumb,dst,key,fallback_fn)
        elseif fallback_fn then
            fallback_fn()
        else
            online_covers[key]=false;online_pending[key]=nil
        end
    end)
end

local function fetch_og_image(url,dst,key,fallback_fn)
    mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,args={curl_bin,'-fsSL','-m','8','-A','Mozilla/5.0','--max-filesize','2097152',url}},function(ok,res)
        local html=ok and res and res.status==0 and tostring(res.stdout or '') or ''
        local img=html:match('<meta[^>]-property=["\']og:image["\'][^>]-content=["\']([^"\']+)["\']')
            or html:match('<meta[^>]-content=["\']([^"\']+)["\'][^>]-property=["\']og:image["\']')
            or html:match('<meta[^>]-name=["\']twitter:image["\'][^>]-content=["\']([^"\']+)["\']')
            or html:match('<meta[^>]-content=["\']([^"\']+)["\'][^>]-name=["\']twitter:image["\']')
        if img then
            img=img:gsub('&amp;','&')
            download_cover_url(img,dst,key,fallback_fn)
        elseif fallback_fn then
            fallback_fn()
        else
            online_covers[key]=false;online_pending[key]=nil
        end
    end)
end

local function fetch_itunes_cover(tags,dst,key,fallback_fn)
    local title=tostring(tags and tags.title or ''):gsub('%s*%b()',''):gsub('%s*%b[]',''):gsub('^%s+',''):gsub('%s+$','')
    local artist=tostring(tags and tags.artist or ''):gsub('^%s+',''):gsub('%s+$','')
    if title=='' then if fallback_fn then fallback_fn() else online_covers[key]=false;online_pending[key]=nil end;return end
    local term=(artist~='' and artist~='Unknown artist') and (artist..' '..title) or title
    mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,args={curl_bin,'-fsSLG','-m','8','https://itunes.apple.com/search','--data-urlencode','term='..term,'--data-urlencode','media=music','--data-urlencode','limit=1'}},function(ok,res)
        local data=ok and res and res.status==0 and utils.parse_json(res.stdout or '')
        local art=type(data)=='table' and type(data.results)=='table' and data.results[1] and data.results[1].artworkUrl100
        if type(art)=='string' and art~='' then
            local hi=art:gsub('100x100bb','600x600bb')
            download_cover_url(hi,dst,key,fallback_fn)
        elseif fallback_fn then
            fallback_fn()
        else
            online_covers[key]=false;online_pending[key]=nil
        end
    end)
end

local function fetch_ytdlp_thumb(url,dst,key,fallback_fn)
    local bin=find_ytdlp()
    mp.command_native_async({name='subprocess',playback_only=false,capture_stdout=true,args={bin,'--no-playlist','--get-thumbnail',url}},function(ok,res)
        local thumb=ok and res and res.status==0 and tostring(res.stdout or ''):match('(https?://%S+)')
        if thumb then
            download_cover_url(thumb,dst,key,fallback_fn)
        elseif fallback_fn then
            fallback_fn()
        else
            online_covers[key]=false;online_pending[key]=nil
        end
    end)
end

function X.online_music_cover(url,tags)
    if type(url)~='string' or url=='' then return nil end
    local key=url_hash(url)
    local cached=online_covers[key]
    if cached==false then return nil end
    if type(cached)=='string' and utils.file_info(cached) then return cached end
    local cache_dir=path('~~/kairo-cache')
    local dst=utils.join_path(cache_dir,'web-cover-'..key..'.jpg')
    local info=utils.file_info(dst)
    if info and (info.size or 0)>512 then
        online_covers[key]=dst;return dst
    end
    if online_pending[key] then return nil end
    online_pending[key]=true
    local low=url:lower()
    local ytid=yt_id_from(url)
    if ytid then
        download_cover_url('https://i.ytimg.com/vi/'..ytid..'/maxresdefault.jpg',dst,key,function()
            download_cover_url('https://i.ytimg.com/vi/'..ytid..'/hqdefault.jpg',dst,key,function()
                fetch_itunes_cover(tags,dst,key,nil)
            end)
        end)
    elseif low:find('soundcloud%.com/') then
        fetch_soundcloud_oembed(url,dst,key,function()
            fetch_og_image(url,dst,key,function()
                fetch_ytdlp_thumb(url,dst,key,function()
                    fetch_itunes_cover(tags,dst,key,nil)
                end)
            end)
        end)
    elseif low:find('bandcamp%.com/') then
        fetch_og_image(url,dst,key,function()
            fetch_ytdlp_thumb(url,dst,key,function()
                fetch_itunes_cover(tags,dst,key,nil)
            end)
        end)
    else
        fetch_og_image(url,dst,key,function()
            fetch_ytdlp_thumb(url,dst,key,function()
                fetch_itunes_cover(tags,dst,key,nil)
            end)
        end)
    end
    return nil
end
