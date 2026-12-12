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
    return tostring(file):gsub('^Anime4K_',''):gsub('^ArtCNN_','ArtCNN '):gsub('%.glsl$','')
end

local groups={'General','Anime'}
local function current()
    return X.profile_groups[X.profile_tab or 1]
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
        elseif dir=='left' or dir=='right' then select_group((X.profile_tab-1+(dir=='left' and -1 or 1))%#groups+1) end
    elseif sel<=2 and dir=='up' then X.profile_tab_focus=true
    else
        sel=clamp(sel+({left=-1,right=1,up=-2,down=2})[dir],1,#current())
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
    local vis_rows=math.ceil(n/2)
    local vis=cols*vis_rows
    offset=clamp(offset,0,math.max(0,math.ceil(n/cols)*cols-vis))
    if offset%2~=0 then offset=offset-1 end
    if input_mode=='keyboard' then X.scroll_selection(n,vis,cols) end

    local compact=w<655 or h<396
    local left_w=compact and w-28 or math.floor((w-40)*.60)
    local right_w=w-40-left_w
    local lx,ry=x+14,y+54
    local tab_w=(w-28+6)/#groups
    for i,name in ipairs(groups) do
        local id='profile-tab'..i
        local tx=lx+(i-1)*tab_w
        local active=X.profile_tab==i
        local fg=X.button_face(id,tx,ry,tab_w-6,32,X.profile_tab_focus and active,nil,active and .45 or 0)
        X.label(tx+(tab_w-6)/2,ry+16,X.ui_text(name),15,fg,5,EN,{tx+4,ry,tx+tab_w-10,ry+32})
        if active then rect(tx+2,ry+30,tab_w-10,2,C.jade) end
        hit(id,tx,ry,tab_w-6,32,function() X.profile_tab_focus=false;select_group(i) end)
    end
    ry=ry+40
    local grid_h=h-162
    local gap=4
    local cw=(left_w-gap)/cols
    local ch=(grid_h-(vis_rows-1)*gap)/vis_rows

    local hovered_idx=nil
    for j=1,vis do
        local i=offset+j
        local def=defs[i]
        if def then
            local col=(j-1)%cols
            local row_i=math.floor((j-1)/cols)
            local cx=lx+col*(cw+gap)
            local cw=i==n and n%2==1 and left_w or cw
            local cy=ry+row_i*(ch+gap)
            local id='prof'..X.profile_tab..'-'..i
            local active=prefs.av_profile==def.name
            local is_hot=hover_id==id
            if is_hot then hovered_idx=i end
            local focus=focused(id,not X.profile_tab_focus and sel==i)
            local a=tween(id,focus and 1 or (active and .42 or 0))
            local press=X.press_feedback(id)
            local sink=press>.35 and 1 or 0
            local fg,subfg=X.key_face(cx,cy+sink,cw,ch,a)
            local etch=fg~='000000' and C.black or nil
            if active then
                rect(cx,cy+sink,cw,2,C.jade)
                rect(cx,cy+sink,3,ch,C.jade)
            end
            local tag=profile_tag(def)
            local tag_col=fg=='000000' and mix(C.ink,'000000',.35) or mix(C.mute,C.pearl,.24)
            local mid=cy+sink+ch/2
            local multi=ch>=40
            local pad=cw>=182 and 34 or 10
            if pad>10 then
                txt(cx+11,mid,string.format('%02d',i),11,tag_col,4,NUM)
            end
            X.label(cx+pad,mid-(multi and 8 or 0),X.ui_text(def.name),multi and 16 or 14,fg,4,EN,
                {cx+pad-2,cy,cx+cw-8,cy+ch},false,true,nil,true,nil,etch)
            if multi then
                X.label(cx+pad,mid+10,X.ui_text(tag),12,tag_col,4,EN,{cx+pad-2,mid,cx+cw-6,cy+ch},false,true)
            end
            hit(id,cx,cy,cw,ch,function() X.profile_tab_focus=false;sel=i;X.profile(def.name) end,i)
        end
    end



    if not compact then
    local rx=lx+left_w+12
    rect(rx-1,ry-1,right_w+2,grid_h+2,C.black,'48')
    rect(rx,ry,right_w,grid_h,C.deep)
    rect(rx,ry,right_w,1,C.edge)
    rect(rx,ry+grid_h-1,right_w,1,C.line)

    local insp_idx=hovered_idx or sel
    local insp=defs[insp_idx] or defs[1]
    if insp then
        local is_active=prefs.av_profile==insp.name
        grad(rx+1,ry+1,right_w-2,42,mix(C.chrome,C.panel,.45),C.deep)
        rect(rx+1,ry+43,right_w-2,1,C.line)
        X.label(rx+12,ry+8,label('プロファイル詳細','PROFILE DETAILS'),11,C.jade,7,EN,{rx+10,ry,rx+right_w-10,ry+22},false,true)
        X.label(rx+12,ry+22,X.ui_text(insp.name),16,C.pearl,7,EN,{rx+10,ry+20,rx+right_w-74,ry+42},true,true)
        if is_active then
            X.label(rx+right_w-12,ry+24,X.ui_text(processing_label),9,processing_color,9,EN,
                {rx+right_w-93,ry+19,rx+right_w-10,ry+41})
        elseif X.ab_saved then
            txt(rx+right_w-12,ry+24,X.ui_text('A/B OFF'),9,C.amber,9,EN)
        end

        local desc_t=X.ui_text(is_active and not processing.active and processing.state~='idle' and processing.reason or insp.description or '')
        local wrapped=X.wrap_readable and X.wrap_readable(desc_t,right_w-24,13,EN,false) or {desc_t}
        local dy=ry+52
        for k=1,math.min(#wrapped,3) do
            txt(rx+12,dy,wrapped[k],13,C.mute,7,EN,{rx+10,dy,rx+right_w-10,dy+16},false,true)
            dy=dy+16
        end

        local sy=ry+102
        rect(rx+12,sy,right_w-24,1,C.line)
        sy=sy+10
        local vals=insp.values or X.profile_original or {}
        local specs={
            {label('拡大','Upscaler'),vals.scale or gp('scale','default')},
            {label('縮小','Downscaler'),vals.dscale or gp('dscale','default')},
            {label('色差','Chroma'),vals.cscale or (gp('cscale','')~='' and gp('cscale') or 'Auto')},
            {label('階調補正','Debanding'),X.ui_text((vals.deband or gp('deband','no'))=='yes' and 'ON' or 'OFF')},
        }
        for _,sp in ipairs(specs) do
            local split=rx+right_w*.49
            X.label(rx+12,sy,sp[1],12,C.mute,7,EN,{rx+10,sy,split-4,sy+18},false,true)
            X.label(rx+right_w-12,sy,tostring(sp[2]~='' and sp[2] or 'Auto'),12,C.pearl,9,NUM,{split+4,sy,rx+right_w-10,sy+18},false,true)
            sy=sy+18
        end

        sy=sy+4
        rect(rx+12,sy,right_w-24,1,C.line)
        sy=sy+10
        local chain=insp.pipeline and X.shader_models and X.shader_models[insp.pipeline] or nil
        txt(rx+12,sy,label('シェーダー構成','SHADER CHAIN')..(chain and (' ('..#chain..')') or ''),9,C.jade,7,EN)
        sy=sy+18
        if not chain or #chain==0 then
            X.label(rx+12,sy,label('なし（mpv 標準描画）','None (native mpv renderer)'),12,C.mute,7,EN,{rx+10,sy,rx+right_w-10,sy+18},false,true)
        else
            for idx,sh_file in ipairs(chain) do
                if sy+15<=ry+grid_h-28 then
                    if idx<#chain and sy+31>ry+grid_h-28 then
                        txt(rx+12,sy,'+ '..(#chain-idx+1),10,C.mute,7,NUM);break
                    end
                    txt(rx+12,sy,string.format('%d. %s',idx,short_shader(sh_file)),10,C.pearl,7,NUM,{rx+10,sy,rx+right_w-10,sy+15},false,true)
                    sy=sy+16
                end
            end
        end
        rect(rx+12,ry+grid_h-26,right_w-24,1,C.line)
        X.label(rx+12,ry+grid_h-19,label('Ctrl+B: 再生中に元映像と処理後を切替','Ctrl+B: Toggle before / after during playback'),9,C.mute,7,EN,{rx+10,ry+grid_h-22,rx+right_w-10,ry+grid_h-4},false,true)
    end

    end
    local status=string.format('%02d / %02d   •   %s: %s   •   %s',sel,n,label('選択中','Selected'),
        tostring(prefs.av_profile or 'Original'),X.ui_text(processing_label))
    if compact and defs[hovered_idx or sel] then
        status=X.ui_text(defs[hovered_idx or sel].description)..'  ·  '..X.ui_text(prefs.av_profile or 'Original')
    end
    txt(x+14,y+h-61,status,10,X.ab_saved and C.amber or C.mute,7,NUM,{x+12,y+h-64,x+w-12,y+h-46},false,true)
    X.role_soft(x+14,y+h-44,w-28,{
        {'戻る','Back',back,false,'nav'},
        {'元映像と比較',X.ab_saved and 'Showing Original (Ctrl+B)' or 'Compare (Ctrl+B)',X.compare_toggle,X.ab_saved~=nil,X.ab_saved and 'primary' or 'mode'},
        {'シェーダー','Shaders',function() set_mode('shaders') end,false,'mode'}
    },36)
end
