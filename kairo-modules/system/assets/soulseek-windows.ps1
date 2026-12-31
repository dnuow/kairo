param(
    [Parameter(Mandatory=$true)][string]$ConfigDir,
    [ValidateSet('Start','SignIn','SignOut','DownloadFolder','QueueDownload','SharedFolder','GetSharedFolder','RetryDownload')][string]$Action = 'Start',
    [string]$InputFile,
    [ValidateSet('en','ja','pt')][string]$Language = 'en'
)

$ErrorActionPreference = 'Stop'
$version = '0.26.2'
$utf8 = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = $utf8
$config = Join-Path $ConfigDir 'kairo-soulseek.json'
$keyFile = Join-Path $ConfigDir 'kairo-soulseek-key.txt'
$root = Join-Path $env:LOCALAPPDATA 'KAIRO\Soulseek'
$sha = [Security.Cryptography.SHA256]::Create()
$profile = [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes([IO.Path]::GetFullPath($ConfigDir).TrimEnd('\','/').ToUpperInvariant()))).Replace('-','')
$sha.Dispose()
$dataDir = Join-Path $root $profile
$programDir = Join-Path $root "slskd-$version"

function Read-SignIn {
    # Keep both fields in one familiar Windows dialog. The secret never goes through mpv.
    $labels = switch ($Language) {
        'pt' { @('Conectar ao Soulseek','Login do Soulseek','Usuário','Senha','Conectar','Cancelar') }
        'ja' { @('Soulseek に接続','Soulseek アカウント','ユーザー名','パスワード','接続','キャンセル') }
        default { @('Connect to Soulseek','Soulseek account','Username','Password','Connect','Cancel') }
    }
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $form = New-Object Windows.Forms.Form
    try {
        $form.Text = $labels[0]
        $form.Font = [Drawing.SystemFonts]::MessageBoxFont
        $form.ClientSize = [Drawing.Size]::new(350, 174)
        $form.AutoScaleMode = 'Dpi'
        $form.FormBorderStyle = 'FixedDialog'
        $form.StartPosition = 'CenterScreen'
        $form.MaximizeBox = $false
        $form.MinimizeBox = $false
        $form.TopMost = $true
        $fields = @()
        for ($i=0; $i -lt 3; $i++) {
            $label = New-Object Windows.Forms.Label
            $label.Text = $labels[$i+1]
            $label.AutoSize = $true
            $label.Location = [Drawing.Point]::new(14, 18 + 36*$i)
            $form.Controls.Add($label)
            if ($i -eq 0) { continue }
            $field = New-Object Windows.Forms.TextBox
            $field.SetBounds(113, 14 + 36*$i, 221, 26)
            $field.UseSystemPasswordChar = $i -eq 2
            $form.Controls.Add($field)
            $fields += $field
        }
        $connect = New-Object Windows.Forms.Button
        $connect.Text = $labels[4]
        $connect.SetBounds(146, 129, 92, 30)
        $connect.DialogResult = 'OK'
        $connect.Enabled = $false
        $cancel = New-Object Windows.Forms.Button
        $cancel.Text = $labels[5]
        $cancel.SetBounds(242, 129, 92, 30)
        $cancel.DialogResult = 'Cancel'
        foreach ($field in $fields) {
            $field.Add_TextChanged({ $connect.Enabled = $fields[0].Text.Trim().Length -gt 0 -and $fields[1].Text.Length -gt 0 }.GetNewClosure())
        }
        $form.Controls.AddRange(@($connect,$cancel))
        $form.AcceptButton = $connect
        $form.CancelButton = $cancel
        $form.ActiveControl = $fields[0]
        if ($form.ShowDialog() -ne 'OK') { return }
        $password = [Security.SecureString]::new()
        foreach ($character in $fields[1].Text.ToCharArray()) { $password.AppendChar($character) }
        $fields[1].Clear()
        $password.MakeReadOnly()
        return [Management.Automation.PSCredential]::new($fields[0].Text.Trim(),$password)
    } finally { $form.Dispose() }
}

function Install-Backend {
    if (Test-Path -LiteralPath (Join-Path $programDir 'slskd.exe') -PathType Leaf) { return }
    $backendLock = [Threading.Mutex]::new($false,"Local\KAIRO-Soulseek-$version")
    $stage = Join-Path $root ([Guid]::NewGuid().ToString('N'))
    try {
        try { $locked = $backendLock.WaitOne(240000) } catch [Threading.AbandonedMutexException] { $locked = $true }
        if (!$locked) { throw 'Backend installation lock timed out.' }
        if (Test-Path -LiteralPath (Join-Path $programDir 'slskd.exe') -PathType Leaf) { return }
        $arch = 'x64'
        $digest = 'ffe186ecbedce15bf19b6a690c6213c669f34acc793ef53aa92390a5cd9c48f0'
        if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') {
            $arch = 'arm64'
            $digest = '9ec6903048fa6484cbda1a428302b326be163a0d901eed17988507e53a39e9cc'
        }
        [IO.Directory]::CreateDirectory($stage) | Out-Null
        $zip = Join-Path $stage 'slskd.zip'
        $expanded = Join-Path $stage 'slskd'
        # Publish only the staging folder name through the disposable sign-in marker.
        if ($InputFile) {
            try { Save-PrivateFile $InputFile ('download:' + [IO.Path]::GetFileName($stage)) } catch {}
        }
        $url = "https://github.com/slskd/slskd/releases/download/$version/slskd-$version-win-$arch.zip"
        $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
        # The verified archive is over 50 MB. Allow slow transfers but stop a stalled one.
        $limits = @('--connect-timeout','15','--max-time','1200','--speed-limit','1024','--speed-time','60',
                    '--retry','2','--retry-max-time','180')
        & $curl --disable --silent --fail --location --proto '=https' --proto-redir '=https' @limits --output $zip $url
        if ($LASTEXITCODE -ne 0 -or (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $digest) {
            throw 'Backend download or verification failed.'
        }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($zip,$expanded)
        # A previous setup may have left an empty version directory. Never
        # remove a nonempty folder, a junction or a user's preview installation.
        if ($settings.managed -ne 'windows-preview' -and [IO.Directory]::Exists($programDir) -and
            !([IO.File]::GetAttributes($programDir) -band [IO.FileAttributes]::ReparsePoint)) {
            [IO.Directory]::Delete($programDir,$false)
        }
        [IO.Directory]::Move($expanded,$programDir)
    } finally {
        if (Test-Path -LiteralPath $stage) { [IO.Directory]::Delete($stage,$true) }
        if ($locked) { $backendLock.ReleaseMutex() }
        $backendLock.Dispose()
    }
}

function Get-Port {
    $socket = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
    try { $socket.Start(); return $socket.LocalEndpoint.Port } finally { $socket.Stop() }
}

function Test-AvailablePort([int]$number) {
    $socket = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,$number)
    try {
        $socket.ExclusiveAddressUse = $true
        $socket.Start()
        return $true
    } catch [Net.Sockets.SocketException] {
        if ($_.Exception.SocketErrorCode -notin @('AddressAlreadyInUse','AccessDenied')) { throw }
        return $false
    } finally { $socket.Stop() }
}

function Save-PrivateFile($destination,$contents) {
    $temp = $destination + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    $backup = $temp + '.bak'
    try {
        [IO.File]::WriteAllText($temp,$contents,$utf8)
        if ([IO.File]::Exists($destination)) { [IO.File]::Replace($temp,$destination,$backup) }
        else { [IO.File]::Move($temp,$destination) }
    } finally {
        [IO.File]::Delete($temp)
        [IO.File]::Delete($backup)
    }
}

function Read-InPlayerSignIn($request) {
    $name = 'kairo-soulseek-' + [Guid]::NewGuid().ToString('N')
    $ready = $request + '.ready'
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $security = [IO.Pipes.PipeSecurity]::new()
    $security.SetAccessRuleProtection($true,$false)
    $security.AddAccessRule([IO.Pipes.PipeAccessRule]::new($sid,'FullControl','Allow'))
    $pipe = [IO.Pipes.NamedPipeServerStream]::new($name,'In',1,'Byte','Asynchronous',4096,4096,$security)
    try {
        $connection = $pipe.WaitForConnectionAsync()
        Save-PrivateFile $ready $name
        if (!$connection.Wait(12000)) { return }
        $reader = [IO.StreamReader]::new($pipe,$utf8)
        try {
            $line = $reader.ReadLineAsync()
            if (!$line.Wait(8000) -or !$line.Result -or $line.Result.Length -gt 2048) { return }
            $login = $line.Result | ConvertFrom-Json
            if ($login.username -isnot [string] -or $login.password -isnot [string] -or
                !$login.username.Trim() -or !$login.password -or $login.username.Length -gt 255 -or
                $login.password.Length -gt 255 -or ($login.username + $login.password) -match '[\x00-\x1f\x7f]') { return }
            $password = [Security.SecureString]::new()
            foreach ($character in $login.password.ToCharArray()) { $password.AppendChar($character) }
            $password.MakeReadOnly()
            [Management.Automation.PSCredential]::new($login.username.Trim(),$password)
        } finally { $reader.Dispose() }
    } finally {
        $pipe.Dispose()
        [IO.File]::Delete($ready)
    }
}

function Get-ServerState {
    if (!$port -or !$key) { return }
    try {
        return Invoke-RestMethod -Uri "http://127.0.0.1:$port/api/v0/server" -Headers @{'X-API-Key'=$key} -TimeoutSec 2
    } catch { return }
}


function Invoke-LocalApi($endpoint, $method='Get', $body=$null) {
    $apiArgs = @{ Uri="http://127.0.0.1:$port/api/v0/$endpoint"; Method=$method; Headers=@{'X-API-Key'=$key}; TimeoutSec=5 }
    if ($null -ne $body) { $apiArgs.Body=$body; $apiArgs.ContentType='application/json; charset=utf-8' }
    Invoke-RestMethod @apiArgs
}

function Get-ManagedBackend {
    # Match only the app directory, executable and loopback port KAIRO owns.
    if (!(Get-Process -Name slskd -ErrorAction SilentlyContinue)) { return }
    $expected = Join-Path $programDir 'slskd.exe'
    $appArg = '(?<!\S)--app-dir\s+"' + [Regex]::Escape($dataDir) + '"(?=\s|$)'
    $apiArg = '(?<!\S)--http-ip-address\s+127\.0\.0\.1\s+--http-port\s+' + $port + '(?=\s|$)'
    Get-CimInstance -ClassName Win32_Process -Filter "Name = 'slskd.exe'" | Where-Object {
        $_.ExecutablePath -ieq $expected -and $_.CommandLine -match $appArg -and $_.CommandLine -match $apiArg
    }
}

function Clear-ManagedSignIn {
    $expected = Join-Path $programDir 'slskd.exe'
    $candidates = @(Get-ManagedBackend)
    if ($candidates.Count -gt 1) { return 19 }
    if ($candidates.Count -eq 1) {
        $daemon = [Diagnostics.Process]::GetProcessById($candidates[0].ProcessId)
        try {
            $null = $daemon.Handle
            if ($daemon.MainModule.FileName -ine $expected -or
                [Math]::Abs(($daemon.StartTime - $candidates[0].CreationDate).TotalSeconds) -ge 2) { return 19 }
            foreach ($direction in 'downloads','uploads') {
                $users = Invoke-LocalApi "transfers/$direction"
                foreach ($user in $users) {
                    if ($null -eq $user.directories) { return 19 }
                    foreach ($folder in $user.directories) {
                        if ($null -eq $folder.files) { return 19 }
                        foreach ($item in $folder.files) {
                            if (($item.state -split ', ') -notcontains 'Completed' -or $item.nextAttemptAt) { return 18 }
                        }
                    }
                }
            }
            $downloadDir = (Invoke-LocalApi 'options').directories.downloads
            if ($downloadDir -match '^(?:[a-z]:[/\\]|[/\\]{2}[^/\\]+[/\\][^/\\]+)') {
                $settings | Add-Member -NotePropertyName download_dir -NotePropertyValue $downloadDir -Force
            }
            $null = Invoke-LocalApi 'server' 'Delete' '"KAIRO signed out"'
            if (!$daemon.HasExited) { $daemon.Kill() }
            if (!$daemon.WaitForExit(5000)) { return 19 }
        } finally { $daemon.Dispose() }
    } elseif (Get-ServerState) { return 19 }

    [IO.File]::Delete($credentialFile)
    $settings | Add-Member -NotePropertyName signed_out -NotePropertyValue $true -Force
    Save-PrivateFile $config ($settings | ConvertTo-Json -Depth 20)
    return 0
}

function Set-DownloadFolderYaml([string]$text,[string]$selected) {
    $eol = if ($text.Contains([string][char]13+[char]10)) { [string][char]13+[char]10 } else { [string][char]10 }
    $lines = [Collections.Generic.List[string]]::new()
    $lines.AddRange([regex]::Split($text,'(?<=\n)'))
    $headings = @()
    for ($i=0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*(?:---|\.\.\.)\s*(?:#.*)?$') { throw 'Multiple YAML documents.' }
        if ($lines[$i] -match '^(?:\uFEFF)?(?:directories|"directories"|''directories'')\s*:') { $headings += $i }
    }
    $value = ConvertTo-Json -InputObject $selected -Compress
    if ($headings.Count -eq 0) {
        return $text.TrimEnd([char]13,[char]10)+$eol+$eol+'directories:'+$eol+'  downloads: '+$value+$eol
    }
    if ($headings.Count -ne 1 -or $lines[$headings[0]] -notmatch '^(?:\uFEFF)?directories:\s*(?:#[^\r\n]*)?\r?\n?$') {
        throw 'Unsupported directories mapping.'
    }
    $header = $headings[0]
    if (!$lines[$header].EndsWith([string][char]10)) { $lines[$header] += $eol }
    $indent = $null
    $entry = -1
    for ($i=$header+1; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line -match '^\s*(?:#|$)') { continue }
        if ($line -match '^\S') { break }
        if ($line -notmatch '^( +)([\w-]+)\s*:') { throw 'Unsupported child in directories mapping.' }
        if (!$indent) { $indent = $Matches[1] }
        if ($indent -ne $Matches[1]) { throw 'Unsupported nested directory setting.' }
        if ($Matches[2] -eq 'downloads') {
            if ($entry -ge 0) { throw 'Duplicate downloads setting.' }
            $entry = $i
        }
    }
    if (!$indent) { $indent = '  ' }
    $line = $indent+'downloads: '+$value+$eol
    if ($entry -ge 0) { $lines[$entry]=$line } else { $lines.Insert($header+1,$line) }
    return $lines -join ''
}

function Set-DownloadFolder([string]$selected) {
    try {
        if ($selected -notmatch '^(?:[a-z]:[/\\]|[/\\]{2}[^/\\]+[/\\][^/\\]+)' -or
            $selected -match '[\x00-\x1F]' -or !(Test-Path -LiteralPath $selected -PathType Container)) { return 11 }
        $selected = [IO.Path]::GetFullPath($selected)
        $probe = Join-Path $selected ('.kairo-write-test-'+[Guid]::NewGuid().ToString('N'))
        $stream = [IO.FileStream]::new($probe,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,
            [IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
        $stream.Dispose()
    } catch { return 11 }
    $current = (Invoke-LocalApi 'options').directories.downloads
    if (!$current) { return 12 }
    if ([IO.Path]::GetFullPath($current).TrimEnd('\','/') -eq $selected.TrimEnd('\','/')) { return 0 }
    $transfers = Invoke-LocalApi 'transfers/downloads'
    foreach ($user in $transfers) {
        if ($null -eq $user.directories) { return 12 }
        foreach ($directory in $user.directories) {
            if ($null -eq $directory.files) { return 12 }
            foreach ($file in $directory.files) {
                if (($file.state -split ', ') -notcontains 'Completed' -or $file.nextAttemptAt) { return 10 }
            }
        }
    }
    $yaml = Join-Path $dataDir 'slskd.yml'
    $old = $utf8.GetString([IO.File]::ReadAllBytes($yaml))
    $updated = Set-DownloadFolderYaml $old $selected
    $applied = $false
    try {
        Save-PrivateFile $yaml $updated
        $limit = [DateTime]::UtcNow.AddSeconds(8)
        do {
            $current = (Invoke-LocalApi 'options').directories.downloads
            if ($current -and [IO.Path]::GetFullPath($current).TrimEnd('\','/') -eq $selected.TrimEnd('\','/')) {
                $applied = $true
                return 0
            }
            Start-Sleep -Milliseconds 250
        } until ([DateTime]::UtcNow -gt $limit)
        return 12
    } finally {
        if (!$applied) { Save-PrivateFile $yaml $old }
    }
}

function Edit-SharedFolderYaml([string]$text, [string]$selected) {
    $crlf = [string][char]13+[char]10
    $eol = if ($text.Contains($crlf)) { $crlf } else { [string][char]10 }
    $lines = [Collections.Generic.List[string]]::new()
    $lines.AddRange([regex]::Split($text,'(?<=\n)'))
    $header = -1
    for ($i=0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*(?:---|\.\.\.)\s*(?:#.*)?$') { throw 'Multiple YAML documents.' }
        if ($lines[$i] -match '^(?:\uFEFF)?(?:shares|"shares"|''shares'')\s*:') {
            if ($header -ge 0) { throw 'Duplicate shares setting.' }
            $header = $i
        }
    }
    $value = (ConvertTo-Json -InputObject $selected -Compress)+' # KAIRO shared folder'
    if ($header -lt 0) {
        if (!$selected) { return @{text=$text; prior=''} }
        return @{text=$text.TrimEnd([char]13,[char]10)+$eol+$eol+'shares:'+$eol+'  directories:'+$eol+'    - '+$value+$eol; prior=''}
    }
    if ($lines[$header] -notmatch '^(?:\uFEFF)?shares:\s*(?:#[^\r\n]*)?\r?\n?$') { throw 'Unsupported shares mapping.' }
    $indent = $null
    $index = -1
    $end = $lines.Count
    for ($i=$header+1; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line -match '^\s*(?:#|$)') { continue }
        if ($line -match '^\S') { $end = $i; break }
        if (!$indent) {
            if ($line -notmatch '^( +)') { throw 'Unsupported shares indentation.' }
            $indent = $Matches[1]
        }
        if ($line -match ('^'+$indent+'(?:directories|"directories"|''directories'')\s*:')) {
            if ($index -ge 0) { throw 'Duplicate shared directories.' }
            $index = $i
        }
    }
    if (!$indent) { $indent = '  ' }
    if ($index -lt 0) {
        if (!$selected) { return @{text=$text; prior=''} }
        if (!$lines[$header].EndsWith([string][char]10)) { $lines[$header] += $eol }
        $lines.Insert($header+1,$indent+'directories:'+$eol)
        $lines.Insert($header+2,$indent+'  - '+$value+$eol)
        return @{text=($lines -join ''); prior=''}
    }
    if ($lines[$index] -notmatch '^ *directories: *(\[\])? *(#[^\r\n]*)?\r?\n?$') { throw 'Unsupported list of shared directories.' }
    $comment = if ($Matches[2]) { ' '+$Matches[2] } else { '' }
    $owned = -1
    $prior = ''
    $itemIndent = $null
    for ($i=$index+1; $i -lt $end; $i++) {
        $line = $lines[$i]
        if ($line -match '^\s*(?:#|$)') { continue }
        if ($line -notmatch ('^'+$indent+' +')) { break }
        if ($line -notmatch '^( +)- +') { throw 'Unsupported share entry.' }
        if (!$itemIndent) { $itemIndent = $Matches[1] }
        if ($line.TrimEnd().EndsWith('# KAIRO shared folder')) {
            if ($owned -ge 0 -or $line -notmatch '^ +-[ ]+("(?:[^"\\]|\\.)*") +# KAIRO shared folder\s*$') {
                throw 'Unsupported managed share entry.'
            }
            $owned=$i
            $prior = (('{"folder":'+$Matches[1]+'}') | ConvertFrom-Json).folder
        }
    }
    if ($owned -ge 0) {
        if ($selected) { $lines[$owned]=$itemIndent+'- '+$value+$eol }
        else { $lines.RemoveAt($owned) }
    } elseif ($selected) {
        if (!$itemIndent) { $itemIndent = $indent+'  ' }
        $lines[$index]=$indent+'directories:'+$comment+$eol
        $lines.Insert($index+1,$itemIndent+'- '+$value+$eol)
    }
    return @{text=($lines -join ''); prior=$prior}
}

function Set-SharedFolder([string]$selected) {
    if ($selected) {
        try {
            if ($selected -notmatch '^(?:[a-z]:[/\\]|[/\\]{2}[^/\\]+[/\\][^/\\]+)' -or
                $selected -match '[\x00-\x1F]' -or !(Test-Path -LiteralPath $selected -PathType Container)) { return 14 }
            $selected = [IO.Path]::GetFullPath($selected)
            $prefix = $selected.TrimEnd('\','/')+'\'
            foreach ($private in @($ConfigDir,$dataDir)) {
                if (([IO.Path]::GetFullPath($private).TrimEnd('\','/')+'\').StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) { return 14 }
            }
            $probe = [IO.Directory]::EnumerateFileSystemEntries($selected).GetEnumerator()
            try { $null = $probe.MoveNext() } finally { $probe.Dispose() }
            if ((Get-Item -LiteralPath $selected -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { return 14 }
        } catch { return 14 }
    }
    $yaml = Join-Path $dataDir 'slskd.yml'
    $old = $utf8.GetString([IO.File]::ReadAllBytes($yaml))
    $update = Edit-SharedFolderYaml $old $selected
    $configured = (Invoke-LocalApi 'options').shares.directories
    if ($selected -and ($selected -in $configured) -and $selected -ne $update.prior) { return 15 }
    $expected = @($configured | Where-Object { $_ -and $_ -ne $update.prior })
    if ($selected) { $expected += $selected }
    if ($old -cne $update.text) {
        $applied = $false
        try {
            Save-PrivateFile $yaml $update.text
            $limit = [DateTime]::UtcNow.AddSeconds(8)
            do {
                $active = @((Invoke-LocalApi 'options').shares.directories | Where-Object { $_ })
                $separator = [string][char]10
                if ((($active | Sort-Object) -join $separator) -eq (($expected | Sort-Object) -join $separator)) {
                    $applied = $true
                    break
                }
                Start-Sleep -Milliseconds 250
            } until ([DateTime]::UtcNow -gt $limit)
            if (!$applied) { return 13 }
        } finally {
            if (!$applied) { Save-PrivateFile $yaml $old }
        }
    }
    [Console]::WriteLine((@{shared=$selected} | ConvertTo-Json -Compress))
    return 0
}

function Reserve-DownloadFolder([string]$root, [string]$name) {
    if ($root -notmatch '^(?:[a-z]:[/\\]|[/\\]{2}[^/\\]+[/\\][^/\\]+)' -or
        !$name -or $name.Length -gt 160 -or $name -match '[\x00-\x1F<>:"/\\|?*]|[. ]$') { return }
    for ($i=1; $i -le 1000; $i++) {
        $candidate = if ($i -eq 1) { $name } else { "$name ($i)" }
        $target = Join-Path $root $candidate
        if (Test-Path -LiteralPath $target) { continue }
        try {
            $null = New-Item -ItemType Directory -Path $target -ErrorAction Stop
            return $candidate
        } catch {
            if (!(Test-Path -LiteralPath $target)) { return }
        }
    }
}

function Start-Backend($credential) {
    # Prevent slskd from inheriting mpv's output pipes. Downloads outlive this helper.
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public static class KairoSoulseekProcess {
    [StructLayout(LayoutKind.Sequential)]
    private struct StartupInfo {
        public int Size;
        public IntPtr Reserved, Desktop, Title;
        public int X, Y, Width, Height, Columns, Rows, Fill, Flags;
        public short ShowWindow, DataSize;
        public IntPtr Data, Input, Output, Error;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct ProcessInfo {
        public IntPtr Process, Thread;
        public int ProcessId, ThreadId;
    }
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    private static extern bool CreateProcess(string file, StringBuilder command, IntPtr processAttributes,
        IntPtr threadAttributes, bool inheritHandles, int flags, IntPtr environment, string directory,
        ref StartupInfo startup, out ProcessInfo process);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr handle);

    public static Process Start(string file, string arguments, string directory) {
        var startup = new StartupInfo { Size = Marshal.SizeOf(typeof(StartupInfo)) };
        ProcessInfo result;
        const int createNoWindow = 0x08000000;
        var command = new StringBuilder("\"" + file + "\" " + arguments);
        if (!CreateProcess(file, command, IntPtr.Zero, IntPtr.Zero, false, createNoWindow,
            IntPtr.Zero, directory, ref startup, out result))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        try { return Process.GetProcessById(result.ProcessId); }
        finally { CloseHandle(result.Thread); CloseHandle(result.Process); }
    }
}
'@
    $file = Join-Path $programDir 'slskd.exe'
    $arguments = '--app-dir "' + $dataDir + '" --http-ip-address 127.0.0.1 --http-port ' + $port +
        ' --no-https --headless --no-version-check'
    foreach ($name in [Environment]::GetEnvironmentVariables().Keys) {
        if ($name -like 'SLSKD_*') { [Environment]::SetEnvironmentVariable($name,$null) }
    }
    $env:SLSKD_API_KEY = 'cidr=127.0.0.1/32;' + $key
    $env:SLSKD_USERNAME = 'kairo'
    $env:SLSKD_PASSWORD = [Guid]::NewGuid().ToString('N')
    $env:SLSKD_SLSK_USERNAME = $credential.UserName
    $env:SLSKD_SLSK_PASSWORD = $credential.GetNetworkCredential().Password
    $env:SLSKD_SLSK_LISTEN_PORT = [string](Get-Port)
    try { return [KairoSoulseekProcess]::Start($file,$arguments,$programDir) }
    finally { $env:SLSKD_SLSK_PASSWORD = $null }
}

$profileLock = [Threading.Mutex]::new($false,"Local\KAIRO-Soulseek-$profile")
$locked = $false
$instance = $null
$keepRunning = $false
$status = 4
try {
    if ($Action -ne 'GetSharedFolder') {
        try { $locked = $profileLock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
        if (!$locked) { exit 6 }
    }
    $settings = if (Test-Path -LiteralPath $config) { Get-Content -LiteralPath $config -Raw -Encoding UTF8 | ConvertFrom-Json }
    # Only profiles explicitly enrolled in KAIRO's managed startup use this helper.
    if ($settings -and $settings.managed -notin @('windows','windows-preview')) { exit 4 }
    if ($settings.managed -eq 'windows-preview') {
        $dataDir = Join-Path $env:LOCALAPPDATA 'slskd'
        $programDir = Join-Path $env:LOCALAPPDATA 'Programs\slskd'
    }
    $credentialFile = Join-Path $dataDir 'kairo-soulseek-login.clixml'
    $port = [int]$settings.port
    $key = if (Test-Path -LiteralPath $keyFile) { [IO.File]::ReadAllText($keyFile).TrimEnd() -replace '^X-API-Key: ','' }
    if ($Action -eq 'SignOut') {
        if (!$port -or !$key -or !$settings.managed) { exit 19 }
        try { exit (Clear-ManagedSignIn) } catch { exit 19 }
    }
    if ($Action -eq 'DownloadFolder') {
        if (!$port -or !$key -or !$settings.managed) { exit 12 }
        try { exit (Set-DownloadFolder ([IO.File]::ReadAllText($InputFile,$utf8))) } catch { exit 12 }
    }
    if ($Action -in @('SharedFolder','GetSharedFolder')) {
        if (!$port -or !$key -or !$settings.managed) { exit 13 }
        try {
            [Console]::OutputEncoding = $utf8
            if ($Action -eq 'SharedFolder') { exit (Set-SharedFolder ([IO.File]::ReadAllText($InputFile,$utf8))) }
            $yaml = Join-Path $dataDir 'slskd.yml'
            $share = Edit-SharedFolderYaml ($utf8.GetString([IO.File]::ReadAllBytes($yaml))) ''
            [Console]::WriteLine((@{shared=$share.prior} | ConvertTo-Json -Compress))
            exit 0
        } catch { exit 13 }
    }
    if ($Action -eq 'RetryDownload') {
        if (!$port -or !$key -or !$settings.managed) { exit 4 }
        [Console]::OutputEncoding = $utf8
        $payload = [IO.File]::ReadAllText($InputFile,$utf8) | ConvertFrom-Json
        $current = (Invoke-LocalApi 'options').directories.downloads
        if (!$current) { exit 17 }
        $actualRoot = [IO.Path]::GetFullPath([string]$current).TrimEnd([char]92,[char]47)
        $originalRoot = [IO.Path]::GetFullPath([string]$payload.download_dir).TrimEnd([char]92,[char]47)
        if ($actualRoot -ne $originalRoot) { exit 17 }
        $body = $utf8.GetBytes((ConvertTo-Json -InputObject $payload.request -Depth 30 -Compress))
        $reply = Invoke-LocalApi 'transfers/downloads/batches' 'Post' $body
        [Console]::WriteLine(($reply | ConvertTo-Json -Depth 30 -Compress))
        exit 0
    }
    if ($Action -eq 'QueueDownload') {
        if (!$port -or !$key -or !$settings.managed) { exit 4 }
        $downloadDir = (Invoke-LocalApi 'options').directories.downloads
        if (!$downloadDir) { exit 4 }
        [Console]::OutputEncoding = $utf8
        $payload = [IO.File]::ReadAllText($InputFile,$utf8) | ConvertFrom-Json
        $destination = Reserve-DownloadFolder $downloadDir $payload.options.destination
        if (!$destination) { exit 16 }
        $payload.options.destination = $destination
        $body = $utf8.GetBytes((ConvertTo-Json -InputObject $payload -Depth 30 -Compress))
        $reply = Invoke-LocalApi 'transfers/downloads/batches' 'Post' $body
        if (@($reply.failures | Where-Object { $_ }).Count -ge @($payload.files).Count) {
            try { [IO.Directory]::Delete((Join-Path $downloadDir $destination)) } catch {}
        }
        [Console]::WriteLine((@{download_dir=$downloadDir;destination=$destination;response=$reply} | ConvertTo-Json -Depth 30 -Compress))
        exit 0
    }
    if ($Action -eq 'Start' -and $settings.signed_out) { exit 3 }
    # A saved ephemeral port may now belong to another app. Check ownership
    # before sending the API key or starting another copy on the same database.
    $state = $null
    if ($port -and (Get-ManagedBackend)) {
        $state = Get-ServerState
        if (!$state) { exit 21 }
    }
    if ($state.isLoggedIn) {
        $account = $state.username
        if (!$account -and (Test-Path -LiteralPath $credentialFile -PathType Leaf)) {
            # Older slskd builds report connection state without the account name.
            try {
                $saved = Import-Clixml -LiteralPath $credentialFile
                if ($saved -is [Management.Automation.PSCredential]) { $account = $saved.UserName }
            } catch {}
        }
        [Console]::WriteLine((@{username=$account} | ConvertTo-Json -Compress))
        exit 0
    }
    if ($state -and $Action -eq 'SignIn') {
        # A running connection may be retrying. Never replace it under an active transfer.
        exit 5
    }
    if ($Action -eq 'SignIn') {
        if ($InputFile) {
            try { $credential = Read-InPlayerSignIn $InputFile } catch { exit 20 }
            if (!$credential) { exit 20 }
        } else { $credential = Read-SignIn }
        if (!$credential) { exit 2 }
    } else {
        if (!(Test-Path -LiteralPath $credentialFile)) { exit 3 }
        $credential = Import-Clixml -LiteralPath $credentialFile
        if ($credential -isnot [Management.Automation.PSCredential]) { exit 3 }
    }
    if (!$state) {
        try { Install-Backend } catch { exit 7 }
        [IO.Directory]::CreateDirectory($dataDir) | Out-Null
        if (!$port -or !(Test-AvailablePort $port)) { $port = Get-Port }
        if (!$key) {
            $random = [Security.Cryptography.RandomNumberGenerator]::Create()
            try { $bytes = [byte[]]::new(32); $random.GetBytes($bytes) } finally { $random.Dispose() }
            $key = [BitConverter]::ToString($bytes).Replace('-','').ToLowerInvariant()
        }
        $instance = Start-Backend $credential
    }
    # slskd can finish a full share scan before it starts the HTTP listener.
    # Give the login its own budget starting with the first API response.
    $starting = !$state
    $limit = if ($starting) { [DateTime]::UtcNow.AddMinutes(5) } else { [DateTime]::UtcNow.AddSeconds(30) }
    do {
        if ($instance -and $instance.HasExited) { exit 4 }
        $state = Get-ServerState
        if ($starting -and $state) {
            $starting = $false
            $limit = [DateTime]::UtcNow.AddSeconds(30)
        }
        if (!$state.isLoggedIn) { Start-Sleep -Milliseconds 280 }
    } until ($state.isLoggedIn -or [DateTime]::UtcNow -ge $limit)
    if ($starting) { exit 4 }
    if (!$state.isLoggedIn) { exit 5 }
    if ($Action -eq 'SignIn') { Save-PrivateFile $credentialFile ([Management.Automation.PSSerializer]::Serialize($credential)) }
    if (!$settings) {
        $settings = @{managed='windows';port=$port;download_dir=(Join-Path $dataDir 'downloads').Replace('\','/')}
        Save-PrivateFile $keyFile "X-API-Key: $key`n"
        Save-PrivateFile $config ($settings | ConvertTo-Json)
    } elseif ($settings.signed_out -or $settings.port -ne $port) {
        if ($settings.port -ne $port) {
            if (!$settings.transfer_port) { $settings | Add-Member -NotePropertyName transfer_port -NotePropertyValue $settings.port }
            $settings.port = $port
        }
        $settings.PSObject.Properties.Remove('signed_out')
        Save-PrivateFile $config ($settings | ConvertTo-Json -Depth 20)
    }
    $keepRunning = $true
    $status = 0
    $account = if ($state.username) { $state.username } else { $credential.UserName }
    [Console]::WriteLine((@{username=$account} | ConvertTo-Json -Compress))
} catch {
    # Status alone crosses into mpv. An exception may refer to private profile data.
    $status = 4
} finally {
    if (!$keepRunning -and $instance -and !$instance.HasExited) { $instance.Kill() }
    if ($locked) { $profileLock.ReleaseMutex() }
    $profileLock.Dispose()
}
exit $status
