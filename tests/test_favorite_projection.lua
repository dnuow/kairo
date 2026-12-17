-- Exercise production favorite, row projection and Global Search with synthetic media only.
local root='kairo-modules/system/'
local timers,now,callbacks={},0,0
mp={get_time=function() now=now+.0001;return now end,
    add_timeout=function(_,fn) timers[#timers+1]=fn end,
    get_property_native=function() return {} end,get_property_number=function() return 0 end,
    commandv=function() end}
prefs={library_sort='Title',library_layout='Cards',music_library_view='Albums'}
mode='library'
history,cats={},{}
clamp=function(n,a,b) return math.max(a,math.min(b,n)) end
idle=function() return true end
gp=function(_,fallback) return fallback end
absolute=function(p) return p end
path=function(p) return p end
clock=function(n) return tostring(n) end
local writes,messages={},{}
local fail_library=false
read=function() return {} end
write=function(file,value)
    writes[#writes+1]={file=file,library=value}
    return not fail_library
end
toast=function(value) messages[#messages+1]=value end
local function step()
    callbacks=callbacks+1;table.remove(timers,1)()
end
local function drain()
    local before=callbacks
    while #timers>0 do step();assert(callbacks-before<1000,'Unexpected timer loop') end
    return callbacks-before
end
local function fixture()
    assert(#timers==0)
    writes,messages={},{}
    fail_library=false
    mode='library'
    history={{path='/fixture/history.mkv',title='Needle from history'}}
    local library={files={},media={},roots={},progress={},favorites={},added={},overrides={},artwork={},
        favorite_paths={},favorite_metadata={},path_key_revision=1}
    X={library=library,browser={view='albums'},query='',ui_text=function(s) return s end,
        language_text=function(_,en) return en end,search_text_key=string.lower,
        bookmarks={['/fixture/mark.mkv']={{name='Needle bookmark',time=42}}}}
    dofile(root..'library/paths.lua')
    dofile(root..'library/navigation.lua')
    dofile(root..'library/catalog.lua')
    dofile(root..'pages/media_navigation.lua')
    dofile(root..'pages/decks.lua')
    local progress_writes=0
    X.save_progress=function()
        progress_writes=progress_writes+1
        if X.progress_fail then return false end
        X.progress_dirty=false;return true
    end
    local needle
    for i=1,13000 do
        local group=math.floor((i-1)/25)+1
        local file=string.format('/Fixture/Album%03d/%05d.flac',group,i)
        library.files[i]=file
        library.media[X.key(file)]={title=i==1 and 'Needle tune' or 'Track '..i,
            artist='Artist '..group,album='Album '..group,track=(i-1)%25+1}
        if i==1 then needle=file end
    end
    X.online_media_url=function() end
    library.progress[X.key(needle)]={pos=3,duration=60,updated=1}
    X.index_records();drain()
    X.library_rows();drain()
    assert(#X.library_rows()==520 and X.records and X.album_index)
    return needle,function() return progress_writes end
end
local function route(view,album)
    mode='library';X.browser.view=view;X.browser.album=album
    X.invalidate();X.library_rows();drain()
    return X.library_rows()
end
local function has_source(value)
    for _,r in ipairs(X.global_search_rows()) do if r.value==value then return true end end
    return false
end
local needle,progress_writes=fixture()
local key=X.key(needle)
local catalog,by_key,albums,rev=X.records,X.records_by_key,X.album_index,X.index_rev
local album_key=by_key[key].album_key
local function stable_catalog()
    assert(X.records==catalog and X.records_by_key==by_key and X.album_index==albums and X.index_rev==rev,
        'Favorite-only changes must preserve the catalog and album index generation')
end
assert(route('albums',album_key)[1].title=='Needle tune')
X.progress_dirty=true
X.progress_fail=true
X.playback_tags_dirty=true
assert(X.favorite(needle),'Existing progress save failure must not cancel a persisted favorite')
assert(#writes==1 and writes[1].file=='~~/kairo-library.json' and writes[1].library==X.library)
assert(progress_writes()==0 and X.progress_dirty and not X.playback_tags_dirty)
assert(X.library.favorites[key] and X.library.favorite_metadata[key].title=='Needle tune')
assert(X.library.favorite_paths[key]==needle and X.library_rows()[1].title=='★  Needle tune')
stable_catalog()
local rows=route('favorites')
assert(#rows==1 and rows[1].path==needle)
mode='favorites'
assert(X.favorites_rows()[1].path==needle)
mode='global-search';X.global_query='needle'
X.global_results=X.global_search_build(X.global_query)
step() -- enter the asynchronous request before the second change
local stale_request=X.search_request
assert(stale_request and X.favorite(needle))
assert(X.search_request and X.search_request~=stale_request)
drain()
assert(not has_source('Favorite') and has_source('Library') and has_source('History') and has_source('Bookmark'))
assert(X.favorite(needle));drain()
assert(has_source('Favorite') and has_source('Library') and has_source('History') and has_source('Bookmark'))
stable_catalog()
local before=X.global_results
fail_library=true
X.playback_tags_dirty=true
local saved_meta=X.library.favorite_metadata[key]
assert(not X.favorite(needle))
assert(X.global_results==before and not X.search_request and X.playback_tags_dirty)
assert(X.library.favorites[key] and X.library.favorite_paths[key]==needle and X.library.favorite_metadata[key]==saved_meta)
assert(messages[#messages]=='Library could not be saved')
stable_catalog()
local old_projection=route('all')
assert(#old_projection==13000)
assert(not X.favorite(needle) and X.library_rows()==old_projection and not X.library_index_loading())
fail_library=false
-- An in-flight row projection must not publish an old favorite star.
X.query='needle';X.invalidate();X.library_rows();step()
local stale_row_job=X.row_job
assert(stale_row_job and X.favorite(needle))
X.library_rows();assert(X.row_job and X.row_job~=stale_row_job);drain()
assert(#X.library_rows()==1 and X.library_rows()[1].title=='Needle tune')
stable_catalog()
assert(#route('favorites')==0 and not X.library.favorite_paths[key] and not X.library.favorite_metadata[key])
mode='favorites'
assert(#X.favorites_rows()==0)
X.query='';route('albums')
assert(#X.library_rows()==520)
-- Removing an unrelated save does not alter a normal index/scan change.
local scanfile='/Fixture/Album001/new.flac'
X.library.files[#X.library.files+1]=scanfile
X.library.media[X.key(scanfile)]={title='New track',artist='Artist 1',album='Album 1'}
X.progress_fail=false
assert(X.save_library() and progress_writes()==1 and not X.progress_dirty)
assert(X.index_rev~=rev and X.records==nil)
local got_scan=0
X.index_records(function() got_scan=got_scan+1 end);step()
local scan_rev=X.index_rev
assert(not X.records and X.favorite(needle))
assert(X.index_rev==scan_rev and X.library_index_loading())
X.library_rows();drain();X.library_rows();drain()
assert(got_scan==1 and X.records_by_key[X.key(scanfile)] and #X.library_rows()==520)
assert(X.is_favorite(needle))
print('Favorite save, rollback, row/album/favorites/search projection, and normal scan save passed')

-- Optional paired smoke bench. Emulate the exact old full-save + invalidate
-- path in the same runtime with all persistence stubbed; no timing assertion.
if arg and arg[1]=='--bench' then
    local timings={old={},new={}}
    local counts={}
    for i=1,12 do
        local name=(i%4==1 or i%4==0) and 'old' or 'new'
        local p=fixture()
        if name=='old' then
            local save=X.save_library
            X.save_library=function() return save() end
        end
        local before=callbacks
        collectgarbage('collect')
        local t=os.clock()
        assert(X.favorite(p))
        X.library_rows();drain();X.library_rows();drain()
        assert(#X.library_rows()==520)
        timings[name][#timings[name]+1]=(os.clock()-t)*1000
        counts[name]=callbacks-before
        X=nil
    end
    for _,name in ipairs({'old','new'}) do
        local ms=timings[name]
        table.sort(ms)
        print(string.format('%s warm albums: %.2f ms median CPU, %.2f–%.2f ms range, %d timer callbacks (%d samples; persistence stubbed)',
            name,(ms[3]+ms[4])/2,ms[1],ms[#ms],counts[name],#ms))
    end
end
