list_names.jams={'ジャム','Jams'}
list_names['watch-together']={'一緒に観る','Watch Together'}
list_names['jam-switch']={'ルームを切り替えますか？','Change room?'}
list_names['watch-audio']={'共有音声トラック','Shared audio track'}
list_names['watch-subtitles']={'共有字幕','Shared primary subtitles'}
list_names['watch-secondary']={'共有第二字幕','Shared secondary subtitles'}
list_names['watch-queue']={'共有キュー','Shared queue'}
list_names['watch-source-confirm']={'共有リンクを開く','OPEN SHARED LINK'}

local switch_action,web_switch
local quality_picker={}
local places={
    current={'再生中','Now playing'},past={'再生済み','Played'},
    next={'次の曲','Up next'},unavailable={'対象外','Unavailable'},
}
local statuses={
    waiting={'楽曲を待っています','Waiting for local audio'},paused={'ホストが一時停止中','Host paused'},
    playing={'配信中','Streaming'},unsupported={'このメディアは配信できません','This media cannot be streamed'},
    buffering={'バッファリング中…','Buffering…'},reconnecting={'再接続中…','Reconnecting…'},
    connecting={'接続中…','Connecting…'},
    ['waiting-for-guest']={'ゲストの準備待ち…','Waiting for guest…'},
}
local function tr(j,e) return X.language_text(j,e) end
local function status_text(status,watch,guest)
    if watch and status=='waiting' then return tr('動画を待っています','Waiting for video') end
    if guest and not watch and status=='playing' then return tr('再生中','Playing') end
    local label=statuses[status] or statuses.waiting
    return tr(label[1],label[2])
end

local function copy_invite(value)
    if X.jam_web_invite then value=X.jam_web_invite(value) end
    local function done(ok)
        if ok then toast(tr('招待リンクをコピーしました','Invite copied'))
        else X.text_input(tr('招待をコピー','Copy invite'),value,function() end,false) end
    end
    X.clipboard_write(value,done)
end

X.copy_share_invite=copy_invite
function X.jam_open(watch)
    switch_action=nil;web_switch=nil
    set_mode(watch==true and 'watch-together' or 'jams')
end

function X.jam_view_joined(r)
    if r.watch and r.role=='guest' then
        set_mode('panel')
    elseif r.role=='guest' then
        set_mode('music',true)
    elseif mode=='jams' or mode=='watch-together' then
        set_mode(r.watch and 'watch-together' or 'jams',true)
    end
end

local function view_room()
    local r,opening,opening_watch=X.jam_room()
    local watch=mode=='watch-together'
    if r and (r.watch==true)~=watch then r=nil end
    if opening and (opening_watch==true)~=watch then opening=false end
    return r,opening,watch
end

local function lobby_action(fn)
    local r,opening=X.jam_room()
    if opening then
        toast(tr('接続が完了するまでお待ちください','Wait for the current connection'));return
    end
    if r then
        switch_action=fn;web_switch=nil
        set_mode('jam-switch')
    else fn() end
end

local function make_row(j,e,fn)
    return {j=j,e=e,fn=fn}
end

local function offer_web(r)
    local current,opening=X.jam_room()
    if current~=r or opening or r.role~='host' or not r.transport then return end
    switch_action=nil
    web_switch={room=r,watch=r.watch}
    set_mode('jam-switch')
end

function X.jam_rows()
    local r,opening,watch=view_room()
    if mode=='jam-switch' then
        if web_switch then
            local choice=web_switch
            return {
                make_row('取消','Cancel',function() web_switch=nil;back() end),
                make_row('ウェブに切替','Switch to web',function()
                    if web_switch~=choice then return end
                    web_switch=nil;back()
                    X.jam_start_web(choice.watch,choice.room)
                end),
            }
        end
        return {
            make_row('取消','Cancel',function() switch_action=nil;back() end),
            make_row('終了して続行','End session and continue',function()
                local fn=switch_action;switch_action=nil
                back()
                X.jam_leave()
                if fn then fn() end
            end),
        }
    end
    if opening then return {make_row('取消','Cancel',X.jam_cancel)} end
    if not r then
        local function start() lobby_action(function() X.jam_start(nil,watch) end) end
        local function join()
            lobby_action(function()
                X.text_input(watch and tr('ルームの招待を貼り付け','Paste room invite') or tr('ジャムの招待を貼り付け','Paste Jam invite'),'',
                    function(invite) X.jam_join(invite,watch) end,false)
            end)
        end
        if watch then return {
            make_row('視聴を開始','Start watching',start),
            make_row('ルームに参加','Join room',join),
        } end
        return {
            make_row('ジャムを開始','Start Jam',start),
            make_row('ジャムに参加','Join Jam',join),
        }
    end
    return {}
end

local function remote_action(j,e,enabled,run)
    local function available() return not not enabled() end
    return {title=tr(j,e),enabled=available,fn=function()
        if not available() then return false end
        run()
        return true
    end}
end

local function queue_item(room,id)
    for i,item in ipairs(room.state and room.state.queue or {}) do
        if item.id==id then return item,i,room.state.queue end
    end
end

local function copy_title_action(resolve)
    local function title()
        local row=resolve()
        local value=row and row.title
        if type(value)~='string' or #value>512 or value:find('%c') then return end
        value=value:match('^%s*(.-)%s*$')
        if value=='' or value:find('://',1,true) or value:find('\\',1,true) or value:find('/',1,true)
            or value:match('^%a:') then return end
        return value
    end
    return remote_action('タイトルをコピー','Copy track title',function() return title()~=nil end,
        function() X.clipboard_write(title(),function(ok)
            if ok then toast(tr('タイトルをコピーしました','Title copied')) end
        end) end)
end

local function watch_row_context(room,id)
    local revision=room.state.revision
    local function resolve()
        if mode=='watch-queue' and X.watch_media()==room and room.state and room.state.revision==revision then
            return queue_item(room,id)
        end
    end
    return function()
        if not resolve() then return {} end
        return {
            copy_title_action(resolve),
            remote_action('ルームを開く','Open room',function() return resolve()~=nil end,
                function() X.jam_open(true) end),
        }
    end
end

function X.jam_guest_context_actions(room,id)
    if not id then return {} end
    local revision=room.state and room.state.revision
    local function resolve()
        if revision~=nil and mode=='music' and X.jam_music_media()==room and room.role=='guest'
            and room.state and room.state.revision==revision then return queue_item(room,id) end
    end
    if not resolve() then return {} end
    local function editable(row)
        return row and row.place~='unavailable' and room.state.interactive and not room.offline and not room.editing
    end
    local function move_allowed(delta)
        local row,i,queue=resolve()
        local other=i and queue[i+delta]
        return editable(row) and X.query=='' and row.place=='next' and other and other.place=='next'
    end
    local function command(j,e,enabled,op)
        return remote_action(j,e,enabled,function() X.music_queue_action(id,op) end)
    end
    return {
        command('ジャムで再生','Play in Jam',function()
            local row=resolve()
            return editable(row) and row.place~='current' and X.jam_can_control(room)
        end,'play'),
        command('上に移動','Move up',function() return move_allowed(-1) end,'up'),
        command('下に移動','Move down',function() return move_allowed(1) end,'down'),
        command('共有キューから削除','Remove from shared queue',function()
            local row=resolve()
            return editable(row) and row.place~='current'
        end,'remove'),
        copy_title_action(resolve),
    }
end

function X.watch_queue_rows()
    local room=X.watch_media and X.watch_media()
    local rows={}
    for _,item in ipairs(room and room.state and room.state.queue or {}) do
        local place=places[item.place]
        rows[#rows+1]={title=item.title,raw_title=true,
            sub=place and tr(place[1],place[2]) or '',
            value=item.place=='current' and 'SELECTED' or '',fn=function() end,
            context=item.id and watch_row_context(room,item.id) or nil}
    end
    return rows
end

local function room_key(id,x,y,w,h,j,e,fn,icon)
    button(id,x,y,w,h,j,e,fn,false,nil,nil,nil,nil,icon,'home_satin')
end

local function row_button(row,i,x,y,w,h,highlight)
    button('row'..i,x,y,w,h,row.j,row.e,row.fn,sel==i,i,nil,nil,highlight)
end

local function centered_bounds(x,y,w,h,max_w,wanted_h)
    local width,height=math.min(w,max_w),math.min(h,wanted_h)
    return math.floor(x+(w-width)/2),math.floor(y+(h-height)/2),width,height
end

local function back_button(x,y,w)
    if mode=='sharing' then button('soft1',x,y,w,36,'戻る','Back',back)
    else room_key('soft1',x,y,w,36,'戻る','Back',back) end
end

local function lobby_card(row,i,x,y,w,h,stacked,watch)
    local id='row'..i
    local fg,sub,sink
    if mode=='sharing' then
        local a=tween(id,focused(id,sel==i) and 1 or 0)
        sink=X.press_feedback(id)>.35 and 1 or 0
        local top=mix(mix(C.panel,C.chrome,.42),C.lcd,a)
        local base=mix(mix(C.deep,C.panel,.46),mix(C.chrome,C.lcd,.66),a)
        bevel(x,y+sink,w,h-sink,top,base,sink>0 and 'inset' or 'raised')
        fg,sub=X.legible(mix(top,base,.5)),X.legible(mix(top,base,.75))
    else
        fg,sub,sink=X.button_face(id,x,y,w,h,sel==i,nil,nil,'home_satin')
    end
    y=y+sink
    X.panel_light(x+1,y+1,w-2,12)

    local title,alternate,font,alt_font=names(row.j,row.e)
    local well=stacked and 54 or 60
    local ix=stacked and x+16 or math.floor(x+(w-well)/2)
    local group_height=well+(alternate and 70 or 54)
    local iy=math.floor(y+(h-(stacked and well or group_height))/2)
    local glyph=row.icon or (i==1 and (watch and 'watch-together' or 'jams') or 'link')
    icon(ix+well/2,iy+well/2,glyph,fg,C.deep)

    local tx=stacked and ix+well+16 or x+w/2
    local ty=stacked and y+(alternate and h/2-20 or h/2-12) or iy+well+16
    local align=stacked and 4 or 5
    local clip={stacked and tx or x+12,y+4,x+w-12,y+h-4}
    X.label(tx,ty,title,22,fg,align,font,clip,false,false)
    if alternate then X.label(tx,ty+21,alternate,12,sub,align,alt_font,clip,false,false) end

    local j=i==1 and (watch and '再生中の動画を共有' or '友達と音楽を聴く') or '招待を貼り付けて参加'
    local e=i==1 and (watch and 'Share the video playing now' or 'Listen to music together') or 'Paste an invite to join'
    if i==1 and watch and not X.jam_video_available() then j,e='動画を開いて視聴を開始','Open a video to host' end
    if row.explanation then j,e=X.translations[row.explanation] or row.explanation,row.explanation end
    local explanation,_,font_name=names(j,e)
    X.label(tx,ty+(alternate and 43 or 25),explanation,13,sub,align,font_name,clip,false,false)
    hit(id,x,y-sink,w,h,row.fn,i)
end

function X.draw_sharing()
    local rows=X.sharing_rows()
    local w,h=X.menu_size(820,362,458)
    local x,y=frame(w,h,'メディア共有','Media Sharing')
    local stacked=X.portrait_layout
    local width=w-24
    local foot=y+h-46
    local gap=10
    local cx,cy,cw,ch=centered_bounds(x+12,y+56,width,h-156,800,stacked and 288 or 202)
    local card_w=stacked and cw or math.floor(X.layout.span(cw,2,gap))
    local card_h=stacked and math.floor(X.layout.span(ch,2,gap)) or ch
    sel=clamp(sel,1,#rows)
    for i=1,2 do
        local item=rows[i]
        local card={j=i==1 and 'メディアを送る' or 'メディアを受け取る',e=item.title,
            icon=i==1 and 'send-media' or 'receive-media',explanation=item.sub,fn=item.fn}
        lobby_card(card,i,cx+(stacked and 0 or (i-1)*(card_w+gap)),
            cy+(stacked and (i-1)*(card_h+gap) or 0),card_w,card_h,stacked,false)
    end
    X.share_destination(rows,x+12,foot-42,width)
    local buttons=#rows-1
    local pitch=(width+6)/buttons
    back_button(x+12,foot,pitch-6)
    local glyphs={['Send folder']='browser',Transfers='transfers',Settings='settings',['Room sharing']=X.sharing_room_icon()}
    for i=3,#rows do
        local item=rows[i]
        local glyph=glyphs[item.title]
        button('row'..i,x+12+(i-2)*pitch,foot,pitch-6,36,X.translations[item.title] or item.title,item.title,item.fn,sel==i,i,nil,nil,nil,glyph)
    end
end

local function playback_status(r)
    if r.offline then return 'reconnecting' end
    if r.watch and r.state and r.state.status=='waiting' then return 'waiting' end
    if r.watch and r.role=='host' and r.waiting_for_guest then return 'waiting-for-guest' end
    local status=(r.state or {}).status or 'waiting'
    if r.music_copy_id and r.listener_ready and (status=='playing' or status=='buffering') then return 'playing' end
    if status=='playing' and ((r.role=='guest' and (not r.listener or not r.watch and not r.listener_ready))
        or (r.role=='host' and not r.direct_url and (not r.encoder or not r.encoder.sent_list))) then
        return 'buffering'
    end
    return status
end

function X.jam_status_text(r)
    if r.native_music and not r.offline and r.state and r.state.status=='playing' then
        if r.native_audio and r.native_audio.exhausted then return tr('音声なし','Audio unavailable') end
        if r.reconnecting then return tr('音声を再接続中…','Reconnecting audio…') end
        if not r.listener_ready then return tr('音声を接続中…','Connecting audio…') end
    end
    return status_text(playback_status(r),r.watch,r.role=='guest')
end

function X.jam_activity(r)
    if r.offline then return tr('再接続中…','Reconnecting…') end
    local pending=r.pending_offers and #r.pending_offers or 0
    if r.offer_job then pending=pending+1 end
    if pending>0 then return tr('楽曲を送信中','Sending to Jam')..'  ·  '..pending end
    if r.editing then return tr('ジャムを更新中…','Updating Jam…') end
    if not r.state.interactive then return tr('ホストが再生を操作','Host controls playback') end
    if not r.state.can_offer then return tr('共有キュー','Shared queue') end
    if mode=='library' then return tr('再生とキュー追加は全員に反映されます','Play and queue actions apply to the Jam') end
    return tr('共有キュー','Shared queue')
end

-- Center visible ink against other elements in the status rail, not the ASS line box.
local function status_caption_y(value,anchor)
    return anchor-(value:find('[\227-\233][\128-\191][\128-\191]') and 1 or 2)
end

local function display(x,y,w,h,track,status,room,guest_count)
    local role=room and room.role
    local interactive=room and not room.watch and X.jam_can_control(room)
    local led=(status=='reconnecting' or status=='unsupported') and C.amber or C.jade
    -- A satin surround with a recessed display, separate from the tool keys.
    bevel(x,y,w,h,mix(C.chrome,C.panel,.27),mix(C.panel,C.chrome,.33),'satin')
    bevel(x+3,y+3,w-6,h-6,mix(C.panel,C.chrome,.38),mix(C.deep,C.panel,.27),'framed')
    local watch=room and room.watch or mode=='watch-together'
    local inset=0
    if w>=440 then
        local ph=w>=540 and 64 or 46
        local pw=watch and math.floor(ph*16/9+.5) or ph
        local px,py=x+13,y+math.floor((h-ph)/2)
        inset=pw+14
        bevel(px-2,py-2,pw+4,ph+4,C.deep,mix(C.deep,C.panel,.38),'framed')
        local ready=false
        if track and prefs.thumbnails=='yes' then
            if role=='host' and room.path and room.path~='' then
                if not watch then
                    ready=X.draw_music_art(nil,room.path,px,py,ph)
                elseif not room.path:match('^%a[%w+.-]*://') then
                    ready=X.thumb({path=absolute(room.path),duration=gn('duration',0),silent_preview=true},px,py,pw,ph)
                end
            elseif role=='guest' and not watch and X.jam_music_cover() then
                ready=X.jam_draw_cover(room,px,py,ph)
            end
        end
        if not ready then X.ui_icon(watch and 'chapter' or 'music',px+pw/2,py+ph/2,math.floor(ph*.62),false,C.lcd) end
    end
    x=x+inset;w=w-inset
    local bg=mix(C.panel,C.chrome,.30)
    local ink=X.readable_ink and X.readable_ink(C.jade,bg) or C.jade
    local status_y=y+22
    -- Center both indicators on the visible text, including guest playback.
    local indicator_y=status_y-1
    if status=='paused' then
        local scale=tonumber(prefs.text_scale) or 100
        local dual=prefs.language=='EN / JP' or prefs.language=='JP / EN'
        if watch and role=='host' and (X.osd_h or H)>=H*1.4 and (scale==80 or scale==100 and not dual) then
            -- Plain rectangles snap to whole layout units, which can raise the bars by two pixels here.
            local glyph_y=math.floor(indicator_y-5+shift+.5)-math.min(.5,H/X.osd_h)
            local bars='{\\an7\\pos(%d,%.3f)\\bord0\\shad0\\1c&H%s&\\1a&H00&\\p1}m 0 0 l 2 0 2 10 0 10{\\p0}'
            add(string.format(bars,math.floor(x+16+.5),glyph_y,rgb(ink)))
            add(string.format(bars,math.floor(x+21+.5),glyph_y,rgb(ink)))
        else
            rect(x+16,indicator_y-5,2,10,ink)
            rect(x+21,indicator_y-5,2,10,ink)
        end
    elseif X.status_dot then
        X.status_dot(x+19,indicator_y+shift,bg,status=='playing' and role=='host',status=='playing' and C.lcd or led)
    end
    local right=x+w-16
    if role then
        local role_text=role=='host' and tr('ホスト','Host') or tr('ゲスト','Guest')
        local left=right-math.ceil(X.text_width(role_text,13,EN))-6
        X.label(right,status_caption_y(role_text,status_y),role_text,13,C.pearl,6,EN,{left,y+9,right,y+35},false,true)
        right=left-8
        if status~='reconnecting' and type(guest_count)=='number' and guest_count>=0 then
            local presence=guest_count==0 and tr('接続中のゲストなし','No guests connected')
                or tr('接続中のゲスト','Guests connected')..'  ·  '..guest_count
            local presence_left=right-math.min(w*.42,math.ceil(X.text_width(presence,13,EN))+18)
            X.label(right-8,status_caption_y(presence,status_y),presence,13,guest_count>0 and C.lcd or C.pearl,6,EN,
                {presence_left+7,y+9,right-6,y+35},false,true)
            right=presence_left-9
        end
    end
    local summary=status_text(status,room and room.watch,role=='guest')
    local main=track or summary
    if room and room.watch and role=='host' and status=='waiting' then
        main=tr('動画を開いて視聴を開始','Open a video to start watching')
    end
    local eyebrow=track and summary or tr('招待制ルーム','Invite-only room')
    X.label(x+30,status_caption_y(eyebrow,status_y),eyebrow,13,ink,4,EN,{x+30,y+9,right,y+35},false,true)
    local title_right=x+w-16
    if interactive then
        local bx=title_right-94
        local paused=status=='paused'
        room_key('jam-play-pause',bx,y+h-42,94,28,paused and '再生' or '一時停止',paused and 'Play' or 'Pause',
            function()
                if role=='host' then X.transport_command('cycle pause') else X.jam_control('toggle') end
            end,paused and 'play' or 'pause')
        title_right=bx-10
    end
    local item=room and room.state and room.state.track
    local artist=item and item.artist
    local credit=type(artist)=='string' and artist~='' and not room.watch
    X.label(x+16,y+(credit and 45 or 55),main,credit and 23 or 26,C.pearl,4,track and 'KAIRO_MEDIA_EN' or EN,
        {x+16,y+31,title_right,y+(credit and 60 or 81)},false,true)
    if credit then X.label(x+16,y+70,artist,14,C.lcd,4,'KAIRO_MEDIA_EN',{x+16,y+59,title_right,y+84},false,true) end
end

local function watch_health(r)
    if r.role=='host' then
        local sync=r.watch_sync
        local report=sync and sync.feedback
        if not report or (r.guest_count or 0)==0 then return end
        return string.format('%d/%d ready  ·  %.1f s buffered  ·  %.1f s target',
            report.ready or 0,r.guest_count,(report.min_buffer_ms or 0)/1000,(sync.target_ms or 600)/1000)
    end
    local report=r.watch_health
    if not report or report.epoch~=r.listen_epoch then return end
    local status=report.starved and 'Buffering' or report.ready and 'Ready' or 'Loading'
    local drift=report.drift and string.format('  ·  %+.0f ms sync',report.drift*1000) or ''
    return string.format('%s  ·  %.1f s buffered  ·  %.0f ms round trip',status,report.buffer,(r.state_roundtrip or 0)*1000)..drift
end

local function watch_quality_text(r)
    local quality=r.state and r.state.quality
    if not quality then return tr('共有映像を準備中','Preparing shared video') end
    local parts={}
    local height,fps=tonumber(quality.height),tonumber(quality.fps)
    if height and height>=1 and height<=4320 then parts[#parts+1]=math.floor(height)..'p' end
    if fps and fps>0 and fps<=240 then parts[#parts+1]=string.format('%.2f',fps):gsub('0+$',''):gsub('%.$','')..' fps' end
    local level=({high='High',balanced='Balanced',low='Low',economy='Economy'})[quality.profile]
    if level then parts[#parts+1]=X.ui_text(level) end
    local reasons={network={'接続に合わせて調整','Adjusted for the connection'},
        encoding={'ホストの性能に合わせて調整','Adjusted for host performance'},
        buffering={'安定した再生のために調整','Adjusted for smooth playback'},
        recovery={'画質を回復中','Restoring quality'}}
    local reason=reasons[quality.reason]
    if reason then parts[#parts+1]=tr(reason[1],reason[2]) end
    return #parts>0 and table.concat(parts,'  ·  ') or tr('共有映像を準備中','Preparing shared video')
end

local function quality_menu(r,x,y,w)
    if r and r.role~='host' then return end
    local spec=X.setting_specs.watch_quality
    if not spec then return end
    local choices,index={},1
    for i,choice in ipairs(spec.values) do
        local value=choice
        if prefs.watch_quality==value then index=i end
        choices[#choices+1]={label=X.setting_value_label(spec,value),selected=prefs.watch_quality==value,
            fn=function() X.dropdown=nil;X.setting_apply(spec,value) end}
    end
    X.dropdown={row=quality_picker,x=x,y=y,w=w,h=0,items=choices,sel=index,offset=0,vis=#choices}
    dirty=true
end

local function quality_button(r,x,y,w,h)
    local value=X.ui_text(prefs.watch_quality or 'Auto')
    room_key('jam-watch-quality',x,y,w,h,'画質  ·  '..value,'Quality  ·  '..value,
        function() quality_menu(r,x,y+h,w) end)
end

local function watch_room_details(r,x,y,w)
    local track=r.state and r.state.track
    local live=track and track.live
    X.label(x+2,y+11,tr('ホストが再生を操作','Host controls playback'),12,C.pearl,4,EN,
        {x,y,x+w,y+24},true,true)
    local top=y+31
    local action_width=math.floor((w-7)/2)
    local action_x=x+w-action_width
    local quality_w=action_width
    local quality=(r.state or {}).quality or {}
    local preferred=r.role=='host' and prefs.watch_quality or quality.mode
    local label=tr('共有画質','Sharing quality')..'  ·  '..X.ui_text(preferred or 'Auto')
    X.divider(x+2,top-3,w-4)
    local direct=r.direct_url or r.state and r.state.direct_url
    if direct and r.link_failed then
        room_key('jam-link-retry',x,top+9,quality_w,31,'再試行','Retry link',function() X.watch_retry_link(r) end,'link')
        X.label(x+2,top+55,r.link_reason or tr('動画リンクを再生できません','Could not play the video link'),11,C.pearl,4,EN,{x,top+43,x+w-2,top+67},false,true)
        X.label(x+2,top+74,tr('ホストに「動画を配信」を依頼してください','Ask the host to select Stream video in Room'),10,C.mute,4,EN,{x,top+65,x+w-2,top+85},false,true)
        return
    elseif direct and r.role=='host' then
        room_key('jam-stream-video',x,top+9,quality_w,31,'動画を配信','Stream video',function() X.jam_stream_current(r) end)
    elseif direct then
        X.label(x+2,top+24,tr('元の画質','Source quality'),12,C.pearl,4,EN,{x,top+7,action_x-8,top+42},false,true)
    elseif r.role=='host' then
        quality_button(r,x,top+9,quality_w,31)
    else
        X.label(x+2,top+24,label,12,C.pearl,4,EN,{x,top+7,action_x-8,top+42},false,true)
    end
    if not track and not direct then
        local allowed=r.role=='host' and r.guest_videos or r.state and r.state.guest_videos
        local prompt=allowed and tr('ゲストは動画を追加できます','Guests can add videos')
            or tr('ホストが動画を選択します','The host chooses the video')
        X.label(x+2,top+62,prompt,13,C.mute,4,EN,{x,top+43,x+w-2,top+81},false,true)
        return
    end
    room_key('jam-watch-video',action_x,top+9,action_width,31,'動画に戻る','Return to video',X.jam_show_video)
    X.label(x+2,top+59,direct and tr('各プレーヤーで元の動画を再生','Play the source on each player') or watch_quality_text(r),
        13,C.pearl,4,EN,{x,top+43,x+w-2,top+67},false,true)
    X.label(x+2,top+81,direct and r.role=='host' and tr('リンクが開けない場合は配信します','Stream this video if a guest cannot open the link') or live and tr('再開すると全員がライブ位置に戻ります','Resume returns everyone to the live edge')
        or not direct and watch_health(r) or r.role=='host' and tr('通常の再生バーで操作できます','Use the normal playback controls') or '',12,X.readable_ink and X.readable_ink(C.mute,C.panel) or C.mute,4,EN,
        {x,top+70,x+w-2,top+94},false,true)
end

local function empty_message(x,y,w,h,j,e)
    local title,second,font,alt_font=names(j,e)
    local clip={x+12,y,x+w-12,y+h}
    X.label(x+w/2,y+h/2-(second and 9 or 0),title,13,C.pearl,5,font,clip)
    if second then X.label(x+w/2,y+h/2+10,second,10,C.mute,5,alt_font,clip) end
end

local function room_switch(id,x,y,w,j,e,on,toggle)
    if w<144 or not X.setting_switch then
        button(id,x,y,w,36,j..(on and '・オン' or '・オフ'),e..(on and ' · On' or ' · Off'),toggle,on)
        return
    end
    X.label(x+w-87,y+18,tr(j,e),13,C.pearl,6,EN,{x+2,y,x+w-87,y+36})
    X.setting_switch(id,x+w-78,y+18,68,30,on,toggle,nil,id,false)
    hit(id,x,y,w,36,toggle)
end

local function room_footer(r,x,y,w)
    local back_w=math.min(120,math.floor(w*.19))
    local end_w=math.min(142,math.floor(w*.22))
    if not r.watch and r.role=='guest' then
        room_key('jam-music-player',x,y,back_w,36,'音楽プレーヤー','Music player',function() set_mode('music') end)
    else back_button(x,y,back_w) end
    local end_x=x+w-end_w
    if r.role=='host' then
        local toggle_w=math.min(228,math.floor(w*.38))
        local invite_w=math.min(156,w-back_w-end_w-toggle_w-24)
        local invite_right=end_x-toggle_w-10
        if r.watch and r.guest_videos and r.video_invite then
            room_key('jam-review-video',x+back_w+8,y,invite_w,36,'動画を確認','Review video',
                function() X.review_guest_video(r) end,'receive-media')
        else
            room_key('jam-copy-invite',x+back_w+8,y,invite_w,36,'招待をコピー','Copy invite',
                function() copy_invite(r.invite) end,'copy')
        end
        if r.watch then
            room_switch('jam-guests-video',invite_right,y,toggle_w,'ゲストの動画追加','Guest videos',r.guest_videos,
                function() r.video_invite=nil;r.video_generation=(r.video_generation or 0)+1;r.guest_videos=not r.guest_videos;r.next_poll=0;dirty=true end)
        else room_switch('jam-queue-switch',invite_right,y,toggle_w,'共同操作','Interactive',r.interactive,X.jam_toggle_queue) end
        room_key('jam-end',end_x,y,end_w,36,r.watch and 'ルームを終了' or 'ジャムを終了',r.watch and 'End room' or 'End Jam',X.jam_leave)
    elseif r.watch then
        if r.state and r.state.guest_videos then
            local bw=math.min(164,math.floor((w-back_w-end_w-24)/2))
            room_key('jam-local-video',end_x-2*bw-16,y,bw,36,'ローカル動画','Local video',function() X.share_guest_video(r) end,'file')
            room_key('jam-add-video',end_x-bw-8,y,bw,36,'YouTube','YouTube',X.jam_add_video,'link')
        end
        room_key('jam-leave',end_x,y,end_w,36,'ルームから退出','Leave room',X.jam_leave)
    else
        local controls_right=end_x
        if not r.watch and r.state and (r.offer_job or r.state.interactive and r.state.can_offer and not r.offline) then
            local add_w=math.min(142,math.floor(w*.22))
            controls_right=end_x-add_w-6
            if r.offer_job then
                bevel(controls_right,y,add_w,36,C.panel,C.deep,0)
                X.label(controls_right+add_w/2,y+18,tr('楽曲を送信中…','Sending track…'),11,C.mute,5,EN,
                    {controls_right+4,y,controls_right+add_w-4,y+36},false,true)
            else
                room_key('jam-offer',controls_right,y,add_w,36,'楽曲を追加','Add a track',X.jam_choose_track)
            end
        end
        local vx=x+back_w+16
        local volume,max_volume=gn('volume',70),math.max(1,gn('volume-max',100))
        local label=tr('音量','Volume')..' '..math.floor(volume+.5)
        local label_width=math.min(126,controls_right-vx-42,math.ceil(X.text_width(label,11,EN))+8)
        local rail=math.min(160,controls_right-vx-label_width-13)
        X.label(vx,y+18,label,11,C.pearl,4,EN,{vx,y,vx+label_width-4,y+36},false,true)
        local rx=vx+label_width
        X.closed_track(rx,y+14,rail,9,clamp(volume/max_volume,0,1),true)
        X.control_geometry={['volume-control']={x=rx,w=rail,min=0,max=max_volume,property='volume'}}
        hit('volume-control',rx-3,y+3,rail+6,30,function(px) X.control_set('volume-control',px) end)
        room_key('jam-leave',end_x,y,end_w,36,r.watch and 'ルームから退出' or 'ジャムから退出',r.watch and 'Leave room' or 'Leave Jam',X.jam_leave)
    end
end

function X.draw_shared_site_prompt()
    local rows=get_list()
    if #rows~=2 then return end
    local w=math.min(W-32,520)
    rect(0,0,W,H,C.black,'55')
    local x,y=frame(w,204,'共有サイトを許可','Allow shared site?',true)
    local inner=w-32
    bevel(x+16,y+58,inner,48,C.deep,C.panel,1)
    X.action_glyph('link',x+37,y+82,15,C.jade)
    X.label(x+57,y+83,rows[1].sub,18,C.pearl,4,EN,{x+56,y+62,x+w-22,y+103},true,true)
    local text=tr('このサイトをこの PC で開き、許可を今後のルームにも保存します。',
        'Open this site on this PC and remember your approval for future rooms.')
    local clip={x+17,y+111,x+w-17,y+153}
    for i,line in ipairs(X.wrap_readable(text,inner,12,EN)) do
        if i>2 then break end
        X.label(x+17,y+123+(i-1)*17,line,12,C.mute,4,EN,clip,false,true)
    end
    local gap,leave=8,math.floor(inner*.39)
    row_button(make_row('ルームから退出','Leave room',rows[2].fn),2,x+16,y+154,leave,36)
    row_button(make_row('サイトを許可','Allow site',rows[1].fn),1,x+16+leave+gap,y+154,inner-leave-gap,36,.30)
end

function X.room_overview_context_actions(room,page)
    local function current()
        if mode~=page then return false end
        local live,opening=view_room()
        return live==room and not opening
    end
    if not current() then return {} end
    local items={}
    local function add(j,e,allowed,run)
        items[#items+1]=remote_action(j,e,function() return current() and (not allowed or allowed()) end,run)
    end
    local function direct() return room.direct_url or room.state and room.state.direct_url end
    add('接続情報','Connection details',nil,function() set_mode('activity-log') end)
    if room.watch then
        if direct() and room.link_failed then
            add('再試行','Retry link',function() return direct() and room.link_failed end,
                function() X.watch_retry_link(room) end)
        elseif direct() or room.state and room.state.track then
            add('動画に戻る','Return to video',function()
                return not room.link_failed and (direct() or room.state and room.state.track)
            end,X.jam_show_video)
        end
    elseif room.native_music then
        add('音声を再接続','Reconnect audio',function() return room.native_music end,X.jam_reconnect_audio)
    elseif room.role=='guest' then
        add('音楽プレーヤー','Music player',function() return room.role=='guest' end,function() set_mode('music') end)
    end
    local invite=room.invite
    if room.role=='host' and type(invite)=='string' and invite~='' then
        add('招待をコピー','Copy invite',function()
            return room.role=='host' and room.invite==invite
                and not (room.watch and room.guest_videos and room.video_invite)
        end,function() copy_invite(invite) end)
        if room.transport then
            add('ウェブに切替','Switch to web',function() return room.role=='host' and room.transport end,
                function() offer_web(room) end)
        end
    end
    return items
end

function X.draw_jams()
    local r,opening,watch=view_room()
    local rows=X.jam_rows()
    local switching=mode=='jam-switch'
    local lobby=not r and not opening and not switching
    local stacked=lobby and X.portrait_layout
    local w,h=X.menu_size(820,switching and 258 or (lobby and 318 or opening and 246 or watch and 390 or 254),
        switching and 302 or (lobby and 408 or opening and 246 or watch and 414 or 254))
    local j,e='ジャム','Jams'
    if switching then j,e='ルームを切り替えますか？','Change room?'
    elseif watch then j,e='一緒に観る','Watch Together' end
    local x,y=frame(w,h,j,e)
    local left,width=x+12,w-24
    local top,foot=y+56,y+h-46
    if r and not switching and not opening then
        local state=r.state or {}
        local count=r.role=='host' and r.guest_count or state.guest_count
        display(left,top,width,88,state.track and state.track.title,playback_status(r),r,count)
        top=top+96
        local originals=r.transport and X.share_room
        local web=r.role=='host' and r.transport
        local n=1+(originals and 1 or 0)+(r.role=='host' and 1 or 0)+(r.native_music and 1 or 0)+(web and 1 or 0)
        local cell=math.floor(X.layout.span(width,n,7))
        local cursor=left
        local function tool(id,j,e,fn,glyph)
            room_key(id,cursor,top,cell,30,j,e,fn,glyph)
            cursor=cursor+cell+7
        end
        if originals then
            tool('jam-originals','共有',watch and 'Playback source' or 'Share originals',
                function() X.share_room(r) end,r.role=='host' and 'send-media' or 'receive-media')
        end
        if r.role=='host' then
            if web then tool('jam-web-switch','ウェブに切替','Switch to web',function() offer_web(r) end,'link') end
            tool('jam-switch-media',watch and '音楽ジャムに切替' or '一緒に観る',
                watch and 'Switch to Jam' or 'Watch Together',X.jam_switch_media,watch and 'music' or 'chapter')
        end
        if r.native_music then tool('jam-reconnect','音声を再接続','Reconnect audio',X.jam_reconnect_audio,'music') end
        tool('jam-diagnostics','接続情報','Connection details',function() set_mode('activity-log') end,'history')
        local target=hits[#hits]
        if X.context_attach and target and target.id=='jam-diagnostics' then
            local page=mode
            X.context_attach(target,function() return X.room_overview_context_actions(r,page) end)
        end
        top=top+40
    end
    sel=clamp(sel,1,math.max(1,#rows))
    if lobby then
        local card_limit=stacked and 288 or math.min(224,math.max(166,h*.42))
        local cx,cy,cw,ch=centered_bounds(left,top,width,foot-top-8,800,card_limit)
        local gap=10
        local card_w=stacked and cw or math.floor(X.layout.span(cw,#rows,gap))
        local card_h=stacked and math.floor(X.layout.span(ch,#rows,gap)) or ch
        for i,row in ipairs(rows) do
            lobby_card(row,i,cx+(stacked and 0 or (i-1)*(card_w+gap)),
                cy+(stacked and (i-1)*(card_h+gap) or 0),card_w,card_h,stacked,watch)
        end
        local quality=watch and X.setting_specs and X.setting_specs.watch_quality
        local bw=math.min(120,math.floor(width*.22))
        local qw=quality and math.min(192,math.floor(width*.36)) or 0
        local ww=math.min(208,width-bw-qw-14)
        back_button(left,foot,bw)
        room_key('jam-web-host',left+bw+7,foot,ww,36,'ウェブで共有','Host on web',
            function() lobby_action(function() X.jam_start_web(watch) end) end,'link')
        if quality then quality_button(nil,left+width-qw,foot,qw,36) end
    elseif switching then
        if web_switch then
            empty_message(left,top,width,foot-top-12,'現在のルームを終了します。新しい招待で再参加してください。','This ends the Iroh room. Guests must rejoin using the new link.')
        else
            empty_message(left,top,width,foot-top-12,'現在のセッションを終了してから続行します','End the current session before starting another.')
        end
        local cancel_w=math.min(140,math.floor(width*.27))
        row_button(rows[1],1,left,foot,cancel_w,36)
        row_button(rows[2],2,left+cancel_w+8,foot,width-cancel_w-8,36,.2)
    elseif opening then
        local cx,cy,cw=centered_bounds(left,top,width,foot-top-8,660,103)
        display(cx,cy,cw,86,nil,'connecting')
        row_button(rows[1],1,left+width-145,foot,145,36)
        back_button(left,foot,120)
    else
        if watch then watch_room_details(r,left,top,width) end
        room_footer(r,left,foot,width)
    end
    if watch then X.draw_choice_dropdown(x,y,w,h) end
end
