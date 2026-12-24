local bookmark_file=path('~~/kairo-bookmarks.json')
X.bookmarks=read(bookmark_file)
local function media()
    local p=gp('path');if idle() or not p or p=='' then return nil end
    if X.watch_is_transient and X.watch_is_transient(p) then return nil end
    return p:match('^%a[%w+.-]*://') and p or absolute(p)
end
local function unavailable()
    toast(X.watch_is_transient and X.watch_is_transient(gp('path'))
        and 'Bookmarks are unavailable for shared video' or 'No media loaded')
end
local function entries(p)
    local out={};if type(X.bookmarks[p])=='table' then for _,b in ipairs(X.bookmarks[p]) do if type(b)=='table' and type(b.name)=='string' and type(b.time)=='number' and b.time>=0 and b.time<math.huge then out[#out+1]=b end end end;return out
end
local bm_rev,bm_rows_cache,bm_markers_cache=0,nil,nil
local function save(p,rows)
    local old=X.bookmarks[p];X.bookmarks[p]=rows
    if not write(bookmark_file,X.bookmarks) then X.bookmarks[p]=old;toast('Bookmark could not be saved');return false end
    bm_rev=bm_rev+1;bm_rows_cache=nil;bm_markers_cache=nil
    if #rows==0 and X.online_media_url(p) then X.online_cleanup() end
    X.invalidate();dirty=true;return true
end
function X.bookmark_add(name,p,t)
    p=p or media();t=tonumber(t or gn('time-pos',0));if not p or not t or t<0 or t~=t or t==math.huge then return false end
    if X.watch_is_transient and X.watch_is_transient(p) then return false end
    local a={};for _,b in ipairs(entries(p)) do a[#a+1]=b end
    name=tostring(name or ''):gsub('[\r\n]',' ');if #name>240 then return false end
    a[#a+1]={name=name~='' and name or clock(t),time=t};table.sort(a,function(l,r)return l.time<r.time end);return save(p,a)
end
function X.bookmark_edit_time(p,index,b,done,valid)
    local label=X.language_text('時刻','Timestamp')
    local initial=clock(b.time)
    X.text_input(label..' ('..(b.time>=3600 and 'H:MM:SS' or 'MM:SS')..')',initial,function(value)
        if valid and not valid() then return end
        local text=value:match('^%s*(.-)%s*$')
        local h,m,sec=text:match('^(%d+):(%d%d?):(%d%d?)$')
        if not h then m,sec=text:match('^(%d+):(%d%d?)$') end
        local t=tonumber(text:match('^%d+%.?%d*$') or '')
        if m and tonumber(sec)<60 and (not h or tonumber(m)<60) then
            t=(tonumber(h) or 0)*3600+tonumber(m)*60+tonumber(sec)
        end
        local limit=p==media() and gn('duration',0) or 0
        if not t or t>=math.huge or limit>0 and t>limit then toast('Invalid timestamp');return end
        if text==initial then if done then done() end;return end
        local name=b.name==initial and clock(t) or b.name
        if X.bookmark_modify(p,index,name,t) and done then done() end
    end,false)
end
function X.bookmark_prompt()
    local p=media();if not p then unavailable();return end
    local t=gn('time-pos',0)
    X.text_input(X.language_text('しおりの名前','Bookmark name')..' · '..clock(t),'',function(n)
        if X.bookmark_add(n,p,t) then toast('Bookmark saved') end
    end)
end
function X.bookmark_quick()
    local p=media();if not p then unavailable();return false end
    local t=gn('time-pos',0);if X.bookmark_add(clock(t),p,t) then toast('Bookmark saved / '..clock(t));return true end;return false
end
function X.bookmark_open() set_mode('bookmarks') end
function X.bookmark_rows()
    local current_path=media()
    local scope=current_path and (X.bm_scope or 'current') or 'all'
    local cur_title=current_path and X.online_media_url(current_path) and gp('media-title') or nil
    local hist=history or {}
    local c=bm_rows_cache
    if c and c.rev==bm_rev and c.store==X.bookmarks and c.path==current_path and c.scope==scope
        and c.cur_title==cur_title and c.idx_rev==(X.index_rev or 0) and c.meta_rev==(X.online_meta_rev or 0)
        and c.hn==#hist and c.h1==hist[1] and (scope~='current' or c.list==X.bookmarks[current_path]) then
        return c.rows,c.cur,c.scope
    end
    local paths={}
    if scope=='current' then paths[1]=current_path
    else for file in pairs(X.bookmarks) do paths[#paths+1]=file end;table.sort(paths) end
    local rows={}
    local stream_titles=X.saved_stream_titles()
    for _,file in ipairs(paths) do
        local url=X.online_media_url(file)
        local title
        if url then
            local stored=file==current_path and cur_title or X.favorite_saved_metadata(url).title
            title=X.saved_stream_title(url,stored,stream_titles)
        else title=(X.tags(file) or {}).title or X.title(file) end
        for index,mark in ipairs(entries(file)) do
            local row={path=file,index=index,name=mark.name,time=mark.time,title=title,stream_url=url,is_cur=file==current_path}
            row.fn=function()
                if row.is_cur then mp.commandv('seek',tostring(row.time),'absolute','exact')
                else
                    X.return_library=false;update_current();save_history()
                    pending={path=row.path,pos=row.time};X.start_selection(mp.commandv('loadfile',row.path,'replace'))
                end
                close_ui()
            end
            row.context=function()
                local function same_mark() return entries(file)[index]==mark end
                local function current() return mode=='bookmarks' and same_mark() end
                local function jump() return current() and not X.context_room_busy() end
                if not current() then return {} end
                local actions = {
                    {title='Jump to bookmark',enabled=jump,fn=function()
                        if not jump() then return end
                        if media()==file then mp.commandv('seek',tostring(row.time),'absolute','exact')
                        else
                            X.return_library=false;update_current();save_history()
                            pending={path=file,pos=row.time};X.start_selection(mp.commandv('loadfile',file,'replace'))
                        end
                        close_ui()
                    end},
                    {title='Rename',enabled=current,fn=function() if current() then
                        local stamp=clock(mark.time)
                        X.text_input('Bookmark name',mark.name==stamp and '' or mark.name,function(n)
                            if same_mark() and n~='' and #n<=240 then X.bookmark_modify(file,index,n:gsub('[\r\n]',' ')) end
                        end)
                    end end},
                    {title='Edit timestamp',enabled=current,fn=function() if current() then
                        X.bookmark_edit_time(file,index,mark,nil,same_mark)
                    end end},
                    {title='Delete bookmark',enabled=current,fn=function() if current() then
                        X.bookmark_selected={path=file,index=index,item=row,valid=same_mark}
                        set_mode('bookmark-delete')
                    end end},
                }
                if X.web_drag_actions then
                    for _,action in ipairs(X.web_drag_actions(file,current)) do actions[#actions+1]=action end
                end
                return actions
            end
            rows[#rows+1]=row
        end
    end
    local cur=current_path or ''
    bm_rows_cache={rev=bm_rev,store=X.bookmarks,path=current_path,scope=scope,cur_title=cur_title,
        idx_rev=X.index_rev or 0,meta_rev=X.online_meta_rev or 0,hn=#hist,h1=hist[1],
        list=current_path and X.bookmarks[current_path] or nil,rows=rows,cur=cur}
    return rows,cur,scope
end
function X.bookmark_modify(p,i,name,t,remove)
    local a={};for j,b in ipairs(entries(p)) do if j~=i then a[#a+1]=b elseif not remove then a[#a+1]={name=name or b.name,time=t or b.time} end end
    table.sort(a,function(l,r)return l.time<r.time end);return save(p,a)
end
function X.bookmark_actions()
    local s=X.bookmark_selected;if not s then return {} end;local b=s.item
    return {{title=X.language_text('再生','Jump to bookmark'),sub=clock(b.time),fn=function() if media()==s.path then mp.commandv('seek',tostring(b.time),'absolute','exact');close_ui() else X.return_library=false;update_current();save_history();pending={path=s.path,pos=b.time};if X.start_selection(mp.commandv('loadfile',s.path,'replace')) then close_ui() end end end},
    {title=X.language_text('名前変更','Rename'),sub=b.name,fn=function() X.text_input('Bookmark name',b.name==clock(b.time) and '' or b.name,function(n) if n~='' and #n<=240 and X.bookmark_modify(s.path,s.index,n:gsub('[\r\n]',' ')) then back() end end) end},
    {title=X.language_text('時刻変更','Edit timestamp'),sub=clock(b.time),fn=function() X.bookmark_edit_time(s.path,s.index,b,back) end},
    {title=X.language_text('削除','Delete bookmark'),sub=b.name,fn=function() set_mode('bookmark-delete') end}}
end
function X.bookmark_delete_rows()
    local s=X.bookmark_selected;if not s then return {} end
    return {{title=X.language_text('取消','Cancel'),sub=s.item.name,fn=back},{title=X.language_text('削除する','Confirm deletion'),sub=s.item.name,fn=function() if (not s.valid or s.valid()) and X.bookmark_modify(s.path,s.index,nil,nil,true) then back();if mode=='bookmark-actions' then back() end end end}}
end
function X.bookmark_markers()
    local p=media();if not p then return {} end
    local raw=X.bookmarks[p]
    local c=bm_markers_cache
    if c and c.rev==bm_rev and c.store==X.bookmarks and c.path==p and c.raw==raw then return c.list end
    local list=entries(p)
    bm_markers_cache={rev=bm_rev,store=X.bookmarks,path=p,raw=raw,list=list}
    return list
end
