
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
    local e,X,keys=world();e.mode='library';assert(e.layout(size[1],size[2]))
    e.load_module('library/organization')
    local rows={}
    local selected
    local function draw(n,i)
        rows={}
        for row=1,n do
            rows[row]={title='Action '..row,fn=function() selected=row end}
        end
        X.context={title='Synthetic album'}
        X.library_popup={sel=i,rows=rows,x=e.W*.42,y=112}
        X.draw_library_popup()
    end
    draw(5,1)
    assert(e.hits[2].y==e.hits[1].y and e.hits[2].x>e.hits[1].x)
    assert(e.hits[3].y>e.hits[1].y and e.hits[3].x==e.hits[1].x)
    keys.right()
    assert(X.library_popup and X.library_popup.sel==2,'Right follows drawn column rather than closing')
    keys.right();assert(X.library_popup.sel==2)
    keys.down();assert(X.library_popup.sel==4)
    keys.down();assert(X.library_popup.sel==5,'Down reaches nearest cell in partial last row')
    keys.down();assert(X.library_popup.sel==5)
    keys.up();assert(X.library_popup.sel==3)
    keys.left();assert(X.library_popup.sel==3,'Edge left does not wrap or dismiss')
    keys.right();assert(X.library_popup.sel==4)
    keys.enter();assert(selected==4 and not X.library_popup,'Enter invokes precisely focused action')
    draw(4,1)
    assert(e.hits[1].x==e.hits[2].x and e.hits[2].y>e.hits[1].y)
    keys.right();assert(X.library_popup.sel==1)
    keys.up();assert(X.library_popup.sel==1)
    keys.down();assert(X.library_popup.sel==2)
    keys.back();assert(not X.library_popup,'Escape still dismisses')
end
print('Library popup matches drawn grid and single column, 480/960, partial rows, focused Enter, and Escape')
