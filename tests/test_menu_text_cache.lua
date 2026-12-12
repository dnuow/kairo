-- Changing labels or viewport metrics must not initialize libass per frame.
local made,removed,updates=0,0,0
local mp={create_osd_overlay=function()
    made=made+1
    return {
        update=function(self)
            assert(self.hidden and self.compute_bounds)
            updates=updates+1
            return {x1=#self.data}
        end,
        remove=function() removed=removed+1 end
    }
end}
local X={font_face=function() return 'Test',false end,osd_w=1100,osd_h=650}
local env=setmetatable({mp=mp,X=X,prefs={},W=1100,H=650,clamp=function(v) return v end},{__index=_G})
assert(loadfile('kairo-modules/system/render/ass_surfaces.lua','t',env))()
X.text_width('First',12,'EN')
local initial=updates
X.text_width('First',12,'EN')
assert(initial>0 and updates==initial)
X.text_width('Second',12,'EN')
assert(updates>initial)
X.osd_w=1200
X.text_width('First',12,'EN')
assert(made==1 and removed==0 and updates>initial+1)
X.clear_measure_cache()
assert(removed==1)
X.text_width('First',12,'EN')
assert(made==2)
X.release_measure_overlay()
X.release_measure_overlay()
assert(removed==2)
