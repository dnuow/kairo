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
local album_fields={fields[3],fields[4],fields[2],fields[7],fields[8]}
local session,active_tags
local closing=false
local portuguese={
    ['Edit album tags']='Editar tags do álbum',['Mixed values']='Valores diferentes',
    ['Apply to all tracks?']='Aplicar a todas as faixas?',['Verified']='Verificadas',
    ['Tracks']='Faixas',['Reopen album']='Reabrir álbum',
    ['Review changes']='Revisar alterações',['Save tags']='Salvar tags',['Retry']='Tentar de novo',
    ['Undo']='Desfazer',['Clear']='Limpar',['Discard changes?']='Descartar alterações?',
    ['Keep editing']='Continuar editando',['Discard']='Descartar',['Open in folder']='Abrir na pasta',
    ['Read only']='Somente leitura',['Current']='Atual',['New value']='Novo valor',
    ['File tags']='Tags do arquivo',['Apply']='Aplicar',['Done']='Concluído',
    ['This file is read-only or Windows denied write access.']='O arquivo é somente leitura ou o Windows negou o acesso de gravação.',
    ['Save changes to this file?']='Salvar alterações neste arquivo?',
    ['Changes are pending.']='Há alterações pendentes.',
    ['Choose a value to edit.']='Escolha um valor para editar.',
    ['The file is in use. Close the other app or stop playback, then retry.']='Arquivo em uso. Feche o outro aplicativo ou pare a reprodução e tente novamente.',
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
        return tr('ファイルは使用中です。再生を停止するか他のアプリを閉じて再試行してください。','The file is in use. Close the other app or stop playback, then retry.')
    elseif code=='FILE_READ_ONLY' then
        return tr('読み取り専用か、Windows で書き込みが許可されていません。','This file is read-only or Windows denied write access.')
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
    if mode=='tag-editor' then
        -- The next phase may have fewer rows. Retire the old targets before redraw.
        X.list_geometry=nil;X.scroll_drag=nil;X.scrollbars={}
        X.collection_focus=nil;X.collection_focus_key=nil
        hits={};hover_id=nil;sel=1;offset=0
    end
    changed()
end
local function guarded_backend(e,file)
    file=file or e
    return session==e and file.path==local_target(file.path) and X.tag_editor_available(file.path)
        and file.backend==backend_for(file.path) and not closing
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
    if p~='' and absolute then p=absolute(p) end
    if active_tags and local_target(p) and X.key(p)==active_tags.key then
        return joined(active_tags.values.TITLE) or X.title(p)
    end
end
function X.tag_editor_merge_tags(p,tags,presentation)
    if type(p)=='string' and p~='' and absolute then p=absolute(p) end
    if not active_tags or type(p)~='string' or not local_target(p) or X.key(p)~=active_tags.key then return tags end
    for _,spec in ipairs(fields) do
        local k=spec[1]
        local value=joined(active_tags.values[k])
        if presentation and k=='TITLE' and value==nil then value=X.title(p) end
        for _,alias in ipairs(field_aliases[k]) do tags[alias]=value end
    end
    return tags
end
local function publish(e,values,defer)
    local key=X.key(e.path)
    local current_path=gp('path','')
    if current_path~='' and absolute then current_path=absolute(current_path) end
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
    if defer then return true end
    if X.bump_index then X.bump_index() end
    if X.invalidate then X.invalidate() end
    return not X.save_library or X.save_library(true)==true
end

-- Inspect every member before offering a write. Keep individual snapshots
-- and file tokens, even when the shared value looks identical.
function X.tag_editor_open_album(paths,title)
    if closing or type(paths)~='table' or #paths==0 then return false end
    if session and (session.phase=='saving' or session.phase=='verifying') then return false end
    local e={files={},paths={},title=title,phase='reading',mixed={},changes={},fields=album_fields}
    local seen={}
    for _,p in ipairs(paths) do
        local path=local_target(p)
        if not path then toast(problem('UNSUPPORTED'));return false end
        local key=X.key(path)
        if not seen[key] then
            seen[key]=true
            e.paths[#e.paths+1]=path
            e.files[#e.files+1]={path=path}
        end
    end
    session=e
    e.path=e.paths[1]
    set_mode('tag-editor')
    status(e,'reading')
    local function read(i)
        if session~=e or closing or e.phase~='reading' then return end
        local f=e.files[i]
        if not f then
            e.path=e.paths[1];e.values={}
            for _,spec in ipairs(album_fields) do
                local key=spec[1]
                e.values[key]=e.mixed[key] and {} or e.files[1].values[key]
            end
            status(e,'editing');return
        end
        e.path=f.path;e.index=i;changed()
        f.backend=backend_for(f.path)
        if not f.backend or not guarded_backend(e,f) then status(e,'blocked',problem('UNSUPPORTED'));return end
        local function done(reply,err)
            if session~=e or e.phase~='reading' or e.index~=i or f.token then return end
            f.values=field_values(reply)
            if not f.values or not valid_token(reply.file_token) or reply.edit_block then
                status(e,'blocked',problem(err or reply and reply.edit_block));return
            end
            f.token=reply.file_token
            for _,spec in ipairs(album_fields) do
                local k=spec[1]
                if not same_list(f.values[k],e.files[1].values[k]) then e.mixed[k]=true end
            end
            mp.add_timeout(0,function() read(i+1) end)
        end
        if not pcall(f.backend.inspect,f.path,done) then done(nil,'UNSUPPORTED') end
    end
    read(1)
    return true
end

local function save_album(e)
    local verified=0
    local function finish(err)
        local ok=true
        if verified>0 then
            if X.bump_index then X.bump_index() end
            if X.invalidate then X.invalidate() end
            if X.save_library then ok=X.save_library(true) end
        end
        local note=tr('確認済み','Verified')..' '..verified..' / '..#e.files
        if err then note=note..' · '..err
        elseif not ok then note=note..' · '..tr('ライブラリを更新できません','Library could not be saved') end
        if not err then
            for k,op in pairs(e.changes) do e.values[k]=op.clear and {} or {op.value} end
            e.changes={};e.mixed={};e.path=e.paths[1]
            for _,spec in ipairs(album_fields) do
                local k=spec[1]
                for _,f in ipairs(e.files) do
                    if not same_list(f.values[k],e.values[k]) then e.mixed[k]=true;break end
                end
            end
        end
        status(e,err and 'error' or 'saved',note);toast(note)
    end
    local function write_next(i)
        if session~=e or closing then return end
        local f=e.files[i]
        if not f then finish();return end
        e.path=f.path;e.index=i
        if not guarded_backend(e,f) or X.scan_busy then finish(problem('FILE_CHANGED'));return end
        status(e,'saving')
        local list={}
        for _,spec in ipairs(album_fields) do
            local key=spec[1];local op=e.changes[key]
            if op and not same_list(f.values[key],op.clear and {} or {op.value}) then
                list[#list+1]={key=key,clear=op.clear==true,value=op.value}
            end
        end
        f.changes=e.changes
        local function readback(reply)
            if session~=e or e.index~=i or e.phase~='verifying' or f.done then return end
            local values=field_values(reply)
            if not guarded_backend(e,f) or not values or not valid_token(reply.file_token)
                or not verify_values(f,values) or not pcall(publish,f,values,true) then
                finish(problem('READBACK'));return
            end
            f.done=true;f.values=values;verified=verified+1
            mp.add_timeout(0,function() write_next(i+1) end)
        end
        local function applied(result,err)
            if session~=e or e.index~=i or e.phase~='saving' then return end
            if result~='COMMITTED_EXACT_BYTES' and not (type(result)=='table' and result.status=='COMMITTED_EXACT_BYTES') then
                finish(problem(err));return
            end
            status(e,'verifying')
            if not pcall(f.backend.inspect,f.path,readback) then readback(nil) end
        end
        if #list==0 then applied('COMMITTED_EXACT_BYTES')
        elseif not pcall(f.backend.commit,f.path,f.token,list,applied) then applied(nil,'READBACK') end
    end
    write_next(1)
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
        if reply.edit_block then status(e,'blocked',problem(reply.edit_block))
        else status(e,'editing') end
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
    local reused=mode=='tag-editor'
    set_mode('tag-editor')
    if reused then status(e,'reading') end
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
        toast(message);return false
    end
    if not (e.mixed and e.mixed[key]) and same_list(e.values[key],{input}) then e.changes[key]=nil else e.changes[key]={value=input} end
    changed();return true
end
local function save(e)
    if mode~='tag-editor' or session~=e or e.phase~='review' then return end
    if not e.files and not guarded_backend(e) then status(e,'error',problem('FILE_CHANGED'));return end
    if X.scan_busy then
        toast(tr('ライブラリのスキャン完了後に保存してください。','Wait for Library indexing to finish, then save.'));return
    end
    if e.files then return save_album(e) end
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
        if not committed then
            -- An access or sharing failure happened before publication. Keep the
            -- reviewed edits so the user can retry without retyping them.
            if err=='FILE_BUSY' or err=='FILE_READ_ONLY' then status(e,'retry',problem(err))
            else status(e,'error',problem(err)) end
            return
        end
        status(e,'verifying')
        local function readback(reply)
            if session~=e or e.phase~='verifying' then return end
            local values=field_values(reply)
            if not guarded_backend(e) or not values or not valid_token(reply.file_token)
                or not verify_values(e,values) then status(e,'error',problem('READBACK'));return end
            local co,stored=pcall(publish,e,values)
            e.values=values;e.changes={}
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
-- Keep focus on the field, even after tabbing or correcting invalid input.
local function display(e,key)
    local op=e.changes[key]
    if op then return op.value or '' end
    return joined(e.values[key]) or ''
end
local function finish_field()
    local input=X.inline_setting
    if not input then return true end
    X.settings_search_finish()
    return input.commit(input.text)
end
local function begin_field(e,i,draft)
    if session~=e or e.phase~='editing' or mode~='tag-editor' then return end
    if not finish_field() then return end
    local available=e.fields or fields
    local spec=available[i];local key=spec[1]
    sel=i;X.collection_focus=nil
    X.scroll_selection(#available,X.list_capacity(),1)
    local initial=display(e,key)
    local function commit(value)
        if value==initial then return true end
        if edit(e,key,value) then return true end
        if session==e and mode=='tag-editor' then begin_field(e,i,value) end
        return false
    end
    X.inline_begin(spec,draft or initial,commit,1024,nil,tr(spec[2],spec[3]))
    local input=X.inline_setting
    if input then
        input.on_tab=function(step)
            if finish_field() then begin_field(e,(i-1+step)%#available+1) end
        end
    end
end

function X.tag_editor_rows()
    local e=session
    local rows={}
    if not e or not e.values then return rows end
    for i,spec in ipairs(e.fields or fields) do
        local key=spec[1]
        if e.phase~='review' or e.changes[key] then
            local mixed=e.mixed and e.mixed[key] and tr('複数の値','Mixed values')
            rows[#rows+1]={spec=spec,title=tr(spec[2],spec[3]),mixed=mixed,value=not e.changes[key] and mixed or display(e,key),
                fn=e.phase=='editing' and function() begin_field(e,i) end or nil}
        end
    end
    return rows
end

function X.tag_editor_back()
    local e=session
    if not e then return false end
    if X.inline_setting then X.settings_search_finish();return true end
    if e.phase=='saving' or e.phase=='verifying' then return true end
    if e.phase=='review' or e.phase=='retry' or e.phase=='discard' then status(e,'editing');return true end
    if e.phase=='editing' and next(e.changes) then status(e,'discard');return true end
    session=nil
    return false
end

function X.tag_editor_buttons()
    local e=session
    local buttons={}
    if not e then return buttons end
    local function add(ja,en,fn,primary,disabled)
        buttons[#buttons+1]={ja,en,fn,false,primary and 'primary' or 'nav',disabled=disabled}
    end
    local function folder() if finish_field() then X.reveal_in_folder(e.path) end end
    local phase=e.phase
    if phase=='discard' then
        add('編集に戻る','Keep editing',back)
        add('破棄','Discard',function() session=nil;back() end,true)
    elseif phase=='review' or phase=='retry' then
        add('編集に戻る','Return to editing',back)
        if phase=='retry' then add('フォルダで表示','Open in folder',folder) end
        add('タグを保存','Save tags',function()
            if e.phase=='retry' then status(e,'review') end
            save(e)
        end,true)
    elseif phase~='saving' and phase~='verifying' then
        if phase=='saved' then add('完了','Done',back) else add('戻る','Back',back) end
        if phase~='reading' then add('フォルダで表示','Open in folder',folder) end
        if phase=='editing' then
            add('変更を確認','Review changes',function()
                if finish_field() and next(e.changes) then status(e,'review') end
            end,true,not next(e.changes) and not X.inline_setting)
        elseif e.files and phase~='reading' then
            add('アルバムを開き直す','Reopen album',function() X.tag_editor_open_album(e.paths,e.title) end,true)
        elseif phase=='error' or phase=='blocked' or phase=='saved' then
            add(phase=='saved' and 'タグを編集' or '再試行',phase=='saved' and 'Edit tags' or 'Retry',function()
                if not X.tag_editor_open(e.path) then toast(problem('FILE_CHANGED')) end
            end,true)
        end
    end
    return buttons
end

local function message(e)
    if e.detail then return e.detail end
    if e.files and e.phase=='review' then return tr('すべての曲に適用しますか？','Apply to all tracks?') end
    if e.phase=='discard' then return tr('変更を破棄しますか？','Discard changes?') end
    if e.phase=='review' then return tr('このファイルに変更を保存しますか？','Save changes to this file?') end
    if e.phase=='reading' then return tr('ファイルのタグを確認中…','Reading embedded tags…') end
    if e.phase=='saving' then return tr('タグを保存中…','Saving file tags…') end
    if e.phase=='verifying' then return tr('再度読み取って確認中…','Reading back to verify…') end
    if X.inline_setting and #e.values[X.inline_setting.row[1]]>1 then
        return tr('既存の値をすべて置き換える','Replace all existing values')
    end
    return next(e.changes) and tr('未保存の変更があります','Changes are pending.') or tr('値を選択して編集','Choose a value to edit.')
end
local function draw_field(e,row,i,x,y,w,h)
    local key=row.spec[1]
    local op=e.changes[key]
    local active=X.inline_setting and X.inline_setting.row==row.spec
    local hot=active or (input_mode=='keyboard' and not X.collection_focus and sel==i and row.fn) or hover_id=='row'..i
    local ink=hot and C.jade or C.pearl
    local label=math.min(142,math.floor(w*.29))
    local action=row.fn and (op or row.mixed or #e.values[key]>0) and math.min(70,math.floor(w*.17)) or 0
    local left=x+label
    local width=w-label-(action>0 and action+5 or 0)
    X.label(x+3,y+h/2,row.title,12,op and C.jade or ink,4,EN,{x,y,left-6,y+h},false,true)
    rect(left,y,width,h,hot and C.jade or C.line)
    rect(left+1,y+1,width-2,h-2,hot and mix(C.deep,C.jade,.09) or C.deep)
    if op then rect(left,y,3,h,C.jade) end
    if not X.inline_field(row.spec,left+2,y+1,width-4,h-2,true) then
        local value=row.value~='' and row.value or op and tr('保存時に消去','Clear on save') or tr('未設定','Not set')
        if e.phase=='review' then
            local half=math.floor(width/2)
            X.label(left+9,y+h/2,row.mixed or joined(e.values[key]) or '—',12,C.mute,4,'KAIRO_MEDIA_EN',{left+4,y,left+half-5,y+h},false,true)
            rect(left+half,y+3,1,h-6,C.line)
            left=left+half;width=width-half
        end
        X.label(left+9,y+h/2,value,13,op and C.jade or row.value=='' and C.mute or C.pearl,4,'KAIRO_MEDIA_EN',
            {left+4,y,left+width-5,y+h},false,true)
    end
    if not row.fn then return end
    hit('row'..i,x,y,left+width-x,h,function(px)
        if active and X.inline_setting then X.text_field_click(X.inline_setting.geometry,px) else row.fn() end
    end,i)
    if action>0 then
        local id='tag-change-'..i
        local ax=x+w-action
        local hover=hover_id==id or X.collection_focus==id
        if hover then X.row_surface(ax,y,action,h,C.chrome,C.deep) end
        X.label(ax+action/2,y+h/2,op and tr('戻す','Undo') or tr('消去','Clear'),11,
            hover and C.pearl or op and C.jade or C.mute,5,EN,{ax,y,ax+action,y+h},false,true)
        hit(id,ax,y,action,h,function()
            if session~=e or e.phase~='editing' then return end
            if active then X.settings_search_finish() elseif not finish_field() then return end
            if op then e.changes[key]=nil else e.changes[key]={clear=true} end
            sel=i;changed()
        end)
    end
end

function X.draw_tag_editor()
    local e=session
    if not e then return end
    local w,h=X.menu_size(918,504,684)
    local x,y=frame(w,h,'タグを編集','EDIT TAGS')
    local left,top,right,bottom=x+14,y+58,x+w-14,y+h-56
    local height=bottom-top
    local wide=w>=700 and height>=285
    local file=X.basename(e.path)
    local format=(file:match('%.([%w]+)$') or ''):upper()
    if e.files then
        format=tr('曲','Tracks')..' '..#e.files
        if e.phase=='editing' or e.phase=='review' or e.phase=='saved' or e.phase=='discard' then
            file=format..'  /  '..(e.title or tr('アルバムタグ','Edit album tags'))
        else file=e.index..' / '..#e.files..'   '..file end
    end
    local note=message(e)
    local blocked=e.phase=='blocked' or e.phase=='error' or e.phase=='retry'
    local color=blocked and C.amber or C.jade
    local rows=X.tag_editor_rows()
    local pane=wide and math.min(232,math.floor(w*.255)) or 0
    if wide then
        X.row_surface(left,top,pane,height,C.panel,C.deep)
        local size=math.min(pane-26,height-122)
        local ax,ay=left+math.floor((pane-size)/2),top+13
        bevel(ax-2,ay-2,size+4,size+4,C.line,C.black,1)
        rect(ax,ay,size,size,C.deep)
        local ready=prefs.thumbnails=='yes' and prefs.library_covers=='yes'
            and X.thumb({path=e.path,library_preview=true,silent_preview=true},ax,ay,size,size,'library-square')
        if not ready then icon(ax+size/2,ay+size/2,'music',C.pearl,C.deep,math.min(78,size*.6)) end
        local clip={left+8,ay+size+5,left+pane-8,bottom-4}
        local title=e.values and joined(e.values.TITLE) or file
        local artist=e.values and joined(e.values.ARTIST)
        X.label(left+pane/2,ay+size+22,title,15,C.pearl,5,'KAIRO_MEDIA_EN',clip,false,true)
        X.label(left+pane/2,ay+size+44,artist or format,12,C.mute,5,'KAIRO_MEDIA_EN',clip,false,true)
        local album=e.values and joined(e.values.ALBUM)
        if album and height-size>133 then
            X.label(left+pane/2,ay+size+65,album,12,C.mute,5,'KAIRO_MEDIA_EN',clip,false,true)
        end
        rect(left+12,bottom-39,pane-24,1,C.line)
        X.label(left+pane/2,bottom-20,format..'   /   '..tr('ファイルタグ','File tags'),11,C.jade,5,EN,clip,false,true)
        left=left+pane+17
    end
    local width=right-left
    local head=height>=290 and 55 or 43
    X.label(left+2,top+11,file,15,C.pearl,4,'KAIRO_MEDIA_EN',{left,top,right,top+23},false,true)
    local lines=X.wrap_readable(note,width-8,11,EN,false)
    for i=1,math.min(3,#lines) do
        X.label(left+2,top+31+(i-1)*15,lines[i],11,color,4,EN,{left,top+20,right,bottom},false,true)
    end
    head=head+15*math.min(2,#lines-1)
    rect(left,top+head-7,width,1,C.line)
    if e.phase=='review' then
        local label=math.min(142,math.floor(width*.29))
        X.label(left+label+9,top+head+9,tr('現在','Current'),11,C.mute,4,EN)
        X.label(left+label+(width-label)/2+9,top+head+9,tr('変更後','New value'),11,C.jade,4,EN)
        head=head+23
    end
    if #rows==0 then
        local info=X.dirname(e.path)
        X.row_surface(left,top+head,width,math.min(66,height-head),C.panel,C.deep)
        X.label(left+12,top+head+24,info,12,C.mute,4,'KAIRO_MEDIA_EN',{left+6,top+head,right-8,bottom},false,true)
    else
        local space=height-head
        local count=math.min(#rows,math.max(1,math.floor(space/30)))
        local pitch=math.min(52,math.floor(space/count))
        local scroll=count<#rows
        local function scroll_to(v)
            offset=clamp(v,0,#rows-count);sel=clamp(sel,offset+1,offset+count);changed()
        end
        offset=clamp(offset,0,#rows-count)
        X.list_geometry={mode=mode,x=left,y=top+head+shift,w=width,h=space,
            count=count,step=1,scroll=function(d) scroll_to(offset+d) end}
        for n=1,count do
            local i=offset+n
            draw_field(e,rows[i],i,left,top+head+(n-1)*pitch,width-(scroll and 12 or 0),pitch-4)
        end
        if scroll then X.scrollbar('scroll-list',left,right-8,top+head,space,#rows,count,offset,scroll_to) end
    end
    local buttons=X.tag_editor_buttons()
    if #buttons>0 then X.role_soft(x+14,y+h-45,w-28,buttons,34,nil,true) end
end

for english,localized in pairs(portuguese) do
    if X.translations_pt and not X.translations_pt[english] then X.translations_pt[english]=localized end
    local upper=english:upper()
    if X.translations_pt_caps and not X.translations_pt_caps[upper] then X.translations_pt_caps[upper]=localized end
end
list_names['tag-editor']={'タグを編集','EDIT TAGS'}
