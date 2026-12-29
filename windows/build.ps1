# Build the private host and test DLL. No global registration, device or driver operations.
[CmdletBinding()]
param([string]$Tools=$env:OMADSP_LLVM_BIN,
      [switch]$FetchHeaders)
$ErrorActionPreference='Stop'
$Tools = & "$PSScriptRoot\resolve-tools.ps1" -Tools $Tools
$out=Join-Path (Split-Path $PSScriptRoot -Parent) 'target\w1'
$sdk=Join-Path $out 'sdk'
[void][IO.Directory]::CreateDirectory($sdk)
$headers=@{
 'AudioAPOTypes.h'=@('7f6e196852eedb4747c93cad04b9fe04aa310120','53ABCD58D70A5FDCB9A1FCD5981D91331BEB8C60F88F03EF6F41CDA95CC970D2')
 'audioenginebaseapo.h'=@('165158b9f3d5ff5e3d0d0029ebec8fb30ace5db5','AECF020E77DEE6CB38632399CB690F457F8261436F298F33A5D8F5AFDECEE912')
 'audioengineextensionapo.h'=@('970ab2e20e7977b96ef933735851a5bd0b4b8aeb','0D74AF0728D63ED8CFC9C7C1AC5CD95FF06029EDAFA2076FA3DC663DA305BAFC')
 'audiomediatype.h'=@('5f40e3c8ecb186f95c55d16bb41a82e90911b047','BBA41A1DABF4AD64D0FB45E371DDCBDBB3888EBB400EEBB49BE1FC100DEEBB8F')
 'mmdeviceapi.h'=@('2fe4436bad47e3a6b8700186a2af7528eaced617','6DCE6263AC7A59CBF405A64A17E8A427396CE3E1842EEC7BD4D61A87C88D93F0')
}
foreach ($name in $headers.Keys) {
    $path=Join-Path $sdk $name
    $id,$expected=$headers[$name]
    if (!(Test-Path -LiteralPath $path) -and $FetchHeaders) {
        $blob=Invoke-RestMethod -Uri "https://api.github.com/repos/microsoft/win32metadata/git/blobs/$id"
        if ($blob.sha -ne $id -or $blob.encoding -ne 'base64') { throw "Unexpected response for $name" }
        $raw=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($blob.content))
        $raw=$raw.TrimStart([char]0xfeff).Replace([string][char]13,'').TrimEnd()+[char]10
        $bytes=[Text.Encoding]::UTF8.GetBytes($raw)
        $sha=[Security.Cryptography.SHA256]::Create()
        try { $hash=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') } finally { $sha.Dispose() }
        if ($hash -ne $expected) { throw "Unexpected header digest for $name" }
        $file=[IO.File]::Open($path,[IO.FileMode]::CreateNew)
        try { $file.Write($bytes,0,$bytes.Length) } finally { $file.Dispose() }
    }
    if (!(Test-Path -LiteralPath $path)) { throw "Missing $name. Use -FetchHeaders to populate the project cache." }
    if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $expected) { throw "Header mismatch for $name" }
}
$previousTemp=$env:TEMP
$previousTmp=$env:TMP
Push-Location $PSScriptRoot
try {
    $env:TEMP=$out
    $env:TMP=$out
    $flags=@('-std=c++20','-fms-extensions','-isystem',$sdk,'-Wall','-Wextra','-Werror',
             '-O2','-fno-exceptions','-fno-rtti','-static','-Wl,--no-insert-timestamp','-Wl,--strip-all')
    $dll=Join-Path $out 'OmaDSP-W1.dll'
    $exe=Join-Path $out 'w1-host.exe'
    & "$Tools\clang++.exe" @flags -nostdlib++ -shared apo.cpp apo.def -lole32 -luuid -o $dll
    if ($LASTEXITCODE) { throw 'DLL compilation failed' }
    & "$Tools\windres.exe" host.rc -O coff -o "$out\host-res.o"
    if ($LASTEXITCODE) { throw 'Manifest compilation failed' }
    & "$Tools\clang++.exe" @flags host.cpp "$out\host-res.o" -lole32 -luuid -o $exe
    if ($LASTEXITCODE) { throw 'Test host compilation failed' }
    $report=& "$Tools\llvm-readobj.exe" --file-headers --coff-exports --coff-imports $dll
    if ($LASTEXITCODE -or !($report -match 'Machine: IMAGE_FILE_MACHINE_AMD64') -or
        !($report -match 'CertificateTableSize: 0x0$')) { throw 'Unexpected machine or signing status' }
    $exports=& "$Tools\llvm-readobj.exe" --coff-exports $dll
    if ($LASTEXITCODE -or (($exports -match '^\s+Name:' | ForEach-Object { $_.Trim() }) -join ',') -ne
        'Name: DllCanUnloadNow,Name: DllGetClassObject') { throw 'Unexpected DLL exports' }
    $report | Set-Content "$out\pe-report.txt" -Encoding ASCII
    $tests=& $exe
    $tests
    if ($LASTEXITCODE) { throw 'Private COM checks failed' }
    $tests | Set-Content "$out\checks.txt" -Encoding ASCII
    Get-FileHash -Algorithm SHA256 -LiteralPath $dll,$exe | ForEach-Object {
        $_.Hash.ToLowerInvariant()+'  '+(Split-Path $_.Path -Leaf)
    } | Set-Content "$out\SHA256SUMS" -Encoding ASCII
} finally {
    Pop-Location
    $env:TEMP=$previousTemp
    $env:TMP=$previousTmp
}
