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
$systemDirectory = [string][System.Environment]::SystemDirectory
if ([string]::IsNullOrWhiteSpace($systemDirectory) -or -not [IO.Path]::IsPathRooted($systemDirectory) -or -not (Test-Path -LiteralPath $systemDirectory -PathType Container)) {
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
# Inspect the Task Scheduler root folder rather than interpreting every
# non-zero schtasks /Query exit code as "not found". Reuse this check after
# deletion so the application is not removed while an orphan task remains.
function Test-ScheduledTaskExists {
    param([Parameter(Mandatory=$true)][string]$TaskName)

    $taskService = $null
    $taskFolder = $null
    $taskCollection = $null
    try {
        $taskService = New-Object -ComObject 'Schedule.Service' -ErrorAction Stop
        $taskService.Connect()
        $taskFolder = $taskService.GetFolder('\')
        $taskCollection = $taskFolder.GetTasks(1)
        for ($index = 1; $index -le [int]$taskCollection.Count; $index++) {
            $taskItem = $null
            try {
                $taskItem = $taskCollection.Item($index)
                if ([string]::Equals([string]$taskItem.Name,$TaskName,[StringComparison]::OrdinalIgnoreCase)) {
                    return $true
                }
            } finally {
                if ($null -ne $taskItem) {
                    try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($taskItem) } catch { }
                    $taskItem = $null
                }
            }
        }
        return $false
    } catch {
        throw ("Could not inspect scheduled task '{0}' safely: {1}. No application files were removed." -f $TaskName,$_.Exception.Message)
    } finally {
        foreach ($comObject in @($taskCollection,$taskFolder,$taskService)) {
            if ($null -ne $comObject) {
                try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($comObject) } catch { }
            }
        }
    }
}

# Use the same per-user lock as the installer. This prevents uninstall from
# deleting profile files while an installation or upgrade is replacing them.
$uninstallerUserSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$uninstallerMutexName = 'Global\MultiInstanceGuardInstaller-' + $uninstallerUserSid
$uninstallerMutex = $null
$ownsUninstallerMutex = $false
try {
    $uninstallerMutex = [System.Threading.Mutex]::new($false, $uninstallerMutexName)
    try {
        $ownsUninstallerMutex = $uninstallerMutex.WaitOne(0)
    } catch [System.Threading.AbandonedMutexException] {
        # WaitOne grants ownership before reporting that the previous process exited.
        $ownsUninstallerMutex = $true
        Write-Warning 'A previous installation or uninstallation ended unexpectedly. No removal changes will be made.'
        throw 'Uninstallation aborted because the previous operation left an abandoned lock. Inspect %TEMP%\MultiInstanceGuard-Install-* for a recovery backup before retrying.'
    }
    if (-not $ownsUninstallerMutex) {
        throw 'Another MultiInstance Guard installation, upgrade or uninstallation is already running. No files were removed.'
    }

    $task = 'MultiInstanceGuard'
    $taskExists = Test-ScheduledTaskExists -TaskName $task
if ($taskExists) {
    # Resolve the system executable from the OS, not the inherited environment
    # or PATH. The same trusted path is used for both attempts.
    $taskExe = Join-Path $systemDirectory 'schtasks.exe'
    if (-not (Test-Path -LiteralPath $taskExe -PathType Leaf)) {
        throw ("schtasks.exe could not be found at the validated system path. No application files were removed: {0}" -f $taskExe)
    }
    & $taskExe /Delete /TN $task /F 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-Host 'Administrator permission is required only to remove the scheduled startup task.' -ForegroundColor Yellow
        try {
            $taskProcess = Start-Process -FilePath $taskExe -ArgumentList '/Delete /TN "MultiInstanceGuard" /F' -Verb RunAs -Wait -PassThru -ErrorAction Stop
        } catch {
            Write-Warning 'Administrator permission was not granted. The application and user files were left in place.'
            throw 'Uninstallation cancelled because scheduled-task removal was not authorized.'
        }
        if ($taskProcess.ExitCode -ne 0) {
            throw ("Could not remove the MultiInstanceGuard scheduled task (exit code {0}). No application files were removed." -f $taskProcess.ExitCode)
        }
    }
}

# Check the postcondition even when the task was initially absent. Inspection
# errors or a task that remains/reappears both stop before profile deletion.
$taskStillExists = Test-ScheduledTaskExists -TaskName $task
if ($taskStillExists) {
    throw ("Scheduled task '{0}' still exists after the deletion attempt. No application files were removed." -f $task)
}

# The installed Start Menu shortcut uses the application folder as its working
# directory. Leave it in both PowerShell and the process before deleting it;
# Windows may reject removal while the process still uses that directory.
try {
    Set-Location -LiteralPath $systemDirectory -ErrorAction Stop
    [System.IO.Directory]::SetCurrentDirectory($systemDirectory)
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
}
finally {
    if ($ownsUninstallerMutex) {
        try { $uninstallerMutex.ReleaseMutex() } catch { }
    }
    if ($null -ne $uninstallerMutex) {
        try { $uninstallerMutex.Dispose() } catch { }
    }
}
