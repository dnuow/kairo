function X.bump_index()
    if X.release_search_projection then X.release_search_projection() end
    X.index_rev=(X.index_rev or 0)+1
    X.row_job=nil;X.cache=nil
    X.catalog_paths=nil;X.catalog_local_paths=nil
    X.records=nil;X.records_rev=nil;X.records_by_key=nil;X.records_source=nil;X.video_index=nil
    X.cover_results={}
end
function X.invalidate()
    X.row_job=nil;X.cache=nil;dirty=true
    if X.wake then X.wake() end
end
function X.save_library(tags_only)
    if not tags_only then X.bump_index() end
    if not write(path('~~/kairo-library.json'),X.library) then toast('Library could not be saved');return false end
    X.playback_tags_dirty=false
    if not tags_only and X.save_progress then X.progress_dirty=true;return X.save_progress() end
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
