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
local last_margin_sig
function X.apply_video_margins(m)
    local vis_active=prefs.visualizer~='Off' and X.visualizer_owned~=nil and X.audio_only
    local jam_guest=X.jam_music_media and X.jam_music_media()~=nil or false
    local room_guest=X.room_music_guest and X.room_music_guest() or false
    local is_idle=idle and idle() or false
    local base=tostring(m)..'\0'..tostring(W)..'\0'..tostring(H)..'\0'..tostring(X.osd_w or 0)..'\0'
        ..(X.narrow_playback and '1' or '0')..'\0'..tostring(prefs.panel_mode)..'\0'..tostring(prefs.panel_height)..'\0'
        ..(vis_active and '1' or '0')..'\0'..(X.music_visualizer_full and '1' or '0')..'\0'
        ..(is_idle and '1' or '0')..'\0'..(jam_guest and '1' or '0')..'\0'..(room_guest and '1' or '0')..'\0'
        ..tostring(X.palette_revision or 0)..'\0'
    if (base..tostring(X.video_margins~=nil))==last_margin_sig then return end
    local bottom=X.panel_margin(m)
    local viewport=m=='music' and vis_active and X.music_geometry and X.music_geometry().viewport
    local full_visualizer=vis_active and m=='clean' and X.music_visualizer_full
    local margins={bottom=bottom,top=m=='panel' and prefs.panel_mode~='Overlay' and X.playback_header_height()/H or 0,left=0,right=0}
    if viewport then
        margins={top=viewport.y/H,bottom=1-(viewport.y+viewport.h)/H,left=viewport.x/W,right=1-(viewport.x+viewport.w)/W}
    elseif vis_active and not full_visualizer then
        margins={top=.995,bottom=0,left=.995,right=0}
    end
    for k,v in pairs(margins) do if not X.video_margins or X.video_margins[k]~=v then mp.set_property_number('video-margin-ratio-'..k,v) end end
    X.video_margins=margins
    X.visualizer_uses_deep_background=not not (viewport or full_visualizer)
    X.apply_theme_background()
    last_margin_sig=base..'true'
end
function X.finish_close_media(target)
    if target=='server' then X.open_library(true)
    elseif target=='library' then X.open_library()
    elseif target=='music' then set_mode('music')
    else set_mode('home') end
end

function X.close_media(destination)
    if X.watch_native_guest and X.watch_native_guest() then X.jam_leave();return end
    X.cancel_menu_pause()
    update_current();save_history()
    if X.progress_dirty then X.save_progress() end
    X.abort_thumbnail();pending=nil;X.drag=nil;X.control_drag=nil
    local target='home'
    if destination=='music' then target='music'
    elseif prefs.close_return=='Library' or prefs.close_return=='Context' and X.return_library then
        target=X.media_server_has_saved_browse and X.media_server_has_saved_browse(gp('path','')) and 'server' or 'library'
    end
    X.close_target=target
    mp.set_property('idle','yes')
    if prefs.close_playlist=='Keep' then mp.commandv('stop','keep-playlist') else mp.commandv('stop') end
    X.finish_close_media(target)
end
function X.control_set(id,x)
    local g=X.control_geometry and X.control_geometry[id];if not g then return end
    local value=g.min+clamp((x-g.x)/math.max(1,g.w),0,1)*(g.max-g.min)
    if id=='speed-control' then value=math.floor(value*20+.5)/20 end
    if id=='speed-control' and X.watch_command and X.watch_command('speed',value*1000) then dirty=true;return end
    mp.set_property_number(g.property,value)
    dirty=true
end
function X.panel_controls(x,y,available,compact)
    X.control_geometry={}
    local maximum=gn('volume-max',100)
    local guest=X.watch_media and X.watch_media()
    -- Fit the localized prefix separately so the numeric value remains visible.
    local label_w=79
    if compact then
        local desired=math.max(X.text_width(X.ui_text('VOL 100'),10,NUM),X.text_width(X.ui_text('SPEED 1.00x'),10,NUM))
        label_w=clamp(math.ceil(desired)+10,math.min(64,available*.55),available*.55)
    end
    local function slider(id,sx,sy,width,label,property,min,max)
        local value=property=='speed' and guest and guest.state.watch and guest.state.watch.speed/1000 or gn(property,min)
        local number=property=='speed' and string.format('%.2fx',value) or string.format('%d',math.floor(value+.5))
        local text=label..' '..number
        local outline=tonumber(prefs.panel_opacity)<60 and C.black or nil
        local bx=sx+label_w
        if compact then
            local caption=X.ui_text(text)
            if X.text_width(caption,10,NUM)>label_w-7 then
                local first=names(property=='speed' and '速度' or '音量',label)
                caption=first:sub(2)..' '..number
                if X.text_width(caption,10,NUM)>label_w-7 then
                    caption=number..(property=='volume' and '%' or '')
                end
            end
            X.label(sx,sy+7,caption,10,C.pearl,4,NUM,{sx,sy-1,bx-5,sy+15},false,true,outline)
        else txt(sx,sy,text,10,C.pearl,7,NUM,nil,false,false,outline) end
        X.closed_track(bx,sy+2,width,9,clamp((value-min)/(max-min),0,1),true)
        if property=='speed' and guest and not X.jam_can_control(guest) then return end
        X.control_geometry[id]={x=bx,w=width,min=min,max=max,property=property,y=sy-3,h=compact and 15 or 20}
        hit(id,bx-4,sy-(compact and 2 or 5),width+8,compact and 15 or 23,function(px) X.control_set(id,px) end)
    end
    if compact then
        local w=math.min(110,math.max(12,available-label_w-4))
        slider('volume-control',x,y,w,'VOL','volume',0,maximum)
        slider('speed-control',x,y+17,w,'SPEED','speed',.25,guest and 4 or 3)
    else
        slider('volume-control',x,y,90,'VOL','volume',0,maximum)
        slider('speed-control',x+175,y,86,'SPEED','speed',.25,guest and 4 or 3)
    end
end
