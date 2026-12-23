-- The preference selects a ceiling. Auto changes that ceiling only after
-- sustained measurements from the current encoder and its listeners.
local profiles={
    {name='High',id='high',width=1920,height=1080,crf=18,video=48000,audio=192},
    {name='Balanced',id='balanced',width=1920,height=1080,crf=20,video=20000,audio=192},
    {name='Low',id='low',width=1280,height=720,crf=22,video=8000,audio=160},
    {name='Economy',id='economy',width=854,height=480,crf=24,video=3000,audio=128,fps=30},
}
local modes={Auto=1,High=1,Balanced=2,Low=3,Economy=4}
local reasons={upload='network',encoder='encoding',guest='buffering'}
local grace,cooldown=8,15
local guest_window,guest_bad_seconds=12,4
local minimum_video,mux_reserve=256,64
-- Once Auto has stepped down through both intermediate tiers, another
-- guest stall needs room for control messages as well as the video.
local constrained_profile={id='economy',width=320,height=180,crf=34,video=minimum_video,audio=48,fps=16}

local function number(value)
    value=tonumber(value)
    if value and value==value and value~=math.huge and value~=-math.huge then return value end
end

local function now()
    return mp.get_time()
end

local function state(r)
    if type(r)~='table' or not r.watch then return end
    local mode=modes[prefs.watch_quality] and prefs.watch_quality or 'Auto'
    local key=tostring(r.track or '')..'\0'..tostring(r.path or '')
    local q=r.watch_quality
    if not q or q.key~=key or q.mode~=mode then
        q={key=key,mode=mode,index=modes[mode],reason=mode=='Auto' and 'initial' or 'manual',
            channels={},started=now(),changed=now()-cooldown,recovery_delay=45}
        -- Carry a short-lived recommendation only. Different content must
        -- always get a fresh measurement at the requested ceiling.
        local previous=r.watch_quality
        if mode=='Auto' and previous and previous.mode=='Auto' and previous.index>1
            and previous.reason~='encoding' and now()-previous.changed<90 then
            q.suggest=profiles[previous.index].name;q.suggest_until=previous.changed+90
        end
        r.watch_quality=q
    end
    return q
end

function X.watch_recommend(speed)
    -- Reserve 25% for bursts and control traffic. This is advice only.
    if not speed or speed<=0 then return end
    local budget=speed*.006
    for _,profile in ipairs(profiles) do
        if budget>=profile.video+profile.audio+mux_reserve then return profile.name end
    end
    return 'Economy'
end

local function dimensions(width,height,limit)
    if not width or not height or width<=0 or height<=0 then return 0,0 end
    local factor=math.min(1,limit.width/width,limit.height/height)
    return math.max(2,math.floor(width*factor/2)*2),math.max(2,math.floor(height*factor/2)*2)
end

local function measure_media(q,sample,t)
    if sample.kind~='upload' then return end
    local bytes,duration=number(sample.bytes),number(sample.duration)
    local segment=type(sample.segment)=='string' and sample.segment:match('^s(%d%d%d%d%d%d%d%d)%.ts$')
    segment=tonumber(segment)
    local media=q.media
    if not media or not segment or not bytes or bytes<=0 or bytes>8*1024*1024 or bytes%1~=0
        or not duration or duration<=0 or duration>20 or segment<=(media.last or -1)
        or media.at and t<media.at then return end
    media.last=segment;media.at=t;media.bytes=media.bytes+bytes;media.duration=media.duration+duration
    media.segments[#media.segments+1]={bytes,duration}
    if #media.segments>6 then
        local old=table.remove(media.segments,1)
        media.bytes=media.bytes-old[1];media.duration=media.duration-old[2]
    end
end

local function guest_budget(q,index,t)
    local media=q.media
    if not media or #media.segments<3 or media.duration<1.5 or t-(media.at or 0)>guest_window then return q.cap end
    if index==#profiles then return minimum_video end
    local profile=profiles[index]
    local offered=media.bytes*8/(media.duration*1000)
    local rate=q.rate_at and t-q.rate_at<=2 and q.rate
    local target=rate and math.min(offered*.85,rate*.75) or offered*.65
    return math.floor(math.max(minimum_video,math.min(q.cap or q.applied.video_kbps,q.applied.video_kbps,profile.video,
        target-profile.audio-mux_reserve)))
end

function X.watch_quality_plan(r,source_fps)
    local q=state(r)
    if not q then return end
    local profile=profiles[q.index]
    if q.index==#profiles and q.mode=='Auto' and q.cap==minimum_video then profile=constrained_profile end
    local fps=number(source_fps) or 0
    if fps<=0 or fps>1000 then fps=0 end
    local effective=profile.fps and fps>profile.fps and profile.fps or fps
    local filter=string.format("scale=w='min(%d,iw)':h='min(%d,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2",profile.width,profile.height)
    if profile.fps and fps>profile.fps then filter='fps='..profile.fps..','..filter end
    local width,height=dimensions(number(gn('video-params/w',0)),number(gn('video-params/h',0)),profile)
    local video=math.min(profile.video,q.cap or profile.video)
    local plan={vf=filter,gop=math.max(1,math.ceil((effective>0 and effective or 30)/2)),fps=effective,
        video_kbps=video,bufsize_kbps=math.floor(video/4),audio_kbps=profile.audio,
        crf=profile.crf,preset='veryfast',width=width,height=height,
        profile=profile.id,mode=q.mode,reason=q.reason,constrained=profile==constrained_profile}
    local epoch=tostring(r.epoch or '')
    if q.epoch~=epoch then
        q.epoch=epoch;q.started=now();q.channels={};q.guest_ready=false
        q.guest_at=nil;q.guest_sequence=nil;q.rate=nil;q.rate_at=nil;q.low_since=nil
    end
    local media_key=table.concat({epoch,profile.id,video,profile.audio,effective,width,height},':')
    if q.media_key~=media_key then
        q.media_key=media_key;q.media={segments={},bytes=0,duration=0}
    end
    -- Report the plan installed in this encoder, not a requested future tier.
    q.applied=plan
    return plan
end

function X.watch_quality_state(r)
    local q=state(r)
    local plan=q and q.applied
    if not plan then return end
    return {profile=plan.profile,mode=plan.mode,reason=plan.reason,width=plan.width,height=plan.height,
        fps=plan.fps,video_kbps=plan.video_kbps,audio_kbps=plan.audio_kbps}
end

local function guest_presence(q,r,sample,t)
    if q.guest_at and (t<=q.guest_at or t-q.guest_at<.2) then return false end
    local sequence=number(sample.sequence)
    if sequence and q.guest_sequence and sequence<=q.guest_sequence then return false end
    q.guest_at=t;q.guest_sequence=sequence or q.guest_sequence
    local count=number(sample.count) or 0
    local present=math.max(count,number(r.guest_count) or 0)
    if q.guest_count~=present then
        q.channels.guest=nil;q.rate=nil;q.rate_at=nil;q.low_since=nil
        if present>0 and (q.guest_count==nil or present>q.guest_count) then q.guest_grace=t+grace end
    end
    q.guest_count=present
    if count<1 then q.guest_ready=false;q.channels.guest=nil;return false end
    -- Explicit starvation comes only from an attached decoder. It must be
    -- able to request a smaller stream before its first successful refill.
    if (number(sample.ready) or 0)>0 or sample.starved==true or (number(sample.starved) or 0)>0 then q.guest_ready=true end
    return true
end

local function guest_pressure(channel,result,t,starved)
    -- Short recurring freezes can interrupt playback every few seconds
    -- without ever totalling four seconds. Count distinct decoder stalls
    -- separated by healthy playback, never repeated polls of a single stall.
    if channel.at and t-channel.at>4 then channel.stalls=nil;channel.in_stall=nil end
    if result=='good' then channel.in_stall=false end
    local recurring=false
    if starved and not channel.in_stall then
        channel.in_stall=true
        local stalls=channel.stalls or {}
        while stalls[1] and t-stalls[1]>guest_window do table.remove(stalls,1) end
        stalls[#stalls+1]=t
        channel.stalls=stalls
        recurring=#stalls>=3
    end
    local intervals=channel.pressure or {}
    if channel.at and t-channel.at<=4 then
        -- Credit at most one second after an observed state. Missing feedback
        -- cannot turn a stale starvation report into a long measured outage.
        intervals[#intervals+1]={channel.at,channel.at+math.min(t-channel.at,1),channel.result=='bad'}
    elseif channel.at then intervals={} end
    local recent,bad,count={},0,0
    for _,interval in ipairs(intervals) do
        local first=math.max(interval[1],t-guest_window)
        if interval[2]>first then
            interval[1]=first;recent[#recent+1]=interval
            if interval[3] then bad=bad+interval[2]-first;count=count+1 end
        end
    end
    channel.pressure=recent;channel.result=result
    return recurring or bad>=guest_bad_seconds and count>=4
end

local function encoder_ratio(channel,elapsed,duration,speed,t)
    local timing=channel.timing
    if not timing or channel.at and t-channel.at>4 then
        timing={samples={},duration=0,elapsed=0};channel.timing=timing
    end
    local expected=duration/speed
    timing.samples[#timing.samples+1]={expected,elapsed}
    timing.duration=timing.duration+expected;timing.elapsed=timing.elapsed+elapsed
    -- Production is observed on a timer. Average at least three seconds of
    -- media so a late poll followed by an early poll is not an encoder stall.
    while #timing.samples>1 and (timing.duration-timing.samples[1][1]>=3 or #timing.samples>32) do
        local old=table.remove(timing.samples,1)
        timing.duration=timing.duration-old[1];timing.elapsed=timing.elapsed-old[2]
    end
    return timing.elapsed/timing.duration
end

local function classify(q,sample,t,channel)
    local kind=sample.kind
    if kind=='guest' then
        local count=math.max(number(sample.count) or 0,q.guest_count or 0)
        local ready=number(sample.ready) or 0
        if t<(q.guest_grace or 0) then return end
        local buffered=number(sample.min_buffer_ms)
        if not buffered then return end
        local starved=sample.starved==true and 1 or number(sample.starved) or 0
        -- An automatic hold still waits for the guest's 600 ms readiness
        -- reserve. Do not discard that refill time as neutral delivery.
        local reserve=sample.held==true and 600 or 400
        if starved>0 or q.guest_ready and ready<count and buffered<reserve then return 'bad' end
        if ready>=count and buffered>=600 then return 'good' end
        return 'neutral'
    end
    local elapsed,duration=number(sample.elapsed),number(sample.duration)
    if not elapsed or not duration or elapsed<=0 or duration<=0 then return end
    local speed=number(sample.speed) or number(gn('speed',1)) or 1
    if speed<.25 or speed>4 then return end
    local ratio=elapsed*speed/duration
    if kind=='upload' then
        if ratio>.9 then return 'bad' end
        if ratio<=.5 then return 'good' end
    elseif kind=='encoder' then
        ratio=encoder_ratio(channel,elapsed,duration,speed,t)
        if ratio>1.15 then return 'bad' end
        if ratio<=1.05 then return 'good' end
    end
    return 'neutral'
end

function X.watch_quality_sample(r,sample)
    local q=state(r)
    if not q or q.mode~='Auto' or type(sample)~='table' or not reasons[sample.kind]
        or not q.applied or q.epoch~=tostring(sample.epoch or '')
        or q.epoch~=tostring(r.epoch or '') then return false end
    local t=number(sample.at) or now()
    if t<q.started or t>now()+1 then return false end
    -- The completed segment measures offered media demand even while startup
    -- or a display hold suppresses timing-based network/encoder decisions.
    measure_media(q,sample,t)
    -- Observe presence during startup too, so an existing guest does not get
    -- a second join grace after the encoder's seek/startup grace has elapsed.
    if sample.kind=='guest' and not guest_presence(q,r,sample,t) then return false end
    -- A paced stream measures delivery, not spare link capacity. Require
    -- a thin buffer AND sustained under-delivery before an early step down.
    local constrained=false
    if sample.kind=='guest' then
        local rate=number(sample.delivery_kbps)
        local media=q.media
        if rate and rate>0 and rate<=1000000 and not sample.paused and not sample.seeking then
            q.rate=rate;q.rate_at=t
            if (number(sample.min_buffer_ms) or 0)<1250 then q.thin_at=t end
            local thin=(number(sample.min_buffer_ms) or 60000)<950
            if thin and media and #media.segments>=3 and media.duration>=1.5 and t-media.at<=3
                and rate<media.bytes*.008/media.duration*.78 then
                if not q.low_at or t-q.low_at>1.5 then q.low_since=nil end
                q.low_since=q.low_since or t;q.low_at=t
                constrained=t-q.low_since>=1.4 and t>=q.started+4 and t>=(q.guest_grace or 0)-4
            else q.low_since=nil end
        else q.low_since=nil end
    end
    if (t<q.started+grace and not constrained) or sample.paused or sample.seeking then
        if sample.kind=='guest' or sample.kind=='encoder' then q.channels[sample.kind]=nil end
        return false
    end
    local channel=q.channels[sample.kind]
    if not channel then channel={};q.channels[sample.kind]=channel end
    if channel.at and (t<=channel.at or t-channel.at<.2) then return false end
    local sequence=number(sample.sequence)
    if sequence and channel.sequence and sequence<=channel.sequence then return false end
    local result=constrained and 'bad' or classify(q,sample,t,channel)
    if not result then return false end
    if channel.at and t-channel.at>4 then
        channel.bad_since=nil;channel.bad_count=0;channel.good_since=nil;channel.good_count=0
    end
    local pressure=sample.kind=='guest' and guest_pressure(channel,result,t,
        sample.starved==true or (number(sample.starved) or 0)>0)
    channel.at=t;channel.sequence=sequence or channel.sequence
    if result=='bad' then
        channel.bad_since=channel.bad_since or t;channel.bad_count=(channel.bad_count or 0)+1
        channel.good_since=nil;channel.good_count=0
    elseif result=='good' then
        channel.good_since=channel.good_since or t;channel.good_count=(channel.good_count or 0)+1
        channel.bad_since=nil;channel.bad_count=0
    else
        channel.bad_since=nil;channel.bad_count=0;channel.good_since=nil;channel.good_count=0
    end
    if t-q.changed<cooldown then return false end
    -- Pressure describes the previous interval. Do not discard a newly
    -- filled, ready guest buffer by restarting the encoder on that report.
    -- Keep the history so a renewed stall can still lower quality promptly.
    local downgrade=constrained or sample.kind=='guest' and pressure and result~='good' or sample.kind~='guest' and result=='bad'
        and channel.bad_count>=4 and t-channel.bad_since>=4
    if downgrade then
        local index=math.min(#profiles,q.index+1)
        local cap=sample.kind=='guest' and guest_budget(q,index,t) or q.cap
        if index==q.index and (sample.kind~='guest' or not cap or cap>=q.applied.video_kbps) then return false end
        if q.last_up and t-q.last_up<30 then q.recovery_delay=math.min(180,q.recovery_delay*2) end
        q.index=index;q.cap=cap;q.reason=reasons[sample.kind];q.changed=t;q.channels={}
        return true
    end
    if q.index<=1 and not q.cap or result~='good' then return false end
    -- A step back up replaces the HLS stream. Defer it when the
    -- guest can play, but lacks headroom for another encoder transition.
    if q.thin_at and t-q.thin_at<12 then return false end
    if q.cap then
        -- A budget set by guest pressure cannot recover on fast local PUTs
        -- alone while remote feedback or encoder measurements are absent.
        for _,kind in ipairs({'guest','upload','encoder'}) do
            local observed=q.channels[kind]
            if not observed or t-(observed.at or 0)>4 then return false end
        end
    end
    local healthy=0
    for _,observed in pairs(q.channels) do
        if t-(observed.at or 0)<=4 then
            if not observed.good_since or t-observed.good_since<q.recovery_delay
                or (observed.good_count or 0)<20 then return false end
            healthy=healthy+1
        end
    end
    -- Upload measurements are always available while sharing. Never recover
    -- based solely on a silent guest or an encoder that stopped producing.
    local upload=q.channels.upload
    if healthy>0 and upload and t-(upload.at or 0)<=4 then
        q.index=math.max(1,q.index-1)
        if q.cap then
            q.cap=math.min(profiles[q.index].video,math.floor(math.min(q.cap,q.applied.video_kbps)*1.25))
            if q.cap>=profiles[q.index].video then q.cap=nil end
        end
        q.reason='recovery';q.changed=t;q.last_up=t;q.channels={}
        return true
    end
    return false
end

function X.watch_quality_changed()
    if X.jam_quality_changed then X.jam_quality_changed() end
end
