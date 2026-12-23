X.settings_positions={}
X.category_offset=0
X.scrollbars={}
function X.base_settings_capacity()
    local height=select(2,X.page_size())-150
    local scale=clamp(tonumber(prefs.text_scale) or 100,80,120)/100
    local pitch=(prefs.density=='Compact' and 35 or 46)*math.max(1,scale)
    if prefs.language=='JP / EN' or prefs.language=='EN / JP' then pitch=math.max(pitch,46*scale) end
    if X.portrait_layout then pitch=math.max(pitch,66*scale) end
    return math.max(3,math.floor(height/pitch))
end
function X.settings_capacity(sidebar)
    local count=X.base_settings_capacity()
    if sidebar or X.portrait_layout then
        local w,h=X.page_size()
        local g=X.settings_layout(w,h,mode~='setting-search' and cats[category],count)
        return sidebar and g.nav or g.count
    end
    return count
end
function X.scroll_selection(total,count,step)
    -- A pinned toolbar participates in keyboard navigation but never scrolls with the files.
    step=step or 1
    local g=X.list_geometry
    if g and g.mode==mode and g.fixed and g.fixed>0 then
        if sel<=g.fixed then return end
        local idx=sel-g.fixed
        if idx<=offset then offset=math.floor((idx-1)/step)*step end
        if idx>offset+count then offset=math.ceil((idx-count)/step)*step end
        offset=clamp(offset,0,math.max(0,math.ceil((total-g.fixed-count)/step)*step))
        return
    end
    if sel<=offset then offset=math.floor((sel-1)/step)*step end
    if sel>offset+count then offset=math.ceil((sel-count)/step)*step end
    offset=clamp(offset,0,math.max(0,math.ceil((total-count)/step)*step))
end
local positions={}
local function over_pane(p)
    return input_mode=='mouse' and mx and my and (not X.dropdown or p.dropdown)
        and mx>=p.left and mx<p.right and my>=p.top and my<p.bottom or false
end
function X.scrollbar_pointer_changed()
    for _,bar in pairs(X.scrollbars) do
        if bar.pane and over_pane(bar.pane)~=bar.pane.over then return true end
    end
end
function X.scrollbar_thumb(id,left,x,y,h,top,thumb,position,idle_width)
    local pane={left=left,right=x+10,top=y+shift,bottom=y+shift+h,dropdown=id=='scroll-dropdown'}
    pane.over=over_pane(pane)
    local hot=hover_id==id or X.scroll_drag and X.scroll_drag.id==id
    local now=X.frame_time or mp.get_time()
    local state=positions[id]
    if not state or state.page~=mode or state.opened~=opened or state.height~=h then
        state={page=mode,opened=opened,height=h,until_time=0}
        positions[id]=state
    elseif state.position~=position then
        state.until_time=now+.85
    end
    state.position=position
    local visible=hot or pane.over or prefs.scrollbars=='Always' or now<state.until_time
    if visible and not hot and not pane.over and prefs.scrollbars~='Always' then
        X.scrollbar_deadline=math.min(X.scrollbar_deadline or state.until_time,state.until_time)
    end
    local a=tween('thumb-'..id,visible and 1 or 0,5)
    if a<.01 then return pane end
    local expand=tween('grip-'..id,hot and 1 or 0,5)
    local thin=math.min(5,idle_width or 5)
    -- Keep the thumb readable at rest and bring out the grip on hover.
    local metal=mix(C.chrome or C.line,C.jade,.48)
    local color=mix(metal,mix(C.jade,C.pearl or C.lcd,.12),expand*.78)
    local alpha=string.format('%02X',math.floor(255-a*(210+36*expand)+.5))
    -- Snap the resting edges to device pixels, interpolating between aligned widths.
    local sx,sy=(X.osd_w or W)/W,(X.osd_h or H)/H
    local function snap(v,s) return math.floor(v*s+.5)/s end
    local rest=math.max(4,math.floor(thin*sx+.5))
    local full=math.max(rest,math.floor(7*sx+.5))
    local pixels=rest+(full-rest)*expand
    local function unit(v) return math.floor(v*64+.5) end
    local l=unit(snap(x+2.5-rest/(2*sx),sx)*(1-expand)+snap(x+2.5-full/(2*sx),sx)*expand)
    local r=l+unit(pixels/sx)
    local t,b=unit(snap(top+shift,sy)),unit(snap(top+shift+thumb,sy))
    -- Keep the outline one device pixel wide at every menu scale.
    local function box(x1,y1,x2,y2,ink,extra)
        add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\p7\\1c&H%s&\\1a&H%s&}m %d %d l %d %d %d %d %d %d%s{\\p0}',
            rgb(ink),alpha,x1,y1,x2,y1,x2,y2,x1,y2,extra or ''))
    end
    local dx,dy=unit(1/sx),unit(1/sy)
    -- Draw the one-pixel rail with the rim so they fade together.
    local rail=unit(math.floor((x+2.5)*sx)/sx)
    local function segment(y1,y2)
        if y2<=y1 then return '' end
        return string.format(' m %d %d l %d %d %d %d %d %d',
            rail,y1,rail+dx,y1,rail+dx,y2,rail,y2)
    end
    box(l,t,r,b,C.line,
        segment(unit(snap(y+shift,sy)),t)..segment(b,unit(snap(y+shift+h,sy))))
    if b-t>4*dy then
        local light=mix(color,C.pearl or C.lcd,.25)
        local shade=mix(color,C.deep or C.black,.32)
        box(l+dx,t+dy,r-dx,b-dy,color)
        box(l+dx,t+dy,r-dx,t+2*dy,light)
        box(l+dx,t+2*dy,l+2*dx,b-2*dy,light)
        box(r-2*dx,t+2*dy,r-dx,b-2*dy,shade)
        box(l+dx,b-2*dy,r-dx,b-dy,shade)
        -- Three recessed grooves with a bright lower lip, aligned to physical pixels.
        local step=math.max(3,math.floor(3*sy+.5))
        local center=unit(snap(top+shift+thumb/2,sy))
        local inset=math.floor(pixels/4)*dx
        if b-t>=(2*step+8)*dy and r-l-2*inset>=2*dx then
            local groove=mix(color,C.deep or C.black,.16+.18*expand)
            local lip=mix(color,light,.4+.42*expand)
            for i=-1,1 do
                local mid=center+unit(i*step/sy)
                box(l+inset,mid-dy,r-inset,mid,groove)
                box(l+inset,mid,r-inset,mid+dy,lip)
            end
        end
    end
    return pane
end
function X.scrollbar(id,left,x,y,h,total,count,position,setter,idle_width)
    if total<=count or h<=4 or prefs.scrollbars=='Hidden' then return end
    local thumb=math.min(h,math.max(22,h*count/total))
    local range=total-count
    local span=h-thumb
    local top=span>0 and y+span*clamp(position/range,0,1) or y
    local pane=X.scrollbar_thumb(id,left,x,y,h,top,thumb,position,idle_width)
    X.scrollbars[id]={pane=pane,id=id,y=y+shift,h=h,thumb=thumb,total=total,count=count,position=position,setter=setter}
    local hit_left=math.max(0,x-5)
    hit(id,hit_left,y,math.min(W,x+10)-hit_left,h,function(_,py)
        local g=X.scrollbars[id]
        if not g or g.total<=g.count or g.h<=g.thumb then return end
        setter(math.floor(clamp((py-g.y-g.thumb/2)/(g.h-g.thumb),0,1)*(g.total-g.count)+.5));dirty=true
    end)
    -- A scrollbar can share padding with the row beside it. Give its grab
    -- area precedence. A subsequently drawn modal still owns its backdrop.
    table.insert(hits,1,table.remove(hits))
end
function X.scroll_drag_to(y)
    local g=X.scroll_drag
    if not g then return end
    if g.id and X.scrollbars and next(X.scrollbars)~=nil then
        local fresh=X.scrollbars[g.id]
        if not fresh then X.scroll_drag=nil;return end
        if fresh~=g then fresh.anchor=g.anchor;X.scroll_drag=fresh;g=fresh end
    end
    if g.total<=g.count or g.h<=g.thumb then return end
    local position=clamp((y-g.y-(g.anchor or g.thumb/2))/(g.h-g.thumb),0,1)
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
    if category>X.category_offset+X.settings_capacity(true) then X.category_offset=category-X.settings_capacity(true) end
    dirty=true
end
function X.wheel(direction)
    if perf then perf.input_at=mp.get_time() end
    if perf_report or X.editing or X.dialog then return end
    if X.context_move and X.context_move(direction<0 and 'up' or 'down') then return end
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
    if mode=='font-preview' then X.font_move(direction*3,true);return end
    if X.collection_focus then X.collection_focus=nil;dirty=true end
    if mode=='settings' or mode=='setting-search' then
        local g=X.settings_geometry;if not g then return end
        if py<g.y or py>=g.y+g.h then return end
        if px<g.catx-10 or px>g.rowx+g.roww+12 then return end
        if px>=g.catx-4 and px<g.rowx-8 then
            X.category_offset=clamp(X.category_offset+direction,0,math.max(0,#cats-X.settings_capacity(true)))
        elseif px>=g.rowx-8 then
            local total=mode=='setting-search' and #X.setting_search_rows() or #cats[category].rows
            offset=clamp(offset+direction,0,math.max(0,total-X.settings_capacity()))
            if mode=='setting-search' then sel=clamp(sel,offset+1,math.max(offset+1,math.min(total,offset+X.settings_capacity()))) else settings_row=clamp(settings_row,offset+1,math.min(total,offset+X.settings_capacity()));X.settings_store() end
        else return end
        dirty=true
    elseif mode=='library' then
        local nav=X.library_nav_geometry
        if nav and py>=nav.y and py<nav.y+nav.h and px>=nav.x-4 and px<nav.x+nav.w+8 then X.nav_offset=clamp(X.nav_offset+direction,0,math.max(0,#X.nav-(nav.count or 7)));dirty=true;return end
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
        local index=clamp(math.floor((px-g.x)*10/g.w)+1,1,10)
        X.eq_band=index;X.eq_adjust(index,-direction)
    elseif mode=='music' and X.music_queue_geometry and px>=X.music_queue_geometry.x and px<=X.music_queue_geometry.x+X.music_queue_geometry.w and py>=X.music_queue_geometry.y and py<=X.music_queue_geometry.h+X.music_queue_geometry.y then X.music_queue_scroll(direction)
    elseif mode=='music' and X.music_lyric_geometry and px>=X.music_lyric_geometry.x and px<=X.music_lyric_geometry.x+X.music_lyric_geometry.w and py>=X.music_lyric_geometry.y and py<=X.music_lyric_geometry.y+X.music_lyric_geometry.h then X.music_lyric_scroll(direction)
    elseif mode=='clean' or mode=='panel' or mode=='music' then
        local g=X.control_geometry and X.control_geometry['speed-control']
        if mode~='clean' and g and px>=g.x and px<=g.x+g.w and py>=g.y and py<=g.y+g.h then mp.commandv('add','speed',tostring(-direction*.05)) else mp.commandv('add','volume',tostring(-direction*(tonumber(prefs.volume_step) or 2))) end
    end
end
