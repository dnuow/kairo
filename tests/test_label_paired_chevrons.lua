X={}
dofile('kairo-modules/system/render/layout.lua')
assert(X.layout.chevron_label_y(20,'Library')==21)
assert(X.layout.chevron_label_y(20,'Biblioteca e opções')==21)
assert(X.layout.chevron_label_y(20,'ライブラリ')==20)
assert(X.layout.chevron_label_y(20,'Library / ライブラリ')==20)
assert(X.layout.chevron_label_y(20,'演奏者')==20)
print('Optical nudge: Latin only; Japanese, Han, and mixed labels unchanged')
