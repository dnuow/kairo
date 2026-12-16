function hit(id,x,y,w,h,fn,index) hits[#hits+1]={id=id,x=x,y=y+shift,w=w,h=h,fn=fn,index=index} end
-- Group only the targets registered while painting this row. Fluid transitions
-- deduplicate the shared rectangle by identity. Click and press bounds stay local.
function X.row_focus_bounds(first,x,y,w,h)
    if not X.blend_targets then return end
    local bounds={x=x,y=y+shift,w=w,h=h}
    for i=first,#hits do hits[i].focus_bounds=bounds end
end
function contains(b,x,y) return x>=b.x and x<b.x+b.w and y>=b.y and y<b.y+b.h end
function X.pointer_target(x,y)
    for _,target in ipairs(hits) do if contains(target,x,y) then return target end end
end
-- Keep settled values cheap. Only controls in flight need a clock.
function tween(id,target,rate)
    if X.anim_seen then X.anim_seen[id]=true end
    local state=anim[id]
    if state==nil or state==target then anim[id]=target;return target end
    local moving=type(state)=='table'
    local old=moving and state.value or state
    local a=X.settings_search_edit and 0 or X.motion_ms()
    if a<=0 then anim[id]=target; return target end
    if prefs.motion_style=='Fluid' and not rate then
        if X.blend_targets and not moving then
            X.blend_targets[id]=state
            anim[id]=target
            return target
        end
        local now=X.frame_time or mp.get_time()
        if not moving or state.target~=target then
            -- Reverse from the last drawn shade. A short crossing should
            -- unwind quickly, even when the prior UI tick was long ago.
            local span=moving and math.max(.35,math.sqrt(math.abs(target-old))) or 1
            local duration=a*.001*span
            state={from=old,target=target,duration=duration,
                start=now-math.min(X.refresh_interval(),duration*.12)}
            anim[id]=state
        end
        local t=clamp((now-state.start)/state.duration,0,1)
        if t>=1 then anim[id]=target;return target end
        -- Respond immediately, then ease into the final shade at zero speed.
        local ease=t*(1+t*(1-t))+.35*t*(1-t)^2
        state.value=state.from+(target-state.from)*ease
        active_animation=true
        return state.value
    end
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
    local t=clamp(((X.frame_time or mp.get_time())-p.time)/(duration/1000),0,1)
    if t>=1 then return 0 end
    if X.blend_targets then
        if not p.blended then X.blend_press=p end
        return 0
    end
    active_animation=true
    if prefs.motion_style=='Fluid' then return (1-t)^2*(1+2*t) end
    return (1-t)^2
end
