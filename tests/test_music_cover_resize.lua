-- Native pictures share 64 slots. A tall Music queue adds a remove icon per
-- inactive track, so the controls can reach the first cover slot (21).
local function noop() end
local pictures={}
X={shown={},failed={},thumb_paths={},cache_dir='/cache',canvas_live=true,
    apply_video_margins=noop,jam_music_media=noop,basename=function(p) return p end,
    cached_info=function() return {size=320*320*4,mtime=1} end,
    canvas_picture=function(id,key,file)
        assert(id>=0 and id<64)
        pictures[id]=file
        return true
    end}
mp={get_time=function() return 0 end,commandv=function() error('Unexpected software overlay') end}
utils={join_path=function(dir,name) return dir..'/'..name end}
function clamp(v,a,b) return math.max(a,math.min(b,v)) end
function path(p) return p end
absolute=path
function read() return {} end
function idle() return false end
function gb(_,default) return default end
mode='music';shift=0
prefs={thumbnails='yes',menu_gpu='yes',visualizer='Off'}
local root='kairo-modules/system/'
for _,name in ipairs({'render/layout','themes/icons','media/preview','media/preview_cache','pages/music'}) do
    dofile(root..name..'.lua')
end

local function draw(w,h,art)
    assert(layout(w,h))
    local g=X.music_geometry()
    local inset=math.max(4,math.floor(g.art*.045))
    pictures={};X.thumbs={};X.icons={}
    if art then
        assert(X.draw_music_art(nil,'/music/track.flac',g.pad+inset,g.top+inset,g.art-2*inset))
    end
    local rows=math.min(14,X.layout.capacity(g.qe-g.qy-30,X.music_queue_pitch(),0))
    -- Two header actions, remove buttons, and eight playback controls.
    for i=1,2+rows-1+8 do
        X.icons[i]={file='icon'..i,x=i*20,y=12,size=16}
    end
    X.sync_thumbs(false)
    X.sync_icons(false,w,h)
    if art then
        assert(pictures[21]==X.thumbs[1].path,'Queue icons replaced the album cover')
        if X.popup_image_bounds then
            assert(pictures[22]==X.thumbs[1].path,'Queue icons replaced a clipped cover')
        end
    end
    local seen={}
    for _,file in pairs(pictures) do seen[file]=true end
    for _,icon in ipairs(X.icons) do assert(seen[icon.file],'Missing '..icon.file) end
    return #X.icons
end

-- Previously assigned icon slots must also yield when the cover loads.
draw(1386,1008,false)
assert(pictures[21])
draw(1386,1008,true)
assert(draw(1280,720,true)<22)
assert(draw(1386,1008,true)>21)
X.popup_image_bounds={100,180,170,240}
draw(1386,1008,true)
X.popup_image_bounds=nil
draw(1386,1008,true)
print('Music covers and queue icons survive resizing and late artwork')
