local function label(j,e)
    return X.language_text and X.language_text(j,e) or e
end

local purpose={
    ['Shadow detail']='Low light', Monochrome='Black and white', ['Anime4K Lite']='Light upscale',
    Original='No processing', Efficient='Low power', Balanced='Everyday',
    ['Fine detail']='Sharpen', ['Stream cleanup']='Compression', ['Pixel art']='Hard edges',
    Cinema='Smooth gradients', ['Film grain']='Preserve texture', Depth='Contrast',
    ['Soft light']='Highlights', ['Smooth motion']='Frame blending', ['Night scenes']='Dark gradients',
    Anime='Line detail', ['Anime HD']='Light debanding', ['Anime SD']='Low resolution',
    Ink='Dark lines', ['Cel cleanup']='Noisy fills', ['Anime glow']='Soft highlights',
    ['ArtCNN 16']='Upscale', ['ArtCNN 32']='High detail', ['ArtCNN 16 DS']='Sharpen',
    ['ArtCNN 16 DN']='Denoise', ['Anime4K A']='Restore', ['Anime4K B']='Soft restore', ['Anime4K C']='Denoise'
}
local function profile_tag(def)
    if purpose[def.name] then return purpose[def.name] end
    if def.pipeline then
        if def.pipeline:match('^ArtCNN') then return 'NEURAL' end
        if def.pipeline:match('^Anime4K') then return 'ANIME4K' end
        return 'GLSL'
    end
    if not def.values then return 'BASE' end
    return 'SCALER'
end

local function short_shader(file)
    return (tostring(file):gsub('^KAIRO_',''):gsub('^Anime4K_',''):gsub('%.glsl$',''):gsub('_',' '))
end

local groups={'General','Anime'}
local function current()
    if not X.profile_groups[X.profile_tab] then X.profile_tab=1 end
    return X.profile_groups[X.profile_tab]
end
local function select_group(index)
    X.profile_tab=index
    sel,offset=1,0
    for i,def in ipairs(current()) do if def.name==prefs.av_profile then sel=i end end
    dirty=true
end
function X.profile_open()
    X.profile_tab_focus=false
    for index,list in ipairs(X.profile_groups) do
        for _,def in ipairs(list) do
            if def.name==prefs.av_profile then select_group(index);return end
        end
    end
    select_group(1)
end
function X.profile_move(dir)
    if X.profile_tab_focus then
        if dir=='down' then X.profile_tab_focus=false
        elseif dir=='left' or dir=='right' then select_group(((X.profile_tab or 1)-1+(dir=='left' and -1 or 1))%#groups+1) end
    elseif sel<=2 and dir=='up' then X.profile_tab_focus=true
    else
        local n=#current()
        if dir=='left' and sel%2==0 then sel=sel-1
        elseif dir=='right' and sel%2==1 and sel<n then sel=sel+1
        elseif dir=='up' then sel=sel-2
        elseif dir=='down' and math.ceil(sel/2)<math.ceil(n/2) then sel=math.min(n,sel+2) end
    end
end
function X.profile_activate()
    if X.profile_tab_focus then X.profile_tab_focus=false;dirty=true;return end
    local def=current()[sel]
    if def then X.profile(def.name) end
end
function X.draw_profiles()
    local defs=current()
    local processing=X.processing_status and X.processing_status() or {state='pending'}
    local processing_label=X.processing_status_label and X.processing_status_label() or 'SELECTED'
    local processing_color=processing.active and C.jade
        or (processing.state=='missing' or processing.state=='unsupported') and C.amber or C.mute
    local n=#defs
    local w,h=X.menu_size(910,505,680)
    local x,y=frame(w,h,'映像プロファイル','VIDEO PROFILES')
    sel=clamp(sel,1,math.max(1,n))
    local cols=2
    local vis_rows=math.max(1,math.ceil(n/cols))
    -- Both groups fit on one page. Never carry an offset from the shader list.
    offset=0

    local compact=w<655 or h<396
    local left_w=compact and w-28 or math.floor((w-40)*.60)
    local right_w=w-40-left_w
    local lx,ry=x+14,y+54
    local tab_w=(w-28+6)/#groups
    for i,name in ipairs(groups) do
        local id='profile-tab'..i
        local tx=lx+(i-1)*tab_w
        local active=X.profile_tab==i
        local fg=X.selector_face(id,tx,ry,tab_w-6,32,active,focused(id,X.profile_tab_focus and active))
        X.label(tx+(tab_w-6)/2,ry+16,X.ui_text(name),15,fg,5,EN,{tx+4,ry,tx+tab_w-10,ry+32})
        hit(id,tx,ry,tab_w-6,32,function() X.profile_tab_focus=false;select_group(i) end)
    end
    ry=ry+40
    local grid_h=h-162
    -- Two recessed preset lists. Only the applied preset has a raised face.
    local gap=8
    local cw=X.layout.span(left_w,cols,gap)
    local pitch=(grid_h-6)/vis_rows
    for col=0,cols-1 do
        local bx=lx+col*(cw+gap)
        bevel(bx,ry,cw,grid_h,mix(C.deep,C.panel,.58),C.panel,'inset')
    end

    local hovered_idx=nil
    for i,def in ipairs(defs) do
        local cx=lx+((i-1)%cols)*(cw+gap)+3
        local cw=cw-6
        local cy,ch=X.layout.track(ry+3,pitch,0,math.floor((i-1)/cols))
        local id='prof'..X.profile_tab..'-'..i
        local active=(prefs.av_profile or 'Original')==def.name
        local is_hot=hover_id==id
        if is_hot then hovered_idx=i end
        local focus=focused(id,not X.profile_tab_focus and sel==i)
        local a=tween(id,focus and 1 or 0)
        local sink=X.press_feedback(id)>.35 and 1 or 0
        local mid=cy+sink+ch/2
        local base=mix(C.panel,C.deep,.22)
        if active then
            local top=mix(C.chrome,C.jade,.34+.18*a)
            base=mix(C.panel,C.jade,.30+.16*a)
            bevel(cx,cy+sink,cw,ch-sink,top,base,sink>0 and 'inset' or 'satin')
        else
            if i>cols then X.divider(cx+8,cy,cw-16) end
            base=mix(base,C.chrome,.56*a)
            if a>.01 then X.hover_coat(cx,cy+1,cw,ch-2,C.chrome,C.panel,a*.72) end
        end
        local fg=X.legible(base)
        local etch=fg~='000000' and C.black or nil
        local tag=profile_tag(def)
        local tag_col=mix(fg,base,.27)
        local multi=ch>=38
        local pad=12
        if active then
            polygon(cx+cw-16,mid,{-6,0,-4,-2,-1,1,5,-5,7,-3,-1,5},fg)
        end
        local right=cx+cw-(active and 28 or 8)
        X.label(cx+pad,mid-(multi and 8 or 0),X.ui_text(def.name),multi and 16 or 14,fg,4,EN,
            {cx+pad-2,cy,right,cy+ch},false,true,nil,true,nil,etch)
        if multi then
            X.label(cx+pad,mid+10,X.ui_text(tag),12,tag_col,4,EN,{cx+pad-2,mid,right,cy+ch},false,true)
        end
        hit(id,cx,cy,cw,ch,function() X.profile_tab_focus=false;sel=i;X.profile(def.name) end,i)
    end

    if not compact then
        local rx=lx+left_w+12
        local edge=rx+right_w
        local insp=defs[hovered_idx or sel] or defs[1]
        if insp then
            local is_active=(prefs.av_profile or 'Original')==insp.name
            local bottom=ry+grid_h
            bevel(rx,ry,right_w,grid_h,C.deep,C.line,1)
            grad(rx+1,ry+1,right_w-2,48,mix(C.chrome,C.panel,.55),C.deep)
            X.panel_light(rx+1,ry+1,right_w-2,14)
            X.label(rx+14,ry+14,X.ui_text(profile_tag(insp)),12,C.jade,4,EN,{rx+10,ry,edge-10,ry+24},false,true)
            X.label(rx+14,ry+33,X.ui_text(insp.name),18,C.pearl,4,EN,{rx+10,ry+20,edge-12,ry+48},false,true)
            if is_active then
                X.label(edge-12,ry+14,X.ui_text(processing_label),11,processing_color,6,EN,
                    {rx+right_w*.61,ry+2,edge-10,ry+24},false,true)
            end
            local dy=ry+55
            local desc=X.ui_text(insp.description or '')
            local wrapped=X.wrap_readable(desc,right_w-28,14,EN,false)
            for k=1,math.min(#wrapped,3) do
                X.label(rx+13,dy+8,wrapped[k],14,C.pearl,4,EN,{rx+10,dy,edge-12,dy+18},false,true)
                dy=dy+18
            end
            local sy=dy+8
            local vals=insp.values or (X.processing_base and X.processing_base.values) or X.profile_original or {}
            local function row(key,name,default)
                local v=vals[key]
                if v==nil then v=gp(key,default) end
                if key=='deband' then v=X.ui_text(v=='yes' and 'ON' or 'OFF') end
                X.label(rx+13,sy+10,name,12,C.mute,4,EN,{rx+10,sy,rx+right_w*.43,sy+20},false,true)
                X.label(edge-13,sy+10,tostring(v~='' and v or 'Auto'),12,C.pearl,6,NUM,
                    {rx+right_w*.43,sy,edge-10,sy+20},false,true)
                sy=sy+20
            end
            local chain=insp.pipeline and X.shader_models and X.shader_models[insp.pipeline]
            local limit=bottom-32
            X.divider(rx+12,sy,right_w-24)
            sy=sy+4
            if sy+80+40<=limit then
                row('scale',label('拡大','Upscaler'),'default')
                row('dscale',label('縮小','Downscaler'),'default')
                row('cscale',label('色差','Chroma'),'Auto')
                row('deband',label('階調補正','Debanding'),'no')
                X.divider(rx+12,sy+3,right_w-24)
                sy=sy+6
            end
            X.label(rx+13,sy+10,label('シェーダー構成','SHADER CHAIN'),11,C.jade,4,EN,{rx+10,sy,edge-36,sy+20},false,true)
            if chain then txt(edge-13,sy+10,tostring(#chain),12,C.jade,6,NUM) end
            sy=sy+21
            if not chain or #chain==0 then
                X.label(rx+13,sy+9,label('なし（mpv 標準描画）','None (native mpv renderer)'),12,C.mute,4,EN,{rx+10,sy,edge-12,sy+18},false,true)
            else
                local available=limit-sy
                local pitch=clamp(math.floor(available/#chain),15,19)
                local slots=math.floor(available/pitch)
                local columns=slots<#chain and right_w>=295 and 2 or 1
                local span=(right_w-22)/columns
                for idx=1,math.min(slots*columns,#chain) do
                    local cx=rx+13+math.floor((idx-1)/slots)*span
                    local cy=sy+((idx-1)%slots)*pitch
                    local text=idx==slots*columns and idx<#chain and '+ '..(#chain-idx+1) or idx..'   '..short_shader(chain[idx])
                    X.label(cx,cy+pitch/2,text,12,C.pearl,4,EN,{cx,cy,cx+span-5,cy+pitch},false,true)
                end
            end
            local issue=is_active and (processing.state=='missing' or processing.state=='unsupported' or processing.state=='inactive') and processing.reason
            local hint=issue and X.ui_text(issue) or label('Ctrl+B: 再生中に元映像と処理後を切替','Ctrl+B: Toggle before / after during playback')
            X.divider(rx+12,bottom-27,right_w-24)
            X.label(rx+13,bottom-14,hint,11,issue and C.amber or C.mute,4,EN,{rx+10,bottom-26,edge-12,bottom-2},false,true)
        end
    end
    local status=string.format('%s: %s   •   %s',label('選択中','Selected'),
        tostring(prefs.av_profile or 'Original'),X.ui_text(processing_label))
    if compact and defs[hovered_idx or sel] then
        status=X.ui_text(defs[hovered_idx or sel].description)..'  ·  '..X.ui_text(prefs.av_profile or 'Original')
    end
    X.label(x+14,y+h-55,status,12,X.ab_saved and C.amber or C.mute,4,EN,{x+12,y+h-65,x+w-12,y+h-46},false,true)
    X.role_soft(x+14,y+h-44,w-28,{
        {'戻る','Back',back,false,'nav'},
        {'元映像と比較',X.ab_saved and 'Showing Original (Ctrl+B)' or 'Compare (Ctrl+B)',X.compare_toggle,X.ab_saved~=nil,X.ab_saved and 'primary' or 'mode'},
        {'シェーダー','Shaders',function() set_mode('shaders') end,false,'mode'}
    },36)
end
