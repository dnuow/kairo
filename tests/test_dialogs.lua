-- Test the Windows dialog boundary on all platforms, without displaying UI.
local calls,finished={},{}
local X={ui_text=function(s) return s end}
local env=setmetatable({
    X=X,package={config='\\'},toast=function() end,
    mp={msg={error=function() end},command_native_async=function(command,done)
        calls[#calls+1]={args=command.args,done=done}
    end}
},{__index=_G})
for _,name in ipairs({'subprocess','dialogs'}) do
    assert(loadfile('kairo-modules/system/system/'..name..'.lua','t',env))()
end
local folder=[[C:\User's 音楽 & Downloads]]
local function receive(value)
    assert(not X.dialog)
    finished[#finished+1]=value or false
end
X.folder_dialog("Friend's tracks",receive,folder)
local first=calls[1]
assert(X.dialog and first.args[3]=='-STA')
local script=first.args[5]
assert(script:find('PickFolders',1,true) and script:find('ForceFileSystem',1,true))
assert(script:find("Friend''s tracks",1,true) and script:find("User''s 音楽",1,true))
X.folder_dialog('Second window',receive)
assert(#calls==1)
first.done(true,{status=0,stdout=folder..'\r\n'})
assert(finished[1]==folder)
X.folder_dialog('Cancel',receive)
calls[2].done(true,{status=0,stdout=''})
assert(finished[2]==false)
for i,save in ipairs({false,true}) do
    X.file_dialog('Select a file','Music|*.flac;*.wav|All|*.*',save,receive)
    local call=calls[i+2]
    assert(call.args[5]:find(save and 'SaveFileDialog' or 'OpenFileDialog',1,true))
    assert(call.args[5]:find('AutoUpgradeEnabled=$true',1,true))
    call.done(true,{status=0,stdout=folder..'\\song.flac\r\n'})
    assert(finished[i+2]==folder..'\\song.flac')
end
print('Explorer picker options, escaped paths, dialog ownership and cancel passed')
