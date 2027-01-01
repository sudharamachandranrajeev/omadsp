# Native-only checks. Run build.ps1 first to populate and verify SDK headers.
[CmdletBinding()]
param([string]$Tools=$env:OMADSP_LLVM_BIN)
$ErrorActionPreference='Stop'
$Tools=& "$PSScriptRoot\resolve-tools.ps1" -Tools $Tools
$out=Join-Path (Split-Path $PSScriptRoot -Parent) 'target\w3'
[void][IO.Directory]::CreateDirectory($out)
$oldTemp=$env:TEMP
$oldTmp=$env:TMP
Push-Location $PSScriptRoot
try {
    $env:TEMP=$out
    $env:TMP=$out
    $flags=@('-std=c++20','-fms-extensions','-isystem',"$out\..\w1\sdk",'-Wall','-Wextra','-Werror',
             '-O2','-fno-exceptions','-fno-rtti','-static','-Wl,--no-insert-timestamp','-Wl,--strip-all',
             '-Wl,--dynamicbase','-Wl,--nxcompat','-Wl,--high-entropy-va')
    $dll="$out\OmaDSP-EFX.dll"
    # The default MinGW import routes memcpy through a private CRT contract.
    # Select only the copy routine approved by the WDK x64 UniversalDDIs.
    & "$Tools\llvm-dlltool.exe" -m i386:x86-64 -d driver/copy.def -l "$out\copy.lib"
    if ($LASTEXITCODE) { throw 'EFX import library generation failed' }
    & "$Tools\clang++.exe" @flags -nostdlib++ -shared -DOMADSP_EFX apo.cpp efx.def -lole32 -luuid "$out\copy.lib" -o $dll
    if ($LASTEXITCODE) { throw 'EFX compile failed' }
    $imports=& "$Tools\llvm-readobj.exe" --coff-imports $dll
    if ($LASTEXITCODE -or ($imports -match 'api-ms-win-crt-private-')) { throw 'Private CRT import in EFX' }
    $exports=& "$Tools\llvm-readobj.exe" --coff-exports $dll
    if ($LASTEXITCODE -or (($exports -match '^\s+Name:' | ForEach-Object { $_.Trim() }) -join ',') -ne
        'Name: DllCanUnloadNow,Name: DllGetClassObject') { throw 'Unexpected EFX exports' }
    & "$Tools\clang++.exe" @flags -municode control.cpp -lole32 -luuid -o "$out\OmaDSP-Control.exe"
    if ($LASTEXITCODE) { throw 'Controller compile failed' }
    foreach ($test in 'efx_test','control_test') {
        & "$Tools\clang++.exe" @flags "$test.cpp" -lole32 -luuid -o "$out\$test.exe"
        if ($LASTEXITCODE) { throw "$test compile failed" }
        & "$out\$test.exe"
        if ($LASTEXITCODE) { throw "$test failed" }
    }
    Get-FileHash -Algorithm SHA256 -LiteralPath $dll,"$out\OmaDSP-Control.exe"
} finally {
    Pop-Location
    $env:TEMP=$oldTemp
    $env:TMP=$oldTmp
}
