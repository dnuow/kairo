X={jam_music_media=function() end,apply_video_margins=function() end}
prefs={visualizer='Off'}
layers,shift,mode,THIN={},0,'music','Thin'
function clamp(v,a,b) return math.max(a,math.min(v,b)) end
function rgb(c) return c end
function X.font_face(face,bold) return face,bold end
function X.canvas_width(s,size) return #s*size/2 end
local root='kairo-modules/system/'
dofile(root..'render/layout.lua')
dofile(root..'render/ass_surfaces.lua')
dofile(root..'pages/music.lua')
layout(958,493)
local g=X.music_geometry()
assert(X.music_queue_pitch()==34 and X.layout.capacity(g.qe-g.qy-30,X.music_queue_pitch(),0)==8)
assert(X.text_width('10',10,'Regular')==14)
assert(X.text_width('10',10,'KAIRO_TIMER')==10)
for _,scale in ipairs({80,100,120}) do
    prefs.text_scale=scale
    local s,size=X.fit_text('A very long track name',85,17,'Regular',false,true)
    assert(size>=11 and s:find('…',1,true) and X.text_width(s,size,'Regular')<=85)
    txt(1,1,'aa',size,'FFFFFF',7,'Regular',nil,false,true)
    assert(tonumber(layers[#layers]:match('\\fs(%d+)'))==X.text_width('aa',size,'Regular'))
end
prefs.text_scale=100
layout(1920,1080)
assert(X.music_queue_pitch()==28 and X.text_width('10',10,'Regular')==10)
X.music_queue_last=9
X.music_queue_geometry={offset=0,count=10}
assert(X.music_queue_window(9,8,false)==2)
assert(X.music_queue_window(9,8,true)==0)
X.music_queue_drag={}
assert(X.music_queue_window(9,8,false)==0)
X.music_queue_drag=nil
X.music_queue_focus=true
X.music_queue_selected=9
assert(X.music_queue_window(9,8,false)==1)
X.music_queue_focus=false
X.music_queue_offset=3
assert(X.music_queue_window(9,4,false)==3)
X.music_queue_offset=0
X.music_queue_last=14
assert(X.music_queue_window(14,8,false)==0)
