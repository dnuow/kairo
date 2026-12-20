X.media_extensions={
    mkv=true,mp4=true,avi=true,webm=true,mov=true,m4v=true,ts=true,m2ts=true,
    mpg=true,mpeg=true,wmv=true,flv=true,ogv=true,mts=true,vob=true,asf=true,['3gp']=true,['3g2']=true
}
X.audio_extensions={
    mp3=true,flac=true,wav=true,m4a=true,ogg=true,opus=true,aac=true,wma=true,aiff=true,alac=true,
    mka=true,mp2=true,ac3=true,ape=true,wv=true,aif=true,aifc=true,oga=true,m4b=true,eac3=true,
    dts=true,tta=true,dsf=true,amr=true
}
for ext in pairs(X.audio_extensions) do X.media_extensions[ext]=true end

function X.bump_index()
    X.health_report=nil;X.health_check=nil
    if X.release_search_projection then X.release_search_projection() end
    X.index_rev=(X.index_rev or 0)+1
    X.row_job=nil;X.cache=nil;X.refresh_rows=nil;X.projection_key=nil
    X.catalog_paths=nil;X.catalog_local_paths=nil
    X.records=nil;X.records_rev=nil;X.records_by_key=nil;X.records_source=nil;X.video_index=nil;X.album_index=nil
    X.cover_results={}
end
function X.invalidate()
    if mode~='library' then X.refresh_rows=nil
    elseif X.cache and X.projection_key then
        X.refresh_rows={rows=X.cache,key=X.projection_key,records=X.records}
    end
    X.projection_key=nil
    X.row_job=nil;X.cache=nil;dirty=true
    if X.wake then X.wake() end
end
-- Favorites and other callers that handle their own view updates can use the
-- same atomic library save without invalidating records or saving progress.
function X.save_library(skip_index_refresh)
    if not skip_index_refresh then X.bump_index() end
    if not write(path('~~/kairo-library.json'),X.library) then toast('Library could not be saved');return false end
    X.playback_tags_dirty=false
    X.pending_tags=nil
    if not skip_index_refresh and X.save_progress then X.progress_dirty=true;return X.save_progress() end
    return true
end
function X.path_slashes(p)
    if package.config:sub(1,1)=='\\' then return (p:gsub('\\','/')) end
    return p
end
function X.basename(p) return X.path_slashes(p):match('([^/]+)$') or p end
function X.dirname(p) return X.path_slashes(p):match('^(.*)/[^/]+$') or '' end
function X.title(p) return X.basename(p):gsub('%.[^%.]+$','') end
local camera_prefixes={IMG=true,VID=true,DSC=true,DSCF=true,DSCN=true,PXL=true,MVI=true,DJI=true,GOPR=true}
function X.series(p,title,folder)
    local t=(title or X.title(p)):gsub('^%s*%b[]%s*',''):gsub('_',' ')
    local g,e
    local dash=t:find('-',1,true)
    local episode=t:find('%s[Ee]')
    if t:find('%s[Ss]%d') then g,e=t:match('^(.-)%s+[Ss]%d+[Ee](%d+)') end
    if not g and episode then g,e=t:match('^(.-)%s+[Ee][Pp]?%s*(%d+)') end
    if not g and dash then g,e=t:match('^(.-)%s+%-%s+(%d+)') end
    if not g and episode then g,e=t:match('^(.-)%s+[Ee]pisode%s+(%d+)') end
    if not g and t:find('[',1,true) then g,e=t:match('^(.-)%s+(%d+)%s*%[') end
    if not g and dash then
        local series,number=t:match('^(.-)%s+(%d%d?%d?)%s+%-%s+%S')
        if series and not camera_prefixes[series:upper()] then
            g,e=series,number
        end
    end
    if not g then
        local prefix,num=t:match('^(.-)%s+(%d+)$')
        local camera=prefix and camera_prefixes[prefix:upper()]
        if not camera and num and #num<=3 then g,e=prefix,num end
    end
    if g and #g>1 then return g:gsub('%s+$',''),tonumber(e) end
    if folder then return folder~='' and folder or 'Other',nil end
    local dir=X.dirname(p)
    return dir~='' and X.basename(dir) or 'Other',nil
end
