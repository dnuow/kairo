X.settings_positions={}
X.category_offset=0
X.scrollbars={}
function X.settings_capacity()
    local height=(X.full_app_presentation() and H or X.adaptive_height(478,850))-148
    local scale=clamp(tonumber(prefs.text_scale) or 100,80,120)/100
    local pitch=(prefs.density=='Compact' and 35 or 46)*math.max(1,scale)
    if prefs.language=='JP / EN' or prefs.language=='EN / JP' then pitch=math.max(pitch,46*scale) end
    if X.portrait_layout then pitch=math.max(pitch,66*scale) end
    return math.max(3,math.floor(height/pitch))
end
function X.scroll_selection(total,count,step)
    -- A pinned toolbar participates in keyboard navigation but never scrolls with the files.
    local g=X.list_geometry
    if g and g.mode==mode and g.fixed and g.fixed>0 then
        if sel<=g.fixed then return end
        offset=clamp(offset,math.max(0,sel-g.fixed-count),sel-g.fixed-1)
        return
    end
    step=step or 1
    if sel<=offset then offset=math.floor((sel-1)/step)*step end
    if sel>offset+count then offset=math.ceil((sel-count)/step)*step end
    offset=clamp(offset,0,math.max(0,math.ceil((total-count)/step)*step))
end
local positions={}
function X.scrollbar_thumb(id,x,y,h,top,thumb,position,idle_width)
    local hot=hover_id==id or X.scroll_drag and X.scroll_drag.id==id
    local now=X.frame_time or mp.get_time()
    local state=positions[id]
    if not state or state.page~=mode then
        state={page=mode,until_time=0}
        positions[id]=state
    elseif state.position~=position or state.hot and not hot then
        state.until_time=now+.85
    end
    state.position=position
    state.hot=hot
    local visible=hot or prefs.scrollbars=='Always' or now<state.until_time
    if visible and not hot and prefs.scrollbars~='Always' then
        X.scrollbar_deadline=math.min(X.scrollbar_deadline or state.until_time,state.until_time)
    end
    local a=tween('thumb-'..id,visible and 1 or 0,5)
    if a<.01 then return end
    local width=hot and 5 or math.min(3,idle_width or 3)
    local left=x+math.floor((5-width)/2)
    local alpha=string.format('%02X',math.floor(255-a*(hot and 255 or 204)+.5))
    local color=hot and C.lcd or C.jade
    if hot then rect(x+2,y,1,h,C.line) end
    rect(left,top+1,width,thumb-2,color,alpha)
    rect(left+1,top,width-2,1,color,alpha)
    rect(left+1,top+thumb-1,width-2,1,color,alpha)
end
function X.scrollbar(id,x,y,h,total,count,position,setter,idle_width)
    if total<=count or prefs.scrollbars=='Hidden' then return end
    local thumb=math.max(22,h*count/total)
    local range=total-count
    local top=y+(h-thumb)*clamp(position/range,0,1)
    X.scrollbar_thumb(id,x,y,h,top,thumb,position,idle_width)
    X.scrollbars[id]={id=id,y=y+shift,h=h,thumb=thumb,total=total,count=count,position=position,setter=setter}
    local hit_left=math.max(0,x-5)
    hit(id,hit_left,y,math.min(W,x+10)-hit_left,h,function(_,py)
        local g=X.scrollbars[id]
        setter(math.floor(clamp((py-g.y-g.thumb/2)/(g.h-g.thumb),0,1)*(g.total-g.count)+.5));dirty=true
    end)
    -- A scrollbar can share padding with the row beside it. Give its grab
    -- area precedence. A subsequently drawn modal still owns its backdrop.
    table.insert(hits,1,table.remove(hits))
end
function X.scroll_drag_to(y)
    local g=X.scroll_drag
    if not g then return end
    local position=clamp((y-g.y-g.anchor)/(g.h-g.thumb),0,1)
    g.setter(math.floor(position*(g.total-g.count)+.5));dirty=true
end
function X.settings_store()
    X.settings_positions[category]={row=settings_row,offset=offset}
end
function X.settings_category(i,focus)
    X.settings_store()
    category=clamp(i,1,#cats)
    local saved=X.settings_positions[category] or {row=1,offset=0}
    settings_row=clamp(saved.row,1,#cats[category].rows)
    offset=clamp(saved.offset,0,math.max(0,#cats[category].rows-X.settings_capacity()))
    settings_focus=focus or 'rows'
    if cats[category].e=='Typography' then X.scan_fonts(false) end
    if category<=X.category_offset then X.category_offset=category-1 end
    if category>X.category_offset+X.settings_capacity() then X.category_offset=category-X.settings_capacity() end
    dirty=true
end
function X.wheel(direction)
    if perf then perf.input_at=mp.get_time() end
    if perf_report then return end
    if X.dropdown then
        local d=X.dropdown;local items=d.items or {};local vis=d.vis or math.min(#items,8)
        local step=#items>24 and 3 or 1
        d.offset=clamp((d.offset or 0)+direction*step,0,math.max(0,#items-vis))
        last_input=mp.get_time();input_mode='mouse';dirty=true;X.wake();return
    end
    if X.library_popup then
        local p=X.library_popup
        p.sel=clamp((p.sel or 1)+direction,1,math.max(1,#(p.rows or {})))
        input_mode='keyboard';hover_id=nil;dirty=true;return
    end
    local sw,sh=mp.get_osd_size();local mouse=mp.get_property_native('mouse-pos')
    if not mouse or not mouse.x or not sw or sw<=0 or not sh or sh<=0 then return end
    local px,py=mouse.x*W/sw,mouse.y*H/sh
    last_input=mp.get_time();input_mode='mouse'
    if X.collection_focus then X.collection_focus=nil;dirty=true end
    if mode=='settings' or mode=='setting-search' then
        local g=X.settings_geometry;if not g then return end
        if py<g.y or py>=g.y+g.h then return end
        if px<g.catx-10 or px>g.rowx+g.roww+12 then return end
        if px>=g.catx-4 and px<g.rowx-8 then
            X.category_offset=clamp(X.category_offset+direction,0,math.max(0,#cats-X.settings_capacity()))
        elseif px>=g.rowx-8 then
            local total=mode=='setting-search' and #X.setting_search_rows() or #cats[category].rows
            offset=clamp(offset+direction,0,math.max(0,total-X.settings_capacity()))
            if mode=='setting-search' then sel=clamp(sel,offset+1,math.max(offset+1,math.min(total,offset+X.settings_capacity()))) else settings_row=clamp(settings_row,offset+1,math.min(total,offset+X.settings_capacity()));X.settings_store() end
        else return end
        dirty=true
    elseif mode=='library' then
        local nav=X.library_nav_geometry
        if nav and py>=nav.y and py<nav.y+nav.h and px>=nav.x-4 and px<nav.x+nav.w+8 then X.nav_offset=clamp(X.nav_offset+direction,0,math.max(0,#X.nav-7));dirty=true;return end
        local servers=X.browser.view=='servers'
        local g=servers and X.list_geometry or X.library_geometry
        if not g or not contains(g,px,py) then return end
        local total=#X.library_rows()
        if servers then
            offset=clamp(offset+direction,0,math.max(0,total-g.count))
            sel=clamp(sel,offset+1,math.max(offset+1,math.min(total,offset+g.count)))
            dirty=true
            return
        end
        if X.coverflow_view() then
            if total>0 and px>=g.x and px<=g.x+g.w and py>=g.y and py<=g.y+g.h then
                sel=clamp(sel+direction,1,total)
                offset=sel-1
                X.browser.focus='content'
                dirty=true
            end
            return
        end
        local step,count=X.library_step(),X.library_capacity()
        offset=clamp(offset+direction*step,0,math.max(0,math.ceil((total-count)/step)*step))
        sel=clamp(sel,offset+1,math.max(offset+1,math.min(total,offset+count)))
        dirty=true
    elseif mode=='profiles' then
        X.profile_move(direction<0 and 'up' or 'down');dirty=true
    elseif mode=='music-visualizer' then X.visualizer_move(direction<0 and 'up' or 'down');dirty=true
    elseif mode=='home' then
        local panel=X.recent_panel
        if panel and px>=panel.x and px<panel.x+panel.w and py>=panel.y and py<panel.y+panel.h then
            if panel.count>0 then
                X.recent_offset=clamp((X.recent_offset or 0)+direction,0,math.max(0,(panel.total or #history)-panel.count))
                dirty=true
            end
            return
        end
        local target=X.pointer_target(px,py)
        if not target or not target.id:match('^tile%d+$') then return end
        input_mode='keyboard';hover_id=nil;sel=clamp(sel+direction,1,#menu)
        X.home_last_sel=sel;dirty=true
    elseif mode=='guide-detail' then X.guide_turn(direction)
    elseif list_names[mode] then
        if mode=='file-browser' then local b=X.file_browser;if b.nav_x and py>=b.nav_y and py<b.nav_y+b.nav_h and px>=b.nav_x and px<=b.nav_x+b.nav_w+5 then b.nav_offset=clamp((b.nav_offset or 0)+direction,0,math.max(0,(b.nav_total or 0)-(b.nav_count or 0)));dirty=true;return end end
        local g=X.list_geometry;if not g or not contains(g,px,py) then return end
        if g.scroll then g.scroll(direction);dirty=true;return end
        local total=X.list_length()
        local count=X.list_capacity();offset=clamp(offset+direction,0,math.max(0,total-count))
        sel=clamp(sel,offset+1,math.max(offset+1,math.min(total,offset+count)))
        dirty=true
    elseif mode=='equalizer' then
        local g=X.eq_geometry;if not g or px<g.x or px>g.x+g.w or py<g.y or py>g.y+g.h then return end
        local w=math.min(900,W-24);local x=(W-w)/2
        local index=clamp(math.floor((px-x-25)/((w-50)/10))+1,1,10)
        X.eq_band=index;X.eq_adjust(index,-direction)
    elseif mode=='music' and X.music_queue_geometry and px>=X.music_queue_geometry.x and px<=X.music_queue_geometry.x+X.music_queue_geometry.w and py>=X.music_queue_geometry.y and py<=X.music_queue_geometry.h+X.music_queue_geometry.y then X.music_queue_scroll(direction)
    elseif mode=='music' and X.music_lyric_geometry and px>=X.music_lyric_geometry.x and px<=X.music_lyric_geometry.x+X.music_lyric_geometry.w and py>=X.music_lyric_geometry.y and py<=X.music_lyric_geometry.y+X.music_lyric_geometry.h then X.music_lyric_scroll(direction)
    elseif mode=='clean' or mode=='panel' or mode=='music' then
        local g=X.control_geometry and X.control_geometry['speed-control']
        if mode~='clean' and g and px>=g.x and px<=g.x+g.w and py>=g.y and py<=g.y+g.h then mp.commandv('add','speed',tostring(-direction*.05)) else mp.commandv('add','volume',tostring(-direction*(tonumber(prefs.volume_step) or 2))) end
    end
end
