function X.playback_header_height() return 32 end
function X.playback_dock_height()
    if X.narrow_playback then return math.min(166,math.max(132,math.floor(H*clamp(tonumber(prefs.panel_height) or 18,16,30)/100))) end
    return math.max(84,math.floor(H*clamp(tonumber(prefs.panel_height) or 18,16,30)/100))
end
function X.panel_margin(m)
    if m~='panel' and m~='music' then return 0 end
    if m=='panel' and prefs.panel_mode=='Overlay' then return 0 end
    if m=='panel' then return X.playback_dock_height()/H end
    return X.music_geometry and X.music_geometry().dock/H or .22
end
function X.apply_video_margins(m)
    local bottom=X.panel_margin(m)
    local vis_active=prefs.visualizer~='Off' and X.visualizer_owned~=nil and X.audio_only
    local music=m=='music' and vis_active
    local tuck_vis=vis_active and m~='music' and not (m=='clean' and X.music_visualizer_full)
    local margins={bottom=bottom,top=music and math.min(.39,math.max(.27,151/math.max(1,H))) or (m=='panel' and prefs.panel_mode~='Overlay' and X.playback_header_height()/H or 0),left=music and .46 or 0,right=music and .035 or 0}
    if music and X.music_geometry then local g=X.music_geometry();margins={top=g.vy/H,bottom=1-(g.vy+g.vh)/H,left=g.vx/W,right=1-(g.vx+g.vw)/W}
    elseif tuck_vis then margins={top=.995,bottom=0,left=.995,right=0} end
    for k,v in pairs(margins) do if not X.video_margins or X.video_margins[k]~=v then mp.set_property_number('video-margin-ratio-'..k,v) end end
    X.video_margins=margins
    local wanted=(music or (vis_active and m=='clean' and X.music_visualizer_full)) and '#'..X.palette_colors(prefs.color_theme).deep or (tuck_vis and '#'..X.palette_colors(prefs.color_theme).bg or nil)
    local current=gp('background-color')
    if wanted and current~=nil then
        if not X.visualizer_background then X.visualizer_background={previous=current} end
        local state=X.visualizer_background
        if state.applied~=wanted or current~=state.applied_value then
            if mp.set_property('background-color',wanted) then state.applied=wanted;state.applied_value=gp('background-color',wanted) end
        end
    elseif X.visualizer_background then
        local state=X.visualizer_background;X.visualizer_background=nil
        if state.applied_value and current==state.applied_value then mp.set_property('background-color',state.previous) end
    end
end
function X.close_media()
    update_current();save_history()
    if X.progress_dirty then X.save_progress() end
    X.abort_thumbnail();pending=nil;X.drag=nil;X.control_drag=nil
    local target=prefs.close_return=='Library' or prefs.close_return=='Context' and X.return_library
    X.close_target=target and 'library' or 'home'
    mp.set_property('idle','yes')
    if prefs.close_playlist=='Keep' then mp.commandv('stop','keep-playlist') else mp.commandv('stop') end
    if target then X.open_library() else set_mode('home') end
end
function X.control_set(id,x)
    local g=X.control_geometry and X.control_geometry[id];if not g then return end
    local value=g.min+clamp((x-g.x)/math.max(1,g.w),0,1)*(g.max-g.min)
    if id=='speed-control' then value=math.floor(value*20+.5)/20 end
    mp.set_property_number(g.property,value)
    if id=='volume-control' then stored.volume=value end
    dirty=true
end
function X.panel_controls(x,y,available,compact)
    X.control_geometry={}
    local maximum=gn('volume-max',100)
    local function slider(id,sx,sy,width,label,property,min,max)
        local value=gn(property,min)
        txt(sx,sy,label..(property=='speed' and string.format(' %.2fx',value) or string.format(' %d',math.floor(value+.5))),10,C.pearl,7,NUM,nil,false,false,tonumber(prefs.panel_opacity)<60 and C.black or nil)
        local bx=sx+(compact and 71 or 79)
        X.closed_track(bx,sy+2,width,9,clamp((value-min)/(max-min),0,1),true)
        X.control_geometry[id]={x=bx,w=width,min=min,max=max,property=property,y=sy-3,h=compact and 15 or 20}
        hit(id,bx-4,sy-(compact and 2 or 5),width+8,compact and 15 or 23,function(px) X.control_set(id,px) end)
    end
    if compact then
        local w=math.min(110,math.max(12,available-80))
        slider('volume-control',x,y,w,'VOL','volume',0,maximum)
        slider('speed-control',x,y+17,w,'SPEED','speed',.25,3)
    else
        slider('volume-control',x,y,90,'VOL','volume',0,maximum)
        slider('speed-control',x+175,y,86,'SPEED','speed',.25,3)
    end
end
