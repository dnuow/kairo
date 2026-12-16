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
    X.palette_edit={key=key,label=label,value=value,original=value}
    X.palette_set_hex(value);set_mode('palette-color')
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
local hex_row,hue_row={ime=false},{ime=false}
local steps,step_index={.1,1,5,15,30},2
local function hue_text(h)
    return (string.format('%.1f',h):gsub('%.0$',''))
end
local function hue_number(value)
    local n=tonumber(value:match('^%s*(%d%d?%d?%.?%d?)%s*$') or '')
    if n and n<=360 and not value:match('%d%d%d%d') then return n end
end
local function editing(row)
    return X.inline_setting and X.inline_setting.row==row
end
local function leave_field()
    if editing(hex_row) or editing(hue_row) then X.settings_search_finish() end
end
function X.palette_hue_step(delta)
    leave_field()
    local e=X.palette_edit;if not e then return end;e.h=(e.h+delta*steps[step_index])%360;update(e)
end
function X.palette_pointer(id,x,y)
    local e=X.palette_edit;local g=X.palette_geometry and X.palette_geometry[id]
    if mode~='palette-color' or not e or not g then return end
    leave_field()
    if id=='palette-hue' then e.h=clamp((x-g.x)/g.w,0,1)*360
    else e.s=clamp((x-g.x)/g.w,0,1);e.v=1-clamp((y-g.y)/g.h,0,1) end
    update(e)
end
function X.palette_commit()
    local e=X.palette_edit;if not e or not e.value:match('^%x%x%x%x%x%x$') then return end
    if editing(hue_row) then
        local h=hue_number(X.inline_setting.text)
        if not h then toast('Enter a hue from 0 to 360');return end
        e.h=h;update(e);leave_field()
    elseif editing(hex_row) then
        if not X.palette_set_hex(X.inline_setting.text) then toast('Use six hexadecimal digits');return end
        leave_field()
    end
    local name=e.target or 'Custom';local before=X.palette_snapshot(name);local colors=X.palette_colors(name);colors[e.key]=e.value
    if not X.palette_save({name=name,colors=colors,custom=colors,active=name}) then return end
    X.palette_record(before);X.palette_edit=nil;back()
end
local function edit_value(row,px)
    local e=X.palette_edit;if not e then return end
    if editing(row) then
        if px and X.inline_setting.geometry then X.text_field_click(X.inline_setting.geometry,px) end
        return
    end
    local h,s,v,value=e.h,e.s,e.v,e.value
    local hue=row==hue_row
    local initial=hue and hue_text(h) or '#'..value
    local function restore()
        if X.palette_edit==e then e.h,e.s,e.v,e.value=h,s,v,value;dirty=true end
    end
    local function preview(text)
        if X.palette_edit~=e then return end
        if text==initial then restore();return true end
        if not hue then return X.palette_set_hex(text) end
        local n=hue_number(text)
        if n then e.h=n;update(e);return true end
    end
    X.inline_begin(row,initial,function(text)
        if X.palette_edit==e and not preview(text) then
            restore();toast(hue and 'Enter a hue from 0 to 360' or 'Use six hexadecimal digits')
        end
    end,7,preview,hue and '0–360' or '#RRGGBB',restore)
end
function X.palette_hex_input(px) edit_value(hex_row,px) end
function X.palette_hue_input(px) edit_value(hue_row,px) end
local function field(x,y,w,h,hue)
    local sx,sy=(X.osd_w or W)/W,(X.osd_h or H)/H
    local key=table.concat({'palette-sv',x,y,w,h,shift,sx,sy,string.format('%.2f',hue)},':')
    local cached=surface_cache[key];if cached then add(cached);return end
    -- At full value, saturation runs from white to the hue. Black at
    -- opacity 1-V then scales all three channels equally.
    local start=#layers
    local nx=math.min(w,256)
    for i=0,nx-1 do
        local l,r=math.floor(w*i/nx),math.floor(w*(i+1)/nx)
        rect(x+l,y,r-l+(i+1<nx and 1 or 0),h,'!'..X.palette_rgb(hue,i/(nx-1),1))
    end
    -- Align the translucent bands to device pixels, as in grad_translucent_abs.
    -- Overlapping their antialiased edges darkens fractional-scale output.
    local function unit(p,scale) return math.floor(p*64/scale+.5) end
    local l,r=unit(math.floor(x*sx+.5),sx),unit(math.floor((x+w)*sx+.5),sx)
    local top=math.floor((y+shift)*sy+.5)
    local height=math.floor((y+shift+h)*sy+.5)-top
    local ny=math.min(height,256)
    for j=1,ny-1 do
        local t=unit(top+math.floor(height*j/ny),sy)
        local b=unit(top+math.floor(height*(j+1)/ny),sy)
        local alpha=math.floor(255*(1-j/(ny-1))+.5)
        add(string.format('{\\an7\\pos(0,0)\\bord0\\shad0\\p7\\1c&H000000&\\1a&H%02X&}m %d %d l %d %d %d %d %d %d{\\p0}',alpha,l,t,r,t,r,b,l,b))
    end
    surface_store(key,start)
end
local function spectrum(x,y,w,h)
    local key=table.concat({'palette-spectrum',x,y,w,h,shift},':')
    if surface_cache[key] then add(surface_cache[key]);return end
    local first=#layers
    local n=math.min(w,360)
    for i=0,n-1 do
        local l,r=math.floor(w*i/n),math.floor(w*(i+1)/n)
        rect(x+l,y,r-l+(i+1<n and 1 or 0),h,'!'..X.palette_rgb(360*i/n,1,1))
    end
    surface_store(key,first)
end
function X.draw_palette_color()
    local e=X.palette_edit;if not e then return end
    local w,h=X.layout.dialog(790,484);local x,y=frame(w,h,'色の編集','EDIT COLOR')
    X.label(x+20,y+65,X.ui_text(e.label),18,C.pearl,4,EN,{x+16,y+45,x+w-132,y+83})
    local step_x=x+w-124
    local ink,dy=X.micro_key_face('palette-step',step_x,y+51,104,26,false,'satin')
    X.label(step_x+52,y+64+dy,X.language_text('刻み','Step')..'  '..steps[step_index]..'°',13,ink,5,EN)
    hit('palette-step',step_x,y+51,104,26,function()
        step_index=step_index%#steps+1;dirty=true;X.wake()
    end)
    local sw=clamp(math.floor((w-60)*.29),184,218)
    local fx,fy=x+20,y+86;local fw=w-60-sw;local fh=h-203
    local sx=fx+fw+20
    local hx,hy,hw,hh=fx+38,fy+fh+15,w-116,23
    bevel(fx-3,fy-3,fw+6,fh+6,C.deep,C.chrome,'compact_inset')
    field(fx,fy,fw,fh,e.h)
    bevel(hx-2,hy-2,hw+4,hh+4,C.deep,C.chrome,'compact_inset')
    spectrum(hx,hy,hw,hh)
    -- A dual-contrast crosshair stays legible over light and dark colors.
    local px=clamp(fx+fw*e.s,fx+5,fx+fw-5);local py=clamp(fy+fh*(1-e.v),fy+5,fy+fh-5)
    for _,r in ipairs({{px-5,py-5,10,2},{px-5,py+3,10,2},{px-5,py-3,2,6},{px+3,py-3,2,6}}) do rect(r[1],r[2],r[3],r[4],'!101010') end
    for _,r in ipairs({{px-4,py-4,8,1},{px-4,py+3,8,1},{px-4,py-3,1,6},{px+3,py-3,1,6}}) do rect(r[1],r[2],r[3],r[4],'!FFFFFF') end
    local cursor=clamp(math.floor(hx+hw*e.h/360+.5),hx+3,hx+hw-3)
    rect(cursor-4,hy-3,8,hh+6,'!101010')
    rect(cursor-3,hy-2,6,hh+4,'!FFFFFF')
    rect(cursor-2,hy,4,hh,'!'..X.palette_rgb(e.h,1,1))
    X.palette_geometry={['palette-sv']={x=fx,y=fy+shift,w=fw,h=fh},['palette-hue']={x=hx,y=hy+shift,w=hw,h=hh}}
    hit('palette-sv',fx,fy,fw,fh,function(mx,my) X.palette_pointer('palette-sv',mx,my) end)
    hit('palette-hue',hx,hy,hw,hh,function(mx,my) X.palette_pointer('palette-hue',mx,my) end)
    bevel(sx-6,fy-4,sw+12,fh+8,C.panel,C.deep,'compact_inset')
    local sh=math.floor(fh*.20)
    local half=X.layout.span(sw,2,6)
    local mid=math.floor(sw/2)
    rect(sx,fy,mid,sh,'!'..e.original)
    rect(sx+mid,fy,sw-mid,sh,'!'..e.value)
    for i,hex in ipairs({e.original,e.value}) do
        local center=sx+(i-.5)*mid
        local ink=X.legible('!'..hex)
        local caption=i==1 and X.language_text('変更前','Before') or X.language_text('変更後','Draft')
        X.label(center,fy+sh*.36,caption,12,ink,5,EN)
        X.label(center,fy+sh*.65,'#'..hex,14,ink,5,NUM,{center-mid/2,fy,center+mid/2,fy+sh},false,true)
    end
    local yy=fy+sh+7
    local pitch=(fh-sh-78)/3
    local names={'R','G','B','H','S','V'}
    local values={tonumber(e.value:sub(1,2),16),tonumber(e.value:sub(3,4),16),tonumber(e.value:sub(5,6),16),
        hue_text(e.h)..'°',math.floor(e.s*100+.5)..'%',math.floor(e.v*100+.5)..'%'}
    for k,name in ipairs(names) do
        local bx=sx+(k>3 and half+6 or 0)
        local by=yy+((k-1)%3)*pitch
        local bg=mix(C.deep,C.panel,.32)
        if k==4 then
            local invalid=editing(hue_row) and not hue_number(X.inline_setting.text)
            local rim=invalid and C.amber or (editing(hue_row) or hover_id=='palette-hue-value') and C.jade or C.line
            rect(bx,by,half,pitch-4,rim)
            rect(bx+1,by+1,half-2,pitch-6,C.deep)
            hit('palette-hue-value',bx,by,half,pitch-4,X.palette_hue_input)
        else rect(bx,by,half,pitch-4,bg) end
        local cy=by+(pitch-4)/2
        txt(bx+7,cy,name,12,C.mute,4,EN)
        if k~=4 or not X.inline_field(hue_row,bx+18,by,half-19,pitch-4,true) then
            X.label(bx+half-7,cy,tostring(values[k]),14,X.legible(k==4 and C.deep or bg),6,NUM,{bx+18,by,bx+half-4,by+pitch-3},false,true)
        end
    end
    for i=0,10 do
        local l=math.floor(sw*i/11)
        rect(sx+l,fy+fh-63,math.floor(sw*(i+1)/11)-l,22,'!'..X.palette_rgb(e.h,e.s,i/10))
    end
    local by=hy-2
    local function step(id,bx,sign,amount)
        local ink,dy=X.micro_key_face(id,bx,by,30,27,false,'satin')
        txt(bx+15,by+13+dy,sign,18,ink,5,EN)
        hit(id,bx,by,30,27,function() X.palette_hue_step(amount) end)
    end
    step('palette-hue-minus',fx,'−',-1)
    step('palette-hue-plus',sx+sw-30,'+',1)
    by=fy+fh-29
    local hx0=sx+math.min(55,math.floor(sw*.30))
    local width=sx+sw-hx0
    local invalid=editing(hex_row) and not X.inline_setting.text:match('^#?%x%x%x%x%x%x$')
    txt(sx,by+13,'HEX',12,C.mute,4,EN)
    rect(hx0-1,by-1,width+2,29,invalid and C.amber or (editing(hex_row) or hover_id=='palette-hex') and C.jade or C.line)
    rect(hx0,by,width,27,C.deep)
    if not X.inline_field(hex_row,hx0,by,width,27,true) then
        X.label(hx0+8,by+13,'#'..e.value,15,C.pearl,4,NUM,{hx0+4,by,hx0+width-3,by+27},false,true)
    end
    hit('palette-hex',hx0,by,width,27,X.palette_hex_input)
    txt(x+20,y+h-65,X.language_text('H：色相入力　刻み：±幅　矢印：微調整','Click H to enter degrees  /  Step sets ± increments  /  Arrows adjust saturation and brightness'),11,C.mute,7,EN,{x+18,y+h-68,x+w-18,y+h-47})
    soft(x+8,y+h-43,w-16,{{'取消','Cancel',back},{'初期値','Reset color',function() leave_field();X.palette_set_hex(X.color_defaults[e.key]) end},{'適用','Apply',X.palette_commit}})
end
