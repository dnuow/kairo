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
        r.watch_quality=q
    end
    return q
end

local function dimensions(width,height,limit)
    if not width or not height or width<=0 or height<=0 then return 0,0 end
    local factor=math.min(1,limit.width/width,limit.height/height)
    return math.max(2,math.floor(width*factor/2)*2),math.max(2,math.floor(height*factor/2)*2)
end

function X.watch_quality_plan(r,source_fps)
    local q=state(r)
    if not q then return end
    local profile=profiles[q.index]
    local fps=number(source_fps) or 0
    if fps<=0 or fps>1000 then fps=0 end
    local effective=profile.fps and fps>profile.fps and profile.fps or fps
    local filter=string.format("scale=w='min(%d,iw)':h='min(%d,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2",profile.width,profile.height)
    if profile.fps and fps>profile.fps then filter='fps='..profile.fps..','..filter end
    local width,height=dimensions(number(gn('video-params/w',0)),number(gn('video-params/h',0)),profile)
    local plan={vf=filter,gop=math.max(1,math.ceil((effective>0 and effective or 30)/2)),fps=effective,
        video_kbps=profile.video,bufsize_kbps=math.floor(profile.video/4),audio_kbps=profile.audio,
        crf=profile.crf,preset='veryfast',width=width,height=height,
        profile=profile.id,mode=q.mode,reason=q.reason}
    local epoch=tostring(r.epoch or '')
    if q.epoch~=epoch then
        q.epoch=epoch;q.started=now();q.channels={};q.guest_count=nil;q.guest_ready=false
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

local function classify(q,sample,t)
    local kind=sample.kind
    if kind=='guest' then
        local count=number(sample.count) or 0
        local ready=number(sample.ready) or 0
        if count<1 then q.guest_count=0;q.guest_ready=false;return end
        if q.guest_count==nil or count>q.guest_count then
            q.guest_grace=t+grace
        end
        q.guest_count=count
        if ready>0 then q.guest_ready=true end
        if t<(q.guest_grace or 0) or not q.guest_ready then return end
        local buffered=number(sample.min_buffer_ms)
        if not buffered then return end
        local starved=sample.starved==true and 1 or number(sample.starved) or 0
        if starved>0 or ready>0 and buffered<400 then return 'bad' end
        if ready>=count and buffered>=2000 then return 'good' end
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
    if t<q.started+grace or t>now()+1 or sample.paused or sample.seeking then return false end
    local channel=q.channels[sample.kind]
    if not channel then channel={};q.channels[sample.kind]=channel end
    if channel.at and (t<=channel.at or t-channel.at<.2) then return false end
    local sequence=number(sample.sequence)
    if sequence and channel.sequence and sequence<=channel.sequence then return false end
    local result=classify(q,sample,t)
    if not result then return false end
    if channel.at and t-channel.at>4 then
        channel.bad_since=nil;channel.bad_count=0;channel.good_since=nil;channel.good_count=0
    end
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
    if result=='bad' and q.index<#profiles and channel.bad_count>=4 and t-channel.bad_since>=4 then
        if q.last_up and t-q.last_up<30 then q.recovery_delay=math.min(180,q.recovery_delay*2) end
        q.index=q.index+1;q.reason=reasons[sample.kind];q.changed=t;q.channels={}
        return true
    end
    if q.index<=1 or result~='good' then return false end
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
        q.index=q.index-1;q.reason='recovery';q.changed=t;q.last_up=t;q.channels={}
        return true
    end
    return false
end

function X.watch_quality_changed()
    if X.jam_quality_changed then X.jam_quality_changed() end
end
