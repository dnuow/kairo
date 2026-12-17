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
local function load_module(name,target)
    local path='kairo-modules/system/'..name..'.lua'
    local chunk
    target=target or env
    if setfenv then chunk=assert(loadfile(path));setfenv(chunk,target)
    else chunk=assert(loadfile(path,'t',target)) end
    chunk()
end
-- The real loader supplies contrast before Music. Keep the real implementation
-- isolated so other toolbar dependencies retain their deliberately small mocks.
local palette=setmetatable({X={},prefs=env.prefs,clamp=env.clamp},{__index=_G})
load_module('themes/colors',palette)
load_module('ui/components',palette)
X.readable_ink=assert(palette.X.readable_ink)
load_module('ui/hit_animation')
load_module('render/layout')
load_module('pages/music')
env.button=function(id,x,y,w,h,_,label,fn) env.hit(id,x,y,w,h,fn or noop) end
X.music_tags=function() return {} end
X.music_lyrics=function() return {} end

local labels, fills, faces, glyphs, bevels, settings, opened={},{},{},{},{},{},0
local is_idle, language, guest, pending, n=true,'English',nil,false,2
local counts={finish=0,cancel=0,commands=0}
env.idle=function() return is_idle end
env.mode='music'
env.back=function() counts.cancel=counts.cancel+1;env.mode='music' end
env.focused=function(id) return env.hover_id==id or env.focus_id==id end
env.rect=function(x,y,w,h,c) fills[#fills+1]={x=x,y=y,w=w,h=h,color=c} end
    env.bevel=function(x,y,w,h,top,bottom,profile) bevels[#bevels+1]={x=x,y=y,w=w,h=h,profile=profile} end
env.txt=function(x,y,caption) glyphs[#glyphs+1]={x=x,y=y,caption=caption} end
env.set_mode=function(m) env.mode=m end
env.mp.commandv=function() counts.commands=counts.commands+1 end
env.gp=function(_,d) return d end
X.press_feedback=function(id) return env.pressed_id==id and 1 or 0 end
X.language_text=function(j,e) return language=='Japanese' and j or e end
X.label=function(x,y,caption,size,fg,an,_,clip) labels[#labels+1]={x=x,y=y,caption=caption,size=size,fg=fg,an=an,clip=clip} end
X.micro_key_face=function(id,x,y,w,h,_,flag,sel) faces[id]={flag=flag,sel=sel};return 'EEEEEE',0 end
X.action_key_face=function(id,x,y,w,h,_,primary,profile)
    local fg=env.focused(id) and '111111' or 'EEEEEE'
    faces[id]={flag=profile,sel=primary,x=x,y=y,w=w,h=h,fg=fg};return fg,0
end
X.jam_music_media=function() return guest end
X.jam_can_control=function() return guest and guest.state.interactive end
X.jam_status_text=function() return 'TEST GUEST' end
X.jam_activity=function() return 'TEST GUEST' end
X.jam_choose_track=noop
X.draw_music_art=noop
X.row_surface=noop
X.music_meter_ink=function() return '888888' end
X.ui_text=function(_,label) return label end
X.setting_specs={music_auto_dj={id='auto'}}
X.setting_apply=function(spec,v)
    assert(spec==X.setting_specs.music_auto_dj and (v=='yes' or v=='no'))
    settings[#settings+1]=v;env.prefs.music_auto_dj=v
end
X.settings_search_finish=function() counts.finish=counts.finish+1;X.inline_setting=nil end
X.inline_begin=function(row,q,commit,_,text,placeholder,discard)
    opened=opened+1;X.inline_setting={row=row,text=q,discard=discard,commit=commit}
end
local tracks={{id=1,display_index=1,title='After Hours – Night Mix'},{id=2,display_index=2,title='Clear Water'}}
local function draw(w,h,scale)
    assert(env.layout(w,h))
    env.hits={};labels={};fills={};faces={};glyphs={};bevels={}
    X.draw_music()
    local by={}
    for _,hit in ipairs(env.hits) do
        if hit.id:find('music%-queue') or hit.id=='music-auto-dj' or hit.id=='jam-music-add' then
            assert(not by[hit.id],'duplicate toolbar hit: '..hit.id)
        end
        by[hit.id]=hit
    end
    return by,X.music_queue_geometry
end
X.music_queue_data=function()
    local all=n==2 and tracks or n==1 and {tracks[1]} or {}
    X.music_queue_cache={all=all,index=is_idle and -1 or 0}
    if pending then return {},0,0,true end
    if X.query=='Night' and #all>0 then return {tracks[1]},0,1,false end
    if X.query=='missing' then return {},0,0,false end
    return all,0,#all,false
end
local function label(caption)
    for _,l in ipairs(labels) do if l.caption==caption then return l end end
end
local function close_fill(x)
    for _,l in ipairs(fills) do if l.x==x.x and l.y==x.y and l.w==x.w and l.h==x.h then return l end end
end
local function center_x(t) return t.x+t.w/2 end
local function center_y(t) return t.y+t.h/2 end
local function dj_caption(on)
    if language=='Japanese' then return on and '自動選曲：オン' or '自動選曲：オフ' end
    return on and 'Auto DJ: ON' or 'Auto DJ: OFF'
end
local function check_dj_label(dj,on)
    local caption=assert(label(dj_caption(on)),'Auto DJ state belongs in one readable caption')
    assert(caption.x==center_x(dj) and caption.y==center_y(dj) and caption.an==5)
    assert(caption.size==10 and caption.fg==faces[dj.id].fg,'Use the common satin readable foreground, also on hover')
    assert(caption.clip[1]==dj.x+4 and caption.clip[3]==dj.x+dj.w-4)
    assert(X.text_width(caption.caption,caption.size,env.EN)<=caption.clip[3]-caption.clip[1])
    for _,b in ipairs(bevels) do
        assert(b.x<dj.x or b.x+b.w>dj.x+dj.w or b.y<dj.y or b.y+b.h>dj.y+dj.h,
            'Do not put a nested bezel or thumb inside the text-only button')
    end
    assert(env.X.pointer_target(dj.x,center_y(dj))==dj)
    assert(env.X.pointer_target(dj.x+dj.w-1,center_y(dj))==dj)
end
local sentinel=0
for _,d in ipairs({
    {1180,664,100,'English'},{960,540,100,'English'},{480,700,80,'English'},
    {480,700,120,'Japanese'},{560,360,120,'Japanese'},{960,540,80,'Japanese'}
}) do
    local w,h,ss=d[1],d[2],d[3]
    env.prefs.ui_scale=ss;env.prefs.music_auto_dj='no';language=d[4]
    X.music_pane='queue';X.query='';X.music_queue_searching=nil;X.inline_setting=nil
    env.hover_id=nil;env.focus_id=nil;env.pressed_id=nil
    local base,bg=draw(w,h)
    local dj=assert(base['music-auto-dj'])
    local clear_queue=assert(base['music-queue-clear-all'])
    local search=assert(base['music-queue-search'])
    check_dj_label(dj,false)
    assert(not label(dj_caption(true)))
    assert(dj.h==search.h and dj.h==clear_queue.h and dj.y==clear_queue.y and search.y==dj.y)
    assert(dj.x+dj.w+8==search.x and search.x+search.w+8==clear_queue.x,'Peers must sit on 8px gutters')
    assert(dj.x>bg.x+20 and clear_queue.x+clear_queue.w+9==bg.x+bg.w)
    for _,button in ipairs({dj,search,clear_queue}) do
        local face=faces[button.id]
        assert(face.flag=='home_satin' and not face.sel,'All outer header faces must be the same neutral satin')
        assert(face.y==button.y+1 and face.h==button.h-2 and face.w==button.w and face.x==button.x)
    end
    env.hover_id=dj.id
    local off_hover=draw(w,h)
    check_dj_label(off_hover[dj.id],false)
    env.hover_id=nil
    if language=='English' then
        if bg.w>=320 then assert(label('QUEUE') and label('2'),'Angled toolbar should retain queue count') end
    end
    dj.fn()
    assert(#settings==sentinel+1 and settings[#settings]=='yes' and counts.commands==0)
    local on=draw(w,h)
    assert(on[dj.id].w==dj.w and on[dj.id].x==dj.x)
    check_dj_label(on[dj.id],true)
    assert(not label(dj_caption(false)) and faces[dj.id].flag=='home_satin' and not faces[dj.id].sel)
    env.hover_id=dj.id
    local on_hover=draw(w,h)
    check_dj_label(on_hover[dj.id],true)
    env.hover_id=nil
    on[dj.id].fn()
    assert(#settings==sentinel+2 and settings[#settings]=='no' and counts.commands==0)
    sentinel=sentinel+2
    -- Open blank search with the header, then use only the flat inline close.
    local before=opened
    search.fn()
    assert(opened==before+1 and X.inline_setting and X.music_queue_searching)
    local blank=draw(w,h)
    local open_dj,open_clear=blank[dj.id],blank[clear_queue.id]
    assert(open_dj.x+open_dj.w+8==open_clear.x and open_clear.x==clear_queue.x)
    assert(faces[open_dj.id].flag=='home_satin' and faces[open_dj.id].h==faces[open_clear.id].h)
    local blank_clear=assert(blank['music-queue-clear'],'Open blank search needs a pointer exit')
    assert(not blank['music-queue-search'],'Do not display a second clear/search action while the field shows')
    assert(not faces[blank_clear.id] and not close_fill(blank_clear),'At rest show a glyph, not a nested outlined box')
    local bx=assert(blank['music-queue-input'])
    assert(blank_clear.y==bx.y+2 and blank_clear.h==20 and blank_clear.w==20)
    assert(bx.x+bx.w==blank_clear.x)
    assert(env.X.pointer_target(blank_clear.x,center_y(blank_clear))==blank_clear)
    assert(env.X.pointer_target(blank_clear.x-1,center_y(blank_clear))==bx)
    local glyph
    for _,c in ipairs(glyphs) do if c.caption=='×' and c.x==center_x(blank_clear) then glyph=c end end
    assert(glyph and glyph.y==center_y(blank_clear),'Clear glyph must be centered in its target')
    env.hover_id=blank_clear.id;local hot=draw(w,h);assert(close_fill(hot[blank_clear.id]))
    env.hover_id=nil;env.focus_id=blank_clear.id;local focus=draw(w,h);assert(close_fill(focus[blank_clear.id]))
    env.focus_id=nil;env.pressed_id=blank_clear.id;local press=draw(w,h);assert(close_fill(press[blank_clear.id]))
    env.pressed_id=nil
    blank_clear.fn()
    assert(X.query=='' and X.music_queue_searching==nil and X.inline_setting==nil)
    X.query='Night';X.music_queue_searching=true
    local filtered,fg=draw(w,h)
    assert(fg.total==1 and not filtered['music-queue-search'])
    if language=='English' and fg.w>=320 then assert(label('1 / 2')) end
    assert(filtered[clear_queue.id].x==clear_queue.x and filtered[clear_queue.id].y==clear_queue.y)
    local filtered_clear=assert(filtered[blank_clear.id])
    X.music_queue_offset=2
    filtered_clear.fn()
    assert(X.query=='' and X.music_queue_offset==0 and env.mode=='music' and counts.commands==0)
    filtered[clear_queue.id].fn()
    assert(env.mode=='music-queue-clear' and counts.commands==0,'Clear queue can open confirmation only')
    X.music_queue_clear_rows()[1].fn()
    assert(counts.cancel>0 and env.mode=='music' and counts.commands==0)
end
-- Resize a previously open field below its display threshold: no floating editor hit, close remains.
X.query='Night';X.music_queue_searching=true
env.prefs.visualizer='Internal';X.visualizer_owned=true;is_idle=false
local short,sg=draw(400,360)
assert(sg.h<92,'test fixture must actually be shorter than the search threshold')
assert(not short['music-queue-input'] and not short['music-queue-search'])
local fallback=assert(short['music-queue-clear'])
assert(fallback.y==short['music-auto-dj'].y and fallback.h==20)
fallback.fn()
local short_closed=draw(400,360)
assert(not short_closed['music-queue-clear'] and not short_closed['music-queue-search'])
env.prefs.visualizer='Off';X.visualizer_owned=nil;is_idle=true
-- Pending and no-match states still permit input and a unique non-destructive clear.
for _,p in ipairs({false,true}) do
    X.music_queue_searching=true;X.query=p and 'Night' or 'missing';pending=p
    local matches,geom=draw(1180,664)
    assert(geom.total==0 and matches['music-queue-input'] and matches['music-queue-clear'])
    assert(not matches['music-queue-search'] and not matches['music-track1'])
    matches['music-queue-clear'].fn()
    assert(counts.commands==0 and env.mode=='music')
end
pending=false;is_idle=false;n=1
assert(not draw(1180,664)['music-queue-clear-all'],'Current track alone is not a clearable queue')
-- Measure the actual small ASS fallback bars, using real theme colors and contrast.
local saved_mix,saved_gb=env.mix,env.gb
env.mix=palette.mix
env.C.panel,env.C.chrome,env.C.jade='152019','203026','B3CF9A'
local function meter(paused)
    env.gb=function(k,d) if k=='pause' then return paused end return saved_gb(k,d) end
    local rows=draw(1180,664)
    local hit=assert(rows['music-track1'])
    local bars={}
    for _,fill in ipairs(fills) do
        local offset=fill.x-hit.x
        if fill.w==2 and (offset==9 or offset==13 or offset==17) and fill.y+fill.h/2==hit.y+hit.h/2 then
            assert(not bars[offset],'one paint per meter bar')
            bars[offset]=fill
        end
    end
    return assert(bars[9]),assert(bars[13]),assert(bars[17])
end
local left,middle,right=meter(false)
local pl,pm,pr=meter(true)
assert(left.h==8 and middle.h==13 and right.h==6,'playing meter geometry')
assert(pl.h==3 and pm.h==3 and pr.h==3,'paused meter shows only fixed dots')
local expected=palette.mix(env.C.jade,'FFFFFF',.38)
assert(left.color==expected and middle.color==expected and right.color==expected,'meter uses readable theme accent')
assert(pl.color==expected and pm.color==expected and pr.color==expected,'paused dots keep the exact playing accent')
env.mix,env.gb=saved_mix,saved_gb
env.C.panel,env.C.chrome,env.C.jade=nil,nil,nil
is_idle=true;n=0
assert(not draw(1180,664)['music-queue-clear-all'],'Empty queue does not offer a destructive hit')

-- Guest search does not offer the two local actions; a guest who can offer
-- tracks still gets the independent Add track target in both search states.
is_idle=true;n=2
guest={state={queue=tracks,status='paused',interactive=true,can_offer=true}}
X.query='';X.music_queue_searching=nil
local room=draw(480,700)
assert(room['jam-music-add'] and room['music-queue-search'])
assert(not room['music-auto-dj'] and not room['music-queue-clear-all'])
X.query='Night';X.music_queue_searching=true
room=draw(480,700)
assert(room['jam-music-add'] and room['music-queue-clear'] and not room['music-queue-search'])
assert(not room['music-auto-dj'] and not room['music-queue-clear-all'])
guest.state.can_offer=false;guest.state.interactive=false
room=draw(480,700)
assert(not room['jam-music-add'] and not room['music-auto-dj'] and not room['music-queue-clear-all'])
assert(room['music-queue-clear'] and not room['music-queue-search'])
print('Music toolbar passed text-only ON/OFF centering/contrast, rest/hover, 80/100/120, both hit edges, flat search, pending and confirmation')
