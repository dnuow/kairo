-- Reading aliases are private to local search. Keep display and remote queries intact.
local kana,dict,cache={},nil,{}
local function syllables(letters,values)
    local it=values:gmatch('%S+')
    for letter in letters:gmatch('...') do
        local value=it()
        kana[letter]=value
        local b,c=letter:byte(2,3)
        local n=(b-128)*64+c-128+96
        kana[string.char(227,128+math.floor(n/64),128+n%64)]=value
    end
end
syllables('あいうえおぁぃぅぇぉ','a i u e o a i u e o')
syllables('かきくけこがぎぐげご','ka ki ku ke ko ga gi gu ge go')
syllables('さしすせそざじずぜぞ','sa shi su se so za ji zu ze zo')
syllables('たちつてとだぢづでど','ta chi tsu te to da ji zu de do')
syllables('なにぬねのはひふへほ','na ni nu ne no ha hi fu he ho')
syllables('ばびぶべぼぱぴぷぺぽ','ba bi bu be bo pa pi pu pe po')
syllables('まみむめもやゆよらりるれろ','ma mi mu me mo ya yu yo ra ri ru re ro')
syllables('わをんゔゃゅょっ','wa wo n vu ya yu yo +')
local loading
local function reading_dictionary(checkpoint)
    if dict then return dict end
    local file=path('~~/kairo-modules/system/assets/readings.dat')
    if not checkpoint and not loading then
        local rows={}
        local f=io.open(file,'rb')
        if f then
            for line in f:lines() do
                if #line>3 then rows[line:sub(1,3)]=line:sub(4) end
            end
            f:close()
        end
        dict=rows
        return rows
    end

    -- Retain bounded progress when a search is superseded. Close the bundled
    -- dictionary before yielding, and expose it only after the last chunk.
    while not dict do
        local state=loading or {rows={},offset=0,tail=''}
        loading=state
        local f=io.open(file,'rb')
        local chunk=f and f:seek('set',state.offset) and f:read(65536)
        if f then f:close() end
        if not chunk or #chunk==0 then
            local line=state.tail
            if #line>3 then state.rows[line:sub(1,3)]=line:sub(4) end
            dict=state.rows;loading=nil
        else
            local text=state.tail..chunk
            local first=1
            while true do
                local last=text:find('\n',first,true)
                if not last then break end
                if last-first>3 then state.rows[text:sub(first,first+2)]=text:sub(first+3,last-1) end
                first=last+1
            end
            state.offset=state.offset+#chunk
            state.tail=text:sub(first)
            if checkpoint then checkpoint() end
        end
    end
    return dict
end

local parsed_buckets={}
local function lookup(run,i,ch,checkpoint)
    local raw=reading_dictionary(checkpoint)[ch]
    if not raw then return nil end
    local map=parsed_buckets[ch]
    if not map then
        map={}
        for suffix,val in raw:gmatch(' ([^ :]*):([^ ]+)') do map[suffix]=val end
        parsed_buckets[ch]=map
    end
    for j=math.min(#run,i+35),i+2,-3 do
        local val=map[run:sub(i+3,j)]
        if val then return val,j+1 end
    end
end
local cache_keys,cache_next={},1
local function reading(run,checkpoint)
    if cache[run] then return cache[run] end
    local i,parts=1,{}
    while i<=#run do
        local ch=run:sub(i,i+2)
        local value,nextpos
        if not kana[ch] and ch~='ー' then value,nextpos=lookup(run,i,ch,checkpoint) end
        parts[#parts+1]=value or ch
        i=nextpos or i+3
    end
    local out,double={},false
    for ch in table.concat(parts):gmatch('...') do
        local v=kana[ch]
        local prev=out[#out] or ''
        if v=='+' then double=true
        elseif ch=='ー' then out[#out+1]=prev:match('[aeiou]$') or ''
        elseif ('ゃゅょャュョ'):find(ch,1,true) and prev:match('.i$') then
            local stem=prev:sub(1,-2)
            out[#out]=stem..(stem:match('[hj]$') and v:sub(2) or v)
        else
            v=v or ' '
            out[#out+1]=(double and v:match('^[bcdfghjklmnpqrstvwxyz]') or '')..v
            double=false
        end
    end
    local text=table.concat(out)
    local old=cache_keys[cache_next]
    if old then cache[old]=nil end
    cache_keys[cache_next]=run
    cache_next=cache_next%24000+1
    cache[run]=text
    return text
end
local function fold(s)
    return (s:gsub('ou','o'):gsub('([aeiou])%1','%1'):gsub('shi','si'):gsub('chi','ti'):gsub('tsu','tu'))
end
function X.reading_alias(text,checkpoint)
    if not text:find('[\227-\233]') then return '' end
    local words={}
    for run in text:gmatch('[\227-\233][\227-\233\128-\191]*') do
        if #run>=3 and #run%3==0 then words[#words+1]=reading(run,checkpoint) end
    end
    local raw=table.concat(words,' '):gsub('%s+',' ')
    local simple=fold(raw)
    return simple==raw and raw or raw..' '..simple
end
local last_query,last_reading
function X.reading_query(q,checkpoint)
    if last_query==q then return last_reading end
    local parts,at={},1
    for first,after in q:gmatch('()[\227-\233][\227-\233\128-\191]*()') do
        local run=q:sub(first,after-1)
        parts[#parts+1]=q:sub(at,first-1)
        parts[#parts+1]=(run:find('[\228-\233]') or #run%3~=0) and run or reading(run,checkpoint)
        at=after
    end
    parts[#parts+1]=q:sub(at)
    last_query,last_reading=q,table.concat(parts):match('^%s*(.-)%s*$')
    return last_reading
end

local term_query,terms
function X.reading_matches(text,q,record,checkpoint)
    if not q or #q<2 or not text:find('[\227-\233]') then return false end
    local aliases=record and record.readings
    if not aliases then
        aliases=X.reading_alias(text,checkpoint)
        if record then record.readings=aliases end
    end
    if aliases=='' then return false end
    if term_query~=q then
        term_query,terms=q,{}
        for term in q:gmatch('%S+') do terms[#terms+1]={term,fold(term)} end
    end
    for _,pair in ipairs(terms) do
        local term,simple=pair[1],pair[2]
        if not aliases:find(term,1,true) and not text:find(term,1,true)
            and (simple==term or not aliases:find(simple,1,true)) then return false end
    end
    return true
end
function X.unload_readings()
    dict=nil;loading=nil;parsed_buckets={};cache={};cache_keys={};cache_next=1
    last_query,last_reading,term_query,terms=nil,nil,nil,nil
end
