local dir='kairo-modules/system/'
local function noop() end
local function wanted(id)
    return id:match('^fav%-tab%-') or id:match('^fav%-view%-') or id:match('^soft%d+$')
        or id=='fav-search-input' or id=='fav-search-clear' or id=='fav-play-all' or id=='fav-queue-all'
end
local function world(width,count,view,idle_state)
    local keys,forced,names,events,paint={},{},{},{},{}
    local im,mouse=false,nil
    local e
    local X={fav_filter='All',browser={view='all'},wake=noop,sound=noop,shadow=noop,hover_coat=noop,divider=noop,row_surface=noop,key_face=function()return "999999"end,legible=function()return '999999'end,
        icon_button_label=noop,row_glyph=noop,scroll_selection=noop,scrollbar=noop,empty_pane=noop,ui_icon=noop,
        language_text=function(_,en)return en end,ui_text=function(s)return s end,text_width=function(t,s)return #t*s*.48 end,
        text_field_size=function(h)return h*.5 end,action_glyph=noop,show_icon=noop,media_servers_back=function()return false end,
        liked_playlist_index=function()return 1 end,open_liked_playlist=noop,motion_ms=function()return 0 end,
        invalidate=noop,apply_video_margins=noop,global_search_open=function()events[#events+1]='global-search'end,
        query='',settings_positions={},shown={},icon_shown={},scrollbars={},osd_w=width,osd_h=664,
    }
    e=setmetatable({W=width,H=664,sel=1,offset=0,shift=0,X=X,list_names={favorites=true},hits={},allowed={},stored={},anim={},
        mode='favorites',prefs={favorites_view=view,thumbnails='no'},C=setmetatable({},{__index=function()return '888888'end}),
        EN='EN',frame=function()return 8,8 end,bevel=noop,rect=noop,grad=noop,txt=noop,mix=function(s)return s end,
        idle=function()return idle_state end,input_mode='keyboard',perf_toggle=noop,save_prefs=noop,
        gp=function(k,d)return d end,gb=function(k,d)return d end,gn=function(k,d)return d end,
        clamp=function(v,a,b)return math.max(a,math.min(v,b))end,
        mp={add_key_binding=function(_,n,fn)keys[n]=fn end,register_script_message=noop,
            add_forced_key_binding=function(k,n,fn)forced[k]=fn;names[n]=k end,
            remove_key_binding=function(n)local k=names[n];if k then forced[k]=nil;names[n]=nil end end,
            get_time=function()return 1 end, get_osd_size=function()return width,664 end,
            get_property_native=function(k) if k=='input-ime' then return im elseif k=='mouse-pos' then return mouse end end,
            set_property_native=function(k,v) if k=='input-ime' then im=v;return true end end,
            set_property=noop,set_property_bool=noop,commandv=function(...) events[#events+1]={...}end},
        toast=noop,os=setmetatable({getenv=function()return nil end},{__index=os})}, {__index=_G})
    X.selector_face=function(id,x,y,w,h,selected,hot)paint[id]=hot;return '888888'end
    X.action_key_face=function(id)paint[id]=e.focused(id,false);return '999999',0 end
    X.focus_ring=function(x,y,w,h)paint.ring={x=x,y=y,w=w,h=h}end
    X.label=function() end
    X.page_size=function()return width-16,648 end
    X.list_step=function()return 1 end
    X.list_capacity=function()return X.list_geometry and X.list_geometry.count or 5 end
    X.list_length=function()return #(X.favorites_rows())end
    for _,m in ipairs({'render/layout','ui/hit_animation','ui/navigation','pages/decks','pages/lists','pages/settings',
        'pages/home','input/navigation','input/bindings'}) do assert(loadfile(dir..m..'.lua','t',e))() end
    X.menu_pause_transition=noop
    X.inline_field=function()return X.inline_setting~=nil end
    X.role_soft=function(x,y,_,entries)for i,item in ipairs(entries)do
            local id='soft'..i;e.hit(id,x+i*60,y,54,32,item[3]);paint[id]=e.focused(id,false)
        end end
    local items={}
    for i=1,count do
        items[#items+1]={path='synthetic'..i..'.mp3',title='Track '..i,sub='Fixture artist',kind='Music',
            fn=function()events[#events+1]='row-'..i end}
    end
    X.favorites_rows=function()
        local out={}
        for _,it in ipairs(items) do
            if X.fav_filter~='Videos' and X.fav_filter~='Online' and (X.query=='' or it.title:lower():find(X.query:lower(),1,true)) then
                out[#out+1]=it
            end
        end
        return out,{All=#items,Music=#items,Videos=0,Online=0}
    end
    e.get_list=function()return X.favorites_rows()end
    e.set_mouse=function(x,y)mouse={x=x,y=y}end
    e.ime=function()return im end
    X.get_paint=function()return paint end
    e.draw=function()
        e.hits={};paint={};X.draw_favorites_deck()
        local h={}
        for _,v in ipairs(e.hits)do h[v.id]=v end
        return h
    end
    return e,X,keys,forced,events
end
local function order(hits)
    local a={}
    for _,h in ipairs(hits)do if wanted(h.id) and h.fn and h.w>0 and h.h>0 then a[#a+1]=h end end
    table.sort(a,function(x,y)return x.y==y.y and x.x<y.x or x.y<y.y end)
    local values={}
    for _,h in ipairs(a)do values[#values+1]=h.id end
    return values
end
local function next_id(e,id,step)
    local a=order(e.hits)
    for i,v in ipairs(a)do
        if id==v then return a[(i+step)%(#a+1)]end
    end
    return a[(#a+1+step)%(#a+1)]
end
local function pick(e,X,keys,id)
    for i=1,#e.hits+2 do if X.collection_focus==id then return end; keys.panel() end
    assert(X.collection_focus==id,id)
end
local matrices,filters=0,0
for _,width in ipairs({480,1180}) do for _,count in ipairs({0,2}) do
for _,view in ipairs({'Cards','Compact'}) do for _,idle_state in ipairs({true,false}) do
    local e,X,k,f,events=world(width,count,view,idle_state)
    local h=e.draw()
    local expected=order(e.hits);assert(#expected>=7)
    local noexec=function()error('non-interactive target activated')end
    e.hit('fav-play-all',-40,0,15,15,noexec)
    e.hit('fav-view-False',10,0,0,15,noexec)
    e.hit('fav-tab-hidden',10,-40,14,12,noexec)
    e.hit('fav-search-clear',10,0,15,15,nil)
    e.hit('favact99',10,0,15,15,noexec)
    local base_sel,base_offset=e.sel,e.offset
    for _,id in ipairs(expected)do
        k.panel()
        assert(e.mode=='favorites','Tab left Favorites')
        assert(X.collection_focus==id,'expected '..id..', got '..tostring(X.collection_focus))
    end
    k.panel();assert(X.collection_focus==nil and e.mode=='favorites')
    for i=#expected,1,-1 do
        k['collection-actions-back']()
        assert(X.collection_focus==expected[i])
    end
    k['collection-actions-back']()
    assert(not X.collection_focus and e.sel==base_sel and e.offset==base_offset and #events==0,'focus must not choose rows or activate')
    X.dropdown={items={}};k.panel();k['collection-actions-back']();assert(not X.collection_focus)
    k.back();assert(not X.dropdown and e.mode=='favorites')
    e.draw();pick(e,X,k,'fav-tab-Music');e.draw()
    assert(X.get_paint()['fav-tab-Music'],'Focused filter tab should visibly paint')
    k.enter();assert(X.fav_filter=='Music' and e.mode=='favorites')
    if count>0 then
        h=e.draw();pick(e,X,k,'fav-queue-all');e.draw()
        assert(X.get_paint()['fav-queue-all'],'Queue all must visibly gain focus')
        k.enter();assert(#events==2 and events[1][1]=='loadfile' and events[1][2]=='synthetic1.mp3' and events[1][3]=='append')
        -- Native pointer binding must still address the same control and clear keyboard focus.
        h=e.draw();local q=h['fav-queue-all'];e.set_mouse(q.x+q.w/2,q.y+q.h/2)
        k.click({event='press'})
        assert(e.input_mode=='mouse' and X.collection_focus==nil and #events==4 and events[3][2]=='synthetic1.mp3')
        e.sel=1;k.down();k.enter();assert(events[5]=='row-2','row arrows and Enter still target the selected track')
    else
        assert(not h['fav-play-all'] and not h['fav-queue-all'],'empty state excludes absent actions')
    end
    h=e.draw()
    if h['fav-view-Cards'] then
        pick(e,X,k,'fav-view-Cards');e.draw();assert(e.anim['fav-view-Cards']==1,'View focus should visibly paint')
    end
    if h['fav-search-input'] and count>0 then
        e.draw();pick(e,X,k,'fav-search-input');k.enter()
        assert(e.ime() and X.inline_setting and f.TAB and f['Shift+TAB'])
        f.ANY_UNICODE({key_text='Track'});e.draw()
        local following=next_id(e,'fav-search-input',1)
        assert(following=='fav-search-clear','clear should sit immediately after the field')
        f.TAB()
        assert(e.mode=='favorites' and X.query=='Track' and not X.inline_setting and not e.ime() and X.collection_focus==following)
        e.draw();assert(X.get_paint().ring,'Keyboard clear has an inset focus ring')
        k.enter();assert(X.query=='' and not X.inline_setting)
        e.draw();pick(e,X,k,'fav-search-input');k.enter();f.ANY_UNICODE({key_text='Track'})
        e.draw();local prior=next_id(e,'fav-search-input',-1);f['Shift+TAB']()
        assert(X.collection_focus==prior and X.query=='Track' and not X.inline_setting and not e.ime())
        e.draw();pick(e,X,k,'fav-search-input');k.enter()
        f.ESC();assert(X.query=='' and not X.inline_setting and not e.ime() and e.mode=='favorites')
        filters=filters+1
    end
    -- The existing explicit search and global search shortcuts remain independent of Tab.
    k.search();assert(X.inline_setting and e.ime());f.ESC();assert(e.mode=='favorites' and not e.ime())
    k['global-search']();assert(events[#events]=='global-search')
    k.back();assert(e.mode==(idle_state and 'home' or 'clean') and not X.collection_focus,'Escape keeps existing back route')
    matrices=matrices+1
end end end end
assert(filters>=4,tostring(filters))
print(matrices..' real Favorites layouts: Tab/Shift+Tab, focus paint, no invisible targets, local/playing Back and mouse/row actions. '..filters..' real editor focus transitions and Esc/IME checked.')
