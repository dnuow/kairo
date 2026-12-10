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
local function perf_finish()
    if not perf then return end
    local p=perf;perf=nil
    if perf_timer then perf_timer:kill();perf_timer=nil end
    local elapsed=math.max(.001,mp.get_time()-p.start)
    local sum=0;for _,v in ipairs(p.cost) do sum=sum+v end
    local avg=#p.cost>0 and sum/#p.cost or nil
    local report=string.format('KAIRO / UI diagnostic (%.1f s)\nOverlay updates: %d | Render calls: %d\nBuild + submit mean: %s | P95: %s\nActive update interval P95: %s (%d intervals)\nNot measured: presented FPS / GPU render time',elapsed,p.updates,#p.cost,perf_ms(avg),perf_ms(perf_percentile(p.cost,.95)),perf_ms(perf_percentile(p.intervals,.95)),#p.intervals)
    report=report..string.format('\nLua heap: %.1f MiB | Catalog: %d records, last build %.1f ms | Buffer pauses: %d | Preview worker active: %s',
        collectgarbage('count')/1024,#(X.records or {}),X.catalog_build_ms or 0,p.buffer_events or 0,tostring(X.timeline_sheet and X.timeline_sheet.id~=nil or false))
    local memory=X.process_memory_report()
    if memory then report=report..'\n'..memory end
    mp.msg.info(report)
    perf_report={elapsed=elapsed,updates=p.updates,calls=#p.cost,mean=perf_ms(avg),p95=perf_ms(perf_percentile(p.cost,.95)),interval=perf_ms(perf_percentile(p.intervals,.95)),samples=#p.intervals}
    dirty=true
end
function perf_toggle()
    if perf_report then perf_report=nil;dirty=true;return end
    if perf then perf_finish();return end
    perf={start=mp.get_time(),cost={},intervals={},updates=0,last_update=nil}
    toast('UI test / 8 s: move between tiles and open menus')
    perf_timer=mp.add_timeout(8,perf_finish)
end
function draw_perf_report()
    local r=perf_report
    if not r then return end
    hits={};X.icons={};X.thumbs={}
    local w,h=math.min(W-24,620),math.min(H-24,340)
    local x,y=(W-w)/2,(H-h)/2
    rect(0,0,W,H,C.black,'50',true)
    rect(x-1,y-1,w+2,h+2,C.edge)
    rect(x,y,w,h,C.panel)
    grad(x,y,w,42,C.chrome,C.deep)
    X.label(x+14,y+6,X.language_text('性能診断 / UI 診断','UI DIAGNOSTIC'),17,C.pearl,7,JP,{x+12,y+4,x+w-74,y+36},false,true)
    txt(x+w-14,y+13,string.format('%.1f s',r.elapsed),13,C.mute,9,NUM)
    local data={
        {X.ui_text('Overlay updates'),tostring(r.updates)},
        {X.ui_text('Render calls'),tostring(r.calls)},
        {X.ui_text('Build + submit mean'),r.mean},
        {X.ui_text('Build + submit P95'),r.p95},
        {X.ui_text('Active update interval P95'),r.interval},
        {X.ui_text('Active intervals sampled'),tostring(r.samples)}
    }
    for i,v in ipairs(data) do
        local ry=y+49+(i-1)*31
        rect(x+12,ry,w-24,28,C.deep)
        X.label(x+22,ry+6,v[1],14,C.pearl,7,EN,{x+20,ry,x+w-140,ry+28},false,true)
        txt(x+w-22,ry+6,v[2],14,C.lcd,9,NUM)
    end
    X.label(x+14,y+h-89,X.ui_text('Not measured: presented FPS / GPU render time'),12,C.mute,7,EN,{x+12,y+h-92,x+w-14,y+h-70},false,true)
    txt(x+14,y+h-70,X.ui_text('F9 / Esc: Close'),11,C.mute,7,EN)
    button('perf-close',x+12,y+h-43,w-24,34,'閉じる','Close',function() perf_report=nil;dirty=true end,false)
end
