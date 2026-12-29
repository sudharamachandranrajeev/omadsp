# Run after prepare-w2.sh and W1 header preparation.
[CmdletBinding()]
param([string]$Tools=$env:OMADSP_LLVM_BIN, [switch]$Efx)
$ErrorActionPreference='Stop'
$Tools = & "$PSScriptRoot\resolve-tools.ps1" -Tools $Tools
$o=Join-Path (Split-Path $PSScriptRoot -Parent) 'target\w2'
if ($Efx) {
    $o=Join-Path (Split-Path $PSScriptRoot -Parent) 'target\w3'
    if (!(Test-Path "$o\app.dill")) { throw 'Run prepare-w2.sh --efx first' }
}
$oldTemp=$env:TEMP
$oldTmp=$env:TMP
Push-Location $PSScriptRoot
try {
    $env:TEMP=$o
    $env:TMP=$o
    & .\build.ps1 -Tools $Tools
    $flags=@('-std=c++20','-fms-extensions','-isystem',"$o\..\w1\sdk",'-Wall','-Wextra','-Werror',
             '-O2','-fno-exceptions','-fno-rtti','-static','-Wl,--no-insert-timestamp','-Wl,--strip-all')
    & "$Tools\clang++.exe" @flags -nostdlib++ -shared preview.cpp -lole32 -luuid -o "$o\oma_preview.dll"
    if ($LASTEXITCODE) { throw 'Preview DLL compilation failed' }
    foreach ($name in 'preview_test','discovery_test') {
        & "$Tools\clang++.exe" @flags "$name.cpp" -lole32 -luuid -o "$o\$name.exe"
        if ($LASTEXITCODE) { throw "$name compilation failed" }
        & "$o\$name.exe"
        if ($LASTEXITCODE) { throw "$name failed" }
    }
    Copy-Item "$o\oma_preview.dll" "$o\app\oma_preview.dll"
    if ($Efx) {
        & .\build-efx.ps1 -Tools $Tools
        Copy-Item "$o\OmaDSP-Control.exe" "$o\app\OmaDSP-Control.exe"
    }
    & "$Tools\clang++.exe" @flags -D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -DUNICODE -D_UNICODE -municode -mwindows -isystem "$o\engine" runner.cpp "$o\engine\flutter_windows.dll.lib" -lshell32 -lgdi32 -lole32 -o "$o\app\OmaDSP.exe"
    if ($LASTEXITCODE) { throw 'Runner compilation failed' }
    & "$o\engine\gen_snapshot.exe" --deterministic --snapshot_kind=app-aot-elf "--elf=$o\app\data\app.so" --strip "$o\app.dill"
    if ($LASTEXITCODE) { throw 'Dart compilation failed' }
    foreach ($mode in '--self-test','--self-test --quick') {
        $proc=Start-Process -FilePath "$o\app\OmaDSP.exe" -ArgumentList $mode -WindowStyle Hidden -PassThru -Wait
        if ($proc.ExitCode -ne 0) { throw "App $mode failed with exit code $($proc.ExitCode)" }
        Write-Output "PASS $mode"
    }
} finally {
    Pop-Location
    $env:TEMP=$oldTemp
    $env:TMP=$oldTmp
}
