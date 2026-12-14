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
X.role_soft=noop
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
            checks=checks+1
        end
    end
end
print('Settings footer: '..checks..' rendered language/page scenarios passed')
