local settling_page,drawn_w,drawn_h
local clean_recycled=false
local front
local function clear_front()
    if front then front:remove();front=nil end
end
local mode_switches=0
local last_overlay_mode,last_player_overlay=nil,nil
local pending_old_overlays={}
local function flush_old_overlays()
    for i=#pending_old_overlays,1,-1 do
        local ov=pending_old_overlays[i]
        pending_old_overlays[i]=nil
        pcall(function() ov:remove() end)
    end
end
function X.reset_osd_overlay()
    flush_old_overlays()
    clear_front()
    mode_switches=0
    overlay:remove()
    overlay=mp.create_osd_overlay('ass-events')
    last_width,last_height,last_payload=nil,nil,nil
end
local function swap_osd_overlay_seamless(payload)
    local next_ov=mp.create_osd_overlay('ass-events')
    next_ov.res_x=W;next_ov.res_y=H;next_ov.data=payload;next_ov:update()
    local prev_ov=overlay
    overlay=next_ov
    last_payload,last_width,last_height=payload,W,H
    mode_switches=0
    pending_old_overlays[#pending_old_overlays+1]=prev_ov
    mp.add_timeout(.05,flush_old_overlays)
end
local function scene_shift(line,d)
    return line:gsub('\\pos%((%-?%d+%.?%d*),(%-?%d+%.?%d*)%)',function(x,y) return '\\pos('..x..','..(tonumber(y)+d)..')' end):gsub('\\clip%((%-?%d+),(%-?%d+),(%-?%d+),(%-?%d+)%)',function(x,y,r,b) return '\\clip('..x..','..(tonumber(y)+d)..','..r..','..(tonumber(b)+d)..')' end)
end
local function scene_y(line)
    local _,y=line:match('\\pos%((%-?%d+%.?%d*),(%-?%d+%.?%d*)%)');y=tonumber(y) or 0
    local p=line:match('\\p(%d+)}m ');local _,dy=line:match('}m (%-?%d+) (%-?%d+)')
    return y+(dy and tonumber(dy)/(2^math.max(0,(tonumber(p) or 1)-1)) or 0)
end
local function playback_bands()
    local top=X.playback_header_height()+4
    local bottom=X.playback_dock_height()+4
    return {{x=0,y=0,w=W,h=top},{x=0,y=H-bottom,w=W,h=bottom}}
end
function X.exit_draw(now)
    local e=X.exit_scene;if not e then return false end
    -- Navigation and waking the UI can consume most of a short exit.
    e.start=e.start or now
    local s=e.scene;local t=clamp((now-e.start)/e.duration,0,1)
    if t>=1 or s.w~=W or s.h~=H or s.sw~=X.osd_w or s.sh~=X.osd_h or X.resize_until then X.exit_scene=nil;return false end
    if t==0 and X.blend_controls and prefs.menu_gpu=='yes' and prefs.motion_style=='Fluid' then
        local bars=s.mode=='panel'
        local rects=bars and playback_bands() or s.bounds and {s.bounds}
        if s.mode=='music' then rects={{x=0,y=0,w=W,h=H}} end
        if rects and X.blend_controls(rects,math.floor(e.duration*1000+.5),bars and 'close_bars' or 'close_page') then
            X.exit_scene=nil
            return false
        end
    end
    local a=prefs.motion_style=='Classic' and t or t*t*(3-2*t)
    local function distance(y)
        if s.mode=='panel' then return y<H/2 and -math.ceil(s.header*a) or math.ceil(s.dock*a) end
        return -math.floor((H+8)*a)
    end
    if s.front then s.payload=s.payload..'\n'..s.front;s.front=nil end
    if not s.lines then s.lines={};for line in s.payload:gmatch('[^\n]+') do s.lines[#s.lines+1]=line end;s.payload=nil end
    for i,line in ipairs(s.lines) do
        if i==1 and s.mode~='panel' and (line:find('\\1a&H48&',1,true) or line:find('\\1a&H44&',1,true)) then
            add((line:gsub('\\1a&H4[48]&','\\1a&H'..string.format('%02X',math.floor(68+(255-68)*a+.5))..'&',1)))
        else
            -- Only the split playback bars need per-line classification.
            if s.mode=='panel' then
                s.rows=s.rows or {}
                s.rows[i]=s.rows[i] or scene_y(line)
            end
            local dy=distance(s.rows and s.rows[i])
            add(dy==0 and line or scene_shift(line,dy))
        end
    end
    for _,kind in ipairs({'icons','thumbs'}) do
        for _,v in ipairs(s[kind]) do
            local h=v.h or v.size or 0;local yy=v.y+distance(v.y+h/2)
            if yy>=0 and yy+h<=H then local z={};for k,x in pairs(v) do z[k]=x end;z.y=yy;X[kind][#X[kind]+1]=z end
        end
    end
    active_animation=true;return true
end
render=function(now,sw,sh)
    if X.quitting or X.tray_hidden then return end
    -- Avoid bootstrapping the ASS renderer while native minimize-to-tray finishes.
    local tray=X.window_minimized and X.tray_session
    if tray and tray.native_paint_deadline and now<tray.native_paint_deadline then return end
    local p=perf
    local monitor_grid=mode=='library' and prefs.menu_gpu=='yes'
    local start=(p or monitor_grid) and mp.get_time()
    if not sw then sw,sh=mp.get_osd_size() end
    if not X.resize_check(sw,sh,now) or not layout(sw,sh) then return end
    local resizing=X.resize_until~=nil and now<X.resize_until
    if X.resize_until and now>=X.resize_until then X.resize_until=nil;X.resize_w,X.resize_h=nil,nil end
    local is_idle=X.idle_sample
    if is_idle==nil or dirty or not active_animation then is_idle=idle() end
    -- A window capture can see mpv's video without the separate Windows
    -- composition layer. Keep the controls in the same frame as the song,
    -- including when Esc hides the visualizer behind another page.
    X.player_overlay=prefs.menu_gpu=='yes' and not is_idle and X.audio_only
        and (X.visualizer_owned~=nil or (X.media_server_active and X.media_server_active(X.playing)~=nil))
    if X.player_overlay~=last_player_overlay then
        last_player_overlay=X.player_overlay
        if X.clear_measure_cache then X.clear_measure_cache(true) end
        if X.player_overlay then
            if X.clear_blends then X.clear_blends() end
            if X.prime_motion then X.prime_motion(false) end
            if X.music_entry_layer then X.music_entry_layer(0) end
        end
    end
    local gpu=prefs.menu_gpu=='yes' and not X.player_overlay
    X.plane_split=nil
    X.retain_controls=gpu and X.menu_gpu_stats and not resizing
        and not perf_report and not X.library_popup and not X.dropdown and not X.context_popup
    X.retain_cards=X.retain_controls and mode=='library' and X.upload_cover_grid and prefs.thumbnails=='yes'
    X.menu_gpu_used=false;X.meter_used=false
    X.popup_image_bounds=nil;X.osd_image_bounds=nil
    layers={};hits={};X.scrollbars={};X.thumbs={};X.prefetch_thumbs={};X.album_pending=nil;X.icons={};active_animation=false;X.anim_seen={}
    if (is_idle and mode~='clean') or X.full_app_presentation() then rect(0,0,W,H,X.theme_background(),nil,true) end
    X.frame_time=now;X.frame_idle=is_idle
    X.frame_bounds=nil;X.blend_press=nil
    local gpu_motion=X.blend_controls and gpu and prefs.motion_style=='Fluid'
        and not resizing and not perf_report and X.motion_ms()>0
    local can_blend=gpu_motion
        and last_overlay_mode==mode and mode~='clean' and not X.open_pending and not X.music_entering
        and not X.drag and not X.scroll_drag and not X.control_drag and not X.music_queue_drag and not X.track_drag
        and not X.dropdown and not X.library_popup and not X.context_popup and not X.settings_search_edit
        and not X.blend_retry and not X.editing and not X.inline_setting and not X.dialog
    X.blend_retry=nil
    X.blend_targets=can_blend and {} or nil
    local ms=X.motion_ms()
    -- Shorten only the full-screen Fluid reveal, including its software fallback.
    if mode=='music' and prefs.motion_style=='Fluid' and ms>0 then
        ms=math.max(1,math.floor(ms*.65+.5))
    end
    local pending=X.open_pending or (last_overlay_mode==nil and mode=='home')
    -- A page transition is submitted once, independent of the Lua tick.
    local transition
    if pending and opened~=X.no_transition and gpu_motion and last_overlay_mode and mode~='music' then
        if mode=='panel' then transition='open_bars'
        elseif is_idle and last_overlay_mode~='clean' then transition='page'
        elseif mode=='home' or mode=='settings' or list_names[mode] then transition='header' end
    end
    local opening=pending and not resizing and ms>0 and not X.full_app_presentation()
    local t=opening and 0 or ms<=0 and 1 or clamp((now-opened)/(ms/1000),0,1)
    local ease=prefs.motion_style=='Classic' and t or 1-(1-t)^2
    local native_entry=mode=='music' and X.music_entering and not X.music_fade_start
        and not resizing and ms>0 and X.music_entry_ready and X.music_entry_ready()
    if native_entry then X.music_entering=false end
    shift=0;X.title_motion=nil
    if not transition and opened~=X.composed_at and not resizing and t<1 and mode~='clean' and mode~='music' and not X.full_app_presentation() then
        if mode=='panel' then
            shift=math.floor((1-ease)*12+.5)
        elseif prefs.motion_style=='Fluid' and (mode=='home' or mode=='settings' or list_names[mode]) then
            -- Keep art, captions and pointer targets registered. Moving a whole
            -- page re-uploads every bitmap on each tick, separately from text.
            X.title_motion=ease
        else
            shift=math.floor((1-ease)*math.min(6,math.max(0,(H-420)/10))+.5)
        end
    end
    if mode=='equalizer' then X.draw_equalizer() elseif mode=='profiles' then X.draw_profiles() elseif mode=='music' then X.draw_music() elseif mode=='home' then draw_home() elseif mode=='settings' or mode=='setting-search' then draw_settings() elseif mode=='palette-color' then X.draw_palette_color() elseif mode=='font-preview' then X.draw_font_preview() elseif mode=='text-entry' then X.draw_text_entry() elseif mode=='setting-info' then X.draw_setting_info() elseif mode=='update-confirm' then X.draw_update_confirm() elseif list_names[mode] then draw_list() elseif mode=='confirm' then draw_confirm() elseif mode=='panel' then draw_panel() end
    if mode=='music' and X.music_entering and not resizing then
        -- Start the fallback clock after the expensive first layout.
        local elapsed=X.music_fade_start and now-X.music_fade_start or 0
        local progress=ms>0 and clamp(elapsed*1000/ms,0,1) or 1
        if progress<1 then
            if prefs.motion_style~='Classic' then progress=progress*progress*(3-2*progress) end
            rect(0,0,W,H,C.bg,string.format('%02X',math.floor(15+240*progress)),true)
            active_animation=true
        else X.music_entering=false;X.music_fade_start=nil;X.icon_retry=true end
    end
    for id in pairs(anim) do if not X.anim_seen[id] then anim[id]=nil end end
    X.anim_seen=nil;X.frame_time=nil;X.frame_idle=nil;X.title_motion=nil
    local targets=X.blend_targets
    X.blend_targets=nil
    local leaving=mode=='clean' and X.exit_draw(now)
    local scene_count=(mode~='clean' and not resizing and not perf_report) and #layers or nil
    X.opening=t<1 and not transition and opened~=X.composed_at;shift=0
    if notice and now<notice_until then
        local message=X.ui_text(notice)
        local width=math.min(W-12,math.max(440,math.ceil(X.text_width(message,13,EN,false))+30))
        local x=(W-width)/2
        X.notice_outline(x,15,width,30)
        rect(x+1,16,width-2,28,C.deep,'10',true)
        X.label(W/2,30,message,13,C.pearl,5,EN,{x+10,15,x+width-10,45},false,true)
    end
    if not notice then X.osd_draw(now) end
    if X.draw_recording_badge then X.draw_recording_badge(now) end
    local show_load=(X.buffering==true) or (X.online_pending~=nil) or (X.loading_media and (now-X.loading_media)>=.15)
    if not show_load and X.motion_loader then X.motion_loader() end
    if show_load then
        local lw,lh=196,38
        local lx=math.floor((W-lw)/2)
        local ly=(notice and now<notice_until) and 54 or 16
        local native_loader=X.motion_loader and X.motion_loader(gpu_motion and lx or nil,ly)
        if not native_loader then active_animation=true end
        X.mask_osd_images(lx-1,ly-1,lw+2,lh+2)
        rect(lx-4,ly-3,lw+8,lh+8,C.black,'64',true)
        rect(lx-1,ly-1,lw+2,lh+2,mix(C.edge,C.jade,.35),nil,true)
        bevel(lx,ly,lw,lh,mix(C.panel,C.chrome,.38),C.deep,1)
        if X.optical_sheen then X.optical_sheen(lx+1,ly+1,lw-2,math.floor(lh*.48),.55) end
        if not native_loader then
            for b=0,2 do
                local phase=(math.sin(now*6.5-b*1.15)+1)*.5
                local bh=4+math.floor(phase*8+.5)
                local bx=lx+14+b*5
                local by=ly+15-math.floor(bh/2)
                rect(bx,by,3,bh,mix(C.line,C.jade,.30+phase*.70),nil,true)
            end
        end
        local pct=tonumber(X.buffer_pct)
        local lbl=X.buffering and (X.language_text('バッファリング中','Buffering')..(pct and pct>=0 and pct<100 and ('  '..math.floor(pct)..'%') or '…')) or X.language_text('読み込み中…','Loading…')
        txt(lx+36,ly+15,lbl,11,C.pearl,4,EN,{lx+34,ly+2,lx+lw-10,ly+26},false,true,nil,true,nil,C.black)
        local track_x,track_y,track_w=lx+14,ly+29,lw-28
        rect(track_x,track_y,track_w,2,mix(C.deep,C.line,.55),nil,true)
        if not native_loader then
            local seg_w=52
            local pos_f=(math.sin(now*4.2)+1)*.5
            local seg_x=track_x+math.floor((track_w-seg_w)*pos_f+.5)
            rect(seg_x,track_y,seg_w,2,mix(C.jade,C.deep,.50),nil,true)
            rect(seg_x+12,track_y,seg_w-24,2,C.jade,nil,true)
        end
    end
    if p then
        local fraction=clamp((now-p.start)/8,0,1)
        rect(0,0,W*fraction,2,C.jade,nil,true)
    end
    if perf_report then draw_perf_report() elseif X.context_popup then X.draw_context_popup() end
    X.pause_thumbs=resizing or leaving
    -- Keep the original event ordering, clipping and font rasterizer.
    -- mpv can reuse an unchanged plane while compositing the new one.
    local split=scene_count and X.plane_split
    if split and (split<=0 or split>=scene_count) then split=nil end
    local scene_payload=scene_count and table.concat(layers,'\n',1,split or scene_count) or nil
    local foreground=split and table.concat(layers,'\n',split+1,scene_count) or nil
    local scene_front=foreground
    local body_payload=scene_payload or table.concat(layers,'\n')
    if scene_count and #layers>scene_count then
        local tail=table.concat(layers,'\n',scene_count+1)
        if foreground then foreground=foreground..'\n'..tail
        else body_payload=body_payload..'\n'..tail end
    end
    local payload=body_payload
    local cover_audio=not is_idle and (X.audio_only and mode~='music' and not (mode=='clean' and X.music_visualizer_full))
    if cover_audio then
        layers={}
        rect(0,0,W,H,X.theme_background(),nil,true)
        payload=body_payload~='' and (layers[1]..'\n'..body_payload) or layers[1]
    end
    local actual_w,actual_h=mp.get_osd_size()
    if actual_w~=sw or actual_h~=sh then
        if native_entry then X.music_entering=true end
        X.resize_check(actual_w,actual_h,mp.get_time())
        if X.menu_gpu_abort_frame then X.menu_gpu_abort_frame() end
        hits={};X.context_frame_page=nil;dirty=true;return
    end
    X.context_frame_page=mode
    -- Composite the old popup region over its destination for one short
    -- fade. Never snapshot moving playback or replay a stale rectangle.
    local popup=X.popup_image_bounds
    local previous=X.composed_popup
    X.composed_popup=popup and {bounds=popup,page=mode,sw=sw,sh=sh} or nil
    if gpu_motion and is_idle and not transition and not leaving and not opening
        and last_overlay_mode==mode and not perf_report and not X.drag
        and ((popup and not previous) or (not popup and previous and previous.page==mode
            and previous.sw==sw and previous.sh==sh)) then
        local b=popup or previous.bounds
        X.blend_controls({{x=b[1],y=b[2],w=b[3]-b[1],h=b[4]-b[2]}},math.min(ms,110),'popup')
    end
    if transition then
        local rects=transition=='open_bars' and playback_bands() or {{x=0,y=0,w=W,h=H}}
        if transition=='header' then
            -- Never cover the playing video with a full-window snapshot.
            local b=X.frame_bounds
            rects=b and {{x=b.x,y=b.y,w=b.w,h=44}} or {}
            transition='page'
        end
        if X.blend_controls(rects,ms,transition) then
            X.composed_at=opened;opening=false
        else
            -- Restart through the normal renderer when a surface is unavailable.
            X.no_transition=opened;dirty=true
            X.menu_gpu_abort_frame()
            return
        end
    end
    if targets and next(targets) then
        local rects,seen={},{}
        for _,b in ipairs(hits) do
            local bounds=b.focus_bounds or b
            if targets[b.id]~=nil and not seen[bounds] then
                rects[#rects+1]=bounds
                seen[bounds]=true
            end
        end
        if not X.blend_controls(rects,math.max(1,math.floor(X.motion_ms()*.8+.5))) then
            for id,old in pairs(targets) do anim[id]=old end
            X.blend_retry=true;dirty=true;active_animation=true
            X.menu_gpu_abort_frame()
            return
        end
    end
    if X.blend_press then
        for _,b in ipairs(hits) do
            if b.id==X.blend_press.id then
                X.blend_press.blended=X.blend_controls({b},math.min(110,ms),'press')
                break
            end
        end
        X.blend_press=nil
    end
    -- Do the expensive first layout before covering the outgoing page.
    if native_entry and not X.music_entry_layer(-1) then
        native_entry=false;X.music_entering=true;X.icon_retry=true
        X.music_fade_start=mp.get_time();dirty=true
        X.menu_gpu_sync()
        return
    end
    if last_overlay_mode~=mode then
        last_overlay_mode=mode
        if mode~='clean' then mode_switches=mode_switches+1;clean_recycled=false end
    end
    -- Submit the independent native grid before waking mpv for the ASS
    -- update. Otherwise the next property query can wait behind presentation.
    local grid_first=mode=='library' and gpu and X.menu_gpu_active=='covers'
        and not resizing and not perf_report and not X.popup_image_bounds
    local native_scene,native_changed
    if X.compose_canvas then native_scene,native_changed=X.compose_canvas(payload,foreground,sw,sh) end
    if native_scene then payload='';foreground=nil end
    if X.release_browser_icons then X.release_browser_icons() end
    if grid_first then X.sync_thumbs(false) end
    local changed=payload~=last_payload or W~=last_width or H~=last_height
    local base_changed=changed
    if payload=='' and mode=='clean' and not leaving and not clean_recycled then
        clean_recycled=true
        X.reset_osd_overlay()
        last_payload,last_width,last_height='',W,H
    elseif native_scene and (not last_payload or last_payload=='') then
        -- An empty ASS update would start another font renderer. The native
        -- canvas owns this frame and there is no previous ASS text to clear.
        last_payload,last_width,last_height='',W,H
    elseif changed then
        -- Creating another libass renderer reloads the font collection. Keep
        -- a bounded lifetime, but never recycle mid-transition.
        local recycle_at=prefs.menu_gpu=='yes' and 48 or 8
        if not leaving and not transition and not active_animation and t>=1 and mode_switches>=recycle_at then
            swap_osd_overlay_seamless(payload)
        else
            overlay.res_x=W; overlay.res_y=H; overlay.data=payload; overlay:update()
            last_payload,last_width,last_height=payload,W,H
        end
    end
    if foreground then
        if not front then front=mp.create_osd_overlay('ass-events');front.z=1 end
        if front.data~=foreground or front.res_x~=W or front.res_y~=H then
            front.res_x=W;front.res_y=H;front.data=foreground;front:update()
            changed=true
        end
    else clear_front() end
    if native_changed then changed=true end
    if native_entry then
        if X.music_entry_layer(ms) then
            -- The compositor owns this fade. Keep normal dirty/hover updates,
            -- but don't repaint the whole queue on every opening tick.
            X.composed_at=opened;X.opening=false;opening=false
        else
            X.music_entry_layer(0);X.music_entering=true;X.music_fade_start=mp.get_time();X.icon_retry=true
        end
    end
    if scene_payload then
        X.last_scene={mode=mode,bounds=X.frame_bounds,w=W,h=H,sw=sw,sh=sh,payload=scene_payload,front=scene_front,icons=X.icons,thumbs=X.thumbs,header=X.playback_header_height()+4,dock=X.playback_dock_height()+4}
    elseif not leaving then
        X.last_scene=nil
    end
    if not grid_first then X.sync_thumbs(perf_report~=nil or resizing) end
    X.sync_icons(perf_report~=nil or resizing,sw,sh)
    if X.menu_gpu_sync then X.menu_gpu_sync() end
    -- Count travel from the first submitted layout, including cold menus.
    if pending then
        X.open_pending=nil
        if opening then opened=mp.get_time();active_animation=true end
    end
    if mode=='music' and X.music_entering and not resizing and not X.music_fade_start then
        X.music_fade_start=mp.get_time()
    end
    -- A fresh hidden ASS renderer loads the entire font collection. Keep
    -- one across cache misses and resizes until the menu is dismissed.
    if X.release_measure_overlay and mode=='clean' and not leaving then X.release_measure_overlay() end
    if monitor_grid and not resizing then
        -- Smooth over isolated outliers. Back off speculative work after
        -- sustained slow frames and recover when rendering catches up.
        local slow=mp.get_time()-start>math.max(.010,X.refresh_interval())
        X.grid_pressure=clamp((X.grid_pressure or 0)+(slow and 1 or -1),0,5)
    end
    if p then
        local finished=mp.get_time()
        p.cost[#p.cost+1]=(finished-start)*1000
        if p.input_at then
            if changed and p.inputs then p.inputs[#p.inputs+1]=(finished-p.input_at)*1000 end
            p.input_at=nil
        end
        if foreground and not base_changed then p.retained=(p.retained or 0)+1 end
        if changed then
            p.updates=p.updates+1
            local animating=mode~='clean' and (active_animation or t<1)
            if animating and p.last_update then
                p.intervals[#p.intervals+1]=(finished-p.last_update)*1000
            end
            p.last_update=animating and finished or nil
        elseif not active_animation and t>=1 then
            p.last_update=nil
        end
    end
    -- The opening title redraws invalidate the initial snapshot. Prime once
    -- when the page settles, including after a resize without a payload change.
    local settled=(drawn_w~=sw or drawn_h~=sh or settling_page==mode) and not resizing and not X.opening
    drawn_w,drawn_h=sw,sh
    settling_page=(resizing or X.opening) and mode or nil
    if (changed or settled) and X.prime_motion then
        X.prime_motion(gpu_motion and (settled or transition or (targets and next(targets)) or pending)
            and not show_load and is_idle and mode~='clean' and mode~='music' and mode~='panel'
            and not X.settings_search_edit and not X.editing and not X.dialog and not X.inline_setting)
    end
    dirty=leaving or X.icon_retry or false; X.icon_retry=false
end
