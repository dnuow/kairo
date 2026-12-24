-- A grid of individual overlay-add calls can force a refresh per cover.
-- Build one transparent, display-sized BGRA plane for a page of cached tiles.
-- Non-JIT builds, large canvases and non-library previews use the normal path.
local ok,ffi=pcall(require,'ffi')
if not ok or not jit or not jit.status() or rawget(_G,'__KAIRO_MOCK') then return end
local tiles,bytes,serial={},0,0
local limit=10*1024*1024
local plane,capacity=nil,0
-- Avoid interning ~4 MiB of binary Lua strings on each row of seven covers.
-- A single reusable input buffer keeps the collector out of the scroll path.
local input
local crt=ffi.C
if jit.os=='Windows' then
    local loaded,runtime=pcall(ffi.load,'msvcrt')
    if not loaded then return end
    crt=runtime
end
ffi.cdef[[
    void *fopen(const char *, const char *);
    void *_wfopen(const unsigned short *, const unsigned short *);
    size_t fread(void *, size_t, size_t, void *);
    int fseek(void *, long, int);
    int fclose(void *);
]]
local function read_tile(path,n,offset)
    local file
    if jit.os=='Windows' then
        local wide=ffi.new('unsigned short[?]',#path+1)
        if ffi.C.MultiByteToWideChar(65001,8,path,-1,wide,#path+1)==0 then return end
        file=crt._wfopen(wide,ffi.new('unsigned short[3]',114,98,0))
    else file=crt.fopen(path,'rb') end
    if file==nil then return end
    if offset and crt.fseek(file,offset,0)~=0 then crt.fclose(file);return false end
    local count=crt.fread(input,1,offset and n or n+1,file)
    crt.fclose(file)
    return count==n
end
-- Optional native layer. Keep the ASS and bitmap paths available for captures,
-- unsupported devices, embedded players, and recoverable device loss.
local native,failed,active,signature,declared
local ids,sequence={},0
local meter,release_timer,loader_key
local ready,metrics
local pictures={}
local blend_timer,prime_timer
local function stop()
    if X.canvas_live then X.icon_retry=true end
    X.canvas_live=nil;pictures={}
    if release_timer then release_timer:kill();release_timer=nil end
    ready,loader_key=nil,nil
    if native then native.km_close() end
    meter=nil
    active,signature=nil,nil
    ids,sequence={},0
    X.menu_gpu_active=nil
end
-- Transitions, artwork and the menu share one native canvas.
local function release_when_idle()
    if release_timer or X.canvas_live or active or loader_key or blend_timer then return end
    release_timer=mp.add_timeout(8,function()
        release_timer=nil
        if not X.canvas_live and not active and not loader_key and not blend_timer then stop() end
    end)
end
local function hide()
    if not active then return end
    if native.km_hide()~=0 then stop();return end
    active,signature,meter=nil,nil,nil
    X.menu_gpu_active=nil
    release_when_idle()
end
function X.menu_gpu_reset(retry)
    if X.clear_blends then X.clear_blends();X.prime_motion(false);X.motion_loader() end
    if X.music_entry_layer then X.music_entry_layer(0) end
    if retry or X.quitting or X.tray_hidden then stop();failed=nil;return end
    if (not X.osd_w or not X.osd_h) and X.canvas_live then
        if native and native.canvas then native.canvas(0,0,0,0,nil,'',0,'',0) end
        X.canvas_live=nil
    end
    -- Invalidate retained pictures even when an updated file keeps its name.
    if native and native.picture and native.pictures_end then
        for id in pairs(pictures) do native.picture(id,0,0,0,0,0,0,0,nil,0) end
        pictures={}
        native.pictures_end()
    end
    hide()
end
local function disable(result)
    stop()
    failed=true
    mp.msg.warn('Menu acceleration unavailable ('..tostring(result)..'). Using built-in renderer.')
    return false
end
local function enabled()
    local vo=X.obs_prop and X.obs_prop('current-vo','',gp) or gp('current-vo','')
    if X.player_overlay or failed or jit.os~='Windows' or prefs.menu_gpu~='yes' or X.resize_until
        or perf_report or vo~='gpu-next' then return false end
    if not native then
        if not declared then ffi.cdef[[
            typedef struct {unsigned hits,uploads,prefetched,panels,hovers,submits,bytes,limit,built,reused,prepared;} KMMetrics;
            int km_prepare(unsigned,const unsigned short*);
            int km_ready(int,int);
            int km_transition_hz(int,int,const int*,int,int,int,double);
            int km_transition(int,int,const int*,int,int,int);
            int km_prime(int,int);
            float km_width(int,int,int,int,const unsigned short*,const char*,const char*,int,int);
            int km_canvas(int,int,int,int,const unsigned short*,const char*,unsigned,const char*,unsigned);
            int km_picture(unsigned,int,int,int,int,int,int,int,const unsigned short*,int);
            int km_pictures_end(void);
            int km_loader(float,float,float,float,unsigned,unsigned);
            int km_entry(int,int,unsigned,int,int);
            int km_metrics2(KMMetrics*);
            int km_patch(int,int,int,int,int,int,int,int,int,int);
            int km_begin(int,int,int,int,int,int);
            int km_tile(unsigned,int,int,int,int,int,int,const void*);
            int km_gradient_cached(unsigned,float,float,float,float,unsigned,unsigned);
            int km_end(void);
            int km_hide(void);
            int km_meter(int,int,int,int,int,unsigned);
            void km_close(void);
        ]];declared=true end
        local file=path('~~/kairo-modules/system/assets/kairo-menu.dll')
        if not file or not file:match('^%a:[/\\]') then return disable('missing module path') end
        local loaded,lib=pcall(function()
            local dll=ffi.load(file)
            return {km_ready=dll.km_ready,
                km_metrics=dll.km_metrics2,km_prepare=dll.km_prepare,km_begin=dll.km_begin,km_tile=dll.km_tile,km_gradient=dll.km_gradient_cached,
                km_meter=dll.km_meter,km_hide=dll.km_hide,
                km_end=dll.km_end,km_close=dll.km_close,library=dll}
        end)
        if not loaded then return disable(lib) end
        -- Older menu DLLs still support the original software transition.
        pcall(function() lib.entry=lib.library.km_entry end)
        pcall(function() lib.blend=lib.library.km_transition;lib.prime=lib.library.km_prime end)
        pcall(function() lib.timed_blend=lib.library.km_transition_hz end)
        pcall(function() lib.loader=lib.library.km_loader end)
        pcall(function() lib.patch=lib.library.km_patch end)
        pcall(function()
            lib.pictures_end=lib.library.km_pictures_end
            lib.picture=lib.library.km_picture
            lib.width=lib.library.km_width
            lib.canvas=lib.library.km_canvas
        end)
        native=lib
        metrics=ffi.new('KMMetrics')
    end
    return true
end
local function begin(kind,x,y,w,h)
    if release_timer then release_timer:kill();release_timer=nil end
    if active and active~=kind then hide();if release_timer then release_timer:kill();release_timer=nil end end
    active=kind
    local result=native.km_begin(X.osd_w,X.osd_h,x,y,w,h)
    if result==1 then stop();return false end
    if result~=0 then return disable(result) end
    return true
end
local function finish(key)
    local result=native.km_end()
    if result~=0 then return disable(result) end
    if not signature then mp.msg.info('Native menu layer: '..active) end
    signature=key
    X.menu_gpu_active=active
    return true
end
function X.menu_gpu_stats()
    if not native or native.km_metrics(metrics)==0 then return end
    local s=metrics
    return {hits=s.hits,uploads=s.uploads,prefetched=s.prefetched,panels=s.panels,
        hovers=s.hovers,submits=s.submits,bytes=s.bytes,limit=s.limit,built=s.built,reused=s.reused,prepared=s.prepared}
end

-- Yield between cached images. The next navigation invalidates this work
-- by changing the grid signature. Never start a decoder or evict a visible tile.
local wide
local function warm(key,items)
    if not items or #items==0 then return end
    local i=0
    local function step()
        if active~='covers' or key~=signature or mode~='library' or X.resize_until
            or X.quitting or X.tray_hidden or X.buffering or prefs.menu_gpu~='yes'
            or not native or native.km_metrics(metrics)==0 then return end
        if native.km_prepare(0,nil)==1 then mp.add_timeout(.003,step);return end
        local item=items[i+1]
        if not item then return end
        i=i+1
        local w,h=X.thumb_dims(item)
        if w~=384 or h~=384 or metrics.limit-metrics.bytes<192*192*4 then return end
        if X.wait_album and X.wait_album(item) then return end
        local p=X.thumb_path(item)
        if p and X.thumb_cached(p,w,h) then
            local id=ids[p]
            if not id then sequence=sequence+1;id=sequence;ids[p]=id end
            if native.km_prepare(id,wide(p))==1 then mp.add_timeout(.003,step);return end
        end
        if i<#items then mp.add_timeout(.004,step) end
    end
    mp.add_timeout(.004,step)
end
-- Keep the exact Direct2D sampling and draw order. A cover completing in
-- place only invalidates its old and new bounds on the existing surface.
local prior
local function damage(list,left,top,w,h)
    if not native.patch or not prior or prior.key~=signature or prior.x~=left or prior.y~=top
        or prior.w~=w or prior.h~=h or prior.sw~=X.osd_w or prior.sh~=X.osd_h then return end
    local l,t,r,b=left+w,top+h,left,top
    local function include(a)
        if not a then return end
        l=math.min(l,a.x);t=math.min(t,a.y)
        r=math.max(r,a.x+a.dw);b=math.max(b,a.y+a.dh)
    end
    -- Sparse grids can insert a cover before several unchanged rows.
    local i,j=1,1
    while i<=#list or j<=#prior.list do
        local a,z=list[i],prior.list[j]
        if not z or a and a.id<z.id then include(a);i=i+1
        elseif not a or z.id<a.id then include(z);j=j+1
        else
            if z.pending or a.key~=z.key or a.w~=z.w or a.h~=z.h then include(a);include(z) end
            i=i+1;j=j+1
        end
    end
    if l<r and t<b and l>=left and t>=top and r<=left+w and b<=top+h and (r-l)*(b-t)<w*h*.75 then
        return {l,t,r,b}
    end
end
-- A cold row can contain several 576 KiB files. Feed the existing bounded
-- native worker one visible tile at a time. Only the latest viewport may
-- request a repaint. A failed read gets one normal retry on the next draw.
local pending_grid,resolved_grid,gpu_grid
local function fill_visible(key,queue)
    pending_grid=queue
    local cursor=1
    local function pump()
        if queue~=pending_grid or key~=signature or active~='covers' or not native
            or mode~='library' or X.quitting or X.tray_hidden then return end
        if native.km_prepare(0,nil)==1 then mp.add_timeout(.002,pump);return end
        while cursor<=#queue do
            local item=queue[cursor];cursor=cursor+1
            if native.km_prepare(item.id,wide(item.path))==1 then
                mp.add_timeout(.002,pump);return
            end
        end
        pending_grid=nil;resolved_grid=key
        -- No text or hit targets changed. Submit just the completed bitmap layer.
        local last=prior
        if not dirty and last and last.key==key and not X.resize_until and not X.popup_image_bounds
            and last.sw==X.osd_w and last.sh==X.osd_h and prefs.thumbnails=='yes'
            and gpu_grid(last.list,key,last.x,last.y,last.w,last.h) then return end
        dirty=true;X.wake('background')
    end
    pump()
end
gpu_grid=function(list,key,left,top,w,h,kind)
    if not enabled() then return false end
    if signature==key and resolved_grid~=key then return true end
    local deferred={}
    -- A cold viewport can have only one ready tile even in a dense grid.
    local can_defer=not kind and resolved_grid~=key
    resolved_grid=nil
    if pending_grid then pending_grid=nil;prior=nil end
    local box=damage(list,left,top,w,h)
    if box then
        local hr=native.patch(X.osd_w,X.osd_h,left,top,w,h,box[1]-left,box[2]-top,box[3]-left,box[4]-top)
        if hr==1 then box=nil elseif hr~=0 then return disable(hr) end
    end
    if not box and not begin(kind or 'covers',left,top,w,h) then return false end
    local current={}
    for _,t in ipairs(list) do
        t.pending=nil
        local source=t.source or t.path
        local id=ids[source] or current[source]
        if not id then sequence=sequence+1;id=sequence end
        current[source]=id
        if not box or (t.x<box[3] and t.y<box[4] and t.x+t.dw>box[1] and t.y+t.dh>box[2]) then
            local result=native.km_tile(id,t.x,t.y,t.dw,t.dh,t.w,t.h,nil)
            if result==1 and t.pixels then
                result=native.km_tile(id,t.x,t.y,t.dw,t.dh,t.w,t.h,t.pixels)
            elseif result==1 and can_defer and t.w==384 and t.h==384 and t.dw<=192 and t.dh<=192 then
                t.pending=true
                deferred[#deferred+1]={id=id,path=t.path}
                result=0
            elseif result==1 then
                input=input or ffi.new('uint8_t[?]',512*512*4+1)
                if not read_tile(t.path,t.w*t.h*4,t.offset) then stop();return false end
                result=native.km_tile(id,t.x,t.y,t.dw,t.dh,t.w,t.h,input)
            end
            if result~=0 then return disable(result) end
        end
    end
    -- Retain recently scrolled-off rows for reverse scrolling.
    for source,id in pairs(ids) do
        if sequence-id<192 and not current[source] then current[source]=id end
    end
    ids=current
    if not finish(key) then return false end
    if perf and box then perf.patches=(perf.patches or 0)+1 end
    prior={list=list,key=key,x=left,y=top,w=w,h=h,sw=X.osd_w,sh=X.osd_h}
    if #deferred>0 then fill_visible(key,deferred)
    elseif not kind and list[1].dw<=192 and list[1].dh<=192 and (X.grid_pressure or 0)<3 then
        warm(key,X.prefetch_thumbs)
    end
    return true
end
function X.menu_gpu_icons(list,sw,sh)
    if X.player_overlay or #list==0 or #list>42 then return false end
    local keys={'icons',sw,sh}
    local left,top,right,bottom=sw,sh,0,0
    for i,p in ipairs(list) do
        local t=p.icon
        local n=t.pixels or 128
        if n<1 or n>512 or n%1~=0 or p.x<0 or p.y<0 or p.x+p.w>sw or p.y+p.h>sh then return false end
        keys[i+3]=p.key
        left=math.min(left,p.x);top=math.min(top,p.y)
        right=math.max(right,p.x+p.w);bottom=math.max(bottom,p.y+p.h)
    end
    local key=table.concat(keys,'\0')
    if key~=signature then
        if not enabled() then return false end
        if (right-left)*(bottom-top)>4194304 then return false end
        local sprites={}
        for i,p in ipairs(list) do
            local t=p.icon
            local n=t.pixels or 128
            sprites[i]={id=i,key=p.key,path=t.file,offset=t.offset or 0,source=table.concat({t.file,t.offset or 0,n},':'),
                x=p.x,y=p.y,dw=p.w,dh=p.h,w=n,h=n}
        end
        if not gpu_grid(sprites,key,left,top,right-left,bottom-top,'icons') then return false end
    end
    X.menu_gpu_used=true
    return true
end
function X.menu_gpu_seek(x,y,w,h,at,knob,thumb)
    if not enabled() or X.music_entering or X.music_cover_zoom or X.popup_image_bounds or X.drag
        or not thumb then return false end
    local sx,sy=X.osd_w/W,X.osd_h/H
    -- Include the outer pixel even at the two ends of the rail.
    local l,t=math.floor(x*sx)-1,math.floor((y-1)*sy)-1
    local width,height=math.ceil((x+w)*sx)+1-l,math.ceil((y+h+1)*sy)+1-t
    local key=table.concat({'seek',x,y,w,h,at,knob,sx,sy,C.deep,C.chrome,C.lcd,C.jade,C.pearl,C.black},':')
    if key==signature then return true end
    if not begin('seek',l,t,width,height) then return false end
    local function gradient(index,a,b,c,d,top,bottom)
        local result=native.km_gradient(index,a*sx,b*sy,c*sx,d*sy,tonumber(top,16),tonumber(bottom,16))
        if result~=0 then return disable(result) end
        return true
    end
    local center=y+math.floor(h/2)
    if not gradient(0,x,center-2,w,5,C.deep,C.chrome) then return false end
    if at>0 and not gradient(1,x,center-1,at+knob/2,3,C.lcd,C.jade) then return false end
    local dx,dy=1/sx,1/sy
    if not gradient(2,x+at-dx,y-1-dy,knob+2*dx,h+2+2*dy,C.black,C.black) then return false end
    if not gradient(2,x+at,y-1,knob,h+2,mix(C.chrome,C.pearl,.65),mix(C.chrome,C.black,.42)) then return false end
    if knob>4 then
        if not gradient(2,x+at+1,y,knob-2,h,mix(C.chrome,C.lcd,.52),mix(C.chrome,C.jade,.22)) then return false end
        if not gradient(2,x+at+2,y+1,knob-4,h-2,mix(C.lcd,C.pearl,.48),mix(C.chrome,C.jade,.46)) then return false end
    end
    return finish(key)
end
function X.menu_gpu_meter(x,y,ink)
    if not enabled() or X.music_entering or X.music_cover_zoom or X.drag or X.resize_until then return false end
    -- The queue is drawn before the seek bar. Request one follow-up frame
    -- when its native layer becomes available, including with instant menus.
    if active~='seek' then X.meter_waiting=true;return false end
    local sx,sy=X.osd_w/W,X.osd_h/H
    local width,height=math.max(1,math.floor(2*sx+.5)),math.max(3,math.floor(13*sy+.5))
    local left,top=math.floor(x*sx+.5),math.floor(y*sy-height/2+.5)
    local gap=math.max(width+1,math.floor(4*sx+.5))
    local key=table.concat({left,top,width,height,gap,ink},':')
    if meter~=key then
        local result=native.km_meter(left,top,width,height,gap,tonumber(ink,16))
        if result~=0 then return disable(result) end
        meter=key
    end
    X.meter_used=true
    return true
end
wide=function(text)
    local buf=ffi.new('unsigned short[?]',#text+1)
    if ffi.C.MultiByteToWideChar(65001,8,text,-1,buf,#text+1)>0 then return buf end
end
local function color(c)
    local bgr=rgb(c)
    return tonumber(bgr:sub(5,6)..bgr:sub(3,4)..bgr:sub(1,2),16)
end
local font
local function device_ready()
    if X.player_overlay then return false end
    if ready==nil then
        ready=false
        if not enabled() then return end
        local status=native.km_ready(X.osd_w,X.osd_h)
        if status==1 then return end
        if status~=0 then return disable(status) end
        font=font or wide(path('~~/fonts/ZenKakuGothicNew-Regular.ttf'):gsub('/','\\'))
        if not font then return end
        ready=true
    end
    return ready
end
function X.canvas_width(text,size,family,bold)
    if prefs.menu_gpu~='yes' or not X.osd_w or not X.osd_h or not W or not H
        or not device_ready() or not native.width then return end
    local width=native.width(X.osd_w,X.osd_h,W,H,font,family,text,size,bold and 1 or 0)
    if width>=0 then return width end
end
-- Measure once in a quiet startup window, before the first menu needs
-- DirectWrite. Let the normal idle timer reclaim the device if unused.
if mp and mp.add_timeout then
    mp.add_timeout(.35,function()
        if X.quitting or X.tray_hidden or X.resize_until or X.canvas_live or native
            or prefs.menu_gpu~='yes' or not (idle() or gb('pause',false))
            or not X.osd_w or not X.osd_h or X.osd_w<1 or X.osd_h<1 then return end
        X.canvas_width('KAIRO',14,EN,false)
        if native then release_when_idle() end
    end)
end
local function canvas_clear()
    if native and native.canvas and X.canvas_live then
        native.canvas(0,0,0,0,nil,'',0,'',0)
    end
    X.canvas_live=nil
end
function X.compose_canvas(payload,front,sw,sh)
    local last=X.canvas_live
    if prefs.menu_gpu~='yes' or X.resize_until or (payload=='' and not front)
        or not device_ready() or not native.canvas then
        canvas_clear();return false
    end
    front=front or ''
    if last and last.body==payload and last.front==front and last.w==W and last.h==H
        and last.sw==sw and last.sh==sh then return true,false end
    local status=native.canvas(sw,sh,W,H,font,payload,#payload,front,#front)
    if status~=0 then
        canvas_clear()
        if status~=1 then disable(status);X.icon_retry=true end
        return false
    end
    if not last then mp.msg.verbose('Native canvas active') end
    X.canvas_live={body=payload,front=front,w=W,h=H,sw=sw,sh=sh}
    return true,true
end
function X.canvas_picture(id,key,file,offset,x,y,w,h,nw,nh,stride)
    if not X.canvas_live or not native or not native.picture or id>63 then return false end
    local old=pictures[id]
    if old and old.key==key then old.live=true;return true end
    local result=native.picture(id,x,y,w,h,nw,nh,stride or nw*4,wide(file),offset or 0)
    if result==1 then
        -- A timeline sheet can be retired during a hover. Keep the rest
        -- of the page accelerated while the replacement frame is prepared.
        return true
    end
    if result~=0 then disable(result);X.icon_retry=true;return false end
    pictures[id]={key=key,live=true}
    return true
end
local function finish_pictures()
    if not native or not native.picture or not native.pictures_end then return end
    for id,item in pairs(pictures) do
        if item.live and X.canvas_live then item.live=false
        else
            native.picture(id,0,0,0,0,0,0,0,nil,0)
            pictures[id]=nil
        end
    end
    if native.pictures_end()~=0 then stop();X.icon_retry=true end
end
function X.motion_loader(x,y)
    if not x or not device_ready() or not native.loader then
        if loader_key and native and native.loader then native.loader(0,0,0,0,0,0) end
        loader_key=nil
        return false
    end
    local sx,sy=X.osd_w/W,X.osd_h/H
    local key=table.concat({x,y,sx,sy,C.jade,C.deep},':')
    if key==loader_key then return true end
    if native.loader(x*sx,y*sy,sx,sy,color(C.jade),color(mix(C.jade,C.deep,.50)))~=0 then
        loader_key=nil
        return false
    end
    loader_key=key
    return true
end
local kinds={focus=0,page=1,open_bars=2,close_bars=3,close_page=4,press=5,popup=6}
function X.prime_motion(enable)
    if prime_timer then prime_timer:kill();prime_timer=nil end
    if not native or not native.prime then return end
    native.prime(0,0)
    if not enable or X.canvas_live then return end
    local page=mode
    prime_timer=mp.add_timeout(X.motion_ms()/1000+.055,function()
        prime_timer=nil
        if native and native.prime and not X.quitting and not X.tray_hidden and page==mode
            and not X.resize_until and not active_animation and idle() and X.osd_w and X.osd_h
            and native.prime(X.osd_w,X.osd_h)==0 then
            prime_timer=mp.add_timeout(3,function() X.prime_motion(false) end)
        end
    end)
end
function X.clear_blends()
    if not blend_timer then return end
    blend_timer:kill();blend_timer=nil
    if native and native.blend then native.blend(0,0,nil,0,0,0) end
    release_when_idle()
end
function X.blend_controls(rects,ms,kind)
    if not device_ready() or not native.blend then return false end
    if release_timer then release_timer:kill();release_timer=nil end
    local count=#rects
    if count==0 or count>16 then return false end
    local data=ffi.new('int[?]',4*count)
    local sx,sy=X.osd_w/W,X.osd_h/H
    for i,b in ipairs(rects) do
        local k=(i-1)*4
        data[k]=math.max(0,math.floor(b.x*sx))
        data[k+1]=math.max(0,math.floor(b.y*sy))
        data[k+2]=math.min(X.osd_w,math.ceil((b.x+(b.paint_w or b.w))*sx))
        data[k+3]=math.min(X.osd_h,math.ceil((b.y+(b.paint_h or b.h))*sy))
    end
    local started=perf and mp.get_time()
    local motion=kinds[kind or 'focus']
    local result
    if native.timed_blend then
        result=native.timed_blend(X.osd_w,X.osd_h,data,count,ms,motion,X.display_refresh or X.refresh_target())
    else result=native.blend(X.osd_w,X.osd_h,data,count,ms,motion) end
    if started then
        local samples=perf.transitions
        samples[#samples+1]=(mp.get_time()-started)*1000
    end
    if result~=0 then return false end
    if blend_timer then blend_timer:kill() end
    blend_timer=mp.add_timeout(ms/1000+.05,X.clear_blends)
    return true
end
local entry_timer
function X.music_entry_ready()
    return device_ready() and native and native.entry~=nil
end
function X.music_entry_layer(ms)
    if entry_timer then entry_timer:kill();entry_timer=nil end
    if ms==0 then
        if not native or not native.entry then return false end
        return native.entry(0,0,0,0,0)==0
    end
    if ms<0 and not device_ready() then return false end
    if not native or not native.entry then return false end
    local ok=native.entry(X.osd_w,X.osd_h,color(X.theme_background()),ms,prefs.motion_style=='Classic' and 1 or 0)==0
    if ok and ms>0 then
        entry_timer=mp.add_timeout(ms/1000+.035,function()
            entry_timer=nil
            if native and native.entry then native.entry(0,0,0,0,0) end
        end)
    end
    return ok
end
function X.menu_gpu_abort_frame()
    -- Discard the per-frame size check without hiding still-visible art.
    ready=nil
end
function X.menu_gpu_sync()
    finish_pictures()
    ready=nil
    if X.meter_waiting and active=='seek' and X.menu_gpu_used then X.icon_retry=true end
    X.meter_waiting=nil
    if active and not X.menu_gpu_used then hide()
    elseif meter and not X.meter_used then
        meter=nil
        if native.km_meter(0,0,0,0,0,0)~=0 then stop();X.icon_retry=true end
    end
    if (X.canvas_live or loader_key or blend_timer) and release_timer then release_timer:kill();release_timer=nil
    elseif not X.canvas_live and not active and not loader_key and not blend_timer and native and not release_timer and native.km_metrics(metrics)==1 then
        release_when_idle()
    end
end
mp.register_event('shutdown',stop)
function X.release_cover_grid()
    if active=='covers' then if X.canvas_live then hide() else stop() end end
    tiles,bytes,serial={},0,0
    plane,capacity,input=nil,0,nil
end

-- Area averaging keeps thin lettering legible even in Extra Dense. All input
-- dimensions come from the renderer, never the file or its metadata.
local function shrink(src,w,h,dw,dh)
    local dst=ffi.new('uint8_t[?]',dw*dh*4)
    local floor=math.floor
    for y=0,dh-1 do
        local y0,y1=math.min(h-1,floor(y*h/dh+.5)),floor((y+1)*h/dh+.5)
        for x=0,dw-1 do
            local x0,x1=math.min(w-1,floor(x*w/dw+.5)),floor((x+1)*w/dw+.5)
            x1=math.max(x0+1,x1);y1=math.max(y0+1,y1)
            local b,g,r,a=0,0,0,0
            for sy=y0,y1-1 do
                for sx=x0,x1-1 do
                    local i=(sy*w+sx)*4
                    b=b+src[i];g=g+src[i+1];r=r+src[i+2];a=a+src[i+3]
                end
            end
            local n=(y1-y0)*(x1-x0)
            local i=(y*dw+x)*4
            dst[i]=b/n;dst[i+1]=g/n;dst[i+2]=r/n;dst[i+3]=a/n
        end
    end
    return dst
end
local function get_tile(t)
    local key=t.path..':'..t.dw..':'..t.dh
    local tile=tiles[key]
    if not tile then
        input=input or ffi.new('uint8_t[?]',512*512*4+1)
        if not read_tile(t.path,t.w*t.h*4) then return end
        tile={pixels=shrink(input,t.w,t.h,t.dw,t.dh),size=t.dw*t.dh*4}
        tiles[key]=tile;bytes=bytes+tile.size
    end
    tile.used=serial
    return tile.pixels
end

-- Project a cached album sleeve into a transparent tile. Only the display
-- dimensions and side of the carousel affect the result, never its position.
local function sleeve(t,sh,gpu)
    local w,h=t.dw,math.max(t.dh,math.floor(t.stage.h*sh/H+.5))
    local top=math.floor(t.stage.y*sh/H+.5)
    if top<0 or top+h>sh then return end
    local base=h
    local dw,dh=w,h+math.min(math.floor(h*.18),sh-top-h)
    if gpu then
        local scale=math.min(1,t.w/w,t.h/h,512/dh)
        w,h=math.max(1,math.floor(w*scale)),math.max(1,math.floor(h*scale))
    elseif w>1024 or h>1024 then return end
    local height=math.floor(h*dh/base+.5)
    if gpu then height=math.min(512,height) end
    local reflection=height-h
    t={id=t.id,x=t.x,y=top,w=t.w,h=t.h,dw=w,dh=h,path=t.path,flow=t.flow}
    local key=table.concat({'flow',t.path,w,h,height,t.flow},':')
    local tile=tiles[key]
    if not tile then
        local src=get_tile(t)
        if not src then return end
        local dst=ffi.new('uint8_t[?]',w*height*4)
        local distance=math.abs(t.flow)
        for x=0,w-1 do
            local u=(x+.5)/w
            -- Mirror the same perspective on both wings. Texture compression
            -- follows the projected height, including at the far corners.
            local depth=t.flow<0 and u or 1-u
            local taper=distance==0 and 0 or .16
            local inset=math.floor(h*taper*.5*depth)
            local light=distance==0 and 1 or math.max(.42,.98-distance*.075-depth*.14)
            local sx=math.floor(w*u*(t.flow<0 and 1-taper or 1)/(1-taper*depth))
            sx=math.min(w-1,sx)
            local span=h-2*inset
            for y=inset,h-inset-1 do
                local sy=math.floor((y-inset)*h/span)
                local i=(sy*w+sx)*4
                local j=(y*w+x)*4
                for c=0,2 do dst[j+c]=src[i+c]*light end
                dst[j+3]=src[i+3]
                local row=h-inset-1-y
                if row<reflection then
                    local k=((h-inset+row)*w+x)*4
                    local fade=.24*(1-row/reflection)^2
                    for c=0,3 do dst[k+c]=dst[j+c]*fade end
                end
            end
        end
        tile={pixels=dst,size=w*height*4}
        tiles[key]=tile;bytes=bytes+tile.size
    end
    tile.used=serial
    return {id=t.id,x=t.x,y=t.y,w=w,h=height,dw=dw,dh=dh,path=t.path,source=key,key=key..':'..t.x..':'..t.y..':'..dw..':'..dh,pixels=tile.pixels}
end

function X.upload_cover_grid(list,wanted,sw,sh)
    if #list<1 or #list>42 then return false end
    local flow=list[1].flow~=nil and not X.popup_image_bounds and not X.osd_image_bounds
    if flow then
        for _,t in ipairs(list) do
            if not t.flow or t.w~=t.h or not t.stage then flow=false;break end
        end
    end
    local project_gpu=flow and enabled()
    local gpu_only=project_gpu or (#list==1 and not flow)
    if flow then list={(table.unpack or unpack)(list)} end
    local left,top,right,bottom=sw,sh,0,0
    local keys={'grid'}
    serial=serial+1
    for i,t in ipairs(list) do
        if t.dw%1~=0 or t.dh%1~=0 or t.w%1~=0 or t.h%1~=0 or t.x%1~=0 or t.y%1~=0
            or t.dw<1 or t.dh<1 or t.w<1 or t.h<1 or (not flow and not X.canvas_live and (t.dw>t.w or t.dh>t.h)) or t.w>512 or t.h>512
            or t.x<0 or t.y<0 or t.x+t.dw>sw or t.y+t.dh>sh then return false end
        if flow then
            t=sleeve(t,sh,project_gpu)
            if not t then return false end
            list[i]=t
        elseif t.w~=t.h then gpu_only=true end
        keys[i+1]=t.key
        left=math.min(left,t.x);top=math.min(top,t.y)
        right=math.max(right,t.x+t.dw);bottom=math.max(bottom,t.y+t.dh)
    end
    local key=table.concat(keys,'\0')
    local slot=63
    local w,h=right-left,bottom-top
    local size=w*h*4
    -- Native tiles scale independently. Only the CPU fallback allocates
    -- a composite plane; its byte and downsampling limits break wide hovers.
    if size<=0 or (not X.canvas_live and size>12*1024*1024) then return false end
    if flow and bytes>limit then
        -- Evict stale sleeves before dropping visible ones; the current list
        -- retains its pixel buffers until the upload finishes.
        for k,t in pairs(tiles) do
            if serial-t.used>24 or (bytes>limit and t.used<serial) then
                bytes=bytes-t.size;tiles[k]=nil
            end
        end
        if bytes>limit then tiles,bytes={},0 end
    end
    if gpu_grid(list,key,left,top,w,h) then X.menu_gpu_used=true;return true end
    if gpu_only or X.canvas_live then return false end
    if X.shown[slot]==key then wanted[slot]=key;return true end
    if size>capacity then plane=ffi.new('uint8_t[?]',size);capacity=size
    else ffi.fill(plane,size) end
    for _,t in ipairs(list) do
        local pixels=t.pixels or get_tile(t)
        if not pixels then X.release_cover_grid();return false end
        for y=0,t.dh-1 do
            ffi.copy(plane+((t.y-top+y)*w+t.x-left)*4,pixels+y*t.dw*4,t.dw*4)
        end
    end
    for k,t in pairs(tiles) do
        if serial-t.used>24 or (bytes>limit and t.used<serial-1) then
            bytes=bytes-t.size;tiles[k]=nil
        end
    end
    if bytes>limit then tiles,bytes={},0 end
    -- Synchronous overlay-add copies the plane before returning. Never send
    -- this address through the async queue or derive it from external data.
    local address=tonumber(ffi.cast('uintptr_t',plane))
    if not address or address<=0 or address>=2^53 then return false end
    if not mp.commandv('overlay-add',tostring(slot),tostring(left),tostring(top),
        string.format('&%.0f',address),'0','bgra',tostring(w),tostring(h),tostring(w*4)) then return false end
    X.shown[slot]=key;wanted[slot]=key
    return true
end

-- Slot 63 is used for the Library grid, never the normal Music cover/icons.
-- Borrow it only while Music is the visible ASS scene and no owner holds it.
local queue_plane,queue_plane_bytes,queue_plane_key,queue_plane_visible=nil,0,nil,false
function X.queue_meter_image_clear()
    local visible=queue_plane_visible
    if visible and not X.shown[63] and not X.icon_shown[63] then
        pcall(mp.commandv,'overlay-remove','63')
    end
    queue_plane,queue_plane_bytes,queue_plane_key,queue_plane_visible=nil,0,nil,false
    return visible
end
function X.queue_meter_image(q,a,b,c)
    if mode~='music' or X.canvas_live or X.shown[63] or X.icon_shown[63]
        or #X.thumbs>1 or X.popup_image_bounds or X.osd_image_bounds then return false end
    local sw,sh=X.osd_w,X.osd_h
    if not sw or not sh or sw<=0 or sh<=0 or W<=0 or H<=0 then return false end
    local sx,sy=sw/W,sh/H
    local left=math.floor((q.x+9)*sx+.5)
    local right=math.floor((q.x+19)*sx+.5)
    local top=math.floor((q.y-7)*sy)
    local bottom=math.ceil((q.y+7)*sy)
    local w,h=right-left,bottom-top
    if left<0 or top<0 or right>sw or bottom>sh or w<=0 or h<=0 or w>64 or h>64 then return false end
    local key=string.format('%d:%d:%d:%d:%s:%d:%d:%d',left,top,w,h,q.ink,
        math.floor(a*sy*32+.5),math.floor(b*sy*32+.5),math.floor(c*sy*32+.5))
    if queue_plane_visible and key==queue_plane_key then return true end
    local color=rgb(q.ink)
    local blue,green,red=tonumber(color:sub(1,2),16),tonumber(color:sub(3,4),16),tonumber(color:sub(5,6),16)
    if not blue or not green or not red then return false end
    local size=w*h*4
    if size>queue_plane_bytes then queue_plane=ffi.new('uint8_t[?]',size);queue_plane_bytes=size end
    ffi.fill(queue_plane,size)
    for bar=1,3 do
        local px=q.x+5+bar*4
        local x1=math.floor(px*sx+.5)-left
        local x2=math.floor((px+2)*sx+.5)-left
        local height=bar==1 and a or bar==2 and b or c
        local y1,y2=(q.y-height/2)*sy-top,(q.y+height/2)*sy-top
        for y=math.max(0,math.floor(y1)),math.min(h-1,math.ceil(y2)-1) do
            local alpha=math.floor(255*clamp(math.min(y+1,y2)-math.max(y,y1),0,1)+.5)
            local bb,gg,rr=math.floor(blue*alpha/255+.5),math.floor(green*alpha/255+.5),math.floor(red*alpha/255+.5)
            for x=math.max(0,x1),math.min(w-1,x2-1) do
                local p=(y*w+x)*4
                queue_plane[p],queue_plane[p+1],queue_plane[p+2],queue_plane[p+3]=bb,gg,rr,alpha
            end
        end
    end
    local address=tonumber(ffi.cast('uintptr_t',queue_plane))
    if not address or address<=0 or address>=2^53 then return false end
    -- libmpv copies this bounded local plane synchronously, just like the cover grid.
    local ok,shown=pcall(mp.commandv,'overlay-add','63',tostring(left),tostring(top),string.format('&%.0f',address),
        '0','bgra',tostring(w),tostring(h),tostring(w*4))
    if not ok or not shown then return false end
    queue_plane_key,queue_plane_visible=key,true
    return true
end
