
local root='kairo-modules/system/'
local function noop() end
local function world()
    local keys, forced, names, events={},{},{},{}
    local e=setmetatable({mode='home',sel=1,offset=0,category=1,W=960,H=540,shift=0,
        cats={{e='General',rows={{k='sample'}}}},
        list_names={library=true,history=true,['setting-search']=true,['global-search']=true,jams=true,['watch-queue']=true},
        prefs={ui_scale=100,visualizer='Off',volume_step=2}, EN='EN',
        X={query='',settings_positions={},shown={},icon_shown={},browser={focus='content',nav=1,view='all',stack={}}},
        hits={},anim={}, C=setmetatable({},{__index=function() return '888888' end}), input_mode='keyboard',
        idle=function() return false end, gb=function(_,d) return d end,
        gp=function(_,d) return d end, gn=function(_,d) return d end,
        clamp=function(v,a,b) return math.min(b,math.max(a,v)) end,
        rect=noop,grad=noop,perf_toggle=noop,open_media=noop,
        toast=function(msg) events[#events+1]={'toast',msg} end,
    },{__index=_G})
    local X=e.X
    e.mp={
        add_key_binding=function(_,name,fn) keys[name]=fn end,
        add_forced_key_binding=function(key,name,fn) forced[key]=fn;names[name]=key end,
        remove_key_binding=function(name) local k=names[name];if k then forced[k]=nil;names[name]=nil end end,
        register_script_message=noop,
        set_property_bool=noop,set_property=noop,
        get_time=function() return 1 end,
        commandv=function(...) events[#events+1]={...} end,
        command=function(text) events[#events+1]={text} end
    }
    for _,k in ipairs({'sound','wake','invalidate','apply_video_margins','remember_settings_tab','settings_store',
        'optical_sheen','label','row_surface','scroll_selection','reset_ime_position','abort_thumbnail','reset_osd_overlay','trim_memory'}) do X[k]=noop end
    X.motion_ms=function() return 0 end
    X.language_text=function(_,s) return s end; X.legible=function() return 'FFFFFF' end
    X.ui_text=function(s) return s end
    X.watch_media=function() return nil end;X.jam_music_media=function() return nil end
    X.is_file=function() return false end
    e.normalized=function(s) return s end
    e.mix=function(c) return c end
    e.rgb=e.mix;e.add=noop
    function e.load_module(name)
        assert(loadfile(root..name..'.lua','t',e))()
    end
    function e.extract(name,first,last,suffix)
        local f=assert(io.open(root..name..'.lua','rb'));local s=f:read('*a');f:close()
        local a=assert(s:find(first,1,true))
        local b=last and assert(s:find(last,a+#first,true)) or #s+1
        return assert(load(s:sub(a,b-1)..(suffix or ''),'@'..name,'t',e))()
    end
    for _,n in ipairs({'pages/settings','pages/home','ui/navigation','render/layout','ui/hit_animation','input/navigation','input/bindings'}) do e.load_module(n) end
    return e,X,keys,forced,events
end

local function art(e,X)
    e.frame=function() return 10,10 end
    e.clock=function(n) return '00:'..(n or 0) end
    e.names=function(_,en) return en,nil,'EN' end
    for _,k in ipairs({'txt','icon','polygon','bevel','pair'}) do e[k]=noop end
    for _,k in ipairs({'shadow','panel_light','row_edges','hover_coat','optical_sheen','scrollbar',
        'recent_card_progress','finished_gradient','empty_pane','thumb','nav_face','section_face','divider'}) do X[k]=noop end
    X.page_size=function() return e.W-28,e.H-24 end
    X.key_face=function() return 'FFFFFF','DDDDDD' end
    X.action_key_face=function() return 'FFFFFF',0 end
    X.text_height=function(n) return n end;X.pair_height=X.text_height
    X.text_width=function(s,n) return #s*n*.5 end
    X.bevel_shadow_strength=function() return 0 end
    X.utility_icons_fit=function() return true end
    X.ui_icon=function() return true end
    X.key=function(s) return s or '' end
    X.basename=function(s) return s:match('[^/]+$') or s end
    X.role_soft=function(x,y,w,entries,h)
        for i,item in ipairs(entries) do e.hit('soft'..i,x+i*60,y,52,h,item[3]) end
    end
end
local function seek_focus(X,key,callback)
    for i=1,60 do
        if X.collection_focus==key then return true end
        callback()
    end
    return X.collection_focus==key
end
local function byid(e,id)
    for _,hit in ipairs(e.hits) do if hit.id==id then return hit end end
end
for _,size in ipairs({{960,540},{480,700}}) do
    local e,X,keys=world();assert(e.layout(size[1],size[2]));art(e,X)
    local called,scanned,opened
    e.recent=function(item) called=item.path end
    e.history={{path='C:/Synthetic/first.flac',pos=10,duration=40}}
    X.recent_entries=function(_,_,_,_,source)
        return {{title='Synthetic track',kind='Music',progress=.25,item=(source or e.history)[1]}}
    end
    local function home_draw() e.hits={};e.draw_home() end
    home_draw()
    assert(byid(e,'recent-tab-Music') and byid(e,'recent1') and byid(e,'library'))
    assert(seek_focus(X,'recent-tab-Music',keys.panel),'Home Recent actions must be reachable from keyboard')
    keys.enter();assert(X.recent_filter=='Music')
    home_draw()
    assert(seek_focus(X,'recent1',keys.panel))
    keys.enter();assert(called=='C:/Synthetic/first.flac')
    called=nil
    e.history[1]={path='C:/Synthetic/other.flac',pos=20,duration=40}
    home_draw();keys.enter()
    assert(not called and not X.collection_focus,'Reused ordinal must not play newly rendered different media')
    assert(seek_focus(X,'recent1',keys.panel));keys.enter();assert(called=='C:/Synthetic/other.flac')
    assert(seek_focus(X,'library',keys['collection-actions-back']),'Reverse Tab reaches View history')
    X.collection_focus=nil;e.sel=7;keys.enter();assert(e.mode=='settings')
    e.home();assert(e.sel==7,'Returning to Home retains the launch tile')
    e.os={getenv=function() return nil end,date=os.date}
    e.allowed={};e.stored={}
    e.load_module('pages/lists')
    e.prefs.pinned_folders={'C:/Synthetic/Pinned'}
    X.file_browser={dir='D:/Synthetic/Current',entries={},roots={},sort_by='name',descending=false}
    X.library={roots={}}
    X.system_drives=function() return {'C:/','D:/'} end
    X.file_browser_go=function() opened='path' end
    X.file_browser_scan=function(p) scanned=p;X.file_browser.dir=p end
    X.file_browser_rows=function()
        return {{title='Synthetic folder',browser_kind='folder',browser_path='C:/Synthetic/Folder',fn=noop}}
    end
    e.set_mode('file-browser')
    e.idle=function() return true end
    local function file_draw() e.hits={};X.draw_file_browser() end
    file_draw()
    assert(byid(e,'fileloc1') and byid(e,'file-path') and byid(e,'file-sort-size'))
    keys.panel()
    assert(e.mode=='file-browser','Tab must not leave File Browser')
    assert(seek_focus(X,'fileloc1',keys.panel))
    keys.enter();assert(scanned=='C:/Synthetic/Pinned')
    file_draw()
    assert(seek_focus(X,'file-sort-size',keys.panel))
    keys.enter();assert(X.file_browser.sort_by=='size' and X.file_browser.descending)
    assert(seek_focus(X,'file-path',keys['collection-actions-back']));keys.enter();assert(opened=='path')
    assert(seek_focus(X,'fileloc1',keys.panel))
    scanned=nil;e.prefs.pinned_folders={'D:/Synthetic/New Pin'};file_draw()
    keys.enter();assert(not scanned and not X.collection_focus,'Reused sidebar slot must not navigate to a different location')
    X.file_browser.dir=nil;file_draw()
    for i=1,20 do
        keys.panel();assert(X.collection_focus~='soft4','Unavailable Pin should not trap focus')
    end
    e.hits={};keys.panel();assert(e.mode=='file-browser' and not X.collection_focus,'No stale target during resize')
end
print('Home Recent/File Browser visible keyboard targets at 480/960, reverse traversal, stable identity, preserved Home tile, and disabled Pin')
