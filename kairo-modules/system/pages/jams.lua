list_names.jams={'ジャム','Jams'}
list_names['watch-together']={'一緒に観る','Watch Together'}
list_names['jam-switch']={'ルームを切り替えますか？','Change room?'}
list_names['watch-controls']={'ルームの再生設定','Room playback controls'}
list_names['watch-speed']={'再生速度','Playback speed'}
list_names['watch-audio']={'共有音声トラック','Shared audio track'}
list_names['watch-subtitles']={'共有字幕','Shared primary subtitles'}
list_names['watch-secondary']={'共有第二字幕','Shared secondary subtitles'}
list_names['watch-queue']={'共有キュー','Shared queue'}
list_names['watch-source-confirm']={'共有リンクを開く','OPEN SHARED LINK'}

local switch_action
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
    local function done(ok)
        if ok then toast(tr('招待リンクをコピーしました','Invite copied'))
        else X.text_input(tr('招待をコピー','Copy invite'),value,function() end) end
    end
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

X.copy_share_invite=copy_invite
function X.jam_open(watch)
    switch_action=nil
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
        switch_action=fn
        set_mode('jam-switch')
    else fn() end
end

local function make_row(j,e,fn)
    return {j=j,e=e,fn=fn}
end

function X.jam_rows()
    local r,opening,watch=view_room()
    if mode=='jam-switch' then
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
                    function(invite) X.jam_join(invite,watch) end)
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

function X.watch_queue_rows()
    local room=X.watch_media and X.watch_media()
    local rows={}
    for _,item in ipairs(room and room.state and room.state.queue or {}) do
        local place=places[item.place]
        rows[#rows+1]={title=item.title,raw_title=true,
            sub=place and tr(place[1],place[2]) or '',
            value=item.place=='current' and 'SELECTED' or '',fn=function() end}
    end
    return rows
end

local function row_button(row,i,x,y,w,h,highlight)
    button('row'..i,x,y,w,h,row.j,row.e,row.fn,sel==i,i,nil,nil,highlight)
end

local function centered_bounds(x,y,w,h,max_w,wanted_h)
    local width,height=math.min(w,max_w),math.min(h,wanted_h)
    return math.floor(x+(w-width)/2),math.floor(y+(h-height)/2),width,height
end

local function back_button(x,y,w)
    button('soft1',x,y,w,36,'戻る','Back',back)
end

local function lobby_card(row,i,x,y,w,h,stacked,watch)
    local id='row'..i
    local fg,sub,sink=X.button_face(id,x,y,w,h,sel==i,nil,.12)
    y=y+sink
    local accent=fg=='000000' and C.ink or C.jade
    rect(x+1,y+1,w-2,2,mix(C.edge,accent,.78))

    local title,alternate,font,alt_font=names(row.j,row.e)
    local well=stacked and 54 or 60
    local ix=stacked and x+16 or math.floor(x+(w-well)/2)
    local group_height=well+(alternate and 70 or 54)
    local iy=math.floor(y+(h-(stacked and well or group_height))/2)
    bevel(ix,iy,well,well,C.deep,mix(C.panel,C.chrome,.20),0)
    icon(ix+well/2,iy+well/2,row.icon or (i==1 and (watch and 'watch-together' or 'jams') or 'link'),C.pearl,C.deep)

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

local function display(x,y,w,h,track,status,room,guest_count)
    local role=room and room.role
    local interactive=room and not room.watch and X.jam_can_control(room)
    local led=status=='playing' and C.lcd or (status=='reconnecting' or status=='unsupported') and C.amber or C.jade
    bevel(x,y,w,h,mix(C.chrome,C.panel,.35),C.deep,1)
    bevel(x+5,y+5,w-10,h-10,C.deep,mix(C.deep,C.panel,.34),0)
    if status=='paused' then
        rect(x+16,y+16,2,10,C.lcd)
        rect(x+21,y+16,2,10,C.lcd)
    else
        rect(x+16,y+17,7,7,C.black)
        rect(x+17,y+18,5,5,led)
    end
    local right=x+w-16
    if role then
        local role_text=role=='host' and tr('ホスト','Host') or tr('ゲスト','Guest')
        local badge=math.max(45,math.ceil(X.text_width(role_text,11,EN))+18)
        local left=right-badge
        bevel(left,y+12,badge,23,mix(C.chrome,C.panel,.32),C.deep,0)
        X.label(left+badge/2,y+23,role_text,11,C.pearl,5,EN,{left+5,y+12,right-5,y+35},false,true)
        right=left-10
        if status~='reconnecting' and type(guest_count)=='number' and guest_count>=0 then
            local presence=guest_count==0 and tr('接続中のゲストなし','No guests connected')
                or tr('接続中のゲスト','Guests connected')..'  ·  '..guest_count
            local presence_left=right-math.min(w*.42,math.ceil(X.text_width(presence,13,EN))+18)
            rect(presence_left,y+13,right-presence_left,21,mix(C.deep,C.panel,.38))
            rect(presence_left,y+33,right-presence_left,1,C.line)
            X.label(right-8,y+23,presence,13,guest_count>0 and C.lcd or C.pearl,6,EN,
                {presence_left+7,y+11,right-6,y+35},false,true)
            right=presence_left-9
        end
    end
    local summary=status_text(status,room and room.watch,role=='guest')
    local main=track or summary
    if room and room.watch and role=='host' and status=='waiting' then
        main=tr('動画を開いて視聴を開始','Open a video to start watching')
    end
    local eyebrow=track and summary or tr('招待制ルーム','Invite-only room')
    X.label(x+29,y+21,eyebrow,11,C.pearl,4,EN,{x+29,y+9,right,y+35},false,true)
    local title_right=x+w-16
    if interactive then
        local bx=title_right-94
        local paused=status=='paused'
        button('jam-play-pause',bx,y+h-42,94,28,paused and '再生' or '一時停止',paused and 'Play' or 'Pause',
            function()
                if role=='host' then X.transport_command('cycle pause') else X.jam_control('toggle') end
            end,false,nil,nil,nil,.2,paused and 'play' or 'pause')
        title_right=bx-10
    end
    X.label(x+16,y+h-26,main,25,C.lcd,4,track and 'KAIRO_MEDIA_EN' or EN,{x+16,y+35,title_right,y+h-8},false,true)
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
    if r.role~='host' then return end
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

local function watch_room_details(r,x,y,w)
    local track=r.state and r.state.track
    local live=track and track.live
    X.label(x+2,y+11,tr('ホストが再生を操作','Host controls playback'),12,C.pearl,4,EN,
        {x,y,x+w,y+24},true,true)
    local top=y+31
    local action_width=math.min(190,math.floor(w*.34))
    local action_x=x+w-action_width-10
    local quality_w=math.min(190,math.floor(w*.29))
    local quality=(r.state or {}).quality or {}
    local preferred=r.role=='host' and prefs.watch_quality or quality.mode
    local label=tr('共有画質','Sharing quality')..'  ·  '..X.ui_text(preferred or 'Auto')
    bevel(x,top,w,86,mix(C.panel,C.deep,.43),C.deep,0)
    local direct=r.direct_url or r.state and r.state.direct_url
    if direct and r.link_failed then
        button('jam-link-retry',x+10,top+9,quality_w,31,'再試行','Retry link',function() X.watch_retry_link(r) end,false,nil,nil,nil,nil,'link')
        X.label(x+13,top+55,r.link_reason or tr('動画リンクを再生できません','Could not play the video link'),11,C.pearl,4,EN,{x+10,top+43,x+w-10,top+67},false,true)
        X.label(x+13,top+74,tr('ホストに「動画を配信」を依頼してください','Ask the host to select Stream video in Room'),10,C.mute,4,EN,{x+10,top+65,x+w-10,top+85},false,true)
        return
    elseif direct and r.role=='host' then
        button('jam-stream-video',x+10,top+9,quality_w,31,'動画を配信','Stream video',function() X.jam_stream_current(r) end)
    elseif direct then
        X.label(x+13,top+24,tr('元の画質','Source quality'),12,C.pearl,4,EN,{x+10,top+7,action_x-8,top+42},false,true)
    elseif r.role=='host' then
        button('jam-watch-quality',x+10,top+9,quality_w,31,'画質','Quality',
            function() quality_menu(r,x+10,top+40,quality_w) end)
        X.label(x+quality_w+21,top+24,X.ui_text(preferred or 'Auto'),12,C.lcd,4,EN,
            {x+quality_w+18,top+7,action_x-8,top+42},true,true)
    else
        X.label(x+13,top+24,label,12,C.pearl,4,EN,{x+10,top+7,action_x-8,top+42},false,true)
    end
    if not track and not direct then
        local allowed=r.role=='host' and r.guest_videos or r.state and r.state.guest_videos
        local prompt=allowed and tr('ゲストは動画を追加できます','Guests can add videos')
            or tr('ホストが動画を選択します','The host chooses the video')
        X.label(x+13,top+62,prompt,13,C.mute,4,EN,{x+10,top+43,x+w-10,top+81},false,true)
        return
    end
    button('jam-watch-video',action_x,top+9,action_width,31,'動画に戻る','Return to video',X.jam_show_video,
        false,nil,nil,nil,.24)
    X.label(x+13,top+55,direct and tr('各プレーヤーで元の動画を再生','Play the source on each player') or watch_quality_text(r),
        11,C.mute,4,EN,{x+10,top+43,x+w-10,top+67},false,true)
    X.label(x+13,top+74,direct and r.role=='host' and tr('リンクが開けない場合は配信します','Stream this video if a guest cannot open the link') or live and tr('再開すると全員がライブ位置に戻ります','Resume returns everyone to the live edge')
        or not direct and watch_health(r) or r.role=='host' and tr('通常の再生バーで操作できます','Use the normal playback controls') or '',10,C.mute,4,EN,
        {x+10,top+65,x+w-10,top+85},false,true)
end

function X.draw_room_playback_controls()
    local r,state=X.jam_watch_view()
    local rows=state and X.jam_watch_rows('watch-controls') or {}
    local w,h=X.menu_size(650,356,406)
    local x,y=frame(w,h,'ルームの再生設定','Room playback controls')
    local left,top,width,height=centered_bounds(x+14,y+55,w-28,h-111,620,235)
    local enabled=r and (r.role=='host' or X.jam_can_control(r))
    local summary=enabled and tr('変更はルーム全体に適用されます','Changes apply to the whole room')
        or tr('ホストが再生を操作','Host controls playback')
    X.label(left+2,top+9,summary,11,C.mute,4,EN,{left,top,left+width,top+20},false,true)
    sel=clamp(sel,1,math.max(1,#rows))
    local pitch=math.floor((height-23)/4)
    for i,row in ipairs(rows) do
        local ry=top+23+(i-1)*pitch
        local id='row'..i
        local ink,muted,sink=X.button_face(id,left,ry,width,pitch-5,sel==i,nil,.11)
        local mid=ry+(pitch-5)/2+sink
        local split=left+math.floor(width*.47)
        X.label(left+12,mid,X.ui_text(row.title),13,ink,4,EN,{left+8,ry,split-6,ry+pitch-5})
        X.label(left+width-28,mid,row.sub,13,muted,6,'KAIRO_MEDIA_EN',{split,ry,left+width-23,ry+pitch-5},false,true)
        X.label(left+width-9,mid,'›',16,ink,6,EN)
        hit(id,left,ry,width,pitch-5,function() sel=i;row.fn() end,i)
    end
    if #rows==0 then
        X.label(left+width/2,top+height/2,tr('再生情報を待っています','Waiting for playback details'),13,C.mute,5,EN)
    end
    back_button(x+14,y+h-44,120)
end

local function empty_message(x,y,w,h,j,e)
    local title,second,font,alt_font=names(j,e)
    local clip={x+12,y,x+w-12,y+h}
    X.label(x+w/2,y+h/2-(second and 9 or 0),title,13,C.pearl,5,font,clip)
    if second then X.label(x+w/2,y+h/2+10,second,10,C.mute,5,alt_font,clip) end
end

local function queue_switch(x,y,w,on)
    local id='jam-queue-switch'
    local fg,sub,sink=X.button_face(id,x,y,w,36,false,nil,on and .30 or .13)
    local face_y=y+sink
    local on_text,off_text=tr('オン','On'),tr('オフ','Off')
    local state=on and on_text or off_text
    local right=x+w-10
    local state_width=math.max(X.text_width(on_text,11,EN,true),X.text_width(off_text,11,EN))
    local state_left=right-math.ceil(state_width)-3
    local title,alternate,font,alt_font=names('共同操作','Interactive')
    local clip={x+10,face_y+1,state_left-8,face_y+35}
    X.label(x+10,face_y+(alternate and 12 or 18),title,12,fg,4,font,clip)
    if alternate then X.label(x+10,face_y+26,alternate,9,sub,4,alt_font,clip) end
    local state_color=on and fg~='000000' and C.lcd or fg
    X.label(right,face_y+18,state,11,state_color,6,EN,{state_left,face_y+4,right,face_y+32},on,true)
    hit(id,x,y,w,36,X.jam_toggle_queue)
end

local function room_footer(r,x,y,w)
    local back_w=math.min(120,math.floor(w*.19))
    local end_w=math.min(142,math.floor(w*.22))
    if not r.watch and r.role=='guest' then
        button('jam-music-player',x,y,back_w,36,'音楽プレーヤー','Music player',function() set_mode('music') end)
    else back_button(x,y,back_w) end
    local end_x=x+w-end_w
    if r.role=='host' then
        local toggle_w=math.min(228,math.floor(w*.38))
        local invite_w=math.min(156,w-back_w-end_w-toggle_w-24)
        local invite_right=end_x-toggle_w-10
        if r.watch and r.guest_videos and r.video_invite then
            button('jam-review-video',invite_right-invite_w-6,y,invite_w,36,'動画を確認','Review video',
                function() X.review_guest_video(r) end,false,nil,nil,nil,.55,'receive-media')
        else
            button('jam-copy-invite',invite_right-invite_w-6,y,invite_w,36,'招待をコピー','Copy invite',
                function() copy_invite(r.invite) end,false,nil,nil,nil,.28,'copy')
        end
        if r.watch then
            button('jam-guests-video',invite_right,y,toggle_w,36,
                r.guest_videos and 'ゲストの動画追加：オン' or 'ゲストの動画追加：オフ',
                r.guest_videos and 'Guest videos · On' or 'Guest videos · Off',
                function() r.video_invite=nil;r.video_generation=(r.video_generation or 0)+1;r.guest_videos=not r.guest_videos;r.next_poll=0;dirty=true end,
                r.guest_videos,nil,nil,nil,r.guest_videos and .28 or nil)
        else queue_switch(invite_right,y,toggle_w,r.interactive) end
        button('jam-end',end_x,y,end_w,36,r.watch and 'ルームを終了' or 'ジャムを終了',r.watch and 'End room' or 'End Jam',X.jam_leave)
    elseif r.watch then
        if r.state and r.state.guest_videos then
            local bw=math.min(164,math.floor((w-back_w-end_w-24)/2))
            button('jam-local-video',end_x-2*bw-16,y,bw,36,'ローカル動画','Local video',function() X.share_guest_video(r) end,false,nil,nil,nil,.38,'file')
            button('jam-add-video',end_x-bw-8,y,bw,36,'YouTube','YouTube',X.jam_add_video,false,nil,nil,nil,.28,'link')
        end
        button('jam-leave',end_x,y,end_w,36,'ルームから退出','Leave room',X.jam_leave)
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
                button('jam-offer',controls_right,y,add_w,36,'楽曲を追加','Add a track',X.jam_choose_track,false,nil,nil,nil,.24)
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
        button('jam-leave',end_x,y,end_w,36,r.watch and 'ルームから退出' or 'ジャムから退出',r.watch and 'Leave room' or 'Leave Jam',X.jam_leave)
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

function X.draw_jams()
    local r,opening,watch=view_room()
    local rows=X.jam_rows()
    local switching=mode=='jam-switch'
    local lobby=not r and not opening and not switching
    local stacked=lobby and X.portrait_layout
    local w,h=X.menu_size(820,switching and 258 or (lobby and 318 or opening and 246 or watch and 390 or 272),
        switching and 302 or (lobby and 408 or opening and 246 or watch and 414 or 248))
    local j,e='ジャム','Jams'
    if switching then j,e='ルームを切り替えますか？','Change room?'
    elseif watch then j,e='一緒に観る','Watch Together' end
    local x,y=frame(w,h,j,e)
    local left,width=x+12,w-24
    local top,foot=y+56,y+h-46
    if r and not switching then
        local originals=r.transport and X.share_room
        local gap=8
        local cell=math.floor(X.layout.span(width,3,gap))
        if originals then
            button('jam-originals',left,top,cell,30,'共有',watch and 'Playback source' or 'Share originals',
                function() X.share_room(r) end,false,nil,nil,nil,nil,
                r.role=='host' and 'send-media' or 'receive-media')
        end
        local details_w=cell
        if r.role=='host' then
            local a=originals and left+cell+gap or left
            local bw=originals and width-2*(gap+cell) or cell
            button('jam-switch-media',a,top,bw,30,watch and '音楽ジャムに切替' or '一緒に観る',
                watch and 'Switch to Jam' or 'Watch Together',X.jam_switch_media)
        end
        if r.native_music then
            button('jam-reconnect',left+cell+gap,top,cell,30,'音声を再接続','Reconnect audio',X.jam_reconnect_audio)
        end
        button('jam-diagnostics',left+width-details_w,top,details_w,30,'接続情報','Connection details',
            function() set_mode('activity-log') end)
        top=top+37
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
        back_button(left,foot,120)
    elseif switching then
        empty_message(left,top,width,foot-top-12,'現在のセッションを終了してから続行します','End the current session before starting another.')
        local cancel_w=math.min(140,math.floor(width*.27))
        row_button(rows[1],1,left,foot,cancel_w,36)
        row_button(rows[2],2,left+cancel_w+8,foot,width-cancel_w-8,36,.2)
    elseif opening then
        local cx,cy,cw=centered_bounds(left,top,width,foot-top-8,660,103)
        display(cx,cy,cw,86,nil,'connecting')
        row_button(rows[1],1,left+width-145,foot,145,36)
        back_button(left,foot,120)
    else
        local current=r.state and r.state.track and r.state.track.title
        local status=playback_status(r)
        local count=r.role=='host' and r.guest_count or r.state and r.state.guest_count
        if watch then
            local wx,wy,ww=centered_bounds(left,top,width,foot-top-8,790,214)
            display(wx,wy,ww,88,current,status,r,count)
            watch_room_details(r,wx,wy+96,ww)
        else
            local cx,cy,cw=centered_bounds(left,top,width,foot-top-8,790,88)
            display(cx,cy,cw,88,current,status,r,count)
        end
        room_footer(r,left,foot,width)
    end
    if watch then X.draw_choice_dropdown(x,y,w,h) end
end
