# Builds Vinyl for Windows into ./build/windows, self-contained (no .NET install needed).
#   scripts/build-windows.ps1                    -> build/windows/Vinyl-win-x64.zip
#   scripts/build-windows.ps1 -Runtime win-arm64 -> build/windows/Vinyl-win-arm64.zip
#   scripts/build-windows.ps1 -Install           -> also copies to %LOCALAPPDATA%\Programs\Vinyl and launches it
param(
    [string]$Runtime = "win-x64",
    [switch]$Install
)
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

$Out = "build/windows/$Runtime/Vinyl"
Write-Host "==> Publishing ($Runtime, release, self-contained)"
if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
dotnet publish windows/src/Vinyl.Windows/Vinyl.Windows.csproj -c Release -r $Runtime --self-contained true `
    -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=none -o $Out
if ($LASTEXITCODE -ne 0) { throw "dotnet publish failed" }

$Zip = "build/windows/Vinyl-$Runtime.zip"
Write-Host "==> Zipping $Zip"
if (Test-Path $Zip) { Remove-Item -Force $Zip }
Compress-Archive -Path $Out -DestinationPath $Zip
(Get-FileHash -Algorithm SHA256 $Zip).Hash.ToLower() + "  Vinyl-$Runtime.zip" | Set-Content "$Zip.sha256"

if ($Install) {
    $Dest = Join-Path $env:LOCALAPPDATA "Programs\Vinyl"
    Write-Host "==> Installing to $Dest"
    Get-Process Vinyl -ErrorAction SilentlyContinue | Stop-Process -Force
    if (Test-Path $Dest) { Remove-Item -Recurse -Force $Dest }
    Copy-Item -Recurse $Out $Dest
    Start-Process (Join-Path $Dest "Vinyl.exe")
}
Write-Host "Done: $Root/$Zip"
