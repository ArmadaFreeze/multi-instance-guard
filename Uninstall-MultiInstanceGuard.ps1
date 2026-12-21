#requires -Version 5.1
$ErrorActionPreference = 'Stop'

Write-Host 'This will remove the MultiInstance Guard application and its Start Menu shortcuts.' -ForegroundColor Yellow
Write-Host 'Your settings and activity log in %APPDATA%\MultiInstanceGuard will be preserved.' -ForegroundColor Green
$confirmation = Read-Host 'Type OUI to continue'
if (-not [string]::Equals([string]$confirmation, 'OUI', [StringComparison]::OrdinalIgnoreCase)) {
    Write-Host 'Uninstallation cancelled. No files were removed.' -ForegroundColor Cyan
    exit 0
}

# Keep profile-specific file deletion in the original user's session. Only the
# scheduled-task operation is elevated, so UAC credentials for another admin
# account cannot redirect APPDATA or LOCALAPPDATA to a different profile.
$task = 'MultiInstanceGuard'
& schtasks.exe /Query /TN $task 2>$null | Out-Null
$taskExists = ($LASTEXITCODE -eq 0)
if ($taskExists) {
    & schtasks.exe /Delete /TN $task /F 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'Administrator permission is required only to remove the scheduled startup task.' -ForegroundColor Yellow
        $taskExe = Join-Path $env:SystemRoot 'System32\schtasks.exe'
        try {
            $taskProcess = Start-Process -FilePath $taskExe -ArgumentList '/Delete /TN "MultiInstanceGuard" /F' -Verb RunAs -Wait -PassThru -ErrorAction Stop
        } catch {
            Write-Warning 'Administrator permission was not granted. The application and user files were left in place.'
            exit 1
        }
        if ($taskProcess.ExitCode -ne 0) {
            throw ("Could not remove the MultiInstanceGuard scheduled task (exit code {0}). No application files were removed." -f $taskProcess.ExitCode)
        }
    }
}

# These paths are intentionally resolved in the original user's process.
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
