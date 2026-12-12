# Inventory only KAIRO-owned executables. No uploads or certificate import.
[CmdletBinding()]
param(
    [string] $Assets = (Join-Path $PSScriptRoot '../kairo-modules/system/assets'),
    [string] $Packages,
    [switch] $RequireTrusted
)

$ErrorActionPreference = 'Stop'
$files = foreach ($name in 'kairo-jams-peer.exe','kairo-tray.exe','kairo-sound.exe') {
    Join-Path $Assets $name
}
if ($Packages) {
    foreach ($name in 'KAIRO-Setup.exe','KAIRO-Setup-Lite.exe','KAIRO-Setup-UI-Only.exe') {
        $files += Join-Path $Packages $name
    }
}
$report = foreach ($path in $files) {
    $item = Get-Item -LiteralPath $path
    $signature = Get-AuthenticodeSignature -LiteralPath $item.FullName
    [pscustomobject]@{
        Component = $item.Name
        Version = $item.VersionInfo.ProductVersion
        Status = [string] $signature.Status
        Publisher = $signature.SignerCertificate.Subject
        Timestamped = $null -ne $signature.TimeStamperCertificate
        SHA256 = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash
    }
}
$report
if ($RequireTrusted -and ($report | Where-Object { $_.Status -ne 'Valid' -or -not $_.Timestamped })) {
    throw 'Expected valid, timestamped Windows signatures on all selected files.'
}
