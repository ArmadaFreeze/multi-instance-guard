#requires -Version 5.1
<#
Builds an optional standalone Windows executable using the community PS2EXE module.
Run this script on Windows with an internet connection. The app itself remains usable
without building an EXE by running MultiInstanceGuard.ps1 from Windows PowerShell 5.1 opened from the Start menu.
#>
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'MultiInstanceGuard.ps1'
$dist = Join-Path $PSScriptRoot 'dist'
$output = Join-Path $dist 'MultiInstanceGuard.exe'
$icon = Join-Path $PSScriptRoot 'MultiInstanceGuard.ico'
if (-not (Test-Path -LiteralPath $source)) { throw "Script source not found: $source" }
if (-not (Get-Module -ListAvailable -Name ps2exe)) {
    Write-Host 'Installing PS2EXE from PowerShell Gallery...' -ForegroundColor Cyan
    Install-Module -Name ps2exe -Scope CurrentUser -Force -AllowClobber -Confirm:$false
}
Import-Module ps2exe -ErrorAction Stop
if (-not (Test-Path $dist)) { New-Item -ItemType Directory -Path $dist -Force | Out-Null }
if (Test-Path -LiteralPath $icon) {
    Invoke-ps2exe -inputFile $source -outputFile $output -noConsole -STA -iconFile $icon -title 'MultiInstance Guard' -product 'MultiInstance Guard' -version '2.0.4.0' -description 'Windows duplicate process monitor' -requireAdmin
} else {
    Invoke-ps2exe -inputFile $source -outputFile $output -noConsole -STA -title 'MultiInstance Guard' -product 'MultiInstance Guard' -version '2.0.4.0' -description 'Windows duplicate process monitor' -requireAdmin
}
Write-Host "EXE created: $output" -ForegroundColor Green
Write-Host 'Run the EXE once to grant administrator permission through UAC.' -ForegroundColor Yellow
