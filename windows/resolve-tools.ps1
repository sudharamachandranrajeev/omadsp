# Resolve before changing location. Never search PATH or execute a compiler
# from an implicitly trusted parent of a checkout.
[CmdletBinding()]
param([string]$Tools)
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Tools)) {
    throw 'Specify the trusted LLVM-MinGW bin directory with -Tools or OMADSP_LLVM_BIN.'
}
$dir = Get-Item -LiteralPath $Tools -ErrorAction Stop
if ($dir -isnot [System.IO.DirectoryInfo]) {
    throw 'The LLVM-MinGW tool location must be a filesystem directory.'
}
foreach ($name in 'clang++.exe','windres.exe','llvm-readobj.exe') {
    if (!(Test-Path -LiteralPath (Join-Path $dir.FullName $name) -PathType Leaf)) {
        throw "Missing $name in the selected LLVM-MinGW bin directory."
    }
}
$dir.FullName
