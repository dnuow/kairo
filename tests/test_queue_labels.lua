local env={X={},prefs={},EN='EN',JP='JP'}
setmetatable(env,{__index=_G})
assert(loadfile('kairo-modules/system/ui/components.lua','t',env))()
local X=env.X
X.pt_text=function() return 'Remover' end
for lang,expected in pairs({['English only']='Remove',['Japanese only']='削除',
        ['EN / JP']='Remove',['Português']='Remover'}) do
    env.prefs.language=lang
    for _,mode in ipairs({'icon','missing','text'}) do
        local measured,shown
        X.text_width=function(label) measured=label return 40 end
        X.ui_icon=function() assert(mode~='text') return mode=='icon' end
        X.label=function(_,_,label,_,_,align)
            assert(align==(mode=='icon' and 4 or 5))
            shown=label
        end
        local caption=env.names('削除','Remove')
        X.icon_button_label('trash',0,0,100,20,caption,'FFFFFF',false,mode=='text')
        assert(shown==expected and (mode=='text' or measured==expected))
    end
end
