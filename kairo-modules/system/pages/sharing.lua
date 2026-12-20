-- Transfer screens share the same actions and indices as keyboard navigation.
-- Only visible rows own surfaces, labels and hit targets.
local function ui(text)
    return X.ui_text and X.ui_text(text) or text
end
local function jp(text)
    return X.translations and X.translations[text] or text
end
local function label(x,y,w,text,sz,color,right,bold)
    if w<=1 then return end
    X.label(right and x+w or x,y,text,sz,color,right and 6 or 4,EN,
        {x-1,y-sz,x+w+1,y+sz},bold,true)
end

function X.sharing_room_icon()
    local room=X.jam_room()
    return room and (room.watch and 'watch-together' or 'jams') or 'transfers'
end
local function key(rows,i,x,y,w,h,primary)
    local r=rows[i]
    button('row'..i,x,y,w,h,jp(r.title),r.title,r.fn,sel==i,i,nil,nil,primary and .74 or nil)
end

local function viewport(x,y,w,h,total,pitch,base,passive)
    local cap=X.layout.capacity(h,pitch)
    if input_mode=='keyboard' and not passive then
        if sel>base and sel<=base+offset then offset=sel-base-1 end
        if sel>base+offset+cap then offset=sel-base-cap end
    end
    offset=clamp(offset,0,math.max(0,total-cap))
    local function scroll(v)
        offset=clamp(v,0,math.max(0,total-cap))
        if not passive and total>0 then sel=clamp(sel,base+offset+1,base+math.min(total,offset+cap)) end
        dirty=true
    end
    X.list_geometry={mode=mode,x=x,y=y,w=w,h=h,count=cap,fixed=base,scroll=function(d) scroll(offset+d) end}
    rect(x,y,w,h,C.deep)
    if total>cap then
        X.scrollbar('share-scroll',x,x+w-6,y+1,h-2,total,cap,offset,scroll,4)
        w=w-X.layout.scroll_gutter(total,cap,10)
    end
    return math.min(cap,total-offset),w,math.min(pitch+3,math.floor(h/cap))
end

local function mast(x,y,w,title,detail,stat,badge)
    X.row_surface(x,y,w,54,C.chrome,C.deep)
    X.panel_light(x,y,w,14)
    local inset=w>470 and 60 or 14
    if inset==60 then icon(x+31,y+27,badge,C.pearl,C.deep,34) end
    local room=stat and math.min(w*.44,270) or 0
    label(x+inset,y+18,w-inset-room-14,ui(title),19,C.pearl)
    label(x+inset,y+37,w-inset-room-14,ui(detail),12,C.mute)
    if stat then label(x+w-room,y+27,room-13,stat,15,C.jade,true) end
end

local function present_location(p,title)
    return (X.soulseek_cache_label and X.soulseek_cache_label(p,title)) or p
end
local function destination(rows,x,y,w,i)
    local open=rows.open
    local change=rows.folder and 'Change' or 'Choose folder'
    local id=i and 'row'..i or 'share-destination'
    local btn=rows.folder and 81 or 116
    local right=x+w-btn-3
    rect(x,y,w,34,C.deep)
    local caption=ui('Save to')
    local inset=math.min(math.floor(w*.32),math.max(77,math.ceil(X.text_width(caption,13,EN,false))+26))
    label(x+11,y+17,inset-21,caption,13,C.jade)
    if open then
        button('share-open',right-103,y+3,99,28,jp('Open folder'),'Open folder',open,false,nil,nil,nil,nil,nil,'satin')
        right=right-103
    end
    local path=present_location(rows.folder) or ui('Choose before the first download')
    local max=right-x-inset-11
    if rows.space and max>265 then
        local reserve=X.text_width(rows.space,12,EN,false)+14
        max=max-reserve-6
        label(right-reserve-8,y+17,reserve,rows.space,12,C.mute,true)
    end
    if rows.folder and #path*7>max then
        local tail=path:match('([^/\\]+)[/\\]?$')
        if tail and tail~=path and X.text_width(path,12,EN,false)>max then path='…  /  '..tail end
    end
    label(x+inset,y+17,max,path,12,open and C.pearl or C.mute)
    button(id,x+w-btn-3,y+3,btn,28,jp(change),change,rows.choose,i and sel==i,i,nil,nil,open and 0 or .20,
        nil,mode=='sharing' and 'compact' or 'raised')
end
X.share_destination=destination

local function cover(r,x,y,side)
    local job=r.job
    local tile=r.cover or job and job.cover
    local path=r.path or job and job.path
    -- A quiet waveform stays in the well while artwork loads or is unavailable.
    if not tile then
        local step=math.floor(side/7)
        for k,scale in ipairs({.22,.45,.68,.35,.19}) do
            local height=math.floor(side*scale)
            rect(x+math.floor(side/2)+(k-3)*step-1,y+math.floor((side-height)/2),2,height,C.mute)
        end
    end
    if prefs.thumbnails~='yes' then return end
    if tile then
        X.thumbs[#X.thumbs+1]={path=tile,x=x,y=y+shift,w=side,h=side,nw=40,nh=40,direct=true}
    elseif path then
        X.thumb(X.share_preview_item(path),x,y,side,side)
    elseif r.index and r.session and not r.session.room then
        local visible=X.share_visible[r.session] or {}
        if #visible<24 then visible[#visible+1]=r.index end
        X.share_visible[r.session]=visible
    end
end

local function file_row(r,i,x,y,w,h,send,host)
    local id='row'..i
    local hot=not host and focused(id,sel==i)
    local fg=r.excluded and C.mute or C.pearl
    local mid=y+h/2
    local action=host and 0 or (w<490 and 75 or 100)
    local type_width=w<430 and 38 or 87
    if hot then
        rect(x,y,w,h,mix(C.deep,C.jade,.18))
        X.panel_light(x,y,w,9)
    elseif i%2==0 then rect(x,y,w,h,mix(C.deep,C.chrome,.18)) end
    local edge_size=math.min(28,h-4)
    rect(x+8,mid-edge_size/2,edge_size,edge_size,C.panel)
    cover(r,x+8,mid-edge_size/2,edge_size)
    if type_width>38 then
        rect(x+42,mid-9,41,18,mix(C.chrome,C.deep,.40))
        local ext=r.title:match('%.([%w]+)$') or ''
        X.label(x+62,mid,ext:upper(),10,C.jade,5,EN,{x+43,y,x+82,y+h},true,true)
    end
    local edge=x+w-action-12
    label(x+type_width+10,mid,edge-x-type_width-102,r.title,14,fg)
    label(edge-81,mid,81,r.value,12,C.mute,true)
    if host then return end
    local job=r.job
    local text=send and (r.excluded and 'Excluded' or 'Included') or r.partial and 'Resume' or 'Save'
    if job then
        text=job.status=='Downloading' and math.floor(100*job.done/job.size)..'%'
            or job.status=='Checking saved blocks' and 'Checking'
            or job.status=='Not enough space' and 'No space' or job.status
        rect(x,y+h-2,math.floor(w*clamp(job.done/job.size,0,1)),2,C.jade)
    end
    local bx,by,bw,bh=x+w-action,y+3,action-4,h-6
    local ink,_,sink=X.button_face(id,bx,by,bw,bh,sel==i,nil,send and not r.excluded and .46 or nil)
    X.label(bx+bw/2,by+bh/2+sink,ui(text),12,ink,5,EN,{bx+2,by,bx+bw-2,by+bh+sink},false,true)
    if send or job then hit(id,x,y,w,h,r.fn,i)
    else hit(id,bx,by,bw,bh,r.fn,i) end
end

local function files(rows,x,y,w,foot)
    local host,send=rows.kind=='host',rows.kind=='send'
    local base=(rows.first_file or (#rows+1))-1
    local n=host and #rows.offered or #rows-base
    local controls={}
    for i=1,base do controls[rows[i].kind]=i end
    local data=rows.session or {}
    local status=rows[controls.info or controls.summary or controls.primary or 1]
    local title=send and 'Select originals' or host and 'Sending media' or 'Incoming files'
    local detail,stat=status.sub,status.value
    if host then
        title=data.message or title
        detail=rows.status
        stat=ui('%s connected'):gsub('%%s',tostring(data.recipients or 0))
    elseif n==0 or send and not controls.primary then title=status.title;stat=nil
    elseif data.message and data.message~='Connected' then title=data.message end
    mast(x,y,w,title,detail,stat,(send or host) and 'send-media' or 'receive-media')
    y=y+60
    if controls.folder then
        destination(rows,x,y,w,controls.folder)
        y=y+40
    elseif controls.action then
        local i=controls.action
        local r=rows[i]
        rect(x,y,w,32,C.deep)
        label(x+10,y+16,w-100,ui(r.title),13,C.pearl)
        button('row'..i,x+w-87,y+2,85,28,jp(r.value),r.value,r.fn,sel==i,i)
        y=y+38
    end
    if n>0 then
        local h=foot-y-31
        local count,width,pitch=viewport(x,y+23,w,h,n,30,base,host)
        X.row_surface(x,y,w,23,C.chrome,C.panel)
        local action=host and 0 or (width<490 and 75 or 100)
        label(x+10,y+12,width-action-120,host and (ui('ORIGINAL FILES')..'   /   '..n) or ui('FILE NAME'),10,C.jade,false,true)
        label(x+width-action-95,y+12,83,ui('SIZE'),10,C.mute,true,true)
        if action>0 then
            X.label(x+width-action/2-2,y+12,ui(send and 'SELECTION' or 'DOWNLOAD'),9,C.mute,5,EN,nil,true,true)
        end
        for k=1,count do
            local j=offset+k
            local r=host and {path=rows.offered[j].path,title=X.basename(rows.offered[j].path),value=X.share_size(rows.offered[j].size)} or rows[base+j]
            file_row(r,host and j or base+j,x,y+23+(k-1)*pitch,width,pitch,send,host)
        end
    else
        X.list_geometry=nil
        local mid=(y+foot)/2
        icon(x+w/2,mid-8,(send or host) and 'send-media' or 'receive-media',C.mute,C.deep,42)
    end
    local extra=controls.add or controls.transfers
    local unit=math.min(128,math.floor((w-18)/4.4))
    button('soft1',x,foot,unit,36,'戻る','Back',back)
    if extra then key(rows,extra,x+unit+6,foot,unit,36) end
    local right=x+w
    if controls.primary then
        local primary_width=math.floor(unit*1.4+.5)
        right=right-primary_width
        key(rows,controls.primary,right,foot,primary_width,36,true)
        right=right-6
    end
    if controls.stop then key(rows,controls.stop,right-unit,foot,unit,36) end
end

local function permission(id,x,cy,w,on,fn,i)
    X.setting_switch('share'..id,x,cy,w,28,on,function(value)
        if (value=='yes')~=on then fn() end
    end,i)
end

local function room_action(id,x,mid,w,value,row,i)
    local right=x+w
    local save=row.title=='Get this track' or row.title=='Get this album' or row.kind=='file' and not row.job
    local caption=ui(save and 'Save' or value)
    local size=13
    local bw=math.min(w,math.max(72,math.ceil(X.text_width(caption,size,EN))+22))
    if save then
        bw=math.min(bw,math.floor(w*.52))
        label(x,mid,w-bw-7,ui(value),12,C.mute,true)
    end
    if value=='Open' then
        -- The row itself is the navigation target.
        local ink=focused(id,sel==i) and C.pearl or C.jade
        local cy=mid+(X.press_feedback(id)>.35 and 1 or 0)
        label(x,cy,w-22,caption,size,ink,true)
        polygon(right-9,cy,{-3,-5,-1,-5,4,0,-1,5,-3,5,2,0},ink)
        return
    end
    local bx,by=right-bw,mid-14
    local fg,sink
    if save then
        fg,sink=X.action_key_face(id,bx,by,bw,28,sel==i,false,'home_satin')
    else
        fg,sink=X.micro_key_face(id,bx,by,bw,28,sel==i,value=='Revoke' and 'compact_inset' or 'compact')
    end
    X.label(bx+bw/2,mid+sink,caption,size,fg,5,EN,{bx+4,by,right-4,by+28},false,true)
    hit(id,bx,by,bw,28,row.fn,i)
end

local function download_control(id,right,mid,limit,value,i)
    local caption=ui(value)
    local w=math.min(limit,math.max(68,math.ceil(X.text_width(caption,13,EN,false))+18))
    local x,y=right-w,math.floor(mid-11)
    local fg,sink=X.micro_key_face(id,x,y,w,23,sel==i)
    X.label(x+w/2,y+11.5+sink,caption,13,fg,5,EN,{x+4,y,x+w-4,y+23},false,true)
end

local function preferences_grid(rows,x,y,w,foot)
    local gap=12
    local col=X.layout.span(w,2,gap)
    local permissions=#rows-3
    offset=0
    local enabled=0
    for i=1,permissions do if rows[i].value=='ON' then enabled=enabled+1 end end
    for side=0,1 do
        local left=x+side*(col+gap)
        local title=side==0 and 'Room permissions' or 'Downloads'
        local count=side==0 and permissions or 3
        local pitch=(foot-y-61)/count
        local summary=side==0 and (enabled..' / '..permissions) or ui(rows[#rows].value)
        X.row_surface(left,y,col,47,C.chrome,C.deep)
        X.panel_light(left,y,col,12)
        icon(left+29,y+23,side==0 and 'jams' or 'transfers',C.pearl,C.deep,30)
        local reserve=side==0 and 54 or math.min(col*.33,121)
        label(left+52,y+23,col-reserve-58,ui(title),18,C.pearl)
        label(left+col-reserve,y+23,reserve-12,summary,13,C.jade,true)
        for k=1,count do
            local i=side*permissions+k
            local r=rows[i]
            local top=y+53+(k-1)*pitch
            local id='row'..i
            local hot=focused(id,sel==i)
            local toggle=r.value=='ON' or r.value=='OFF'
            local on=r.value=='ON'
            local bg=mix(C.deep,C.jade,hot and .17 or .075)
            X.row_surface(left,top,col,pitch-5,mix(bg,C.chrome,.24),bg)
            X.panel_light(left,top,col,9)
            local bw=math.min(col*.36,148,toggle and 68 or math.max(68,math.ceil(X.text_width(ui(r.value),13,EN,false))+18))
            local bx=left+col-bw-13
            local mid=top+(pitch-5)/2
            local text=r.title=='Download folder' and rows.folder and present_location(r.sub) or ui(r.sub)
            local lines=X.wrap_readable and X.wrap_readable(text,col-bw-40,13,EN,false) or {text}
            local extra=#lines>1 and pitch>=76
            local title_y=mid-(extra and 16 or 10)
            label(left+14,title_y,col-bw-33,ui(r.title),16,C.pearl)
            for j=1,extra and 2 or 1 do
                label(left+14,title_y+22+(j-1)*15,col-bw-38,lines[j],13,mix(C.mute,C.pearl,.25))
            end
            if toggle then permission(id,bx,mid,bw,on,r.fn,i)
            else
                download_control(id,bx+bw,mid,bw,r.value,i)
            end
            hit(id,left,top,col,pitch-5,r.fn,i)
        end
    end
    button('soft1',x,foot,130,36,'戻る','Back',back)
    label(x+146,foot+18,w-146,ui('Only share originals with people you trust'),13,C.mute,true)
end

local function activity(rows,x,y,w,foot)
    local settings=mode=='sharing-settings'
    X.sharing_grid=settings and w>=746 and foot-y>=356 and #rows==8
    if X.sharing_grid then preferences_grid(rows,x,y,w,foot);return end
    local detail=mode=='sharing-job'
    local room=mode=='sharing-files'
    local transfers=mode=='sharing-transfers'
    local heading=settings and 'Sharing settings' or detail and 'Transfer details' or room and 'Room sharing' or 'Transfer activity'
    local note=rows[1] and rows[1].kind=='empty' and 'Send or receive media to get started' or settings and 'Choose where files go and how much bandwidth to use'
        or detail and 'Completed files stay on disk' or room and 'Only share originals with people you trust'
        or 'Select a transfer to pause, resume or find a saved file'
    if transfers or detail then
        local title=detail and 'Completed files stay on disk' or rows.transfer_status or note
        X.deck_heading(x,y,w,ui(title),ui(title),rows.transfer_count)
        if rows.transfer_ratio then X.recent_progress(x,y+25,w,rows.transfer_ratio) end
        y=y+36
        if transfers then destination(rows,x,y,w);y=y+42 end
    else
        mast(x,y,w,heading,rows.transfer_status or note,rows.transfer_count,settings and 'settings' or room and X.sharing_room_icon() or 'transfers')
        if rows.room_state and rows.active then X.panel_light(x,y,w,10) end
        y=y+62
    end
    local unit=math.min(158,(w-12)/3)
    if transfers then
        X.role_soft(x,foot,w,{{'戻る','Back',back},{'操作ログ','Activity log',function() set_mode('activity-log') end},
            {'共有設定','Sharing settings',function() set_mode('sharing-settings') end}},36)
    else button('soft1',x,foot,unit,36,'戻る','Back',back) end
    if room then
        button('soft2',x+w-unit*2-6,foot,unit,36,'操作ログ','Activity log',function() set_mode('activity-log') end)
        button('soft3',x+w-unit,foot,unit,36,'共有設定','Sharing settings',function() set_mode('sharing-settings') end)
    end
    if #rows==0 or rows[1].kind=='empty' then
        local mid=(y+foot)/2
        icon(x+w/2,mid-33,'transfers',C.mute,C.deep,42)
        X.label(x+w/2,mid+3,ui('No transfers'),16,C.pearl,5,EN,nil,false,true)
        X.label(x+w/2,mid+25,ui('Sends and downloads will appear here'),11,C.mute,5,EN,nil,false,true)
        return
    end
    local count,width,pitch=viewport(x,y,w,foot-y-8,#rows,(detail or transfers) and 64 or settings and 51 or 54,0)
    for k=1,count do
        local i=offset+k
        local r=rows[i]
        local top=y+(k-1)*pitch
        local id='row'..i
        local hot=focused(id,sel==i)
        local read_only=r.kind=='info' or detail and r.kind=='transfer'
        local aside=r.progress and not detail and 75 or math.min(w*.36,read_only and 225 or room and 128 or 172)
        if detail and not read_only and (not r.value or r.value=='') then aside=32 end
        if room and (r.title=='Get this track' or r.title=='Get this album' or r.kind=='file') then
            aside=math.min(w*.42,184)
        end
        local px=x+width-aside-6
        local value=r.value~='' and r.value or (read_only and '' or detail and r.title or 'Open')
        if (detail or transfers) and r.job then
            local a=tween(id,hot and not read_only and 1 or 0)
            local light,base=X.layout.surface(mix(C.panel,C.chrome,.20+a*.28),mix(C.deep,C.panel,.45))
            bevel(x+1,top+1,width-2,pitch-4,light,base,'compact')
            aside=math.min(width*.40,math.max(64,math.ceil(X.text_width(value,13,EN))+24))
            px=x+width-aside-7
        elseif room and (value=='Revoke' or value=='ON') then
            rect(x,top,width,pitch,mix(C.deep,C.jade,hot and .24 or .12))
        elseif hot and not read_only then
            rect(x,top,width,pitch,mix(C.deep,C.jade,.20))
        end
        if not r.job then X.divider(x,top+pitch-1,width) end
        local inset=13
        if r.job then
            inset=61
            rect(x+11,top+pitch/2-20,38,38,C.panel)
            cover(r,x+11,top+pitch/2-20,38)
        end
        local mid=top+pitch/2-(r.progress and 4 or 0)
        label(x+inset,mid-10,width-aside-inset-18,r.job and r.title or ui(r.title),15,C.pearl)
        label(x+inset,mid+9,width-aside-inset-18,(r.title=='Show in folder' or r.title=='Download folder' and rows.folder) and present_location(r.sub) or ui(r.sub),12,mix(C.mute,C.pearl,.20))
        if r.progress then
            X.recent_progress(x+inset,top+pitch-14,width-inset-14,clamp(r.progress,0,1))
        end
        if value=='OFF' or value=='ON' then
            permission(id,px,top+pitch/2,aside,value=='ON',r.fn,i)
        elseif detail and not read_only and (r.value=='' or r.value==nil) then
            X.label(x+width-20,mid,'›',19,hot and C.pearl or C.mute,5,EN)
        elseif settings and not read_only then
            download_control(id,px+aside,top+pitch/2,aside,value,i)
        elseif room and not read_only and not r.progress and r.kind~='upload' then
            room_action(id,px,top+pitch/2,aside,value,r,i)
        elseif read_only or r.progress or r.kind=='upload' then
            label(px,mid,aside-7,ui(value),13,r.job and C.pearl or C.jade,true)
        else
            local bw=math.min(aside,math.max(76,math.ceil(X.text_width(ui(value),12,EN))+26))
            local bx,by=px+aside-bw,top+pitch/2-13
            local ink,dy=X.micro_key_face(id,bx,by,bw,26,sel==i,'satin')
            X.label(bx+bw/2,by+13+dy,ui(value),12,ink,5,EN,{bx+4,by,bx+bw-4,by+26},false,true)
            hit(id,bx,by,bw,26,r.fn,i)
        end
        if not read_only and (settings or r.title~='Download folder') then hit(id,x,top,width,pitch,r.fn,i) end
    end
end

function X.draw_shared_files()
    X.share_visible={}
    local rows=X.sharing_rows()
    local w,h=X.menu_size(890,mode=='sharing-settings' and 552 or mode=='sharing-files' and rows.room_state and 516 or 510,660)
    if mode=='sharing-transfers' or mode=='sharing-job' then
        local detail=mode=='sharing-job'
        local count=math.max(2,#rows)
        local target=(detail and 148 or 190)+count*66
        w,h=X.layout.dialog(detail and 690 or 820,math.min(h,target))
    end
    local title=list_names[mode][2]
    local x,y=frame(w,h,X.translations and X.translations[title] or title,title)
    sel=clamp(sel,1,math.max(1,#rows))
    X.list_geometry=nil
    local draw=rows.kind and files or activity
    draw(rows,x+14,y+56,w-28,y+h-48)
end
