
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

local e,X,keys,forced,events=world()
e.mode='music';e.load_module('pages/music')
local rows={{id=7,display_index=1,current=true},{id=8,display_index=2}}
X.music_queue_data=function() return rows,0 end
X.music_queue_geometry={count=2,offset=0,top=0}
X.music_lyric_geometry={first=9,total=40,count=4,h=90,timed=true}
e.layout(480,540);assert(X.music_geometry().tabs_y)
X.select_music_pane('lyrics')
keys.down()
assert(X.lyric_manual and X.lyric_scroll==9 and #events==0,'Portrait routes to Lyrics')
e.layout(960,540);assert(not X.music_geometry().tabs_y)
keys.down()
assert(X.lyric_scroll==10 and #events==0,'Wide must scroll focused Lyrics without changing volume')
keys.up();assert(X.lyric_scroll==9 and #events==0)

local found,paint
for i=1,40 do
    local name,fn=debug.getupvalue(X.draw_music,i)
    if name=='draw_lyrics' then paint=fn;break end
end
assert(paint,'draw the real Lyrics pane, without opening a player')
local lines={}
for i=1,40 do lines[i]={text='synthetic lyric',time=i} end
X.music_lyrics=function() return lines,false end
X.bevel_shadow_strength=function() return 0 end
X.focus_ring=function(x,y,w,h) found={x,y,w,h} end
X.shadow=noop;X.scrollbar=noop;X.finished_gradient=noop;e.bevel=noop
paint(5,10,210,96,'',0,false,nil,0,nil)
assert(found and found[1]==7 and found[2]==12 and found[3]==206 and found[4]==92)

keys.panel()
assert(not X.music_queue_focus and not X.music_lyrics_focused())
keys.down()
assert(events[#events][1]=='add' and events[#events][2]=='volume','Normal transport still owns volume keys')
keys.panel()
assert(X.music_queue_focus and not X.music_lyrics_focused())
keys.down()
assert(X.music_queue_selected_id==8,'Queue arrows still move stable queue selection')
local before=#events
keys.panel()
assert(X.music_lyrics_focused() and not X.music_queue_focus)
keys.down()
assert(#events==before)
keys.panel();keys.panel()
assert(X.music_queue_focus)
X.music_lyric_geometry={first=1,total=0,count=0,h=96}
keys.panel()
assert(not X.music_queue_focus and not X.music_lyrics_focused(),'An empty wide Lyrics panel is not a dead keyboard stop')
print('Music Lyrics keyboard focus survives portrait/wide, paints the focus ring, and leaves volume/queue/empty states intact')
