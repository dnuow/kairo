-- Offline regression for the foreground discovery job. No filesystem root,
-- media decoder, profile, monitor process, or durable write is used.
local source='kairo-modules/system/library/'
local sep=package.config:sub(1,1)
local function p(dir,name) return dir..sep..name end
local function noop() end
local function fixture(spec)
    local callbacks,toasts={},{}
    local state={writes=0,progress=0,bumps=0,reads=0,keys=0,peak_keys=0,finished=0}
    local X={ui_text=function(v) return v end,media_extensions={flac=true},audio_extensions={flac=true},library={
        roots=spec.roots,files=spec.previous or {},added={},favorites={},media={},
    }}
    local env=setmetatable({X=X,dirty=false,toast=function(s) toasts[#toasts+1]=s end,
        prefs={library_recursive=spec.recursive or 'yes',library_limit=spec.cap or 50000},
        clamp=function(value,lo,hi) return math.max(lo,math.min(value,hi)) end,
        path=function(v) return v end,
        write=function(name,library)
            assert(name=='~~/kairo-library.json' and library==X.library)
            state.writes=state.writes+1
            state.saved_files=library.files
            return not spec.fail_save
        end,
        mp={get_time=spec.clock or os.clock,add_timeout=function(_,fn)
            callbacks[#callbacks+1]=fn
        end},
        utils={file_info=function(dir)
            if spec.dirs[dir] then return {is_dir=true} end
        end,readdir=function(dir,kind)
            state.reads=state.reads+1
            local item=assert(spec.dirs[dir])
            return item[kind] or {}
        end},
    },{__index=_G})
    assert(loadfile(source..'paths.lua','t',env))()
    assert(loadfile(source..'navigation.lua','t',env))()
    local raw_key=X.key
    X.key=function(path) state.keys=state.keys+1;return raw_key(path) end
    X.ensure_library=noop
    X.invalidate=noop
    X.bump_index=function() state.bumps=state.bumps+1 end
    X.save_progress=function()
        assert(X.progress_dirty)
        state.progress=state.progress+1
        if spec.fail_progress then return false end
        X.progress_dirty=false;return true
    end
    if spec.indexer then assert(load(spec.indexer,'@synthetic-indexer','t',env))()
    else assert(loadfile(source..'indexer.lua','t',env))() end
    local finish=X.scan_finish
    X.scan_finish=function(...)
        state.finished=state.finished+1
        finish(...)
    end
    X.scan_tags=function(files,_,summary,_,check_changes)
        assert(check_changes==true)
        assert(state.writes==1)
        state.tag_files=files
        state.summary=summary
        return false
    end
    state.X,state.toasts,state.callbacks=X,toasts,callbacks
    state.cursor=1
    state.one=function()
        local fn=assert(callbacks[state.cursor])
        state.cursor=state.cursor+1
        local start=os.clock()
        local keys=state.keys
        fn()
        state.peak_ms=math.max(state.peak_ms or 0,(os.clock()-start)*1000)
        state.peak_keys=math.max(state.peak_keys,state.keys-keys)
        return fn
    end
    state.run=function()
        while state.cursor<=#callbacks do
            assert(state.cursor<10000,'scan never drained')
            state.one()
        end
    end
    return state
end
local function same(actual,...)
    local expected={...}
    assert(#actual==#expected,('expected %d tracks, got %d'):format(#expected,#actual))
    for i=1,#actual do assert(actual[i]==expected[i],('unexpected row %d: %s'):format(i,actual[i])) end
end
local function smoke()
    local root,offline,other='/online','/offline','/other'
    local child=p(root,'nested')
    local still,changed,old,keep=p(root,'still.flac'),p(root,'changed.flac'),p(root,'removed.flac'),p(offline,'keep.flac')
    local unscanned,new=p(other,'old.flac'),p(child,'new.flac')
    local previous={old,unscanned,keep,still,changed,p('/offlines','not-hidden.flac')}
    local dirs={[root]={files={'still.flac','changed.flac','still.flac','notes.txt'},dirs={'.','nested','..'}},
        [child]={files={'new.flac'}},[other]={files={'other.flac'}}}

    local s=fixture({roots={root,offline,other},previous=previous,dirs=dirs})
    local X=s.X
    local original_favorites=X.library.favorites
    X.library.media[X.key(changed)]={fingerprint='before'}
    X.scan()
    assert(X.library.files==previous and s.writes==0 and X.scan_busy)
    s.one()
    assert(X.library.files==previous and s.writes==0,'membership became visible before commit')
    X.library.favorites[X.key(old)]=true
    X.library.added[X.key(changed)]=42 -- concurrently captured playback timestamp
    s.run()
    same(X.library.files,keep,still,changed,p(other,'other.flac'),new)
    same(s.tag_files,still,changed,p(other,'other.flac'),new)
    assert(X.library.favorites==original_favorites and original_favorites[X.key(old)])
    assert(X.library.added[X.key(changed)]==42 and X.library.added[X.key(new)])
    assert(X.library.scan.missing==1 and X.library.scan.count==5 and not X.library.scan.limited)
    assert(s.writes==1 and s.progress==1 and s.bumps==2 and not X.scan_busy)

    s=fixture({roots={root,offline,other},previous=previous,dirs=dirs})
    s.X.scan(root);s.run()
    same(s.X.library.files,unscanned,keep,p('/offlines','not-hidden.flac'),still,changed,new)
    same(s.tag_files,still,changed,new)
    assert(s.X.library.scan.missing==0 and s.writes==1)

    s=fixture({roots={root},previous=previous,dirs={[root]={}},recursive='no'})
    s.X.scan();s.run()
    same(s.X.library.files)
    same(s.tag_files)
    assert(s.reads==1 and s.writes==1 and s.X.library.scan.count==0)

    s=fixture({roots={root,offline},previous=previous,dirs=dirs,fail_save=true})
    X=s.X;local oldscan={count=#previous};X.library.scan=oldscan
    X.library.added[X.key(new)]=false
    X.scan();s.run()
    assert(X.library.files==previous and X.library.scan==oldscan and s.progress==0 and not s.tag_files)
    assert(X.library.added[X.key(new)]==false and X.library.added[X.key(changed)]==nil)
    assert(s.writes==1 and s.bumps==1 and X.scan_problem)

    s=fixture({roots={root},previous=previous,dirs=dirs,fail_progress=true})
    X=s.X;X.scan();s.run()
    same(X.library.files,still,changed,new)
    assert(X.library.files==s.saved_files and X.library.added[X.key(changed)] and not s.tag_files)
    assert(s.writes==1 and s.progress==1 and X.scan_problem)

    local many={}
    for i=1,260 do many[i]='file'..i..'.flac' end
    s=fixture({roots={root,offline},previous={keep},dirs={[root]={files=many}},cap=100})
    s.X.scan();s.run()
    assert(#s.X.library.files==100 and s.X.library.files[1]==keep and #s.tag_files==99)
    assert(s.X.library.scan.limited and s.writes==1)

    s=fixture({roots={root},previous=previous,dirs=dirs})
    X=s.X;X.scan();local old_callback=s.one()
    local replacement={p(root,'cleanup-replacement.flac')}
    X.library.files=replacement;s.run()
    assert(X.library.files==replacement and X.scan_problem and not X.scan_busy and s.writes==0)
    X.scan();old_callback();assert(s.writes==0);s.run()
    same(X.library.files,still,changed,new)
    assert(s.writes==1 and s.finished==2)

    s=fixture({roots={root},previous=previous,dirs=dirs})
    X=s.X;X.scan();s.one()
    X.library.roots[1]=other;s.run()
    assert(X.library.files==previous and s.writes==0 and X.scan_problem)

    s=fixture({roots={root},previous=previous,dirs=dirs})
    s.X.scan();s.one();s.X.quitting=true;s.run()
    assert(s.X.library.files==previous and s.writes==0 and s.finished==0)

    local flat={}
    for i=1,9000 do flat[i]='file'..i..'.flac' end
    s=fixture({roots={root},previous=previous,dirs={[root]={files=flat}},clock=function() return 1 end})
    s.X.scan();s.one()
    assert(s.X.scan_discovered>0 and s.X.scan_discovered<#flat,'flat folder was not sliced')
    assert(s.writes==0 and s.X.library.files==previous)
    s.run()
    assert(#s.X.library.files==#flat and s.writes==1 and s.peak_keys<=4096)
end
smoke()
print('library scan slice regressions passed')
