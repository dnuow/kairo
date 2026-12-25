X.icons={}
X.icon_shown={}
X.icon_files={}
X.icon_failed={}
local paths={}
local function icon_path(relative)
    local file=paths[relative]
    if not file then
        file=path(relative)
        paths[relative]=file
    end
    return file
end
-- These four originals retain their 128px sampling and non-square OSD rounding.
local original_tiles={help=0,exit=1,close=2,guide=3}
-- Controls that previously shared the full overlay budget with navigation.
local utility_only={trash=true,search=true,queue=true,copy=true,refresh=true,dots=true,
    ['repeat-off']=true,['shuffle-off']=true,filter=true}
local compact_names={'stop','trash','search','queue','copy','refresh','dots',
    'repeat-off','shuffle-off','favorite-off','favorite-on',
    'play','pause','prev','next','ff','rew','repeat','repeat-one','shuffle',
    'audio','sub','chapter','fullscreen','windowed','info','bookmark-add','filter'}
local tinted_names={'stop','queue','copy','favorite-on',
    'play','pause','prev','next','ff','rew','repeat','repeat-one','shuffle','sub',
    'info','bookmark-add','filter','fullscreen','refresh'}
local compact_tiles,compact_tinted={},{}
for i,name in ipairs(compact_names) do compact_tiles[name]=i-1 end
for i,name in ipairs(tinted_names) do compact_tinted[name]=i-1 end
local neutral_start=12*#tinted_names
local nav_tiles={library=0,bookmark=1,playlist=2,browser=3,online=4,music=5,
    settings=6,chapter=7,favorites=8,file=9,history=10}
local nav_count=11
local function prefiltered_atlas(name,sizes,tiles_per_size)
    local atlas={name=name,sizes=sizes,offsets={},bytes=0}
    for i,pixels in ipairs(sizes) do
        atlas.offsets[i]=atlas.bytes
        atlas.bytes=atlas.bytes+tiles_per_size*pixels*pixels*4
    end
    return atlas
end
local opacity_luts,scaled_tiles={},{}
local function opacity_lut(opacity)
    local lut=opacity_luts[opacity]
    if not lut then
        lut={}
        local scale=opacity/100
        for b=0,255 do lut[string.char(b)]=string.char(math.floor(b*scale+.5)) end
        opacity_luts[opacity]=lut
    end
    return lut
end
local function scaled_icon_tile(file,offset,pixels,opacity,inward)
    if opacity>=100 and not inward then return file,offset end
    local variant=inward and '-inward' or ''
    local key=file..'|'..offset..'|'..pixels..'|'..opacity..variant
    local cached=scaled_tiles[key]
    if cached~=nil then
        if cached then return cached,0 end
        return file,offset
    end
    local bytes=pixels*pixels*4
    local tag=file:match('([^/\\]+)%.bgra$') or 'icon'
    local target=path('~~/kairo-cache/icon-op-'..tag..'-'..offset..'-'..pixels..'-'..opacity..variant..'.bgra')
    local existing=utils and utils.file_info and utils.file_info(target)
    if existing and existing.size==bytes then
        scaled_tiles[key]=target
        return target,0
    end
    local src=io.open(file,'rb')
    if not src then
        scaled_tiles[key]=false
        return file,offset
    end
    src:seek('set',offset)
    local raw=src:read(bytes)
    src:close()
    if not raw or #raw~=bytes then
        scaled_tiles[key]=false
        return file,offset
    end
    local out=io.open(target,'wb')
    if not out then
        scaled_tiles[key]=false
        return file,offset
    end
    if inward then
        -- Exchange opposite quadrants without rotating the metal highlights.
        local rows,stride={},pixels*4
        for y=0,pixels-1 do
            local pos=((y+pixels/2)%pixels)*stride
            rows[y+1]=raw:sub(pos+stride/2+1,pos+stride)..raw:sub(pos+1,pos+stride/2)
        end
        raw=table.concat(rows)
    end
    if opacity<100 then raw=raw:gsub('.',opacity_lut(opacity)) end
    local ok=out:write(raw)
    local closed=out:close()
    if not (ok and closed) then
        os.remove(target)
        scaled_tiles[key]=false
        return file,offset
    end
    scaled_tiles[key]=target
    return target,0
end
local compact_art=prefiltered_atlas('control-icons-v6.bgra',{12,16,20,24,32,44,64},
    (neutral_start+#compact_names)*2)
local nav_art=prefiltered_atlas('navigation-icons-v2.bgra',{24,34,40,56,80},(12*(nav_count-1)+nav_count)*2)
local function prefiltered_icon(atlas,choice,x,y,size,opacity,inward)
    local target=size*(X.osd_w or W)/W
    local file=icon_path('~~/kairo-modules/system/assets/'..atlas.name)
    if X.icon_files[file]==nil then
        local info=utils.file_info(file)
        X.icon_files[file]=info and info.size==atlas.bytes or false
    end
    if not X.icon_files[file] or X.icon_failed[file] then return false end
    local sizes=atlas.sizes
    local mip=1
    while sizes[mip+1] and target>math.sqrt(sizes[mip]*sizes[mip+1]) do mip=mip+1 end
    local pixels=sizes[mip]
    local draw_file,draw_offset=scaled_icon_tile(file,atlas.offsets[mip]+choice*pixels*pixels*4,pixels,opacity or 100,inward)
    if inward and draw_file==file then return false end
    X.icons[#X.icons+1]={file=draw_file,x=x-size/2,y=y+shift-size/2,size=size,
        offset=draw_offset,pixels=pixels,square=true}
    return true
end
local sharing_tiles={transfers=0,link=1,server=2,['send-media']=3,['receive-media']=4,jams=5,['watch-together']=6,drive=7}
local soulseek_art=prefiltered_atlas('soulseek-v1.bgra',{16,24,36,56},2)
local sharing_count=8
local sharing_art=prefiltered_atlas('sharing-icons-v1.bgra',{16,24,36,56},sharing_count*13*2)
-- Keep artwork planes separate. Once the individual planes fill, composite
-- the remaining atlas tiles into a reusable BGRA picture for both renderers.
local batch_path
local batches={}
if mp and mp.register_event and utils and utils.getpid then
    batch_path=path('~~/kairo-icon-plane-'..utils.getpid()..'-')
    mp.register_event('shutdown',function()
        for _,batch in pairs(batches) do os.remove(batch.file) end
    end)
end

local function tile_rows(p)
    local t=p.icon
    local w=t.pixels or 128
    local h=t.nh or w
    local stride=t.stride or w*4
    local f=io.open(t.file,'rb')
    if not f then return end
    local size=(h-1)*stride+w*4
    local data=f:seek('set',t.offset or 0) and f:read(size)
    f:close()
    if not data or #data~=size then return end
    local rows={}
    -- BGRA is premultiplied. Interpolate all four channels together.
    for y=0,p.h-1 do
        local sy=math.max(0,math.min(h-1,(y+.5)*h/p.h-.5))
        local iy=math.floor(sy)
        local fy=sy-iy
        local row={}
        for x=0,p.w-1 do
            local sx=math.max(0,math.min(w-1,(x+.5)*w/p.w-.5))
            local ix=math.floor(sx)
            local fx=sx-ix
            local a=iy*stride+ix*4
            local b=ix+1<w and a+4 or a
            local dy=iy+1<h and stride or 0
            for c=1,4 do
                local top=data:byte(a+c)*(1-fx)+data:byte(b+c)*fx
                local bot=data:byte(a+dy+c)*(1-fx)+data:byte(b+dy+c)*fx
                row[#row+1]=string.char(math.floor(top*(1-fy)+bot*fy+.5))
            end
        end
        rows[y+1]=table.concat(row)
    end
    return rows
end

local function pack_icons(list,slot)
    local keys={}
    local l,t,r,b=math.huge,math.huge,-math.huge,-math.huge
    for i,p in ipairs(list) do
        keys[i]=p.key
        l=math.min(l,p.x);t=math.min(t,p.y)
        r=math.max(r,p.x+p.w);b=math.max(b,p.y+p.h)
    end
    local key=table.concat(keys,'|')
    local batch=batches[slot]
    if not batch then
        batch={file=batch_path..slot..'.bgra'}
        batches[slot]=batch
    end
    if key==batch.key then return batch.picture end
    local w,h=r-l,b-t
    if w>4096 or h>4096 or w*h>4194304 then return end
    local blank=string.rep('\0',w*4)
    local rows,tiles={},{}
    for _,p in ipairs(list) do
        local v=p.icon
        local id=table.concat({v.file,v.offset or 0,v.pixels or 128,v.nh or '',v.stride or '',p.w,p.h},':')
        local tile=tiles[id] or tile_rows(p)
        if not tile then return end
        tiles[id]=tile
        local start=(p.x-l)*4
        for y,line in ipairs(tile) do
            local index=p.y-t+y
            local row=rows[index] or blank
            rows[index]=row:sub(1,start)..line..row:sub(start+#line+1)
        end
    end
    local f=io.open(batch.file,'wb')
    if not f then return end
    batch.key=nil
    for i=1,h do
        if not f:write(rows[i] or blank) then f:close();return end
    end
    if not f:close() then return end
    batch.key=key
    batch.picture={icon={file=batch.file,offset=0,pixels=w,nh=h},key=key,x=l,y=t,w=w,h=h}
    return batch.picture
end

local icon_limit=20
local utility_limit=icon_limit-8
-- Reserve space before drawing a repeated column, never midway through it.
-- The browser can borrow artwork planes while no thumbnails are visible.
local browser_capacity=42
local borrowed=false
local function browser_planes()
    return mode=='file-browser' and X.thumbs and #X.thumbs==0
end
function X.release_browser_icons()
    if not borrowed or browser_planes() then return end
    borrowed=false
    for id in pairs(X.icon_shown) do
        if id>icon_limit then
            mp.commandv('overlay-remove',tostring(id))
            X.icon_shown[id]=nil
        end
    end
end
local function icon_capacity()
    if browser_planes() then return browser_capacity end
    return mode=='file-browser' and icon_limit+1 or icon_limit
end

function X.utility_icons_fit(count,reserved)
    return batch_path~=nil or #X.icons+count<=(reserved and icon_capacity()-reserved or utility_limit)
end
-- Shared with the atlas builders. Match the actual painted hues, which
-- are spaced more closely around warm metal and blue than around green.
local inlay_swatches={'D28F9F','F3B398','EEC476','A9C47B','80B58B','A7DEC2',
    '83CBB9','95C9D9','83ACEE','A9A2E9','C09ADB','E1A9C6'}
local function hue_of(r,g,b)
    local peak=math.max(r,g,b)
    local span=peak-math.min(r,g,b)
    if span<=14 then return nil end
    if peak==r then return ((g-b)/span)%6 end
    if peak==g then return 2+(b-r)/span end
    return 4+(r-g)/span
end
local inlay_hues={}
for i,s in ipairs(inlay_swatches) do
    inlay_hues[i]=hue_of(tonumber(s:sub(1,2),16),tonumber(s:sub(3,4),16),tonumber(s:sub(5,6),16))
end
local function nearest_inlay(hue)
    if not hue then return 12 end
    local best,distance=12,7
    for i,target in ipairs(inlay_hues) do
        local d=math.abs(hue-target)
        d=math.min(d,6-d)
        if d<distance then best,distance=i-1,d end
    end
    return best
end
local last_color,last_mode,tone
local function metal_icon(name,x,y,size,foreground,unlit,style,dimmed)
    local inward=name=='windowed'
    if inward then name='fullscreen' end
    local tile=original_tiles[name]
    local outlined=unlit and (name=='repeat' or name=='shuffle')
    local stamp=(style=='control' or not nav_tiles[name]) and compact_tiles[outlined and name..'-off' or name]
    local nav=not stamp and nav_tiles[name]
    local sharing=sharing_tiles[name]
    if name~='soulseek' and not tile and not stamp and not nav and not sharing then return false end
    -- Leave space for transport icons after repeated utility actions, and keep
    -- artwork slots available whenever thumbnails are present.
    local limit=stamp and utility_only[name] and utility_limit or icon_capacity()
    -- Music checks the entire remove column against its transport budget first.
    if mode=='music' and name=='trash' then limit=icon_limit end
    -- Saved tracks reserve both columns after drawing the playlist controls.
    if mode=='saved-tracks' and (name=='queue' or name=='trash') then limit=icon_limit end
    if mode=='file-browser' then limit=icon_capacity() end
    if not batch_path and #X.icons>=limit then return false end
    local color=rgb(C.jade)
    if color~=last_color or prefs.icon_color~=last_mode then
        local red,green,blue=tonumber(color:sub(5,6),16),tonumber(color:sub(3,4),16),tonumber(color:sub(1,2),16)
        tone=prefs.icon_color=='Monochrome' and 12 or nearest_inlay(hue_of(red,green,blue))
        last_color,last_mode=color,prefs.icon_color
    end
    local dark=X.legible(foreground)=='000000' and 0 or 1
    local preferred_opacity=tonumber(prefs.icon_opacity) or 100
    local opacity_floor=dimmed and 30 or 50
    if dimmed then preferred_opacity=preferred_opacity*.65 end
    local opacity=clamp(math.floor(preferred_opacity/10+.5)*10,opacity_floor,100)
    local hue=unlit and 12 or tone
    if name=='soulseek' then return prefiltered_icon(soulseek_art,dark,x,y,size,opacity) end
    if sharing then
        local choice=(hue*sharing_count+sharing)*2+dark
        if prefiltered_icon(sharing_art,choice,x,y,size,opacity) then return true end
        if name=='drive' then return false end
        local fallback={transfers='queue',link='online',server='online',['send-media']='browser',
            ['receive-media']='online',jams='music',['watch-together']='chapter'}
        return metal_icon(fallback[name],x,y,size,foreground,unlit,'control',dimmed)
    end
    if nav then
        -- Retain the themed artwork above 88 px too.
        -- Only the neutral bank stores the unshaded clapperboard.
        local choice
        if nav==nav_tiles.chapter or hue==12 then
            choice=12*2*(nav_count-1)+dark*nav_count+nav
        else
            choice=(hue*2+dark)*(nav_count-1)+nav-(nav>nav_tiles.chapter and 1 or 0)
        end
        if prefiltered_icon(nav_art,choice,x,y,size,opacity) then return true end
    end
    if stamp then
        local tinted=compact_tinted[name]
        local bank=hue~=12 and tinted and hue*#tinted_names+tinted or neutral_start+stamp
        local choice=bank*2+dark
        if prefiltered_icon(compact_art,choice,x,y,size,opacity,inward) then return true end
        if name=='stop' then tile=original_tiles.close end
    end
    if not tile then return false end
    if unlit then opacity=clamp(math.floor(preferred_opacity*.70/10+.5)*10,opacity_floor,100) end
    local file=icon_path('~~/kairo-modules/system/assets/utility-icons-v1.bgra')
    if X.icon_files[file]==nil then
        local info=utils.file_info(file)
        X.icon_files[file]=info and info.size==13*2*4*65536 or false
    end
    if not X.icon_files[file] or X.icon_failed[file] then return false end
    local variant=hue*2+dark
    local draw_file,draw_offset=scaled_icon_tile(file,(variant*4+tile)*65536,128,opacity)
    X.icons[#X.icons+1]={file=draw_file,x=x-size/2,y=y+shift-size/2,size=size,offset=draw_offset,pixels=128}
    return true
end
function icon(x,y,k,c,bg,size)
    if metal_icon(k,x,y,size or clamp(tonumber(prefs.icon_size) or 40,24,44),c) then return end
    local function r(dx,dy,w,h,col) rect(x+dx,y+dy,w,h,col or c) end
    if k=='browser' or k=='online' then k='file' elseif k=='music' then k='audio' elseif k=='guide' then k='help' elseif k=='favorites' then k='bookmark' end
    if k=='library' then r(-15,-11,9,23);r(-4,-11,9,23);r(7,-11,7,23)
    elseif k=='bookmark' then polygon(x,y,{-9,-14,9,-14,9,13,0,6,-9,13},c)
    elseif k=='file' then r(-15,-10,12,5); r(-15,-5,30,3); r(-15,-2,3,14); r(12,-2,3,14); r(-15,12,30,3)
    elseif k=='history' then r(-13,-13,26,3); r(-13,10,26,3); r(-13,-10,3,20); r(10,-10,3,20); r(-1,-8,2,10); r(-1,0,8,2)
    elseif k=='playlist' then for i=0,2 do r(-14,-10+i*9,4,4); r(-7,-9+i*9,20,2) end
    elseif k=='chapter' then for i=0,2 do local l=-15+i*11; r(l,-11,9,3); r(l,7,9,5); r(l,-8,2,15); r(l+7,-8,2,15) end
    elseif k=='sub' then r(-16,-11,32,3); r(-16,8,32,3); r(-16,-8,3,16); r(13,-8,3,16); r(-10,0,9,2); r(2,0,8,2); r(-10,4,20,2)
    elseif k=='audio' then polygon(x,y,{-15,-4,-8,-4,1,-12,1,12,-8,4,-15,4},c); for i=0,2 do r(5+i*4,-3-i*3,2,6+i*6) end
    elseif k=='settings' then for i=0,2 do r(-13,-10+i*10,26,2); r(-8+(i%2)*12,-13+i*10,5,8) end
    elseif k=='help' then r(-13,-13,26,3); r(-13,10,26,3); r(-13,-10,3,20); r(10,-10,3,20); txt(x,y,'?',24,c,5,EN)
    elseif k=='exit' then r(-12,-13,22,3); r(-12,10,22,3); r(-12,-10,3,20); r(7,-10,3,20); polygon(x,y,{-1,-4,8,-4,8,-8,16,0,8,8,8,4,-1,4},c)
    else r(-14,-10,28,20); r(-11,-7,22,14,bg) end
end
local aliases={subtitle='sub',chapters='chapter'}
function X.ui_icon(name,x,y,size,active,foreground,unlit,dimmed)
    local key=name:gsub('^transport%-','')
    key=aliases[key] or key
    if key=='repeat_one' then key='repeat-one' end
    return metal_icon(key,x,y,size,foreground or (active and C.ink or C.pearl),unlit,'control',dimmed)
end
function X.control_icon_size(w,h,name)
    return math.min(25,math.min(w,h)*(name=='transport-stop' and .55 or .62))
end
-- Each foreground panel covers only images queued before it. The frame
-- resets the chain, so closing a notification restores the original tiles.
function X.mask_osd_images(x,y,w,h)
    X.osd_image_bounds={x,y,x+w,y+h,icons=#X.icons,previous=X.osd_image_bounds}
end
-- Bitmap planes sit above the menu. Draw the exposed strips directly from
-- the original BGRA rows, retaining the source stride and atlas offset.
-- nil means unchanged, an empty list means completely hidden.
function X.visible_bitmap(x,y,w,h,nw,nh,offset,stride,sw,sh,icon)
    local parts
    local function subtract(b)
        local l,r=math.floor(b[1]*sw/W),math.ceil(b[3]*sw/W)
        local t,d=math.floor(b[2]*sh/H),math.ceil(b[4]*sh/H)
        if l>=x+w or r<=x or t>=y+h or d<=y then return end
        local prev=parts or {{x,y,x+w,y+h}}
        parts={}
        local function add(a,b,c,d)
            if a<c and b<d then parts[#parts+1]={a,b,c,d} end
        end
        for _,v in ipairs(prev) do
            local x0,y0,x1,y1=v[1],v[2],v[3],v[4]
            local top,bottom=math.max(t,y0),math.min(d,y1)
            if top>=bottom or l>=x1 or r<=x0 then parts[#parts+1]=v
            else
                add(x0,y0,x1,top)
                add(x0,bottom,x1,y1)
                add(x0,top,l,bottom)
                add(r,top,x1,bottom)
            end
        end
    end
    if X.popup_image_bounds then subtract(X.popup_image_bounds) end
    local osd=X.osd_image_bounds
    while osd and (not icon or icon<=osd.icons) do
        subtract(osd)
        osd=osd.previous
    end
    if not parts then return end
    stride=stride or nw*4
    for _,v in ipairs(parts) do
        local sx=math.min(nw-1,math.floor((v[1]-x)*nw/w+.5))
        local sy=math.min(nh-1,math.floor((v[2]-y)*nh/h+.5))
        v.x,v.y,v.w,v.h=v[1],v[2],v[3]-v[1],v[4]-v[2]
        v.nw=math.max(1,math.floor((v[3]-x)*nw/w+.5)-sx)
        v.nh=math.max(1,math.floor((v[4]-y)*nh/h+.5)-sy)
        v.offset=(offset or 0)+sy*stride+sx*4
        v.stride=stride
    end
    return parts
end
function X.sync_icons(blocked,sw,sh)
    if #X.icons==0 and not next(X.icon_shown) then return end
    if not sw then sw,sh=mp.get_osd_size() end
    if not sw or sw<=0 or not sh or sh<=0 then return end
    if X.osd_w and X.osd_h and (sw~=X.osd_w or sh~=X.osd_h) then blocked=true end
    local wanted={}
    if not blocked then
        -- Hover buttons can be inserted before the footer in draw order.
        -- Reserve every unchanged bitmap before reusing any of its slots.
        local previous,pending={},{}
        local direct=X.canvas_live and X.canvas_picture and {}
        local sprites=X.menu_gpu_icons and prefs.menu_gpu=='yes' and mode~='library' and mode~='music'
            and mode~='clean' and not X.exit_scene and {}
        for id,key in pairs(X.icon_shown) do previous[key]=id end
        local overflow={}
        local queued=0
        local function submit(p)
            local id=previous[p.key]
            if id then wanted[id]=true end
            if id and not direct and not sprites then return end
            if direct then direct[#direct+1]=p end
            if sprites then sprites[#sprites+1]=p end
            if not id then pending[#pending+1]=p end
        end
        local direct_cap=direct and 64 or nil
        local used=direct and {}
        if direct and X.canvas_thumb_slots then
            for slot in pairs(X.canvas_thumb_slots) do
                used[slot]=true
                direct_cap=direct_cap-1
            end
        end
        -- Leave room for up to four packed planes when the icons overflow.
        -- Without the native canvas, stay within mpv's overlay-add budget so
        -- sprite fallbacks never silently drop icons beyond icon_limit.
        local individual=direct and math.max(0,direct_cap-4) or icon_limit-3
        local function queue(t,x,y,w,h)
            local key=table.concat({t.file,t.offset or 0,t.pixels or 128,x,y,w,h,sw,sh,t.nh or '',t.stride or ''},':')
            local p={icon=t,key=key,x=x,y=y,w=w,h=h}
            queued=queued+1
            if batch_path and queued>individual then overflow[#overflow+1]=p else submit(p) end
        end
        for index,t in ipairs(X.icons) do
            local w=math.max(1,math.floor(t.size*sw/W+.5))
            local h=t.square and w or math.max(1,math.floor(t.size*sh/H+.5))
            local x,y=math.floor(t.x*sw/W+.5),math.floor(t.y*sh/H+.5)
            if t.square then
                x=math.floor((t.x+t.size/2)*sw/W-w/2+.5)
                y=math.floor((t.y+t.size/2)*sh/H-h/2+.5)
            end
            local n=t.pixels or 128
            local parts=(X.popup_image_bounds or X.osd_image_bounds)
                and X.visible_bitmap(x,y,w,h,n,n,t.offset,nil,sw,sh,index)
            if parts then
                for _,v in ipairs(parts) do
                    sprites=nil -- the sprite atlas only accepts whole square tiles
                    v.file=t.file;v.pixels=v.nw
                    queue(v,v.x,v.y,v.w,v.h)
                end
            else queue(t,x,y,w,h) end
        end
        if #overflow<=4 then
            for _,p in ipairs(overflow) do submit(p) end
        else
            -- Keep separated controls in small planes, e.g. artwork on the
            -- left and playlist actions on the right of a 4K display.
            local groups={{},{},{},{}}
            for _,p in ipairs(overflow) do
                local group=groups[1+(p.x>=sw/2 and 1 or 0)+(p.y>=sh/2 and 2 or 0)]
                group[#group+1]=p
            end
            for slot,group in ipairs(groups) do
                if #group==1 then submit(group[1])
                elseif #group>1 then
                    local plane=pack_icons(group,slot)
                    if plane then
                        sprites=nil -- packed pictures can be rectangular
                        submit(plane)
                    else
                        for _,p in ipairs(group) do submit(p) end
                    end
                end
            end
        end
        if sprites and X.menu_gpu_icons(sprites,sw,sh) then
            pending,wanted={},{}
        elseif direct then
            pending,wanted={},{}
            local prev_slots=X.canvas_icon_slots or {}
            local next_slots,unassigned={},{}
            for _,p in ipairs(direct) do
                local slot=prev_slots[p.key]
                if slot and slot<64 and not used[slot] then
                    used[slot]=true;next_slots[p.key]=slot;p.slot=slot
                else
                    unassigned[#unassigned+1]=p
                end
            end
            local free_slot=0
            for _,p in ipairs(unassigned) do
                while used[free_slot] and free_slot<64 do free_slot=free_slot+1 end
                if free_slot<64 then
                    used[free_slot]=true;next_slots[p.key]=free_slot;p.slot=free_slot
                    free_slot=free_slot+1
                end
            end
            X.canvas_icon_slots=next_slots
            for _,p in ipairs(direct) do
                local t=p.icon;local n=t.pixels or 128
                if not p.slot then
                    if not X.canvas_live then pending[#pending+1]=p end
                elseif not X.canvas_picture(p.slot,p.key,t.file,t.offset,p.x,p.y,p.w,p.h,n,t.nh or n,t.stride) then
                    if not X.canvas_live then pending[#pending+1]=p end
                end
            end
        end
        local last_slot=browser_planes() and browser_capacity-1 or icon_limit
        local id=0
        for _,p in ipairs(pending) do
            while wanted[id] do id=id+1 end
            if id>last_slot then break end
            local t=p.icon
            local pixels=t.pixels or 128
            local ok,ret=pcall(mp.commandv,'overlay-add',tostring(id),tostring(p.x),tostring(p.y),t.file,tostring(t.offset or 0),'bgra',tostring(pixels),tostring(t.nh or pixels),tostring(t.stride or pixels*4),tostring(p.w),tostring(p.h))
            if ok and ret then
                if id>icon_limit then borrowed=true end
                X.icon_shown[id]=p.key;wanted[id]=true
            else
                X.icon_failed[t.file]=true;X.icon_retry=true
            end
        end
    end
    for id in pairs(X.icon_shown) do
        if not wanted[id] then mp.commandv('overlay-remove',tostring(id)); X.icon_shown[id]=nil end
    end
end

