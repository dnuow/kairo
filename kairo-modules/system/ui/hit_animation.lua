function hit(id,x,y,w,h,fn,index) hits[#hits+1]={id=id,x=x,y=y+shift,w=w,h=h,fn=fn,index=index} end
function contains(b,x,y) return x>=b.x and x<b.x+b.w and y>=b.y and y<b.y+b.h end
function X.pointer_target(x,y)
    for _,target in ipairs(hits) do if contains(target,x,y) then return target end end
end
function tween(id,target,rate)
    if X.anim_seen then X.anim_seen[id]=true end
    local old=anim[id]; if old==nil then old=target end
    if old==target then anim[id]=target;return target end
    local a=X.settings_search_edit and 0 or X.motion_ms()
    if a<=0 then anim[id]=target; return target end
    local speed=rate or (prefs.motion_style=='Classic' and 3.6 or 5.2)
    local k=1-math.exp(-math.max(.001,motion)*speed/(a/1000))
    local v=old+(target-old)*k
    if math.abs(v-target)<.005 then v=target else active_animation=true end
    anim[id]=v; return v
end
function focused(id,keyboard_focus)
    return input_mode=='keyboard' and (X.collection_focus==id or not X.collection_focus and keyboard_focus)
        or input_mode=='mouse' and hover_id==id
end
function X.item_state(id,selected)
    local hot=input_mode=='mouse' and hover_id==id
    local active=selected or hot
    return tween(id,active and 1 or 0),hot,selected
end
function X.press_feedback(id)
    local p=X.pressed_control;if not p or p.id~=id or p.mode~=mode then return 0 end
    local duration=math.min(110,X.motion_ms());if duration<=0 then return 0 end
    local t=clamp((mp.get_time()-p.time)/(duration/1000),0,1)
    if t>=1 then return 0 end;active_animation=true;return (1-t)^2
end
