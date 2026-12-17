local env=setmetatable({X={},prefs={},EN='EN',JP='JP'}, {__index=_G})
local function load_module(p)
 local f
 if setfenv then f=assert(loadfile(p));setfenv(f,env) else f=assert(loadfile(p,'t',env)) end
 f()
end
load_module('kairo-modules/system/ui/components.lua')
local X=env.X
local pos,text={},{}
X.text_width=function() return 34 end
X.ui_icon=function(icon,x,y,size) pos[#pos+1]={icon=icon,x=x,y=y,size=size};return true end
X.label=function(x,y,label,size,_,an,_,clip) text[#text+1]={x=x,y=y,label=label,size=size,an=an,clip=clip} end
X.icon_button_label('queue',10,10,100,26,'Queue','FFFFFF',false)
X.icon_button_label('queue',10,10,100,26,'Queue','FFFFFF',false,nil,1.5)
assert(pos[2].y==pos[1].y+1.5 and pos[2].x==pos[1].x and pos[2].size==pos[1].size)
assert(text[1].y==text[2].y and text[1].x==text[2].x and text[1].label==text[2].label)
X.icon_button_label('queue',10,10,100,26,'Queue','FFFFFF',false,true,1.5)
assert(#pos==2 and text[3].y==text[2].y,'the bitmap fallback and text are unchanged')
X.icon_button_label('trash',10,10,100,26,'Remove','FFFFFF',false)
assert(pos[3].y==pos[1].y,'all existing callers and other icons retain their geometry')
print('Opt-in bitmap optical offset leaves captions, anchors, icon size and fallback unchanged')

-- Render the real Online Media deck into a synthetic paint/hit map.
local function noop() end
pos={};env.hits={};env.prefs.bevel_strength=50
local calls={}
X.page_size=function() return 800,540 end
env.frame=function() return 0,0 end
env.clamp=function(v,a,b) return math.max(a,math.min(b,v)) end
env.mix=function(v) return v end
env.focused=function() return false end
env.tween=function(_,v) return v end
env.C=setmetatable({},{__index=function() return '778877' end})
env.rect,env.grad,env.txt,env.polygon,env.back=noop,noop,noop,noop,noop
env.hit=function(id,x,y,w,h,fn) env.hits[#env.hits+1]={id=id,x=x,y=y,w=w,h=h,fn=fn} end
env.input_mode='mouse';env.mx=-5;env.my=-5;env.offset=0;env.shift=0
X.ui_text=function(v) return v end
X.online_format_label=function() return 'Best quality' end
X.online_quality_width=function() return 128 end
X.legible=function(c) return 'FFFFFF' end
X.inline_field=function() return true end
X.language_text=function(_,en) return en end
X.action_key_face=function() return 'FFFFFF',0 end
X.micro_key_face=X.action_key_face
X.online_display=function(_,title) return title end
X.layout={finish=function() return {rim=1} end,capacity=function()return 1 end,list=noop,surface=function(a,b)return a,b end}
X.bevel_shadow_strength=function() return 0 end
X.utility_icons_fit=function() return true end
X.finished_gradient,X.panel_light,X.scrollbar,X.role_soft,X.draw_choice_dropdown=noop,noop,noop,noop,noop
X.icon_button_label=function(icon,x,y,w,h,caption,ink,compact,skip,dy) calls[#calls+1]={icon=icon,dy=dy} end
load_module('kairo-modules/system/pages/decks.lua')
X.online_rows=function() return {{url='https://example.invalid/fixture',tag='STREAM',title='Synthetic stream',fn=noop}} end
X.draw_online_deck()
local queue_calls=0
for _,c in ipairs(calls) do
 if c.icon=='queue' then queue_calls=queue_calls+1;assert(c.dy==1.5,'Both Online Queue controls need the same optical correction')
 else assert(not c.dy,'Other glyphs and labels must not shift') end
end
assert(queue_calls==2,'Toolbar and Recent Streams actions are separate')
print('Actual Online Media toolbar and row both opt in; other icons remain unchanged')
