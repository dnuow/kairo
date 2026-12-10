list_names.jams={'ジャム','Jams'}
list_names['jam-track']={'キュー操作','Queue actions'}

local selected_id
local function tr(j,e) return X.language_text(j,e) end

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

function X.jam_open() set_mode('jams') end

local function open_track(id)
    selected_id=id
    set_mode('jam-track')
end

local function make_row(j,e,fn,value)
    return {title=tr(j,e),fn=fn,value=value}
end

function X.jam_rows()
    local r,opening,relay=X.jam_room()
    local rows={}
    if mode=='jam-track' then
        if not r or r.role~='guest' or r.offline or not r.state.interactive then return rows end
        for i,item in ipairs(r.state.queue or {}) do
            if item.id==selected_id and item.place~='unavailable' then
                local function change(action) X.jam_queue(action,item.id);back() end
                rows[1]=make_row('もう一度追加','Add again',function() change('add') end)
                if item.place=='next' then
                    local prev,next=r.state.queue[i-1],r.state.queue[i+1]
                    if prev and prev.place=='next' then rows[#rows+1]=make_row('上に移動','Move up',function() change('up') end) end
                    if next and next.place=='next' then rows[#rows+1]=make_row('下に移動','Move down',function() change('down') end) end
                end
                break
            end
        end
        return rows
    end
    if opening then return rows end
    if not r then
        return {
            make_row('ジャムを開始','Start Jam',function()
                if relay~='' then X.jam_start(relay)
                else X.text_input(tr('ジャムのリレー URL','Jam relay URL'),'',X.jam_start) end
            end),
            make_row('ジャムに参加','Join Jam',function() X.text_input(tr('ジャムの招待を貼り付け','Paste Jam invite'),'',X.jam_join) end),
        }
    end
    local state=r.state or {}
    if r.role=='host' then
        rows[#rows+1]=make_row('招待をコピー','Copy invite',function() copy_invite(r.invite) end)
        rows[#rows+1]=make_row('キューの共同編集','Interactive queue',X.jam_toggle_queue,r.interactive and tr('オン','On') or tr('オフ','Off'))
        rows[#rows+1]=make_row('ジャムを終了','End Jam',X.jam_leave)
    else
        rows[#rows+1]=make_row('ジャムから退出','Leave Jam',X.jam_leave)
    end
    local labels={current={'再生中','Now playing'},past={'再生済み','Played'},next={'次の曲','Up next'},unavailable={'対象外','Unavailable'}}
    for _,item in ipairs(state.queue or {}) do
        local label=labels[item.place]
        local action=r.role=='guest' and state.interactive and not r.offline and item.place~='unavailable'
        rows[#rows+1]={title=item.title,value=label and tr(label[1],label[2]),
            fn=action and function() open_track(item.id) end or nil}
    end
    return rows
end

function X.draw_jams()
    local r,opening=X.jam_room()
    local rows=X.jam_rows()
    local w,h=X.menu_size(710,450,580)
    if not X.full_app_presentation() and (not r or mode=='jam-track') then
        h=math.min(h,147+39*math.max(2,#rows))
    end
    local x,y=frame(w,h,mode=='jam-track' and 'キュー操作' or 'ジャム',mode=='jam-track' and 'Queue actions' or 'Jams')
    local bx,bw=x+12,w-24
    local top=y+91
    local cap=math.max(1,math.floor((y+h-52-top)/39))
    local desc=tr('招待限定のオーディオ配信','Private audio rooms')
    if opening then desc=tr('接続中…','Connecting…')
    elseif r and r.offline then desc=tr('再接続中…','Reconnecting…')
    elseif r then
        local state=r.state or {}
        local labels={waiting={'楽曲を待っています','Waiting for local audio'},paused={'ホストが一時停止中','Host paused'},
            buffering={'バッファリング中…','Buffering…'},playing={'配信中','Streaming'},
            unsupported={'このメディアは配信できません','This media cannot be streamed'}}
        local status=labels[state.status] or labels.waiting
        desc=tr(status[1],status[2])
        if state.status=='playing' and ((r.role=='guest' and not r.listener)
            or (r.role=='host' and (not r.encoder or not r.encoder.sent_list))) then
            desc=tr('バッファリング中…','Buffering…')
        end
        if mode=='jam-track' then
            for _,item in ipairs(state.queue or {}) do if item.id==selected_id then desc=item.title;break end end
        end
    end
    bevel(bx,y+54,bw,31,mix(C.chrome,C.panel,.35),C.deep,1)
    X.label(bx+10,y+69,desc,13,C.pearl,4,EN,{bx+8,y+55,bx+bw-8,y+84},false,true)
    X.list_geometry={x=bx,y=top,w=bw,h=math.max(0,y+h-50-top),count=cap,mode=mode}
    sel=clamp(sel,1,math.max(1,#rows));offset=clamp(offset,0,math.max(0,#rows-cap))
    if input_mode=='keyboard' then X.scroll_selection(#rows,cap) end
    for i=offset+1,math.min(#rows,offset+cap) do
        local row=rows[i]
        local id='row'..i
        local ry=top+(i-offset-1)*39
        local fg,subfg=X.key_face(bx,ry,bw-12,35,focused(id,sel==i) and .87 or .13)
        local right=bx+bw-20
        local side=row.value and math.min(bw*.38,math.max(50,X.text_width(row.value,10,EN)+12)) or 0
        X.label(bx+10,ry+17,row.title,13,fg,4,EN,{bx+5,ry,right-side,ry+35},false,true)
        if row.value then X.label(right,ry+17,row.value,10,subfg,6,EN,{right-side,ry,right,ry+35},false,true) end
        hit(id,bx,ry,bw-12,35,function() sel=i;if row.fn then row.fn() end end,i)
    end
    X.scrollbar('scroll-jams',bx+bw-8,top,cap*39-4,#rows,cap,offset,function(v) offset=v;sel=clamp(sel,offset+1,math.min(#rows,offset+cap)) end)
    X.role_soft(bx,y+h-45,math.min(155,bw),{{'戻る','Back',back,false,'nav'}},34)
end
