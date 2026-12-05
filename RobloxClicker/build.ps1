param(
    [switch]$NoClean
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$outDir = Join-Path $root "out"
$exePath = Join-Path $outDir "Roblox Clicker.exe"

$csc = Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) {
    $csc = Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319\csc.exe"
}
if (-not (Test-Path $csc)) {
    throw "C# compiler for .NET Framework 4.8 was not found."
}

if (-not $NoClean -and (Test-Path $outDir)) {
    Remove-Item $outDir -Recurse -Force
}
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

$sources = @(Get-ChildItem (Join-Path $root "src") -Filter "*.cs" | ForEach-Object { $_.FullName })
$manifestArg = "/win32manifest:" + (Join-Path $root "src\app.manifest")
$outArg = "/out:" + $exePath

$arguments = @(
    "/nologo",
    "/target:winexe",
    "/platform:anycpu",
    "/optimize+",
    "/debug-",
    "/warn:4",
    "/warnaserror+",
    "/utf8output",
    "/codepage:65001",
    "/langversion:5",
    $manifestArg,
    $outArg,
    "/r:System.dll",
    "/r:System.Core.dll",
    "/r:System.Drawing.dll",
    "/r:System.Windows.Forms.dll"
) + $sources

& $csc $arguments
if ($LASTEXITCODE -ne 0) {
    throw "Build failed with exit code $LASTEXITCODE."
}

$readme = Join-Path $root "README.md"
if (Test-Path $readme) {
    Copy-Item $readme (Join-Path $outDir "README.txt") -Force
}

Get-Item $exePath | Select-Object FullName, Length, LastWriteTime
