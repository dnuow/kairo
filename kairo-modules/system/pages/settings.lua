function X.open_settings(name)
    set_mode('settings');for i,c in ipairs(cats) do if c.e==name then X.settings_category(i,'rows');break end end;dirty=true
end
function rowpage(rows)
    local count=X.settings_capacity()
    if settings_row<=offset then offset=settings_row-1 elseif settings_row>offset+count then offset=settings_row-count end
    offset=clamp(offset,0,math.max(0,#rows-count));X.settings_store()
end

function X.clipboard_write(value,done)
    if value=='' then return end
    done=done or function(ok) if not ok then toast('Clipboard unavailable') end end
    local ok,result=pcall(mp.set_property_native,'clipboard/text',value)
    if ok and result then done(true)
    elseif package.config:sub(1,1)=='\\' then
        X.ps('Set-Clipboard -Value '..X.psquote(value),done)
    else
        mp.command_native_async({name='subprocess',args={'sh','-c',
            'if command -v wl-copy >/dev/null 2>&1; then printf "%s" "$1" | wl-copy; elif command -v xclip >/dev/null 2>&1; then printf "%s" "$1" | xclip -selection clipboard; else exit 1; fi','_',value},
            playback_only=false},function(ok2,res) done(ok2 and res and res.status==0) end)
    end
end
function X.clipboard_read(done)
    local text=gp('clipboard/text',nil)
    if text~=nil then done(text);return end
    if package.config:sub(1,1)=='\\' then
        X.ps('Get-Clipboard -Raw',function(ok,value) done(ok and value or '') end)
    else
        mp.command_native_async({name='subprocess',args={'sh','-c','if command -v wl-paste >/dev/null 2>&1; then wl-paste -n; elif command -v xclip >/dev/null 2>&1; then xclip -o -selection clipboard; elif command -v xsel >/dev/null 2>&1; then xsel --clipboard --output; elif command -v pbpaste >/dev/null 2>&1; then pbpaste; else exit 1; fi'},playback_only=false,capture_stdout=true},function(ok,res)
            done(ok and res and res.status==0 and res.stdout or '')
        end)
    end
end

local search_keys={}
local restore_ime
function X.settings_search_finish()
    if not X.settings_search_edit then return end
    if mode=='online-input' and X.url_entry and X.inline_setting then X.url_entry.text=X.inline_setting.text end
    X.settings_search_edit=false;X.inline_setting=nil;X.settings_clear_text=nil;X.search_geometry=nil
    for _,id in ipairs(search_keys) do mp.remove_key_binding(id) end
    if X.reset_ime_position then X.reset_ime_position() end
    X.text_ime_active=nil
    if restore_ime~=nil then
        mp.set_property_native('input-ime',restore_ime)
        restore_ime=nil
    end
    search_keys={};dirty=true
end
function X.settings_search_update(text,cursor)
    text=tostring(text or ''):gsub('[%c]','');if #text>240 then return end;X.settings_query=text
    X.settings_last_query=X.settings_query
    X.settings_search_cursor=cursor or #text;X.settings_search_anchor=nil;X.search_geometry=nil
    if text:match('^%s*$') and X.settings_search_origin then
        sel=X.settings_search_origin.row;offset=X.settings_search_origin.offset
    else sel=1;offset=0 end
    dirty=true;X.wake()
end
function X.settings_search_focus(inline)
    if X.settings_search_edit or X.editing or X.dialog then return end
    X.settings_search_session=(X.settings_search_session or 0)+1;X.settings_search_edit=true;X.settings_search_cursor=#(X.settings_query or "");X.settings_search_anchor=nil;X.inline_setting=inline;dirty=true;X.wake()
    -- Keep credentials and structured controls out of the composition window.
    local row=inline and inline.row
    X.text_ime_active=not (inline and inline.secure or row and (row.step or row.keybind or row.ime==false))
    if mp.get_property_native and mp.set_property_native then
        local previous=mp.get_property_native('input-ime')
        if type(previous)=='boolean' and previous~=X.text_ime_active
            and mp.set_property_native('input-ime',X.text_ime_active) then restore_ime=previous end
    end
    local function bind(key,id,fn,flags)
        id='settings-search-'..id;search_keys[#search_keys+1]=id
        local function invoke(...) X.wake();return fn(...) end
        local opts=flags or {repeatable=true}
        mp.add_forced_key_binding(key,id,invoke,opts)
        -- Windows mpv can report a capital Unicode key with Caps Lock on.
        -- Keep both variants scoped to this edit session, including cleanup.
        if key:match('^Ctrl%+[acvxy]$') then
            local upper=id..'-upper'
            search_keys[#search_keys+1]=upper
            mp.add_forced_key_binding('Ctrl+'..key:sub(-1):upper(),upper,invoke,opts)
        end
    end
    local function prev(q,i)
        if i<=0 then return 0 end
        repeat i=i-1 until i==0 or (q:byte(i+1) or 0)<128 or (q:byte(i+1) or 0)>=192
        return i
    end
    local function nextchar(q,i)
        if i>=#q then return #q end
        repeat i=i+1 until i==#q or (q:byte(i+1) or 0)<128 or (q:byte(i+1) or 0)>=192
        return i
    end
    local function range()
        local q=inline and inline.text or (X.settings_query or '');local c=X.settings_search_cursor or #q;local a=X.settings_search_anchor or c
        return q,math.min(a,c),math.max(a,c),c
    end
    local undo,redo={},{}
    local secure=inline and inline.secure
    local function snapshot() local q=inline and inline.text or X.settings_query or '';return {q=q,c=X.settings_search_cursor or #q,a=X.settings_search_anchor} end
    local function restore(v)
        if inline then
            inline.text=v.q;X.settings_search_cursor=v.c
            if inline.on_change then inline.on_change(v.q) end
        else X.settings_search_update(v.q,v.c) end
        X.settings_search_anchor=v.a;dirty=true;X.wake()
    end
    local function history_step(is_redo)
        local from,to=is_redo and redo or undo,is_redo and undo or redo
        if #from==0 then return end;to[#to+1]=snapshot();restore(table.remove(from))
    end
    bind('Ctrl+z','undo',function() history_step(false) end)
    bind('Ctrl+y','redo',function() history_step(true) end)
    bind('Ctrl+Shift+z','redo-alt',function() history_step(true) end)
    local function word_left(s,c)
        local i=c
        while i>0 and s:sub(i,i):match('%s') do i=i-1 end
        if i>0 and s:sub(i,i):match('[%w_]') then
            while i>0 and s:sub(i,i):match('[%w_]') do i=i-1 end
        elseif i>0 then
            while i>0 and not s:sub(i,i):match('[%w_%s]') do i=i-1 end
        end
        return i
    end
    local function word_right(s,c)
        local n,i=#s,c
        while i<n and s:sub(i+1,i+1):match('%s') do i=i+1 end
        if i<n and s:sub(i+1,i+1):match('[%w_]') then
            while i<n and s:sub(i+1,i+1):match('[%w_]') do i=i+1 end
        elseif i<n then
            while i<n and not s:sub(i+1,i+1):match('[%w_%s]') do i=i+1 end
        end
        return i
    end
    local function replace(text,del)
        local limit=inline and inline.limit or 240
        local q,a,b,c=range()
        if a==b then
            if del=='back' then a=prev(q,c)
            elseif del=='forward' then b=nextchar(q,c)
            elseif del=='word-back' then a=word_left(q,c)
            elseif del=='word-forward' then b=word_right(q,c) end
        end
        text=tostring(text or ''):gsub('[%c]','')
        local updated=q:sub(1,a)..text..q:sub(b+1)
        if #updated>limit or updated==q then return end
        if not secure then
            undo[#undo+1]=snapshot();if #undo>100 then table.remove(undo,1) end;redo={}
        end
        if inline then
            if #updated<=limit then
                inline.text=updated;X.settings_search_cursor=a+#text;X.settings_search_anchor=nil
                if inline.on_change then inline.on_change(updated) end
                dirty=true
            end
        else X.settings_search_update(updated,a+#text) end
    end
    local function cursor(dir,extend)
        local q,a,b,c=range()
        if extend and X.settings_search_anchor==nil then X.settings_search_anchor=c end
        if not extend then X.settings_search_anchor=nil end
        if dir=='home' then c=0 elseif dir=='end' then c=#q
        elseif dir=='word-left' then c=word_left(q,c)
        elseif dir=='word-right' then c=word_right(q,c)
        elseif dir=='left' then c=not extend and a~=b and a or prev(q,c)
        else c=not extend and a~=b and b or nextchar(q,c) end
        X.settings_search_cursor=c;dirty=true
    end
    bind('ANY_UNICODE','text',function(e)
        if not e or e.canceled or e.event=='up' then return end
        if type(e.key_text)=='string' and e.key_text~='' then replace(e.key_text) end
    end,{complex=true,repeatable=true})
    X.settings_clear_text=function() X.settings_search_anchor=0;X.settings_search_cursor=#(inline and inline.text or X.settings_query or '');replace('') end
    bind('BS','erase',function() replace('','back') end)
    bind('Ctrl+BS','erase-word',function() replace('','word-back') end)
    bind('DEL','delete',function() replace('','forward') end)
    bind('Ctrl+DEL','delete-word',function() replace('','word-forward') end)
    bind('Ctrl+LEFT','word-left',function() cursor('word-left',false) end)
    bind('Ctrl+RIGHT','word-right',function() cursor('word-right',false) end)
    bind('Ctrl+Shift+LEFT','shift-word-left',function() cursor('word-left',true) end)
    bind('Ctrl+Shift+RIGHT','shift-word-right',function() cursor('word-right',true) end)
    bind('Ctrl+a','select-all',function() X.settings_search_anchor=0;X.settings_search_cursor=#(inline and inline.text or X.settings_query or '');dirty=true end)
    bind('Ctrl+c','copy',function() if not secure then local q,a,b=range();X.clipboard_write(q:sub(a+1,b)) end end)
    bind('Ctrl+x','cut',function()
        local q,a,b=range()
        if a~=b then
            if not secure then X.clipboard_write(q:sub(a+1,b)) end
            replace('')
        end
    end)
    bind('Ctrl+v','paste',function()
        local token=X.settings_search_session;local q,a,b=range()
        X.clipboard_read(function(text)
            if not text or text=='' or not X.settings_search_edit or X.settings_search_session~=token then return end
            local current,lo,hi=range()
            if current==q and lo==a and hi==b then replace(text) end
        end)
    end)
    for _,k in ipairs({'LEFT','RIGHT','HOME','END'}) do
        local d=k:lower();bind(k,k,function() cursor(d,false) end);bind('Shift+'..k,'shift-'..k,function() cursor(d,true) end)
    end
    bind('ESC','escape',function() if mode=='text-entry' then X.text_entry_cancel();return end;if mode=='online-input' then X.url_cancel();return end;if mode=='language-priority-input' then back();return end;local oc=inline and inline.on_cancel;X.settings_search_finish();if oc then oc() elseif not inline then back() end end)
    bind('ENTER','enter',function()
        X.settings_search_finish()
        if inline then
            inline.commit(inline.text)
            if mode=='global-search' and (X.global_query or ''):find('%S') then
                local result=(X.global_results or {})[sel]
                if result then result.fn() end
            end
            return
        end
        local rows=X.setting_search_rows()
        if rows[sel] then rows[sel].fn() end
    end)
    local function search_tab(step)
        local field=mode=='file-browser' and 'file-filter-input'
            or mode=='favorites' and 'fav-search-input' or 'global-search-input'
        X.settings_search_finish()
        inline.commit(inline.text)
        if X.collection_tab then
            X.collection_focus=field
            X.collection_tab(step)
        end
    end
    local function filter_toolbar()
        return inline and (mode=='global-search'
            or ((mode=='file-browser' or mode=='favorites') and inline.row==X.inline_search_row))
    end
    bind('TAB','tab',function()
        if inline and inline.on_tab then inline.on_tab(1);return end
        if filter_toolbar() then search_tab(1);return end
        X.settings_search_finish()
        if mode=='soulseek-sign-in' or mode=='soulseek' or mode=='online-media' or mode:match('^media%-server') then X.collection_tab(1)
        elseif inline and mode~='online-input' then inline.commit(inline.text) end
    end)
    if inline and mode=='tag-editor' then
        bind('Shift+TAB','tab-back',function() if inline.on_tab then inline.on_tab(-1) end end)
    elseif filter_toolbar() then
        bind('Shift+TAB','tab-back',function() search_tab(-1) end)
    elseif mode=='soulseek-sign-in' or mode=='soulseek' or mode=='online-media' or mode:match('^media%-server') then
        bind('Shift+TAB','tab-back',function() X.settings_search_finish();X.collection_tab(-1) end)
    end
    for c in ('abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789'):gmatch('.') do
        local char=c;bind(char,'literal-'..char,function() replace(char) end)
    end
    bind('SPACE','space',function() replace(' ') end)
    for _,char in ipairs({',','.','[',']',';','/','-','=','+','_','%','#',':','?','&','@','~','!','$','(',')','*'}) do
        local literal=char;bind(literal,'punct-'..string.byte(literal),function() replace(literal) end)
    end
    local blocked={'Ctrl+i','Ctrl+k','Ctrl+f','Ctrl+,','Ctrl+l','Ctrl+m','Ctrl+e','Ctrl+o','Ctrl+w','Ctrl+h','Ctrl+p','Ctrl+j','Ctrl+u','Ctrl+b','Ctrl+d','Ctrl+Shift+r','Ctrl+Shift+p','Ctrl+Shift+l','Ctrl+Shift+f','Ctrl+Shift+b','Ctrl+Alt+b','F1','F2','F3','F4','F9','F11','F12','Shift+F12','Alt+LEFT'}
    for i,k in ipairs(blocked) do bind(k,'block-'..i,function() end) end
    bind('DOWN','down',function()
        if inline and inline.on_down and X.inline_setting==inline and (mode=='music' or mode=='library' or mode=='file-browser') then
            if inline.on_down(inline) then
                X.collection_focus=nil;input_mode='keyboard';hover_id=nil;dirty=true
            end
            return
        end
        if mode=='font-preview' then X.settings_search_finish();X.font_move(0);return end
        if not inline or mode=='global-search' or mode=='online-media' or mode=='soulseek' or mode=='media-server-browser' then
            X.settings_search_finish();sel=1;offset=0;X.collection_focus=nil;input_mode='keyboard';hover_id=nil;dirty=true
        end
    end)
    bind('UP','up',function() if not inline then X.settings_search_finish();sel=1;dirty=true end end)
    for _,k in ipairs({'PGUP','PGDWN'}) do bind(k,k,function() if not inline then X.settings_search_finish();move(k=='PGUP' and 'left' or 'right') end end) end
end
function X.inline_begin(r,value,commit,limit,on_change,placeholder,on_cancel,secure)
    X.settings_search_finish()
    local e={row=r,text=tostring(value or ''),commit=commit,limit=limit,on_change=on_change,placeholder=placeholder,on_cancel=on_cancel,secure=secure}
    X.settings_search_focus(e)
    if X.inline_setting==e then X.settings_search_cursor=#e.text;X.settings_search_anchor=0;dirty=true end
end
function X.masked_text(value)
    return string.rep('*',#X.text_boundaries(value)-1)
end
function X.inline_field(r,x,y,w,h,bare)
    local e=X.inline_setting;if not e or e.row~=r then return false end
    if not bare then rect(x,y,w,h,C.deep);rect(x,y+h-1,w,1,C.jade) end
    local q=e.text;local cursor=X.settings_search_cursor or #q;local anchor=X.settings_search_anchor or cursor
    local offsets
    if e.secure then
        offsets=X.text_boundaries(q)
        cursor=#X.masked_text(q:sub(1,cursor))
        anchor=#X.masked_text(q:sub(1,anchor))
        q=string.rep('*',#offsets-1)
    end
    local g=X.text_field_layout(q,cursor,anchor,x+8,y,w-16,h,EN)
    g.offsets=offsets
    e.geometry=g
    local ph=e.placeholder or (mode=='online-input' and X.language_text('URL を貼り付け','Paste a URL') or nil)
    if q=='' then
        rect(x+8,y+5,1.5,math.max(8,h-10),C.jade)
        if ph and not X.native_text_focus then txt(x+14,y+h/2,ph,g.size,C.mute,4,EN,{x+12,y,x+w-6,y+h},false,true) end
    else
        txt(x+8,y+h/2,g.value,g.size,C.pearl,4,EN,{x+6,y,x+w-6,y+h},false,true)
        rect(g.caret,y+5,1.5,math.max(8,h-10),C.pearl)
    end
    return true
end
function X.setting_value_click(r,x)
    if X.inline_setting and X.inline_setting.row==r then X.text_field_click(X.inline_setting.geometry,x);return end
    if r.step and not r.read_only then X.setting_select(r);return end
    local now=mp.get_time();local previous=X.last_value_click;X.last_value_click={row=r,time=now}
    if previous and previous.row==r and now-previous.time<=.42 then X.last_value_click=nil;X.setting_select(r) end
end
function X.begin_settings_search()
    X.dropdown=nil
    if X.inline_setting then X.settings_search_finish() end
    if X.editing or X.dialog then return end
    if mode~='settings' and mode~='setting-search' then return end
    if mode~='setting-search' then X.settings_search_origin={row=settings_row,offset=offset};set_mode('setting-search');X.settings_search_update('') end
    X.settings_search_focus()
end
function X.settings_search_field(x,y,w,h,active)
    local q=active and (X.settings_query or '') or ''
    local has_val=q~=''
    local hot=hover_id=='settings-search-field'
    local border=(active or has_val) and mix(C.edge,C.jade,.40) or (hot and mix(C.line,C.edge,.45) or C.line)
    rect(x-1,y-1,w+2,h+2,C.black,'44')
    grad(x,y,w,h,mix(C.deep,C.black,.28),mix(C.panel,C.deep,.74))
    X.action_glyph('search',x+14,y+h/2,12,(active or has_val) and C.pearl or C.mute)
    local clear_w=(active and has_val) and 22 or 0
    local hint_w=active and 0 or 46
    local fx=x+28
    local fw=math.max(24,w-32-clear_w-hint_w-(clear_w>0 and 4 or 0))
    local ph=X.language_text('設定を検索…','Search settings…')
    if active and X.settings_search_edit and not X.inline_setting then
        local cursor=X.settings_search_cursor or #q;local anchor=X.settings_search_anchor
        local g=X.text_field_layout(q,cursor,anchor,fx+2,y,fw-4,h,EN)
        X.search_geometry=g
        if q=='' then
            rect(fx+2,y+5,1.5,math.max(8,h-10),C.jade)
            if not X.native_text_focus then txt(fx+8,y+h/2,ph,g.size,C.mute,4,EN,{fx+6,y,fx+fw,y+h},false,true) end
        else
            txt(fx+2,y+h/2,g.value,g.size,C.pearl,4,EN,{fx,y,fx+fw,y+h},false,true)
            rect(g.caret,y+5,1.5,math.max(8,h-10),C.pearl)
        end
    else
        txt(fx+2,y+h/2,has_val and q or ph,X.text_field_size(h),has_val and C.pearl or C.mute,4,EN,{fx,y,fx+fw,y+h},false,true)
    end
    if not active then txt(x+w-10,y+h/2,'Ctrl+F',9,C.mute,6,NUM) end
    rect(x,y,w,1,border)
    rect(x,y+h-1,w,1,active and C.jade or border)
    rect(x,y,1,h,border)
    rect(x+w-1,y,1,h,border)
    if clear_w>0 then
        local bx,by_c,bw,bh=x+w-clear_w-3,y+3,clear_w,h-6
        local chot=hover_id=='settings-search-clear'
        local cfg=X.key_face(bx,by_c,bw,bh,tween('settings-search-clear',chot and .85 or .14))
        txt(bx+bw/2,by_c+bh/2,'×',11,chot and C.amber or cfg,5,EN,nil,false,true)
        hit('settings-search-clear',bx,by_c,bw,bh,function() if X.settings_clear_text and not X.inline_setting then X.settings_clear_text() else X.settings_search_finish();X.settings_search_update('');X.settings_search_focus() end end)
    end
    hit('settings-search-field',x,y,w-clear_w-(has_val and 3 or 0),h,function(px)
        if active and X.settings_search_edit and not X.inline_setting and px and px>=fx then X.text_field_click(X.search_geometry,px) else X.begin_settings_search() end
    end)
end

function X.clear_active_search()
    if X.editing or X.dialog or X.settings_search_edit then return end
    if mode=='setting-search' then
        X.settings_search_update('')
    elseif mode=='global-search' then
        X.global_query=''
        X.global_results=X.global_search_build('')
        sel=1;offset=0;X.invalidate();dirty=true;X.wake()
    else
        X.query='';sel=1;offset=0;X.invalidate()
    end
end

function X.search()
    if X.editing or X.dialog or perf_report or X.context_popup or X.dropdown or X.library_popup then return end
    if mode=='home' and X.global_search_open then X.global_search_open();return end
    if mode=='settings' or mode=='setting-search' then X.begin_settings_search();return end
    if mode=='music' and X.music_queue_search_begin then X.music_queue_search_begin(true);return end
    if mode=='global-search' and X.global_search_prompt then X.global_search_prompt();return end
    if (mode=='library' or mode=='history' or mode=='playlist' or mode=='favorites' or mode=='series'
        or mode=='file-browser') and X.inline_search_begin then X.inline_search_begin(false);return end
    if X.editing or X.dialog then return end
    local origin=mode
    local filter=origin=='library' or origin=='history' or origin=='series' or origin=='file-browser' or origin=='favorites' or origin=='playlist' or origin=='music'
    if not filter and origin~='home' and not list_names[origin] then
        toast(X.ui_text('Search')..' / '..X.ui_text('No items available'));return
    end
    X.text_input(X.ui_text('Search'),filter and X.query or '',function(text)
        if mode~=origin then return end
        local q=text:match('^%s*(.-)%s*$'):lower()
        local function matches(value) return tostring(value or ''):lower():find(q,1,true)~=nil end
        if filter then X.query=text;offset=0;sel=1;if origin=='music' then X.music_queue_offset=0 end
        elseif q=='' then return
        else
            local rows=mode=='home' and menu or get_list()
            for i,r in ipairs(rows) do
                local label=mode=='home' and (r[2]..' '..r[3]) or (X.ui_text(r.title or '')..' '..X.ui_text(r.sub or ''))
                if matches(label) then sel=i;X.scroll_selection(#rows,6);input_mode='keyboard';hover_id=nil;dirty=true;return end
            end
            toast(X.ui_text('No items available'))
        end
        X.invalidate()
    end)
end
function select_cat(i) X.dropdown=nil;X.settings_category(i,'rows') end

function X.dropdown_open(r,x,y,w,h)
    if X.dropdown and X.dropdown.row==r then X.dropdown=nil;dirty=true;return end
    if r.font then X.scan_fonts(false);X.update_font_options() end
    local items={}
    if r.k=='color_theme' then
        items[#items+1]={label=X.language_text('カスタム配色…','Custom palette…'),custom=true,fn=function() X.dropdown=nil;set_mode('palette-presets') end}
    elseif r.font then
        items[#items+1]={label=X.language_text('書体名を入力…','Enter font family…'),custom=true,fn=function() X.dropdown=nil;X.text_input(r.e,tostring(X.setting_value(r)),function(v) if X.valid_font(v) then X.setting_apply(r,v);X.update_font_options() else toast('Invalid font family') end end) end}
    end
    local cur=tostring(X.setting_value(r))
    local cur_idx=1
    for _,v in ipairs(r.values or {}) do
        local val=v
        local is_cur=tostring(val)==cur
        local lbl=X.setting_value_label(r,val)
        items[#items+1]={label=lbl,value=val,selected=is_cur,palette=r.k=='color_theme' and (val~='Random' or is_cur) and val or nil,fn=function() X.dropdown=nil;X.setting_choose(r,val) end}
        if is_cur then cur_idx=#items end
    end
    -- Keep the generator next to Custom palette, even after new presets are saved.
    if r.k=='color_theme' then
        for i,it in ipairs(items) do
            if it.value=='Random' then
                table.insert(items,2,table.remove(items,i))
                if cur_idx==i then cur_idx=2 elseif cur_idx>1 and cur_idx<i then cur_idx=cur_idx+1 end
                break
            end
        end
    end
    local vis=math.min(#items,8)
    local off=clamp(cur_idx-math.ceil(vis/2),0,math.max(0,#items-vis))
    X.dropdown={row=r,x=x,y=y,w=w,h=h,items=items,sel=cur_idx,offset=off,vis=vis,cur=cur}
    dirty=true
end
function X.dropdown_open_for_row(r)
    local rect_info=X.choice_rects and X.choice_rects[r]
    if rect_info then X.dropdown_open(r,rect_info.x,rect_info.y,rect_info.w,rect_info.h);return true end
    return false
end
local media_keys={PLAY='Play',PAUSE='Pause',PLAYPAUSE='Play/Pause',MUTE='Mute',NEXT='Next',PREV='Prev'}
local key_names={SPACE='Space',LEFT='Left',RIGHT='Right',UP='Up',DOWN='Down',SHARP='#',BS='Backspace',ESC='Esc',ENTER='Enter'}
local function draw_keycap(x,y,w,h,name,active)
    local face=mix(C.panel,active and C.jade or C.chrome,active and .19 or .29)
    local edge=mix(face,C.mute,.32)
    local base=mix(C.deep,face,.35)
    local depth=X.layout.finish().key_depth
    rect(x+1,y+h,w-2,1,C.black,'B0')
    rect(x,y+1,w,h-2,base)
    rect(x+1,y,w-2,h,base)
    rect(x+1,y,w-2,h-depth,edge)
    grad(x+2,y+1,w-4,h-depth-2,mix(face,C.chrome,.25),face,8)
    X.label(x+w/2,y+(h-depth)/2,name,#name==1 and 15 or 13,C.pearl,5,EN,{x+2,y,x+w-2,y+h-depth},false,true)
end

local function shortcut_summary(value,x,cy,w,h,active)
    local keys,media={},{}
    local edit=prefs.language=='Português' and 'Editar' or X.language_text('編集','Edit')
    if value=='—' or value=='' then edit=X.language_text('追加','Add') end
    local edit_w=X.text_width(edit,12,EN,false)+18
    if value=='—' or value=='' then
        local none=prefs.language=='Português' and 'Sem atalho' or X.language_text('未割り当て','Unassigned')
        X.label(x,cy,none,12,C.mute,4,EN,{x,cy-h/2,x+w-edit_w,cy+h/2},false,true)
    else
        -- Preserve literal slash and plus keys while separating modifiers.
        for key in (value..' / '):gmatch('(.-) / ') do
            if media_keys[key] then media[#media+1]=media_keys[key] else keys[#keys+1]=key end
        end
        for _,name in ipairs(media) do keys[#keys+1]=name end
    end
    local caps,total={},0
    for i,key in ipairs(keys) do
        local chord=false
        repeat
            local modifier,rest=key:match('^(%a+)%+(.+)$')
            local name=modifier or key_names[key] or key
            local gap=chord and 14 or i==1 and 0 or 9
            local width=math.max(27,math.ceil(X.text_width(name,12,EN,false))+16)
            caps[#caps+1]={name=name,width=width,gap=gap,chord=chord}
            total=total+width+gap
            chord,key=true,rest
        until not key
    end
    if total+edit_w<=w or #caps==0 then
        X.label(x+w-4,cy,edit,12,active and C.pearl or C.jade,6,EN,{x+w-edit_w,cy-h/2,x+w,cy+h/2},false,true)
        w=w-edit_w
    end
    local scale=math.min(1,w/math.max(total,1))
    local height=math.min(24,h)
    local y=math.floor(cy-height/2+.5)
    for _,cap in ipairs(caps) do
        local gap=cap.gap*scale
        if cap.chord then txt(x+gap/2,cy,'+',12,C.mute,5,EN) end
        x=x+gap
        local bw=cap.width*scale
        draw_keycap(x,y,bw,height,cap.name,active)
        x=x+bw
    end
end

local function control_face(cy,ch,index,id,bx,bw,active,label,fn,fg,row)
    local yy=math.floor(cy-ch/2+.5)
    local ink,sink
    if row.e=='Sync from GitHub' and X.updater and X.updater.state=='available' and X.updater.is_patch then
        ink,sink=X.action_key_face(id,bx,yy,bw,ch,active,true,'satin')
    else ink,sink=X.micro_key_face(id,bx,yy,bw,ch,active,'compact') end
    yy=yy+sink
    ink=fg or ink
    X.label(bx+bw/2,yy+math.floor(ch/2+.5),label,11,ink,5,EN,{bx+4,yy,bx+bw-4,yy+ch},active,false,nil,true,nil,ink~='000000' and C.black or nil)
    hit(id,bx,yy-sink,bw,ch,fn,index)
end

local switch_boxes={}
function X.setting_switch(i,cx,cy,width,ch,on,choose,index,action_id,hit_width)
    local id=action_id or 'switch'..i
    local hover=tween(id,(hover_id==id or action_id and focused(id,false)) and 1 or 0)
    local yy=math.floor(cy-ch/2+.5)
    local label=on and 'On' or 'Off'
    if prefs.language=='Japanese only' then label=on and '有効' or '無効'
    elseif prefs.language=='Português' then label=on and 'Sim' or 'Não' end
    local w,h=math.min(width,68),math.min(ch,23)
    local x,y=math.floor(cx+width-w+.5),math.floor(cy-h/2+.5)
    local grip=math.floor(w*.35)
    X.layout.split(switch_boxes,x+2,y+2,w-4,h-4,1,on and 0 or grip,on and grip or 0)
    local text,slider=switch_boxes[on and 1 or 2],switch_boxes[on and 2 or 1]
    local base=on and mix(C.deep,C.jade,.15) or C.deep
    rect(x,y+1,w,h,C.line)
    rect(x,y,w,h,mix(C.black,C.jade,hover*.8))
    grad(x+1,y+1,w-2,h-2,base,mix(base,C.chrome,.25),8)
    local top=on and C.lcd or mix(C.chrome,C.pearl,.32)
    local bottom=on and C.jade or mix(C.panel,C.chrome,.7)
    bevel(slider.x,slider.y,slider.w,slider.h,mix(top,C.pearl,hover*.45),bottom,1)
    local mid=slider.x+math.floor(slider.w/2)
    local grip_h=math.floor(h/3)
    local grip_y=y+math.floor((h-grip_h)/2)
    for dx=-3,3,3 do
        rect(mid+dx,grip_y,1,grip_h,C.black,'96')
        rect(mid+dx+1,grip_y,1,grip_h,'FFFFFF','AD')
    end
    X.label(text.x+text.w/2,y+h/2,label,12,on and C.pearl or mix(C.mute,C.pearl,.45+hover*.55),5,EN,{text.x,y,text.x+text.w,y+h},false,true)
    -- A caller may provide one larger target for the switch and its caption.
    if hit_width~=false then
        hit(id,cx,yy,hit_width or width,ch,function() choose(on and 'no' or 'yes') end,index)
    end
end

function X.draw_choice_dropdown(fx,fy,fw,fh)
    local d=X.dropdown;if not d then return end
    local items=d.items or {};if #items==0 then X.dropdown=nil;return end
    local ih=math.ceil(28*clamp(tonumber(prefs.text_scale) or 100,90,120)/100)
    local vis=math.min(#items,8,math.max(1,math.floor((fh-106)/ih)))
    if d.vis~=vis then
        local focus=d.sel or 1
        d.offset=clamp(d.offset or 0,math.max(0,focus-vis),math.max(0,focus-1))
    end
    d.vis=vis
    d.offset=clamp(d.offset or 0,0,math.max(0,#items-vis))
    local ph=vis*ih+10
    local width_sig=table.concat({tostring(d.w),tostring(fw),tostring(prefs.language),tostring(prefs.font_ui),tostring(prefs.font_weight),tostring(prefs.text_scale),tostring(prefs.ui_scale),tostring(W),tostring(H),tostring(#items),tostring(d.cur or '')},'\0')
    local pw=d.cached_pw
    if d.width_sig~=width_sig or not pw then
        pw=math.max(d.w,138)
        local max_pw=fw-16
        for _,it in ipairs(items) do
            local reserve=41+(it.palette and 38 or 0)
            pw=math.max(pw,math.ceil(X.text_width(it.label,13,EN,false))+reserve)
            if pw>=max_pw then pw=max_pw;break end
        end
        pw=math.min(pw,max_pw)
        d.width_sig=width_sig
        d.cached_pw=pw
    end
    local anchor=d.x+pw>fx+fw-8 and d.x+d.w-pw or d.x
    local px,py=X.layout.anchor(anchor,d.y+d.h+4,pw,ph,d.y-4,fx+8,fy+48,fx+fw-8,fy+fh-48)
    if d.quality then px=d.x+1;pw=d.w-2 end
    X.popup_image_bounds={px-2,py-1+shift,px+pw+2,py+ph+3+shift}
    rect(px-2,py+1,pw+4,ph+2,C.black,'70')
    rect(px-1,py-1,pw+2,ph+2,C.black)
    grad(px,py,pw,ph,mix(C.chrome,C.panel,.65),C.deep,16)
    X.panel_light(px,py,pw,8)
    rect(px,py+1,1,ph-1,C.edge)
    rect(px+pw-1,py+1,1,ph-1,C.line)
    rect(px,py+ph-1,pw,1,C.line)
    local needs_scroll=#items>vis and prefs.scrollbars~='Hidden'
    local iw=pw-(needs_scroll and 19 or 10)
    local dd_hits={}
    for j=1,vis do
        local idx=d.offset+j;local it=items[idx]
        if it then
            local iy=py+5+(j-1)*ih
            local id='dd'..idx
            local hot=hover_id==id or (input_mode=='keyboard' and d.sel==idx)
            local bx=px+5
            local mid=iy+math.floor(ih/2)
            if hot or it.selected then
                local tint=it.selected and (hot and .29 or .20) or .06
                X.row_surface(px+1,iy,pw-2,ih,mix(C.chrome,C.jade,tint),mix(C.panel,C.jade,tint*.78),24)
            end
            local tx=bx+10
            if it.palette and iw>=108 then X.palette_swatches(tx,mid-4,7,it.palette);tx=tx+38 end
            local fg=it.custom and not hot and not it.selected and C.jade or C.pearl
            X.label(tx,mid,it.label,13,fg,4,EN,{tx,iy,bx+iw-5,iy+ih},false,true)
            dd_hits[#dd_hits+1]={id=id,x=px+1,y=iy+shift,w=pw-(needs_scroll and 13 or 2),h=ih,fn=it.fn}
        end
    end
    if needs_scroll then
        local track_x=px+pw-8;local track_y=py+4;local track_h=ph-8
        local range=math.max(1,#items-vis)
        local thumb_h=math.max(18,math.floor(track_h*vis/#items))
        local thumb_y=track_y+math.floor((track_h-thumb_h)*clamp(d.offset/range,0,1))
        local pane=X.scrollbar_thumb('scroll-dropdown',px,track_x,track_y,track_h,thumb_y,thumb_h,d.offset)
        local setter=function(v) d.offset=clamp(v,0,#items-vis);dirty=true end
        X.scrollbars['scroll-dropdown']={pane=pane,id='scroll-dropdown',y=track_y+shift,h=track_h,thumb=thumb_h,total=#items,count=vis,position=d.offset,setter=setter}
        dd_hits[#dd_hits+1]={id='scroll-dropdown',x=track_x-4,y=track_y+shift,w=14,h=track_h,fn=function(_,my)
            local g=X.scrollbars['scroll-dropdown']
            setter(math.floor(clamp((my-g.y-g.thumb/2)/math.max(1,g.h-g.thumb),0,1)*(g.total-g.count)+.5))
        end}
    end
    dd_hits[#dd_hits+1]={id='dd-backdrop',x=0,y=0,w=W,h=H,fn=function() X.dropdown=nil;dirty=true end}
    for i=#dd_hits,1,-1 do table.insert(hits,1,dd_hits[i]) end
end
local function text_span(item,size)
    local a,b,f,g=names(item.j,item.e)
    return math.max(X.text_width(X.ui_text(a),size,f),b and X.text_width(X.ui_text(b),10,g) or 0)
end
local metrics={}
local function measure(cat,scale)
    if metrics.cat~=cat or metrics.lang~=prefs.language or metrics.scale~=scale or
       metrics.font~=prefs.font_ui or metrics.weight~=prefs.font_weight or metrics.density~=prefs.density then
        local side,longest=0,0
        local size=prefs.density=='Compact' and 13 or 14
        for _,r in ipairs(cats) do side=math.max(side,text_span(r,size)) end
        if cat then for _,r in ipairs(cat.rows) do longest=math.max(longest,text_span(r,size)) end end
        metrics={cat=cat,lang=prefs.language,scale=scale,font=prefs.font_ui,weight=prefs.font_weight,
            density=prefs.density,side=math.ceil(side+32),label=math.ceil(longest+56)}
    end
    return metrics
end
local g={panes={},search={}}
function X.settings_layout(w,h,cat,capacity)
    local narrow=X.portrait_layout or w<850
    local scale=clamp(tonumber(prefs.text_scale) or 100,80,120)/100
    local m=narrow and measure(cat,scale) or false
    if g.w==w and g.h==h and g.cat==cat and g.metrics==m and g.capacity==capacity and g.language==prefs.language
        and g.portrait==X.portrait_layout and g.live==prefs.appearance_preview and g.scale==scale then return g end
    g.language=prefs.language
    g.w,g.h,g.cat,g.metrics,g.capacity,g.portrait,g.live,g.scale=w,h,cat,m,capacity,X.portrait_layout,prefs.appearance_preview,scale
    local side=narrow and clamp(m.side,math.min(134,math.floor(w*.21)),math.min(168,math.floor(w*.26))) or 184
    local preview=0
    if not narrow and cat then
        if cat.e=='Typography' and scale<=1.05 then preview=196
        elseif cat.e=='Appearance' and g.live=='yes' then preview=166 end
    end
    g.search.x,g.search.y,g.search.w,g.search.h=12,52,w-24,26
    if preview>0 then X.layout.split(g.panes,12,86,w-32,h-150,14,side,0,preview)
    else X.layout.split(g.panes,12,86,w-32,h-150,14,side,0) end
    g.sidebar,g.rows,g.preview=g.panes[1],g.panes[2],preview>0 and g.panes[3] or nil
    local room=g.rows.w
    -- Search spans categories. Reserve a stable label column while typing
    -- instead of forcing all results below their labels in tall windows.
    local label=narrow and (cat and m.label or math.ceil(208*scale)+56)
    g.stacked=X.portrait_layout and room<label+140
    g.control=g.stacked and room-36 or math.min(192,math.max(112,room*.43))
    if narrow and not g.stacked then g.control=clamp(room-label,128,math.min(224,room*.46)) end
    g.count,g.nav=capacity,capacity
    if X.portrait_layout then
        local dual=prefs.language=='JP / EN' or prefs.language=='EN / JP'
        local pitch=math.max(dual and 46 or 0,prefs.density=='Compact' and 35 or 46)*math.max(1,scale)
        if g.stacked then
            -- Leave the control its full height even at smaller text scales.
            g.count=math.min(capacity,math.max(3,math.floor(g.rows.h/(36+32*scale))))
        else
            g.count=math.max(3,math.floor(g.rows.h/pitch))
        end
        g.nav=math.min(#cats,math.max(3,math.floor(g.sidebar.h/pitch)))
    end
    if not X.portrait_layout and prefs.language~='JP / EN' and prefs.language~='EN / JP' then
        g.nav=math.max(capacity,math.min(#cats,math.floor(g.sidebar.h/(27*math.max(1,scale)))))
    end
    g.pitch,g.nav_pitch=g.rows.h/g.count,g.sidebar.h/g.nav
    return g
end

draw_settings=function()
    local w,h=X.page_size(); local x,y=frame(w,h,'設定','SETTINGS')
    local filtering=mode=='setting-search'
    local g=X.settings_layout(w,h,not filtering and cats[category],X.base_settings_capacity())
    local cw,ry,count,rh,nav=g.sidebar.w,y+g.sidebar.y,g.count,g.nav_pitch,g.nav
    X.settings_search_field(x+g.search.x,y+g.search.y,g.search.w,g.search.h,filtering)
    rect(x+10,ry-2,cw+4,h-150,C.deep);rect(x+10,ry-2,cw+4,1,C.edge)
    X.category_offset=clamp(X.category_offset,0,math.max(0,#cats-nav))
    if input_mode=='keyboard' then if category<X.category_offset+1 then X.category_offset=category-1 elseif category>X.category_offset+nav then X.category_offset=category-nav end end
    local dual=prefs.language=='JP / EN' or prefs.language=='EN / JP'
    local first=X.category_offset+1
    for i=first,math.min(#cats,first+nav-1) do
        local c=cats[i];local by=ry+(i-first)*rh
        local active_cat=category==i
        local hot=hover_id=='cat'..i
        if active_cat then
            X.row_surface(x+12,by,cw,rh-3,mix(C.chrome,C.jade,.24),mix(C.panel,C.jade,.16))
            if input_mode=='keyboard' and settings_focus=='categories' and not filtering then X.focus_ring(x+12,by,cw,rh-3) end
        elseif hot and not X.dropdown then
            X.row_surface(x+12,by,cw,rh-3,mix(C.panel,C.chrome,.55),mix(C.deep,C.panel,.50),8)
        end
        local size=prefs.density=='Compact' and 13 or 14
        local block=X.pair_height(size,dual)
        pair(x+22,by+math.max(0,math.floor((rh-3-block)/2)),c.j,c.e,size,C.pearl,mix(C.mute,C.pearl,.35),7,{x+18,by,x+12+cw,by+rh-3})
        hit('cat'..i,x+12,by,cw,rh-3,function() if filtering then X.settings_search_finish();back() end;select_cat(i) end)
    end
    local results=filtering and X.setting_search_rows() or nil
    local rows=filtering and {} or cats[category].rows
    if filtering then for i,result in ipairs(results) do rows[i]=result.spec end end
    local rx,rw,sh=x+g.rows.x,g.rows.w,g.pitch
    offset=clamp(offset,0,math.max(0,#rows-count))
    if filtering and input_mode=='keyboard' then X.scroll_selection(#rows,count) elseif not filtering and input_mode=='keyboard' then rowpage(rows) end
    if g.preview then
        local paint=cats[category].e=='Typography' and X.font_preview or X.draw_theme_preview
        paint(x+g.preview.x,y+g.preview.y,g.preview.w,g.preview.h-4)
    end
    X.settings_geometry={catx=x+12,catw=cw,y=ry,rowx=rx,roww=rw+8,h=h-150}
    if filtering and #rows==0 then
        X.empty_pane(rx,ry,rw,h-154,'search',X.language_text('一致する設定がありません','No matching settings'))
    end

    X.choice_rects={}
    for j=1,count do local i=offset+j;local r=rows[i];if r then
        local first_hit=X.blend_targets and #hits+1
        local by=ry+(j-1)*sh
        local focus=not X.dropdown and input_mode=='keyboard' and (filtering and sel==i or not filtering and settings_focus=='rows' and settings_row==i)
        local hot=hover_id=='setting'..i or hover_id=='value'..i or hover_id=='switch'..i or hover_id=='minus'..i or hover_id=='plus'..i or hover_id=='action'..i or hover_id=='info'..i
        -- Keep the highlight, help icon and controls together as the pointer moves.
        local highlighted=not X.dropdown and (focus or hot)
        local a=highlighted and 1 or 0
        local stacked,control=g.stacked,g.control
        if r.keybind then control=stacked and rw-10 or math.max(control,math.min(410,rw*.61)) end
        local pad=prefs.density=='Compact' and 2 or 4
        local ch=math.min(28,sh-pad-6)
        -- Keep help in its own trailing column, including stacked controls.
        local help_space=r.system_only and 0 or 26
        control=math.min(control,rw-10-help_space)
        local cx=stacked and rx+10 or rx+rw-control-help_space
        local cy=stacked and by+sh-pad-3-ch/2 or by+(sh-pad)/2
        local info_x,info_y=stacked and cx+control+8 or rx+rw-18,cy
        local label_right=stacked and rx+rw-10 or cx-10
        if highlighted then
            local top,base=mix(C.panel,C.chrome,.56),mix(C.panel,C.deep,.24)
            grad(rx+3,by+1,rw-6,sh-pad-2,top,base,10)
            X.row_edges(rx+3,by+1,rw-6,sh-pad-2,.64)
        end
        X.divider(rx+4,by+sh-pad,rw-8)
        if focus and not r.keybind then X.focus_ring(rx,by,rw,sh-pad) end
        local top=prefs.density=='Compact' and 3 or 7
        if not stacked or dual then
            local block=X.pair_height(prefs.density=='Compact' and 13 or 14,dual)
            top=math.max(1,math.floor((sh-pad-(stacked and ch+4 or 0)-block)/2))
        end
        -- Use the same fit, baseline and weight before and after opening a dropdown.
        local label_bottom=stacked and cy-ch/2-1 or by+sh-3
        local detail=filtering and not dual and results[i].sub
        if detail then
            local split=by+math.floor((label_bottom-by)*.55)
            X.label(rx+10,(split+label_bottom)/2,detail,10,C.mute,4,EN,{rx+7,split,label_right,label_bottom})
            label_bottom=split
            top=1
        end
        pair(rx+10,by+top,r.j,r.e,prefs.density=='Compact' and 13 or 14,C.pearl,mix(C.mute,C.pearl,.35),7,{rx+7,by,label_right,label_bottom})
        local function select() if X.inline_setting and X.inline_setting.row~=r then X.settings_search_finish() end;if filtering then if not X.inline_setting then X.settings_search_finish() end;sel=i else settings_focus='rows';settings_row=i;X.settings_store() end end
        if not r.system_only then X.setting_help('info'..i,info_x,info_y,highlighted,function() select();X.setting_info(r) end) end
        local kind=X.setting_kind(r)
        local function adjust(d) select();change(r,d) end
        local function choose(v) select();X.setting_choose(r,v) end
        if kind=='boolean' then
            X.setting_switch(i,cx,cy,control-12,ch,X.setting_value(r)=='yes',choose)
        elseif kind=='number' then
            local b=math.min(24,math.floor(control*.20));local vw=control-2*b-12
            local yy=math.floor(cy-ch/2+.5)
            rect(cx,yy,control-12,ch,C.deep)
            grad(cx+1,yy+1,control-14,ch-2,C.deep,mix(C.panel,C.chrome,hover_id=='value'..i and .26 or .08),10)
            local function step(id,left,delta)
                local hover=tween(id,hover_id==id and 1 or 0)
                local press=X.press_feedback(id)
                local mx=math.floor(left+b/2+.5)
                local my=math.floor(cy+.5)+(press>.35 and 1 or 0)
                local ink=mix(C.jade,C.pearl,hover)
                X.hover_coat(left+1,yy+1,b-2,ch-2,C.chrome,C.panel,hover*.65)
                rect(mx-4,my,9,1,ink)
                if delta>0 then rect(mx,my-4,1,9,ink) end
                hit(id,left,yy,b,ch,function() adjust(delta) end)
            end
            step('minus'..i,cx,-1)
            if not X.inline_field(r,cx+b,yy,vw,ch,true) then txt(cx+b+vw/2,cy,displayval(r),13,C.pearl,5,NUM) end
            hit('value'..i,cx+b,yy,vw,ch,function(px) select();X.setting_value_click(r,px) end)
            step('plus'..i,cx+b+vw,1)
        elseif kind=='choice' then
            local bw=control-12;local chot=hover_id=='value'..i;local yy=math.floor(cy-ch/2+.5)
            local is_open=X.dropdown and X.dropdown.row==r
            X.choice_rects[r]={x=cx,y=yy,w=bw,h=ch}
            local amount=tween('choice'..i,is_open and 1 or chot and .65 or 0)
            local ink=mix(C.jade,C.pearl,amount)
            local vx=cx+9
            if r.language_priority then
                local value=tostring(X.setting_value(r) or ''):gsub(',%s*',', ')
                if value=='' then value=X.language_text('自動','Auto') end
                X.label(cx+bw-22,cy,value,13,C.pearl,6,EN,{cx+4,yy,cx+bw-20,yy+ch},false,true)
                polygon(cx+bw-10,X.layout.chevron_label_y(cy,value),{-2,-4,-1,-4,3,0,-1,4,-2,4,2,0},ink)
            elseif r.font then
                local family=displayval(r)
                local face=family=='Original' and EN or 'KAIRO_SPECIMEN:'..family
                if bw>=124 then
                    X.label(vx+10,cy,r.k=='font_timer' and '09' or 'Aa',18,ink,5,face,{cx,yy,cx+32,yy+ch},false,true)
                    vx=vx+28
                end
                X.label(vx,cy,family,13,C.pearl,4,EN,{vx,yy,cx+bw-17,yy+ch},false,true)
                polygon(cx+bw-10,X.layout.chevron_label_y(cy,family),{-2,-4,-1,-4,3,0,-1,4,-2,4,2,0},ink)
            else
                rect(cx,yy,bw,ch,C.deep)
                grad(cx+1,yy+1,bw-2,ch-2,mix(C.deep,C.chrome,.05+amount*.22),mix(C.panel,C.chrome,.10+amount*.23),14)
                if r.k=='color_theme' and bw>=94 then X.palette_swatches(vx,cy-4,7);vx=vx+39 end
                local value=displayval(r)
                if value=='' then value=X.language_text('未設定','None') end
                X.label(vx,cy,value,13,C.pearl,4,EN,{vx,yy,cx+bw-24,yy+ch},false,false,nil,true)
                X.choice_arrow(cx+bw-11,cy,ink,is_open)
            end
            hit('value'..i,cx,yy,bw,ch,function()
                select()
                if r.font or r.language_priority then X.setting_select(r) else X.dropdown_open(r,cx,yy,bw,ch) end
            end)
        elseif kind=='action' then
            local bw=control-12;local yy=math.floor(cy-ch/2+.5)
            if X.inline_setting and X.inline_setting.row==r then
                X.inline_field(r,cx,yy,bw,ch);hit('value'..i,cx,yy,bw,ch,function(px) X.text_field_click(X.inline_setting.geometry,px) end)
            else
                local raw_val=displayval(r)
                local empty_text=r.text_entry and (raw_val=='' or raw_val==' ')
                local value=empty_text and X.language_text('未設定','None') or raw_val
                local function invoke()
                    select()
                    if filtering then results[i].fn() end
                    X.setting_select(r)
                end
                if r.e=='Randomize theme' then value=X.language_text('プリセットをシャッフル','Shuffle presets') end
                if r.keybind then
                    shortcut_summary(raw_val,cx,cy,bw,ch,hot or focus)
                    hit('action'..i,cx,yy,bw,ch,invoke)
                elseif r.e=='Refresh installed fonts' then
                    local id='action'..i
                    local busy=X.font_scan_state=='Scanning'
                    local ink=busy and C.mute or mix(C.jade,C.pearl,a)
                    local sy=cy+(X.press_feedback(id)>.35 and 1 or 0)
                    local right=cx+bw
                    local has_icon=X.ui_icon('refresh',right-11,sy,14,false,ink)
                    local single=tonumber(value)==1
                    local label
                    if busy then
                        label=prefs.language=='Português' and 'Buscando…' or X.language_text('検索中','Scanning…')
                    elseif prefs.language=='Português' then
                        label=value..(single and ' fonte' or ' fontes')
                    else
                        label=value..X.language_text(' 書体',single and ' font' or ' fonts')
                    end
                    X.label(right-(has_icon and 23 or 8),sy,label,13,ink,6,EN,{cx,yy,right,yy+ch},false,true)
                    if not busy then hit(id,cx,yy,bw,ch,invoke) end
                elseif value=='>' or value=='> ' or value==X.language_text('開く','Open') then
                    local ink=mix(C.jade,C.pearl,a)
                    polygon(cx+bw-10,cy,{-2,-4,-1,-4,3,0,-1,4,-2,4,2,0},ink)
                    hit('action'..i,cx,yy,bw,ch,invoke)
                else
                    control_face(cy,ch,nil,'action'..i,cx,bw,false,value,invoke,empty_text and C.mute or nil,r)
                end
            end
        elseif X.inline_setting and X.inline_setting.row==r then
            local bw=control-12;local yy=math.floor(cy-ch/2+.5)
            X.inline_field(r,cx,yy,bw,ch);hit('value'..i,cx,yy,bw,ch,function(px) X.text_field_click(X.inline_setting.geometry,px) end)
        else
            -- Keep the value clear of the entire help target, even before hover.
            local right=r.system_only and rx+rw-8 or info_x-18
            txt(right-4,cy,displayval(r),11,r.system_only and C.jade or C.mute,6,r.system_only and EN or NUM,{cx,by,right,by+sh-pad},false,true)
        end
        local label_w=stacked and rw or (r.system_only and rw or math.max(1,cx-rx))
        local target=hit('setting'..i,rx,by,label_w,sh-4,function() select();if r.read_only then return end;if r.step or X.inline_setting and X.inline_setting.row==r then return end;if filtering and r.action then results[i].fn() end;X.setting_select(r) end,i)
        if X.context_attach and not r.system_only then X.context_attach(target,function()
            local choices={{title='Information',fn=function() X.setting_info(r) end}}
            -- Only reversible appearance/ergonomics preferences. General history/cache/credentials
            -- and per-category resets keep their existing specialised actions and confirmation.
            local safe={color_theme=true,bevel_strength=true,icon_size=true,text_scale=true,
                motion_style=true,clock_24h=true}
            if not r.read_only and not r.action and safe[r.k] and r.default~=nil then
                local function changed() return tostring(X.setting_value(r))~=tostring(r.default) end
                choices[2]={title='Restore default',enabled=changed,
                    fn=function() if changed() and change(r,0,true) then toast('Setting restored') end end}
            end
            return choices
        end) end
        if first_hit then X.row_focus_bounds(first_hit,rx,by,rw,sh-pad) end
    end end
    X.scrollbar('scroll-settings',rx,rx+rw+4,ry,h-154,#rows,count,offset,function(value) offset=value;if filtering then sel=clamp(sel,offset+1,math.max(offset+1,math.min(#rows,offset+count))) else settings_row=clamp(settings_row,offset+1,math.min(#rows,offset+count));X.settings_store() end end)
    X.scrollbar('scroll-categories',x,x+cw+15,ry,h-154,#cats,nav,X.category_offset,function(value) X.category_offset=value end)
    local function settings_footer(fx,fy,fw,items)
        for _,v in ipairs(items) do v[5]=v[2]:match('Reset') and 'danger' or (v[2]=='Back' or v[2]=='Close') and 'nav' or 'mode' end
        for _,item in ipairs(items) do
            if item[5]=='mode' then item.profile=item[2]=='Clear search' and 'home_satin' or 'satin' end
        end
        X.role_soft(fx,fy,fw,items,36)
    end
    if filtering then
        local selected=rows[sel]
        local can_reset=selected and not selected.read_only and (selected.k or selected.keybind)
        local reset={'項目初期化','Reset item',can_reset and function() change(selected,0,true) end}
        reset.disabled=not can_reset
        settings_footer(x+10,y+h-44,w-20,{{'戻る','Back',back},{'検索解除','Clear search',function() X.settings_search_update('');X.settings_search_focus() end},reset,{'閉じる','Close',close_ui}})
    elseif X.resettable(cats[category]) then
        local items={{'戻る','Back',back}};local selected=rows[settings_row];if selected and (selected.k or selected.keybind) then items[#items+1]={'項目初期化','Reset item',function() change(rows[settings_row],0,true) end} end;items[#items+1]={'カテゴリ初期化','Reset category',X.request_category_reset};items[#items+1]={'閉じる','Close',close_ui};settings_footer(x+10,y+h-44,w-20,items)
    else settings_footer(x+10,y+h-44,w-20,{{'戻る','Back',back},{'閉じる','Close',close_ui}}) end
    if X.dropdown then
        local anchor=X.choice_rects[X.dropdown.row]
        if anchor then
            X.dropdown.x,X.dropdown.y,X.dropdown.w,X.dropdown.h=anchor.x,anchor.y,anchor.w,anchor.h
            -- Keep the panel and captions on the existing mpv plane. Only
            -- replace the menu above it when navigating a long choice list.
            if prefs.menu_gpu=='yes' and not X.resize_until and not perf_report then X.plane_split=#layers end
            X.draw_choice_dropdown(x,y,w,h)
        else
            X.dropdown=nil
        end
    end
end
