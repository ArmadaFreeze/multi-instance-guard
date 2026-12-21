#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\MultiInstanceGuard'
$sourceScript = Join-Path $PSScriptRoot 'MultiInstanceGuard.ps1'
if (-not (Test-Path -LiteralPath $sourceScript)) { throw 'MultiInstanceGuard.ps1 is missing from this package.' }
if (-not (Test-Path -LiteralPath $installDir)) { New-Item -ItemType Directory -Path $installDir -Force | Out-Null }
foreach ($file in @('MultiInstanceGuard.ps1','Launch-MultiInstanceGuard.bat','Build-EXE.ps1','Uninstall-MultiInstanceGuard.ps1','MultiInstanceGuard.ico','README.txt')) {
    $source = Join-Path $PSScriptRoot $file
    if (Test-Path -LiteralPath $source) { Copy-Item -LiteralPath $source -Destination (Join-Path $installDir $file) -Force }
}
$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\MultiInstance Guard'
if (-not (Test-Path -LiteralPath $startMenu)) { New-Item -ItemType Directory -Path $startMenu -Force | Out-Null }
$wsh = New-Object -ComObject WScript.Shell
$shortcut = $wsh.CreateShortcut((Join-Path $startMenu 'MultiInstance Guard.lnk'))
$shortcut.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$shortcut.Arguments = '-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + (Join-Path $installDir 'MultiInstanceGuard.ps1') + '"'
$shortcut.WorkingDirectory = $installDir
$shortcut.Description = 'Surveillance des instances de programmes Windows'
$iconFile = Join-Path $installDir 'MultiInstanceGuard.ico'
if (Test-Path -LiteralPath $iconFile) { $shortcut.IconLocation = $iconFile }
$shortcut.Save()
Write-Host "MultiInstance Guard installed in: $installDir" -ForegroundColor Green
Write-Host "Start Menu shortcut created in: $startMenu" -ForegroundColor Green
Write-Host 'The application requests administrator rights when launched.' -ForegroundColor Yellow
