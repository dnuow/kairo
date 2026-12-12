function X.resize_check(sw,sh,now)
    if not sw or not sh or sw<=0 or sh<=0 then
        if X.osd_w or X.osd_h then X.clear_images();X.cancel_drag();hits={};hover_id=nil end
        X.osd_w,X.osd_h=nil,nil
        X.resize_until=nil;X.resize_w=nil;X.resize_h=nil
        return false
    end
    if X.osd_w and (sw~=X.osd_w or sh~=X.osd_h) then
        if X.clear_blends then X.clear_blends();X.prime_motion(false) end
        -- Discrete maximize/fullscreen changes don't need drag debouncing.
        if now<(X.window_transition or 0) or math.abs(sw-X.osd_w)>X.osd_w*.15
            or math.abs(sh-X.osd_h)>X.osd_h*.15 then
            X.resize_until=nil;X.resize_w=nil;X.resize_h=nil
            X.cancel_drag();hits={};hover_id=nil;dirty=true
            return true
        end
        if sw~=X.resize_w or sh~=X.resize_h then
            if perf then perf.sizes=perf.sizes+1 end
            if not X.resize_w then
                X.clear_images();X.cancel_drag();hits={};hover_id=nil
            end
            X.resize_w,X.resize_h=sw,sh
            X.resize_until=now+.085
            X.active_until=math.max(X.active_until or 0,X.resize_until+.05)
        end
        dirty=true
    end
    return true
end
function layout(sw,sh)
    if not sw then sw,sh=mp.get_osd_size() end
    if not sw or sw<=0 or not sh or sh<=0 then return false end
    X.osd_w=sw;X.osd_h=sh
    local a=sw/sh
    X.portrait_layout=a<1.30
    local scale=clamp(tonumber(prefs.ui_scale) or 100,80,120)/100
    local width=math.max(960,540*a)
    if X.portrait_layout and not (mode=='music' and a>=1.18 and sw>=760) then width=math.max(660,960*a/1.55) end
    -- Use native-sized controls in modest windows. The smallest canvas still
    -- fits track controls horizontally and a header, scrolled body and footer.
    local preferred=math.min(sw,width)/scale
    W=math.ceil(math.max(560,420*a,preferred))
    H=math.floor(W/a+.5)
    X.narrow_playback=mode=='panel' and (sw<600 or X.portrait_layout or W<800)
    X.apply_video_margins(mode);return true
end
function X.full_app_presentation()
    return prefs.matrix_presentation=='Full window' and mode~='clean' and mode~='panel' and mode~='music'
end

function X.menu_size(max_width,normal,portrait)
    if X.full_app_presentation() then return W,H end
    return math.min(max_width,W-24),X.adaptive_height(normal,portrait or normal)
end
function X.adaptive_height(normal,portrait)
    return math.min(X.portrait_layout and portrait or normal,H-24)
end
