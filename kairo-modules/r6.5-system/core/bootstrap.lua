mp = require 'mp'
utils = require 'mp.utils'
KAIRO_VERSION = '0.6.5 (R6.5 Studio)'
C = {bg='0A110D', deep='101D16', panel='182820', edge='42624D', line='2D4637', jade='80B58B', pearl='E6EDE2', mute='A3B9A8', lcd='D4E9C6', ink='172C20', amber='E0C485', chrome='466B53', black='060B08'}
JP, EN, THIN, NUM = 'M PLUS 1p Light', 'M PLUS 1p', 'M PLUS 1p Thin', 'Consolas'
overlay = mp.create_osd_overlay('ass-events')
mp.commandv('script-message-to','osc','osc-visibility','never')
function clamp(x,a,b) return math.max(a,math.min(b,x)) end
function path(s) return mp.command_native({'expand-path',s}) end
hp, pp = path('~~/kairo-history.json'), path('~~/kairo-preferences.json')
