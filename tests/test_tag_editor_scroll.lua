-- Exercise the real wheel hit test while a tag has an uncommitted draft.
local function noop() end
W,H,shift=600,320,4
local mouse={x=300,y=130}
mp={get_time=function() return 1 end,get_osd_size=function() return W,H end,
    get_property_native=function() return mouse end}
utils={file_info=function() return {is_file=true} end}
prefs,C,list_names={},{},{}
X={menu_size=function() return W,H end,basename=function() return 'track.flac' end,
    language_text=function(_,en) return en end,wrap_readable=function(note) return {note} end,
    label=noop,row_surface=noop,role_soft=noop,inline_field=noop,
    inline_begin=function(row,text,commit) X.inline_setting={row=row,text=text,commit=commit} end,
    settings_search_finish=function() X.inline_setting=nil end,
    list_capacity=function() return X.list_geometry.count end,
    tag_editor_backend={protocol='kairo-atomic-tags-v1',verified=true,supports=function() return true end,
        inspect=function(_,done) done({file_token=string.rep('a',16),values={TITLE={'Original'}}}) end,
        commit=function() error('unexpected write') end}}
function set_mode(m) mode=m;sel,offset=1,0 end
function clamp(v,a,b) return math.max(a,math.min(v,b)) end
function frame() return 0,0 end
rect,bevel,icon,mix=noop,noop,noop,noop
dofile('kairo-modules/system/media/tag_editor_ui.lua')
dofile('kairo-modules/system/ui/hit_animation.lua')
dofile('kairo-modules/system/input/scroll.lua')
X.scrollbar_thumb=noop
local function draw()
    hits,X.scrollbars={},{}
    X.draw_tag_editor()
end

assert(X.tag_editor_open('C:/track.flac'))
draw()
X.pointer_target(mouse.x,mouse.y).fn()
X.inline_setting.text='Draft'
draw()
mouse.y=70
X.wheel(1)
assert(offset==0,'header scrolled the fields')
mouse.y=130
for i=1,12 do X.wheel(1) end
draw()
assert(offset>0 and offset+X.list_geometry.count==8)
assert(X.pointer_target(300,245).id=='row8')
for i=1,12 do X.wheel(-1) end
draw()
assert(offset==0 and X.pointer_target(300,130).id=='row1')
assert(X.inline_setting.row[1]=='TITLE' and X.inline_setting.text=='Draft')

-- Wheel input already queued when review opens must not move past its only row.
X.scroll_drag=X.scrollbars['scroll-list']
X.tag_editor_buttons()[3][3]()
X.wheel(1)
assert(#X.tag_editor_rows()==1 and offset==0 and not X.scroll_drag)
draw()
X.wheel(1)
assert(offset==0 and X.tag_editor_back())

-- At full height all eight fields fit, but the wheel still hit-tests the pane.
W,H=918,504
draw()
X.wheel(1)
assert(offset==0 and X.list_geometry.count==8)
