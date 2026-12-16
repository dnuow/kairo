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
local function lookup(run,i,ch)
    if not dict then
        dict={}
        local f=io.open(path('~~/kairo-modules/system/assets/readings.dat'),'rb')
        if f then
            for line in f:lines() do
                if #line>3 then dict[line:sub(1,3)]=line:sub(4) end
            end
            f:close()
        end
    end
    local bucket=dict[ch]
    if not bucket then return nil end
    for j=math.min(#run,i+35),i+2,-3 do
        local _,last=bucket:find(' '..run:sub(i+3,j)..':',1,true)
        if last then return bucket:match('([^ ]+)',last+1),j+1 end
    end
end
local count=0
local function reading(run)
    if cache[run] then return cache[run] end
    local i,parts=1,{}
    while i<=#run do
        local ch=run:sub(i,i+2)
        local value,nextpos
        if not kana[ch] and ch~='ー' then value,nextpos=lookup(run,i,ch) end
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
    if count>=24000 then cache={};count=0 end
    cache[run]=text;count=count+1
    return text
end
local function fold(s)
    return (s:gsub('ou','o'):gsub('([aeiou])%1','%1'):gsub('shi','si'):gsub('chi','ti'):gsub('tsu','tu'))
end
function X.reading_alias(text)
    if not text:find('[\227-\233]') then return '' end
    local words={}
    for run in text:gmatch('[\227-\233][\227-\233\128-\191]*') do
        if #run>=3 and #run%3==0 then words[#words+1]=reading(run) end
    end
    local raw=table.concat(words,' '):gsub('%s+',' ')
    local simple=fold(raw)
    return simple==raw and raw or raw..' '..simple
end
local last_query,last_reading
function X.reading_query(q)
    if last_query==q then return last_reading end
    local s=q:gsub('[\227-\233][\227-\233\128-\191]*',function(run)
        if run:find('[\228-\233]') or #run%3~=0 then return run end
        return reading(run)
    end)
    last_query,last_reading=q,s:match('^%s*(.-)%s*$')
    return last_reading
end

local term_query,terms
function X.reading_matches(text,q,record)
    if not q or #q<2 or not text:find('[\227-\233]') then return false end
    local aliases=record and record.readings
    if not aliases then
        aliases=X.reading_alias(text)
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
    dict=nil;cache={};count=0
    last_query,last_reading,term_query,terms=nil,nil,nil,nil
end
