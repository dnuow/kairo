function X.resize_check(sw,sh,now)
    if not sw or not sh or sw<=0 or sh<=0 then
        if X.osd_w or X.osd_h then X.clear_images();X.cancel_drag();hits={};hover_id=nil end
        X.osd_w,X.osd_h=nil,nil
        X.resize_until=nil
        return false
    end
    if X.osd_w and (sw~=X.osd_w or sh~=X.osd_h) then
        if sw~=X.resize_w or sh~=X.resize_h then
            X.clear_images();X.cancel_drag();hits={};hover_id=nil
            X.resize_w,X.resize_h=sw,sh
            X.resize_until=now+.14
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
    local a=sw/sh;X.portrait_layout=a<1.30
    local scale=clamp(tonumber(prefs.ui_scale) or 100,80,120)/100
    local width=math.max(960,540*a)
    if X.portrait_layout then width=math.max(660,960*a/1.55) end
    -- Use native-sized controls in modest windows. The smallest canvas still
    -- fits track controls horizontally and a header, scrolled body and footer.
    local preferred=math.min(sw,width)/scale
    W=math.ceil(math.max(560,420*a,preferred))
    H=math.floor(W/a+.5)
    X.narrow_playback=mode=='panel' and (sw<600 or X.portrait_layout or W<800)
    X.apply_video_margins(mode);return true
end
function X.full_matrix_backdrop()
    if prefs.matrix_presentation~='Full window' then return false end
    if mode=='home' then return true end
    if mode=='music' or mode=='panel' or mode=='clean' then return false end
    for i=#X.ui_stack,1,-1 do
        local origin=X.ui_stack[i].mode
        if origin=='home' then return true end
        if origin=='music' or origin=='panel' or origin=='clean' then return false end
    end
    return false
end
function X.adaptive_height(normal,portrait)
    return math.min(X.portrait_layout and portrait or normal,H-24)
end
