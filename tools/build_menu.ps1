# Run from a Visual Studio x64 Native Tools prompt with the Windows SDK.
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'kairo_menu.cpp'
$output = Join-Path $PSScriptRoot '../kairo-modules/system/assets/kairo-menu.dll'
if ($env:VSCMD_ARG_TGT_ARCH -ne 'x64') { throw 'Use the x64 Native Tools prompt.' }
$work = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ([guid]::NewGuid().ToString()))
Push-Location $work.FullName
try {
    cl.exe /nologo /std:c++17 /O2 /MT /LD /EHsc /W4 $source /link "/out:$output" /implib:kairo-menu.lib dcomp.lib d2d1.lib d3d11.lib user32.lib
    if ($LASTEXITCODE) { throw 'Menu renderer compilation failed.' }
} finally {
    Pop-Location
    foreach ($item in 'kairo_menu.obj','kairo-menu.lib','kairo-menu.exp') {
        $file = Join-Path $work.FullName $item
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    }
    [System.IO.Directory]::Delete($work.FullName)
}
