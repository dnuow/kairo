# Apply KAIRO code from a PC payload or an application patch. Windows PowerShell 5.1.
[CmdletBinding(DefaultParameterSetName = 'Payload')]
param(
    [Parameter(Mandatory = $true, ParameterSetName = 'Payload')][string]$PayloadRoot,
    [Parameter(Mandatory = $true, ParameterSetName = 'Archive')][string]$Archive,
    [Parameter(Mandatory = $true)][string]$ConfigDir,
    [string]$ExpectedVersion = '',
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
    $sizes = @(103612416,80913984,26277888,40894464)
    for ($i=0; $i -lt $files.Count; $i++) {
        Assert-KairoPlainPath $files[$i]
        if (-not [IO.File]::Exists($files[$i]) -or (Get-Item -LiteralPath $files[$i]).Length -ne $sizes[$i]) { return }
    }
    $manifest = Join-Path $assets 'retired-icons.sha256'
    Assert-KairoPlainPath $manifest
    if (-not [IO.File]::Exists($manifest)) { return }
    if ((Get-KairoDigest $manifest) -ne '8eb0918c2cc765af28bc66507abcfaa2c8a6aa422e13b682e213d8e37e24d803' -or
        (Get-KairoDigest $files[3]) -ne '727dfe2daf56728547a5dd99d8e1f47d6358b17153b99477255a6b10701b3753') { return }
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
    $running = @(Get-Process -Name 'mpv', 'kairo-tray', 'kairo-sound' -ErrorAction SilentlyContinue)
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
    $match = [regex]::Match($bootstrap, '(?m)^\s*KAIRO_VERSION\s*=\s*([''"])(?<version>\d+\.\d+\.\d+)\1\s*(?:--[^\r\n]*)?$')
    if (-not $match.Success) { throw 'The payload has no valid KAIRO version.' }
    $version = $match.Groups['version'].Value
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

function Repair-KairoUpdate([string]$Config, [string]$Previous) {
    $root = Join-Path $Config 'kairo-update-backups'
    if (-not [IO.Directory]::Exists($root)) { return }
    $pending = @()
    foreach ($dir in [IO.Directory]::EnumerateDirectories($root, 'update-*')) {
        if ([IO.Path]::GetFileName($dir) -notmatch '^update-\d+\.\d+\.\d+-([a-f0-9]{32})$') { continue }
        $id = $Matches[1]
        $marker = Join-Path $dir '.pending'
        if ([IO.File]::Exists($marker) -or ($id -ceq $Previous -and
            [IO.Directory]::Exists((Join-Path $Config ('.kairo-update.' + $id))))) {
            Assert-KairoPlainPath $dir
            Assert-KairoPlainPath $marker
            $pending += $dir
        }
    }
    if ($pending.Count -gt 1) { throw '[RESTORE_FAILED] Multiple interrupted backups need inspection.' }
    if (-not $pending.Count) { return }
    $dir = $pending[0]
    $marker = Join-Path $dir '.pending'
    $targets = [ordered]@{system='kairo-modules/system'; 'r6.5-system'='kairo-modules/r6.5-system';
        'kairo.lua'='scripts/kairo.lua'; 'kairo-runtime.json'='kairo-runtime.json'}
    # A complete replacement may have finished just before the process exited.
    # Never roll back a subsequent complete installation over a leftover marker.
    if (-not ([IO.File]::Exists((Join-Path $Config 'scripts/kairo.lua')) -and
              [IO.File]::Exists((Join-Path $Config 'kairo-modules/system/core/bootstrap.lua')) -and
              [IO.File]::Exists((Join-Path $Config 'kairo-runtime.json')))) {
        if (-not [IO.File]::Exists($marker)) { [IO.File]::WriteAllText($marker, 'rollback') }
        foreach ($name in $targets.Keys) {
            $saved = Join-Path $dir $name
            if (-not (Test-Path -LiteralPath $saved)) { continue }
            Assert-KairoPlainPath $saved
            $live = Join-Path $Config $targets[$name]
            if (Test-Path -LiteralPath $live) {
                Move-KairoPath $live (Join-Path $dir ('interrupted-' + $name))
            }
            Move-KairoPath $saved $live
        }
        [Console]::Out.WriteLine('KAIRO restored an interrupted update.')
    }
    [IO.File]::Delete($marker)
}

function Invoke-KairoUpdate([string]$Payload, [string]$TarArchive, [string]$Config, [string]$Expected, [bool]$Closed) {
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
        # Compare the staged package under the update lock, before any replacements.
        $currentInfo = Join-Path $config 'kairo-modules/system/build-info.json'
        $nextInfo = Join-Path $incoming.Module 'build-info.json'
        if ([IO.File]::Exists($currentInfo) -and [IO.File]::Exists($nextInfo)) {
            try {
                $oldBuild = [IO.File]::ReadAllText($currentInfo) | ConvertFrom-Json
                $newBuild = [IO.File]::ReadAllText($nextInfo) | ConvertFrom-Json
            } catch { throw '[BUILD_INFO] Cannot compare the installed and downloaded builds.' }
            if ($oldBuild.version -eq $incoming.Version -and $newBuild.version -eq $incoming.Version -and
                [long]$newBuild.source_epoch -gt 0 -and [long]$newBuild.source_epoch -lt [long]$oldBuild.source_epoch) {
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
        # Publish a durable intent before the first change to live files.
        $pending = Join-Path $backup '.pending'
        [IO.File]::WriteAllText($pending, 'rollback')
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
        [IO.File]::Delete($pending)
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
        throw $failure
    } finally {
        if ($stage -and -not $keepStage -and [IO.Directory]::Exists($stage)) {
            try { Remove-Item -LiteralPath $stage -Recurse -Force } catch { }
        }
        if ($pending -and -not $keepStage) {
            try { [IO.File]::Delete($pending) } catch { }
        }
        if ($lock) { $lock.Dispose() }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    if ($Optimize) { Optimize-KairoInstall $ConfigDir $BundledBin; exit 0 }
    try { Invoke-KairoUpdate $PayloadRoot $Archive $ConfigDir $ExpectedVersion ([bool]$RequireClosed); exit 0 }
    catch { [Console]::Error.WriteLine('KAIRO update failed: ' + $_.Exception.Message); exit 1 }
}
