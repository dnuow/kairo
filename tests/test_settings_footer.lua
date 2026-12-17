-- Run from the repository root: lua tests/test_settings_footer.lua
-- Exercise the real settings renderer and ASS text/localization path. Only the
-- surrounding geometry, controls and mpv services are replaced with inert stubs.
X = {}
prefs = {language='English only', text_scale=100, density='Compact'}
dofile('kairo-modules/system/locales/strings.lua')
dofile('kairo-modules/system/locales/pt.lua')
dofile('kairo-modules/system/render/ass_surfaces.lua')
local actual_txt=txt
dofile('kairo-modules/system/pages/settings.lua')
dofile('kairo-modules/system/render/layout.lua')

local function noop() end
function clamp(v,lo,hi) return math.max(lo,math.min(hi,v)) end
function rgb(value) return value end
function mix(a) return a end
X.font_face=function(face,bold) return face,bold end
W,H,shift,EN,NUM,JP,THIN=960,540,0,'Test font','Test font','Test font','Thin font'
C={mute='888888',deep='000000',edge='333333',chrome='999999',panel='222222',jade='AABBCC',pearl='FFFFFF',line='444444',lcd='CCCCCC'}
frame=function() return 0,0 end
rect,grad,pair,hit=noop,noop,noop,noop
X.adaptive_height=function() return 488 end
X.base_settings_capacity=function() return 9 end;X.settings_capacity=X.base_settings_capacity
X.settings_search_field=noop
X.settings_store=noop
X.bevel_shadow_strength=function() return 1 end
X.hover_coat=noop
X.focus_ring=noop
local info_x,checked
X.setting_help=function(_,x) info_x=x end
X.setting_kind=function() return 'read-only' end
X.scrollbar=noop
local footer_items
X.role_soft=function(_,_,_,items) footer_items=items end
X.resettable=function() return false end
X.category_offset=0
X.portrait_layout=false
displayval=function() return 'Automatic (safe)' end
tween=function() return 0 end
input_mode='keyboard'
settings_focus='rows'
category=1
local rows={}
for i=1,20 do rows[i]={e='Read-only fixture',j='固定項目',read_only=true} end
cats={{e='Integrations',j='外部サービス',rows=rows}}
X.setting_search_rows=function()
    local results={}
    for i,r in ipairs(rows) do results[i]={spec=r,sub='Integrations'} end
    return results
end
X.scroll_selection=function() end

local footer,rendered
function hit(id) if id:match("^setting%d+$") then rendered=true end end
function txt(x,y,s,...)
    if s=='Automatic (safe)' then
        local clip=select(5,...)
        assert(x<=info_x-22 and clip[3]<=info_x-18,'value overlaps information button')
        checked=true
    end
    actual_txt(x,y,s,...)
    if type(s)=='string' and s:match('^%d%d / %d%d') then footer=s end
end
local checks=0
for _,language in ipairs({'English only','Japanese only','EN / JP','JP / EN','Português'}) do
    prefs.language=language
    for _,screen in ipairs({'settings','setting-search'}) do
        mode=screen
        for _,index in ipairs({4,14}) do
            settings_row,sel=index,index
            offset=index>9 and 5 or 0
            layers={};footer=nil;rendered=false;checked=false
            draw_settings()
            assert(rendered and checked,'Settings value did not render')
            assert(not footer,language..' '..screen..': unexpected footer '..tostring(footer))
            if screen=='setting-search' then
                local clear,reset=footer_items[2],footer_items[3]
                assert(clear[2]=='Clear search' and clear.profile=='home_satin' and type(clear[3])=='function',
                    'Clear search is an actionable secondary Matrix satin key')
                assert(not footer_items[1].profile and not footer_items[4].profile and not reset.profile,
                    'Back, Close and Reset keep their existing finish')
                assert(reset[2]=='Reset item' and reset.disabled and not reset[3],
                    'Read-only search results must reserve a disabled Reset slot')
            end
            checks=checks+1
        end
    end
end
-- Preserve the active Reset action for a real preference, and the label/size of its disabled peer.
mode='setting-search';settings_row,sel,offset=4,4,0
local setting={e='Editable fixture',j='編集項目',k='fixture'}
rows[4]=setting
local reset_calls=0
function change(row,delta,reset)
    assert(row==setting and delta==0 and reset)
    reset_calls=reset_calls+1
end
layers={}
draw_settings()
assert(not footer_items[3].disabled and type(footer_items[3][3])=='function')
footer_items[3][3]()
assert(reset_calls==1)
setting.read_only=true
layers={}
draw_settings()
assert(footer_items[3].disabled and not footer_items[3][3] and reset_calls==1)
local cleared,refocused=0,0
X.settings_search_update=function(query) assert(query=='');cleared=cleared+1 end
X.settings_search_focus=function() refocused=refocused+1 end
footer_items[2][3]()
assert(cleared==1 and refocused==1,'Clear still empties and refocuses the search field')

-- Exercise the real shared footer branch; disabled labels draw with the muted token
-- without calling the ordinary button path, which registers the actionable hit.
dofile('kairo-modules/system/ui/components.lua')
local enabled,muted,face={}
button=function(id,x,y,w,h,_,label,fn,_,_,_,_,_,_,profile)
    enabled[id]={x=x,y=y,w=w,h=h,label=label,fn=fn,profile=profile}
end
X.key_face=function(x,y,w,h,amount,opacity)
    assert(amount==0 and opacity==80)
    face={x=x,y=y,w=w,h=h}
end
X.text_height=function(size) return size end
X.fit_height=function(size) return size end
X.text_width=function(s,size) return #s*size end
X.label=function(_,_,label,_,fg)
    if fg==C.mute then muted=label end
end
prefs.language='English only';mode='settings';X.retain_controls=true;X.plane_split=nil;layers={}
local reset_action=footer_items[3]
X.role_soft(10,20,240,footer_items,36,80)
local clear_left,clear_width=X.layout.cell(10,240,4,6,1)
assert(enabled.soft2 and enabled.soft2.x==clear_left and enabled.soft2.y==20
    and enabled.soft2.w==clear_width and enabled.soft2.h==36 and enabled.soft2.profile=='home_satin',
    'Clear search keeps its entire original button cell')
local left,width=X.layout.cell(10,240,4,6,2)
assert(face.x==left and face.y==20 and face.w==width and face.h==36
    and muted=='\1Reset item','Disabled Reset must preserve slot geometry and muted caption')
assert(enabled.soft1 and enabled.soft2 and enabled.soft4 and not enabled.soft3 and X.plane_split==0,
    'Other footer controls and retained plane are unchanged; disabled Reset has no hit')
print('Settings footer: '..checks..' rendered language/page scenarios passed')
