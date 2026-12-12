-- Transfer screens share the same actions and indices as keyboard navigation.
-- Only visible rows own surfaces, labels and hit targets.
local function label(x,y,w,text,sz,color,right,bold)
    if w<=1 then return end
    X.label(right and x+w or x,y,text,sz,color,right and 6 or 4,EN,
        {x-1,y-sz,x+w+1,y+sz},bold,true)
end

local function key(rows,i,x,y,w,h,primary)
    local r=rows[i]
    button('row'..i,x,y,w,h,r.title,r.title,r.fn,sel==i,i,nil,nil,primary and .74 or nil)
end

local function viewport(x,y,w,h,total,pitch,base,passive)
    local cap=math.max(1,math.floor(h/pitch))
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
        X.scrollbar('share-scroll',x+w-6,y+1,h-2,total,cap,offset,scroll,4)
        w=w-10
    end
    return math.min(cap,total-offset),w,math.min(pitch+3,math.floor(h/cap))
end

local function mast(x,y,w,title,detail,stat,badge)
    grad(x,y,w,54,C.chrome,C.deep)
    rect(x,y,3,54,C.jade)
    local inset=w>470 and 60 or 14
    if inset==60 then icon(x+31,y+27,badge,C.pearl,C.deep,34) end
    local room=stat and math.min(w*.44,270) or 0
    label(x+inset,y+18,w-inset-room-14,title,18,C.pearl,false,true)
    label(x+inset,y+37,w-inset-room-14,detail,12,C.mute)
    if stat then label(x+w-room,y+27,room-13,stat,15,C.jade,true,true) end
end

local function file_row(r,i,x,y,w,h,send,host)
    local id='row'..i
    local hot=not host and focused(id,sel==i)
    local fg=r.excluded and C.mute or C.pearl
    local mid=y+h/2
    local action=host and 0 or (w<490 and 75 or 100)
    local type_width=w<390 and 0 or 57
    if hot then
        rect(x,y,w,h,mix(C.deep,C.jade,.18))
        rect(x,y,3,h,C.jade)
    elseif i%2==0 then rect(x,y,w,h,mix(C.deep,C.chrome,.18)) end
    if type_width>0 then
        rect(x+10,mid-9,41,18,mix(C.chrome,C.deep,.40))
        local ext=r.title:match('%.([%w]+)$') or ''
        X.label(x+30,mid,ext:upper(),10,C.jade,5,EN,{x+11,y,x+50,y+h},true,true)
    end
    local edge=x+w-action-12
    label(x+type_width+10,mid,edge-x-type_width-102,r.title,14,fg)
    label(edge-81,mid,81,r.value,12,C.mute,true)
    if host then return end
    local job=r.job
    local text=send and (r.excluded and 'Excluded' or 'Included') or 'Save'
    if job then
        text=job.status=='Downloading' and math.floor(100*job.done/job.size)..'%' or job.status
        rect(x,y+h-2,math.floor(w*clamp(job.done/job.size,0,1)),2,C.jade)
    end
    local ink=X.button_face(id,x+w-action,y+3,action-4,h-6,sel==i,nil,send and not r.excluded and .46 or nil)
    X.label(x+w-action/2-2,mid,text,12,ink,5,EN,{x+w-action+2,y,x+w-6,y+h},true,true)
    hit(id,x,y,w,h,r.fn,i)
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
        stat=(data.recipients or 0)..' connected'
    elseif n==0 then title=status.title;stat=nil
    elseif data.message and data.message~='Connected' then title=data.message end
    mast(x,y,w,title,detail,stat,send and 'browser' or 'online')
    y=y+60
    local folder=controls.folder or controls.action
    if folder then
        local r=rows[folder]
        local hot=focused('row'..folder,sel==folder)
        rect(x,y,w,32,hot and C.chrome or C.deep)
        local split=controls.folder and 65 or w-96
        label(x+10,y+16,split-10,r.title,11,C.jade,false,true)
        if controls.folder then label(x+split,y+16,w-split-97,r.sub,12,C.pearl) end
        button('row'..folder,x+w-87,y+2,85,28,r.value,r.value,r.fn,sel==folder,folder)
        hit('row'..folder,x,y,w-87,32,r.fn,folder)
        y=y+38
    end
    if n>0 then
        local h=foot-y-31
        local count,width,pitch=viewport(x,y+23,w,h,n,30,base,host)
        grad(x,y,w,23,C.chrome,C.panel)
        local action=host and 0 or (width<490 and 75 or 100)
        label(x+10,y+12,width-action-120,host and ('ORIGINAL FILES   /   '..n) or 'FILE NAME',10,C.jade,false,true)
        label(x+width-action-95,y+12,83,'SIZE',10,C.mute,true,true)
        if action>0 then
            X.label(x+width-action/2-2,y+12,send and 'SELECTION' or 'DOWNLOAD',9,C.mute,5,EN,nil,true,true)
        end
        for k=1,count do
            local j=offset+k
            local r=host and {title=X.basename(rows.offered[j].path),value=X.share_size(rows.offered[j].size)} or rows[base+j]
            file_row(r,host and j or base+j,x,y+23+(k-1)*pitch,width,pitch,send,host)
        end
    else
        X.list_geometry=nil
        local mid=(y+foot)/2
        icon(x+w/2,mid-8,host and 'browser' or 'online',C.mute,C.deep,42)
    end
    local extra=controls.add or controls.transfers
    local unit=math.min(128,(w-18)/4.4)
    button('soft1',x,foot,unit,36,'戻る','Back',back)
    if extra then key(rows,extra,x+unit+6,foot,unit,36) end
    local right=x+w
    if controls.primary then
        right=right-unit*1.4
        key(rows,controls.primary,right,foot,unit*1.4,36,true)
        right=right-6
    end
    if controls.stop then key(rows,controls.stop,right-unit,foot,unit,36) end
end

local function activity(rows,x,y,w,foot)
    local settings=mode=='sharing-settings'
    local detail=mode=='sharing-job'
    local room=mode=='sharing-files'
    local heading=settings and 'Download preferences' or detail and 'Transfer details' or room and 'Room sharing' or 'Transfer activity'
    local note=settings and 'Choose where files go and how much bandwidth to use'
        or detail and 'Completed files stay on disk' or room and 'Only share originals with people you trust'
        or 'Select a transfer to manage it'
    mast(x,y,w,heading,note,nil,settings and 'settings' or 'online')
    y=y+62
    button('soft1',x,foot,math.min(130,w/3),36,'戻る','Back',back)
    if rows[1] and rows[1].kind=='empty' then
        local mid=(y+foot)/2
        icon(x+w/2,mid-33,'browser',C.mute,C.deep,42)
        X.label(x+w/2,mid+3,'No transfers',16,C.pearl,5,EN,nil,true,true)
        X.label(x+w/2,mid+25,'Sends and downloads will appear here',11,C.mute,5,EN,nil,false,true)
        return
    end
    local count,width,pitch=viewport(x,y,w,foot-y-8,#rows,settings and 66 or 54,0)
    for k=1,count do
        local i=offset+k
        local r=rows[i]
        local top=y+(k-1)*pitch
        local id='row'..i
        local hot=focused(id,sel==i)
        local read_only=r.kind=='info' or detail and r.kind=='transfer'
        local aside=math.min(w*.3,165)
        local px=x+width-aside-6
        local value=r.value~='' and r.value or (read_only and '' or detail and r.title or 'Open')
        if hot then
            rect(x,top,width,pitch,mix(C.deep,C.jade,.20))
            rect(x,top,3,pitch,C.jade)
        end
        rect(x,top+pitch-1,width,1,C.line)
        label(x+13,top+pitch/2-10,width-aside-30,r.title,15,C.pearl,false,true)
        label(x+13,top+pitch/2+9,width-aside-30,r.sub,12,C.mute)
        if r.progress then
            rect(x+12,top+pitch-5,width-24,3,C.chrome)
            rect(x+12,top+pitch-5,math.floor((width-24)*clamp(r.progress,0,1)),3,C.jade)
        end
        if read_only or r.progress or r.kind=='upload' then
            label(px,top+pitch/2,aside-7,value,12,C.jade,true,true)
        else
            button(id,px,top+pitch/2-16,aside,32,value,value,r.fn,sel==i,i,nil,nil,value=='ON' and .72 or nil)
        end
        if not read_only then hit(id,x,top,width,pitch,r.fn,i) end
    end
end

function X.draw_shared_files()
    local rows=X.sharing_rows()
    local w,h=X.menu_size(890,mode=='sharing-settings' and 406 or 510,660)
    local title=list_names[mode][2]
    local x,y=frame(w,h,title,title)
    sel=clamp(sel,1,math.max(1,#rows))
    X.list_geometry=nil
    local draw=rows.kind and files or activity
    draw(rows,x+14,y+56,w-28,y+h-48)
end
