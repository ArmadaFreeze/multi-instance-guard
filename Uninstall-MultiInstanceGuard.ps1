#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$task = 'MultiInstanceGuard'
& schtasks.exe /Delete /TN $task /F 2>$null | Out-Null
$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\MultiInstance Guard'
if (Test-Path -LiteralPath $startMenu) { Remove-Item -LiteralPath $startMenu -Recurse -Force }
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\MultiInstanceGuard'
if (Test-Path -LiteralPath $installDir) { Remove-Item -LiteralPath $installDir -Recurse -Force }
Write-Host 'Application removed. Your settings and activity log in %APPDATA%\MultiInstanceGuard were kept.' -ForegroundColor Green
