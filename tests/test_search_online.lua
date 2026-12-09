-- Active modules, including the text editor's actual forced bindings.
local root='kairo-modules/system/'
local a,b,c,d='https://a.test','https://b.test','https://c.test','https://d.test'
local initial={a,{url=b,title='B'},c,{url=a},d}
local online={history=initial,format='Automatic',metadata={}}
local keys,fail,prunes={},false,0
local function noop() end
function read(p) if p=='~~/kairo-online.json' then return online end;return {} end
function write(p,value)
    assert(p=='~~/kairo-online.json')
    if fail then return false end
    online=value;return true
end
function path(p) return p end
function gp(_,fallback) return fallback end
function clamp(n,lo,hi) return math.max(lo,math.min(hi,n)) end
toast=noop
history={{web=true,path=a,title='From playback history'}}
mp={get_property_native=function() return {} end,get_property_number=function() return 0 end,
    commandv=noop,set_property=noop,remove_key_binding=noop,add_forced_key_binding=function(k,_,fn) keys[k]=fn end}
X={language_text=function(_,en) return en end,list_capacity=function() return 2 end,
    cache_prune=function() prunes=prunes+1 end,invalidate=noop,wake=noop}
dofile(root..'pages/media_navigation.lua')
dofile(root..'pages/decks.lua')
sel,offset=4,2
assert(#X.online_rows()==4 and X.online_rows()[1].title==history[1].title)
fail=true
assert(not X.online_remove(b) and X.online.history==initial and prunes==0)
fail=false
for i,url in ipairs({b,d,a,c}) do
    assert(X.online_remove(url))
    local rows=X.online_rows()
    assert(#rows==4-i and sel==math.max(1,#rows) and offset==math.max(0,#rows-2))
    for _,entry in ipairs(online.history) do assert((type(entry)=='table' and entry.url or entry)~=url) end
end
assert(#history==1 and #online.history==0 and prunes==4)
dofile(root..'pages/media_navigation.lua')
assert(#X.online_rows()==0)
online.history={a,b,c,d}
X.online.history=online.history
local old=X.online.history
back=noop;fail=true;X.online_clear_rows()[2].fn();assert(X.online.history==old)
fail=false;X.online_clear_rows()[2].fn();assert(#X.online_rows()==0 and #history==1)

dofile(root..'pages/settings.lua')
allowed,stored={},{}
dofile(root..'pages/lists.lua')
mode='global-search';prefs={language='English only'}
X.library={files={},favorite_metadata={}}
X.index_records=function() return {} end
X.favorite_paths=function() return {} end
X.search_text_key=function(v) return v:lower() end
X.sort_catalog_rows=function(rows,cmp) table.sort(rows,cmp);return rows end
X.ui_text=function(v) return v end
X.key=function(p) return p end
X.open_library=noop;X.bookmark_open=noop
cats={};history={{title='abcd',path='/1'},{title='abc',path='/2'}}
assert(#X.global_search_rows()==6)
X.inline_search_begin(true)
for letter in ('abcd'):gmatch('.') do keys[letter]() end
assert(X.global_query=='abcd' and #X.global_results==1)
keys['Ctrl+z']()
assert(X.inline_setting.text=='abc' and X.global_query=='abc' and #X.global_results==2)
keys['Ctrl+y']()
assert(X.inline_setting.text=='abcd' and #X.global_results==1)
X.settings_clear_text()
assert(X.global_query=='' and #X.global_search_rows()==6)
keys['Ctrl+z']()
assert(X.global_query=='abcd' and #X.global_search_rows()==1)
keys.DOWN()
assert(not X.inline_setting and sel==1 and input_mode=='keyboard')
X.global_search_prompt();keys.TAB()
assert(not X.inline_setting and X.global_query=='abcd')
print('Recent stream persistence/rollback and live search editing passed')
