#requires -Version 5.1
$ErrorActionPreference = 'Stop'

Write-Host 'This will remove the MultiInstance Guard application and its Start Menu shortcuts.' -ForegroundColor Yellow
Write-Host 'Your settings and activity log in %APPDATA%\MultiInstanceGuard will be preserved.' -ForegroundColor Green
$confirmation = Read-Host 'Type OUI to continue'
if (-not [string]::Equals([string]$confirmation, 'OUI', [StringComparison]::OrdinalIgnoreCase)) {
    Write-Host 'Uninstallation cancelled. No files were removed.' -ForegroundColor Cyan
    exit 0
}

$task = 'MultiInstanceGuard'
& schtasks.exe /Query /TN $task 2>$null | Out-Null
$taskExists = ($LASTEXITCODE -eq 0)
if ($taskExists) {
    & schtasks.exe /Delete /TN $task /F | Out-Null
    if ($LASTEXITCODE -ne 0) {
        throw 'Could not remove the MultiInstanceGuard scheduled task. Run this uninstaller as administrator and try again.'
    }
}

$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\MultiInstance Guard'
if (Test-Path -LiteralPath $startMenu -PathType Container) {
    Remove-Item -LiteralPath $startMenu -Recurse -Force
}

$installDir = Join-Path $env:LOCALAPPDATA 'Programs\MultiInstanceGuard'
if (Test-Path -LiteralPath $installDir -PathType Container) {
    Remove-Item -LiteralPath $installDir -Recurse -Force
}

Write-Host 'MultiInstance Guard was removed.' -ForegroundColor Green
Write-Host 'Your settings and activity log remain in %APPDATA%\MultiInstanceGuard.' -ForegroundColor Green
