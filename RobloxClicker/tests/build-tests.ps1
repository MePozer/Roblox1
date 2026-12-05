$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$outDir = Join-Path $root "out"
$exePath = Join-Path $outDir "ClickerTests.exe"

$csc = Join-Path $env:WINDIR "Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) {
    $csc = Join-Path $env:WINDIR "Microsoft.NET\Framework\v4.0.30319\csc.exe"
}
if (-not (Test-Path $csc)) {
    throw "C# compiler for .NET Framework 4.8 was not found."
}

if (Test-Path $outDir) {
    Get-ChildItem $outDir -Force |
        Where-Object { $_.Name -ne "evidence" } |
        Remove-Item -Recurse -Force
}
New-Item -ItemType Directory -Path $outDir -Force | Out-Null

$sources = @(Get-ChildItem $root -Filter "*.cs" | ForEach-Object { $_.FullName })
$outArg = "/out:" + $exePath

$arguments = @(
    "/nologo",
    "/target:exe",
    "/platform:anycpu",
    "/optimize+",
    "/debug-",
    "/warn:4",
    "/warnaserror+",
    "/utf8output",
    "/codepage:65001",
    "/langversion:5",
    $outArg,
    "/r:System.dll",
    "/r:System.Core.dll",
    "/r:System.Drawing.dll",
    "/r:System.Windows.Forms.dll"
) + $sources

& $csc $arguments
if ($LASTEXITCODE -ne 0) {
    throw "Test build failed with exit code $LASTEXITCODE."
}

Get-Item $exePath | Select-Object FullName, Length, LastWriteTime
