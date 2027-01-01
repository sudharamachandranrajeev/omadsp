# Offline, synthetic fixture only. No elevation, registration, signing or installation.
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$WdkPackage,
    [Parameter(Mandatory=$true)][string]$SdkPackage,
    [Parameter(Mandatory=$true)][string]$Stage
)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$base=(Resolve-Path -LiteralPath $Stage).Path
$tools=Join-Path $base 'tools'
$result=Join-Path $base 'result'
$layout=Join-Path $base 'layout'
$fixture=Join-Path $base 'fixture'
$unpack=Join-Path $base 'unpacked'
$wdkHash='8E175D6819E1303AADDC656BDF64554ED691D0A1E66438D8D09093327D74390A64E3E01285708AF50034F6F05ACE9F278B5323BBCE2A3394865DF21F9F2389FA'
$sdkHash='6D5C339C34FC0044D295EE1E3E130B5CC16B8EF2E31E37BA0281F35F4719809EE78417E2C59203D6DE4626FA6234034D6E774EE7C05B2EFF557CC1D46D0F664C'
function Expand-VerifiedKit([string]$Path,[string]$Digest,[string]$Destination) {
    $file=(Resolve-Path -LiteralPath $Path).Path
    $stream=[IO.File]::OpenRead($file)
    try {
        if ((Get-FileHash -InputStream $stream -Algorithm SHA512).Hash -ne $Digest) {
            throw 'Unexpected kit digest. Use the pinned Microsoft NuGet packages.'
        }
        [IO.Compression.ZipFile]::ExtractToDirectory($file,$Destination)
    } finally { $stream.Dispose() }
}
function Invoke-PackageCheck([string]$Tool,[string[]]$Options) {
    & $Tool @Options
    if ($LASTEXITCODE -ne 0) { throw "$Tool returned $LASTEXITCODE" }
}
foreach ($dir in $tools,$result,$unpack,"$base\catalogs.sha256","$base\msix.sha256") {
    if (Test-Path -LiteralPath $dir) { throw 'Use a fresh staging directory.' }
}
foreach ($dir in $base,$layout,$fixture) {
    if ((Get-Item -LiteralPath $dir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Linked package path'
    }
}
if (Get-ChildItem -LiteralPath $layout,$fixture -Recurse -Force | Where-Object {
    $_.Attributes -band [IO.FileAttributes]::ReparsePoint
}) { throw 'Linked package input' }
$parent='HDAUDIO\FUNC_01&VEN_FFFF&DEV_FFFF&SUBSYS_FFFFFFFF&REV_FFFF'
if (Get-ChildItem -LiteralPath $fixture -Filter '*.cat' -Recurse -Force) {
    throw 'Refusing pre-existing catalogs'
}
if (!(Select-String -LiteralPath "$fixture\extension\OmaDSP-Extension.inf" -SimpleMatch -CaseSensitive -Pattern "%Name% = Render,$parent")) {
    throw 'Only the synthetic driver fixture is supported'
}
[void](New-Item -ItemType Directory -Path $tools)
Expand-VerifiedKit $WdkPackage $wdkHash "$tools\wdk"
Expand-VerifiedKit $SdkPackage $sdkHash "$tools\sdk"
$wdk="$tools\wdk\c"
$bin="$wdk\bin\10.0.26100.0"
$iv="$wdk\tools\10.0.26100.0\x64\infverif.exe"
$make="$tools\sdk\bin\10.0.26100.0\x64\makeappx.exe"
$msix="$result\OmaDSP-Development-x64-unsigned.msix"
$previousTemp=$env:TEMP
$previousTmp=$env:TMP
Push-Location -LiteralPath $tools
try {
    $env:TEMP=$tools
    $env:TMP=$tools
    foreach ($name in 'component\OmaDSP-EFX.inf','extension\OmaDSP-Extension.inf') {
        foreach ($mode in '/w','/h') {
            Invoke-PackageCheck $iv @($mode,"$fixture\$name")
            Write-Output "PASS InfVerif $mode $name"
        }
    }
    Invoke-PackageCheck "$bin\x64\apivalidator.exe" @(
        "-BinaryPath:$fixture\component\OmaDSP-EFX.dll",
        "-SupportedApiXmlFiles:$wdk\build\10.0.26100.0\universalDDIs\x64\UniversalDDIs.xml")
    $catalogs=@()
    foreach ($kind in 'component','extension') {
        Invoke-PackageCheck "$bin\x86\Inf2Cat.exe" @("/driver:$fixture\$kind",'/os:10_NI_X64,10_GE_X64')
        $name=if ($kind -eq 'component') { 'omadsp-efx.cat' } else { 'omadsp-extension.cat' }
        $digest=(Get-FileHash -LiteralPath "$fixture\$kind\$name" -Algorithm SHA256).Hash
        $catalogs+=($digest.ToLowerInvariant()+"  $kind/$name")
    }
    $catalogs | Out-File -FilePath "$base\catalogs.sha256" -Encoding ascii -NoClobber
    [void](New-Item -ItemType Directory -Path $result)
    Invoke-PackageCheck $make @('pack','/d',$layout,'/p',$msix,'/no')
    (Get-FileHash -LiteralPath $msix -Algorithm SHA256).Hash.ToLowerInvariant() |
        Out-File -FilePath "$base\msix.sha256" -Encoding ascii -NoClobber
    Invoke-PackageCheck $make @('unpack','/p',$msix,'/d',$unpack,'/no')
    Write-Output 'Run finish.py to verify the round trip and assemble the private test archive.'
} finally {
    Pop-Location
    $env:TEMP=$previousTemp
    $env:TMP=$previousTmp
}
