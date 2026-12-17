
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

local contexts={{480,700},{960,540}}
for _,size in ipairs(contexts) do
    local e,X,keys,forced=world()
    assert(e.layout(size[1],size[2]))
    art(e,X)
    e.os={getenv=function() return nil end,date=os.date}
    e.prefs.language="English only";e.allowed={};e.stored={};e.ext={mp4=true,flac=true};e.playlist_ext={};e.audio_ext={flac=true}
    e.join=function(dir,n) return dir:gsub('/$','')..'/'..n end
    e.parent=function(dir) if dir=='C:/Synthetic' then return 'C:/' end end
    e.present_location=function(path) return path end
    e.label=function(_,text) return text end
    e.row=function(title,sub,fn,value) return {title=title,sub=sub,fn=fn,value=value} end
    e.empty_check=false
    e.utils={readdir=function(path,kind)
        if path=='C:/Synthetic' then return kind=='dirs' and {'Alpha','Gamma'} or {'Beta.flac','Other.mp4'} end
        return {}
    end,file_info=function() return {size=12} end}
    X.cached_info=function() return {size=12} end;X.library={roots={'D:/Fixture'}};X.system_drives=function() return {'C:/','D:/'} end
    X.action_glyph=noop;X.text_field_size=function() return 12 end
    X.text_field_layout=function(q,_,_,x,y,w,h) return {value=q,caret=x,size=12} end
    X.text_field_click=function(g,x) assert(g and x);e.clicked=true end
    X.match=function(v) return tostring(v):lower():find((X.query or ''):lower(),1,true)~=nil end
    X.empty_pane=function(_,_,_,_,_,msg) e.empty_check=msg end

    e.load_module('pages/lists')
    e.extract('pages/media_navigation','X.file_browser={','function X.browser_file_actions()')
    e.set_mode('file-browser')
    e.idle=function() return true end
    local function draw() e.hits={};X.draw_file_browser() end
    local function typeq(q) for ch in q:gmatch('.') do forced[ch]() end end
    X.file_browser_scan('C:/Synthetic')
    draw()
    assert(byid(e,'row5') and not byid(e,'file-filter-input'),'unchanged default view')
    local base_slots=X.file_browser_capacity()
    byid(e,'soft3').fn()
    assert(X.inline_setting,'footer starts editor')
    draw()
    assert(byid(e,'file-filter-input'),'active File Browser filter must have visible input & caret')
    assert(X.file_browser_capacity()<=base_slots,'search gets dedicated vertical space')
    assert(byid(e,'file-filter-input').y+byid(e,'file-filter-input').h<=byid(e,'row1').y,'search cannot cover row')
    byid(e,'file-filter-input').fn(20)
    assert(e.clicked,'click places caret in shared field')
    typeq('beta');draw()
    local match=X.file_browser_rows()
    assert(#match==2 and match[1].browser_kind=='up' and match[2].title=='Beta.flac','actual nested filtering retains Parent')
    forced.DOWN()
    assert(e.sel==2 and not X.inline_setting and X.file_browser.dir=='C:/Synthetic','Down focuses matching file without opening it')
    draw();assert(byid(e,'file-filter-clear'),'committed filter can be cleared')
    byid(e,'file-filter-clear').fn()
    draw();assert(X.query=='' and not byid(e,'file-filter-input') and #X.file_browser_rows()==5,'clear restores unfiltered rows')

    X.search();typeq('zz');draw()
    assert(e.empty_check=='No matching folders or media files','no matches explains while Parent available')
    assert(#X.file_browser_rows()==1 and X.file_browser_rows()[1].browser_kind=='up','Parent survives no matches')
    forced.DOWN();assert(X.inline_setting and X.query=='zz','no match Down does not navigate or lose editor')
    forced.ESC();assert(X.query=='' and not X.inline_setting,'escape resets current filter')
    X.search();typeq('alpha');draw()
    forced.TAB();assert(X.collection_focus=='file-filter-clear','Tab reaches clear after committing')
    draw();assert(seek_focus(X,'file-filter-input',keys['collection-actions-back']))
    keys.enter();assert(X.inline_setting)
    draw();forced['Shift+TAB']()
    assert(X.collection_focus and X.collection_focus~='file-filter-input','reverse Tab reaches prior control')

    X.search();typeq('a');draw()
    X.file_browser_scan(nil);draw()
    assert(X.query=='' and not X.inline_setting and not byid(e,'file-filter-input'),'changing folder retires old filter')
    byid(e,'soft3').fn()
    typeq('d');draw()
    assert(X.query=='d' and #X.file_browser_rows()==2 and byid(e,'file-filter-input'),'root location filter works')
    forced.DOWN()
    assert(e.sel==1 and X.file_browser.dir==nil and not X.inline_setting,'root matching result focus does not open it')
end
print('File Browser Filter: confirmed on exact 480/960 layouts with real row filtering, mouse and keyboard navigation, clear/escape and directory changes.')
