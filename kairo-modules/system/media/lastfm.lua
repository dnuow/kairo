local ok_bit,bit=pcall(require,'bit')
if not ok_bit or type(bit)~='table' then
    local ok_b32,b32=pcall(require,'bit32')
    if ok_b32 and type(b32)=='table' then
        bit={
            band=b32.band,bor=b32.bor,bxor=b32.bxor,bnot=b32.bnot,
            rol=b32.lrotate,
            tobit=function(n) n=n%4294967296;return n>=2147483648 and n-4294967296 or n end,
        }
    else
        local function u32(n) return n%4294967296 end
        local function bitop(a,b,fn)
            local r,p=0,1
            a,b=u32(a),u32(b)
            for _=1,32 do
                local da,db=a%2,b%2
                if fn(da,db) then r=r+p end
                a=(a-da)/2;b=(b-db)/2;p=p*2
            end
            return r
        end
        bit={
            band=function(a,b) return bitop(a,b,function(x,y) return x==1 and y==1 end) end,
            bor=function(a,b) return bitop(a,b,function(x,y) return x==1 or y==1 end) end,
            bxor=function(a,b) return bitop(a,b,function(x,y) return x~=y end) end,
            bnot=function(a) return 4294967295-u32(a) end,
            rol=function(a,n) a=u32(a);n=n%32;local hi=math.floor(a*(2^n));return (hi%4294967296)+math.floor(hi/4294967296) end,
            tobit=function(n) n=u32(n);return n>=2147483648 and n-4294967296 or n end,
        }
    end
end
local API_KEY='ff0bff28803dac21d09fe1fca416c098'
local API_SECRET='8b158eb397d274ea6ec6b1598772b21b'
local API_URL='https://ws.audioscrobbler.com/2.0/'
local is_win=package.config:sub(1,1)=='\\'
local curl_bin=is_win and 'curl.exe' or 'curl'

local md5_k={}
for i=1,64 do md5_k[i]=math.floor(math.abs(math.sin(i))*4294967296) end
local md5_s={
    7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,
    5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
    4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,
    6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21
}

local function md5(msg)
    local len=#msg
    local pad_len=(55-len)%64
    local bit_len=len*8
    local lo=bit_len%4294967296
    local hi=math.floor(bit_len/4294967296)
    local function le32(n)
        return string.char(n%256,math.floor(n/256)%256,math.floor(n/65536)%256,math.floor(n/16777216)%256)
    end
    msg=msg..'\128'..string.rep('\0',pad_len)..le32(lo)..le32(hi)
    local a0,b0,c0,d0=0x67452301,0xefcdab89,0x98badcfe,0x10325476
    local band,bor,bxor,bnot,rol,tobit=bit.band,bit.bor,bit.bxor,bit.bnot,bit.rol,bit.tobit
    for chunk=1,#msg,64 do
        local m={}
        for j=0,15 do
            local b1,b2,b3,b4=msg:byte(chunk+j*4,chunk+j*4+3)
            m[j]=b1+b2*256+b3*65536+b4*16777216
        end
        local a,b,c,d=a0,b0,c0,d0
        for i=0,63 do
            local f,g
            if i<16 then
                f=bor(band(b,c),band(bnot(b),d));g=i
            elseif i<32 then
                f=bor(band(d,b),band(bnot(d),c));g=(5*i+1)%16
            elseif i<48 then
                f=bxor(bxor(b,c),d);g=(3*i+5)%16
            else
                f=bxor(c,bor(b,bnot(d)));g=(7*i)%16
            end
            local tmp=tobit(a+f+md5_k[i+1]+m[g])
            a=d;d=c;c=b
            b=tobit(b+rol(tmp,md5_s[i+1]))
        end
        a0=tobit(a0+a);b0=tobit(b0+b);c0=tobit(c0+c);d0=tobit(d0+d)
    end
    local function hex_le(n)
        if n<0 then n=n+4294967296 end
        return string.format('%02x%02x%02x%02x',n%256,math.floor(n/256)%256,math.floor(n/65536)%256,math.floor(n/16777216)%256)
    end
    return hex_le(a0)..hex_le(b0)..hex_le(c0)..hex_le(d0)
end

local function sign_params(params)
    local keys={}
    for k in pairs(params) do
        if k~='format' and k~='callback' then keys[#keys+1]=k end
    end
    table.sort(keys)
    local parts={}
    for i=1,#keys do
        parts[#parts+1]=keys[i]..tostring(params[keys[i]])
    end
    parts[#parts+1]=API_SECRET
    return md5(table.concat(parts))
end

local function lfm_call(http_method,params,cb)
    params.api_key=API_KEY
    params.api_sig=sign_params(params)
    params.format='json'
    local args={curl_bin,'-sS','-m','10'}
    if http_method=='POST' then
        args[#args+1]='-X';args[#args+1]='POST'
    else
        args[#args+1]='-G'
    end
    args[#args+1]=API_URL
    for k,v in pairs(params) do
        args[#args+1]='--data-urlencode'
        args[#args+1]=k..'='..tostring(v)
    end
    mp.command_native_async({name='subprocess',args=args,playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,res)
        if not ok or not res or res.status~=0 then
            if cb then cb(nil,'Connection unavailable') end
            return
        end
        local data=utils.parse_json(res.stdout or '')
        if type(data)~='table' then
            if cb then cb(nil,'Request failed') end
            return
        end
        if data.error then
            if cb then cb(nil,tostring(data.message or ('Error '..tostring(data.error))),tonumber(data.error)) end
            return
        end
        if cb then cb(data,nil) end
    end)
end

local function open_browser(url)
    X.open_url(url)
end

local lfm_state='Disabled'
local auth_timer=nil
local auth_token=nil
local auth_attempts=0
local track_state=nil
local outbox=path('~~/')
local pid=tostring(utils.getpid())
local serial=0
local submitting=false
local retry_at=0
local retry_delay=5
local function account_prefix()
    local user=(prefs.lastfm_user or ''):lower()
    local owner=user~='' and user or ('session:'..prefs.lastfm_session)
    return 'kairo-scrobble-'..md5(owner)..'-'
end

local function set_lfm_state(s)
    if lfm_state~=s then lfm_state=s;dirty=true end
end

function X.lastfm_connected()
    return type(prefs.lastfm_session)=='string' and prefs.lastfm_session~=''
end

function X.lastfm_status()
    if auth_token then return X.ui_text('Authorizing in browser') end
    if not X.lastfm_connected() then
        return prefs.lastfm_enabled=='yes' and X.ui_text('Not connected') or X.ui_text('Disabled')
    end
    if prefs.lastfm_enabled~='yes' then return X.ui_text('Disabled') end
    if lfm_state=='Disabled' or lfm_state=='Not connected' then
        return X.ui_text('Connected')..(prefs.lastfm_user and prefs.lastfm_user~='' and (' (@'..prefs.lastfm_user..')') or '')
    end
    return X.ui_text(lfm_state)
end

function X.lastfm_account_label()
    if auth_token then return X.ui_text('Authorizing in browser') end
    if X.lastfm_connected() then
        local u=prefs.lastfm_user and prefs.lastfm_user~='' and ('@'..prefs.lastfm_user..' · ') or ''
        return u..X.ui_text('Disconnect')
    end
    return X.ui_text('Connect')
end

local function cancel_auth()
    if auth_timer then auth_timer:kill();auth_timer=nil end
    auth_token=nil;auth_attempts=0
end

function X.lastfm_disconnect()
    cancel_auth()
    prefs.lastfm_session=''
    prefs.lastfm_user=''
    save_prefs()
    set_lfm_state('Not connected')
    toast(X.language_text('Last.fm 連携を解除しました','Disconnected from Last.fm'))
    dirty=true
end

function X.lastfm_toggle_account()
    if auth_token then
        cancel_auth()
        set_lfm_state('Not connected')
        toast(X.language_text('Last.fm 認証を中止しました','Last.fm authorization canceled'))
        dirty=true
        return
    end
    if X.lastfm_connected() then
        X.lastfm_disconnect()
        return
    end
    set_lfm_state('Authorizing in browser')
    toast(X.language_text('ブラウザで Last.fm を認証してください','Authorizing Last.fm in browser...'))
    lfm_call('GET',{method='auth.getToken'},function(data,err)
        local tok=data and data.token
        if not tok or tok=='' then
            set_lfm_state('Authorization failed')
            toast(X.language_text('Last.fm 認証に失敗しました','Last.fm authorization failed')..(err and (': '..err) or ''))
            return
        end
        auth_token=tok;auth_attempts=0
        open_browser('https://www.last.fm/api/auth/?api_key='..API_KEY..'&token='..tok)
        if auth_timer then auth_timer:kill() end
        auth_timer=mp.add_periodic_timer(3,function()
            if not auth_token then cancel_auth();return end
            auth_attempts=auth_attempts+1
            if auth_attempts>40 then
                cancel_auth()
                set_lfm_state('Authorization failed')
                toast(X.language_text('Last.fm 認証がタイムアウトしました','Last.fm authorization timed out'))
                return
            end
            lfm_call('GET',{method='auth.getSession',token=auth_token},function(res,_,code)
                local sess=res and res.session
                if sess and sess.key and sess.key~='' then
                    cancel_auth()
                    prefs.lastfm_session=tostring(sess.key)
                    prefs.lastfm_user=tostring(sess.name or '')
                    prefs.lastfm_enabled='yes'
                    save_prefs()
                    set_lfm_state('Connected')
                    toast(X.language_text('Last.fm に接続しました: ','Connected to Last.fm: ')..(prefs.lastfm_user~='' and ('@'..prefs.lastfm_user) or ''))
                    dirty=true
                elseif code and code~=14 and code~=4 then
                    cancel_auth()
                    set_lfm_state('Authorization failed')
                    toast(X.language_text('Last.fm 認証に失敗しました','Last.fm authorization failed'))
                end
            end)
        end)
    end)
end

-- A play has its own file. Renaming claims it across player instances.
-- Claims outlive curl's timeout and become retryable after a crashed player exits.
local function flush_queue()
    if submitting or mp.get_time()<retry_at or not X.lastfm_connected() or prefs.lastfm_enabled~='yes' then return end
    retry_at=mp.get_time()+60
    local prefix=account_prefix()
    local oldest,original
    for _,name in ipairs(utils.readdir(outbox,'files') or {}) do
        if name:sub(1,#prefix)==prefix then
            local base,lease=name:match('^(.-%.json)%.sending%-(%d+)%-%d+$')
            if name:match('%.json$') then base=name end
            if base and (not lease or os.time()>=tonumber(lease)) and (not original or base<original) then
                oldest,original=name,base
            end
        end
    end
    if not oldest then return end
    local pending=utils.join_path(outbox,original)
    local claim=pending..'.sending-'..(os.time()+120)..'-'..pid
    if not os.rename(utils.join_path(outbox,oldest),claim) then retry_at=0;return end
    local item=read(claim)
    if type(item.artist)~='string' or type(item.track)~='string' or not tonumber(item.timestamp) then
        os.rename(claim,pending..'.invalid');mp.msg.warn('Unreadable Last.fm queue entry retained');return
    end
    local session=prefs.lastfm_session
    local p={method='track.scrobble',sk=session,artist=item.artist,track=item.track,timestamp=tostring(item.timestamp)}
    if item.album and item.album~='' then p.album=item.album end
    if tonumber(item.duration) then p.duration=tostring(math.floor(item.duration)) end
    submitting=true
    lfm_call('POST',p,function(data,_,code)
        submitting=false
        local counts=data and data.scrobbles and data.scrobbles['@attr']
        if counts and tonumber(counts.accepted)==1 then
            if not os.remove(claim) then mp.msg.warn('Could not remove acknowledged Last.fm play') end
            retry_delay=5;retry_at=0
            if session==prefs.lastfm_session then set_lfm_state('Scrobbled: '..item.track) end
            mp.add_timeout(.2,flush_queue)
        elseif (counts and tonumber(counts.ignored)==1) or code==6 then
            os.rename(claim,pending..'.rejected')
            mp.msg.warn('Last.fm declined this play; retained the rejected entry')
            retry_at=0;mp.add_timeout(.2,flush_queue)
        else
            os.rename(claim,pending)
            retry_at=mp.get_time()+retry_delay
            retry_delay=math.min(300,retry_delay*2)
            if code==9 and session==prefs.lastfm_session then
                prefs.lastfm_session='';save_prefs();set_lfm_state('Not connected')
            end
        end
    end)
end

local function current_track_info(guest)
    if not guest and idle() then return nil end
    if X.integration_media_kind and X.integration_media_kind()~='music' then return nil end
    local t=guest and guest.meta or X.music_tags and X.music_tags() or {}
    local title=tostring(t.title or ''):gsub('^%s+',''):gsub('%s+$','')
    local artist=tostring(t.artist or ''):gsub('^%s+',''):gsub('%s+$','')
    local album=tostring(t.album or ''):gsub('^%s+',''):gsub('%s+$','')
    local server=not guest and X.media_server_metadata and X.media_server_metadata(gp('path',''))
    if server then
        if title=='' or title=='Media server item' or title:find('://',1,true) then title=server.title or '' end
        if artist=='' or artist=='Unknown artist' then artist=server.artist or '' end
        if album=='' or album=='Unknown album' then album=server.album or '' end
        if title=='Media server item' or title:find('://',1,true) or artist:find('://',1,true) or album:find('://',1,true) then return nil end
    end
    if title=='' or artist=='' or artist=='Unknown artist' then return nil end
    if album=='Unknown album' then album='' end
    local dur=guest and guest.duration or mp.get_property_number('duration',0) or 0
    if dur<=0 and server then dur=tonumber(server.duration) or 0 end
    return {path=guest and guest.path or gp('path',''),title=title,artist=artist,album=album,duration=dur}
end

local function send_now_playing(tr)
    if not tr or not X.lastfm_connected() or prefs.lastfm_enabled~='yes' then return end
    local p={
        method='track.updateNowPlaying',
        sk=prefs.lastfm_session,
        artist=tr.artist,
        track=tr.title,
    }
    if tr.album~='' then p.album=tr.album end
    if tr.duration>=30 then p.duration=tostring(math.floor(tr.duration)) end
    lfm_call('POST',p,function(data,_,code)
        if data then
            set_lfm_state('Now playing: '..tr.title)
        elseif code==9 and prefs.lastfm_session==p.sk then
            prefs.lastfm_session='';save_prefs();set_lfm_state('Not connected')
        end
    end)
end

local function send_scrobble(tr)
    serial=serial+1
    local name=string.format('%s%d-%s-%d-%d.json',account_prefix(),tr.started_epoch,pid,serial,math.random(100000,999999))
    local file=utils.join_path(outbox,name)
    local item={artist=tr.artist,track=tr.title,album=tr.album,duration=tr.duration,timestamp=tr.started_epoch}
    -- Some mpv versions return a second (error) value. file:write treats
    -- every argument as data, including nil on a successful encoding.
    local payload=utils.format_json(item)
    if not payload then return false end
    local tmp=file..'.new'
    local f=io.open(tmp,'wb')
    if not f then return false end
    local written=f:write(payload)
    local closed=f:close()
    if not written or not closed or not os.rename(tmp,file) then os.remove(tmp);return false end
    if retry_delay==5 then retry_at=0 end
    flush_queue()
    return true
end

local function reset_track()
    track_state=nil
end

local function lfm_tick()
    if prefs.lastfm_enabled~='yes' or not X.lastfm_connected() then reset_track();return end
    flush_queue()
    local guest=X.integration_guest and X.integration_guest()
    if (guest and not guest.path) or (not guest and idle()) then reset_track();return end
    local paused=guest and guest.paused or (not guest and
        (gb('pause',false) or gb('paused-for-cache',false) or gb('seeking',false)))
    local now=mp.get_time()
    local cur_path=guest and guest.path or gp('path','')
    if not track_state or track_state.path~=cur_path then
        local info=current_track_info(guest)
        if not info then track_state=nil;return end
        track_state={
            path=info.path,title=info.title,artist=info.artist,album=info.album,duration=info.duration,
            started_epoch=os.time(),blocked=paused,last_tick=now,played=0,np_sent=false,scrobbled=false
        }
        return
    end
    local dur=guest and guest.duration or mp.get_property_number('duration',0) or 0
    if dur>0 then track_state.duration=dur end
    if not paused and not track_state.blocked then
        local dt=now-(track_state.last_tick or now)
        if dt>0 and dt<5 then track_state.played=track_state.played+dt end
    end
    track_state.blocked=paused
    track_state.last_tick=now
    if not track_state.np_sent and track_state.played>=3 then
        track_state.np_sent=true
        send_now_playing(track_state)
    end
    if not track_state.scrobbled and track_state.duration>=30 then
        local threshold=math.min(track_state.duration*0.5,240)
        if track_state.played>=threshold then
            track_state.scrobbled=send_scrobble(track_state)
            if not track_state.scrobbled then mp.msg.warn("Could not save the pending Last.fm play") end
        end
    end
end

mp.add_periodic_timer(1,lfm_tick)
mp.register_event('end-file',reset_track)
mp.register_event('file-loaded',reset_track)
