#requires -Version 5.1
[CmdletBinding()]
param([switch]$Elevated)

$ErrorActionPreference = 'Stop'

# Task Scheduler entries may require elevation to remove. Relaunch this script
# once through UAC before making any changes to the installation.
if (-not $Elevated) {
    if ([string]::IsNullOrWhiteSpace($PSCommandPath)) {
        throw 'Cannot determine the uninstaller script path for the elevated relaunch.'
    }
    $powerShellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Elevated'
    try {
        $elevatedProcess = Start-Process -FilePath $powerShellExe -ArgumentList $arguments -Verb RunAs -Wait -PassThru -ErrorAction Stop
    } catch {
        Write-Warning 'Administrator permission was not granted. No files were removed.'
        exit 1
    }
    if ($elevatedProcess.ExitCode -ne 0) {
        Write-Error ("Elevated uninstaller failed with exit code {0}." -f $elevatedProcess.ExitCode)
        exit $elevatedProcess.ExitCode
    }
    exit 0
}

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
        throw 'Could not remove the MultiInstanceGuard scheduled task.'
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
