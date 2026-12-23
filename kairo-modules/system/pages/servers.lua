local S=X.media_servers
local protocols={
    {id='subsonic',label='Subsonic / OpenSubsonic',hint='Navidrome, Airsonic, Gonic and compatible music servers.'},
    {id='jellyfin',label='Jellyfin',hint='On this PC, try http://127.0.0.1:8096. For another device, use its network address.'},
    {id='emby',label='Emby',hint='Connect to your Emby media library.'},
    {id='webdav',label='WebDAV',hint='Browse folders on Nextcloud, ownCloud, rclone and WebDAV servers.'},
    {id='upnp',label='UPnP / DLNA',hint='Use a device-description URL from foobar2000 or another media server.'},
    {id='http',label='HTTP / playlists',hint='Open a direct media URL or an M3U, M3U8 or PLS playlist.'},
}
local protocol_picker={}
local media_item_picker={}
local search_field={id='media-search'}
local fields={
    name={id='name',label='Server name',limit=160},
    url={id='url',label='Server URL',limit=4096,placeholder='https://media.example/music/'},
    username={id='username',label='Username',limit=512},
    password={id='password',label='Password',limit=4096,secure=true,saved='has_password'},
    api_key={id='api_key',label='API key',limit=4096,secure=true,saved='has_api_key'},
    media_base_url={id='media_base_url',label='Media URL override',limit=4096,placeholder='https://tunnel.example/media/'},
    headers={id='headers',label='Request headers (JSON)',limit=8192,secure=true,saved='has_headers',placeholder='{"Authorization":"Bearer …"}'},
}
local tabs={
    {id='connection',label='Connection',jp='接続',fields={'name','url'}},
    {id='signin',label='Sign in',jp='サインイン',fields={'username','password','api_key'}},
    {id='advanced',label='Advanced',jp='詳細',fields={'media_base_url','headers'}},
}
list_names['media-servers']={'メディアサーバー','Media servers'}
list_names['media-server-browser']={'サーバーのライブラリ','Server library'}
list_names['media-server-edit']={'サーバーの設定','Server settings'}
list_names['media-server-discover']={'サーバーの検出','Discover servers'}
list_names['media-server-remove']={'サーバーを削除','Remove server'}

local function repaint()
    dirty=true
    if X.wake then X.wake('background') end
end
local function tr(value) return X.ui_text(value or '') end
local function protocol(kind)
    for _,entry in ipairs(protocols) do if entry.id==kind then return entry end end
    return protocols[1]
end
local function address(source)
    local url=tostring(source.url or ''):gsub('[%c]','')
    local prefix,authority,suffix=url:match('^(https?://)([^/?#]*)(.*)$')
    if not prefix then return '' end
    authority=authority:gsub('^.*@','')
    suffix=suffix:gsub('[?#].*$','')
    return prefix..authority..suffix
end
local function note(text,left,top,width,bottom,color,size)
    size=size or 11
    for _,line in ipairs(X.wrap_readable(tr(text),width,size,EN,false)) do
        if top+size+3>bottom then break end
        X.label(left,top,line,size,color or C.mute,7,EN,{left,top,left+width,top+size+4},false,true)
        top=top+size+4
    end
    return top
end
function X.media_server_edit(source)
    local edit={values={name='',url='',username='',password='',api_key='',media_base_url='',headers=''},
        changed={},tab=1,type='subsonic',original=source,focus=nil}
    if source then
        edit.id=source.id;edit.type=source.type or 'upnp'
        for _,key in ipairs({'name','url','username','media_base_url'}) do edit.values[key]=source[key] or '' end
    end
    set_mode('media-server-edit')
    S.edit=edit
    X.collection_focus='media-action-field-name'
    repaint()
end

local function draft_source()
    local edit=S.edit
    if not edit then return end
    local source={id=edit.id,name=edit.values.name:match('^%s*(.-)%s*$'),type=edit.type,
        url=edit.values.url:match('^%s*(.-)%s*$'),username=edit.values.username,
        media_base_url=edit.values.media_base_url:match('^%s*(.-)%s*$')}
    if source.name=='' then source.name=protocol(edit.type).label end
    if source.url=='' then edit.error='Enter the server URL.';edit.tab=1;return end
    if edit.type=='jellyfin' then
        source.url=X.jellyfin_address(source.url)
        edit.values.url=source.url
    end
    if not source.url:match('^https?://') then edit.error='Use an http:// or https:// server URL.';edit.tab=1;return end
    for _,key in ipairs({'password','api_key'}) do
        if edit.changed[key] or edit.values[key]~='' then source[key]=edit.values[key] end
    end
    if edit.changed.headers or edit.values.headers~='' then
        if edit.values.headers:match('^%s*$') then source.headers=''
        else
            local parsed=utils.parse_json(edit.values.headers)
            if type(parsed)~='table' then edit.error='Enter request headers as a JSON object.';edit.tab=3;return end
            for key,value in pairs(parsed) do
                if type(key)~='string' or type(value)~='string' then
                    edit.error='Request header names and values must be text.';edit.tab=3;return
                end
            end
            source.headers=parsed
        end
    end
    return source
end

local function finish_edit(saved)
    if saved then S.resume_mode=nil end
    back()
    if saved then
        if S.server_import and S.server_import.source==saved.id then X.media_server_cancel_import() end
        if X.library.server_sync and X.library.server_sync[saved.id] then X.media_server_clear_checkpoint(saved.id) end
        if mode=='media-server-browser' then
            if S.source and S.source.id==saved.id then S.source=saved end
            X.media_server_refresh()
        elseif mode=='media-server-discover' then
            if X.ui_back() then X.media_servers_reload() else X.media_servers_open() end
        else X.media_servers_reload() end
        toast(tr('Media server saved'))
    end
end

local function apply_edit(test)
    local edit=S.edit
    if not edit or edit.busy then return end
    X.settings_search_finish()
    local source=draft_source()
    if not source then repaint();return end
    local started=mp.get_time()
    edit.busy=true;edit.error=nil;edit.status=test and 'Checking connection…' or 'Saving server…'
    repaint()
    X.media_server_request({action=test and 'test' or 'save',source=source},function(data,err)
        if S.edit~=edit then return end
        edit.busy=false;edit.status=nil
        if err and source.type=='jellyfin' and (err:find('Could not reach',1,true) or err:find('Connection refused',1,true))
            and select(2,X.jellyfin_address(source.url)) then
            edit.error='Check Jellyfin on this PC and its port. For another device, use its network address.'
        elseif err then edit.error=err
        elseif test and source.type=='jellyfin' and source.url:lower():match('^http://localhost[:/]')
            and mp.get_time()-started>3 then
            edit.status='Connected. If browsing is slow, try 127.0.0.1 in place of localhost.'
        elseif test then edit.status='Connection successful'
        else X.media_server_clear_pages();finish_edit(data.source) end
        repaint()
    end)
end

local function edit_focus(field)
    local edit=S.edit
    if not edit or edit.busy then return end
    X.collection_focus='media-action-field-'..field.id
    X.inline_begin(field,edit.values[field.id],function()
        X.media_server_editor_tab(1)
    end,field.limit,function(value)
        edit.values[field.id]=value;edit.changed[field.id]=true;edit.error=nil;edit.status=nil
    end,field.placeholder,function() X.collection_focus='media-action-field-'..field.id end,field.secure)
    X.settings_search_anchor=nil
end

local function switch_tab(index)
    if not S.edit or S.edit.busy then return end
    X.settings_search_finish();S.edit.tab=index;X.collection_focus='media-action-tab-'..index;repaint()
end

function X.media_server_editor_tab(step)
    if not S.edit or X.dropdown then return end
    local current=X.inline_setting and ('media-action-field-'..X.inline_setting.row.id) or X.collection_focus
    X.settings_search_finish()
    local actions={}
    for _,target in ipairs(hits) do
        if target.id:match('^media%-action%-') or target.id:match('^soft%d+$') then actions[#actions+1]=target end
    end
    table.sort(actions,function(a,b) return a.y==b.y and a.x<b.x or a.y<b.y end)
    local index=0
    for i,target in ipairs(actions) do if target.id==current then index=i;break end end
    if #actions>0 then
        local target=actions[(index-1+step)%#actions+1]
        X.collection_focus=target.id
        local key=target.id:match('^media%-action%-field%-(.+)$')
        if fields[key] then edit_focus(fields[key]) end
    end
    input_mode='keyboard';hover_id=nil;repaint()
end

-- Keep navigation on the standard footer keys. Tools and persistent choices
-- share the same faces used by Online Media and the Music queue.
local function server_action(id,x,y,w,h,j,e,fn,icon_name)
    button(id,x,y,w,h,j,e,fn,false,nil,nil,nil,nil,icon_name,'raised')
end

local function server_tool(id,x,y,w,h,j,e,fn,icon_name)
    local ink,dy=X.micro_key_face(id,x,y,w,h,false,'satin')
    local label=X.language_text(j,e)
    if icon_name then X.icon_button_label(icon_name,x,y+dy,w,h,label,ink,false)
    else X.label(x+w/2,y+h/2+dy,label,12,ink,5,EN,{x+3,y,x+w-3,y+h}) end
    hit(id,x,y,w,h,fn)
end

-- Resting choices keep a shallow rim. Reserve the dark inset for a press.
local function server_choice(id,x,y,w,h,open)
    local a=tween(id,(open or focused(id,false)) and 1 or 0)
    local dy=X.press_feedback(id)>.35 and 1 or 0
    local top=mix(mix(C.panel,C.chrome,.29),C.lcd,a*.36)
    local bottom=mix(mix(C.deep,C.chrome,.18),C.chrome,a*.42)
    bevel(x,y+dy,w,h-dy,top,bottom,dy>0 and 'compact_inset' or 'compact')
    local light,base=X.layout.surface(top,bottom)
    return X.legible(mix(light,base,X.layout.surface_position(.5,h))),dy
end

local function server_tab(id,x,y,w,h,j,e,active,fn)
    local ink,dy
    if active then ink,dy=X.selector_face(id,x,y,w,h,true,focused(id,false),.2)
    else ink,dy=server_choice(id,x,y,w,h,false) end
    X.label(x+w/2,y+h/2+dy,X.language_text(j,e),12,ink,5,EN,{x+3,y,x+w-3,y+h})
    hit(id,x,y,w,h,fn)
end

local function draw_protocol(left,top,width,height)
    local edit=S.edit
    local id='media-action-protocol'
    local open=X.dropdown and X.dropdown.row==protocol_picker
    local fg,dy=server_choice(id,left,top,width,height,open)
    X.label(left+10,top+height/2+dy,protocol(edit.type).label,13,fg,4,EN,{left+8,top,left+width-25,top+height},false,true)
    X.choice_arrow(left+width-14,top+height/2+dy,fg,open)
    hit(id,left,top,width,height,function()
        if edit.busy then return end
        X.settings_search_finish()
        if open then X.dropdown=nil;repaint();return end
        local items,index={},1
        for i,entry in ipairs(protocols) do
            if entry.id==edit.type then index=i end
            items[#items+1]={label=entry.label,selected=entry.id==edit.type,fn=function()
                edit.type=entry.id;edit.error=nil;edit.status=nil;X.dropdown=nil;repaint()
            end}
        end
        X.dropdown={row=protocol_picker,x=left,y=top,w=width,h=height,items=items,sel=index,offset=0,vis=#items}
        repaint()
    end)
    if open then X.dropdown.x,X.dropdown.y,X.dropdown.w,X.dropdown.h=left,top,width,height end
end

local function field_surface(x,y,w,h,active)
    local rim=active and mix(C.line,C.jade,.80) or C.line
    rect(x,y,w,h,rim)
    X.finished_gradient(x+1,y+1,w-2,h-2,mix(C.deep,C.black,.24),C.deep,10)
end

local function draw_field(field,left,top,width,height)
    local edit=S.edit
    local active=X.inline_setting and X.inline_setting.row==field
    local original=edit.original or {}
    local saved=field.saved and original[field.saved] and not edit.changed[field.id]
    local id='media-action-field-'..field.id
    local value=edit.values[field.id] or ''
    X.label(left,top,tr(field.label),11,C.pearl,7,EN,{left,top,left+width,top+14},false,true)
    local fy=top+18
    local has_clear=field.secure and (saved or value~='')
    local reserve=has_clear and math.min(64,width*.24) or 0
    local fw=width-reserve-(has_clear and 5 or 0)
    field_surface(left,fy,fw,height,active or focused(id,false))
    if not X.inline_field(field,left,fy,fw,height,true) then
        local color=X.legible(C.deep)
        if field.secure then value=X.masked_text(value) end
        if value=='' then
            value=saved and tr('Saved · leave empty to keep') or (field.placeholder or '')
            color=mix(color,C.deep,.26)
        end
        X.label(left+9,fy+height/2,value,X.text_field_size(height),color,4,EN,{left+7,fy,left+fw-7,fy+height},false,true)
    end
    if not edit.busy then
        hit(id,left,fy,fw,height,function(px)
            if active then X.text_field_click(X.inline_setting.geometry,px) else edit_focus(field) end
        end)
        if has_clear then
            server_tool('media-action-clear-'..field.id,left+width-reserve,fy,reserve,height,'消去','Clear',function()
                X.settings_search_finish();edit.values[field.id]='';edit.changed[field.id]=true
                edit.error=nil;edit.status='Saved value will be cleared when you save.';repaint()
            end)
        end
    end
end

local function draw_editor()
    local edit=S.edit
    if not edit then return end
    local w,h=X.menu_size(690,442,480)
    local x,y=frame(w,h,'サーバーの設定',edit.id and 'Edit server' or 'Add server')
    local width=math.min(w-32,670)
    local left=x+math.floor((w-width)/2)
    local tab=tabs[edit.tab]
    local tab_y=y+53+math.floor(math.max(0,h-476)*.36)
    for i,entry in ipairs(tabs) do
        local tx=left+(i-1)*(width+6)/#tabs
        local tw=(width-12)/#tabs
        server_tab('media-action-tab-'..i,tx,tab_y,tw,31,entry.jp,entry.label,edit.tab==i,function() switch_tab(i) end)
    end
    local top=tab_y+43
    local pitch=math.min(63,math.max(36,math.floor((h-178)/3)))
    local field_h=math.min(29,pitch-20)
    if edit.tab==1 then
        draw_field(fields.name,left,top,width,field_h);top=top+pitch
        X.label(left,top,tr('Server type'),11,C.pearl,7,EN)
        draw_protocol(left,top+18,width,field_h);top=top+pitch
        draw_field(fields.url,left,top,width,field_h);top=top+pitch
        note(protocol(edit.type).hint,left,top,width,y+h-96,C.mute,11)
    else
        for _,key in ipairs(tab.fields) do
            draw_field(fields[key],left,top,width,field_h);top=top+pitch
        end
        local help=edit.tab==2 and 'Use a password or an API key supported by your server. Public servers can leave these empty.'
            or 'Keep your tunnel path in the server URL. For UPnP, the media override replaces addresses advertised on your local network.'
        top=note(help,left,top,width,y+h-103,C.mute,11)
        if edit.tab==3 then note('Custom headers are sent only to the configured server.',left,top+5,width,y+h-83,C.mute,11) end
    end
    local status=edit.error or edit.status
    if status then note(status,left,y+h-84,width,y+h-47,edit.error and C.amber or C.jade,11) end
    local actions={{'取消','Cancel',function() finish_edit() end,false,'nav'}}
    if not edit.busy then
        if edit.id then actions[#actions+1]={'削除','Remove',function() set_mode('media-server-remove') end,false,'utility'} end
        actions[#actions+1]={'接続を確認','Test connection',function() apply_edit(true) end,false,'nav'}
        actions[#actions+1]={'保存','Save',function() apply_edit(false) end,false,'primary'}
    end
    X.role_soft(left,y+h-43,width,actions,35)
    if X.dropdown and X.dropdown.row==protocol_picker then X.draw_choice_dropdown(x,y,w,h) end
end

local function draw_remove()
    local edit=S.edit
    if not edit then return end
    local w,h=X.menu_size(590,235,270)
    local x,y=frame(w,h,'サーバーを削除','Remove server')
    local left,width=x+18,w-36
    X.label(left,y+62,edit.values.name,15,C.pearl,7,EN,{left,y+58,left+width,y+86},true,true)
    note('Remove this saved connection and its credentials? Files on the server stay unchanged.',left,y+94,width,y+h-75,C.mute,12)
    if edit.error then note(edit.error,left,y+h-81,width,y+h-47,C.amber,11) end
    local actions={{'取消','Cancel',back,false,'nav'}}
    if not edit.busy then
        actions[#actions+1]={'サーバーを削除','Remove server',function()
            edit.busy=true;edit.error=nil;repaint()
            X.media_server_request({action='delete',source_id=edit.id},function(_,err)
                if S.edit~=edit then return end
                edit.busy=false
                if err then edit.error=err;repaint();return end
                if S.server_import and S.server_import.source==edit.id then X.media_server_cancel_import() end
                X.media_server_set_sync(edit,false)
                X.media_server_clear_pages()
                S.edit=nil;S.source=nil;S.items={};S.trail={};S.playback_browse=nil
                for i=#X.ui_stack,1,-1 do
                    if X.ui_stack[i].mode:match('^media%-server') then table.remove(X.ui_stack,i) end
                end
                local parent=X.ui_stack[#X.ui_stack]
                if parent and parent.mode=='library' and parent.browser and parent.browser.view=='servers' then
                    X.ui_back()
                else set_mode('media-servers',true) end
                X.media_servers_reload();toast(tr('Media server removed'))
            end)
        end,false,'primary'}
    end
    X.role_soft(x+12,y+h-43,w-24,actions,35)
end

local function search_placeholder()
    return ({folder='Search this folder',page='Filter this page',playlist='Search this playlist'})[S.search_scope] or 'Search this server'
end

function X.media_server_search_prompt()
    if not S.source or S.loading then return end
    X.collection_focus='media-action-search'
    X.inline_begin(search_field,S.search_draft or S.query or '',X.media_server_search,512,function(value)
        S.search_draft=value
    end,tr(search_placeholder()),
        function() S.search_draft=nil end)
end

local function draw_search(left,top,width,height)
    local active=X.inline_setting and X.inline_setting.row==search_field
    local action_w=math.min(90,width*.23)
    local field_w=width-action_w-6
    field_surface(left,top,field_w,height,active or focused('media-action-search',false))
    if not X.inline_field(search_field,left,top,field_w,height,true) then
        local value=S.search_draft or S.query or ''
        local placeholder=search_placeholder()
        X.label(left+9,top+height/2,value~='' and value or tr(placeholder),12,mix(X.legible(C.deep),C.deep,value~='' and 0 or .26),
            4,EN,{left+7,top,left+field_w-7,top+height},false,true)
    end
    hit('media-action-search',left,top,field_w,height,function(px)
        if active then X.text_field_click(X.inline_setting.geometry,px) else X.media_server_search_prompt() end
    end)
    server_action('media-action-submit',left+field_w+6,top,action_w,height,'検索','Search',function()
        if not S.loading then X.media_server_search(S.search_draft or S.query or '') end
    end,'search')
end

local function item_choices(source,item,container)
    local choices={}
    local function add(label,fn,selected)
        choices[#choices+1]={label=tr(label),selected=selected,fn=function() X.dropdown=nil;fn() end}
    end
    if container then
        local folder=item.id
        if type(folder)~='string' or folder=='' then return end
        add('Add to Library',function() X.media_server_import_library(source,folder) end)
    else
        local uri=X.media_server_uri(source,item.id)
        if uri and X.library.server_media[uri] then
            add('Remove from library',function() X.media_server_library_remove(uri) end)
        else
            add('Add to Library',function() X.media_server_library_add(source,{item}) end)
        end
        add('Add to queue',function() X.media_server_play(source,item,true) end)
        choices[#choices].queue=true
        add('Download',function() X.media_server_download(source,item) end)
        add('Server download location',X.media_server_download_location)
    end
    return choices
end

local function item_actions(source,item,container,x,y)
    local choices=item_choices(source,item,container)
    if not choices then return end
    X.dropdown={row=media_item_picker,x=x,y=y,w=156,h=0,items=choices,sel=1,offset=0,vis=#choices}
    dirty=true
end

local function metadata(item)
    local parts={}
    for _,key in ipairs({'artist','album'}) do
        if type(item[key])=='string' and item[key]~='' then parts[#parts+1]=item[key] end
    end
    if #parts==0 then parts[#parts+1]=tr(({folder='Folder',playlist='Playlist',audio='Audio',video='Video'})[item.kind] or 'Media') end
    if tonumber(item.duration) and item.duration>0 then
        local seconds=math.floor(item.duration)
        parts[#parts+1]=string.format('%d:%02d',math.floor(seconds/60),seconds%60)
    elseif tonumber(item.size) and item.size>0 then
        parts[#parts+1]=item.size>=1024^3 and ('%.1f GB'):format(item.size/1024^3)
            or ('%.1f MB'):format(item.size/1024^2)
    end
    return table.concat(parts,'  ·  ')
end

local function account_context(source)
    local page,sources=mode,S.sources
    local function current()
        if mode~=page or S.sources~=sources or (page=='library' and X.browser.view~='servers') then return false end
        for _,live in ipairs(sources) do if live==source then return true end end
        return false
    end
    local function action(j,e,run)
        return {title=X.language_text(j,e),enabled=current,fn=function()
            if not current() then return false end
            run(source)
            return true
        end}
    end
    return function()
        if not current() then return {} end
        return {
            action('サーバーを開く','Browse server',X.media_server_open),
            action('接続設定を編集','Edit connection',X.media_server_edit),
        }
    end
end

function X.media_server_rows(first,last)
    local rows={}
    if mode=='media-servers' or mode=='library' and X.browser.view=='servers' then
        for _,source in ipairs(S.sources) do
            local status=X.media_server_sync_status(source.id)
            rows[#rows+1]={title=source.name or protocol(source.type).label,
                sub=protocol(source.type).label..(status and '  ·  '..status or ''),
                source=source,fn=function() X.media_server_open(source) end,
                edit=function() X.media_server_edit(source) end,context=account_context(source)}
        end
    elseif mode=='media-server-discover' then
        for _,source in ipairs(S.discovered or {}) do
            rows[#rows+1]={title=source.name or 'UPnP / DLNA',sub=address(source),
                key='Add server',fn=function() X.media_server_edit(source) end}
        end
    elseif mode=='media-server-browser' then
        local source=S.source
        local scope=X.hash(source and source.url or '')
        for i=first or 1,math.min(last or #S.items,#S.items) do
            local item=S.items[i]
            local container=item.kind=='folder' or item.kind=='playlist'
            local detail=metadata(item)
            rows[i]={title=item.title or '',sub=detail,value=detail,item=item,
                card_shape=item.kind=='video' and 'frame' or 'square',
                card_icon=({audio='music',video='chapter',playlist='playlist'})[item.kind] or 'file',
                thumb=X.media_server_art(S.source.id,item,scope),
                actions=not S.loading and function(x,y) if source==S.source and not S.loading then item_actions(source,item,container,x,y) end end or nil,
                context=function()
                    local function current()
                        return mode=='media-server-browser' and source==S.source and not S.loading and S.items[i]==item
                    end
                    if not current() then return {} end
                    local function playable() return current() and (container or not X.context_room_busy()) end
                    local out={{title=container and 'Open' or 'Play',enabled=playable,
                        fn=function() if playable() then X.media_server_enter(item) end end}}
                    for _,choice in ipairs(item_choices(source,item,container) or {}) do
                        local allowed=choice.queue and playable or current
                        out[#out+1]={title=choice.label,enabled=allowed,
                            fn=function() if allowed() then choice.fn() end end}
                    end
                    return out
                end,
                key=container and 'Open' or 'Play',
                queue=not container and not S.loading and function() X.media_server_play(S.source,item,true) end or nil,
                fn=function() X.media_server_enter(item) end}
        end
    end
    return rows
end

local function draw_rows(rows,left,top,width,height,empty)
    local base=mix(C.panel,C.deep,.42)
    bevel(left,top,width,height,base,C.deep,'compact_inset')
    local pitch=49
    local count=X.layout.capacity(height-8,pitch)
    X.layout.list(left,top,width,height,#rows,count)
    if #rows==0 then
        local title=mode=='media-server-browser' and X.language_text('サーバーのライブラリ','Server library')
            or mode=='media-server-discover' and 'UPnP / DLNA' or X.language_text('サーバーを追加','Add server')
        if S.error or S.loading then title=tr(empty) end
        X.empty_pane(left,top,width,height,'server',title,not S.error and not S.loading and tr(empty) or nil)
    end
    local visible=mode=='media-server-browser' and X.media_server_rows(offset+1,offset+count) or rows
    local row_width=width-10-X.layout.scroll_gutter(#rows,count,8)
    for j=1,math.min(count,#rows-offset) do
        local index=offset+j
        local entry=visible[index]
        local rx,ry,rw,rh=left+5,top+4+(j-1)*pitch,row_width,pitch-3
        local first_hit=X.blend_targets and #hits+1
        local id='media-row-'..index
        local selected=sel==index
        local hot=focused(id,selected) or focused('media-row-edit-'..index,false)
            or focused('media-row-queue-'..index,false) or focused('media-action-item-'..index,false)
        local a=tween(id,hot and 1 or selected and .42 or 0)
        local bg=mix(base,C.chrome,a*.36)
        if entry.edit then
            local top=mix(bg,C.chrome,.22)
            local bottom=mix(bg,C.deep,.35)
            bevel(rx,ry,rw,rh,top,bottom,'compact')
            bg=mix(top,bottom,.5)
        else
            if j>1 then X.divider(rx+6,ry-2,rw-12) end
            X.hover_coat(rx,ry,rw,rh,C.chrome,C.panel,a*.54)
        end
        local fg=X.legible(bg)
        local muted=mix(fg,bg,.24)
        local action=entry.edit or entry.queue
        local action_width=action and math.min(106,rw*.26) or 0
        local more_width=entry.actions and 26 or 0
        local reserve=math.max(28,action_width+more_width+(more_width>0 and 5 or 0))
        local tx=rx+11
        if (entry.source or mode=='media-server-discover') and rw-reserve>160
            and X.ui_icon('server',rx+23,ry+rh/2,math.min(30,rh-6),selected,fg) then
            tx=rx+46
        elseif entry.item then
            local ax,ay=rx+8,ry+5
            local edge=rh-10
            local kind=entry.item.kind
            local aw=kind=='video' and math.floor(edge*16/9+.5) or edge
            if entry.thumb then rect(ax,ay,aw,edge,C.deep) end
            local available=entry.thumb and X.thumb(entry.thumb,ax+1,ay+1,aw-2,edge-2,entry.card_shape)
            if not available then
                icon(ax+aw/2,ay+edge/2,kind=='audio' and 'music' or kind=='video' and 'chapter'
                    or kind=='playlist' and 'playlist' or 'file',muted,C.deep,edge-8)
            end
            tx=ax+aw+10
        end
        X.label(tx,ry+rh*.34,entry.title,13,fg,4,'KAIRO_MEDIA_EN',{tx-2,ry,rx+rw-reserve-10,ry+rh*.65},false,true)
        X.label(tx,ry+rh*.76,entry.sub,10,muted,4,EN,{tx-2,ry+rh*.5,rx+rw-reserve-10,ry+rh},false,true)
        if action then
            local id=entry.edit and 'media-row-edit-' or 'media-row-queue-'
            server_tool(id..index,rx+rw-reserve-4,ry+9,action_width,rh-18,
                entry.edit and '編集' or 'キュー追加',entry.edit and 'Edit' or 'Queue',
                function() sel=index;action() end,entry.queue and 'queue' or nil)
            local target=hits[#hits]
            if entry.context and X.context_attach and target and target.id==id..index then
                X.context_attach(target,entry.context)
            end
        elseif not entry.actions then X.label(rx+rw-14,ry+rh/2,'›',17,fg,6,EN) end
        if entry.actions then
            local bx=rx+rw-more_width-4
            local more_id='media-action-item-'..index
            X.row_glyph(more_id,'dots',bx+more_width/2,ry+rh/2,fg,focused(more_id,false))
            hit(more_id,bx,ry+5,more_width,rh-10,function(px,py) sel=index;entry.actions(px or bx,py or (ry+rh)) end)
        end
        local target=hit(id,rx,ry,rw-((action or entry.actions) and reserve+8 or 0),rh,function()
            sel=index
            if mode=='library' then X.browser.focus='content' end
            entry.fn()
        end,index)
        if target and entry.context and X.context_attach then X.context_attach(target,entry.context) end
        if first_hit then X.row_focus_bounds(first_hit,rx,ry,rw,rh) end
    end
    if height>28 then X.scrollbar('media-scroll',left,left+width-8,top+4,height-8,#rows,count,offset,function(value)
        offset=value;sel=clamp(sel,value+1,math.max(1,math.min(#rows,value+count)))
    end) end
end

local function server_grid(size,width,height)
    local cols,rows=X.library_grid(size,width,height)
    local scale=math.max(1,(tonumber(prefs.text_scale) or 100)/100)
    cols=math.min(cols,math.max(1,math.floor(width/(86*scale))))
    -- A tall viewport can fit additional rows at the chosen card width.
    rows=math.max(rows,math.floor(height/(width/cols+18)+.5))
    rows=math.min(rows,math.max(1,math.floor(height/(71*scale))))
    return cols,rows
end

local function draw_server_grid(rows,left,top,width,height,empty)
    if #rows==0 then draw_rows(rows,left,top,width,height,empty);return end
    local grid_width=width-14
    local cols,grid_rows=server_grid(nil,grid_width,height)
    grid_width=width-X.layout.scroll_gutter(#rows,cols*grid_rows,14)
    sel=clamp(sel,1,#rows)
    local count,lines,scroll_to=X.layout.grid(#rows,cols,grid_rows)
    X.list_geometry={mode=mode,x=left,y=top,w=width,h=height,columns=cols,step=cols,count=count,
        scroll=function(direction) scroll_to(offset/cols+direction) end}
    local visible=X.media_server_rows(offset+1,offset+count)
    X.draw_cards(visible,left,top,grid_width,height,top,{columns=cols,rows=grid_rows,height=height})
    X.scrollbar('media-scroll',left,left+width-6,top+3,height-6,lines,grid_rows,offset/cols,scroll_to)
end

local function server_view_controls(left,top,width,height,showing,detail)
    local cards=prefs.media_server_layout~='List'
    local tab_w=math.min(62,math.max(40,width*.16))
    local function set_view(value)
        if prefs.media_server_layout==value then return end
        if X.commit_preference_values({media_server_layout=value}) then offset=0;repaint() end
    end
    server_tab('media-action-cards',left,top,tab_w,22,'カード','Cards',cards,function() set_view('Cards') end)
    server_tab('media-action-list',left+tab_w+4,top,tab_w,22,'一覧','List',not cards,function() set_view('List') end)
    local detail_x=left+tab_w*2+12
    if cards then
        local x=detail_x
        local function density(size)
            local cols,rows=server_grid(size,width-14,height)
            return cols..'×'..rows
        end
        local opened=X.dropdown and X.dropdown.row==X.library_preview_setting
        local ink,dy=server_choice('media-action-density',x,top,62,22,opened)
        X.label(x+25,top+11+dy,density(),11,ink,5,NUM,{x+1,top,x+46,top+22})
        X.choice_arrow(x+52,top+11+dy,ink,opened)
        hit('media-action-density',x,top,62,22,function() X.dropdown_open(X.library_preview_setting,x,top,62,22) end)
        local picker=X.dropdown
        if picker and picker.row==X.library_preview_setting then
            picker.x,picker.y=x,top
            local geometry=width..':'..height
            if geometry~=picker.server_geometry then
                for _,item in ipairs(picker.items) do
                    item.label=X.setting_value_label(picker.row,item.value)..'  ·  '..density(item.value)
                end
                picker.server_geometry=geometry;picker.width_sig=nil
            end
        end
        detail_x=x+69
    end
    local right=left+width-3
    local detail_end=right-math.ceil(X.text_width(showing,10,EN))-8
    if detail_end>detail_x+20 then X.label(detail_x,top+11,detail,10,C.mute,4,EN,{detail_x,top,detail_end,top+22},false,true) end
    if detail_end>=detail_x then X.label(right,top+11,showing,10,C.mute,6,NUM) end
end

function X.draw_media_servers(embedded)
    if mode=='media-server-edit' then draw_editor();return end
    if mode=='media-server-remove' then draw_remove();return end
    local browsing=mode=='media-server-browser'
    local discovery=mode=='media-server-discover'
    local left,width,y,footer_y,frame_x,frame_w,frame_h
    if embedded then
        left,width,y,footer_y=embedded.left,embedded.width,embedded.top-51,embedded.footer
    else
        local w,h=X.page_size()
        local title=list_names[mode]
        local x
        x,y=frame(w,h,title[1],title[2])
        left,width,footer_y=x+13,w-26,y+h-43
        frame_x,frame_w,frame_h=x,w,h
    end
    local rows=browsing and S.items or X.media_server_rows()
    local top=y+99
    local actions={embedded and {'閉じる','Close',home} or {'戻る','Back',back}}
    local empty
    if browsing and S.source then
        local refresh_w=math.min(82,width*.2)
        local edit_w=math.min(68,width*.18)
        local import_w=math.min(140,width*.33)
        local import_x=left+width-refresh_w-edit_w-import_w-12
        local heading_right=import_x-8
        X.label(left+2,y+62,S.source.name or '',15,C.pearl,4,EN,{left,y+50,heading_right,y+79},true,true)
        server_tool('media-action-refresh',left+width-refresh_w-edit_w-6,y+50,refresh_w,25,
            S.error and '再試行' or '再読込',S.error and 'Retry' or 'Refresh',X.media_server_refresh)
        server_tool('media-action-edit',left+width-edit_w,y+50,edit_w,25,'編集','Edit',function() X.media_server_edit(S.source) end)
        local syncing=X.media_server_sync_status(S.source.id)
        local source,folder=S.source,S.container
        local sub=(X.library.server_sync or {})[source.id]
        if S.server_import and S.server_import.source==source.id then
            local scan=S.server_import.scan
            server_action('media-action-import',import_x,y+50,import_w,25,scan and '同期を一時停止' or '読み込みを中止',
                scan and 'Pause sync' or 'Cancel import',scan and function() X.media_server_pause_sync(source.id) end or X.media_server_cancel_import)
        elseif (not S.error and S.container_kind~='playlist' and (not S.loading or (folder and S.container_kind=='folder'))) or (sub and S.error) then
            server_action('media-action-import',import_x,y+50,import_w,25,'ライブラリ',sub and 'Library sync' or 'Add to Library',function()
                local choices={}
                local function option(label,fn,selected)
                    choices[#choices+1]={label=tr(label),selected=selected,fn=function() X.dropdown=nil;fn() end}
                end
                local function open_choices()
                    local dw=math.min(236,width)
                    X.dropdown={row=media_item_picker,x=math.min(import_x,left+width-dw),y=y+80,w=dw,h=0,items=choices,sel=1,offset=0,vis=#choices}
                    dirty=true
                end
                local add=folder and not S.error and (not sub or sub.folders)
                for _,key in ipairs(sub and sub.folders or {}) do if key==folder then add=false end end
                if add then
                    option('Add folder to Library',function() X.media_server_import_library(source,folder) end)
                elseif not sub then
                    option('Add server to Library',function() X.media_server_import_library(source) end)
                end
                if not sub and (not folder or not folder:find('://',1,true)) then
                    option('Keep in sync hourly',function() X.media_server_set_sync(source,true,folder) end)
                elseif sub then
                    if add and not folder:find('://',1,true) then option('Sync this folder too',function() X.media_server_set_sync(source,true,folder) end) end
                    option(sub.paused and 'Resume sync' or 'Sync now',function() X.media_server_sync(source,false) end)
                    if not sub.paused then option('Pause sync',function() X.media_server_pause_sync(source.id) end) end
                    local hours=sub.hours or 1
                    option(tr('Sync interval')..'  ·  '..hours..' h',function()
                        choices={}
                        for _,n in ipairs({1,6,24}) do
                            option(tr('Sync interval')..'  ·  '..n..' h',function() X.media_server_interval(source,n) end,n==hours)
                        end
                        open_choices()
                    end)
                    option('Stop sync and keep items',function() X.media_server_set_sync(source,false) end)
                end
                open_choices()
            end)
        end
        local crumbs={}
        local last
        for _,state in ipairs(S.trail) do
            if state.container and state.container~=last and state.container~=S.container then
                crumbs[#crumbs+1]=state.heading
                last=state.container
            end
        end
        local leaf=S.query~='' and (tr('Search')..'  ·  '..S.query) or S.heading or S.source.name
        if S.container and S.query~='' then crumbs[#crumbs+1]=S.heading end
        if leaf~=S.source.name then crumbs[#crumbs+1]=leaf end
        local breadcrumb=#crumbs>0 and table.concat(crumbs,'  /  ') or tr('Server library')
        if syncing then breadcrumb=syncing..'  ·  '..breadcrumb end
        local downloading=(S.download_count or 0)>0
        local reserve=downloading and math.min(162,width*.44) or 0
        X.section_face(left,y+78,width,21)
        X.label(left+10,y+88,breadcrumb,12,C.pearl,4,EN,{left,y+78,left+width-reserve,y+99},false,true)
        if downloading then
            X.label(left+width-8,y+88,tr('Downloading…')..'  '..S.download_count,11,C.jade,6,EN,
                {left+width-reserve,y+78,left+width,y+99},false,true)
        end
        draw_search(left,y+105,width,31)
        top=y+168
        empty=S.loading and 'Loading server library…'
            or S.query~='' and S.search_scope=='page' and 'No matching media on this page. Try another page or folder.'
            or S.query~='' and 'No matching media.' or 'This folder has no playable media.'
        if #S.trail>0 then actions[1]={'上へ','Up',back} end
        actions[#actions+1]={'サーバー一覧','All servers',X.media_servers_open}
        if not S.loading and (S.page_offset or 0)>0 then actions[#actions+1]={'前のページ','Previous page',function() X.media_server_page(-1) end} end
        if not S.loading and S.next_offset then actions[#actions+1]={'次のページ','Next page',function() X.media_server_page(1) end} end
    else
        local heading=discovery and 'UPnP / DLNA on your network' or 'Media servers'
        X.label(left+2,y+63,tr(heading),15,C.pearl,4,EN,{left,y+50,left+width,y+80},true,true)
        local hint=discovery and tr('Select a server to review its address before saving.')
            or tr('Browse a server or add another connection.')
        X.label(left+2,y+86,hint,11,C.mute,4,EN,{left,y+76,left+width-55,y+98},false,true)
        if not discovery and #rows>0 then
            X.label(left+width-3,y+86,tostring(#rows),11,C.lcd,6,NUM)
        end
        empty=S.loading and (discovery and 'Looking for media servers…' or 'Loading saved servers…')
            or discovery and 'No servers found. Add a device-description URL manually for another network or tunnel.'
            or 'Add a server for Subsonic, Jellyfin, Emby, WebDAV, UPnP or a direct HTTP playlist.'
        if discovery then
            if not S.loading then actions[#actions+1]={'再検索','Search again',X.media_servers_discover} end
            actions[#actions+1]={'手動で追加','Add manually',function() X.media_server_edit({type='upnp'}) end}
        else
            actions[#actions+1]={'サーバーを検出','Discover',X.media_servers_discover}
            actions[#actions+1]={'サーバーを追加','Add server',function() X.media_server_edit() end}
        end
    end
    local bottom=footer_y-9
    if S.error then
        note(S.error,left+2,bottom-35,width-4,bottom,C.amber,11)
        bottom=bottom-40
        empty='Check the connection, then try again.'
        if not browsing and not discovery then
            actions[#actions+1]={'再試行','Retry',X.media_servers_reload}
        end
    end
    local height=math.max(26,bottom-top)
    if browsing and prefs.media_server_layout~='List' then draw_server_grid(rows,left,top,width,height,empty)
    else draw_rows(rows,left,top,width,height,empty) end
    if browsing and S.source then
        local base=S.page_offset or 0
        local count=X.list_geometry.count
        local showing=#rows>0 and (base+offset+1)..'–'..(base+math.min(#rows,offset+count)) or '0'
        local total=S.total or (not S.next_offset and base+#rows)
        if total and total>0 then showing=showing..' / '..total end
        local scope=S.query~='' and ({page='Current page only',folder='Current folder only',playlist='This playlist only'})[S.search_scope]
        local detail=protocol(S.source.type).label..(scope and ('  ·  '..tr(scope)) or '')
        if S.query~='' and S.search_scope=='page' then showing=#rows..' '..tr('matches on this page') end
        server_view_controls(left,y+141,width,height,showing,detail)
    end
    X.role_soft(left,footer_y,width,actions,35)
    if browsing then X.draw_choice_dropdown(frame_x,y,frame_w,frame_h) end
end
