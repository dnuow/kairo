local groups={{},{}}
for i=1,14 do
    groups[1][i]={name='General '..i}
    groups[2][i]={name='Anime '..i}
end
local chosen
local X={profile_groups=groups,profile=function(name) chosen=name end}
local env=setmetatable({X=X,prefs={av_profile='Anime 12'}},{__index=_G})
assert(loadfile('kairo-modules/system/pages/profiles.lua','t',env))()
X.profile_open()
assert(X.profile_tab==2 and env.sel==12)
X.profile_move('right')
assert(env.sel==12)
X.profile_move('down')
X.profile_move('down')
assert(env.sel==14)
X.profile_move('left')
X.profile_move('left')
assert(env.sel==13)
for i=1,7 do X.profile_move('up') end
assert(env.sel==1 and X.profile_tab_focus)
X.profile_move('left')
assert(X.profile_tab==1 and env.sel==1)
X.profile_move('down')
X.profile_move('right')
X.profile_activate()
assert(chosen=='General 2')
