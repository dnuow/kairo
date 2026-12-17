local function noop() end
local function contains(rows, wanted)
    for _,value in ipairs(rows) do if value==wanted then return true end end
    return false
end

local chapters={{time=0,title='Intro'},{time=40,title='Middle'},{time=80,title='Last'}}
local reads,marks,labels,previews=0,0,{},0
local guest
local palette=setmetatable({mute='marker'}, {__index=function() return 'color' end})
local env=setmetatable({
    W=960,H=600,shift=0,mx=-1,my=-1,EN='EN',NUM='NUM',C=palette,X={},
    prefs={timeline_chapters='yes',timeline_bookmarks='no',timeline_preview='yes',thumbnails='yes'},
    mp={get_property_native=function(key)
        if key=='chapter-list' then reads=reads+1;return chapters end
    end},
    gn=function(key,default) if key=='duration' then return 100 end;return default end,
    gp=function(_,default) return default end,gb=function(_,default) return default end,
    clamp=function(v,a,b) return math.max(a,math.min(v,b)) end,
    names=function(_,english) return english end,clock=tostring,txt=noop,hit=noop,
    rect=function(_,_,w,h,color) if w==1 and h==5 and color=='marker' then marks=marks+1 end end,
}, {__index=_G})
local X=env.X
X.layout={extent=function(w,n,gap) return w*n+gap*(n-1) end}
X.playback_dock_height=function() return 132 end
X.playback_header_height=function() return 32 end
X.button_face=function() return 'color','color',0 end
X.timer_enabled=function() return false end
X.timeline_position=function() return 0 end
X.jam_video_available=function() return false end
X.language_text=function(_,english) return english end
X.watch_media=function() if guest then return guest,{title='Shared'},0,100 end end
X.label=function(_,_,value) labels[#labels+1]=value end
for _,key in ipairs({'playback_surface','alpha','timer_text','closed_track','track_fill',
    'track_thumb','panel_controls','timeline_hover_leave'}) do X[key]=noop end
local source='kairo-modules/system/pages/playback.lua'
if setfenv then local chunk=assert(loadfile(source));setfenv(chunk,env);chunk()
else assert(loadfile(source,'t',env))() end
X.transport_button=noop
X.timeline_thumb=function() previews=previews+1 end

local function draw(expected_reads,expected_marks,chapter,expected_previews)
    reads,marks,labels,previews=0,0,{},0
    env.draw_panel()
    assert(reads==expected_reads,('chapter-list reads: got %d, expected %d'):format(reads,expected_reads))
    assert(marks==expected_marks,'wrong number of visible chapter markers')
    assert(previews==expected_previews,'timeline preview behavior changed')
    if chapter then assert(contains(labels,chapter),'wrong hover chapter')
    else
        for _,title in ipairs({'Intro','Middle','Last','Fresh','Hover only'}) do
            assert(not contains(labels,title),'unexpected hover chapter')
        end
    end
end

draw(1,3,nil,0) -- markers only
env.mx,env.my=X.seek_geometry.x+X.seek_geometry.w*.5,X.seek_geometry.y
draw(1,3,'Middle',1) -- markers and hover must share one snapshot
chapters={{time=0,title='Fresh'}}
draw(1,1,'Fresh',1) -- new frame must see changed chapters
chapters=nil
draw(1,0,nil,1) -- unavailable chapter data is also read at most once
env.prefs.timeline_chapters='no'
chapters={{time=0,title='Hover only'}}
draw(1,0,'Hover only',1)
env.mx,env.my=-1,-1
draw(0,0,nil,0) -- no markers or hover, skip reading chapters
env.prefs.timeline_chapters='yes'
env.mx,env.my=X.seek_geometry.x+X.seek_geometry.w*.5,X.seek_geometry.y
guest={state={status='playing'}}
draw(0,0,nil,0) -- guest hover never touches local chapters or previews
print('Playback chapter snapshot passed')
