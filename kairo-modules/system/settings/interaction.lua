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
    if r.language_priority then X.setting_detail=r;set_mode('language-priority');return end
    if X.setting_kind(r)=='boolean' then X.setting_choose(r,X.setting_value(r)=='yes' and 'no' or 'yes');return end
    if r.font then X.scan_fonts(false);X.update_font_options() end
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
function X.info_circle(id,x,y,fn)
    local active=hover_id==id
    if not X.ui_icon('info',x,y,16,active,active and C.pearl or C.mute) then txt(x,y,'ⓘ',16,active and C.pearl or C.mute,5,EN) end
    hit(id,x-12,y-12,24,24,fn)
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
    local size=12
    local pitch=math.ceil(size*scale+4)
    local label_w=math.min(154,math.floor(w*.30))
    local lines={}
    for _,section in ipairs(X.info_sections(r)) do
        for i,line in ipairs(X.wrap_readable(section.text,w-label_w-53,size,EN,false)) do
            lines[#lines+1]={label=i==1 and section.label or nil,text=line}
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
    txt(x+22,y+53,cat and X.language_text(cat.j,cat.e) or '',10,C.jade,7,EN)
    pair(x+22,y+70,r.j,r.e,18,C.pearl,C.mute,7,{x+18,y+66,x+w-18,y+109})
    local top=109
    bevel(x+12,y+top,w-24,h-top-51,mix(C.panel,C.deep,.28),C.deep,1)
    local capacity=X.layout.capacity(h-top-60,pitch)
    X.info_page_count=math.max(1,math.ceil(#lines/capacity))
    X.info_page=clamp(X.info_page or 1,1,X.info_page_count)
    local from=(X.info_page-1)*capacity+1
    local yy=y+top+4
    local split=x+23+label_w
    for i=from,math.min(#lines,from+capacity-1) do
        local line=lines[i]
        if line.label then
            rect(x+20,yy,w-40,1,C.line)
            txt(x+23,yy+pitch/2,line.label,10,C.jade,4,EN,{x+22,yy,split-6,yy+pitch},false,true)
        end
        txt(split,yy+pitch/2,line.text,size,C.pearl,4,EN,{split,yy,x+w-21,yy+pitch},false,true,nil,true)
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
function X.font_preset_rows()
    local rows={}
    local zen={'Zen Kaku Gothic New','Zen Kaku Gothic New Regular'}
    local mplus={'M+ 1c','M+ 1c regular','M PLUS 1c','Mplus 1c'}
    local ipa={'IPAexGothic','IPAex Gothic','IPAexゴシック'}
    local din={'D-DIN','D DIN','DIN'}
    local plex={'IBM Plex Sans','IBM Plex Sans Condensed','IBM Plex Sans Condensed Regular'}
    local segoe={'Segoe UI'};local meiryo={'Meiryo UI','Meiryo'}
    local presets={
        {'Original',{}, {}, {}, {}},
        {'Emerald Studio',zen,din,plex,zen},
        {'Compact Gothic',mplus,din,plex,mplus},
        {'IPA Gothic',ipa,segoe,plex,ipa},
        {'Windows',meiryo,segoe,segoe,meiryo}
    }
    for i,p in ipairs(presets) do
        local chosen,actual={},{};local missing=0
        for n,key in ipairs(X.font_roles) do
            local family=X.resolve_family(p[n+1]);if not family and i~=1 then missing=missing+1 end
            chosen[key]=family or 'Original';actual[n]=chosen[key]
        end
        local label=p[1];local description='UI: '..actual[1]..'  |  Timer: '..actual[2]..'  |  Tech: '..actual[3]..'  |  Media: '..actual[4]
        if missing>0 then description=description..'  |  '..missing..' original fallback' end
        rows[#rows+1]={title=label,sub=description,font_sample=chosen.font_ui~='Original' and chosen.font_ui or nil,fn=function()
            chosen.font_weight='Original'
            if not X.commit_preference_values(chosen) then return end
            X.update_font_options();X.invalidate();back()
        end}
    end
    return rows
end
function X.draw_font_preview()
    local w,h=X.layout.dialog(660,440);local x,y=frame(w,h,'書体見本','TYPE SPECIMEN')
    X.font_preview(x+12,y+52,w-24,h-103)
    soft(x+8,y+h-43,w-16,{{'戻る','Back',back}})
end

local function lp_spec() return (X.setting_detail and X.setting_detail.language_priority) and X.setting_detail or X.setting_specs.slang end
local function lp_label(j,e) return X.language_text(j,e) end
local function lp_codes() return X.language_priority_parse(X.setting_value(lp_spec())) or {'jpn','eng'} end
local function lp_name(code)
    if code=='jpn' then return lp_label('日本語','Japanese') elseif code=='eng' then return lp_label('英語','English') elseif code=='por' then return lp_label('ポルトガル語','Portuguese') end
    return code
end
local function lp_save(a) return X.setting_choose(lp_spec(),table.concat(a,',')) end
function X.language_priority_rows()
    local a,rows,seen=lp_codes(),{},{}
    for i,code in ipairs(a) do
        local k=code;seen[k]=true
        rows[#rows+1]={title=lp_name(k),sub=lp_label('選択して順序変更・削除','Select to reorder or remove'),value=k,fn=function() X.language_priority_code=k;set_mode('language-priority-item') end}
    end
    for _,code in ipairs({'jpn','eng','por'}) do if not seen[code] then
        local k=code;rows[#rows+1]={title=lp_label('追加','Add')..': '..lp_name(k),value='+',fn=function() local b=lp_codes();b[#b+1]=k;lp_save(b) end}
    end end
    rows[#rows+1]={title=lp_label('言語コードを編集','Edit language codes'),sub=lp_label('カンマ区切りで任意の言語を追加・並べ替え','Add or reorder any language using comma-separated codes'),value='>',fn=function() X.language_priority_begin() end}
    rows[#rows+1]={title=lp_label('初期値に戻す','Restore defaults'),sub='jpn, eng',fn=function() lp_save({'jpn','eng'}) end}
    return rows
end
function X.language_priority_item_rows()
    local a=lp_codes();local i
    for n,k in ipairs(a) do if k==X.language_priority_code then i=n;break end end
    if not i then return {} end
    local rows={}
    local function reorder(delta)
        local j=i+delta;if j<1 or j>#a then return end
        a[i],a[j]=a[j],a[i];if lp_save(a) then back() end
    end
    if i>1 then rows[#rows+1]={title=lp_label('優先順位を上げる','Move up'),fn=function() reorder(-1) end} end
    if i<#a then rows[#rows+1]={title=lp_label('優先順位を下げる','Move down'),fn=function() reorder(1) end} end
    if #a>1 then rows[#rows+1]={title=lp_label('削除','Remove'),sub=lp_name(a[i]),fn=function() table.remove(a,i);if lp_save(a) then back() end end} end
    return rows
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
