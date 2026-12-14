function clear_history()
    local old,old_current,old_pending=history,current,pending
    history={};current=nil;pending=nil;X.history_candidate=nil
    if not save_history() then history,current,pending=old,old_current,old_pending;return end
    X.online_cleanup()
    os.remove(hp..'.bak');os.remove(hp..'.tmp');back();X.history_clear_origin=nil;toast(X.language_text('履歴を消去しました','History cleared'))
end
function X.draw_online_clear()
    local rows=X.online_clear_rows()
    local w,h=X.layout.dialog(510,172)
    local x,y=frame(w,h,'URL 履歴の消去','CLEAR URL HISTORY')
    local clip={x+18,y+51,x+w-18,y+h-48}
    pair(x+20,y+57,'最近のストリームを消去しますか？','Clear recent streams?',16,C.pearl,C.mute,7,clip)
    pair(x+20,y+96,'再生履歴とメディアファイルは保持されます','Playback history and media files are kept',12,C.mute,C.mute,7,clip)
    X.role_soft(x+12,y+h-42,w-24,{
        {'取消','Cancel',rows[1].fn,sel==1,'nav'},
        {'URL 履歴の消去','Clear URL history',rows[2].fn,sel==2,'danger'}
    },32)
end
function draw_confirm()
    local w,h=X.layout.dialog(540,210);local x,y=frame(w,h,'履歴消去','CLEAR HISTORY')
    local clip={x+20,y+52,x+w-20,y+h-56}
    pair(x+20,y+66,'再生履歴を消去しますか？','Clear all '..tostring(#history)..' playback history entries?',16,C.pearl,C.mute,7,clip)
    txt(x+20,y+118,X.language_text('動画や音楽ファイル自体は削除されません。','Your media files will not be deleted.'),12,C.mute,7,EN,clip)
    soft(x+8,y+h-43,w-16,{{'取消','Cancel',back,sel==1},{'履歴消去','Clear history',clear_history,sel==2}})
end
