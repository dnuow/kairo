-- Deterministic timer slices exercise the same library entry points as the UI.
local root='kairo-modules/system/'
local timers,now={},0
mp={get_time=function() now=now+.0001;return now end,
    add_timeout=function(_,fn) timers[#timers+1]=fn end}
prefs={library_sort='Title',library_layout='Cards'}
history={}
mode='library'
clamp=function(n,a,b) return math.max(a,math.min(b,n)) end
local function drain()
    while #timers>0 do table.remove(timers,1)() end
end
local function run(separator)
    local original=package.config
    package.config=separator..original:sub(2)
    local files={'/Music/A.FLAC','/Music/a.flac','/Music/OLD.FLAC'}
    for i=1,3000 do files[#files+1]=string.format('/Series/Show S01E%03d.mkv',i) end
    X={library={files=files,media={['/music/old.flac']={title='Restored'}},progress={},favorites={}},
        browser={view='movies'},query='',ui_text=function(s) return s end}
    dofile(root..'library/paths.lua')
    dofile(root..'library/navigation.lua')
    dofile(root..'library/catalog.lua')
    assert(X.library.media[X.key('/Music/OLD.FLAC')].title=='Restored')
    local ready=false
    X.index_records(function(records) ready=#records end)
    assert(not ready and X.library_index_loading())
    assert(#X.library_rows()==0 and not X.records)
    drain()
    assert(ready==(separator=='/' and 3003 or 3002))
    X.browser.view='all'
    assert(#X.library_rows()==0 and X.row_job)
    X.query='restored';X.invalidate()
    assert(#X.library_rows()==0)
    drain()
    local rows=X.library_rows()
    assert(#rows==1 and rows[1].title=='Restored')
    assert(rows==X.library_rows())
    X.query='';X.browser.view='albums';X.invalidate()
    X.library_rows();drain()
    rows=X.library_rows()
    assert(#rows==1 and #rows[1].members==(separator=='/' and 3 or 2))
    package.config=original
end
run('/')
run('\\')
print('Catalog timers, case migration, search cancellation and album grouping passed')
