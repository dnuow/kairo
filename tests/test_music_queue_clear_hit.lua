-- Render the real Music queue into a synthetic hit map; no profile or audio is opened.
local function noop() end
local env=setmetatable({X={},prefs={visualizer='Off',language='English only'},
    C=setmetatable({},{__index=function() return '888888' end}),
    mode='music',shift=0,layers={},EN='EN',JP='JP',NUM='NUM',THIN='THIN',
    input_mode='mouse',W=960,H=540,hits={},anim={},mp={get_time=function() return 1 end}}, {__index=_G})
local X=env.X
env.clamp=function(v,a,b) return math.max(a,math.min(b,v)) end
env.idle=function() return true end
env.gp=function(_,default) return default end
env.gn=env.gp;env.gb=env.gp
env.set_mode=function(mode) env.mode=mode end
env.names=function(_,label) return '\\1'..label end
env.mix=function(color) return color end
env.rgb=env.mix
env.tween=function(_,value) return value end
env.clock=function(value) return tostring(value) end
for _,name in ipairs({'grad','txt','rect','bevel','icon','add','home'}) do env[name]=noop end
for _,name in ipairs({'apply_video_margins','jam_music_media','jam_open','label','shadow','scrollbar',
    'divider','row_glyph','action_glyph','icon_button_label','timer_text','inline_field',
    'favorite_current_active','music_shuffle_active','settings_search_finish'}) do X[name]=noop end
X.action_key_face=function() return 'FFFFFF',0 end
X.button_face=function() return 'FFFFFF',nil,0 end
X.micro_key_face=X.action_key_face
X.bevel_shadow_strength=function() return 0 end
X.key_caption=noop
X.legible=function() return 'FFFFFF' end
X.ui_icon=function() return true end
X.control_icon_size=function() return 12 end
X.text_width=function(s,size) return #s*size/2 end
X.text_field_size=function() return 12 end
X.language_text=function(_,label) return label end
X.wrap_readable=function(text) return {text} end
X.utility_icons_fit=function() return true end
X.queue_details=function() return '' end
X.motion_ms=function() return 0 end
X.press_feedback=function() return 0 end
env.focused=function() return false end
local function load_module(name)
    local path='kairo-modules/system/'..name..'.lua'
    local chunk
    if setfenv then chunk=assert(loadfile(path));setfenv(chunk,env)
    else chunk=assert(loadfile(path,'t',env)) end
    chunk()
end
load_module('ui/hit_animation')
load_module('render/layout')
load_module('pages/music')
env.button=function(id,x,y,w,h,_,label,fn) env.hit(id,x,y,w,h,fn or noop) end
X.music_tags=function() return {} end
X.music_lyrics=function() return {} end
local track={id=1,display_index=1,title='Needle'}
X.music_queue_data=function()
    X.music_queue_cache={all={track}}
    return {track},0,nil,false
end
for _,width in ipairs({480,960}) do
    assert(env.layout(width,540))
    X.music_pane='queue'
    X.query='Needle';X.music_queue_searching=true
    env.mode='music';env.hits={}
    X.draw_music()
    local by_name={}
    for _,target in ipairs(env.hits) do by_name[target.id]=target end
    local field=assert(by_name['music-queue-input'])
    local clear=assert(by_name['music-queue-clear'])
    local destructive=assert(by_name['music-queue-clear-all'])
    -- No dead space where the two control faces meet.
    assert(field.x+field.w==clear.x,'Query input intercepts Clear search')
    assert(clear.w==20 and clear.h==20 and clear.y==field.y+2)
    assert(destructive.y<field.y,'Destructive Clear queue stays in its own toolbar slot')
    assert(X.pointer_target(clear.x-1,clear.y+1)==field)
    local left_edge=X.pointer_target(clear.x,clear.y+1)
    assert(left_edge==clear and X.pointer_target(clear.x+2,clear.y+1)==clear)
    X.music_queue_offset=2
    assert(left_edge.fn)
    left_edge.fn()
    assert(X.query=='' and X.music_queue_searching==nil and X.music_queue_offset==0)
    assert(env.mode=='music','Clearing search must never enter queue deletion')
    destructive.fn()
    assert(env.mode=='music-queue-clear','Clear queue remains a distinct confirmation action')
    -- An open, empty editor keeps the same edge and can close with the mouse.
    env.mode='music';env.hits={};X.music_queue_searching=true
    X.draw_music()
    local open,close
    for _,target in ipairs(env.hits) do
        if target.id=='music-queue-input' then open=target end
        if target.id=='music-queue-clear' then close=target end
        assert(target.id~='music-queue-search','Open search must have only one clear/close route')
    end
    assert(open and close and open.x==field.x and open.x+open.w==close.x)
    close.fn()
    assert(X.music_queue_searching==nil and X.query=='')
end
print('Music queue Clear search: left edge, blank field exit and separate delete confirmation at 480/960 passed')
