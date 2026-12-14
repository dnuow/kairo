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
        browser={view='movies'},query='',ui_text=function(s) return s end,search_text_key=string.lower}
    dofile(root..'library/paths.lua')
    dofile(root..'library/navigation.lua')
    dofile(root..'render/layout.lua')
    dofile(root..'library/catalog.lua')
    assert(X.library.media[X.key('/Music/OLD.FLAC')].title=='Restored')
    local function projection()
        local output={}
        X.visit_search_records(function(p,key,title,kind,artist,album,hay)
            output[key]=table.concat({p,title,kind,artist,album,hay},'\n')
        end)
        return output
    end
    local cold=projection()
    assert(not X.records,'cold Search must not build the full catalog')
    local cached=projection()
    for key,value in pairs(cold) do assert(cached[key]==value) end
    local ready=false
    X.index_records(function(records) ready=#records end)
    assert(not ready and X.library_index_loading())
    assert(#X.library_rows()==0 and not X.records)
    drain()
    assert(ready==(separator=='/' and 3003 or 3002))
    local warm=projection()
    for key,value in pairs(cold) do assert(warm[key]==value) end
    for key,value in pairs(warm) do assert(cold[key]==value) end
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
    local renamed=X.key('/Music/OLD.FLAC')
    X.library.media[renamed].title='New tag'
    X.bump_index()
    assert(projection()[renamed]:find('New tag',1,true))
    X.media_server_library_thumb=function() end
    local original_parse=X.media_server_parse
    X.media_server_parse=function() return 'server' end
    X.library.files={}
    X.library.server_media={}
    for i=1,3 do
        X.library.server_media['kairo-media://server/'..i]={kind='audio',title=i..'.flac',artist='Singer '..i,
            source_name='Server',albumartist=i<3 and 'Various' or nil,album=i<3 and 'Tagged' or nil,folder='No tags',folder_key='one'}
    end
    X.bump_index();X.library_rows();drain()
    rows=X.library_rows()
    assert(#rows==2 and rows[1].title=='No tags' and rows[2].title=='Tagged' and #rows[2].members==2)
    local before=X.library.server_media
    X.library.server_media={}
    for i=1,7 do
        X.library.server_media['kairo-media://server/'..i]={kind='audio',title='Track '..i,artist='Singer '..i,
            source_name='Server',album='#THVA 01',album_id=i<=6 and 'release1' or 'release2',track=i}
    end
    X.bump_index();X.library_rows();drain()
    rows=X.library_rows()
    assert(#rows==2)
    local compilation=rows[1].count==6 and rows[1] or rows[2]
    assert(compilation.count==6 and compilation.sub=='Various artists')
    X.browser.stack={}
    compilation.fn();X.library_rows();drain()
    rows=X.library_rows()
    assert(#rows==6 and rows[1].artist=='Singer 1' and rows[6].artist=='Singer 6')
    X.library.server_media=before;X.bump_index()
    X.browser={view='manage',group='Folders and indexing',stack={}}
    X.library.roots={}
    X.invalidate();X.library_rows();drain()
    local list=X.library_rows()
    assert(list[6].title=='Server  ·  3')
    list[6].fn()
    assert(X.browser.folder=='server' and X.browser.group=='Remove server items')
    local removed
    X.media_server_unlink=function(id) removed=id;return false end
    X.library_rows();drain();X.library_rows()[2].fn()
    assert(removed=='server')
    X.media_server_parse=original_parse;X.library.server_media={}
    -- A warm video view should draw in the same tick, even when the
    -- audio collection is large enough to require a background index.
    X.library.files={'/Series/Show S01E01.mkv','/Series/Show S01E02.mkv'}
    for i=1,1200 do X.library.files[#X.library.files+1]='/Music/'..i..'.flac' end
    X.browser={view='series'};X.bump_index();X.index_records();drain()
    assert(#X.video_index==2 and #X.library_rows()==1 and not X.row_job)
    X.invalidate()
    assert(#X.library_rows()==1 and not X.library_index_loading())
    X.bump_index();assert(not X.video_index)
    package.config=original
end
run('/')
run('\\')
print('Catalog timers, case migration, search cancellation and album grouping passed')

-- Sizes shown in the picker must describe the same grid used by arrow keys
-- and page reload. Album tracks retain the dedicated, single-column list.
W,H=960,540
X.osd_w,X.osd_h=1600,900
X.adaptive_height=function(wide,portrait)
    return math.min(X.portrait_layout and portrait or wide,H-24)
end
X.menu_size=function(width,normal,portrait)
    return math.min(width,W-24),X.adaptive_height(normal,portrait)
end
prefs.library_layout='Cards'
for _,case in ipairs({{'Compact','5×3',15,5},{'Dense','6×4',24,6},{'Extra Dense','7×4',28,7}}) do
    prefs.library_preview_size=case[1]
    assert(X.library_density_label()==case[2])
    assert(X.library_capacity()==case[3] and X.library_step()==case[4])
end
local saved_view=X.browser.view
prefs.library_layout='Cover flow'
for _,view in ipairs({'music','artists','albums'}) do
    X.browser.view=view
    assert(X.coverflow_view() and not X.card_view())
    X.browser.album='Album'
    assert(not X.coverflow_view() and not X.card_view())
    X.browser.album=nil
end
for _,view in ipairs({'movies','series','all','folders','favorites'}) do
    X.browser.view=view
    assert(not X.coverflow_view() and X.card_view() and prefs.library_layout=='Cover flow')
end
X.browser.view=saved_view
for _,layout in ipairs({'List','Details'}) do
    prefs.library_layout=layout
    assert(X.library_capacity('Compact')==10 and X.library_capacity('Dense')==12)
    assert(X.library_capacity()==15 and X.library_step()==1)
end
X.osd_w,X.osd_h=800,450
assert(X.library_capacity()==12)
W,H=660,1100
X.osd_w,X.osd_h=480,800
X.portrait_layout=true
prefs.library_layout='Cards'
assert(X.library_density_label()=='4×6' and X.library_capacity()==24)
X.browser.album='test album'
assert(not X.card_view() and X.library_capacity()==15 and X.library_step()==1)
assert(X.library_capacity('Dense')==12 and X.library_capacity('Compact')==10)
local sizes={{value='Extra Dense'},{value='Dense'},{value='Compact',selected=true},{value='Small'}}
local old_label,old_text=X.setting_value_label,X.ui_text
X.setting_value_label=function(_,v) return v end
X.ui_text=function(v) return v end
assert(#X.library_density_options(sizes)==4)
W,H=747,420
X.osd_w,X.osd_h=480,270
X.portrait_layout=false
assert(X.library_capacity()==4, 'album cover and headings need space above compact tracks')
local fitted,active=X.library_density_options(sizes)
assert(#fitted==1 and active==1 and fitted[1].value=='Compact')
assert(fitted[1].label:find('4 rows',1,true))
X.setting_value_label,X.ui_text=old_label,old_text
print('Library density, movement and album limits passed')


-- Configured folders use the same actions from the ellipsis and management page.
dofile(root..'library/organization.lua')
local parent, child, other='/music','/music/Keep','/other'
X.library.roots={parent,child,other}
X.library.files={'/music/Remove.flac','/music/Keep/Keep.flac','/other/Other.flac','/Loose.flac'}
X.browser={view='folders',stack={},focus='content'}
X.query=''
X.bump_index()
X.library_rows();drain()
local folder
for _,item in ipairs(X.library_rows()) do if item.folder_path==parent then folder=item end end
assert(folder and folder.folder_card)
toast=function() end
X.wake=function() end
X.context_open(folder,100,130)
local remove
for _,item in ipairs(X.library_popup.rows) do
    if item.title=='Remove root from index' then remove=item end
end
assert(remove and X.library_popup.rows[1].title=='Browse folder')
remove.fn()
assert(X.browser.view=='remove' and X.browser.folder==parent and #X.library.roots==3)
X.save_library=function() return false end
X.remove_root(parent)
assert(X.browser.view=='remove' and #X.library.roots==3 and #X.library.files==4)
X.save_library=function() return true end
X.remove_root(parent)
assert(X.browser.view=='folders' and #X.library.roots==2 and #X.library.files==3)
assert(X.library.files[1]=='/music/Keep/Keep.flac' and X.library.files[3]=='/Loose.flac')
print('Folder options, removal confirmation, overlapping roots and save rollback passed')
