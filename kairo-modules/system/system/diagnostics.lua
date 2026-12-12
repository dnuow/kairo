local function delivered_build()
    local file=io.open(path('~~/kairo-modules/system/build-info.json'),'rb')
    if not file then return end
    local data=file:read(4097);file:close()
    if not data or #data>4096 then return end
    local ok,value=pcall(utils.parse_json,data)
    if not ok or type(value)~='table' or value.schema~=1 or value.version~=KAIRO_VERSION
        or type(value.revision)~='string' or #value.revision~=40 or value.revision:find('[^0-9a-f]')
        or type(value.modified)~='boolean' then return end
    return value
end
X.build_info=delivered_build()
function X.build_version()
    local info=X.build_info
    return KAIRO_VERSION..' · '..(info and (info.revision:sub(1,12)..(info.modified and ' + local' or '')) or 'source')
end
last_payload,last_width,last_height = nil,nil,nil
perf = nil
local perf_timer
perf_report=nil
local function perf_percentile(values, fraction)
    if #values == 0 then return nil end
    table.sort(values)
    return values[math.max(1,math.ceil(#values*fraction))]
end
local function perf_ms(v)
    return v and string.format('%.2f ms',v) or 'n/a'
end
local function dropped()
    return gn('frame-drop-count',nil)
end
local function sample_drops(p)
    local count=dropped()
    if count and p.last_drop then
        p.drops=(p.drops or 0)+math.max(0,count-p.last_drop)
    end
    p.last_drop=count
end
mp.register_event('start-file',function()
    if not perf then return end
    perf.loading=perf.requested or mp.get_time()
    perf.requested=nil
    perf.last_drop=0
end)
mp.register_event('playback-restart',function()
    if not perf or not perf.loading then return end
    perf.starts[#perf.starts+1]=(mp.get_time()-perf.loading)*1000
    perf.loading=nil
end)
mp.register_event('end-file',function()
    if perf then sample_drops(perf);perf.loading=nil end
end)
-- Sample once, after recording. These are mpv pass timings, not presented FPS.
local function gpu_summary()
    local passes=mp.get_property_native('vo-passes') or {}
    local group=passes.fresh
    if not group or #group==0 then group=passes.redraw end
    local ns=0
    for _,pass in ipairs(group or {}) do ns=ns+math.max(0,tonumber(pass.last) or 0) end
    return ns>0 and perf_ms(ns/1000000) or '—'
end
local function perf_finish()
    if not perf then return end
    local p=perf;perf=nil
    if perf_timer then perf_timer:kill();perf_timer=nil end
    local elapsed=math.max(.001,mp.get_time()-p.start)
    sample_drops(p)
    local sum,slow=0,0
    for _,v in ipairs(p.cost) do
        sum=sum+v
        if v>p.budget then slow=slow+1 end
    end
    local avg=#p.cost>0 and sum/#p.cost or nil
    local p95=perf_percentile(p.cost,.95)
    local interval=perf_percentile(p.intervals,.95)
    local data={
        {'Build + submit mean',perf_ms(avg)},
        {'Last playback start',perf_ms(p.starts[#p.starts])},
        {'Build + submit P95',perf_ms(p95)},
        {'Buffer pauses',tostring(p.buffer_events or 0)},
        {'Slowest UI render',perf_ms(p.cost[#p.cost])},
        {'Dropped video frames',tostring(p.drops or '—')},
        {'Over UI budget',string.format('%d / %d',slow,#p.cost)},
        {'Window size changes',tostring(p.sizes)},
        {'Active update interval P95',perf_ms(interval)},
        {'Lua memory',string.format('%.1f MiB',collectgarbage('count')/1024)},
        {'Overlay updates',tostring(p.updates)},
        {'Playback starts',tostring(#p.starts)},
        {'GPU pass total',gpu_summary()},
        {'Video decoder',gp('hwdec-current','—')},
    }
    local gpu=X.menu_gpu_stats and X.menu_gpu_stats()
    if gpu then
        local function delta(k)
            local before=p.gpu0 and p.gpu0[k] or 0
            return tostring(gpu[k]<before and gpu[k] or gpu[k]-before)
        end
        data[#data+1]={'Tile cache (MiB)',string.format('%.1f / %d',gpu.bytes/1048576,gpu.limit/1048576)}
        data[#data+1]={'Texture hits / uploads',delta('hits')..' / '..delta('uploads')}
        data[#data+1]={'Preloaded covers',delta('prefetched')}
        data[#data+1]={'Layouts built / reused',delta('built')..' / '..delta('reused')}
        data[#data+1]={'Background covers',delta('prepared')}
        data[#data+1]={'Build + submit P99',perf_ms(perf_percentile(p.cost,.99))}
        data[#data+1]={'Grid pressure',tostring(X.grid_pressure or 0)..' / 5'}
        data[#data+1]={'Grid / seek draws',delta('submits')}
        data[#data+1]={'Transition setup P95',perf_ms(perf_percentile(p.transitions,.95))}
        data[#data+1]={'Partial GPU redraws',tostring(p.patches or 0)}
    end
    data[#data+1]={'Input to submit P95',perf_ms(perf_percentile(p.inputs or {},.95))}
    data[#data+1]={'Base layer reused',tostring(p.retained or 0)}
    local lines={string.format('KAIRO / UI diagnostic (%.1f s) | Budget %s | Active intervals %d',elapsed,perf_ms(p.budget),#p.intervals)}
    lines[#lines+1]=string.format('Seek-only updates %d | P95 %s',#p.seek_cost,perf_ms(perf_percentile(p.seek_cost,.95)))
    for _,row in ipairs(data) do lines[#lines+1]=row[1]..' '..row[2] end
    lines[#lines+1]=string.format('Catalog: %d records, last build %.1f ms | Preview worker active: %s',
        #(X.records or {}),X.catalog_build_ms or 0,tostring(X.timeline_sheet and X.timeline_sheet.id~=nil or false))
    lines[#lines+1]='Output '..gp('current-vo','—')..' / '..gp('gpu-api','auto')..' / '..tostring(prefs.av_profile)
    lines[#lines+1]=X.process_memory_report()
    mp.msg.info(table.concat(lines,'\n'))
    perf_report={elapsed=elapsed,data=data,budget=perf_ms(p.budget)}
    dirty=true;X.wake('background')
end
function perf_toggle()
    if perf_report then perf_report=nil;dirty=true;return end
    if perf then perf_finish();return end
    perf={gpu0=X.menu_gpu_stats and X.menu_gpu_stats(),start=mp.get_time(),cost={},inputs={},transitions={},seek_cost={},intervals={},updates=0,sizes=0,starts={},last_drop=dropped(),budget=1000*X.refresh_interval()}
    toast('UI test / 8 s: open an album, resize or browse')
    X.wake()
    perf_timer=mp.add_timeout(8,perf_finish)
end
function draw_perf_report()
    local r=perf_report
    if not r then return end
    hits={};X.icons={};X.thumbs={}
    local w,h=math.min(W-24,834),math.min(H-24,#r.data>14 and 487 or 380)
    local x,y=(W-w)/2,(H-h)/2
    rect(0,0,W,H,C.black,'50',true)
    rect(x-1,y-1,w+2,h+2,C.edge)
    rect(x,y,w,h,C.panel)
    grad(x,y,w,42,C.chrome,C.deep)
    X.label(x+14,y+6,X.language_text('性能診断 / UI 診断','UI DIAGNOSTIC'),17,C.pearl,7,JP,{x+12,y+4,x+w-160,y+36},false,true)
    txt(x+w-14,y+13,string.format('%.1f s   /   %s %s',r.elapsed,X.ui_text('UI budget'),r.budget),13,C.jade,9,EN)
    local cw=(w-32)/2
    local pitch=(h-135)/math.ceil(#r.data/2)
    for i,v in ipairs(r.data) do
        local rx=x+12+((i-1)%2)*(cw+8)
        local ry=y+47+math.floor((i-1)/2)*pitch
        rect(rx,ry,cw,pitch-2,C.deep)
        X.label(rx+10,ry+pitch/2,X.ui_text(v[1]),w<690 and 10 or 12,C.mute,4,EN,{rx+8,ry,rx+cw-83,ry+32},false,true)
        X.label(rx+cw-10,ry+pitch/2,v[2],12,C.pearl,6,NUM,{rx+cw-83,ry,rx+cw-6,ry+32},false,true)
    end
    X.label(x+14,y+h-87,X.ui_text('GPU time sums the latest reported passes. Presented FPS is not measured.'),11,C.mute,7,EN,{x+12,y+h-90,x+w-14,y+h-70},false,true)
    txt(x+14,y+h-69,X.ui_text('F9 / Esc: Close'),11,C.mute,7,EN)
    button('perf-close',x+12,y+h-43,w-24,34,'閉じる','Close',function() perf_report=nil;dirty=true end,false)
end
