list_names.jams={'ジャム','Jams'}
list_names['watch-together']={'一緒に観る','Watch Together'}
list_names['jam-track']={'キュー操作','Queue actions'}
list_names['jam-switch']={'ルームを切り替えますか？','Change room?'}
list_names['watch-controls']={'ルームの再生設定','Room playback controls'}
list_names['watch-speed']={'再生速度','Playback speed'}
list_names['watch-audio']={'共有音声トラック','Shared audio track'}
list_names['watch-subtitles']={'共有字幕','Shared primary subtitles'}
list_names['watch-secondary']={'共有第二字幕','Shared secondary subtitles'}

local selected_id
local switch_action
local places={
    current={'再生中','Now playing'},past={'再生済み','Played'},
    next={'次の曲','Up next'},unavailable={'対象外','Unavailable'},
}
local statuses={
    waiting={'楽曲を待っています','Waiting for local audio'},paused={'ホストが一時停止中','Host paused'},
    playing={'配信中','Streaming'},unsupported={'このメディアは配信できません','This media cannot be streamed'},
    buffering={'バッファリング中…','Buffering…'},reconnecting={'再接続中…','Reconnecting…'},
    connecting={'接続中…','Connecting…'},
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

function X.jam_open(watch)
    switch_action=nil
    set_mode(watch==true and 'watch-together' or 'jams')
end

function X.jam_view_joined(r)
    if mode=='jams' or mode=='watch-together' then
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

function X.jam_open_track(id)
    selected_id=id
    set_mode('jam-track')
end

local function make_row(j,e,fn)
    return {j=j,e=e,fn=fn}
end

local function selected_track(r)
    for i,item in ipairs(r and r.state and r.state.queue or {}) do
        if item.id==selected_id then return item,i end
    end
end

function X.jam_rows()
    local r,opening,watch=view_room()
    local rows={}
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
    if mode=='jam-track' then
        if not r or r.watch or r.role~='guest' or r.offline or not r.state.interactive then return rows end
        local item,i=selected_track(r)
        if item and item.place~='unavailable' then
            local function change(action) X.jam_queue(action,item.id);back() end
            rows[1]=make_row('もう一度追加','Add again',function() change('add') end)
            if item.place=='next' then
                local prev,next=r.state.queue[i-1],r.state.queue[i+1]
                if prev and prev.place=='next' then rows[#rows+1]=make_row('上に移動','Move up',function() change('up') end) end
                if next and next.place=='next' then rows[#rows+1]=make_row('下に移動','Move down',function() change('down') end) end
            end
        end
        return rows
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
    if watch then return rows end
    local state=r.state or {}
    for _,item in ipairs(state.queue or {}) do
        local action=r.role=='guest' and state.interactive and not r.offline and item.place~='unavailable'
        rows[#rows+1]={title=item.title,place=item.place,fn=action and function() X.jam_open_track(item.id) end or nil}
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
    icon(ix+well/2,iy+well/2,i==1 and (watch and 'chapter' or 'music') or 'online',C.pearl,C.deep)

    local tx=stacked and ix+well+16 or x+w/2
    local ty=stacked and y+(alternate and h/2-20 or h/2-12) or iy+well+16
    local align=stacked and 4 or 5
    local clip={stacked and tx or x+12,y+4,x+w-12,y+h-4}
    X.label(tx,ty,title,22,fg,align,font,clip,false,false)
    if alternate then X.label(tx,ty+21,alternate,12,sub,align,alt_font,clip,false,false) end

    local j=i==1 and (watch and '再生中の動画を共有' or '手元の音楽を友達に配信') or '招待を貼り付けて参加'
    local e=i==1 and (watch and 'Share the video playing now' or 'Share your local music') or 'Paste an invite to join'
    if i==1 and watch and not X.jam_video_available() then j,e='動画を開いて視聴を開始','Open a video to host' end
    local explanation,_,font_name=names(j,e)
    X.label(tx,ty+(alternate and 43 or 25),explanation,13,sub,align,font_name,clip,false,false)
    hit(id,x,y-sink,w,h,row.fn,i)
end

local function playback_status(r)
    if r.offline then return 'reconnecting' end
    local status=(r.state or {}).status or 'waiting'
    if r.music_copy_id and (status=='playing' or status=='buffering') then return 'playing' end
    if status=='playing' and ((r.role=='guest' and not r.listener)
        or (r.role=='host' and (not r.encoder or not r.encoder.sent_list))) then
        return 'buffering'
    end
    return status
end

function X.jam_status_text(r)
    return status_text(playback_status(r),r.watch,r.role=='guest')
end

local function display(x,y,w,h,track,status,room,guest_count)
    local role=room and room.role
    local interactive=X.jam_can_control(room) or room and room.watch and room.role=='host'
        and (status=='playing' or status=='paused' or status=='buffering')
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

local function watch_timeline(r,x,y,w,position,duration)
    local track=(r.state or {}).track or {}
    local can_seek=track.can_seek~=false and not track.live
    if r.role=='host' then can_seek=can_seek and gb('seekable',false) end
    local ready=can_seek and position and duration and duration>0
    local interactive=ready and (r.role=='host' or X.jam_can_control(r))
    local left,right=x+67,x+w-67
    X.label(x+12,y+11,ready and clock(position) or '—',11,C.pearl,4,NUM)
    X.label(x+w-12,y+11,track.live and tr('ライブ','Live') or ready and clock(duration) or '—',11,C.pearl,6,NUM)
    X.closed_track(left,y+7,right-left,8,ready and clamp(position/duration,0,1) or 0,interactive)
    if interactive then
        hit('jam-watch-seek',left,y,right-left,22,function(px)
            local target=clamp((px-left)/(right-left),0,1)*duration
            if r.role=='host' then mp.commandv('seek',tostring(target),'absolute','exact')
            else X.jam_control('seek',target) end
        end)
    end
end

local function watch_control_strip(r,x,y,w)
    local track=r.state and r.state.track
    local live=track and track.live
    local shared=r.role=='host' and r.interactive or r.role=='guest' and r.state and r.state.interactive
    local guest_video=r.role=='guest' and r.listener
    local action_width=math.min(170,math.floor(w*(guest_video and .28 or .43)))
    local control_x=x+w-action_width-8
    local window_x=control_x-action_width-5
    local right=(guest_video and window_x or control_x)-8
    bevel(x,y,w,54,mix(C.panel,C.deep,.43),C.deep,0)
    X.label(x+13,y+16,tr(shared and 'ゲストも再生を操作できます' or 'ホストが再生を操作',
        shared and 'Guests can control playback' or 'Host controls playback'),12,C.pearl,4,EN,{x+10,y+4,right,y+27},true,true)
    X.label(x+13,y+36,live and tr('再開すると全員がライブ位置に戻ります','Resume returns everyone to the live edge')
        or (r.role=='guest' and not r.listener) and tr('動画は再生開始後に開きます','The video opens when playback starts')
        or guest_video and tr('音量は自分の端末のみ','Volume is local to you')
        or tr('音声・字幕・再生速度','Audio, subtitles and playback speed'),10,C.mute,4,EN,{x+10,y+25,right,y+51},false,true)
    if guest_video then
        button('jam-watch-video',window_x,y+8,action_width,38,'動画ウィンドウ','Video window',X.jam_show_video)
    end
    button('jam-watch-controls',control_x,y+8,action_width,38,'再生設定','Playback controls',
        function() set_mode('watch-controls') end,false,nil,nil,nil,.24)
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

local function queue(rows,x,y,w,h)
    X.deck_heading(x,y,w,'共有キュー','Shared queue',#rows)
    local top=y+25
    bevel(x,top,w,h-25,mix(C.panel,C.deep,.57),C.deep,0)
    local inset=6
    local width=w-27
    local start=top+inset
    local height=h-25-inset*2
    local pitch=34
    local cap=math.max(1,math.floor(height/pitch))
    X.list_geometry={x=x,y=top,w=w,h=h-25,count=cap,mode=mode}
    offset=clamp(offset,0,math.max(0,#rows-cap))
    if input_mode=='keyboard' then X.scroll_selection(#rows,cap) end
    if #rows==0 then empty_message(x,start,w,height,'ホストが曲を追加すると表示されます','Tracks appear when the host queues them') end
    local number_width=math.max(30,#tostring(#rows)*9+8)
    for i=offset+1,math.min(offset+cap,#rows) do
        local row=rows[i]
        local left=x+inset;local ry=start+(i-offset-1)*pitch
        local id='row'..i;local hot=focused(id,sel==i)
        local current=row.place=='current'
        local bg=current and mix(C.deep,C.jade,.20) or (i%2==0 and mix(C.deep,C.panel,.32) or C.deep)
        local fg,muted=C.pearl,C.mute
        if row.fn and hot then fg,muted=X.key_face(left,ry,width,pitch-2,.65)
        else
            rect(left,ry,width,pitch-2,bg)
            rect(left,ry+pitch-2,width,1,hot and C.edge or C.line)
            if hot then rect(left,ry,2,pitch-2,C.edge) end
        end
        if current then rect(left,ry,3,pitch-2,C.jade) end
        local mid=ry+(pitch-2)/2
        local right=left+width-(row.fn and 23 or 9)
        local place=places[row.place]
        local tag=place and tr(place[1],place[2]) or ''
        local badge=math.min(width*.42,math.ceil(X.text_width(tag,10,EN))+12)
        local tx=left+number_width+8
        X.label(left+number_width,mid,string.format('%02d',i),11,muted,6,NUM,{left+5,ry,tx,ry+pitch},false,true)
        X.label(tx,mid,row.title,14,fg,4,'KAIRO_MEDIA_EN',{tx,ry,right-badge-6,ry+pitch},false,true)
        X.label(right,mid,tag,10,muted,6,EN,{right-badge,ry,right,ry+pitch},false,true)
        if row.fn then
            txt(left+width-10,mid,'›',16,fg,5,EN,nil,false,true)
            hit(id,left,ry,width,pitch-2,row.fn,i)
        end
    end
    X.scrollbar('scroll-jams',x+w-12,start,cap*pitch-2,#rows,cap,offset,function(v)
        offset=v;sel=clamp(sel,offset+1,math.min(#rows,offset+cap))
    end)
end

local function queue_switch(x,y,w,on,watch)
    local id='jam-queue-switch'
    local fg,sub,sink=X.button_face(id,x,y,w,36,false,nil,on and .30 or .13)
    local face_y=y+sink
    local on_text,off_text=tr('オン','On'),tr('オフ','Off')
    local state=on and on_text or off_text
    local right=x+w-10
    local state_width=math.max(X.text_width(on_text,11,EN,true),X.text_width(off_text,11,EN))
    local state_left=right-math.ceil(state_width)-3
    local title,alternate,font,alt_font=names(watch and 'ゲストの操作' or '共同操作',watch and 'Guest controls' or 'Interactive')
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
    back_button(x,y,back_w)
    local end_x=x+w-end_w
    if r.role=='host' then
        local toggle_w=math.min(228,math.floor(w*.38))
        local invite_w=math.min(156,w-back_w-end_w-toggle_w-24)
        local toggle_x=end_x-toggle_w-10
        button('jam-copy-invite',toggle_x-invite_w-6,y,invite_w,36,'招待をコピー','Copy invite',
            function() copy_invite(r.invite) end,false,nil,nil,nil,.28,'copy')
        queue_switch(toggle_x,y,toggle_w,r.interactive,r.watch)
        button('jam-end',end_x,y,end_w,36,r.watch and 'ルームを終了' or 'ジャムを終了',r.watch and 'End room' or 'End Jam',X.jam_leave)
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

function X.draw_jams()
    local r,opening,watch=view_room()
    local rows=X.jam_rows()
    local actions=mode=='jam-track'
    local switching=mode=='jam-switch'
    local lobby=not r and not opening and not actions and not switching
    local stacked=lobby and X.portrait_layout
    local w,h=X.menu_size(820,actions and 258 or switching and 258 or (lobby and 318 or opening and 246 or watch and 318 or 470),
        actions and 258 or switching and 302 or (lobby and 408 or opening and 246 or watch and 390 or 620))
    local j,e='ジャム','Jams'
    if actions then j,e='キュー操作','Queue actions'
    elseif switching then j,e='ルームを切り替えますか？','Change room?'
    elseif watch then j,e='一緒に観る','Watch Together' end
    local x,y=frame(w,h,j,e)
    local left,width=x+12,w-24
    local top,foot=y+56,y+h-46
    sel=clamp(sel,1,math.max(1,#rows))
    if lobby then
        local cx,cy,cw,ch=centered_bounds(left,top,width,foot-top-8,730,stacked and 288 or 166)
        local gap=10
        local card_w=stacked and cw or math.floor((cw-gap*(#rows-1))/#rows)
        local card_h=stacked and math.floor((ch-gap*(#rows-1))/#rows) or ch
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
    elseif actions then
        local item=selected_track(r)
        local cx,cy,cw,ch=centered_bounds(left,top,width,foot-top-8,620,#rows>0 and 134 or 124)
        bevel(cx,cy,cw,64,C.deep,mix(C.deep,C.panel,.30),0)
        X.label(cx+12,cy+15,tr('キュー操作','Queue actions'),11,C.mute,4,EN,{cx+12,cy+4,cx+cw-12,cy+28},false,true)
        X.label(cx+12,cy+42,item and item.title or '—',20,C.lcd,4,'KAIRO_MEDIA_EN',
            {cx+12,cy+27,cx+cw-12,cy+62},false,true)
        local gap=6
        if #rows==0 then empty_message(cx,cy+68,cw,ch-68,'この曲は編集できません','This track can no longer be edited') end
        for i,row in ipairs(rows) do
            local a=math.floor((i-1)*(cw+gap)/#rows)
            local b=math.floor(i*(cw+gap)/#rows)-gap
            row_button(row,i,cx+a,cy+75,b-a,42)
        end
        back_button(left,foot,120)
    elseif opening then
        local cx,cy,cw=centered_bounds(left,top,width,foot-top-8,660,103)
        display(cx,cy,cw,86,nil,'connecting')
        row_button(rows[1],1,left+width-145,foot,145,36)
        back_button(left,foot,120)
    else
        local current=r.state and r.state.track and r.state.track.title
        for _,row in ipairs(rows) do if row.place=='current' then current=row.title;break end end
        local status=playback_status(r)
        local count=r.role=='host' and r.guest_count or r.state and r.state.guest_count
        if watch then
            local wx,wy,ww=centered_bounds(left,top,width,foot-top-8,790,184)
            display(wx,wy,ww,88,current,status,r,count)
            local position,duration=gn('time-pos',0),gn('duration',0)
            if r.role=='guest' then local _,_,pos,dur=X.jam_guest_media();position,duration=pos,dur end
            watch_timeline(r,wx,wy+93,ww,position,duration)
            watch_control_strip(r,wx,wy+122,ww)
        else
            display(left,top,width,88,current,status,r,count)
            local queue_top=top+100
            queue(rows,left,queue_top,width,foot-10-queue_top)
        end
        room_footer(r,left,foot,width)
    end
end
