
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

for _,size in ipairs({{960,540},{480,700}}) do
    local e,X,keys,forced=world()
    local im=false
    e.mp.get_property_native=function(k) if k=='input-ime' then return im end end
    e.mp.set_property_native=function(k,v) assert(k=='input-ime');im=v;return true end
    e.mp.get_property_number=function(_,fallback) return fallback end
    e.mode='global-search';assert(e.layout(size[1],size[2]))
    e.list_names['global-search']=true
    e.extract('pages/lists','local inline_search_row={}','function X.draw_inline_search_bar')
    e.extract('pages/media_navigation','function X.global_search_build(q)','function X.global_search_prompt()')
    X.library={files={}};for i=1,1001 do X.library.files[i]={title='Synthetic track '..i} end
    X.catalog_files=function() return X.library.files end
    local current
    X.schedule_catalog_work=function(_,is_current) current=is_current end
    e.search_results=function(q) return {{title=q}} end
    X.global_query='latest';X.global_results=X.global_search_build(X.global_query)
    assert(X.search_request and current())
    e.sel=3;e.offset=2;X.query='unrelated Library query'
    keys['clear-search']()
    assert(X.global_query=='' and not X.search_request and not current(),'Global clear must cancel the actual visible pending query')
    assert(e.sel==1 and e.offset==0 and X.query=='unrelated Library query' and #X.global_results==0)
    local library_used=false
    e.hits={
        {id='global-search-input',x=4,y=5,w=130,h=30,fn=function() X.inline_search_begin(true) end},
        {id='global-library',x=145,y=5,w=90,h=30,fn=function() library_used=true end},
        {id='global-back',x=245,y=5,w=54,h=30,fn=noop},
    }
    keys.panel();assert(X.collection_focus=='global-search-input','Tab visits real visible rail')
    keys.enter();assert(X.inline_setting and im)
    forced.ANY_UNICODE({key_text='music'})
    assert(X.global_query=='music' and current())
    forced['Ctrl+Shift+f']();assert(X.global_query=='music' and im,'Editor owns composition keys')
    forced.TAB()
    assert(not X.inline_setting and not im and X.collection_focus=='global-library')
    keys.enter();assert(library_used and not X.inline_setting)
    keys.panel();assert(X.collection_focus=='global-back')
    keys.panel();assert(not X.collection_focus)
    keys.panel();keys.enter()
    forced['Shift+TAB']()
    assert(not X.collection_focus and not X.inline_setting,'Reverse returns to results')
    e.hits={{id='global-library',x=145,y=5,w=0,h=0,fn=function() error('Invisible target') end}}
    keys.panel();assert(not X.collection_focus)
    e.mode='setting-search';X.settings_query='engine'
    X.settings_search_origin={row=4,offset=2};X.settings_search_cursor=6
    keys['clear-search']()
    assert(X.settings_query=='' and X.settings_last_query=='' and X.settings_search_cursor==0)
    assert(e.sel==4 and e.offset==2)
    e.mode='library';X.query='library'
    keys['clear-search']();assert(X.query=='' and e.sel==1 and e.offset==0)
end
print('Global/Settings clear targets real state and retires pending query; visible header focus, 480/960, Shift+Tab, composition protected')
