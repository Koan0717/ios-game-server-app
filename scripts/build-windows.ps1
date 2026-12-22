$ErrorActionPreference = "Stop"

$Root = Split-Path -Parent $PSScriptRoot
$Dist = Join-Path $Root "dist\gameforge-windows-x64"
$ZipPath = Join-Path $Root "dist\gameforge-windows-x64.zip"

if (Test-Path $Dist) { Remove-Item -Recurse -Force $Dist }
if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
New-Item -ItemType Directory -Force -Path $Dist | Out-Null

Write-Host "[1/3] Building Go native backend (gameforge-backend.exe)..."
Push-Location (Join-Path $Root "backend")
go build -o (Join-Path $Dist "gameforge-backend.exe") ./cmd/server
Pop-Location

Write-Host "[2/3] Building Flutter Windows desktop release..."
Push-Location (Join-Path $Root "mobile")
flutter pub get
flutter build windows --release
Copy-Item -Recurse -Force "build\windows\x64\runner\Release\*" $Dist
Pop-Location

Copy-Item -Force (Join-Path $PSScriptRoot "GameForge-Start.bat") $Dist

Write-Host "[3/3] Creating archive $ZipPath ..."
Compress-Archive -Path (Join-Path $Dist "*") -DestinationPath $ZipPath -Force
Write-Host "Done! Output: $ZipPath"
