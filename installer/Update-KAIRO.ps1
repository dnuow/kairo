# Extract the complete PC update ZIP, close mpv/KAIRO, then run this script.
[CmdletBinding()]
param([string]$ConfigDir = (Join-Path $env:APPDATA 'mpv'))
$ErrorActionPreference = 'Stop'
$helper = Join-Path $PSScriptRoot 'kairo-modules/system/assets/apply-update.ps1'
$versionPath = Join-Path $PSScriptRoot 'VERSION'
if (-not (Test-Path -LiteralPath $helper -PathType Leaf) -or -not (Test-Path -LiteralPath $versionPath -PathType Leaf)) {
    throw 'Extract the complete KAIRO PC update ZIP first, then run its top-level Update-KAIRO.ps1.'
}
$version = [IO.File]::ReadAllText($versionPath).Trim()
& $helper -PayloadRoot $PSScriptRoot -ConfigDir $ConfigDir -ExpectedVersion $version -RequireClosed
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
