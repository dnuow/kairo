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
            X.resize_until=now+.06
            X.active_until=math.max(X.active_until or 0,X.resize_until+.03)
        end
        dirty=true
    end
    return true
end
function layout(sw,sh)
    if not sw then sw,sh=mp.get_osd_size() end
    if not sw or sw<=0 or not sh or sh<=0 then return false end
    X.osd_w=sw;X.osd_h=sh
    local a=sw/sh;X.portrait_layout=a<1.30;X.narrow_playback=mode=='panel' and (sw<600 or a<1.30)
    local scale=clamp(tonumber(prefs.ui_scale) or 100,80,120)/100
    local width=math.max(960,540*a)
    if X.portrait_layout or sw<600 then width=math.max(660,960*a/1.55) end
    if X.narrow_playback then width=math.max(660,width) end
    W=math.max(550,math.floor(width/scale));H=math.floor(W/a+.5)
    X.apply_video_margins(mode);return true
end
function X.adaptive_height(normal,portrait)
    return math.min(X.portrait_layout and portrait or normal,H-24)
end
