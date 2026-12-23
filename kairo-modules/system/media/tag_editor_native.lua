-- Installed companion only. Probe is local and does not accept a media path.
if package.config:sub(1,1)~='\\' or not mp.command_native_async then return end
local protocol='kairo-atomic-tags-v1'
local tool=path('~~/kairo-modules/system/assets/kairo-tags.exe')
if type(tool)~='string' or not tool:match('^%a:[/\\]') then return end
local info=utils.file_info(tool)
if not info or not info.is_file then return end
local OUT=272*1024
if type(X.tag_request_open)~='function' then return end
local pending={}
mp.register_event('shutdown',function()
    for cancel in pairs(pending) do pcall(cancel);pending[cancel]=nil end
end)
local errors={UNSUPPORTED_FORMAT=true,REMOTE_OR_UNSAFE_PATH=true,FILE_READ_ONLY=true,FILE_BUSY=true,
    STALE_FILE=true,PRESERVATION_UNVERIFIED=true,WORKER_TIMED_OUT=true,MATROSKA_FILE_TOO_LARGE=true,WRITER_UNAVAILABLE=true,REOPEN_TO_VERIFY=true}
local function same_companion()
    local file=utils.file_info(tool)
    return file and file.is_file and file.size==info.size and file.mtime==info.mtime
end
local function call(verb,request,expect,done)
    if not same_companion() then done(nil,'WRITER_UNAVAILABLE');return end
    local args={tool,verb}
    local cleanup
    if verb~='probe' then
        local ok,id,close=pcall(X.tag_request_open,verb,request)
        if not ok or type(id)~='string' or #id~=32 or not id:match('^[0-9a-f]+$') or type(close)~='function' then
            done(nil,'WRITER_UNAVAILABLE');return
        end
        args[3]=id;cleanup=close;pending[cleanup]=true
    end
    local finished=false
    local function finish(data,err)
        if finished then return end
        finished=true
        if cleanup then pending[cleanup]=nil;pcall(cleanup) end
        done(data,err)
    end
    local spawned,job=pcall(mp.command_native_async,{
        name='subprocess',args=args,
        playback_only=false,capture_stdout=true,capture_stderr=false,capture_size=OUT,
    },function(success,result)
        local out=success and result and result.stdout
        if type(out)=='string' and #out>0 and #out<OUT then
            local parsed,reply=pcall(utils.parse_json,out)
            if parsed and type(reply)=='table' then
                if reply.status==expect and result.status==0 then finish(reply);return end
                if errors[reply.status] then finish(nil,reply.status);return end
            end
        end
        finish(nil,verb=='commit' and 'REOPEN_TO_VERIFY' or 'WRITER_UNAVAILABLE')
    end)
    if not spawned or not job then finish(nil,verb=='commit' and 'REOPEN_TO_VERIFY' or 'WRITER_UNAVAILABLE') end
end
call('probe',{},'READY',function(reply)
    if not reply or reply.protocol~=protocol or reply.transport~='win-private-job-v1' or type(reply.formats)~='table' or #reply.formats<1 or #reply.formats>48 then return end
    local formats={}
    for _,format in ipairs(reply.formats) do
        if type(format)~='string' or #format>12 or not format:match('^[A-Za-z0-9]+$') then return end
        formats[format:lower()]=true
    end
    X.tag_editor_backend={
        protocol=protocol,verified=true,
        supports=function(file)
            local ext=file:match('%.([A-Za-z0-9]+)$')
            return ext~=nil and formats[ext:lower()]==true and same_companion() or false
        end,
        inspect=function(file,done) call('inspect',{path=file},'OK',done) end,
        commit=function(file,token,changes,done)
            call('commit',{path=file,file_token=token,changes=changes},'COMMITTED_EXACT_BYTES',done)
        end,
    }
    dirty=true
end)
