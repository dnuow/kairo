-- RGB is the persisted representation. HSV is an editing coordinate system only.
function X.palette_hsv(hex)
    local r,g,b=tonumber(hex:sub(1,2),16)/255,tonumber(hex:sub(3,4),16)/255,tonumber(hex:sub(5,6),16)/255
    local hi,lo=math.max(r,g,b),math.min(r,g,b);local d=hi-lo;local h=0
    if d>0 then
        if hi==r then h=((g-b)/d)%6 elseif hi==g then h=(b-r)/d+2 else h=(r-g)/d+4 end
    end
    return h*60,hi>0 and d/hi or 0,hi
end
function X.palette_rgb(h,s,v)
    h=(h%360)/60;s=clamp(s,0,1);v=clamp(v,0,1)
    local c=v*s;local x=c*(1-math.abs(h%2-1));local r,g,b=0,0,0
    if h<1 then r,g=c,x elseif h<2 then r,g=x,c elseif h<3 then g,b=c,x elseif h<4 then g,b=x,c elseif h<5 then r,b=x,c else r,b=c,x end
    local m=v-c;return string.format('%02X%02X%02X',math.floor((r+m)*255+.5),math.floor((g+m)*255+.5),math.floor((b+m)*255+.5))
end
function X.palette_set_hex(value)
    local e=X.palette_edit;if not e or type(value)~='string' then return false end
    value=value:match('^%s*#?(%x%x%x%x%x%x)%s*$');if not value then return false end
    e.value=value:upper();e.h,e.s,e.v=X.palette_hsv(e.value);dirty=true;return true
end
function X.palette_begin(key,label,value)
    value=tostring(value):upper();if not value:match('^%x%x%x%x%x%x$') then value=X.color_defaults[key] or 'FFFFFF' end
    X.palette_edit={key=key,label=label,value=value,original=value,digit=1}
    X.palette_set_hex(value);set_mode('palette-color')
end
function X.palette_digit(delta)
    local e=X.palette_edit;if not e then return end
    local i=e.digit;local n=(tonumber(e.value:sub(i,i),16)+delta)%16
    X.palette_set_hex(e.value:sub(1,i-1)..string.format('%X',n)..e.value:sub(i+1))
end
local function update(e)
    e.value=X.palette_rgb(e.h,e.s,e.v);dirty=true;X.wake()
end
function X.palette_adjust(dir)
    local e=X.palette_edit;if not e then return end
    if dir=='left' or dir=='right' then e.s=clamp(e.s+(dir=='left' and -.01 or .01),0,1)
    else e.v=clamp(e.v+(dir=='up' and .01 or -.01),0,1) end
    update(e)
end
function X.palette_hue_step(delta)
    local e=X.palette_edit;if not e then return end;e.h=(e.h+delta)%360;update(e)
end
function X.palette_pointer(id,x,y)
    local e=X.palette_edit;local g=X.palette_geometry and X.palette_geometry[id]
    if mode~='palette-color' or not e or not g then return end
    if id=='palette-hue' then e.h=clamp((x-g.x)/g.w,0,1)*359.999
    else e.s=clamp((x-g.x)/g.w,0,1);e.v=1-clamp((y-g.y)/g.h,0,1) end
    update(e)
end
function X.palette_commit()
    local e=X.palette_edit;if not e or not e.value:match('^%x%x%x%x%x%x$') then return end
    local name=e.target or 'Custom';local before=X.palette_snapshot(name);local colors=X.palette_colors(name);colors[e.key]=e.value
    prefs.palette_presets[name]=colors;if name=='Custom' then prefs.custom_palette=colors end;prefs.color_theme=name;X.palette_apply();save_prefs();X.palette_record(before);X.palette_edit=nil;back()
end
function X.palette_hex_input()
    local e=X.palette_edit;if not e then return end
    X.text_input('Hexadecimal color',e.value,function(value)
        if X.palette_edit==e and not X.palette_set_hex(value) then toast('Use six hexadecimal digits') end
    end)
end
local function field(x,y,w,h,hue)
    local key=table.concat({'palette-sv',x,y,w,h,shift,string.format('%.2f',hue)},':')
    local cached=surface_cache[key];if cached then add(cached);return end
    local start=#layers;local nx,ny=32,22
    -- Adjacent opaque cells share pixel-rounded coordinates, preventing alpha seams.
    for j=0,ny-1 do for i=0,nx-1 do
        local x0,x1=x+w*i/nx,x+w*(i+1)/nx;local y0,y1=y+h*j/ny,y+h*(j+1)/ny
        rect(x0,y0,x1-x0,y1-y0,'!'..X.palette_rgb(hue,i/(nx-1),1-j/(ny-1)))
    end end
    surface_store(key,start)
end
function X.draw_palette_color()
    local e=X.palette_edit;if not e then return end
    local w,h=math.min(680,W-24),math.min(400,H-24);local x,y=frame(w,h,'色の編集','EDIT COLOR')
    txt(x+20,y+53,e.label,17,C.pearl,7,EN)
    local fx,fy=x+20,y+86;local fw=math.floor((w-60)*.66);local fh=h-203
    local hx,hy,hw,hh=fx,fy+fh+13,fw,17
    rect(fx-1,fy-1,fw+2,fh+2,C.mute);field(fx,fy,fw,fh,e.h)
    for i=0,71 do local x0,x1=hx+hw*i/72,hx+hw*(i+1)/72;rect(x0,hy,x1-x0,hh,'!'..X.palette_rgb(i*5,1,1)) end
    -- A dual-contrast crosshair stays legible over light and dark colors.
    local px=clamp(fx+fw*e.s,fx+5,fx+fw-5);local py=clamp(fy+fh*(1-e.v),fy+5,fy+fh-5)
    for _,r in ipairs({{px-5,py-5,10,2},{px-5,py+3,10,2},{px-5,py-3,2,6},{px+3,py-3,2,6}}) do rect(r[1],r[2],r[3],r[4],'!101010') end
    for _,r in ipairs({{px-4,py-4,8,1},{px-4,py+3,8,1},{px-4,py-3,1,6},{px+3,py-3,1,6}}) do rect(r[1],r[2],r[3],r[4],'!FFFFFF') end
    local cursor=clamp(hx+hw*e.h/360,hx+2,hx+hw-2)
    rect(cursor-2,hy,4,hh,'!101010');rect(cursor-1,hy+1,2,hh-2,'!FFFFFF')
    X.palette_geometry={['palette-sv']={x=fx,y=fy+shift,w=fw,h=fh},['palette-hue']={x=hx,y=hy+shift,w=hw,h=hh}}
    hit('palette-sv',fx,fy,fw,fh,function(mx,my) X.palette_pointer('palette-sv',mx,my) end)
    hit('palette-hue',hx,hy,hw,hh,function(mx,my) X.palette_pointer('palette-hue',mx,my) end)
    local sx=fx+fw+20;local sw=x+w-20-sx
    local sh=math.max(24,math.min(52,fh*.26));local half=(sw-6)/2
    X.swatch(sx,fy,half,sh,e.original,true);X.swatch(sx+half+6,fy,half,sh,e.value,true)
    txt(sx+half/2,fy+sh+5,X.language_text('変更前','Before'),10,C.mute,8,EN)
    txt(sx+half+6+half/2,fy+sh+5,X.language_text('変更後','Draft'),10,C.mute,8,EN)
    local yy=fy+sh+25
    txt(sx,yy,'#'..e.value,18,C.pearl,7,NUM,nil,false,true)
    txt(sx,yy+25,string.format('RGB  %d / %d / %d',tonumber(e.value:sub(1,2),16),tonumber(e.value:sub(3,4),16),tonumber(e.value:sub(5,6),16)),10,C.mute,7,NUM)
    txt(sx,yy+43,string.format('H %03d°   S %d%%   V %d%%',math.floor(e.h+.5)%360,math.floor(e.s*100+.5),math.floor(e.v*100+.5)),10,C.mute,7,NUM)
    local by=hy-2;local bw=(sw-6)/2
    button('palette-hue-minus',sx,by,bw,22,'色相 −','Hue −',function() X.palette_hue_step(-5) end)
    button('palette-hue-plus',sx+bw+6,by,bw,22,'色相 +','Hue +',function() X.palette_hue_step(5) end)
    txt(x+20,y+h-72,X.language_text('ドラッグ：色選択　矢印：微調整','Drag to select color  /  Arrow keys: fine adjustment'),10,C.mute,7,EN,{x+18,y+h-75,x+w-18,y+h-52})
    soft(x+8,y+h-43,w-16,{{'取消','Cancel',back},{'初期値','Reset color',function() X.palette_set_hex(X.color_defaults[e.key]) end},{'入力','Enter hex',X.palette_hex_input},{'適用','Apply',X.palette_commit}})
end
