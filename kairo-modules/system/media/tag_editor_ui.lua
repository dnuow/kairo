-- Desktop tag editor. A verified atomic native backend owns every file probe/write.
-- Never expose this through script messages or use playback/FFmpeg as a writer.
local protocol='kairo-atomic-tags-v1'
local fields={
    {'TITLE','タイトル','Title'},{'ARTIST','アーティスト','Artist'},
    {'ALBUM','アルバム','Album'},{'ALBUMARTIST','アルバムアーティスト','Album artist'},
    {'TRACKNUMBER','トラック番号','Track number'},{'DISCNUMBER','ディスク番号','Disc number'},
    {'DATE','日付','Date'},{'GENRE','ジャンル','Genre'},
}
local fields_by_key={}
for _,f in ipairs(fields) do fields_by_key[f[1]]=f end
local session,active_tags
local closing=false
local portuguese={
    ['Edit tags']='Editar tags',['Edit the tags stored in this file']='Editar as tags gravadas neste arquivo',
    ['Title']='Título',['Artist']='Artista',['Album']='Álbum',['Album artist']='Artista do álbum',
    ['Track number']='Número da faixa',['Disc number']='Número do disco',['Date']='Data',['Genre']='Gênero',
    ['Reading embedded tags…']='Lendo as tags do arquivo…',['Saving file tags…']='Salvando as tags…',
    ['Reading back to verify…']='Verificando o que foi salvo…',['Reopen Edit tags']='Reabrir o editor de tags',
    ['Only edited fields will be written']='Apenas os campos editados serão alterados',
    ['Save file tags']='Salvar tags no arquivo',['Write changes to this file']='Gravar as alterações neste arquivo',
    ['Return to editing']='Voltar à edição',['Embedded file tags']='Tags gravadas no arquivo',
    ['Review and save']='Revisar e salvar',['Clear on save']='Limpar ao salvar',['Clear this tag']='Limpar esta tag',
    ['Not set']='Não definido',
    ['The file is unchanged until you save']='O arquivo só muda ao salvar',
    ['Undo this edit']='Desfazer esta edição',['Back to all tags']='Voltar às tags',
    ['Replace all existing values']='Substituir todos os valores atuais',['Edit value']='Editar valor',
    ['Changed']='Alterado',['Edit']='Editar',['Tags saved and verified.']='Tags salvas e verificadas.',
    ['The file changed. Reopen Edit tags and check the current values.']='O arquivo mudou. Reabra o editor e confira os valores atuais.',
    ['The file is in use. Stop playback or close the other app, then reopen Edit tags.']='O arquivo está em uso. Pare a reprodução ou feche o outro app e reabra o editor.',
    ['This file is not writable.']='Não é possível gravar neste arquivo.',
    ['Tag writing is not supported for this file.']='Não é possível editar as tags deste formato.',
    ['Could not verify what was saved. Reopen Edit tags before retrying.']='Não foi possível verificar o que foi salvo. Reabra o editor antes de tentar novamente.',
    ['KAIRO could not update the file tags.']='O KAIRO não conseguiu atualizar as tags.',
    ['File tags saved. The Library refresh could not be confirmed.']='As tags foram salvas, mas a atualização da biblioteca não pôde ser confirmada.',
    ['Choose a regular writable file on this device.']='Escolha um arquivo local que possa ser alterado.',
    ['The tag writer is unavailable.']='O editor de tags está indisponível.',
    ['Matroska files over 2 GiB cannot be edited here.']='Não é possível editar arquivos Matroska com mais de 2 GiB.',
    ['Another tag save is in progress.']='Já há outro arquivo sendo salvo.',
    ['Wait for Library indexing to finish, then save.']='Espere a indexação da biblioteca terminar e tente salvar novamente.',
    ['Use YYYY, YYYY-MM or YYYY-MM-DD for the date.']='Use AAAA, AAAA-MM ou AAAA-MM-DD para a data.',
    ['Use a positive number, such as 3 or 3/10.']='Use um número positivo, como 3 ou 3/10.',
    ['Enter a value. Use the explicit Clear action to remove a tag.']='Insira um valor. Para remover a tag, use Limpar.',
}
local function tr(ja,en)
    if prefs and prefs.language=='Português' and portuguese[en] then return portuguese[en] end
    return X.language_text(ja,en)
end
local function changed() dirty=true;if X.wake then X.wake() end end
local function local_target(p)
    if type(p)~='string' or #p>1024 or p:find('%c') or p:find(':',3,true)
        or not p:match('^%a:[/\\]') or p:find('[<>"|%?%*]') then return end
    local q=p:gsub('\\','/')
    if q:find('//',1,true) or q:sub(-1)=='/' then return end
    for component in q:sub(4):gmatch('[^/]+') do
        if component:match('[%. ]$') or component:match('^ ') then return end
    end
    if not q:match('%.[%a%d]+$') then return end
    if X.watch_is_transient and (X.watch_is_transient(p) or X.watch_is_transient(q)) then return end
    if X.jam_shared_title and (X.jam_shared_title(p) or X.jam_shared_title(q)) then return end
    local remote=X.library and X.library.server_media or {}
    if remote[p] or remote[q] or (X.media_server_is_uri and X.media_server_is_uri(q)) then return end
    return q
end
local function backend_for(p)
    local b=X.tag_editor_backend
    if not b or b.protocol~=protocol or b.verified~=true or type(b.supports)~='function'
        or type(b.inspect)~='function' or type(b.commit)~='function' then return end
    local ok,enabled=pcall(b.supports,p)
    if not ok or enabled~=true then return end
    return b
end
function X.tag_editor_available(path)
    local p=local_target(path)
    if not p or not backend_for(p) then return false end
    -- Only the on-demand action menu does this lookup, never a per-row render.
    local info=utils.file_info(p)
    return info and info.is_file==true or false
end

local function field_values(reply)
    if type(reply)~='table' or type(reply.values)~='table' then return end
    local values={}
    for _,spec in ipairs(fields) do
        local k=spec[1]
        local list=reply.values[k] or {}
        if type(list)~='table' or #list>32 then return end
        local clean={}
        for i,v in ipairs(list) do
            if type(v)~='string' or #v>1024 or v:find('%c') then return end
            clean[i]=v
        end
        values[k]=clean
    end
    return values
end
local function valid_token(token)
    return type(token)=='string' and #token>=16 and #token<=256 and token:match('^[%w_:%-]+$')~=nil
end
local function valid_input(key,value)
    if type(value)~='string' or #value>1024 or value:find('%c') or not value:find('%S') then return false end
    if key=='TRACKNUMBER' or key=='DISCNUMBER' then
        local n,total=value:match('^(%d+)/(%d+)$')
        if not n then n=value:match('^(%d+)$') end
        return n~=nil and #n<=4 and tonumber(n)>0
            and (not total or (#total<=4 and tonumber(total)>=tonumber(n)))
    end
    if key=='DATE' then
        local y,m,d=value:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
        if not y then y,m=value:match('^(%d%d%d%d)%-(%d%d)$') end
        if not y then y=value:match('^(%d%d%d%d)$') end
        y,m,d=tonumber(y),tonumber(m),tonumber(d)
        if not y or y==0 or (m and (m<1 or m>12)) then return false end
        if d then
            local limits={31,28,31,30,31,30,31,31,30,31,30,31}
            local leap=m==2 and (y%400==0 or (y%4==0 and y%100~=0))
            return d>0 and d<=limits[m]+(leap and 1 or 0)
        end
    end
    return true
end
local function problem(code)
    if code=='FILE_CHANGED' or code=='STALE_FILE' then
        return tr('ファイルが変更されました。タグを開き直してください。','The file changed. Reopen Edit tags and check the current values.')
    elseif code=='FILE_BUSY' then
        return tr('ファイルは使用中です。再生を停止してから開き直してください。','The file is in use. Stop playback or close the other app, then reopen Edit tags.')
    elseif code=='FILE_READ_ONLY' then
        return tr('このファイルには書き込めません。','This file is not writable.')
    elseif code=='UNSUPPORTED' or code=='UNSUPPORTED_FORMAT' then
        return tr('このファイル形式のタグは編集できません。','Tag writing is not supported for this file.')
    elseif code=='READBACK' or code=='REOPEN_TO_VERIFY' or code=='PRESERVATION_UNVERIFIED' then
        return tr('保存結果を確認できませんでした。タグを開き直してください。','Could not verify what was saved. Reopen Edit tags before retrying.')
    elseif code=='REMOTE_OR_UNSAFE_PATH' then
        return tr('この場所のファイルは編集できません。','Choose a regular writable file on this device.')
    elseif code=='MATROSKA_FILE_TOO_LARGE' then
        return tr('2 GiB を超える Matroska ファイルは編集できません。','Matroska files over 2 GiB cannot be edited here.')
    elseif code=='WRITER_UNAVAILABLE' then
        return tr('タグ編集機能を利用できません。','The tag writer is unavailable.')
    end
    return tr('ファイルのタグを更新できませんでした。','KAIRO could not update the file tags.')
end
local function status(e,phase,detail)
    if session~=e then return end
    e.phase=phase;e.detail=detail
    if mode=='tag-editor' then sel=1;offset=0 end
    changed()
end
local function guarded_backend(e)
    return session==e and e.path==local_target(e.path) and X.tag_editor_available(e.path)
        and e.backend==backend_for(e.path) and not closing
end
local function same_list(a,b)
    if #a~=#b then return false end
    for i,v in ipairs(a) do if b[i]~=v then return false end end
    return true
end
local function verify_values(e,values)
    for _,spec in ipairs(fields) do
        local key=spec[1]
        local change=e.changes[key]
        local expected=change and (change.clear and {} or {change.value}) or e.values[key]
        if not same_list(values[key],expected) then return false end
    end
    return true
end
local function joined(list)
    return list and #list>0 and table.concat(list,', ') or nil
end
local field_aliases={
    TITLE={'title'},ARTIST={'artist'},ALBUM={'album'},ALBUMARTIST={'albumartist','album_artist'},
    DATE={'date','year'},GENRE={'genre'},TRACKNUMBER={'tracknumber','track'},
    DISCNUMBER={'discnumber','disc','partofset'},
}
function X.tag_editor_live_title()
    local p=gp('path','')
    if active_tags and local_target(p) and X.key(p)==active_tags.key then
        return joined(active_tags.values.TITLE) or X.title(p)
    end
end
function X.tag_editor_merge_tags(p,tags,presentation)
    if not active_tags or type(p)~='string' or not local_target(p) or X.key(p)~=active_tags.key then return tags end
    for _,spec in ipairs(fields) do
        local k=spec[1]
        local value=joined(active_tags.values[k])
        if presentation and k=='TITLE' and value==nil then value=X.title(p) end
        for _,alias in ipairs(field_aliases[k]) do tags[alias]=value end
    end
    return tags
end
local function publish(e,values)
    local key=X.key(e.path)
    local current_path=gp('path','')
    if local_target(current_path) and X.key(current_path)==key then
        active_tags={key=key,values=values}
        X.music_tag_cache=nil
    end
    -- No fake Library organization overrides. Other scan fields stay intact.
    local cached=X.library.media[key] or {}
    cached.title=joined(values.TITLE)
    cached.artist=joined(values.ARTIST) or joined(values.ALBUMARTIST)
    cached.album=joined(values.ALBUM)
    cached.albumartist=joined(values.ALBUMARTIST)
    cached.year=joined(values.DATE);cached.genre=joined(values.GENRE)
    cached.track=X.album_number(joined(values.TRACKNUMBER))
    cached.disc=X.album_number(joined(values.DISCNUMBER))
    X.library.media[key]=cached
    if X.bump_index then X.bump_index() end
    if X.invalidate then X.invalidate() end
    return not X.save_library or X.save_library(true)==true
end
if mp.register_event then
    mp.register_event('start-file',function() active_tags=nil end)
    mp.register_event('shutdown',function() closing=true;session=nil;active_tags=nil end)
end

local function inspect(e)
    local function done(reply,err)
        if session~=e or e.phase~='reading' then return end
        local values=field_values(reply)
        if not guarded_backend(e) or not values or not valid_token(reply.file_token) then
            status(e,'error',problem(err));return
        end
        e.token=reply.file_token;e.values=values;e.changes={}
        status(e,'editing')
    end
    local ok=pcall(e.backend.inspect,e.path,done)
    if not ok then done(nil,'UNSUPPORTED') end
end
function X.tag_editor_open(path)
    if closing or not X.tag_editor_available(path) then return false end
    if session and (session.phase=='saving' or session.phase=='verifying') then
        toast(tr('別のファイルを保存中です。','Another tag save is in progress.'));return false
    end
    local p=local_target(path)
    local e={path=p,backend=backend_for(p),phase='reading'}
    if not e.backend then return false end
    session=e
    set_mode('tag-editor')
    inspect(e)
    return true
end
function X.tag_editor_action(path,valid)
    if not X.tag_editor_available(path) then return end
    return {
        title=tr('タグを編集','Edit tags'),
        sub=tr('このファイルに埋め込まれたタグ','Edit the tags stored in this file'),
        enabled=function() return (not valid or valid()==true) and X.tag_editor_available(path) end,
        fn=function() if not valid or valid()==true then X.tag_editor_open(path) end end,
    }
end
local function edit(e,key,input)
    if session~=e or e.phase~='editing' or not fields_by_key[key] then return end
    if not valid_input(key,input) then
        local message=key=='DATE' and tr('日付は YYYY、YYYY-MM、YYYY-MM-DD の形式で指定してください。','Use YYYY, YYYY-MM or YYYY-MM-DD for the date.')
            or (key=='TRACKNUMBER' or key=='DISCNUMBER') and tr('正の番号（3 または 3/10 など）を指定してください。','Use a positive number, such as 3 or 3/10.')
            or tr('値を入力してください。消去には「消去」を使ってください。','Enter a value. Use the explicit Clear action to remove a tag.')
        toast(message);return
    end
    if same_list(e.values[key],{input}) then e.changes[key]=nil else e.changes[key]={value=input} end
    e.selected=nil;changed()
end
local function save(e)
    if mode~='tag-editor' or session~=e or e.phase~='review' then return end
    if not guarded_backend(e) then status(e,'error',problem('FILE_CHANGED'));return end
    if X.scan_busy then
        toast(tr('ライブラリのスキャン完了後に保存してください。','Wait for Library indexing to finish, then save.'));return
    end
    local list={}
    for _,spec in ipairs(fields) do
        local key=spec[1]
        local op=e.changes[key]
        if op then list[#list+1]={key=key,clear=op.clear==true,value=op.value} end
    end
    if #list==0 then return end
    status(e,'saving')
    local function applied(result,err)
        if session~=e or e.phase~='saving' then return end
        local committed=result=='COMMITTED_EXACT_BYTES' or type(result)=='table' and result.status=='COMMITTED_EXACT_BYTES'
        if not committed then status(e,'error',problem(err));return end
        status(e,'verifying')
        local function readback(reply)
            if session~=e or e.phase~='verifying' then return end
            local values=field_values(reply)
            if not guarded_backend(e) or not values or not valid_token(reply.file_token)
                or not verify_values(e,values) then status(e,'error',problem('READBACK'));return end
            local co,stored=pcall(publish,e,values)
            e.values=values;e.changes={};e.selected=nil
            local message=co and stored and tr('タグを保存して確認しました。','Tags saved and verified.')
                or tr('ファイルのタグは保存済みです。ライブラリの更新を確認できませんでした。','File tags saved. The Library refresh could not be confirmed.')
            status(e,'saved',message);toast(message)
        end
        local ok=pcall(e.backend.inspect,e.path,readback)
        if not ok then readback(nil) end
    end
    local ok=pcall(e.backend.commit,e.path,e.token,list,applied)
    if not ok then
        -- A thrown transport error does not prove the native operation did not commit.
        applied(nil,'READBACK')
    end
end
function X.tag_editor_rows()
    local e=session
    if not e then return {} end
    local rows={}
    local function item(title,sub,fn,value)
        rows[#rows+1]={title=title,sub=sub or '',fn=fn,value=value or '',raw_title=true}
    end
    local file=X.basename(e.path)
    if e.phase=='reading' then
        item(tr('ファイルのタグを確認中…','Reading embedded tags…'),file)
    elseif e.phase=='saving' or e.phase=='verifying' then
        item(e.phase=='saving' and tr('タグを保存中…','Saving file tags…') or tr('再度読み取って確認中…','Reading back to verify…'),file)
    elseif e.phase=='error' or e.phase=='saved' then
        item(e.detail,file)
        local target=e.path
        item(tr('タグを開き直す','Reopen Edit tags'),'',function()
            if session==e then X.tag_editor_open(target) end
        end)
    elseif e.phase=='review' then
        item(tr('変更したフィールドのみ保存','Only edited fields will be written'),file)
        for _,spec in ipairs(fields) do
            local op=e.changes[spec[1]]
            if op then item(tr(spec[2],spec[3]),op.value or tr('消去','Clear on save')) end
        end
    elseif e.selected then
        local key=e.selected;local spec=fields_by_key[key];local vals=e.values[key];local op=e.changes[key]
        local label=tr(spec[2],spec[3])
        item(label,op and (op.value or tr('保存時に消去','Clear on save')) or joined(vals) or tr('未設定','Not set'))
        item(#vals>1 and tr('既存の値をすべて置き換える','Replace all existing values')
            or tr('値を編集','Edit value'),'',function()
            if session~=e or e.selected~=key then return end
            X.text_input(label,(op and op.value) or (#vals==1 and vals[1]) or '',function(input) edit(e,key,input) end)
        end)
        if #vals>0 or op then item(tr('このタグを消去','Clear this tag'),tr('保存するまでファイルは変更されません','The file is unchanged until you save'),function()
            if session~=e or e.phase~='editing' or e.selected~=key then return end
            e.changes[key]=#vals>0 and {clear=true} or nil;e.selected=nil;changed()
        end) end
        if op then item(tr('この変更を元に戻す','Undo this edit'),'',function()
            if session==e and e.selected==key then e.changes[key]=nil;e.selected=nil;changed() end
        end) end
    else
        item(tr('埋め込みタグ','Embedded file tags'),file)
        for _,spec in ipairs(fields) do
            local key=spec[1];local op=e.changes[key]
            item(tr(spec[2],spec[3]),op and (op.value or tr('保存時に消去','Clear on save')) or joined(e.values[key]) or '',
                function() if session==e and e.phase=='editing' then e.selected=key;sel=1;offset=0;changed() end end,
                op and tr('変更済み','Changed') or tr('編集','Edit'))
        end
    end
    return rows
end
function X.tag_editor_footer(add)
    local e=session
    if not e then return end
    -- Keep review and save visible at compact heights without duplicating their
    -- commands at the end of a potentially off-screen list of data fields.
    local function button(jp,en,fn,style)
        add(jp,en,fn,style)
    end
    if e.phase=='review' then
        button('編集に戻る','Return to editing',function()
            if session==e and e.phase=='review' then status(e,'editing') end
        end,'nav')
        button('ファイルのタグを保存','Save file tags',function() save(e) end,'primary')
    elseif e.phase=='editing' and e.selected then
        button('フィールド一覧に戻る','Back to all tags',function()
            if session==e and e.phase=='editing' then e.selected=nil;changed() end
        end,'nav')
    elseif e.phase=='editing' and next(e.changes) then
        button('変更を確認して保存','Review and save',function()
            if session==e and e.phase=='editing' and not e.selected and next(e.changes) then status(e,'review') end
        end,'primary')
    end
end
for english,localized in pairs(portuguese) do
    if X.translations_pt and not X.translations_pt[english] then X.translations_pt[english]=localized end
    local upper=english:upper()
    if X.translations_pt_caps and not X.translations_pt_caps[upper] then X.translations_pt_caps[upper]=localized end
end
list_names['tag-editor']={'タグを編集','EDIT TAGS'}
