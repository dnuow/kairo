local search_index,search_cache,search_query,search_category,search_language
function X.search_index_reset() search_index=nil;search_cache=nil end
function X.setting_search_rows()
    if search_language~=prefs.language then
        search_index=nil;search_cache=nil;search_language=prefs.language
    end
    local q=X.search_text_key(X.settings_query):match('^%s*(.-)%s*$')
    if search_cache and search_query==q and search_category==category then return search_cache end
    if not search_index then
        if prefs.language=='Português' then X.load_portuguese_help() end
        search_index={}
        for ci,cat in ipairs(cats) do for ri,r in ipairs(cat.rows) do
            if not r.system_only then
            local c,n=ci,ri
            local description=X.descriptions[r.e] or ''
            local guidance=X.setting_guidance[r.e] or ''
            local translated_name=X.ui_text(r.e)
            local translated_category=X.ui_text(cat.e)
            local values={}
            for _,value in ipairs(r.values or {}) do values[#values+1]=X.ui_text(value) end
            local hay=X.search_text_key(table.concat({cat.j,cat.e,r.j,r.e,translated_name,translated_category,description,guidance,X.ui_text(description),X.ui_text(guidance),table.concat(values,' '),r.values and table.concat(r.values,' ') or '',r.default_key or ''},' '))
            search_index[#search_index+1]={hay=hay,name=X.search_text_key(r.j..' '..r.e..' '..translated_name),cat=X.search_text_key(cat.j..' '..cat.e..' '..translated_category),search_title=X.search_text_key(translated_name),title=r.e,sub=prefs.language=='Japanese only' and cat.j or cat.e,spec=r,category=ci,row=ri,fn=function()
                X.settings_search_finish();if not X.ui_back() then set_mode('settings') end;X.settings_category(c,'rows');settings_row=n;rowpage(cats[c].rows);input_mode='keyboard';dirty=true
            end}
            end
        end end
    end
    local rows,terms={},{};for term in q:gmatch('%S+') do terms[#terms+1]=term end
    for _,r in ipairs(search_index) do
        local matched=q~='';for _,term in ipairs(terms) do if not r.hay:find(term,1,true) then matched=false;break end end
        if (q=='' and r.category==category) or matched then rows[#rows+1]=r end
    end
    if q~='' then
        local function rank(r)
            local title=r.search_title;if title==q then return 0 end
            if title:sub(1,#q)==q then return 1 end
            if r.name:find(q,1,true) then return 2 end
            local all=true;for _,term in ipairs(terms) do if not r.name:find(term,1,true) then all=false;break end end
            if all then return 3 end
            if r.cat:find(q,1,true) then return 4 end
            return 5
        end
        table.sort(rows,function(a,b) local x,y=rank(a),rank(b);if x~=y then return x<y end;if a.category~=b.category then return a.category<b.category end;return a.row<b.row end)
    end
    search_cache,search_query,search_category=rows,q,category;return rows
end
function X.setting_info(r)
    if r.system_only then return end
    X.setting_detail=r;X.info_page=1;set_mode('setting-info')
end
function X.setting_kind(r)
    if r.read_only then return 'readonly' end
    if r.action then return 'action' end
    if r.step then return 'number' end
    if r.values and #r.values==2 and ((r.values[1]=='no' and r.values[2]=='yes') or (r.values[1]=='yes' and r.values[2]=='no')) then return 'boolean' end
    return 'choice'
end
function X.setting_select(r)
    if r.read_only then return end
    if r.keybind then X.open_keybind(r.keybind,r.default_key,r);return end
    if r.action then r.action();return end
    if r.language_priority then X.priority_action=nil;X.setting_detail=r;set_mode('language-priority');return end
    if X.setting_kind(r)=='boolean' then X.setting_choose(r,X.setting_value(r)=='yes' and 'no' or 'yes');return end
    if r.font then
        for i,key in ipairs(X.font_roles) do if key==r.k then X.open_fonts(i);return end end
    end
    if r.step then X.inline_begin(r,tostring(X.setting_value(r)),function(v) X.setting_choose(r,v) end)
    elseif r.values then
        if (mode=='settings' or mode=='setting-search') and X.dropdown_open_for_row and X.dropdown_open_for_row(r) then return end
        X.setting_detail=r;set_mode('setting-values');for i,v in ipairs(r.values) do if tostring(v)==tostring(X.setting_value(r)) then sel=i+(r.font and 1 or 0);offset=math.max(0,sel-6);break end end
    end
end
function X.setting_value_rows()
    local r=X.setting_detail;local rows={};if not r then return rows end
    if r.font then rows[#rows+1]={title=X.language_text('書体名を入力','Enter font family'),sub=X.language_text('インストール済みの書体名','Installed family name'),fn=function() X.text_input(r.e,tostring(X.setting_value(r)),function(v) if not X.valid_font(v) then toast('Invalid font family') elseif X.setting_apply(r,v) then X.update_font_options();back() end end) end} end
    for _,v in ipairs(r.values or {}) do local value=v;rows[#rows+1]={title=X.setting_value_label(r,v),raw_title=true,font_sample=r.font and value~='Original' and value or nil,sub=tostring(X.setting_value(r))==tostring(v) and X.ui_text('Selected') or '',palette=r.k=='color_theme' and value or nil,fn=function() if X.setting_choose(r,value) then back() end end} end
    return rows
end
function X.setting_help(id,x,y,visible,fn)
    -- Keep the pointer target stationary while moving between the row and help.
    if visible then
        local active=hover_id==id
        local ink=active and C.pearl or C.jade
        if not X.ui_icon('info',x,y,16,active,ink) then
            txt(x,y,'ⓘ',16,ink,5,EN)
        end
    end
    hit(id,x-18,y-12,36,24,fn)
end

function X.info_sections(r)
    if prefs.language=='Português' then X.load_portuguese_help() end
    local function l(j,e) return X.language_text(j,e) end
    local function section(j,e,t) return {label=l(j,e),text=t} end
    local function val(v) return X.setting_value_label(r,v) end
    if r.keybind and r.key_help then return {section('操作','Action',l(X.japanese_key_help[r.keybind] or r.j,r.key_help)),section('現在のショートカット','Active shortcut',displayval(r)),section('初期ショートカット','Default shortcut',r.default_key),section('適用範囲','Scope',l('選択してキーを入力します。空欄で解除します。input.conf に保存され、基本操作は保護されます。競合時は確認が必要です。初期化するとエディターによる変更を解除します。','Select to enter a shortcut; empty unbinds. Changes are written to input.conf. Core navigation is protected. Conflicts require confirmation. Reset removes editor overrides.'))} end
    local ja=X.japanese_help[r.e]
    local purpose=X.descriptions[r.e] or 'Open or inspect this item.'
    local practical=X.setting_guidance[r.e] or 'Review the current setting and use the default as a baseline.'
    local data={section('目的','Purpose',ja and l(ja[1],purpose) or purpose),section('使い方','Practical use',ja and l(ja[2],practical) or practical)}
    if r.k then
        local vals
        if r.text_entry then vals=l('256バイト以内の文字列。空欄も可。','Text up to 256 bytes; blank is allowed.')
        elseif r.language_priority then vals=l('日本語・英語を追加し、順序を変更できます。他の言語はコードで追加します。','Add Japanese or English, reorder the list, or enter other language codes manually.')
        elseif r.font then vals=l('インストール済みの書体名または Original。手入力もできます。','Installed family name or Original. Manual entry is also available.')
        elseif r.values then local a={};for _,v in ipairs(r.values) do a[#a+1]=val(v) end;vals=table.concat(a,' / ')
        else vals=l(string.format('%s ～ %s（刻み幅 %s）',r.min,r.max,r.step),string.format('%s to %s (step %s)',r.min,r.max,r.step)) end
        data[#data+1]=section('現在値 / 初期値','Current / Default',displayval(r)..'  /  '..val(r.default))
        data[#data+1]=section('選択可能な値','Available values',vals)
        data[#data+1]=section('適用範囲','Scope',l((r.ui and 'KAIRO の画面設定です。' or 'mpv の再生設定です。')..(r.persist and '設定に保存されます。' or '現在のセッションのみ適用されます。'),(r.ui and 'KAIRO interface preference.' or 'mpv playback property.')..' '..(r.persist and 'Saved with preferences.' or 'Current session only.')))
    else
        if r.read_only and r.value then data[#data+1]=section('現在の状態','Current status',tostring(displayval(r))) end
        data[#data+1]=section('適用範囲','Scope',r.action and l('保存設定ではなく、操作または確認を行う項目です。','Action, not a saved setting. Open it to perform or review the operation.') or l('参照専用の状態表示です。','Read-only status; cannot be changed here.'))
    end
    return data
end
function X.info_turn(delta)
    X.info_page=clamp((X.info_page or 1)+delta,1,X.info_page_count or 1);dirty=true
end
function X.draw_setting_info()
    local r=X.setting_detail;if not r then return end
    local w=math.min(790,W-24)
    local scale=clamp(tonumber(prefs.text_scale) or 100,80,120)/100
    local size=14
    local pitch=math.ceil(size*scale+11)
    local stacked=w<520
    local label_w=stacked and 0 or math.min(170,math.floor(w*.30))
    local lines={}
    for _,section in ipairs(X.info_sections(r)) do
        if stacked then lines[#lines+1]={label=section.label} end
        for i,line in ipairs(X.wrap_readable(section.text,w-label_w-53,size,EN,false)) do
            lines[#lines+1]={label=not stacked and i==1 and section.label or nil,text=line}
        end
    end
    local h=math.min(H-24,169+#lines*pitch)
    local x,y=frame(w,h,'設定情報','SETTING INFORMATION')
    local cat,cat_index,row_index
    for ci,c in ipairs(cats) do
        for ri,row in ipairs(c.rows) do
            if row==r then cat,cat_index,row_index=c,ci,ri;break end
        end
        if cat then break end
    end
    txt(x+22,y+53,cat and X.language_text(cat.j,cat.e) or '',12,C.jade,7,EN)
    pair(x+22,y+70,r.j,r.e,18,C.pearl,C.mute,7,{x+18,y+66,x+w-18,y+109})
    local top=109
    rect(x+12,y+top,w-24,h-top-51,mix(C.panel,C.deep,.55))
    local capacity=X.layout.capacity(h-top-60,pitch)
    X.info_page_count=math.max(1,math.ceil(#lines/capacity))
    X.info_page=clamp(X.info_page or 1,1,X.info_page_count)
    local from=(X.info_page-1)*capacity+1
    local yy=y+top+4
    local split=x+23+label_w
    for i=from,math.min(#lines,from+capacity-1) do
        local line=lines[i]
        if line.label then
            if i>from then X.divider(x+20,yy,w-40) end
            txt(x+23,yy+pitch/2,line.label,12,C.jade,4,EN,{x+22,yy,stacked and x+w-21 or split-6,yy+pitch},false,true)
        end
        if line.text then txt(split,yy+pitch/2,line.text,size,C.pearl,4,EN,{split,yy,x+w-21,yy+pitch},false,true,nil,true) end
        yy=yy+pitch
    end
    local buttons={{'戻る','Back',back,false,'nav'}}
    if X.info_page>1 then buttons[#buttons+1]={'前へ','Previous',function() X.info_turn(-1) end,false,'nav'} end
    if X.info_page<X.info_page_count then buttons[#buttons+1]={'次へ','Next',function() X.info_turn(1) end,false,'primary'} end
    if X.info_page_count>1 then
        txt(x+w-20,y+h-48,string.format('%02d / %02d',X.info_page,X.info_page_count),10,C.mute,9,NUM)
    end
    if cat_index and not r.read_only then
        buttons[#buttons+1]={'設定を開く','Open setting',function()
            back()
            if mode~='settings' then set_mode('settings') end
            X.settings_category(cat_index,'rows')
            settings_row=row_index;rowpage(cat.rows);input_mode='keyboard';dirty=true
        end,false,'primary'}
    end
    X.role_soft(x+12,y+h-43,math.min(w-24,#buttons*145),buttons)
end

function X.resettable(cat)
    for _,r in ipairs(cat.rows) do if r.k or r.keybind then return true end end;return false
end
function X.request_category_reset()
    X.reset_all_pending=nil
    if not X.resettable(cats[category]) then toast(X.language_text('初期化できる設定なし','No adjustable settings in this category'));return end
    X.reset_category_index=category;set_mode('category-reset')
end
function X.reset_category(index)
    local cat=cats[index];if not cat then return false end
    if cat.e=="Keybinds" then return X.keybind_reset() end
    local entries={}
    for _,r in ipairs(cat.rows) do
        if r.k and r.default~=nil then
            local before=X.setting_value(r)
            if tostring(before)~=tostring(r.default) then entries[#entries+1]={row=r,before=before,after=r.default} end
        end
    end
    local ok,failed=X.setting_reset_group(entries)
    if failed~=nil then X.update_font_options() end
    return ok,failed
end
function X.resolve_family(names)
    local function norm(v) return v:lower():gsub('[%s%p]','') end
    for _,want in ipairs(names) do for _,have in ipairs(X.font_inventory) do if norm(want)==norm(have) then return have end end end
end
-- Resolve only when the inventory changes. Keep the actual choices visible
-- even when a machine has only some of a preset's preferred families.
local recipes={
    {'Original','original','original','original','original'},
    {'Emerald Studio','zen','din','plex','zen'},
    {'Compact Gothic','mplus','din','plex','mplus'},
    {'IPA Gothic','ipa','system','plex','ipa'},
    {'Windows','meiryo','system','system','meiryo'},
    {'Midnight Radio','system','din','mono','serif'},
    {'Studio Monitor','plex','mono','mono','plex'},
    {'Cinema','system','condensed','system','display'},
    {'Editorial','book','serif','mono','book'},
    {'Tokyo FM','gothic','din','mono','mincho'},
    {'High Legibility','clear','clear','clear','clear'},
    {'Terminal','mono','mono','mono','mono'}
}
local families={
    zen={'Zen Kaku Gothic New','Zen Kaku Gothic New Regular'},
    mplus={'M+ 1c','M PLUS 1c','M PLUS 1p','Mplus 1c'},
    ipa={'IPAexGothic','IPAex Gothic','IPAexゴシック'},
    din={'D-DIN','D DIN','DIN','Bahnschrift','DejaVu Sans Condensed'},
    plex={'IBM Plex Sans','IBM Plex Sans Condensed','Noto Sans','Calibri'},
    system={'Segoe UI','Noto Sans','DejaVu Sans','Arial'},
    meiryo={'Meiryo UI','Meiryo','Yu Gothic UI','Noto Sans CJK JP'},
    mono={'Cascadia Mono','Consolas','JetBrains Mono','DejaVu Sans Mono','Liberation Mono'},
    serif={'Georgia','Liberation Serif','DejaVu Serif','Times New Roman'},
    book={'Constantia','Cambria','Noto Serif','Liberation Serif'},
    display={'Palatino Linotype','Book Antiqua','Georgia','DejaVu Serif'},
    condensed={'Bahnschrift','Arial Narrow','DejaVu Sans Condensed','D-DIN'},
    gothic={'Yu Gothic UI','Yu Gothic','Noto Sans CJK JP','Meiryo','Zen Kaku Gothic New'},
    mincho={'Yu Mincho','MS Mincho','Noto Serif CJK JP','IPAexMincho','Georgia'},
    clear={'Verdana','Atkinson Hyperlegible','DejaVu Sans','Tahoma'}
}
local function presets()
    local resolved={original='Original'}
    for key,names in pairs(families) do resolved[key]=X.resolve_family(names) end
    local rows={}
    for _,recipe in ipairs(recipes) do
        local values,missing={},0
        for i,key in ipairs(X.font_roles) do
            local family=resolved[recipe[i+1]]
            if not family then missing=missing+1 end
            values[key]=family or 'Original'
        end
        if missing<4 then rows[#rows+1]={name=recipe[1],values=values,missing=missing} end
    end
    return rows
end
local fonts
local function words(en,jp,pt)
    if prefs.language=='Português' then return pt end
    return X.language_text(jp,en)
end
local function specimen(name,i)
    if name=='Original' then name=({EN,'Segoe UI',NUM,JP})[i] end
    return 'KAIRO_SPECIMEN:'..name
end
local function font_list()
    local role=fonts.role
    local key=X.font_roles[role]
    local source=key and X.setting_specs[key].values or X.font_inventory
    if fonts.source==source then return fonts.list end
    fonts.source=source
    local list={}
    local query=fonts.query:lower()
    local current=1
    if key then
        for _,name in ipairs(source) do
            if name:lower():find(query,1,true) then
                local active=name==prefs[key]
                list[#list+1]={name=name,values={[key]=name},active=active}
                if active then current=#list end
            end
        end
        if fonts.custom then list={{name=fonts.custom,values={[key]=fonts.custom}}} end
    else
        list=presets()
        for i,row in ipairs(list) do
            row.active=true
            for k,value in pairs(row.values) do if prefs[k]~=value then row.active=false;break end end
            if row.active then current=i end
        end
    end
    fonts.index=current
    for i,row in ipairs(list) do if row.name==fonts.selected[role] then fonts.index=i;break end end
    fonts.first=math.max(1,fonts.index-3)
    fonts.list=list
    return list
end
local function filter(query,custom)
    fonts.query,fonts.custom,fonts.source=query,custom,nil
    fonts.selected[fonts.role]=nil
    dirty=true
end
local function font_role(i)
    X.settings_search_finish()
    fonts.role,fonts.source,fonts.query,fonts.custom=i,nil,'',nil
    dirty=true
end
function X.open_fonts(role)
    X.settings_search_finish()
    X.scan_fonts(false)
    X.update_font_options()
    fonts={selected={},field={},count=8}
    font_role(role)
    set_mode('font-preview')
end
local function pick(index)
    local list=font_list()
    if #list==0 then return end
    fonts.index=clamp(index,1,#list)
    fonts.selected[fonts.role]=list[fonts.index].name
    dirty=true
end
function X.font_move(step,scroll)
    local list=font_list()
    if scroll then
        fonts.first=clamp(fonts.first+step,1,math.max(1,#list-fonts.count+1))
    else
        pick(fonts.index+step)
        fonts.first=clamp(fonts.first,math.max(1,fonts.index-fonts.count+1),fonts.index)
    end
    dirty=true
end
function X.font_page(dir)
    X.font_move(dir*fonts.count)
end
function X.font_direction(dir)
    if dir=='left' or dir=='right' then
        font_role((fonts.role-1+(dir=='left' and -1 or 1))%5+1)
    else X.font_move(dir=='up' and -1 or 1) end
end
function X.apply_font()
    local row=font_list()[fonts.index]
    if not row then return end
    X.settings_search_finish()
    if X.apply_font_group(row.values) then back() end
end
function X.font_search()
    if not fonts or not X.font_roles[fonts.role] or X.inline_setting then return end
    local previous=fonts.query
    X.inline_begin(fonts.field,previous,function(q) if q~=fonts.query then filter(q) end end,
        100,filter,words('Search fonts','書体を検索','Buscar fontes'),function() filter(previous) end)
end
local function custom_font()
    X.settings_search_finish()
    X.text_input(X.language_text('書体名を入力','Enter font family'),fonts.query,function(text)
        if not X.valid_font(text) then toast('Invalid font family');return end
        filter(text,text)
    end)
end
local function preview(row,x,y,w,h)
    local group=fonts.role==5
    local clip={x+10,y,x+w-10,y+h}
    local function line(px,py,value,size,color,face,align)
        X.label(px,py,value,size,color,align or 4,face or EN,clip,false,true)
    end
    grad(x,y,w,h,C.panel,C.deep,32)
    if not row then
        line(x+w/2,y+h/2,words('No matching fonts','一致する書体なし','Nenhuma fonte encontrada'),16,C.mute,EN,5)
        return
    end
    local head=math.min(57,h*.19)
    X.row_surface(x,y,w,head,C.chrome,C.panel,20)
    line(x+16,y+head/2,row.name,19,C.pearl)
    local bottom=math.min(38,h*.14)
    if group then
        local pitch=(h-head-bottom)/4
        local samples={'Library   /   Music','01:24:38','FLAC   24-bit   48 kHz','Tokyo Nights   /   東京の夜'}
        for i,key in ipairs(X.font_roles) do
            local spec=X.setting_specs[key]
            local top=y+head+(i-1)*pitch
            local name=row.values[key]
            if i%2==0 then rect(x,top,w,pitch,C.black,'DE') end
            line(x+16,top+pitch*.24,X.language_text(spec.j,spec.e)..'   ·   '..name,11,C.jade)
            line(x+16,top+pitch*.66,samples[i],math.min(i==2 and 27 or 21,pitch*.43),C.pearl,specimen(name,i))
        end
    else
        local face=specimen(row.name,fonts.role)
        local sample=({'Aa','01:24:38','44.1 kHz','Tokyo Nights'})[fonts.role]
        local mid=x+w/2
        line(mid,y+h*.39,sample,math.min(64,h*.22),C.lcd,face,5)
        line(mid,y+h*.60,'The quick brown fox jumps over the lazy dog',18,C.pearl,face,5)
        line(mid,y+h*.73,'東京の夜  /  0123456789  /  FLAC 24-bit',16,C.pearl,face,5)
    end
    local status
    if row.active then status=words('Select a different font to preview','別の書体を選択してプレビュー','Selecione outra fonte para visualizar')
    elseif group and row.missing>0 then status=words('Using Original for missing fonts','不足した書体は標準を使用','Usando Original para fontes ausentes')..'  ·  '..row.missing
    elseif group then status=words('Applies to all four fonts','4 種類の書体に適用','Aplica às quatro fontes')
    else status=words('Current','現在','Atual')..'   ·   '..prefs[X.font_roles[fonts.role]] end
    line(x+16,y+h-bottom/2,status,12,C.jade)
end
function X.draw_font_preview()
    if not fonts then fonts={selected={},field={},count=8};font_role(1) end
    local w,h=X.layout.dialog(890,500,794)
    local x,y=frame(w,h,'書体','FONTS')
    local group=fonts.role==5
    local list=font_list()
    local left,top,width=x+12,y+92,w-24
    local narrow=w<620
    local tabs={words('Interface','操作','Interface'),words('Timer','時間','Tempo'),words('Technical','技術情報','Dados'),words('Media title','作品名','Títulos'),words('Presets','プリセット','Predefinições')}
    for i,title in ipairs(tabs) do
        local bx,bw=X.layout.cell(left,width,5,3,i-1)
        local id='font-role'..i
        local ink,sink=X.tab_face(id,bx,y+52,bw,31,i==fonts.role,hover_id==id)
        X.label(bx+bw/2,y+67+sink,title,13,ink,5,EN,{bx+3,y+52,bx+bw-3,y+83},false,true)
        hit(id,bx,y+52,bw,31,function() font_role(i) end)
    end
    local room=h-146
    local lw=narrow and width or math.floor(width*.40)
    local lh=narrow and math.floor(room*.47) or room
    local sx,sy=narrow and left or left+lw+12,narrow and top+lh+8 or top
    local sw,sh=left+width-sx,top+room-sy
    local count=math.max(1,math.floor((lh-38)/(group and 42 or 34)))
    if fonts.count~=count then fonts.first=math.max(1,fonts.index-math.floor(count/2));fonts.count=count end
    fonts.first=clamp(fonts.first,1,math.max(1,#list-count+1))
    local pitch=(lh-38)/count
    rect(left,top,lw,lh,C.deep)
    if group then
        X.label(left+12,top+16,words('Font combinations','書体の組み合わせ','Combinações de fontes'),13,C.jade,4,EN,{left,top,left+lw-60,top+34},false,true)
        txt(left+lw-12,top+16,#list,12,C.mute,6,NUM)
    else
        local hint=words('Search fonts','書体を検索','Buscar fontes')
        local field=lw-44
        X.row_surface(left+2,top+2,lw-4,30,C.deep,C.panel,14)
        if not X.inline_field(fonts.field,left+4,top+2,field,30,true) then
            X.label(left+12,top+17,fonts.query=='' and hint or fonts.query,13,fonts.query=='' and C.mute or C.pearl,4,EN,{left+6,top,left+field,top+34},false,true)
        end
        hit('font-search',left,top,field+4,34,function(px)
            if X.inline_setting and X.inline_setting.geometry then X.text_field_click(X.inline_setting.geometry,px) else X.font_search() end
        end)
        if fonts.query~='' then
            txt(left+lw-18,top+17,'×',17,C.pearl,5,EN)
            hit('font-clear',left+field+4,top,40,34,function() X.settings_search_finish();filter('') end)
        else txt(left+lw-12,top+17,tostring(#list),11,C.mute,6,NUM) end
    end
    for i=fonts.first,math.min(#list,fonts.first+count-1) do
        local by=top+36+(i-fonts.first)*pitch
        local id='font-item'..i
        local row=list[i]
        X.nav_face(left+3,by,lw-13,pitch-2,i==fonts.index,hover_id==id and 1 or 0)
        local face=specimen(row.values.font_ui or row.name,1)
        X.label(left+24,by+pitch/2,'Aa',17,C.jade,5,face,{left+5,by,left+44,by+pitch},false,true)
        X.label(left+48,by+pitch/2,row.name,14,C.pearl,4,EN,{left+47,by,left+lw-18,by+pitch},false,true)
        hit(id,left+3,by,lw-13,pitch,function() X.settings_search_finish();pick(i) end)
    end
    X.scrollbar('scroll-fonts',left,left+lw-7,top+36,lh-36,#list,count,fonts.first-1,function(pos)
        fonts.first=pos+1;dirty=true
    end)
    local row=list[fonts.index]
    preview(row,sx,sy,sw,sh)
    local actions={{'戻る','Back',function() X.settings_search_finish();back() end}}
    if not group then actions[#actions+1]={'書体名を入力','Enter font family',custom_font} end
    actions[#actions+1]={'再読込','Refresh',function() X.settings_search_finish();X.scan_fonts(true);fonts.source=nil;dirty=true end}
    -- Reserve the same space for Apply while browsing, including empty results.
    local right,rw=X.layout.cell(x+8,w-16,#actions+1,6,#actions)
    X.role_soft(x+8,y+h-43,right-x-14,actions,36)
    if row and not row.active then
        button('font-apply',right,y+h-43,rw,36,'適用','Apply',X.apply_font,false,nil,1,nil,.32)
    else
        local status=row and words('In use','使用中','Em uso') or words('No results','該当なし','Sem resultados')
        X.label(right+rw/2,y+h-25,status,13,C.mute,5,EN,{right,y+h-43,right+rw,y+h-7},false,true)
    end
end

local function lp_spec() return (X.setting_detail and X.setting_detail.language_priority) and X.setting_detail or X.setting_specs.slang end
local function lp_label(j,e) return X.language_text(j,e) end
local function lp_codes() return X.language_priority_parse(X.setting_value(lp_spec())) or {} end
local function lp_name(code)
    if code=='jpn' then return lp_label('日本語','Japanese') elseif code=='eng' then return lp_label('英語','English') elseif code=='por' then return lp_label('ポルトガル語','Portuguese') end
    return code
end
local function lp_save(a) return X.setting_choose(lp_spec(),table.concat(a,',')) end
local function lp_update(code,delta)
    local codes=lp_codes()
    for i,k in ipairs(codes) do
        if k==code then
            local target=i+delta
            if delta==0 then
                if #codes==1 then return end
                table.remove(codes,i);target=math.min(i,#codes)
            elseif codes[target] then codes[i],codes[target]=codes[target],codes[i]
            else return end
            if lp_save(codes) then sel=target;X.priority_action=nil;dirty=true end
            return
        end
    end
end
function X.language_priority_rows()
    local a,rows,seen=lp_codes(),{},{}
    for i,code in ipairs(a) do
        local k=code;seen[k]=true
        rows[i]={title=lp_name(k),value=k,fn=function()
            if X.priority_action then lp_update(k,X.priority_action)
            else X.priority_action=i>1 and -1 or #a>1 and 1 or nil
                if not X.priority_action then X.language_priority_begin() end
                dirty=true
            end
        end}
    end
    for _,code in ipairs({'jpn','eng','por'}) do if not seen[code] and #a<32 then
        local k=code;rows[#rows+1]={title=lp_name(k),add=k,fn=function()
            local b=lp_codes();b[#b+1]=k
            if lp_save(b) then sel=#b;X.priority_action=nil;dirty=true end
        end}
    end end
    rows[#rows+1]={fn=X.language_priority_begin}
    rows[#rows+1]={fn=function()
        if X.setting_apply(lp_spec(),lp_spec().default) then sel=1;offset=0;X.priority_action=nil;dirty=true end
    end}
    return rows,#a
end
function X.language_priority_move(dir)
    local rows,n=X.language_priority_rows()
    if dir=='up' or dir=='down' then
        sel=clamp(sel+(dir=='up' and -1 or 1),1,#rows);X.priority_action=nil
        if sel<=#rows-2 then X.scroll_selection(#rows-2,X.list_capacity()) end
    elseif sel<=n and n>1 then
        local actions={}
        if sel>1 then actions[#actions+1]=-1 end
        if sel<n then actions[#actions+1]=1 end
        actions[#actions+1]=0
        local next_index=1
        for j,v in ipairs(actions) do if v==X.priority_action then next_index=(j-1+(dir=='left' and -1 or 1))%#actions+1 end end
        X.priority_action=actions[next_index]
    end
    dirty=true
end
function X.draw_language_priority()
    local rows,n=X.language_priority_rows()
    local total=#rows-2
    local audio=lp_spec().k=='alang'
    local pitch=42
    local w,h=X.layout.dialog(590,144+pitch*math.min(total,8))
    local x,y=frame(w,h,audio and '音声の言語優先順位' or '字幕の言語優先順位',audio and 'AUDIO LANGUAGE PRIORITY' or 'SUBTITLE LANGUAGE PRIORITY')
    local left,top,width=x+15,y+83,w-30
    local count=math.min(total,math.max(1,math.floor((h-144)/pitch)))
    offset=clamp(offset,0,total-count);sel=clamp(sel,1,#rows)
    X.list_geometry={mode=mode,count=count,x=left,y=top,w=width,h=count*pitch}
    local hint=lp_label('上から順に優先','Languages are tried from top to bottom')
    if n==0 then hint=lp_label('自動','Auto') end
    X.label(left+4,y+64,hint,13,C.mute,4,EN,{left,y+49,left+width,y+80},false,true)
    local function nav(id,bx,mid,bw,text,fn,selected,arrow)
        local a=tween(id,(selected or hover_id==id) and 1 or 0)
        if a>0 then
            grad(bx+1,mid-11,bw-2,22,mix(C.panel,C.chrome,a*.6),mix(C.deep,C.chrome,a*.28),6)
        end
        if arrow then X.choice_arrow(bx+bw/2,mid,mix(C.jade,C.pearl,a),arrow<0)
        else
            if text then
                X.label(bx+bw/2,mid,text,13,mix(C.jade,C.pearl,a),5,EN,{bx+2,mid-12,bx+bw-2,mid+12},false,true)
            else
                local ink=mix(C.pearl,C.amber,a)
                local icon_y=mid+(X.press_feedback(id)>.35 and 1 or 0)
                if not X.ui_icon('trash',bx+bw/2,icon_y,16,false,ink) then
                    X.vector_glyph('trash',bx+bw/2,icon_y,16,ink)
                end
            end
        end
        hit(id,bx,mid-12,bw,24,fn)
    end
    -- One inset well around the list, with a shared lip between rows.
    local body_h=count*pitch-2
    local trim=mix(C.deep,C.black,.55)
    local light=mix(C.panel,C.chrome,.54)
    rect(left-1,top-1,width+2,body_h+3,light)
    rect(left-1,top-1,width+2,body_h+2,trim)
    for j=1,count do
        local i=offset+j;local r=rows[i]
        local by=top+(j-1)*pitch;local mid=by+20
        local focus=input_mode=='keyboard' and sel==i
        local selected=focus or hover_id=='lp-row'..i
        local right=left+width-9
        local action_w=r.add and math.min(82,width*.22) or 30
        local edge=right-action_w
        local face=mix(C.panel,C.chrome,selected and .54 or .20)
        X.row_surface(left,by,width,pitch-2,face,C.deep,10)
        txt(left+17,mid,r.add and '+' or string.format('%02d',i),13,C.jade,5,NUM)
        local stop=r.add and edge-6 or edge-76
        local code=r.value or r.add
        if stop-left>168 and r.title~=code then
            X.label(stop,mid,code,12,C.mute,6,EN,{stop-60,by,stop,by+40},false,true)
            stop=stop-64
        end
        X.label(left+36,mid,r.title,15,C.pearl,4,EN,{left+34,by,stop,by+40},false,true)
        if r.add then
            nav('lp-add'..i,edge,mid,action_w,lp_label('追加','Add'),r.fn,focus)
        else
            local function action(d,bx)
                nav('lp-'..d..'-'..i,bx,mid,d==0 and action_w or 29,nil,function() lp_update(code,d) end,focus and X.priority_action==d,d~=0 and d)
            end
            if n>1 then
                rect(edge-69,mid-13,62,26,C.black)
                grad(edge-68,mid-12,60,24,C.deep,mix(C.panel,C.chrome,.15),8)
                rect(edge-39,mid-8,1,16,C.line)
                if i>1 then action(-1,edge-68) else X.choice_arrow(edge-54,mid,C.line,true) end
                if i<n then action(1,edge-38) else X.choice_arrow(edge-24,mid,C.line,false) end
            end
            if n>1 then action(0,edge) end
        end
        hit('lp-row'..i,left,by,width,40,function()
            sel=i;X.priority_action=nil;dirty=true
            if r.add then r.fn() end
        end,i)
    end
    X.scrollbar('scroll-language',left,left+width+3,top,count*pitch,total,count,offset,function(v) offset=v;sel=clamp(sel,v+1,v+count);X.priority_action=nil end)
    X.role_soft(x+12,y+h-46,w-24,{{'戻る','Back',back},{'言語コードを編集','Edit language codes',rows[total+1].fn,sel==total+1},{'初期値に戻す','Restore defaults',rows[total+2].fn,sel==total+2}})
end
function X.language_priority_begin()
    X.language_priority_entry={row={ime=false},text=table.concat(lp_codes(),', ')};set_mode('language-priority-input');X.language_priority_focus()
end
function X.language_priority_focus()
    local e=X.language_priority_entry;if not e then return end
    X.inline_begin(e.row,e.text,function(v) X.language_priority_submit(v) end,512)
end
function X.language_priority_submit(v)
    local e=X.language_priority_entry;if not e then return end
    e.text=v or (X.inline_setting and X.inline_setting.text) or e.text
    X.settings_search_finish()
    local a=X.language_priority_parse(e.text)
    if not a then toast(lp_label('有効な言語コードを入力してください','Enter valid comma-separated language codes'));X.language_priority_focus();return end
    if lp_save(a) then X.language_priority_entry=nil;back() else X.language_priority_focus() end
end
function X.draw_language_priority_input()
    local e=X.language_priority_entry;if not e then return end
    local w,h=X.layout.dialog(780,252);local x,y=frame(w,h,'言語コードを編集','EDIT LANGUAGE CODES')
    local bx,by,bw,bh=x+20,y+83,w-40,36
    txt(bx,y+58,lp_label('優先順にカンマ区切りで入力','Enter codes in priority order, separated by commas'),14,C.mute,7,EN)
    if not X.inline_field(e.row,bx,by,bw,bh) then rect(bx,by,bw,bh,C.deep);txt(bx+6,by+bh/2,e.text,X.text_field_size(bh),C.pearl,4,EN,{bx+4,by,bx+bw-4,by+bh},false,true) end
    hit('language-priority-input',bx,by,bw,bh,function(px) if X.inline_setting then X.text_field_click(X.inline_setting.geometry,px) else X.language_priority_focus() end end)
    txt(bx,by+bh+10,lp_label('例：eng, jpn, fra','Example: eng, jpn, fra'),12,C.mute,7,EN)
    soft(x+8,y+h-43,w-16,{{'取消','Cancel',back},{'適用','Apply',function() X.language_priority_submit() end}})
end

function X.request_all_reset()
    X.reset_all_pending=true
    set_mode('category-reset')
end
local function reset_all()
    local changed,seen,ui_values,options,volatile={},{},{},{},{}
    local failed=0
    local profile_before,processing_before,owned_before,ab_before,profile_name
    -- Clear the profile before resetting its native options. Keep the old
    -- profile and shader chain available if the preference write is rejected.
    if prefs.av_profile~='Original' or X.ab_saved then
        profile_before=X.processing_snapshot()
        processing_before,owned_before,ab_before,profile_name=X.processing_base,X.processing_owned,X.ab_saved,prefs.av_profile
        if not X.profile('Original',true) then failed=failed+1 end
        ui_values.av_profile=prefs.av_profile
        prefs.av_profile=profile_name
    end
    local previous_shaders=prefs.kairo_shaders
    for _,cat in ipairs(cats) do
        for _,r in ipairs(cat.rows) do
            local id=r.k and (r.ui and 'ui:' or 'mp:')..r.k
            if id and not seen[id] and r.default~=nil then
                seen[id]=true
                local values=r.ui and ui_values or r.persist and options or volatile
                values[r.k]=r.default
                if r.ui and prefs[r.k]~=r.default then changed[r.k]=true end
            end
        end
    end
    options['audio-device']='auto'
    ui_values.kairo_shaders={}
    ui_values.eq_enabled=release_ui_defaults.eq_enabled
    ui_values.eq_preset=release_ui_defaults.eq_preset
    for _,freq in ipairs(X.eq_freqs) do ui_values['eq_'..freq]=0 end
    ui_values.screenshot_dir=release_ui_defaults.screenshot_dir
    ui_values.record_dir=release_ui_defaults.record_dir
    ui_values.media_server_download_dir=release_ui_defaults.media_server_download_dir
    local saved,unavailable=X.commit_preference_values(ui_values,options,volatile,true)
    if not saved then
        if profile_before then
            if not X.processing_restore(profile_before) then mp.msg.warn('Could not restore processing after reset') end
            X.processing_base,X.processing_owned,X.ab_saved=processing_before,owned_before,ab_before
        end
        return failed+unavailable,false
    end
    failed=failed+unavailable
    X.apply_shader_choices(previous_shaders)
    -- Later A/B and Original returns should use the newly restored settings.
    X.processing_base=nil
    for _,key in ipairs(X.profile_keys) do X.profile_original[key]=gp(key) end
    X.apply_eq()
    for key in pairs(changed) do
        if key~='cache_limit_mb' and key~='cache_max_days' then X.feature_changed(key) end
    end
    if changed.history and prefs.history=='no' then current=nil end
    local ok=X.keybind_reset()
    if not ok then failed=failed+1 end
    X.setting_undo_stack={};X.setting_redo_stack={}
    X.search_index_reset();X.update_font_options();X.invalidate()
    return failed,true
end
function X.category_reset_rows()
    if X.reset_all_pending then
        return {
            {title=X.language_text('取消','Cancel'),sub=X.language_text('設定を保持','Keep your settings'),fn=back},
            {title=X.language_text('全設定初期化','Restore all defaults'),sub=X.language_text('設定とキー割当を初期化。メディアと履歴は保持。','Reset settings and shortcuts; preserve media, library, history and account data.'),fn=function()
                local failed,saved=reset_all()
                if not saved then return end
                back()
                toast(failed==0 and 'Settings restored to defaults' or 'Some properties could not be restored')
            end}
        }
    end
    local index=X.reset_category_index;local cat=cats[index];if not cat then return {} end
    return {
        {title=X.language_text('取消','Cancel'),sub=X.language_text(cat.j,cat.e),fn=back},
        {title=X.language_text('初期化する','Restore category defaults'),sub=X.language_text('現在のカテゴリの設定のみ初期化します。','Reset only settings listed in '..cat.e..'. Shared options also change wherever shown.'),fn=function() local ok,failed=X.reset_category(index);if failed==nil and not ok and cat.e~='Keybinds' then return end;back();toast(ok and X.language_text('初期値に戻しました','Category defaults restored') or X.language_text('一部の設定は変更できませんでした','Some properties could not be reset')) end}
    }
end
