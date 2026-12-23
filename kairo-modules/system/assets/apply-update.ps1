# Apply KAIRO code from a PC payload or an application patch. Windows PowerShell 5.1.
[CmdletBinding(DefaultParameterSetName = 'Payload')]
param(
    [Parameter(Mandatory = $true, ParameterSetName = 'Payload')][string]$PayloadRoot,
    [Parameter(Mandatory = $true, ParameterSetName = 'Archive')][string]$Archive,
    [Parameter(Mandatory = $true)][string]$ConfigDir,
    [string]$ExpectedVersion = '',
    [Parameter(ParameterSetName = 'Archive')][string]$MinimumVersion = '',
    [switch]$RequireClosed,
    [Parameter(Mandatory = $true, ParameterSetName = 'Optimize')][switch]$Optimize,
    [Parameter(ParameterSetName = 'Optimize')][string]$BundledBin
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Assert-KairoPlainPath([string]$Path) {
    if (Test-Path -LiteralPath $Path) {
        $item = Get-Item -LiteralPath $Path -Force
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw ('Linked paths are not supported: ' + $Path)
        }
    }
}

function Assert-KairoFile([string]$Path) {
    Assert-KairoPlainPath $Path
    if (-not [IO.File]::Exists($Path) -or (Get-Item -LiteralPath $Path -Force).Length -eq 0) {
        throw ('[MISSING_FILE] Required update file is missing or empty: ' + $Path)
    }
}

function Get-KairoDigest([string]$File) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $stream = [IO.File]::OpenRead($File)
        try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '') }
        finally { $stream.Dispose() }
    } finally { $sha.Dispose() }
}

# Compression is transparent to mpv's mapped reads. Never compress an external player.
function Optimize-KairoInstall([string]$Config, [string]$Bin) {
    $root = Join-Path $Config 'kairo-modules'
    $assets = Join-Path $root 'system/assets'
    foreach ($dir in @($Config,$root,(Join-Path $root 'system'),$assets)) { Assert-KairoPlainPath $dir }
    $files = @('control-icons-v6.bgra','navigation-icons-v2.bgra','sharing-icons-v1.bgra','utility-icons-v1.bgra') |
        ForEach-Object { Join-Path $assets $_ }
    $sizes = @(17268736,13485664,4379648,6815744)
    for ($i=0; $i -lt $files.Count; $i++) {
        Assert-KairoPlainPath $files[$i]
        if (-not [IO.File]::Exists($files[$i]) -or (Get-Item -LiteralPath $files[$i]).Length -ne $sizes[$i]) { return }
    }
    $manifest = Join-Path $assets 'retired-icons.sha256'
    Assert-KairoPlainPath $manifest
    if (-not [IO.File]::Exists($manifest)) { return }
    if ((Get-KairoDigest $manifest) -ne '8eb0918c2cc765af28bc66507abcfaa2c8a6aa422e13b682e213d8e37e24d803' -or
        (Get-KairoDigest $files[3]) -ne 'cd02954c25831492d79a6c0760122c8c579e68d68da34f5179ee68ffb2fd4fc6') { return }
    if ($Bin) {
        Assert-KairoPlainPath $Bin
        foreach ($name in @('ffmpeg.exe','mpv.exe','deno.exe')) {
            $file = Join-Path $Bin $name
            Assert-KairoPlainPath $file
            if ([IO.File]::Exists($file)) { $files += $file }
        }
    }
    $compact = Join-Path $env:SystemRoot 'System32/compact.exe'
    if ([IO.File]::Exists($compact)) {
        try { & $compact /C /EXE:XPRESS4K /I /Q @files *> $null } catch { }
    }
    # Only retire exact distribution files. Preserve modified artwork and extra files.
    $lines = [IO.File]::ReadAllLines($manifest)
    foreach ($bank in @('r5.9-navigation','r6.2.3-universal-metal')) {
        $dir = Join-Path $root $bank
        if (-not [IO.Directory]::Exists($dir)) { continue }
        Assert-KairoPlainPath $dir
        foreach ($part in @('assets','icons','Universal')) {
            $dir = Join-Path $dir $part
            Assert-KairoPlainPath $dir
        }
        foreach ($line in $lines) {
            if ($line -notmatch '^([a-f0-9]{64})  ([^/]+)/assets/icons/Universal/([a-z0-9-]+\.(?:bgra|png))$' -or $Matches[2] -ne $bank) { continue }
            $file = Join-Path $dir $Matches[3]
            $digest = $Matches[1]
            if (-not [IO.File]::Exists($file)) { continue }
            Assert-KairoPlainPath $file
            if ((Get-KairoDigest $file) -eq $digest) { [IO.File]::Delete($file) }
        }
    }
}

function Assert-KairoClosed {
    $running = @(Get-Process -Name 'mpv', 'kairo-tray', 'kairo-sound', 'kairo-drag' -ErrorAction SilentlyContinue)
    if ($running.Count -gt 0) {
        throw 'Close mpv/KAIRO, including its tray icon, before applying this PC update. No process was stopped.'
    }
}

function Move-KairoPath([string]$Source, [string]$Destination) {
    # A helper or a file scan may still be releasing a handle. Retry only
    # the failed rename so the transaction can still roll back earlier moves.
    for ($attempt = 0; ; $attempt++) {
        try {
            if ([IO.Directory]::Exists($Source)) { [IO.Directory]::Move($Source, $Destination) }
            else { [IO.File]::Move($Source, $Destination) }
            return
        } catch {
            $code = $_.Exception.GetBaseException().HResult -band 0xffff
            if ($code -notin @(5, 32, 33)) { throw }
            if ($attempt -ge 6) { throw ('[FILES_BUSY] ' + $_.Exception.Message) }
            Start-Sleep -Milliseconds (100 * ($attempt + 1))
        }
    }
}

function Invoke-KairoTar([string]$Executable, [string[]]$Arguments) {
    $oldPolicy = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = @(& $Executable @Arguments 2>&1)
        $status = $LASTEXITCODE
    } finally { $ErrorActionPreference = $oldPolicy }
    if ($status -ne 0) { throw '[BAD_ARCHIVE] The update archive could not be read or extracted.' }
    return @($output | ForEach-Object { [string]$_ })
}

function Assert-KairoArchive([string]$Tar, [string]$Path) {
    $names = @(Invoke-KairoTar $Tar @('-tf', $Path))
    $details = @(Invoke-KairoTar $Tar @('-tvf', $Path))
    if ($names.Count -eq 0 -or $names.Count -ne $details.Count) { throw 'Invalid update archive inventory.' }
    $seen = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($i in 0..($names.Count - 1)) {
        if ($details[$i] -notmatch '^[-d][rwxstST-]{9}' -or $details[$i] -match '\s(?:link to|->)\s') {
            throw 'Archive links and special files are not supported.'
        }
        $directory = $details[$i][0] -eq 'd'
        $name = $names[$i]
        if ($name.StartsWith('./')) { $name = $name.Substring(2) }
        $name = $name.TrimEnd('/')
        if (($name -eq '' -or $name -eq '.') -and $directory) { continue }
        if ($name -notmatch '^[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)*$') { throw 'Unsafe archive path.' }
        foreach ($part in $name.Split('/')) {
            if ($part -in @('.', '..') -or $part.EndsWith('.') -or $part -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') {
                throw 'Unsafe archive path component.'
            }
        }
        $allowed = $name -ceq 'scripts/kairo.lua' -or
            $name.StartsWith('kairo-modules/system/', [StringComparison]::Ordinal) -or
            $name.StartsWith('kairo-modules/r6.5-system/', [StringComparison]::Ordinal)
        if ($directory -and $name -cin @('scripts', 'kairo-modules', 'kairo-modules/system', 'kairo-modules/r6.5-system')) { $allowed = $true }
        if (-not $allowed -or ($directory -and $name -ceq 'scripts/kairo.lua')) { throw 'Archive contains files outside the KAIRO application.' }
        if (-not $seen.Add($name)) { throw 'Duplicate archive path.' }
    }
}

function Get-KairoBootstrapVersion([string]$Source) {
    $match = [regex]::Match($Source, '(?m)^\s*KAIRO_VERSION\s*=\s*([''"])(?<version>\d+\.\d+\.\d+)\1\s*(?:--[^\r\n]*)?$')
    if ($match.Success) { return $match.Groups['version'].Value }
}

function Assert-KairoVersionFloor([string]$Config, [string]$Incoming, [string]$Minimum) {
    # In-app callers opt in; a deliberate manual rollback does not.
    if (-not $Minimum) { return }
    try {
        if ($Minimum -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+$') { throw 'Invalid running version.' }
        $floor = [version]$Minimum
        $core = Join-Path $Config 'kairo-modules/system/core'
        $bootstrap = Join-Path $core 'bootstrap.lua'
        Assert-KairoPlainPath $core
        Assert-KairoPlainPath $bootstrap
        if ([IO.File]::Exists($bootstrap)) {
            $installed = Get-KairoBootstrapVersion ([IO.File]::ReadAllText($bootstrap, (New-Object Text.UTF8Encoding($false, $true))))
            if (-not $installed) { throw 'Invalid installed version.' }
            if ([version]$installed -gt $floor) { $floor = [version]$installed }
        }
        $next = [version]$Incoming
    } catch { throw '[BUILD_INFO] Cannot compare the running, installed and downloaded versions.' }
    if ($next -lt $floor) { throw '[OLDER_BUILD] The incoming KAIRO version is older than this installation.' }
}


function Get-KairoPayload([string]$Root, [string]$Expected) {
    $canonical = Join-Path $Root 'kairo-modules/system'
    $legacy = Join-Path $Root 'kairo-modules/r6.5-system'
    $hasCanonical = [IO.Directory]::Exists($canonical)
    $hasLegacy = [IO.Directory]::Exists($legacy)
    if ($hasCanonical -eq $hasLegacy) { throw 'The payload must contain exactly one KAIRO module tree.' }
    $moduleRoot = if ($hasCanonical) { $canonical } else { $legacy }
    foreach ($path in @($Root, (Join-Path $Root 'scripts'), (Join-Path $Root 'kairo-modules'), $moduleRoot)) { Assert-KairoPlainPath $path }
    foreach ($file in Get-ChildItem -LiteralPath $moduleRoot -Recurse -Force) { Assert-KairoPlainPath $file.FullName }
    $loaderPath = Join-Path $Root 'scripts/kairo.lua'
    $bootstrapPath = Join-Path $moduleRoot 'core/bootstrap.lua'
    Assert-KairoFile $loaderPath
    Assert-KairoFile $bootstrapPath
    $utf8 = New-Object Text.UTF8Encoding($false, $true)
    $bootstrap = [IO.File]::ReadAllText($bootstrapPath, $utf8)
    $version = Get-KairoBootstrapVersion $bootstrap
    if (-not $version) { throw 'The payload has no valid KAIRO version.' }
    if ([version]$version -lt [version]'0.6.10') { throw 'This updater requires a system-layout release, version 0.6.10 or later.' }
    if ($Expected -and (($Expected -replace '^[vV]', '') -cne $version)) { throw 'Payload version does not match the requested release.' }
    if ($hasLegacy) {
        $marker = Join-Path $moduleRoot '.kairo-system-bridge'
        Assert-KairoFile $marker
        if ([IO.File]::ReadAllText($marker, $utf8).Trim() -cne $version) { throw 'Invalid legacy migration marker.' }
    }
    $loader = [IO.File]::ReadAllText($loaderPath, $utf8)
    $inventory = [regex]::Match($loader, '(?s)\blocal\s+modules\s*=\s*\{(?<items>.*?)\}')
    if (-not $inventory.Success) { throw 'The loader has no module inventory.' }
    $items = [regex]::Replace($inventory.Groups['items'].Value, '(?m)--[^\r\n]*', '')
    $pattern = '(?<quote>[''"])(?<name>[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*)\k<quote>'
    $modules = [regex]::Matches($items, $pattern)
    if ($modules.Count -eq 0 -or [regex]::Replace($items, $pattern, '') -match '[^\s,]') { throw 'Invalid loader module inventory.' }
    foreach ($entry in $modules) { Assert-KairoFile (Join-Path $moduleRoot ($entry.Groups['name'].Value + '.lua')) }
    foreach ($file in @('settings/descriptions_data.lua', 'locales/pt_help.lua', 'assets/kairo-tray.exe', 'assets/kairo-sound.exe', 'assets/apply-update.ps1', 'assets/apply-update.sh')) {
        Assert-KairoFile (Join-Path $moduleRoot $file)
    }
    $window = Join-Path $moduleRoot 'system/window_icon.lua'
    if ([IO.File]::Exists($window) -and [IO.File]::ReadAllText($window, $utf8).Contains('kairo-drag.exe')) {
        Assert-KairoFile (Join-Path $moduleRoot 'assets/kairo-drag.exe')
    }
    foreach ($file in Get-ChildItem -LiteralPath $moduleRoot -Recurse -File -Filter '*.lua') { [void][IO.File]::ReadAllText($file.FullName, $utf8) }
    return @{ Module = $moduleRoot; Loader = $loaderPath; Version = $version }
}

function Enter-KairoUpdate([string]$Path, [ref]$Previous) {
    # Never steal a live legacy lock. Old helpers hold their file open for writing.
    # CreateNew decides the winner even if an older helper races our retry.
    for ($attempt = 0; ; $attempt++) {
        try {
            Assert-KairoPlainPath $Path
            if ([IO.File]::Exists($Path)) {
                $reader = [IO.File]::Open($Path, 'Open', 'Read', 'None')
                try {
                    if ($reader.Length -gt 32) { throw '[LOCK_INVALID] Unrecognized update lock.' }
                    $data = New-Object byte[] $reader.Length
                    $count = $reader.Read($data, 0, $data.Length)
                    $owner = [Text.Encoding]::ASCII.GetString($data, 0, $count)
                    if ($count -ne $data.Length -or $owner -notmatch '^[0-9a-f]{0,32}$') {
                        throw '[LOCK_INVALID] Unrecognized update lock.'
                    }
                    $Previous.Value = $owner
                } finally { $reader.Dispose() }
                [IO.File]::Delete($Path)
            }
            return [IO.FileStream]::new($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite,
                [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
        } catch {
            $code = $_.Exception.GetBaseException().HResult -band 0xffff
            if ($code -notin @(2, 5, 11, 32, 33, 80, 183)) { throw }
            if ($attempt -ge 3) {
                if ($code -eq 5 -and -not [IO.File]::Exists($Path)) { throw }
                throw '[UPDATE_LOCK] Another update is using this installation.'
            }
            Start-Sleep -Milliseconds (100 * ($attempt + 1))
        }
    }
}

function Get-KairoComponentIdentity([string]$Path) {
    if (-not $Path) { return 'absent' }
    Assert-KairoPlainPath $Path
    if ([IO.File]::Exists($Path)) { return ('file:' + (Get-KairoDigest $Path)) }
    if (-not [IO.Directory]::Exists($Path)) { return 'absent' }

    # Fingerprint exact content and relative topology, without following links or logging filenames.
    $root = [IO.Path]::GetFullPath($Path).TrimEnd([char[]]@('\','/')) + [IO.Path]::DirectorySeparatorChar
    $dirs = New-Object 'Collections.Generic.Stack[string]'
    $lines = New-Object 'Collections.Generic.List[string]'
    $dirs.Push($root)
    while ($dirs.Count) {
        foreach ($entry in Get-ChildItem -LiteralPath ($dirs.Pop()) -Force) {
            if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'An update component contains a linked path.' }
            $name = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($entry.FullName.Substring($root.Length)))
            if ($entry.PSIsContainer) {
                $lines.Add('dir:' + $name)
                $dirs.Push($entry.FullName)
            } else {
                $lines.Add('file:' + $name + ':' + (Get-KairoDigest $entry.FullName))
            }
        }
    }
    $lines.Sort([StringComparer]::Ordinal)
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $digest = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($lines -join [char]10))
        return ('tree:' + [BitConverter]::ToString($digest).Replace('-', ''))
    } finally { $sha.Dispose() }
}

function Test-KairoRecoveryIdentity([string]$Name, [object]$Identity, [bool]$Incoming) {
    if ($Identity -isnot [string]) { return $false }
    if ($Name -ceq 'r6.5-system' -and $Incoming) { return ($Identity -ceq 'absent') }
    if ($Identity -ceq 'absent') { return (-not $Incoming) }
    $kind = if ($Name -cin @('system', 'r6.5-system')) { 'tree' } else { 'file' }
    return ($Identity -cmatch ('^' + $kind + ':[0-9A-F]{64}$'))
}

function Write-KairoRecoveryFile([string]$Path, [byte[]]$Bytes) {
    $writer = [IO.File]::Open($Path, 'CreateNew', 'Write', 'None')
    try { $writer.Write($Bytes, 0, $Bytes.Length); $writer.Flush($true) }
    finally { $writer.Dispose() }
}

function Write-KairoRecoveryReceipt([string]$Backup, [string]$Token, [object[]]$Components, [string]$ArchiveCopy = '') {
    $entries = [ordered]@{}
    foreach ($component in $Components) {
        $name = [IO.Path]::GetFileName($component.Backup)
        $old = Get-KairoComponentIdentity $component.Live
        $new = Get-KairoComponentIdentity $component.New
        if (-not (Test-KairoRecoveryIdentity $name $old $false) -or
            -not (Test-KairoRecoveryIdentity $name $new $true)) { throw '[RESTORE_FAILED] Update component has an unexpected file type.' }
        $entries[$name] = [ordered]@{ old = $old; new = $new }
    }
    $receipt = [ordered]@{ schema = 1; transaction = $Token; components = $entries; archive = (Get-KairoComponentIdentity $ArchiveCopy) }
    $scratch = Join-Path $Backup '.generation.tmp'
    $bytes = [Text.Encoding]::UTF8.GetBytes(($receipt | ConvertTo-Json -Depth 5 -Compress))
    Write-KairoRecoveryFile $scratch $bytes
    Move-KairoPath $scratch (Join-Path $Backup 'generation.json')
}

function Read-KairoRecoveryReceipt([string]$Backup, [string]$Token, [object]$Targets) {
    $path = Join-Path $Backup 'generation.json'
    Assert-KairoPlainPath $path
    if (-not [IO.File]::Exists($path)) { throw 'Interrupted legacy update has no generation receipt; preserve the backup and staging files for repair.' }
    try {
        if ((Get-Item -LiteralPath $path).Length -gt 4096) { throw 'Oversized receipt.' }
        $receipt = [IO.File]::ReadAllText($path) | ConvertFrom-Json
        if (@($receipt.PSObject.Properties).Count -ne 4 -or
            ($receipt.schema -isnot [int] -and $receipt.schema -isnot [long]) -or
            $receipt.schema -ne 1 -or $receipt.transaction -isnot [string] -or $receipt.transaction -cne $Token -or
            $receipt.archive -isnot [string] -or $receipt.archive -cnotmatch '^(absent|file:[0-9A-F]{64})$' -or
            @($receipt.components.PSObject.Properties).Count -ne $targets.Count) { throw 'Invalid receipt.' }
        foreach ($name in $targets.Keys) {
            $entry = $receipt.components.PSObject.Properties[$name].Value
            if (@($entry.PSObject.Properties).Count -ne 2 -or
                -not (Test-KairoRecoveryIdentity $name $entry.old $false) -or
                -not (Test-KairoRecoveryIdentity $name $entry.new $true)) { throw 'Invalid fingerprint.' }
        }
    } catch { throw 'Invalid interrupted-update generation receipt; preserve the backup and staging files for repair.' }
    return $receipt
}

function Get-KairoCleanupRoots {
    return @{
        'payload/kairo-modules/system'='system'; 'payload/kairo-modules/r6.5-system'='system'
        'payload/scripts/kairo.lua'='kairo.lua'; 'kairo-runtime.json'='kairo-runtime.json'
        'failed-system'='system'; 'failed-legacy'='r6.5-system'
        'failed-loader'='kairo.lua'; 'failed-runtime'='kairo-runtime.json'
        'update.tar.gz'='archive'
    }
}

function Get-KairoCleanupPath([string]$Base, [string]$Relative) {
    $path = [IO.Path]::GetFullPath($Base)
    Assert-KairoPlainPath $path
    if (-not $Relative) { return $path }
    foreach ($part in $Relative.Split('/')) {
        if ($part -cnotmatch '^[A-Za-z0-9_. -]+$' -or $part -cin @('.', '..') -or
            $part.EndsWith('.') -or $part.EndsWith(' ') -or
            $part -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') {
            throw 'An update cleanup path has an unsupported component.'
        }
        $path = Join-Path $path $part
        Assert-KairoPlainPath $path
    }
    $prefix = [IO.Path]::GetFullPath($Base).TrimEnd([char[]]@('\','/')) + [IO.Path]::DirectorySeparatorChar
    $full = [IO.Path]::GetFullPath($path)
    if (-not $full.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw 'An update cleanup path escaped its scope.' }
    return $full
}

function Get-KairoCleanupTreeItems([string]$Base, [string]$Relative, [bool]$Stage, [object]$Items) {
    if ($Items.Count -gt 10000) { throw 'Too many staged artifacts for automatic cleanup.' }
    $path = Get-KairoCleanupPath $Base $Relative
    if ([IO.File]::Exists($path)) {
        $Items.Add(@{stage=$Stage; path=$Relative; identity=(Get-KairoComponentIdentity $path)})
        return
    }
    if (-not [IO.Directory]::Exists($path)) { return }
    $Items.Add(@{stage=$Stage; path=$Relative; identity='dir'})
    foreach ($entry in Get-ChildItem -LiteralPath $path -Force) {
        Get-KairoCleanupTreeItems $Base ($Relative + '/' + $entry.Name) $Stage $Items
    }
}

function Find-KairoCleanupPlan([string]$Backup) {
    $path = Get-KairoCleanupPath $Backup '.cleanup.json'
    if ([IO.File]::Exists($path)) { return $path }
}

function Get-KairoCleanupTextDigest([string]$Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text))).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Write-KairoCleanupPlan([string]$Config, [string]$Backup, [string]$Token, [object]$Receipt, [string]$Generation) {
    if (Find-KairoCleanupPlan $Backup) { return }
    $stage = Get-KairoCleanupPath $Config ('.kairo-update.' + $Token)
    $items = New-Object 'Collections.Generic.List[object]'
    $roots = Get-KairoCleanupRoots
    foreach ($relative in $roots.Keys) {
        $path = Get-KairoCleanupPath $stage $relative
        $identity = Get-KairoComponentIdentity $path
        if ($identity -ceq 'absent') { continue }
        $name = $roots[$relative]
        $expected = if ($name -ceq 'archive') { $Receipt.archive } else { $Receipt.components.PSObject.Properties[$name].Value.new }
        if ($identity -cne $expected) { throw 'An updater stage artifact differs from its receipt.' }
        Get-KairoCleanupTreeItems $stage $relative $true $items
    }
    foreach ($name in @('system','r6.5-system','kairo.lua','kairo-runtime.json')) {
        $relative = 'interrupted-' + $name
        $path = Get-KairoCleanupPath $Backup $relative
        $identity = Get-KairoComponentIdentity $path
        if ($identity -ceq 'absent') { continue }
        if ($identity -cne $Receipt.components.PSObject.Properties[$name].Value.new) { throw 'A quarantined artifact differs from its receipt.' }
        Get-KairoCleanupTreeItems $Backup $relative $false $items
    }
    foreach ($name in @('payload/kairo-modules','payload/scripts','payload','')) {
        $path = Get-KairoCleanupPath $stage $name
        if ([IO.Directory]::Exists($path)) { $items.Add(@{stage=$true; path=$name; identity='dir'}) }
    }
    if (-not $items.Count) { return }
    if ($items.Count -gt 10000) { throw 'Too many staged artifacts for automatic cleanup.' }
    $json = @{schema=1; token=$Token; generation=$Generation; items=@($items.ToArray())} | ConvertTo-Json -Depth 5 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes((Get-KairoCleanupTextDigest $json) + [char]10 + $json)
    if ($bytes.Length -gt 4000000) { throw 'Cleanup plan is too large.' }
    $scratch = Get-KairoCleanupPath $Backup ('.ctp-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        Write-KairoRecoveryFile $scratch $bytes
        $plan = Get-KairoCleanupPath $Backup '.cleanup.json'
        Move-KairoPath $scratch $plan
    } finally {
        if ([IO.File]::Exists($scratch)) { try { [IO.File]::Delete($scratch) } catch { } }
    }
}

function Assert-KairoCleanupGeneration([string]$Config, [object]$Receipt, [string]$generation) {
    $targets = [ordered]@{system='kairo-modules/system'; 'r6.5-system'='kairo-modules/r6.5-system';
        'kairo.lua'='scripts/kairo.lua'; 'kairo-runtime.json'='kairo-runtime.json'}
    foreach ($name in $targets.Keys) {
        $path = Get-KairoCleanupPath $Config $targets[$name]
        $identity = $Receipt.components.PSObject.Properties[$name].Value.PSObject.Properties[$generation].Value
        if ((Get-KairoComponentIdentity $path) -cne $identity) { throw 'Live update generation changed; cleanup was left untouched.' }
    }
}

function Resume-KairoCleanup([string]$Config, [string]$Backup, [string]$Token, [object]$Receipt) {
    $todo = Get-KairoCleanupPath $Backup '.cleanup.todo'
    if (-not [IO.File]::Exists($todo)) { return }
    if ((Get-Item -LiteralPath $todo -Force).Length -gt 3) { throw 'Invalid update cleanup marker.' }
    $generation = [IO.File]::ReadAllText($todo)
    if ($generation -cnotin @('old','new')) { throw 'Invalid update cleanup marker.' }
    Assert-KairoCleanupGeneration $Config $Receipt $generation
    Write-KairoCleanupPlan $Config $Backup $Token $Receipt $generation
    $plan = Find-KairoCleanupPlan $Backup
    if (-not $plan) { [IO.File]::Delete($todo); return }
    if ((Get-Item -LiteralPath $plan -Force).Length -gt 4000000) { throw 'Cleanup plan is too large.' }
    $frame = [IO.File]::ReadAllText($plan)
    if ($frame.Length -lt 66 -or $frame[64] -cne [char]10) { throw 'Invalid update cleanup plan.' }
    $json = $frame.Substring(65)
    if ((Get-KairoCleanupTextDigest $json) -cne $frame.Substring(0, 64)) { throw 'Cleanup plan contents changed.' }
    $data = $json | ConvertFrom-Json
    if (@($data.PSObject.Properties).Count -ne 4 -or $data.schema -ne 1 -or $data.token -cne $Token -or
        $data.generation -cne $generation -or $data.items -isnot [array] -or $data.items.Count -gt 10000) {
        throw 'Invalid update cleanup plan.'
    }
    $stage = Get-KairoCleanupPath $Config ('.kairo-update.' + $Token)
    $roots = Get-KairoCleanupRoots
    $seen = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    $verified = @()
    foreach ($item in $data.items) {
        if (@($item.PSObject.Properties).Count -ne 3 -or $item.stage -isnot [bool] -or $item.path -isnot [string] -or
            $item.identity -isnot [string] -or $item.identity -cnotmatch '^(dir|file:[0-9A-F]{64})$') {
            throw 'Invalid update cleanup item.'
        }
        $name = $item.path
        $allowed = $false
        if ($item.stage) {
            $base = $stage
            if ($name -cin @('', 'payload','payload/scripts','payload/kairo-modules')) { $allowed = $item.identity -ceq 'dir' }
            foreach ($root in $roots.Keys) {
                if ($name -ceq $root -or
                    ($roots[$root] -cin @('system','r6.5-system') -and $name.StartsWith($root+'/', [StringComparison]::Ordinal))) { $allowed = $true }
            }
        } else {
            $base = $Backup
            $allowed = $name -cmatch '^interrupted-(?:(?:system|r6\.5-system)(?:/.+)?|kairo\.lua|kairo-runtime\.json)$'
        }
        if (-not $allowed -or -not $seen.Add(([string]$item.stage) + ':' + $name)) { throw 'Unrecognized update cleanup item.' }
        $path = Get-KairoCleanupPath $base $name
        if ([IO.Directory]::Exists($path)) { if ($item.identity -cne 'dir') { throw 'Staged cleanup item changed type.' } }
        elseif ([IO.File]::Exists($path) -and (Get-KairoComponentIdentity $path) -cne $item.identity) { throw 'A staged cleanup item changed bytes.' }
        $verified += @{base=$base; name=$name; identity=$item.identity}
    }

    # File fingerprint checks and non-recursive directory removal allow a retry to skip
    # already removed entries; anything unknown keeps its directory nonempty.
    $ordered = @($verified | Sort-Object -Property @{Expression={($_.name.Split('/').Length)};Descending=$true}, @{Expression={($_.name.Length)};Descending=$true})
    foreach ($item in $ordered) {
        $path = Get-KairoCleanupPath $item.base $item.name
        if ($item.identity -ceq 'dir') {
            if ([IO.Directory]::Exists($path)) { [IO.Directory]::Delete($path, $false) }
        } elseif ([IO.File]::Exists($path)) {
            if ((Get-KairoComponentIdentity $path) -cne $item.identity) { throw 'A staged cleanup item changed bytes.' }
            [IO.File]::Delete($path)
        }
    }
    [IO.File]::Delete($plan)
    [IO.File]::Delete($todo)
}

function Complete-KairoRecovery([string]$Config, [string]$Backup, [string]$Token, [object]$Receipt, [string]$Generation) {
    $todo = Get-KairoCleanupPath $Backup '.cleanup.todo'
    if (-not [IO.File]::Exists($todo)) { Write-KairoRecoveryFile $todo ([Text.Encoding]::ASCII.GetBytes($Generation)) }
    [IO.File]::Delete((Join-Path $Backup '.pending'))
    try { Resume-KairoCleanup $Config $Backup $Token $Receipt }
    catch { Write-Verbose 'KAIRO will retry verified staging cleanup on a later update.' }
}

function Repair-KairoUpdate([string]$Config, [string]$Previous) {
    $root = Join-Path $Config 'kairo-update-backups'
    if (-not [IO.Directory]::Exists($root)) { return }
    $pending = @()
    $cleanup = $null
    foreach ($dir in [IO.Directory]::EnumerateDirectories($root, 'update-*')) {
        if ([IO.Path]::GetFileName($dir) -notmatch '^update-\d+\.\d+\.\d+-([a-f0-9]{32})$') { continue }
        $id = $Matches[1]
        $marker = Join-Path $dir '.pending'
        if ([IO.File]::Exists($marker) -or ($id -ceq $Previous -and
            [IO.Directory]::Exists((Join-Path $Config ('.kairo-update.' + $id))))) {
            Assert-KairoPlainPath $dir
            Assert-KairoPlainPath $marker
            $pending += @{ directory = $dir; token = $id }
        } elseif (-not $cleanup -and [IO.File]::Exists((Join-Path $dir '.cleanup.todo'))) {
            $cleanup = @{ directory = $dir; token = $id }
        }
    }
    if ($pending.Count -gt 1) { throw 'Multiple interrupted backups need inspection.' }
    if (-not $pending.Count) {
        if ($cleanup) {
            try {
                Assert-KairoPlainPath $cleanup.directory
                $targets = [ordered]@{system='kairo-modules/system'; 'r6.5-system'='kairo-modules/r6.5-system';
                    'kairo.lua'='scripts/kairo.lua'; 'kairo-runtime.json'='kairo-runtime.json'}
                $receipt = Read-KairoRecoveryReceipt $cleanup.directory $cleanup.token $targets
                Resume-KairoCleanup $Config $cleanup.directory $cleanup.token $receipt
            } catch { Write-Verbose 'KAIRO kept deferred cleanup that could not be verified.' }
        }
        return
    }
    $dir = $pending[0].directory
    $marker = Join-Path $dir '.pending'
    # Keep an unresolved backup visible across retries, even if only the previous lock found it.
    if (-not [IO.File]::Exists($marker)) { Write-KairoRecoveryFile $marker ([Text.Encoding]::ASCII.GetBytes('rollback')) }

    $targets = [ordered]@{system='kairo-modules/system'; 'r6.5-system'='kairo-modules/r6.5-system';
        'kairo.lua'='scripts/kairo.lua'; 'kairo-runtime.json'='kairo-runtime.json'}
    $receipt = Read-KairoRecoveryReceipt $dir $pending[0].token $targets

    $states = @()
    $allOld = $true
    $allNew = $true
    foreach ($name in $targets.Keys) {
        $entry = $receipt.components.PSObject.Properties[$name].Value
        $live = Join-Path $Config $targets[$name]
        $current = Get-KairoComponentIdentity $live
        $states += @{ name=$name; path=$live; current=$current; old=$entry.old; new=$entry.new }
        $allOld = $allOld -and $current -ceq $entry.old
        $allNew = $allNew -and $current -ceq $entry.new
    }
    if ($allOld -or $allNew) {
        $generation = if ($allNew) { 'new' } else { 'old' }
        Complete-KairoRecovery $Config $dir $pending[0].token $receipt $generation
        return
    }

    # Verify every move up front. In particular, never overwrite later edits or assume
    # a missing backup means the component used to be absent.
    $uncertain = 'Interrupted update differs from both recorded generations; preserve the backup and staging files for repair.'
    $stage = Join-Path $Config ('.kairo-update.' + $pending[0].token)
    Assert-KairoPlainPath $stage
    if (-not [IO.Directory]::Exists($stage)) { throw $uncertain }
    foreach ($parent in @('payload','payload/scripts','payload/kairo-modules')) {
        Assert-KairoPlainPath (Join-Path $stage $parent)
    }
    $sources = @{
        system=@('payload/kairo-modules/system','payload/kairo-modules/r6.5-system')
        'r6.5-system'=@()
        'kairo.lua'=@('payload/scripts/kairo.lua')
        'kairo-runtime.json'=@('kairo-runtime.json')
    }
    $failed = @{system='system'; 'r6.5-system'='legacy'; 'kairo.lua'='loader'; 'kairo-runtime.json'='runtime'}
    $progress = $false
    foreach ($state in $states) {
        $staged = 0
        foreach ($relative in $sources[$state.name]) {
            $identity = Get-KairoComponentIdentity (Join-Path $stage $relative)
            if ($identity -ceq 'absent') { continue }
            if ($identity -cne $state.new -or ($state.current -ceq $state.new -and $state.current -cne $state.old)) { throw $uncertain }
            $staged++
        }
        if ($staged -gt 1) { throw $uncertain }
        $progress = $progress -or $staged -eq 1
        foreach ($quarantine in @((Join-Path $stage ('failed-' + $failed[$state.name])),
                                  (Join-Path $dir ('interrupted-' + $state.name)))) {
            $identity = Get-KairoComponentIdentity $quarantine
            if ($identity -ceq 'absent') { continue }
            if ($identity -cne $state.new) { throw $uncertain }
            $progress = $true
        }
    }
    if (-not $progress) { throw $uncertain }
    foreach ($state in $states) {
        if ($state.current -ceq $state.old) { continue }
        if ($state.current -cne 'absent' -and $state.current -cne $state.new) { throw $uncertain }
        $state.saved = Join-Path $dir $state.name
        $state.quarantine = Join-Path $dir ('interrupted-' + $state.name)
        if ($state.old -cne 'absent' -and (Get-KairoComponentIdentity $state.saved) -cne $state.old) { throw $uncertain }
        if ($state.current -cne 'absent' -and (Test-Path -LiteralPath $state.quarantine)) { throw $uncertain }
    }
    foreach ($state in $states) {
        if ($state.current -ceq $state.old) { continue }
        if ($state.current -cne 'absent') { Move-KairoPath $state.path $state.quarantine }
        if ($state.old -cne 'absent') { Move-KairoPath $state.saved $state.path }
    }
    foreach ($state in $states) {
        if ((Get-KairoComponentIdentity $state.path) -cne $state.old) { throw $uncertain }
    }
    Complete-KairoRecovery $Config $dir $pending[0].token $receipt 'old'
    [Console]::Out.WriteLine('KAIRO restored an interrupted update.')
}

function Invoke-KairoUpdate([string]$Payload, [string]$TarArchive, [string]$Config, [string]$Expected, [bool]$Closed, [string]$Minimum = '') {
    $config = [IO.Path]::GetFullPath($Config)
    if (-not [IO.Directory]::Exists($config)) { throw 'The mpv configuration directory does not exist. Supply its actual path with -ConfigDir.' }
    if ($Closed) { Assert-KairoClosed }
    foreach ($relative in @('', 'scripts', 'scripts/kairo.lua', 'kairo-modules', 'kairo-modules/system', 'kairo-modules/r6.5-system', 'kairo-update-backups', 'kairo-runtime.json')) {
        Assert-KairoPlainPath (Join-Path $config $relative)
    }
    $token = [Guid]::NewGuid().ToString('N')
    $lock = $null
    $stage = $null
    $pending = $null
    $keepStage = $false
    $components = @()
    $receiptReady = $false
    $archiveCopy = ''
    $backup = $null
    try {
        $lockPath = Join-Path $config '.kairo-update.lock'
        $previous = ''
        $lock = Enter-KairoUpdate $lockPath ([ref]$previous)
        try { Repair-KairoUpdate $config $previous }
        catch { throw ('[RESTORE_FAILED] ' + $_.Exception.Message) }
        if ($Closed -and -not [IO.File]::Exists((Join-Path $config 'scripts/kairo.lua'))) { throw 'No existing KAIRO loader was found at this config path; this PC package is an update, not a full first installation.' }
        $bytes = [Text.Encoding]::ASCII.GetBytes($token)
        $lock.Write($bytes, 0, $bytes.Length); $lock.Flush()
        $stage = Join-Path $config ('.kairo-update.' + $token)
        $stagedPayload = Join-Path $stage 'payload'
        [void][IO.Directory]::CreateDirectory($stagedPayload)
        if ($TarArchive) {
            Assert-KairoFile $TarArchive
            $archiveCopy = Join-Path $stage 'update.tar.gz'
            [IO.File]::Copy([IO.Path]::GetFullPath($TarArchive), $archiveCopy, $false)
            # Windows tar accepts these native paths even when an MSYS tar is earlier on PATH.
            $tar = if ([Environment]::SystemDirectory) { Join-Path ([Environment]::SystemDirectory) 'tar.exe' }
            if (-not [IO.File]::Exists($tar)) {
                $tar = (Get-Command 'tar' -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
            }
            # Some Windows tar builds cannot open non-ASCII paths passed on the command line.
            Push-Location -LiteralPath $stage
            try {
                Assert-KairoArchive $tar 'update.tar.gz'
                [void](Invoke-KairoTar $tar @('-xf', 'update.tar.gz', '-C', 'payload', '--no-same-owner', '--no-same-permissions'))
            } finally { Pop-Location }
        } else {
            $incoming = Get-KairoPayload ([IO.Path]::GetFullPath($Payload)) $Expected
            [void][IO.Directory]::CreateDirectory((Join-Path $stagedPayload 'scripts'))
            [void][IO.Directory]::CreateDirectory((Join-Path $stagedPayload 'kairo-modules'))
            [IO.File]::Copy($incoming.Loader, (Join-Path $stagedPayload 'scripts/kairo.lua'), $false)
            Copy-Item -LiteralPath $incoming.Module -Destination (Join-Path $stagedPayload 'kairo-modules/system') -Recurse -Force
        }
        $incoming = Get-KairoPayload $stagedPayload $Expected
        Assert-KairoVersionFloor $config $incoming.Version $Minimum
        # Compare the staged package under the update lock, before any replacements.
        $currentInfo = Join-Path $config 'kairo-modules/system/build-info.json'
        $nextInfo = Join-Path $incoming.Module 'build-info.json'
        if ([IO.File]::Exists($currentInfo) -and [IO.File]::Exists($nextInfo)) {
            $oldEpoch = [long]0; $newEpoch = [long]0; $oldVer = ''; $newVer = ''
            try {
                $oldBuild = [IO.File]::ReadAllText($currentInfo) | ConvertFrom-Json
                $newBuild = [IO.File]::ReadAllText($nextInfo) | ConvertFrom-Json
                if ($oldBuild -and $oldBuild.PSObject.Properties['version']) { $oldVer = [string]$oldBuild.version }
                if ($newBuild -and $newBuild.PSObject.Properties['version']) { $newVer = [string]$newBuild.version }
                if ($oldBuild -and $oldBuild.PSObject.Properties['source_epoch']) { $oldEpoch = [long]$oldBuild.source_epoch }
                if ($newBuild -and $newBuild.PSObject.Properties['source_epoch']) { $newEpoch = [long]$newBuild.source_epoch }
            } catch { throw '[BUILD_INFO] Cannot compare the installed and downloaded builds.' }
            if ($oldVer -eq $incoming.Version -and $newVer -eq $incoming.Version -and
                $newEpoch -gt 0 -and $oldEpoch -gt 0 -and $newEpoch -lt $oldEpoch) {
                throw '[OLDER_BUILD] The installed build is newer than this patch.'
            }
        }
        $marker = Join-Path $incoming.Module '.kairo-system-bridge'
        if ([IO.File]::Exists($marker)) { [IO.File]::Delete($marker) }
        if ($Closed) { Assert-KairoClosed }
        $backup = Join-Path (Join-Path $config 'kairo-update-backups') ('update-' + $incoming.Version + '-' + $token)
        [void][IO.Directory]::CreateDirectory($backup)
        [void][IO.Directory]::CreateDirectory((Join-Path $config 'scripts'))
        [void][IO.Directory]::CreateDirectory((Join-Path $config 'kairo-modules'))
        $runtimePath = Join-Path $config 'kairo-runtime.json'
        $runtime = if ([IO.File]::Exists($runtimePath)) { try { ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($runtimePath)) } catch { throw '[BAD_RUNTIME] Cannot read kairo-runtime.json.' } } else { [pscustomobject]@{ variant = 'ui' } }
        if ($null -eq $runtime -or $runtime -is [Array] -or $runtime -is [string] -or $runtime -is [ValueType]) { throw '[BAD_RUNTIME] Existing kairo-runtime.json is not an object; it was left unchanged.' }
        $runtime | Add-Member -NotePropertyName 'version' -NotePropertyValue $incoming.Version -Force
        $runtimeStage = Join-Path $stage 'kairo-runtime.json'
        [IO.File]::WriteAllText($runtimeStage, ($runtime | ConvertTo-Json -Depth 32), (New-Object Text.UTF8Encoding($false)))
        $components = @(
            @{ Name = 'system'; Live = (Join-Path $config 'kairo-modules/system'); Backup = (Join-Path $backup 'system'); New = $incoming.Module; Backed = $false; Installed = $false },
            @{ Name = 'legacy'; Live = (Join-Path $config 'kairo-modules/r6.5-system'); Backup = (Join-Path $backup 'r6.5-system'); New = ''; Backed = $false; Installed = $false },
            @{ Name = 'loader'; Live = (Join-Path $config 'scripts/kairo.lua'); Backup = (Join-Path $backup 'kairo.lua'); New = $incoming.Loader; Backed = $false; Installed = $false },
            @{ Name = 'runtime'; Live = $runtimePath; Backup = (Join-Path $backup 'kairo-runtime.json'); New = $runtimeStage; Backed = $false; Installed = $false }
        )
        Write-KairoRecoveryReceipt $backup $token $components $archiveCopy
        $receiptReady = $true
        # Publish a durable intent before the first change to live files.
        $pending = Join-Path $backup '.pending'
        Write-KairoRecoveryFile $pending ([Text.Encoding]::ASCII.GetBytes('rollback'))
        foreach ($component in $components) {
            if (Test-Path -LiteralPath $component.Live) {
                Move-KairoPath $component.Live $component.Backup
                $component.Backed = $true
            }
        }
        foreach ($component in $components) {
            if ($component.New) {
                Move-KairoPath $component.New $component.Live
                $component.Installed = $true
            }
        }
        $targets = [ordered]@{system='kairo-modules/system'; 'r6.5-system'='kairo-modules/r6.5-system';
            'kairo.lua'='scripts/kairo.lua'; 'kairo-runtime.json'='kairo-runtime.json'}
        $receipt = Read-KairoRecoveryReceipt $backup $token $targets
        Assert-KairoCleanupGeneration $config $receipt 'new'
        # The verified product files are committed. Failed housekeeping must not undo them.
        try { Complete-KairoRecovery $config $backup $token $receipt 'new' }
        catch { Write-Verbose 'KAIRO kept the transaction marker for verified recovery on the next update.' }
        $pending = $null
        try { Optimize-KairoInstall $config '' } catch { Write-Verbose $_.Exception.Message }
        [Console]::Out.WriteLine('KAIRO ' + $incoming.Version + ' installed in ' + $config + '. Previous application files: ' + $backup)
    } catch {
        $failure = $_.Exception.Message
        $code = $_.Exception.GetBaseException().HResult -band 0xffff
        if ($code -in @(39, 112)) { $failure = '[DISK_FULL] ' + $failure }
        elseif ($code -eq 5) { $failure = '[ACCESS_DENIED] ' + $failure }
        $restoreFailures = New-Object 'Collections.Generic.List[string]'
        foreach ($component in $components) {
            try {
                if ($component.Installed) { Move-KairoPath $component.Live (Join-Path $stage ('failed-' + $component.Name)) }
                if ($component.Backed) { Move-KairoPath $component.Backup $component.Live }
            } catch { [void]$restoreFailures.Add($component.Name) }
        }
        if ($restoreFailures.Count) {
            $keepStage = $true
            throw ('[RESTORE_FAILED] ' + $failure + ' Restoration was blocked for ' + ($restoreFailures -join ', ') + '; preserve the backup and staging directory: ' + $backup + '; ' + $stage)
        }
        if ($receiptReady -and $pending) {
            try {
                $targets = [ordered]@{system='kairo-modules/system'; 'r6.5-system'='kairo-modules/r6.5-system';
                    'kairo.lua'='scripts/kairo.lua'; 'kairo-runtime.json'='kairo-runtime.json'}
                $receipt = Read-KairoRecoveryReceipt $backup $token $targets
                Assert-KairoCleanupGeneration $config $receipt 'old'
                Complete-KairoRecovery $config $backup $token $receipt 'old'
            } catch { Write-Verbose 'KAIRO preserved staging and rollback evidence.' }
        }
        throw $failure
    } finally {
        # Before any durable receipt, only this process's untouched, newly made staging can exist.
        if ($stage -and -not $receiptReady -and -not $keepStage -and [IO.Directory]::Exists($stage)) {
            try {
                if ((Get-KairoComponentIdentity $stage) -like 'tree:*') { Remove-Item -LiteralPath $stage -Recurse -Force }
            } catch { }
        }
        if ($lock) { $lock.Dispose() }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($Optimize) { Optimize-KairoInstall $ConfigDir $BundledBin; exit 0 }
    try { Invoke-KairoUpdate $PayloadRoot $Archive $ConfigDir $ExpectedVersion ([bool]$RequireClosed) $MinimumVersion; exit 0 }
    catch { [Console]::Error.WriteLine('KAIRO update failed: ' + $_.Exception.Message); exit 1 }
}
