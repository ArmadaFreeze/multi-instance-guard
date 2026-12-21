#requires -Version 5.1
$ErrorActionPreference = 'Stop'

# Validate all profile and Windows paths before creating folders or copying files.
$systemDirectory = [string][System.Environment]::SystemDirectory
if ([string]::IsNullOrWhiteSpace($systemDirectory) -or -not [IO.Path]::IsPathRooted($systemDirectory) -or -not (Test-Path -LiteralPath $systemDirectory -PathType Container)) {
    throw 'The Windows system directory could not be resolved. No application files were copied.'
}
$appDataRoot = [string]$env:APPDATA
if ([string]::IsNullOrWhiteSpace($appDataRoot) -or -not [IO.Path]::IsPathRooted($appDataRoot) -or -not (Test-Path -LiteralPath $appDataRoot -PathType Container)) {
    throw 'The current user APPDATA directory could not be resolved. No application files were copied.'
}
$localAppDataRoot = [string]$env:LOCALAPPDATA
if ([string]::IsNullOrWhiteSpace($localAppDataRoot) -or -not [IO.Path]::IsPathRooted($localAppDataRoot) -or -not (Test-Path -LiteralPath $localAppDataRoot -PathType Container)) {
    throw 'The current user LOCALAPPDATA directory could not be resolved. No application files were copied.'
}
$installDir = Join-Path $localAppDataRoot 'Programs\MultiInstanceGuard'
$startMenu = Join-Path $appDataRoot 'Microsoft\Windows\Start Menu\Programs\MultiInstance Guard'
$powerShellExe = Join-Path $systemDirectory 'WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $powerShellExe -PathType Leaf)) {
    throw 'Windows PowerShell 5.1 could not be found. No application files were copied.'
}
$sourceScript = Join-Path $PSScriptRoot 'MultiInstanceGuard.ps1'
$requiredFiles = @(
    'MultiInstanceGuard.ps1',
    'Uninstall-MultiInstanceGuard.ps1'
)

foreach ($file in $requiredFiles) {
    $source = Join-Path $PSScriptRoot $file
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw "Required package file is missing: $file"
    }
}

if (-not (Test-Path -LiteralPath $sourceScript -PathType Leaf)) {
    throw 'MultiInstanceGuard.ps1 is missing from this package.'
}
function Copy-DirectoryContents {
    param(
        [Parameter(Mandatory=$true)][string]$SourcePath,
        [Parameter(Mandatory=$true)][string]$DestinationPath
    )
    if (-not (Test-Path -LiteralPath $SourcePath -PathType Container)) {
        throw ("Backup source directory is missing: {0}" -f $SourcePath)
    }
    if (-not (Test-Path -LiteralPath $DestinationPath -PathType Container)) {
        New-Item -ItemType Directory -Path $DestinationPath -Force -ErrorAction Stop | Out-Null
    }
    foreach ($item in @(Get-ChildItem -LiteralPath $SourcePath -Force -ErrorAction Stop)) {
        Copy-Item -LiteralPath $item.FullName -Destination $DestinationPath -Recurse -Force -ErrorAction Stop | Out-Null
    }
}

# Serialize installation and upgrade attempts for this Windows user. The SID-based
# global mutex also covers multiple interactive sessions for the same profile.
$installerMutex = $null
$installerMutexName = $null
$ownsInstallerMutex = $false
$hadExistingInstallDir = $false
$hadExistingStartMenu = $false
$createdInstallDir = $false
$createdStartMenu = $false
$installBackupComplete = $false
$startMenuBackupComplete = $false
$transactionStarted = $false
$backupRoot = Join-Path ([IO.Path]::GetTempPath()) ('MultiInstanceGuard-Install-' + [Guid]::NewGuid().ToString('N'))
$installBackup = Join-Path $backupRoot 'Install'
$startMenuBackup = Join-Path $backupRoot 'StartMenu'
$wsh = $null
try {
    $installerUserSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $installerMutexName = 'Global\MultiInstanceGuardInstaller-' + $installerUserSid
    $installerMutex = [System.Threading.Mutex]::new($false, $installerMutexName)
    try {
        $ownsInstallerMutex = $installerMutex.WaitOne(0)
    } catch [System.Threading.AbandonedMutexException] {
        # WaitOne grants ownership before reporting that the previous installer
        # terminated without releasing the mutex.
        $ownsInstallerMutex = $true
        Write-Warning 'A previous installation ended unexpectedly. No new installation changes will be made.'
        throw 'Installation aborted because the previous installer left an abandoned lock. Inspect %TEMP%\MultiInstanceGuard-Install-* for a recovery backup before retrying.'
    }
    if (-not $ownsInstallerMutex) {
        throw 'Another MultiInstance Guard installation or upgrade is already running. No files were changed.'
    }

    $hadExistingInstallDir = Test-Path -LiteralPath $installDir -PathType Container
    $hadExistingStartMenu = Test-Path -LiteralPath $startMenu -PathType Container

    # Initialize Windows Script Host before the first filesystem mutation.
    $wsh = New-Object -ComObject WScript.Shell -ErrorAction Stop

    # Back up both existing destinations before changing either one. A failed
    # backup therefore leaves the current installation and shortcuts untouched.
    New-Item -ItemType Directory -Path $backupRoot -Force -ErrorAction Stop | Out-Null
    if ($hadExistingInstallDir) {
        Copy-DirectoryContents -SourcePath $installDir -DestinationPath $installBackup
        $installBackupComplete = $true
    }
    if ($hadExistingStartMenu) {
        Copy-DirectoryContents -SourcePath $startMenu -DestinationPath $startMenuBackup
        $startMenuBackupComplete = $true
    }
    # From this point, any deployment failure is rolled back to the backups.
    $transactionStarted = $true

    if (-not $hadExistingInstallDir) {
        # Set the cleanup flag first so a partially successful New-Item can
        # still be detected and removed by the rollback handler.
        $createdInstallDir = $true
        New-Item -ItemType Directory -Path $installDir -Force -ErrorAction Stop | Out-Null
    }
    if (-not $hadExistingStartMenu) {
        $createdStartMenu = $true
        New-Item -ItemType Directory -Path $startMenu -Force -ErrorAction Stop | Out-Null
    }

    $packageFiles = @(
        'MultiInstanceGuard.ps1',
        'Build-EXE.ps1',
        'Uninstall-MultiInstanceGuard.ps1',
        'MultiInstanceGuard.ico',
        'README.txt'
    )
    foreach ($file in $packageFiles) {
        $source = Join-Path $PSScriptRoot $file
        if (Test-Path -LiteralPath $source -PathType Leaf) {
            Copy-Item -LiteralPath $source -Destination (Join-Path $installDir $file) -Force -ErrorAction Stop | Out-Null
        }
    }

    # Retire the portable/uninstaller wrappers from older installations. They
    # resolved powershell.exe through command search and could execute a lookalike
    # from the current directory. Backups allow these removals to roll back.
    $obsoleteBatchLaunchers = @(
        'Launch-MultiInstanceGuard.bat',
        'Install-MultiInstanceGuard.bat',
        'Uninstall-MultiInstanceGuard.bat'
    )
    foreach ($obsoleteBatchLauncher in $obsoleteBatchLaunchers) {
        $obsoleteBatchPath = Join-Path $installDir $obsoleteBatchLauncher
        if (Test-Path -LiteralPath $obsoleteBatchPath -PathType Leaf) {
            Remove-Item -LiteralPath $obsoleteBatchPath -Force -ErrorAction Stop
        }
    }

    $appShortcut = $wsh.CreateShortcut((Join-Path $startMenu 'MultiInstance Guard.lnk'))
    $appShortcut.TargetPath = $powerShellExe
    $appShortcut.Arguments = '-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + (Join-Path $installDir 'MultiInstanceGuard.ps1') + '"'
    $appShortcut.WorkingDirectory = $installDir
    $appShortcut.Description = 'Surveillance des instances de programmes Windows'
    $iconFile = Join-Path $installDir 'MultiInstanceGuard.ico'
    if (Test-Path -LiteralPath $iconFile -PathType Leaf) {
        $appShortcut.IconLocation = $iconFile
    }
    $appShortcut.Save()

    $uninstallShortcut = $wsh.CreateShortcut((Join-Path $startMenu 'Désinstaller MultiInstance Guard.lnk'))
    $uninstallShortcut.TargetPath = $powerShellExe
    $uninstallShortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $installDir 'Uninstall-MultiInstanceGuard.ps1') + '"'
    $uninstallShortcut.WorkingDirectory = $installDir
    $uninstallShortcut.Description = 'Désinstaller MultiInstance Guard en conservant les données utilisateur'
    if (Test-Path -LiteralPath $iconFile -PathType Leaf) {
        $uninstallShortcut.IconLocation = $iconFile
    }
    $uninstallShortcut.Save()

    # A backup cleanup failure is non-fatal: the successfully deployed app
    # remains usable, and the warning exposes the temporary backup location.
    try {
        Remove-Item -LiteralPath $backupRoot -Recurse -Force -ErrorAction Stop
        $backupRoot = $null
    } catch {
        Write-Warning ("Installation réussie, mais la sauvegarde temporaire n'a pas pu être supprimée : {0}" -f $backupRoot)
    }
}
catch {
    $installFailure = $_
    $rollbackErrors = New-Object 'System.Collections.Generic.List[string]'
    if ($transactionStarted) {
        if ($hadExistingStartMenu) {
            try {
                if (Test-Path -LiteralPath $startMenu -PathType Container) {
                    Remove-Item -LiteralPath $startMenu -Recurse -Force -ErrorAction Stop
                }
                if (-not $startMenuBackupComplete) {
                    throw 'The original Start Menu backup is incomplete.'
                }
                Copy-DirectoryContents -SourcePath $startMenuBackup -DestinationPath $startMenu
            } catch {
                $rollbackErrors.Add(("Start Menu restoration failed: {0}" -f $_.Exception.Message))
            }
        } elseif ($createdStartMenu) {
            try {
                if (Test-Path -LiteralPath $startMenu -PathType Container) {
                    Remove-Item -LiteralPath $startMenu -Recurse -Force -ErrorAction Stop
                }
            } catch {
                $rollbackErrors.Add(("New Start Menu cleanup failed: {0}" -f $_.Exception.Message))
            }
        }

        if ($hadExistingInstallDir) {
            try {
                if (Test-Path -LiteralPath $installDir -PathType Container) {
                    Remove-Item -LiteralPath $installDir -Recurse -Force -ErrorAction Stop
                }
                if (-not $installBackupComplete) {
                    throw 'The original installation backup is incomplete.'
                }
                Copy-DirectoryContents -SourcePath $installBackup -DestinationPath $installDir
            } catch {
                $rollbackErrors.Add(("Application restoration failed: {0}" -f $_.Exception.Message))
            }
        } elseif ($createdInstallDir) {
            try {
                if (Test-Path -LiteralPath $installDir -PathType Container) {
                    Remove-Item -LiteralPath $installDir -Recurse -Force -ErrorAction Stop
                }
            } catch {
                $rollbackErrors.Add(("New application directory cleanup failed: {0}" -f $_.Exception.Message))
            }
        }
    }

    if ($rollbackErrors.Count -gt 0) {
        throw ("Installation failed: {0}. Rollback was incomplete: {1}. The backup was retained at: {2}" -f $installFailure.Exception.Message,($rollbackErrors -join '; '),$backupRoot)
    }

    if ($null -ne $backupRoot -and (Test-Path -LiteralPath $backupRoot -PathType Container)) {
        try {
            Remove-Item -LiteralPath $backupRoot -Recurse -Force -ErrorAction Stop
        } catch {
            Write-Warning ("Temporary installer backup could not be removed: {0}" -f $backupRoot)
        }
    }
    throw $installFailure
}
finally {
    if ($null -ne $wsh) {
        try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) } catch { }
    }
    if ($ownsInstallerMutex) {
        try { $installerMutex.ReleaseMutex() } catch { }
    }
    if ($null -ne $installerMutex) {
        try { $installerMutex.Dispose() } catch { }
    }
}

Write-Host "MultiInstance Guard installed in: $installDir" -ForegroundColor Green
Write-Host "Start Menu shortcuts created in: $startMenu" -ForegroundColor Green
Write-Host 'The application requests administrator rights when launched.' -ForegroundColor Yellow
Write-Host 'Close the application before upgrading or uninstalling it.' -ForegroundColor Yellow
