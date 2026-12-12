local function focus_text_entry(e)
    if not X.inline_setting then
        X.inline_begin(e.row,e.value,function(v) X.text_entry=nil;back();e.callback(v) end,4096,
            function(v) e.value=v end)
    end
end
function X.text_input(prompt,value,callback)
    if X.editing or X.dialog or X.settings_search_edit then return end
    local e={row={},prompt=prompt,value=tostring(value or ''),callback=callback};X.text_entry=e
    set_mode('text-entry');focus_text_entry(e)
end
function X.text_entry_cancel()
    X.settings_search_finish();X.text_entry=nil;back()
end
function X.draw_text_entry()
    local e=X.text_entry;if not e then return end
    local w,h=math.min(720,W-24),math.min(230,H-24);local x,y=frame(w,h,'入力','TEXT ENTRY')
    txt(x+20,y+60,X.ui_text(e.prompt),17,C.pearl,7,EN,{x+18,y+55,x+w-18,y+90})
    local bx,by,bw,bh=x+20,y+91,w-40,45
    if not X.inline_field(e.row,bx,by,bw,bh) then rect(bx,by,bw,bh,C.deep);txt(bx+5,by+bh/2,e.value,X.text_field_size(bh),C.pearl,4,EN,{bx,by,bx+bw,by+bh},false,true) end
    hit('text-entry-field',bx,by,bw,bh,function(px)
        focus_text_entry(e)
        if X.inline_setting then X.text_field_click(X.inline_setting.geometry,px) end
    end)
    X.label(x+20,by+bh+9,X.language_text('Enter：確定 / Esc：取消','Enter: confirm / Esc: cancel'),12,C.mute,7,EN,{x+20,by+bh,x+w-20,y+h-46},false,true)
    soft(x+8,y+h-43,w-16,{{'取消','Cancel',X.text_entry_cancel},{'消去','Clear',function()
        focus_text_entry(e)
        if X.settings_clear_text then X.settings_clear_text() end
    end},{'確定','Confirm',function()
        focus_text_entry(e)
        local i=X.inline_setting;if i then X.settings_search_finish();i.commit(i.text) end
    end}})
end
-- Windows PowerShell 5.1's FolderBrowserDialog still uses the old shell tree.
-- Use the native Common Item Dialog in folder mode. The COM calls below keep
-- the IFileDialog / IShellItem vtable order up to the last method used.
local folder_picker=[=[
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;

public static class KairoFolder {
    [ComImport, Guid("DC1C5A9C-E88A-4DDE-A5A1-60F82A20AEF7")]
    class FileOpenDialog {}

    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellItem {
        void BindToHandler();
        void GetParent();
        void GetDisplayName(uint kind, [MarshalAs(UnmanagedType.LPWStr)] out string path);
    }

    [ComImport, Guid("42F85136-DB7E-439C-85F1-E4075D135FC8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IFileDialog {
        [PreserveSig] int Show(IntPtr owner);
        void SetFileTypes();
        void SetFileTypeIndex();
        void GetFileTypeIndex();
        void Advise();
        void Unadvise();
        void SetOptions(uint flags);
        void GetOptions(out uint flags);
        void SetDefaultFolder();
        void SetFolder(IShellItem folder);
        void GetFolder(out IShellItem folder);
        void GetCurrentSelection();
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string name);
        void GetFileName();
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string title);
        void SetOkButtonLabel();
        void SetFileNameLabel();
        void GetResult(out IShellItem item);
    }

    [DllImport("shell32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern int SHCreateItemFromParsingName(string path, IntPtr context, ref Guid iid, out IShellItem item);

    public static string Pick(IntPtr owner, string title, string start) {
        const uint PickFolders=0x20, ForceFileSystem=0x40, PathMustExist=0x800, NoChangeDir=8;
        const int Cancelled=unchecked((int)0x800704C7);
        var dialog=(IFileDialog)new FileOpenDialog();
        IShellItem initial=null, selected=null;
        try {
            uint options;
            dialog.GetOptions(out options);
            dialog.SetOptions(options | PickFolders | ForceFileSystem | PathMustExist | NoChangeDir);
            dialog.SetTitle(title);
            Guid iid=typeof(IShellItem).GUID;
            if (Directory.Exists(start) && SHCreateItemFromParsingName(start,IntPtr.Zero,ref iid,out initial)==0)
                dialog.SetFolder(initial);
            int result=dialog.Show(owner);
            if (result==Cancelled) return null;
            Marshal.ThrowExceptionForHR(result);
            dialog.GetResult(out selected);
            string path;
            selected.GetDisplayName(0x80058000, out path);
            return path;
        } finally {
            if (selected!=null) Marshal.ReleaseComObject(selected);
            if (initial!=null) Marshal.ReleaseComObject(initial);
            Marshal.ReleaseComObject(dialog);
        }
    }
}
'@
]=]

local function windows_dialog(body)
    return table.concat({
        "$ErrorActionPreference='Stop'",
        "Add-Type -AssemblyName System.Windows.Forms",
        "[Console]::OutputEncoding=New-Object System.Text.UTF8Encoding($false)",
        "$owner=New-Object System.Windows.Forms.Form",
        "$owner.TopMost=$true",
        "$owner.ShowInTaskbar=$false",
        "$owner.Opacity=0",
        "$owner.Width=1",
        "$owner.Height=1",
        "$owner.StartPosition='CenterScreen'",
        "try {",
        "    $owner.Show()",
        "    $owner.Activate()",
        body,
        "} finally { $owner.Dispose() }"
    },'\n')
end
function X.dialog_script(title,filter,save)
    return windows_dialog(table.concat({
        "$d=New-Object System.Windows.Forms."..(save and 'SaveFileDialog' or 'OpenFileDialog'),
        "$d.Title="..X.psquote(X.ui_text(title)),
        "$d.Filter="..X.psquote((filter:gsub('([^|]+)|([^|]+)',function(label,pattern) return X.ui_text(label)..'|'..pattern end))),
        "$d.RestoreDirectory=$true",
        "$d.AutoUpgradeEnabled=$true",
        "$d.CheckPathExists=$true",
        "$d.ValidateNames=$true",
        "$d.CheckFileExists="..(save and '$false' or '$true'),
        "try {",
        "    if($d.ShowDialog($owner) -eq [System.Windows.Forms.DialogResult]::OK){[Console]::WriteLine($d.FileName)}",
        "} finally {",
        "    $d.Dispose()",
        "}"
    },'\n'))
end
function X.folder_script(title,initial)
    local args=X.psquote(X.ui_text(title))..','..X.psquote((initial or ''):gsub('/','\\'))
    return windows_dialog(folder_picker.."\n$folder=[KairoFolder]::Pick($owner.Handle,"..args..")\n"..
        "if($folder){[Console]::WriteLine($folder)}")
end
local is_windows=package.config:sub(1,1)=='\\'
local function linux_dialog(title,save,folder,callback,initial)
    local t=X.ui_text(title)
    local cmd
    if folder then
        cmd='if command -v zenity >/dev/null 2>&1; then zenity --file-selection --directory --title="$1" --filename="${2%/}/"; elif command -v kdialog >/dev/null 2>&1; then kdialog --getexistingdirectory "$2" --title "$1"; else exit 127; fi'
    elseif save then
        cmd='if command -v zenity >/dev/null 2>&1; then zenity --file-selection --save --confirm-overwrite --title="$1"; elif command -v kdialog >/dev/null 2>&1; then kdialog --getsavefilename "$HOME" --title "$1"; else exit 127; fi'
    else
        cmd='if command -v zenity >/dev/null 2>&1; then zenity --file-selection --title="$1"; elif command -v kdialog >/dev/null 2>&1; then kdialog --getopenfilename "$HOME" --title "$1"; else exit 127; fi'
    end
    return mp.command_native_async({name='subprocess',args={'sh','-c',cmd,'_',t,initial or os.getenv('HOME') or '/'},playback_only=false,capture_stdout=true,capture_stderr=true},function(ok,res)
        X.dialog=false
        local file=ok and res and res.status==0 and tostring(res.stdout or ''):gsub('[\r\n]+$','') or ''
        if not ok or (res and res.status==127) then
            toast('Install zenity or kdialog for file dialogs');callback(nil)
        else callback(file~='' and file or nil) end
        dirty=true
    end)
end
function X.file_dialog(title,filter,save,callback)
    if X.dialog then toast('Another dialog is already open');return end
    X.dialog=true
    if not is_windows then return linux_dialog(title,save,false,callback) end
    return X.ps(X.dialog_script(title,filter,save),function(ok,out,err)
        X.dialog=false
        local file=out:gsub('[\r\n]+$','')
        if not ok then
            mp.msg.error('File dialog failed: '..tostring(err or 'unknown subprocess error'))
            toast('File dialog could not be opened');callback(nil)
        else callback(file~='' and file or nil) end
        dirty=true
    end)
end
function X.folder_dialog(title,callback,initial)
    if X.dialog then toast('Another dialog is already open');return end
    X.dialog=true
    if not is_windows then return linux_dialog(title,false,true,callback,initial) end
    local script=X.folder_script(title,initial)
    return X.ps(script,function(ok,out,err)
        X.dialog=false
        local p=ok and out:gsub('[\r\n]+$','') or ''
        if not ok then
            mp.msg.error('Folder dialog failed: '..tostring(err or 'unknown subprocess error'))
            toast('File dialog could not be opened')
            callback(nil)
        else
            callback(p~='' and p or nil)
        end
        dirty=true
    end)
end

