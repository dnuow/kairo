local S=X.soulseek
local search_row={}
local include_row={key='include_words',id='soulseek-action-include',label='Include',hint='All words'}
local exclude_row={key='exclude_words',id='soulseek-action-exclude',label='Exclude',hint='Any word'}
local search_page='soulseek'
local folder_page='soulseek-folder'
local downloads_page='soulseek-downloads'
local connection_page='soulseek-connection'
local transfer_page='soulseek-transfer'
local share_page='soulseek-share'
local cancel_page='soulseek-cancel-download'
local sign_out_page='soulseek-sign-out'
local sign_in_page='soulseek-sign-in'
local sign_in_fields={
    {id='username',label='Username'},
    {id='password',label='Password',secure=true},
}
local transfer_anchors={}
local format_picker={}
list_names[search_page]={'ソウルシーク','Soulseek'}
list_names[folder_page]={'公開フォルダー','Peer folder'}
list_names[downloads_page]={'ダウンロード','Downloads'}
list_names[share_page]={'フォルダーの共有','Folder sharing'}
list_names[cancel_page]={'ダウンロードの中止','Cancel downloads'}
list_names[transfer_page]={'転送の詳細','Transfer details'}
list_names[connection_page]={'接続','Connection'}
list_names[sign_out_page]={'サインアウト','Sign out'}
list_names[sign_in_page]={'サインイン','Sign in'}

local focus_sign_in
local function submit_sign_in()
    local login=S.sign_in
    if not login then return end
    local username=login.username:match('^%s*(.-)%s*$')
    if username=='' or login.password=='' then
        login.error='Enter both your Soulseek username and password.'
        focus_sign_in(username=='' and 1 or 2)
        return
    end
    local credentials={username=username,password=login.password}
    back()
    X.soulseek_connect(true,credentials)
end
focus_sign_in=function(i)
    local login=S.sign_in
    if not login then return end
    login.focus=i
    local field=sign_in_fields[i]
    if field then
        X.collection_focus=nil
        X.inline_begin(field,login[field.id],function()
            if i==1 then focus_sign_in(2) else submit_sign_in() end
        end,255,function(value) login[field.id]=value;login.error=nil end,nil,back,field.secure)
        X.settings_search_anchor=nil
    else
        X.settings_search_finish()
        X.collection_focus='soft'..(i-2)
    end
    dirty=true
end
function X.soulseek_sign_in_tab(step)
    if not S.sign_in then return end
    input_mode='keyboard';hover_id=nil
    focus_sign_in((S.sign_in.focus-1+step)%4+1)
end
local function open_sign_in()
    set_mode(sign_in_page)
    S.sign_in={username='',password=''}
    focus_sign_in(1)
end

local function tracks(n)
    return tostring(n)..' '..X.ui_text(n==1 and 'track' or 'tracks')
end
local function size(bytes)
    if bytes>=1024^3 then return ('%.1f GB'):format(bytes/1024^3) end
    if bytes>=1024^2 then return ('%.1f MB'):format(bytes/1024^2) end
    return ('%d KB'):format(math.max(1,math.ceil(bytes/1024)))
end
local phases={complete='Download complete',active='Downloading',remote='Waiting for peer',
    waiting='Waiting to start',retry='Retry scheduled',failed='Download failed',
    cancelled='Cancelled',paused='Download paused',rejected='Could not queue'}
local function remove_entry(job)
    if not X.soulseek_removable(job) then return end
    S.cancel_transfer={job=job,title=job.title,remove=true}
    set_mode(cancel_page)
end
local function transfer_row(job)
    local state=S.download_status[job.id]
    local row={job=job,title=job.title,key='Details',fn=function() X.soulseek_open_transfer(job) end}
    if job.imported then
        row.sub=X.ui_text('Added to Library')
        if job.imported_count and job.imported_count<job.requested then
            row.sub=row.sub..'  ·  '..job.imported_count..'/'..job.requested
        end
    elseif not state then row.sub=X.ui_text('Checking downloads…')
    elseif state.error then row.sub=X.ui_text(state.error)
    else
        local done=state.finished+state.failed+state.cancelled>=job.requested
        local terminal=state.failed==job.requested and 'Download failed' or state.failed>0 and 'Some downloads failed'
            or state.cancelled>0 and (state.finished>0 and 'Some downloads cancelled' or 'Cancelled') or 'Download complete'
        local status=done and terminal or state.active>0 and 'Downloading' or state.remote>0 and 'Waiting for peer'
            or state.retry>0 and 'Retry scheduled' or state.paused>0 and 'Download paused' or 'Waiting to start'
        row.sub=X.ui_text(status)..'  ·  '..state.finished..'/'..job.requested
        if state.ready>0 then row.sub=row.sub..'  ·  '..state.ready..' '..X.ui_text('ready to add') end
        row.progress=not done and state.size>0 and state.bytes/state.size or nil
    end
    if state and not state.error and state.failed>0 then
        for _,file in ipairs(state.files) do
            if file.phase=='failed' or file.phase=='rejected' then
                row.sub=row.sub..'  ·  '..X.ui_text(file.reason or 'Could not queue')
                break
            end
        end
    end
    return row
end
local transfer_labels={
    pause={'Pause download','Pause pending tracks'},
    resume={'Resume download','Resume paused tracks'},
    cancel={'Cancel download','Cancel pending tracks'},
    retry={'Retry download','Retry unsuccessful tracks'},
}

local function transfer_choices(job,file)
    local remote=file and file.remote
    local items={}
    local function option(label,fn)
        items[#items+1]={label=X.ui_text(label),fn=function() X.dropdown=nil;dirty=true;fn() end}
    end
    for _,action in ipairs(X.soulseek_transfer_options(job,file)) do
        local command=action
        option(transfer_labels[command][file and 1 or 2],function()
            if command=='cancel' then
                S.cancel_transfer={job=job,remote=remote,title=file and file.name or job.title}
                set_mode(cancel_page)
                if input_mode=='keyboard' then X.collection_focus='soft1' end
            else X.soulseek_control_transfer(job,remote,command) end
        end)
    end
    if not remote then
        if S.config and S.config.managed and job.folder and utils.file_info(job.folder) then
            option('Share on Soulseek',function() X.soulseek_share_folder(job.folder) end)
        end
        option('Open album folder',function()
            if utils.file_info(job.folder) then X.open_folder(job.folder)
            else X.soulseek_show_download_folder() end
        end)
    end
    return items
end
local function open_transfer_menu(job,file)
    local remote=file and file.remote
    local anchor=transfer_anchors[remote or false]
    if not anchor then return end
    local items=transfer_choices(job,file)
    if #items==0 then return end
    X.dropdown={row={transfer_menu=true,remote=remote},x=anchor.x,y=anchor.y,w=anchor.w,h=anchor.h,
        items=items,sel=1,offset=0,vis=#items}
    dirty=true
end

local function track_row(job,file)
    local added=job.imported or (job.imported_files or {})[file.remote]
    local phase=file.phase=='complete' and added and 'Added to Library' or file.local_status or phases[file.phase]
    local sub=X.ui_text(phase)
    if file.reason then sub=sub..'  ·  '..X.ui_text(file.reason) end
    local progress
    if file.phase=='active' then
        if file.size>0 then
            progress=math.min(1,math.max(0,file.bytes/file.size))
            sub=sub..'  ·  '..math.floor(100*progress)..'%'
        end
        if file.speed and file.speed>0 then sub=sub..'  ·  '..size(file.speed)..'/s' end
    elseif file.phase=='remote' and file.position and file.position>0 then
        sub=sub..'  ·  #'..file.position
    end
    if file.size>0 then sub=sub..'  ·  '..size(file.size) end
    local row={title=file.name,sub=sub,progress=progress,remote=file.remote}
    if #X.soulseek_transfer_options(job,file)>0 then
        row.key='Actions'
        row.fn=function() open_transfer_menu(job,file) end
    end
    return row
end
-- Count and scroll the source arrays directly. Only format rows that are
-- visible or activated, so queue state and localization are always current.
function X.soulseek_items()
    if mode==folder_page and S.folder then return S.folder.files end
    if mode==downloads_page then return X.soulseek_downloads() end
    if mode==transfer_page and S.transfer then
        local state=S.download_status[S.transfer.id]
        return state and state.files or {}
    end
    if mode==search_page and S.configured then return S.visible_results end
end

function X.soulseek_rows(first,last,items)
    local rows={}
    if mode==downloads_page or mode==transfer_page and S.transfer then
        local source=items or X.soulseek_items()
        for i=first or 1,math.min(last or #source,#source) do
            rows[i]=mode==downloads_page and transfer_row(source[i]) or track_row(S.transfer,source[i])
        end
    elseif mode==folder_page and S.folder then
        local folder=S.folder
        for i=first or 1,math.min(last or #folder.files,#folder.files) do
            local item=folder.files[i]
            local queued=folder.queued and folder.queued[item.filename]
            local display=item.name:gsub('%.%w+$','')
            local track,rest=display:match('^(%d%d?%d?)[%s%.%-_]+(.+)$')
            if track and tonumber(track)==i and rest then display=rest end
            local format,bytes=item.ext:upper(),size(item.size)
            rows[i]={title=item.name,display=display,sub=format..'  ·  '..bytes,
                format=format,bytes=bytes,duration=item.duration,queued=queued,
                path=item.filename,key=queued and 'Queued' or S.sending==item.filename and 'Loading…' or 'Download',
                fn=function()
                    if queued then X.soulseek_open_downloads()
                    elseif not S.queueing then X.soulseek_download(folder,{item},true) end
                end}
        end
    elseif mode==search_page and S.configured then
        local results=S.visible_results
        for i=first or 1,math.min(last or #results,#results) do
            local found=results[i]
            if not found.codec then
                local formats={}
                for format in pairs(found.formats) do formats[#formats+1]=format end
                table.sort(formats)
                found.codec=table.concat(formats,' / ')
            end
            local availability=found.free_slot and X.ui_text('Free slot')
                or found.queue_length and (X.ui_text('Peer queue')..' '..found.queue_length)
            local codec=found.codec
            local matches=#found.files..' '..X.ui_text(#found.files==1 and 'match' or 'matches')
            rows[i]={title=found.title,sub=found.username..'  ·  '..matches..'  ·  '..codec
                    ..(availability and ('  ·  '..availability) or ''),
                peer=found.username,codec=codec,free=found.free_slot,slot=availability,matches=matches,
                path=found.folder,key='View folder',fn=function() X.soulseek_open_folder(found) end}
        end
    end
    return rows
end

local function clear_search_focus()
    S.draft=nil
    X.collection_focus=nil
end
function X.soulseek_cancel_search_edit()
    local entry=X.inline_setting
    if not entry or (entry.row~=search_row and entry.row~=include_row and entry.row~=exclude_row) then return false end
    X.settings_search_finish()
    if entry.on_cancel then entry.on_cancel() end
    return true
end
function X.soulseek_search_prompt()
    if mode~=search_page or not S.configured or X.dialog or X.editing then return end
    X.collection_focus='soulseek-action-field'
    X.inline_begin(search_row,S.draft or S.query,X.soulseek_submit,256,function(text) S.draft=text end,
        X.ui_text('Search by artist or album'),clear_search_focus)
end
local function draw_search_field(x,y,w,h)
    local id='soulseek-action-field'
    local active=X.inline_setting and X.inline_setting.row==search_row
    local value=S.draft or S.query
    local focus=tween(id,(active or focused(id,false)) and 1 or 0)
    bevel(x,y,w,h,mix(C.deep,C.jade,.12*focus),mix(C.panel,C.jade,.16*focus),'search_inset')
    local clear_w=(value~='' or S.query~='') and 29 or 0
    local text_w=w-clear_w
    if not X.inline_field(search_row,x+3,y+2,text_w-5,h-4,true) then
        local text=value~='' and value or X.ui_text('Search by artist or album')
        X.label(x+10,y+h/2,text,15,value~='' and C.pearl or C.mute,4,EN,{x+8,y,x+text_w-5,y+h},false,true)
    end
    hit(id,x,y,text_w,h,function(px)
        if active then X.text_field_click(X.inline_setting.geometry,px) else X.soulseek_search_prompt() end
    end)
    if clear_w>0 then
        local clear='soulseek-action-clear'
        local a=tween(clear,focused(clear,false) and 1 or 0)
        X.hover_coat(x+text_w,y+3,clear_w-3,h-6,C.chrome,C.panel,a*.55)
        X.label(x+text_w+clear_w/2-1,y+h/2+X.press_feedback(clear),'×',18,mix(C.mute,C.pearl,a),5,EN)
        hit(clear,x+text_w,y,clear_w,h,function()
            X.soulseek_clear_search()
            X.soulseek_search_prompt()
        end)
    end
end
local function submit_field()
    local entry=X.inline_setting
    if entry and (entry.row==include_row or entry.row==exclude_row) then X.settings_search_finish() end
    if entry and entry.row==search_row then
        X.settings_search_finish()
        X.soulseek_submit(entry.text)
    elseif (S.draft or S.query)~='' then X.soulseek_submit(S.draft or S.query)
    else X.soulseek_search_prompt() end
end
local function set_words(row,text)
    if row==include_row then X.soulseek_filter_words(text,S.exclude_words)
    else X.soulseek_filter_words(S.include_words,text) end
end
local function edit_words(row)
    local original=S[row.key]
    local function update(text) set_words(row,text) end
    X.collection_focus=row.id
    X.inline_begin(row,original,update,128,update,X.ui_text(row.hint),function()
        update(original)
        X.collection_focus=nil
    end)
end
local function draw_word_field(row,x,y,w)
    local h=28
    local value=S[row.key]
    local active=X.inline_setting and X.inline_setting.row==row
    local focus=tween(row.id,(active or focused(row.id,false)) and 1 or 0)
    local accent=row==include_row and C.jade or C.amber
    local ink=value:find('%S') and accent or C.pearl
    local label=X.ui_text(row.label)
    local label_w=math.min(math.floor(w*.38),math.ceil(X.text_width(label,13,EN))+20)
    local clear_w=value~='' and 26 or 0
    local right=x+w-clear_w
    bevel(x,y,w,h,mix(C.deep,accent,.10*focus),mix(C.panel,accent,.16*focus),'search_inset')
    X.label(x+9,y+h/2,label,13,ink,4,EN,{x+6,y,x+label_w-4,y+h},false,true)
    rect(x+label_w,y+6,1,h-12,C.line)
    local start=x+label_w+2
    if not X.inline_field(row,start,y+1,right-start-1,h-2,true) then
        X.label(start+8,y+h/2,value~='' and value or X.ui_text(row.hint),14,
            value~='' and C.pearl or C.mute,4,EN,{start+5,y,right-5,y+h},false,true)
    end
    hit(row.id,x,y,w-clear_w,h,function(px)
        if active and X.inline_setting and X.inline_setting.row==row and px and px>=start then
            X.text_field_click(X.inline_setting.geometry,px)
        else edit_words(row) end
    end)
    if clear_w>0 then
        local id=row.id..'-clear'
        local hot=tween(id,focused(id,false) and 1 or 0)
        X.hover_coat(right,y+3,clear_w-3,h-6,C.chrome,C.panel,hot*.55)
        X.label(right+clear_w/2-1,y+h/2+X.press_feedback(id),'×',18,mix(C.mute,C.pearl,hot),5,EN)
        hit(id,right,y,clear_w,h,function()
            X.settings_search_finish()
            set_words(row,'')
            X.collection_focus=row.id
        end)
    end
end
local function switch_page(target)
    if mode==target or (target==connection_page and mode==search_page and not S.configured) then return end
    if mode==transfer_page then back() end
    if mode~=search_page and mode~=target then back() end
    if target==downloads_page then X.soulseek_open_downloads()
    elseif target==connection_page then set_mode(connection_page);X.soulseek_check_connection()
    elseif target==search_page and mode~=search_page then set_mode(search_page) end
end
local function disabled_control(x,y,w,h,text,sz)
    bevel(x,y,w,h,mix(C.deep,C.panel,.36),C.line,1)
    X.label(x+w/2,y+h/2,text,sz,C.mute,5,EN,{x+2,y,x+w-2,y+h},false,true)
end
-- One recessed strip, with a single seated key for the current choice.
local function segment(id,x,y,w,h,text,selected,enabled,fn,sz)
    local hot=enabled and focused(id,false)
    local amount=tween(id,hot and 1 or 0)
    local sink=enabled and X.press_feedback(id)>.35 and 1 or 0
    local fg=enabled and C.pearl or C.mute
    if selected then
        local top=mix(C.chrome,C.jade,.43+amount*.18)
        local bottom=mix(C.panel,C.jade,.38+amount*.20)
        bevel(x,y+sink,w,h-sink,top,bottom,sink>0 and 'inset' or 'satin')
        fg=X.legible(mix(top,bottom,.5))
    elseif enabled then
        X.hover_coat(x,y,w,h,C.chrome,C.panel,amount*.6)
    end
    X.label(x+w/2,y+h/2+sink,text,sz,fg,5,EN,{x+3,y,x+w-3,y+h},false,true)
    if enabled then hit(id,x,y,w,h,fn) end
end
local function draw_tabs(x,y,w,h)
    local active=(mode==folder_page and search_page) or (mode==transfer_page and downloads_page) or mode
    if mode==search_page and not S.configured then active=connection_page end
    local tabs={
        {search_page,'検索','Search',S.configured},
        {downloads_page,'ダウンロード','Downloads',S.config~=nil},
        {connection_page,'接続','Connection',true},
    }
    bevel(x,y,w,h,C.deep,C.panel,'inset')
    for i,tab in ipairs(tabs) do
        local left=math.floor(x+2+(i-1)*(w-4)/#tabs+.5)
        local right=math.floor(x+2+i*(w-4)/#tabs+.5)
        segment('soulseek-action-tab-'..i,left,y+2,right-left,h-4,X.language_text(tab[2],tab[3]),
            active==tab[1],tab[4],function() switch_page(tab[1]) end,15)
    end
end
local function pane(x,y,w,h)
    local bg=mix(C.deep,C.panel,.28)
    rect(x,y,w,h,bg)
    return bg
end
local function draw_connection(left,top,width,bottom)
    local can_set_up=S.managed_setup and (not S.config or S.config.managed)
    local state=S.connection_status or (S.configured and (can_set_up and 'Connected to Soulseek' or 'External Soulseek connection')
        or (can_set_up and 'Sign in to Soulseek' or 'Configure local slskd first'))
    if not S.configured then
        local form_width=math.min(width,580)
        left=left+math.floor((width-form_width)/2)
        width=form_width
        top=top+math.max(0,math.floor((bottom-top-137)/2))
    end
    X.deck_heading(left,top,width,X.ui_text('Connection'),X.ui_text('Connection'))
    local height=math.min(bottom-top-25,S.configured and 202 or 112)
    local y=top+25
    pane(left,y,width,height)
    local pad=12
    local rx,rw=left+pad,width-pad*2
    local bw=math.min(179,math.floor(rw*.43))
    local ax=rx+rw-bw
    local sign_out=X.soulseek_can_sign_out()
    local heading_right=sign_out and ax-9 or rx+rw
    local heading=S.setup_bytes and S.setup_bytes>0 and (X.ui_text('Downloading')..'  ·  '..size(S.setup_bytes)) or X.ui_text(state)
    X.label(rx,y+18,heading,14,S.configured and C.jade or C.pearl,4,EN,{rx,y,heading_right,y+36},true,true)
    if sign_out then
        button('soulseek-action-sign-out',ax,y+5,bw,27,'サインアウト','Sign out',function()
            set_mode(sign_out_page)
            if input_mode=='keyboard' then X.collection_focus='soft1' end
        end)
    end
    local detail
    if S.connecting and not S.config then detail='First setup downloads about 55 MB. You can keep listening.'
    elseif S.connecting then detail='You can return to playback while Soulseek connects.'
    elseif can_set_up then
        detail=S.configured and 'KAIRO reconnects when you open Soulseek.' or 'Use your Soulseek login, or choose a username and password if you are new.'
    else detail='Use a local slskd instance and its API key.' end
    local account=S.configured and S.config and S.config.username
    if S.connecting then detail=X.ui_text(detail)
    elseif account then
        detail=X.ui_text('Signed in as')..'  ·  '..account
    elseif S.library_query and not S.configured then
        detail=X.ui_text('Search after connecting')..'  ·  '..S.library_query
    else detail=X.ui_text(detail) end
    local line_y=y+33
    local detail_size=account and 12 or 11
    for _,line in ipairs(X.wrap_readable(detail,rw,detail_size,EN,false)) do
        if line_y+13>y+height-40 then break end
        txt(rx,line_y,line,detail_size,account and C.pearl or C.mute,7,EN,{rx,line_y,rx+rw,line_y+14},false,true)
        line_y=line_y+14
    end
    if S.configured and S.config then
        local c=S.config
        local editable=c.managed
        local dy=math.max(line_y+4,y+61)
        local tr=editable and ax-9 or rx+rw
        X.label(rx,dy,X.ui_text('Download location'),10,C.jade,7,EN,{rx,dy,tr,dy+13},false,true)
        local location=(X.soulseek_cache_label and X.soulseek_cache_label(c.dir)) or c.dir or X.ui_text('Unknown')
        X.label(rx,dy+16,location,11,C.pearl,7,EN,{rx,dy+14,tr,dy+31},false,true)
        if editable and not S.changing_folder then
            button('soulseek-action-download-folder',ax,dy,bw,30,'保存先を変更','Change folder…',
                X.soulseek_change_download_folder,false,nil,1,nil,.20,nil,'framed')
        elseif S.changing_folder then
            X.label(ax+bw/2,dy+15,X.ui_text('Changing folder…'),10,C.mute,5,EN,{ax,dy,ax+bw,dy+30},false,true)
        end

        local sy=dy+48
        X.divider(rx,sy-8,rw)
        local external=c.has_shares and 'Shared folders managed by slskd' or 'No folder shared'
        local shared=(X.soulseek_cache_label and X.soulseek_cache_label(c.share)) or c.share or X.ui_text(external)
        X.label(rx,sy,X.ui_text('Shared folder'),10,C.jade,7,EN,{rx,sy,tr,sy+13},false,true)
        X.label(rx,sy+16,shared,11,C.pearl,7,EN,{rx,sy+14,tr,sy+31},false,true)
        if editable and not S.changing_share then
            button('soulseek-action-shared-folder',ax,sy,bw,30,'共有先を選択','Choose share…',
                function() X.soulseek_choose_share(false) end,false,nil,1,nil,.20,nil,'framed')
            if c.share or c.scan_needed then
                local action_width=math.floor((bw-5)/2)
                button('soulseek-action-rescan-share',ax,sy+35,action_width,27,'再スキャン','Rescan',
                    X.soulseek_rescan_share,false,nil,1,nil,.20,nil,'compact')
                if c.share then
                    button('soulseek-action-remove-share',ax+action_width+5,sy+35,bw-action_width-5,27,'共有停止','Stop sharing',
                        function() X.soulseek_choose_share(true) end,false,nil,1,nil,.20,nil,'compact_inset')
                end
            end
        elseif S.changing_share then
            X.label(ax+bw/2,sy+14,X.ui_text('Updating share…'),10,C.mute,5,EN,{ax,sy,ax+bw,sy+29},false,true)
        end
    end
    if can_set_up and not S.configured and not S.connecting and not S.signing_out then
        local id='soulseek-action-sign-in'
        local by,bw=y+height-38,math.min(144,rw)
        local focus=tween(id,focused(id,false) and 1 or 0)
        local sink=X.press_feedback(id)>.35 and 1 or 0
        local top=mix(mix(C.panel,C.chrome,.60),C.jade,.22*focus)
        local bottom=mix(C.deep,C.chrome,.22+.34*focus)
        bevel(rx,by+sink,bw,31-sink,top,bottom,sink>0 and 'compact_inset' or 'satin')
        local light,base=X.layout.surface(top,bottom)
        local ink=X.legible(mix(light,base,X.layout.surface_position(.5,31)))
        local inset=bw>=116 and X.ui_icon('soulseek',rx+19,by+15+sink,18,ink=='000000',ink) and 27 or 0
        X.key_caption(rx+inset,by,bw-inset,31,'サインイン','Sign in',ink,sink)
        hit(id,rx,by,bw,31,open_sign_in)
    end
end
local function view_mode()
    return prefs.soulseek_view or 'List'
end
local function row_key()
    return mode==folder_page and 'soulseek_folder_rows' or 'soulseek_result_rows'
end
local function set_view(view)
    -- The view is shared by search and folder pages. A manual density
    -- only applies to the current preset, never to a different layout.
    if view~=view_mode() then
        prefs.soulseek_result_rows=nil
        prefs.soulseek_folder_rows=nil
    elseif not prefs[row_key()] then return end
    prefs[row_key()]=nil
    prefs.soulseek_view=view
    S.align_selection=true;save_prefs();dirty=true
end
local function cycle_view()
    set_view(({List='Details',Details='Compact',Compact='List'})[view_mode()] or 'List')
end
-- Keep each preset readable even at its highest manual row count.
-- A resize only clamps the displayed count, leaving the preference intact.
local presets={
    Compact={pitch=25,minimum=24},
    List={pitch=34,minimum=28},
    Details={pitch=42,minimum=39},
}
local function density(body)
    local key=row_key()
    local preset=presets[view_mode()] or presets.List
    local available=math.max(1,body-8)
    local maximum=X.layout.capacity(available,preset.minimum)
    local automatic=X.layout.capacity(available,preset.pitch)
    local wanted=tonumber(prefs[key])
    local count=clamp(math.floor(wanted or automatic),math.min(3,maximum),maximum)
    return key,count,maximum,math.min(view_mode()=='Details' and 54 or 46,available/count),not wanted
end
local function row_controls(x,y,width,total,key,count,maximum,auto)
    local minimum=math.min(3,maximum)
    local function change(n)
        prefs[key]=n
        offset=clamp(offset,0,math.max(0,total-(n or count)))
        sel=clamp(sel,1,math.max(total,1))
        S.align_selection=true
        save_prefs();dirty=true
    end
    local step=math.min(31,math.floor(width*.20))
    local auto_w=math.floor(width*.29)
    local field=width-step*2-auto_w-10
    bevel(x,y,width,28,C.deep,C.panel,'inset')
    local function adjust(id,left,delta,sign)
        local action='soulseek-action-'..id
        local enabled=count+delta>=minimum and count+delta<=maximum
        local ink,sink=mix(C.mute,C.deep,.32),0
        if enabled then
            local amount=tween(action,focused(action,false) and 1 or 0)
            X.hover_coat(left,y+2,step,24,C.chrome,C.panel,amount*.48)
            ink=mix(C.pearl,C.lcd,amount)
            sink=X.press_feedback(action)
            hit(action,left,y,step,28,function() change(count+delta) end)
        end
        X.label(left+step/2,y+14+sink,sign,19,ink,5,EN)
    end
    local label=X.ui_text('Rows')..'  '..count
    if X.text_width(label,13,EN)>field-4 then label=tostring(count) end
    adjust('less',x+2,-1,'−')
    X.label(x+2+step+field/2,y+14,label,13,C.pearl,5,EN,{x+2+step,y,x+2+step+field,y+28},false,true)
    adjust('more',x+2+step+field,1,'+')
    -- Auto is a reset action, not a second selected preset.
    segment('soulseek-action-auto',x+width-auto_w-2,y+2,auto_w,24,X.ui_text('Auto'),false,not auto,function() change(nil) end,13)
end
local function row_context(index,item,row,transfer)
    local page=mode
    local function current()
        if mode~=page or page==transfer_page and transfer~=S.transfer then return false end
        local live=(X.soulseek_items() or {})[index]
        if page==transfer_page then return live and live.remote==item.remote end
        return live==item
    end
    if not current() then return {} end
    local actions={}
    local function add(title,fn)
        actions[#actions+1]={title=title,enabled=current,fn=function()
            if current() then sel=index;fn() end
        end}
    end
    if page~=transfer_page and row.fn then add(row.key,row.fn) end
    if page==downloads_page or page==transfer_page then
        local job=row.job or transfer
        for _,option in ipairs(transfer_choices(job,page==transfer_page and item or nil)) do
            add(option.label,option.fn)
        end
        if row.job and X.soulseek_removable(job) then
            add('Remove from list',function() if X.soulseek_removable(job) then remove_entry(job) end end)
        end
    end
    return actions
end

local function draw_rows(rows,left,top,width,body,count,pitch)
    local backdrop=pane(left,top,width,body)
    local view=(mode==search_page or mode==folder_page) and view_mode() or 'List'
    X.layout.list(left,top,width,body,#rows,count,S.align_selection)
    S.align_selection=nil
    if #rows==0 then
        local msg
        if mode==downloads_page then msg='Downloads started in KAIRO will appear here.'
        elseif mode==search_page and S.query=='' then msg='Search for an artist or album, then open a result to browse the peer folder.' end
        if msg then
            local downloads=mode==downloads_page
            X.empty_pane(left,top,width,body,downloads and 'transfers' or 'search',
                downloads and X.language_text('ダウンロードはありません','No downloads yet') or X.language_text('検索','Search'),X.ui_text(msg))
        end
    end
    local visible=X.soulseek_rows(offset+1,offset+count,rows)
    local row_width=width-10-X.layout.scroll_gutter(#rows,count,8)
    for j=1,math.min(count,#rows-offset) do
        local i=offset+j
        local v=visible[i]
        local id='soulseek-row'..i
        local rx,ry,rw=left+5,top+4+(j-1)*pitch,row_width
        local rh=math.min(pitch-3,body-8)
        local selected=sel==i
        local browsing=mode==search_page or mode==folder_page
        local fg,muted
        if browsing then
            local hot=focused(id,selected)
            local active=selected or hot
            local bg=mix(C.deep,C.chrome,i%2==0 and .22 or .08)
            if active then bg=mix(bg,C.jade,hot and .26 or .16) end
            rect(rx,ry,rw,rh,bg)
            X.row_edges(rx,ry,rw,rh,.7)
            X.divider(rx,ry+rh,rw)
            fg=C.pearl;muted=active and C.jade or mix(C.mute,C.pearl,.32)
        else
            local hot=focused(id,selected) or hover_id=='soulseek-remove'..i or hover_id=='soulseek-row-action'..i
            local amount=tween(id,hot and 1 or 0)
            local bg=mix(backdrop,selected and C.jade or C.chrome,(selected and .11 or 0)+amount*.08)
            if selected or amount>.01 then rect(rx,ry,rw,rh,bg) end
            fg=X.legible(bg)
            muted=mix(fg,bg,.21)
        end
        -- Blend the whole painted row even when its right action has a separate hit target.
        local first_hit=X.blend_targets and #hits+1
        local separate=v.key and mode~=search_page and mode~=downloads_page
        local reserve=v.key and math.min(rw*.35,math.max(91,X.text_width(X.ui_text(v.key),14,EN,false)+26)) or 0
        local remove_w=v.job and X.soulseek_removable(v.job) and 38 or 0
        local right=rx+rw-reserve-10-remove_w
        if browsing then
            local mid=ry+rh/2
            local first=rx+10
            if rw>=465 then
                X.label(first,mid,('%02d'):format(i),11,selected and C.jade or C.mute,4,NUM,{rx,ry,first+34,ry+rh},false,true)
                first=first+36
            end
            local detail=view=='Details' and rh>=36 and mode==search_page and v.path and v.path~=''
            local two=mode==search_page and rh>=34 and view~='Compact'
            local split=right-math.min(mode==folder_page and 178 or 295,(right-first)*.47)
            if mode==search_page and rw>=535 then
                local space=right-first
                local peer=first+space*.44
                local matches=first+space*.64
                local codec=first+space*.77
                local slot=first+space*.87
                local function field(x,edge,text,color,sz)
                    X.label(x,mid,text,sz or 13,color,4,EN,{x,ry,edge-5,ry+rh},false,true)
                end
                X.label(first,detail and ry+rh*.29 or mid,v.title,15,fg,4,'KAIRO_MEDIA_EN',{first,ry,peer-7,ry+rh},false,true)
                if detail then X.label(first,ry+rh*.74,v.path,12,muted,4,'KAIRO_MEDIA_EN',{first,ry,peer-7,ry+rh},false,true) end
                field(peer,matches,v.peer,muted)
                field(matches,codec,v.matches,fg)
                field(codec,slot,v.codec,muted)
                field(slot,right,v.slot or '—',v.free and C.jade or C.mute,12)
            elseif mode==folder_page and rw>=430 then
                local show_time=view=='Details' and rw>=565
                local meta=math.min(show_time and 236 or 174,(right-first)*.44)
                split=right-meta
                X.label(first,mid,rw>=465 and v.display or v.title,14,fg,4,'KAIRO_MEDIA_EN',{first,ry,split-6,ry+rh},false,true)
                if show_time then X.label(split,mid,v.duration and clock(v.duration) or '—',12,muted,4,NUM,{split,ry,split+meta*.30,ry+rh},false,true) end
                local format_x=show_time and split+meta*.30 or split
                X.label(format_x,mid,v.format,12,muted,4,EN,{format_x,ry,split+meta*.60,ry+rh},false,true)
                X.label(right-6,mid,v.bytes,12,fg,6,NUM,{split+meta*.60,ry,right,ry+rh},false,true)
            else
                local edge=two and not detail and right or split-6
                X.label(first,two and ry+rh*.29 or mid,v.title,two and 14 or 13,fg,4,'KAIRO_MEDIA_EN',{first,ry,edge,ry+rh},false,true)
                if detail then
                    X.label(first,ry+rh*.74,v.path,11,muted,4,'KAIRO_MEDIA_EN',{first,ry,split-6,ry+rh},false,true)
                end
                local sx=two and not detail and first or split
                X.label(sx,two and not detail and ry+rh*.74 or mid,v.sub,12,muted,4,EN,{sx,ry,right,ry+rh},false,true)
            end
        else
            X.label(rx+10,ry+rh*.33,v.title,14,fg,4,'KAIRO_MEDIA_EN',{rx+8,ry,right,ry+rh},false,true)
            X.label(rx+10,ry+rh*.73,v.sub,12,muted,4,EN,{rx+8,ry,right,ry+rh},false,true)
        end
        if v.progress then
            rect(rx+4,ry+rh-3,rw-8,2,C.deep)
            rect(rx+4,ry+rh-3,(rw-8)*v.progress,2,C.jade)
        end
        if v.key then
            if separate then
                local action='soulseek-row-action'..i
                local ax=rx+rw-reserve-4
                local bh=math.min(26,rh-2)
                local by=ry+(rh-bh)/2
                local bfg,sink=X.micro_key_face(action,ax,by,reserve,bh-1,false,v.queued and 'compact_inset' or 'compact')
                if v.key=='Actions' then X.icon_button_label('dots',ax,by+sink,reserve,bh,X.ui_text(v.key),bfg,false)
                else X.label(ax+reserve/2,ry+rh/2+sink,X.ui_text(v.key),14,bfg,5,EN,{ax+5,ry,ax+reserve-5,ry+rh},false,true) end
                if mode==transfer_page then transfer_anchors[v.remote]={x=ax,y=by,w=reserve,h=bh} end
                hit(action,ax,by,reserve,bh,function() sel=i;v.fn() end,i)
            elseif mode==search_page then
                local bh=math.min(25,rh-2)
                local ax=rx+rw-reserve-4
                local ink=X.selector_face(id,ax,ry+(rh-bh)/2,reserve,bh,selected,focused(id,selected))
                X.label(ax+reserve/2,ry+rh/2,X.ui_text(v.key)..'   ›',13,ink,5,EN,{ax+2,ry,ax+reserve-2,ry+rh},false,true)
            else
                local edge=rx+rw-remove_w
                X.label(edge-9,ry+rh/2,X.ui_text(v.key)..'  ›',12,fg,6,EN,{right+4,ry,edge-6,ry+rh},false,true)
                if remove_w>0 then
                    local action='soulseek-remove'..i
                    local by=ry+(rh-20)/2
                    X.row_glyph(action,'trash',edge+(remove_w-6)/2,ry+rh/2,fg,focused(action,false))
                    hit(action,edge,by-3,remove_w-6,26,function() sel=i;remove_entry(v.job) end,i)
                end
            end
        end
        hit(id,rx,ry,rw-remove_w-(separate and reserve+4 or 0),rh,function()
            sel=i
            if (mode==search_page or mode==downloads_page) and v.fn then v.fn() end
        end,i)
        if X.context_attach then
            local item,transfer=rows[i],S.transfer
            X.context_attach(hits[#hits],function() return row_context(i,item,v,transfer) end)
        end
        if first_hit then X.row_focus_bounds(first_hit,rx,ry,rw,rh) end
    end
    if body>28 then
        X.scrollbar('scroll-soulseek',left,left+width-8,top+4,body-8,#rows,count,offset,function(pos)
            offset=pos;sel=clamp(sel,pos+1,math.min(#rows,pos+count))
        end)
    end
end
local function draw_filters(x,y,w)
    local selected=S.format or 'All formats'
    local wide=w>=580
    local vw=wide and math.min(282,math.floor(w*.43)) or math.min(155,math.floor(w*.29))
    local fw=math.min(167,math.floor((w-vw-12)*.5))
    local aw=math.min(167,w-vw-fw-12)
    local h=25
    local id='soulseek-action-format'
    local open=X.dropdown and X.dropdown.row==format_picker
    local fg=X.selector_face(id,x,y,fw,h,open,focused(id,false))
    local label=X.ui_text(selected)
    local label_x=x+10
    if X.ui_icon('filter',x+16,y+h/2,15,fg=='000000',fg) then label_x=x+28 end
    X.label(label_x,y+h/2,label,14,fg,4,EN,{label_x,y,x+fw-22,y+h},false,true)
    X.choice_arrow(x+fw-12,y+h/2,fg,open)
    hit(id,x,y,fw,h,function()
        if open then X.dropdown=nil;dirty=true;return end
        local items,index={},1
        for i,format in ipairs(X.soulseek_formats) do
            if format==selected then index=i end
            items[#items+1]={label=X.ui_text(format),selected=format==selected,fn=function()
                X.dropdown=nil
                X.soulseek_filter(format,S.free_slot)
            end}
        end
        X.dropdown={row=format_picker,x=x,y=y,w=fw,h=h,items=items,sel=index,offset=0,vis=#items}
        dirty=true
    end)
    local toggle='soulseek-action-availability'
    local tx=x+fw+6
    local sw=math.min(68,math.floor(aw*.42))
    X.setting_switch('availability',tx,y+h/2,sw,h,S.free_slot,function(value)
        X.soulseek_filter(selected,value=='yes')
    end,nil,toggle,aw)
    X.label(tx+sw+7,y+h/2,X.ui_text('Free slots only'),13,C.pearl,4,EN,
        {tx+sw+5,y,tx+aw,y+h},false,true)
    local vx=x+w-vw
    if wide then
        bevel(vx,y,vw,h,C.deep,C.panel,'compact_inset')
        for i,name in ipairs({'List','Details','Compact'}) do
            local l=vx+2+math.floor((i-1)*(vw-4)/3)
            local r=vx+2+math.floor(i*(vw-4)/3)
            segment('soulseek-action-view-'..i,l,y+2,r-l,h-4,X.ui_text(name),view_mode()==name,true,
                function() set_view(name) end,13)
        end
    else
        local view='soulseek-action-view'
        local ink,sink=X.micro_key_face(view,vx,y,vw,h-1,false,'framed')
        X.label(vx+vw/2,y+h/2+sink,X.ui_text(view_mode())..'  ›',13,ink,5,EN,{vx+3,y,vx+vw-3,y+h},false,true)
        hit(view,vx,y,vw,h,cycle_view)
    end
    if X.dropdown and X.dropdown.row==format_picker then
        X.dropdown.x,X.dropdown.y,X.dropdown.w,X.dropdown.h=x,y,fw,h
    end
end
local function draw_share_confirmation()
    local selected=S.share_selection or ''
    local remove=selected==''
    local value=remove and (S.config and S.config.share or '') or selected
    local width=math.min(620,W-60)
    local title=remove and 'Stop sharing this folder?' or 'Share this folder on Soulseek?'
    local status=remove and 'Files will stay on your computer.'
        or 'Soulseek peers can browse and download files in this folder and its subfolders.'
    local replacing=not remove and S.config and S.config.share and S.config.share~=selected
    local location=(X.soulseek_cache_label and X.soulseek_cache_label(value)) or value
    local folder=X.wrap_readable(location,width-32,15,'KAIRO_MEDIA_EN',false)
    local note=X.wrap_readable(X.ui_text(status),width-12,13,EN,false)
    local warning=replacing and X.wrap_readable(X.ui_text('This replaces any folder already shared by KAIRO on Soulseek.'),width-12,13,EN,false) or {}
    local fixed=171+18*(#note+#warning)
    local lines=math.min(#folder,math.max(2,math.floor((H-24-fixed)/20)))
    local wanted=fixed+20*lines
    local w,h=X.menu_size(width+32,wanted,wanted)
    local x,y=frame(w,h,'フォルダーの共有','Folder sharing')
    local left=x+(w-width)/2
    local top=y+54+math.max(0,(h-wanted)/2)
    local block=20*lines+18
    X.label(left+4,top+13,X.ui_text(title),17,C.pearl,4,EN,{left,top,left+width,top+28},false,true)
    local py=top+34
    bevel(left,py,width,block,C.deep,C.line,1)
    X.panel_light(left+1,py+1,width-2,12)
    for i=1,lines do
        local line=folder[i]
        if i==lines and #folder>lines then line='… '..folder[#folder] end
        local ly=py+9+(i-1)*20
        X.label(left+14,ly+10,line,15,C.pearl,4,'KAIRO_MEDIA_EN',{left+8,ly,left+width-10,ly+20},false,true)
    end
    py=py+block+9
    local function explain(list,color)
        for _,line in ipairs(list) do
            X.label(left+5,py+9,line,13,color,4,EN,{left,py,left+width,py+18},false,true)
            py=py+18
        end
    end
    explain(note,C.mute)
    explain(warning,C.amber)
    soft(left,py+10,width,{{'取消','Cancel',back},
        {remove and '共有を停止' or 'フォルダーを共有',remove and 'Stop sharing' or 'Share folder',X.soulseek_apply_share}})
end

local function draw_cancel_confirmation()
    local pending=S.cancel_transfer
    if not pending then return end
    local w,h=X.menu_size(625,212,228)
    local x,y=frame(w,h,pending.remove and '履歴から削除' or 'ダウンロードの中止',pending.remove and 'Remove from Downloads' or 'Cancel downloads')
    local left,width=x+18,w-36
    local title=pending.remove and 'Remove this entry from Downloads?' or pending.remote and 'Cancel this download?' or 'Cancel the pending tracks in this album?'
    X.label(left,y+67,X.ui_text(title),14,C.pearl,4,EN,{left,y+52,left+width,y+82},true,true)
    X.label(left,y+95,pending.title,12,C.pearl,4,'KAIRO_MEDIA_EN',{left,y+82,left+width,y+106},false,true)
    local ly=y+111
    for _,line in ipairs(X.wrap_readable(X.ui_text(pending.remove and 'Only the KAIRO history entry is removed. Files and Library items are kept.' or 'Downloaded files are kept. You can retry cancelled tracks.'),width,11,EN,false)) do
        if ly+13>y+h-48 then break end
        X.label(left,ly,line,11,C.mute,7,EN,{left,ly,left+width,ly+13},false,true)
        ly=ly+14
    end
    soft(x+8,y+h-43,w-16,{{'戻る','Go back',back},
        {pending.remove and '削除' or 'ダウンロードを中止',pending.remove and 'Remove' or 'Cancel downloads',function()
            S.cancel_transfer=nil
            back()
            if pending.remove then X.soulseek_remove_history(pending.job);return end
            X.soulseek_control_transfer(pending.job,pending.remote,'cancel')
        end}})
end

local function draw_sign_out_confirmation()
    local w,h=X.layout.dialog(625,192,210)
    local x,y=frame(w,h,'サインアウト','Sign out')
    local left,right=x+18,x+w-18
    local line_y=y+60
    local account=S.config and S.config.username
    if account then
        X.label(left,line_y,account,14,C.pearl,7,EN,{left,line_y,right,line_y+18},true,true)
        line_y=line_y+23
    end
    for _,line in ipairs(X.wrap_readable(X.ui_text('Sign out and remove the saved Soulseek login? Downloads and shared folders are kept.'),right-left,12,EN,false)) do
        if line_y+15>y+h-48 then break end
        X.label(left,line_y,line,12,C.mute,7,EN,{left,line_y,right,line_y+15},false,true)
        line_y=line_y+16
    end
    soft(x+8,y+h-43,w-16,{{'取消','Cancel',back},
        {'サインアウト','Sign out',function() back();X.soulseek_sign_out() end}})
end

local function draw_sign_in()
    local login=S.sign_in
    if not login then return end
    local w,h=X.layout.dialog(585,241,nil,14)
    local x,y=frame(w,h,'サインイン','Sign in')
    local left,right=x+16,x+w-16
    local note=login.error or 'Use your Soulseek login, or choose a username and password if you are new.'
    local note_y=y+54
    for i,line in ipairs(X.wrap_readable(X.ui_text(note),right-left,11,EN,false)) do
        if i>2 then break end
        local top=note_y+(i-1)*14
        txt(left,top,line,11,login.error and C.amber or C.mute,7,EN,{left,top,right,top+14},false,true)
    end
    local pitch=math.min(51,math.floor((h-130)/2))
    local field_h=pitch-17
    for i,field in ipairs(sign_in_fields) do
        local top=y+85+(i-1)*pitch
        txt(left,top,X.ui_text(field.label),11,C.pearl,7,EN,nil,false,true)
        local fy=top+15
        local active=X.inline_setting and X.inline_setting.row==field
        bevel(left,fy,right-left,field_h,C.deep,active and C.jade or C.line,1)
        if not X.inline_field(field,left,fy,right-left,field_h,true) then
            local value=login[field.id]
            if field.secure then value=X.masked_text(value) end
            txt(left+8,fy+field_h/2,value,X.text_field_size(field_h),C.pearl,4,EN,{left+6,fy,right-6,fy+field_h},false,true)
        end
        hit('soulseek-sign-in-'..field.id,left,fy,right-left,field_h,function(px)
            if active and X.inline_setting then X.text_field_click(X.inline_setting.geometry,px)
            else focus_sign_in(i) end
        end)
    end
    X.role_soft(x+12,y+h-43,w-24,{
        {'取消','Cancel',back},
        {'サインイン','Sign in',submit_sign_in,false,'primary'},
    },35,nil,true)
end

function X.draw_soulseek()
    if mode==sign_in_page then draw_sign_in();return end
    if mode==share_page then draw_share_confirmation();return end
    if mode==cancel_page then draw_cancel_confirmation();return end
    if mode==sign_out_page then draw_sign_out_confirmation();return end
    transfer_anchors={}
    local connect=mode==connection_page or (mode==search_page and not S.configured)
    local first_use=connect and not S.config and S.managed_setup
    local w,h=X.menu_size(890,first_use and 256 or connect and 367 or 510,first_use and 282 or connect and 417 or 670)
    local x,y=frame(w,h,'ソウルシーク','Soulseek')
    local left,width=x+12,w-24
    local footer_y=y+h-44
    if not first_use then draw_tabs(left,y+53,width,31) end
    local actions={{'戻る','Back',back,false,'nav'}}
    if connect then
        draw_connection(left,y+(first_use and 54 or 92),width,footer_y-8)
        if S.config and S.config.dir then
            actions[#actions+1]={'保存先を開く','Open download folder',X.soulseek_show_download_folder,false,'nav',nil,'file'}
        end
        if not S.connecting and not S.signing_out then
            if S.managed_setup and (not S.config or S.config.managed) then
                if S.configured then
                    actions[#actions+1]={'接続を確認','Check connection',X.soulseek_check_connection,false,'nav'}
                elseif S.config and not S.config.signed_out then
                    actions[#actions+1]={'再接続','Reconnect',function() X.soulseek_connect() end,false,'nav',nil,'refresh'}
                end
            else
                actions[#actions+1]={'設定フォルダー','Configuration folder',function() X.open_folder(path('~~/')) end,false,'nav'}
                actions[#actions+1]={'設定ガイド','slskd setup',function() X.open_url('https://github.com/slskd/slskd/blob/master/docs/config.md#api-keys') end,false,'nav'}
            end
        end
    else
        local rows=X.soulseek_items() or {}
        local heading_y=y+92
        local heading,status
        if mode==search_page then
            local action_w=math.min(100,math.floor(width*.28))
            draw_search_field(left,y+92,width-action_w-7,32)
            button('soulseek-action-submit',left+width-action_w,y+92,action_w,32,'検索','Search',submit_field,false,nil,1,nil,.27,'search','raised')
            local half=math.floor((width-7)/2)
            draw_word_field(include_row,left,y+131,half)
            draw_word_field(exclude_row,left+half+7,y+131,width-half-7)
            draw_filters(left,y+166,width)
            heading_y=y+197
            local filtered=#rows==0 and #S.results>0 and not S.searching
            heading=X.ui_text(filtered and 'No results match these filters' or S.search_status or 'Search results')
            if S.draft and S.draft~=S.query and S.query~='' then heading=heading..'  ·  '..S.query end
        elseif mode==downloads_page then
            heading=X.ui_text('Soulseek transfers')
            local selected=rows[sel]
            if X.soulseek_removable(selected) then
                actions[#actions+1]={'履歴から削除','Remove from list',function() remove_entry(selected) end,false,'nav',nil,'trash'}
            end
            if S.config and S.config.dir then
                actions[#actions+1]={'保存先を開く','Open download folder',X.soulseek_show_download_folder,false,'nav',nil,'file'}
            end
        elseif mode==transfer_page and S.transfer then
            local job=S.transfer
            local state=S.download_status[job.id]
            heading=job.title
            status=state and state.error or not state and 'Checking downloads…' or nil
            local peer=state and state.peer or job.username
            if S.transfer_busy then status='Updating downloads…'
            elseif not status and peer then status=X.ui_text('Peer')..'  ·  '..peer end
            if state then
                local options=X.soulseek_transfer_options(job)
                local batch_action=options[1]
                if batch_action=='pause' or batch_action=='resume' then
                    local pause=batch_action=='pause'
                    actions[#actions+1]={pause and '一括停止' or '一括再開',pause and 'Pause batch' or 'Resume batch',
                        function() X.soulseek_control_transfer(job,nil,batch_action) end,false,'nav','soulseek-action-batch',pause and 'pause' or 'play'}
                end
                actions[#actions+1]={'転送の管理','Manage transfers',function() open_transfer_menu(job) end,
                    false,'nav','soulseek-action-manage','dots'}
            end
            if state and state.ready and state.ready>0 then
                actions[#actions+1]={'完了した曲を追加','Add ready tracks',function() X.soulseek_import(job) end,
                    false,'primary','soulseek-action-import'}
            end
        elseif S.folder then
            heading=S.folder.title
            local view=X.ui_text(view_mode())
            actions[#actions+1]={view,view,cycle_view,false,'mode','soulseek-action-view'}
            status=S.queueing and 'Sending download request…' or S.folder.status
            if not S.queueing and not S.folder.loading and S.folder.group then
                actions[#actions+1]={'再読込','Refresh',function() X.soulseek_open_folder(S.folder.group) end}
            end
            local function remaining()
                if S.queueing then return end
                local pending={}
                for _,item in ipairs(S.folder.files) do
                    if not (S.folder.queued and S.folder.queued[item.filename]) then
                        pending[#pending+1]=item
                    end
                end
                if #pending==0 then X.soulseek_open_downloads()
                else X.soulseek_download(S.folder,pending) end
            end
            if S.folder.complete then
                status=status or S.folder.username..'  ·  '..tracks(#S.folder.files)
                actions[#actions+1]={'フォルダーをダウンロード','Download folder',remaining,false,'primary'}
            elseif not S.folder.loading and #S.folder.files>0 then
                actions[#actions+1]={'一致した曲を保存','Save matches',remaining}
            end
        end
        local top=heading_y+((mode==search_page or mode==folder_page) and 32 or 25)
        if status then
            local edge=left+width-8
            local line=22
            if mode==folder_page and S.folder and width>=500 then
                local group=S.folder.group
                local pos=group and S.result_positions and S.result_positions[group.key]
                if pos and #S.visible_results>1 then
                    line=31
                    edge=edge-176
                    local function step(id,delta,bx,jp,en)
                        local target=S.visible_results[pos+delta]
                        local action='soulseek-action-'..id
                        local enabled=target and not S.queueing
                        local amount=tween(action,enabled and focused(action,false) and 1 or 0)
                        local sink=0
                        if enabled then
                            if amount>.01 then X.hover_coat(bx+7,top+5,70,20,C.chrome,C.panel,amount*.48) end
                            sink=X.press_feedback(action)
                        end
                        local caption=X.language_text(jp,en)
                        local tw=math.min(56,X.text_width(caption,12,EN,false))
                        local mid=top+15+sink
                        local ink=enabled and mix(C.pearl,C.lcd,amount) or C.mute
                        local arrow=enabled and mix(C.pearl,C.jade,.20+amount*.45) or mix(C.mute,C.deep,.32)
                        local d=delta
                        -- ASS centers the font line box slightly above the visible glyphs.
                        local arrow_y=mid+clamp(X.text_height(12,EN)*.10,1,2)
                        polygon(bx+42+d*(tw/2+2),arrow_y,{-2*d,-4,-d,-4,3*d,0,-d,4,-2*d,4,d,0},arrow)
                        local left,right=bx+(d<0 and 15 or 3),bx+(d<0 and 81 or 69)
                        X.label(bx+42-d*6,mid,caption,12,ink,5,EN,{left,top+3,right,top+27},false,true)
                        if enabled then
                            hit(action,bx,top+3,84,24,function()
                                local parent=X.ui_stack[#X.ui_stack]
                                if parent and parent.mode==search_page then
                                    parent.sel=pos+delta
                                    parent.offset=math.max(0,parent.sel-1)
                                end
                                sel=1;offset=0;X.collection_focus=nil
                                X.soulseek_open_folder(target)
                            end)
                        end
                    end
                    step('previous',-1,edge+10,'前へ',X.ui_text('Previous'))
                    step('next',1,edge+98,'次へ',X.ui_text('Next'))
                end
            end
            X.label(left+8,top+line/2,X.ui_text(status),12,C.mute,4,EN,{left+8,top,edge,top+line},false,true)
            top=top+line
        end
        local body=math.max(10,footer_y-8-top)
        local controls=(mode==folder_page or mode==search_page) and math.min(233,math.floor(width*.48)) or 0
        local key,count,maximum,pitch,auto
        if controls>0 then key,count,maximum,pitch,auto=density(body)
        else pitch=46;count=X.layout.capacity(body-8,pitch) end
        draw_rows(rows,left,top,width,body,count,pitch)
        local range=#rows
        if controls>0 then
            row_controls(left+width-controls,heading_y,controls,#rows,key,count,maximum,auto)
            if #rows>0 and width>465 then
                range=('%d–%d / %d'):format(offset+1,math.min(#rows,offset+X.list_geometry.count),#rows)
            end
        end
        if controls>0 then
            local right=left+width-controls-6
            local reserve=math.min(115,(right-left)*.38)
            X.section_face(left,heading_y,right-left,28)
            X.label(left+11,heading_y+14,heading or '',15,C.pearl,4,EN,{left+9,heading_y,right-reserve,heading_y+28},false,true)
            X.label(right-10,heading_y+14,tostring(range),14,C.jade,6,NUM,{right-reserve,heading_y,right-7,heading_y+28},false,true)
        else X.deck_heading(left,heading_y,width,heading or '',heading or '',range) end
    end
    local gap=6
    local action_w=math.min(188,math.floor(X.layout.span(w-20,#actions,gap)))
    for i,action in ipairs(actions) do
        local ax=i==1 and x+10 or x+w-10-action_w-(#actions-i)*(action_w+gap)
        local id=action[6] or ('soft'..i)
        if id=='soulseek-action-manage' then transfer_anchors[false]={x=ax,y=footer_y,w=action_w,h=36} end
        button(id,ax,footer_y,action_w,36,action[1],action[2],action[3],false,nil,1,nil,
            action[5]=='primary' and .29 or nil,action[7],action[5]=='primary' and 'raised' or i>1 and action[3]~=X.soulseek_show_download_folder and 'satin' or nil)
    end
    local picker=X.dropdown
    if mode==search_page and picker and picker.row==format_picker then X.draw_choice_dropdown(x,y,w,h)
    elseif mode==transfer_page and picker and picker.row.transfer_menu then
        local anchor=transfer_anchors[picker.row.remote or false]
        if anchor then
            picker.x,picker.y,picker.w,picker.h=anchor.x,anchor.y,anchor.w,anchor.h
            X.draw_choice_dropdown(x,y,w,h)
        else X.dropdown=nil end
    end
end
