#requires -Version 5.1
$ErrorActionPreference = 'Stop'

Write-Host 'This will remove the MultiInstance Guard application and its Start Menu shortcuts.' -ForegroundColor Yellow
Write-Host 'Your settings and activity log in %APPDATA%\MultiInstanceGuard will be preserved.' -ForegroundColor Green
$confirmation = Read-Host 'Type OUI to continue'
if (-not [string]::Equals([string]$confirmation, 'OUI', [StringComparison]::OrdinalIgnoreCase)) {
    Write-Host 'Uninstallation cancelled. No files were removed.' -ForegroundColor Cyan
    exit 0
}

# Resolve and validate every removal target before deleting the scheduled task
# or either profile folder. A missing/malformed profile path must not produce a
# half-uninstall in which the shortcuts are removed but the application remains.
$systemRoot = $env:SystemRoot
if ([string]::IsNullOrWhiteSpace($systemRoot) -or -not (Test-Path -LiteralPath $systemRoot -PathType Container)) {
    throw 'The Windows system directory could not be resolved. No application files were removed.'
}

$appDataRoot = [string]$env:APPDATA
if ([string]::IsNullOrWhiteSpace($appDataRoot) -or -not [IO.Path]::IsPathRooted($appDataRoot) -or -not (Test-Path -LiteralPath $appDataRoot -PathType Container)) {
    throw 'The current user APPDATA directory could not be resolved. No application files were removed.'
}
$localAppDataRoot = [string]$env:LOCALAPPDATA
if ([string]::IsNullOrWhiteSpace($localAppDataRoot) -or -not [IO.Path]::IsPathRooted($localAppDataRoot) -or -not (Test-Path -LiteralPath $localAppDataRoot -PathType Container)) {
    throw 'The current user LOCALAPPDATA directory could not be resolved. No application files were removed.'
}
$startMenu = Join-Path $appDataRoot 'Microsoft\Windows\Start Menu\Programs\MultiInstance Guard'
$installDir = Join-Path $localAppDataRoot 'Programs\MultiInstanceGuard'

# Keep profile-specific file deletion in the original user's session. Only the
# scheduled-task operation is elevated, so UAC credentials for another admin
# account cannot redirect APPDATA or LOCALAPPDATA to a different profile.
#
# Enumerate the Task Scheduler root folder instead of interpreting every
# non-zero schtasks /Query exit code as "not found". Access/service errors must
# stop the uninstaller before it removes the app while leaving an orphan task.
$task = 'MultiInstanceGuard'
$taskExists = $false
$taskService = $null
$taskFolder = $null
$taskCollection = $null
$taskItem = $null
try {
    $taskService = New-Object -ComObject 'Schedule.Service'
    $taskService.Connect()
    $taskFolder = $taskService.GetFolder('\')
    $taskCollection = $taskFolder.GetTasks(1)
    for ($index = 1; $index -le [int]$taskCollection.Count; $index++) {
        $taskItem = $taskCollection.Item($index)
        try {
            if ([string]::Equals([string]$taskItem.Name,$task,[StringComparison]::OrdinalIgnoreCase)) {
                $taskExists = $true
                break
            }
        } finally {
            if ($null -ne $taskItem) {
                try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($taskItem) } catch { }
                $taskItem = $null
            }
        }
    }
} catch {
    throw ("Could not inspect scheduled task '{0}' safely: {1}. No application files were removed." -f $task,$_.Exception.Message)
} finally {
    foreach ($comObject in @($taskItem,$taskCollection,$taskFolder,$taskService)) {
        if ($null -ne $comObject) {
            try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($comObject) } catch { }
        }
    }
}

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

# The installed Start Menu shortcut uses the application folder as its working
# directory. Leave it in both PowerShell and the process before deleting it;
# Windows may reject removal while the process still uses that directory.
try {
    Set-Location -LiteralPath $systemRoot -ErrorAction Stop
    [System.IO.Directory]::SetCurrentDirectory($systemRoot)
} catch {
    throw ("Could not leave the installation directory. No application files were removed: {0}" -f $_.Exception.Message)
}

# These paths are intentionally resolved in the original user's process.
if (Test-Path -LiteralPath $startMenu -PathType Container) {
    Remove-Item -LiteralPath $startMenu -Recurse -Force
}

if (Test-Path -LiteralPath $installDir -PathType Container) {
    Remove-Item -LiteralPath $installDir -Recurse -Force
}

Write-Host 'MultiInstance Guard was removed.' -ForegroundColor Green
Write-Host 'Your settings and activity log remain in %APPDATA%\MultiInstanceGuard.' -ForegroundColor Green
