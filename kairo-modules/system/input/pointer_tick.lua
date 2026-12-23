local was_opening=false
local last_hits=nil
function X.playback_pointer_zone(x,y)
    return x>=0 and x<=W and y>=0 and y<=H and (y<X.playback_header_height() or y>=H-X.playback_dock_height())
end
function X.playback_hide_blocked(captured)
    return panel_pinned or gb('pause',false) or captured or perf_report or X.playback_pointer_zone(mx,my)
        or (mode=='panel' and input_mode=='keyboard' and X.collection_focus~=nil)
end
tick=function()
    if X.quitting then return end
    if X.tray_hidden then if ui_timer then ui_timer.timeout=1 end;return end
    X.ui_ticks=X.ui_ticks+1
    local now=mp.get_time();local elapsed=now-last_frame
    if elapsed>.07 and not active_animation then elapsed=X.refresh_interval() end
    motion=clamp(elapsed,.001,.10);last_frame=now
    local sw,sh=X.osd_w,X.osd_h
    local p=X.pointer_sample
    if not active_animation or dirty or not sw or X.resize_until or X.drag or X.control_drag
        or X.eq_drag or X.palette_drag or X.scroll_drag or X.track_drag or X.export_drag or X.music_queue_drag then
        sw,sh=mp.get_osd_size()
        p=mp.get_property_native('mouse-pos')
    elseif not p then p=mp.get_property_native('mouse-pos') end
    if not X.resize_check(sw,sh,now) then if ui_timer then ui_timer.timeout=.5 end;return end
    -- Leave the last ASS frame in place while dragging. Rebuilding the full
    -- library or queue for each intermediate size can starve playback events.
    if X.resize_until and X.resize_w and now<X.resize_until and X.osd_w then
        if ui_timer then ui_timer.timeout=math.min(.04,X.resize_until-now) end
        return
    end
    if sw~=X.osd_w or sh~=X.osd_h then layout(sw,sh);dirty=true end
    if X.resize_until and now>=X.resize_until then dirty=true end
    if p and p.hover~=false and p.x and p.y then mx,my=p.x*W/sw,p.y*H/sh else mx,my=-100,-100 end
    local moved=math.abs(mx-lastmx)>.35 or math.abs(my-lastmy)>.35
    if X.export_drag then X.update_export_drag(p) end
    local captured=X.palette_drag or X.control_drag or X.eq_drag or X.scroll_drag or X.track_drag or X.music_queue_drag or X.drag
    if captured and p and p.x and p.y then
        local cx,cy=p.x*W/sw,p.y*H/sh
        if X.palette_drag then X.palette_pointer(X.palette_drag,cx,cy)
        elseif X.control_drag then X.control_set(X.control_drag,cx)
        elseif X.eq_drag then X.eq_pointer(X.eq_drag,cy)
        elseif X.scroll_drag then X.scroll_drag_to(cy)
        elseif X.track_drag then X.track_drag_update(cx,cy,true)
        elseif X.music_queue_drag then X.music_queue_drag_update(cx,cy,true)
        else X.seek_at(cx,false) end
    end
    if mode=='panel' and moved and (captured or (X.seek_geometry and math.abs(my-X.seek_geometry.y)<=20)) then dirty=true end
    if moved then
        last_input=now;lastmx,lastmy=mx,my
        if input_mode~='mouse' then dirty=true end
        input_mode='mouse';X.collection_focus=nil
        if prefs.scrollbars=='Auto-hide' and X.scrollbar_pointer_changed() then dirty=true end
        if mode=='clean' and not X.exit_scene and not idle() and prefs.auto_panel=='yes' and not (X.audio_only and (prefs.music_mode=='yes' or X.music_session)) and X.playback_pointer_zone(mx,my) then set_mode('panel') end
    end
    if input_mode=='mouse' and (moved or captured or dirty or last_hits~=hits) then
        last_hits=hits
        local target=X.pointer_target(mx,my)
        local next_hover=target and target.id
        if captured then next_hover=X.drag and 'seek' or (X.eq_drag and ('eq'..X.eq_drag)) or X.palette_drag or X.control_drag or (X.scroll_drag and X.scroll_drag.id) end
        if next_hover~=hover_id then
            if moved and perf then perf.input_at=now end
            hover_id=next_hover;dirty=true
        end
    end
    if mode=='panel' then
        if X.playback_hide_blocked(captured) then last_input=now
        elseif prefs.auto_hide=='yes' and now-last_input>=clamp(tonumber(prefs.hide) or 2500,1000,10000)/1000 then set_mode('clean') end
    end
    if X.osd_event and now>=X.osd_event.expires then X.osd_event=nil;dirty=true end
    if X.scrollbar_deadline and now>=X.scrollbar_deadline then X.scrollbar_deadline=nil;dirty=true end
    if notice and now>=notice_until then notice=nil;dirty=true end
    if X.timeline_frame then X.timeline_frame(now,sw) end
    local opening_active=now-opened<(X.motion_ms())/1000
    local opening_now=mode~='clean' and opening_active and opened~=X.composed_at
    if dirty or active_animation or opening_now or was_opening then render(now,sw,sh) end
    was_opening=opening_now and opened~=X.composed_at
    if ui_timer then
        local interval=X.ui_interval(now)
        local animating=active_animation or opening_now or X.exit_scene
        if animating then
            -- Budget from tick start, including layout and overlay submission.
            -- On an overrun yield to input instead of queuing catch-up frames.
            interval=math.max(.001,interval-(mp.get_time()-now))
        end
        ui_timer.timeout=interval
        if animating then ui_timer:kill();ui_timer:resume() end
    end
end
