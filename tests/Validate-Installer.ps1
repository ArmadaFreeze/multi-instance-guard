#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot

function Assert-Contract {
    param([bool]$Condition,[string]$Description)
    if (-not $Condition) { throw "INSTALLATION CONTRACT FAILED: $Description" }
    Write-Host ("PASS: {0}" -f $Description)
}

$installerPath = Join-Path $repositoryRoot 'Install-MultiInstanceGuard.ps1'
$uninstallerPath = Join-Path $repositoryRoot 'Uninstall-MultiInstanceGuard.ps1'
$installer = [System.IO.File]::ReadAllText($installerPath)
$uninstaller = [System.IO.File]::ReadAllText($uninstallerPath)

$obsoleteBatchNames = @(
    'Launch-MultiInstanceGuard.bat',
    'Install-MultiInstanceGuard.bat',
    'Uninstall-MultiInstanceGuard.bat'
)
$obsoleteBatchFilesAbsent = $true
foreach ($obsoleteBatchName in $obsoleteBatchNames) {
    if (Test-Path -LiteralPath (Join-Path $repositoryRoot $obsoleteBatchName) -PathType Leaf) {
        $obsoleteBatchFilesAbsent = $false
    }
}
Assert-Contract $obsoleteBatchFilesAbsent 'The package no longer distributes BAT entry points that search for powershell.exe'

$packageFilesStart = $installer.IndexOf('$packageFiles = @(',[System.StringComparison]::Ordinal)
$packageFilesEnd = $installer.IndexOf('foreach ($file in $packageFiles)', $packageFilesStart, [System.StringComparison]::Ordinal)
$packageFilesBody = if ($packageFilesStart -ge 0 -and $packageFilesEnd -gt $packageFilesStart) {
    $installer.Substring($packageFilesStart,$packageFilesEnd - $packageFilesStart)
} else { [string]::Empty }
Assert-Contract (
    $packageFilesBody.Contains("'MultiInstanceGuard.ps1'") -and
    $packageFilesBody.Contains("'Uninstall-MultiInstanceGuard.ps1'") -and
    -not $packageFilesBody.Contains('.bat')
) 'The installed package contains only the PowerShell entry scripts and no BAT launchers'

$obsoleteBatchArrayStart = $installer.IndexOf('$obsoleteBatchLaunchers = @(',[System.StringComparison]::Ordinal)
$obsoleteBatchArrayEnd = $installer.IndexOf(')', $obsoleteBatchArrayStart, [System.StringComparison]::Ordinal)
$obsoleteBatchArray = if ($obsoleteBatchArrayStart -ge 0 -and $obsoleteBatchArrayEnd -gt $obsoleteBatchArrayStart) {
    $installer.Substring($obsoleteBatchArrayStart,$obsoleteBatchArrayEnd - $obsoleteBatchArrayStart)
} else { [string]::Empty }
Assert-Contract (
    $obsoleteBatchArray.Contains("'Launch-MultiInstanceGuard.bat'") -and
    $obsoleteBatchArray.Contains("'Install-MultiInstanceGuard.bat'") -and
    $obsoleteBatchArray.Contains("'Uninstall-MultiInstanceGuard.bat'") -and
    $installer.Contains('Remove-Item -LiteralPath $obsoleteBatchPath -Force -ErrorAction Stop')
) 'An upgrade removes all three legacy BAT wrappers from existing installations'

Assert-Contract ($installer.Contains('$env:LOCALAPPDATA') -and $installer.Contains('Programs\MultiInstanceGuard')) 'Installation is scoped to the current user LocalAppData'
Assert-Contract ($installer.Contains("'Uninstall-MultiInstanceGuard.ps1'")) 'The installed package includes the PowerShell uninstaller'
Assert-Contract ($installer.Contains('Désinstaller MultiInstance Guard.lnk')) 'A Start Menu uninstaller shortcut is created'
Assert-Contract ($installer.Contains('$uninstallShortcut.TargetPath = $powerShellExe')) 'The uninstaller shortcut launches Windows PowerShell'
Assert-Contract ($installer.Contains('Uninstall-MultiInstanceGuard.ps1') -and $installer.Contains('$uninstallShortcut.WorkingDirectory = $installDir')) 'The Start Menu uninstaller targets the installed script and directory'

$systemRootValidation = $installer.IndexOf('The Windows system directory could not be resolved.',[System.StringComparison]::Ordinal)
$appDataValidation = $installer.IndexOf('The current user APPDATA directory could not be resolved.',[System.StringComparison]::Ordinal)
$localAppDataValidation = $installer.IndexOf('The current user LOCALAPPDATA directory could not be resolved.',[System.StringComparison]::Ordinal)
$powerShellValidation = $installer.IndexOf('Windows PowerShell 5.1 could not be found.',[System.StringComparison]::Ordinal)
$wshCreation = $installer.IndexOf('New-Object -ComObject WScript.Shell -ErrorAction Stop',[System.StringComparison]::Ordinal)
$installFolderCreation = $installer.IndexOf('New-Item -ItemType Directory -Path $installDir',[System.StringComparison]::Ordinal)
$startMenuCreation = $installer.IndexOf('New-Item -ItemType Directory -Path $startMenu',[System.StringComparison]::Ordinal)
$createdInstallDirFlag = $installer.IndexOf('$createdInstallDir = $true',[System.StringComparison]::Ordinal)
$createdStartMenuFlag = $installer.IndexOf('$createdStartMenu = $true',[System.StringComparison]::Ordinal)
$backupRootCreation = $installer.IndexOf('New-Item -ItemType Directory -Path $backupRoot',[System.StringComparison]::Ordinal)
$firstPackageCopy = $installer.IndexOf('Copy-Item -LiteralPath $source',[System.StringComparison]::Ordinal)
$backupInstallCopy = $installer.IndexOf('Copy-DirectoryContents -SourcePath $installDir -DestinationPath $installBackup',[System.StringComparison]::Ordinal)
$backupStartMenuCopy = $installer.IndexOf('Copy-DirectoryContents -SourcePath $startMenu -DestinationPath $startMenuBackup',[System.StringComparison]::Ordinal)
$transactionStart = $installer.IndexOf('$transactionStarted = $true',[System.StringComparison]::Ordinal)
$rollbackStart = $installer.IndexOf('$installFailure = $_',[System.StringComparison]::Ordinal)
$rollbackStartMenu = $installer.IndexOf('if ($hadExistingStartMenu)', $rollbackStart,[System.StringComparison]::Ordinal)
$rollbackInstallDir = $installer.IndexOf('if ($hadExistingInstallDir)', $rollbackStartMenu,[System.StringComparison]::Ordinal)
$backupRetained = $installer.IndexOf('The backup was retained at:',[System.StringComparison]::Ordinal)
$installerBackupCleanup = $installer.IndexOf('Remove-Item -LiteralPath $backupRoot -Recurse -Force -ErrorAction Stop',[System.StringComparison]::Ordinal)
$wshNullAssignment = $installer.IndexOf('$wsh = $null',[System.StringComparison]::Ordinal)
$installerTryStart = $installer.IndexOf('try {',$wshNullAssignment,[System.StringComparison]::Ordinal)
$mutexCreation = $installer.IndexOf('[System.Threading.Mutex]::new($false, $installerMutexName)',[System.StringComparison]::Ordinal)
$mutexAcquire = $installer.IndexOf('$installerMutex.WaitOne(0)',[System.StringComparison]::Ordinal)
$mutexBusyFailure = $installer.IndexOf('Another MultiInstance Guard installation or upgrade is already running.',[System.StringComparison]::Ordinal)
$existingInstallCheck = $installer.IndexOf('$hadExistingInstallDir = Test-Path',[System.StringComparison]::Ordinal)
$mutexRelease = $installer.IndexOf('$installerMutex.ReleaseMutex()',[System.StringComparison]::Ordinal)
$mutexDispose = $installer.IndexOf('$installerMutex.Dispose()',[System.StringComparison]::Ordinal)
$installerAbandonedCatch = $installer.IndexOf('catch [System.Threading.AbandonedMutexException]',[System.StringComparison]::Ordinal)
$installerAbandonedAbort = $installer.IndexOf('Installation aborted because the previous installer left an abandoned lock.',[System.StringComparison]::Ordinal)
Assert-Contract (
    $installer.Contains('$systemDirectory = [string][System.Environment]::SystemDirectory') -and
    $installer.Contains('$appDataRoot = [string]$env:APPDATA') -and
    $installer.Contains('$localAppDataRoot = [string]$env:LOCALAPPDATA') -and
    $installer.Contains('[IO.Path]::IsPathRooted($systemDirectory)') -and
    $installer.Contains('[IO.Path]::IsPathRooted($appDataRoot)') -and
    $installer.Contains('[IO.Path]::IsPathRooted($localAppDataRoot)') -and
    $installer.Contains('$powerShellExe = Join-Path $systemDirectory') -and
    $installer.Contains('WindowsPowerShell\v1.0\powershell.exe') -and
    -not $installer.Contains('$env:SystemRoot') -and
    $installer.Contains('$startMenu = Join-Path $appDataRoot') -and
    $installer.Contains('$installDir = Join-Path $localAppDataRoot') -and
    $systemRootValidation -ge 0 -and
    $appDataValidation -gt $systemRootValidation -and
    $localAppDataValidation -gt $appDataValidation -and
    $powerShellValidation -gt $localAppDataValidation -and
    $wshCreation -gt $powerShellValidation -and
    $backupRootCreation -gt $wshCreation -and
    $backupInstallCopy -gt $backupRootCreation -and
    $installFolderCreation -gt $transactionStart -and
    $createdInstallDirFlag -gt $transactionStart -and
    $createdInstallDirFlag -lt $installFolderCreation -and
    $startMenuCreation -gt $installFolderCreation -and
    $createdStartMenuFlag -gt $installFolderCreation -and
    $createdStartMenuFlag -lt $startMenuCreation -and
    $backupInstallCopy -gt $wshCreation -and
    $backupStartMenuCopy -gt $backupInstallCopy -and
    $transactionStart -gt $backupStartMenuCopy -and
    $firstPackageCopy -gt $transactionStart -and
    $rollbackStart -gt $firstPackageCopy -and
    $rollbackStartMenu -gt $rollbackStart -and
    $rollbackInstallDir -gt $rollbackStartMenu -and
    $backupRetained -gt $rollbackInstallDir -and
    $installer.Contains('function Copy-DirectoryContents {') -and
    $installer.Contains('Get-ChildItem -LiteralPath $SourcePath -Force') -and
    $installer.Contains('Copy-Item -LiteralPath $item.FullName -Destination $DestinationPath -Recurse -Force') -and
    $installer.Contains('$hadExistingInstallDir = Test-Path') -and
    $installer.Contains('$hadExistingStartMenu = Test-Path') -and
    $installer.Contains('$backupRoot = Join-Path ([IO.Path]::GetTempPath())') -and
    $installer.Contains('$installBackup = Join-Path $backupRoot') -and
    $installer.Contains('$startMenuBackup = Join-Path $backupRoot') -and
    $installer.Contains('$installBackupComplete = $true') -and
    $installer.Contains('$startMenuBackupComplete = $true') -and
    $installer.Contains('Copy-DirectoryContents -SourcePath $startMenuBackup -DestinationPath $startMenu') -and
    $installer.Contains('Copy-DirectoryContents -SourcePath $installBackup -DestinationPath $installDir') -and
    $installer.Contains('$createdInstallDir = $false') -and
    $installer.Contains('$createdStartMenu = $false') -and
    $installer.Contains('The backup was retained at: {2}') -and
    $installer.Contains('Remove-Item -LiteralPath $backupRoot -Recurse -Force -ErrorAction Stop')
) 'Installer validates prerequisites, backs up existing folders, restores them on upgrade failure, and cleans up first-install folders'

Assert-Contract (
    $installer.Contains('[System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value') -and
    $installer.Contains('Global\MultiInstanceGuardInstaller-') -and
    $installer.Contains('catch [System.Threading.AbandonedMutexException]') -and
    $wshNullAssignment -ge 0 -and
    $installerTryStart -gt $wshNullAssignment -and
    $mutexCreation -gt $installerTryStart -and
    $mutexAcquire -gt $mutexCreation -and
    $mutexBusyFailure -gt $mutexAcquire -and
    $installerAbandonedCatch -gt $mutexAcquire -and
    $installerAbandonedAbort -gt $installerAbandonedCatch -and
    $installerAbandonedAbort -lt $existingInstallCheck -and
    $existingInstallCheck -gt $mutexBusyFailure -and
    $mutexRelease -gt $rollbackStart -and
    $mutexRelease -gt $installerBackupCleanup -and
    $mutexDispose -gt $mutexRelease
) 'Concurrent installation attempts for one Windows user are serialized before destination checks and the mutex is released'

$uninstallerMutexCreation = $uninstaller.IndexOf('[System.Threading.Mutex]::new($false, $uninstallerMutexName)',[System.StringComparison]::Ordinal)
$uninstallerMutexName = $uninstaller.IndexOf("'Global\MultiInstanceGuardInstaller-' + `$uninstallerUserSid",[System.StringComparison]::Ordinal)
$uninstallerMutexAcquire = $uninstaller.IndexOf('$uninstallerMutex.WaitOne(0)',[System.StringComparison]::Ordinal)
$uninstallerMutexBusyFailure = $uninstaller.IndexOf('Another MultiInstance Guard installation, upgrade or uninstallation is already running.',[System.StringComparison]::Ordinal)
$uninstallerTaskInspection = $uninstaller.IndexOf('$taskExists = Test-ScheduledTaskExists -TaskName $task',[System.StringComparison]::Ordinal)
$uninstallerStartMenuRemoval = $uninstaller.IndexOf('Remove-Item -LiteralPath $startMenu',[System.StringComparison]::Ordinal)
$uninstallerInstallFolderRemoval = $uninstaller.IndexOf('Remove-Item -LiteralPath $installDir',[System.StringComparison]::Ordinal)
$uninstallerMutexRelease = $uninstaller.IndexOf('$uninstallerMutex.ReleaseMutex()',[System.StringComparison]::Ordinal)
$uninstallerMutexDispose = $uninstaller.IndexOf('$uninstallerMutex.Dispose()',[System.StringComparison]::Ordinal)
Assert-Contract (
    $uninstaller.Contains('[System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value') -and
    $uninstallerMutexName -ge 0 -and
    $uninstallerMutexCreation -gt $uninstallerMutexName -and
    $uninstallerMutexAcquire -gt $uninstallerMutexCreation -and
    $uninstallerMutexBusyFailure -gt $uninstallerMutexAcquire -and
    $uninstallerTaskInspection -gt $uninstallerMutexBusyFailure -and
    $uninstallerStartMenuRemoval -gt $uninstallerTaskInspection -and
    $uninstallerInstallFolderRemoval -gt $uninstallerStartMenuRemoval -and
    $uninstallerMutexRelease -gt $uninstallerInstallFolderRemoval -and
    $uninstallerMutexDispose -gt $uninstallerMutexRelease
) 'Installer and uninstaller share the same per-user mutex; uninstallation checks lock ownership before Task Scheduler inspection and releases it afterwards'


Assert-Contract ($uninstaller.Contains('Start-Process -FilePath $taskExe') -and $uninstaller.Contains('-Verb RunAs -Wait -PassThru')) 'Only scheduled-task removal is elevated through UAC'
$elevationStart = $uninstaller.IndexOf('Start-Process -FilePath $taskExe',[System.StringComparison]::Ordinal)
$uacFailureThrow = $uninstaller.IndexOf("throw 'Uninstallation cancelled because scheduled-task removal was not authorized.'",$elevationStart,[System.StringComparison]::Ordinal)
$startMenuRemoval = $uninstaller.IndexOf('Remove-Item -LiteralPath $startMenu',[System.StringComparison]::Ordinal)
$installFolderRemoval = $uninstaller.IndexOf('Remove-Item -LiteralPath $installDir',[System.StringComparison]::Ordinal)
Assert-Contract (
    $elevationStart -ge 0 -and
    $uacFailureThrow -gt $elevationStart -and
    $startMenuRemoval -gt $uacFailureThrow -and
    $installFolderRemoval -gt $startMenuRemoval
) 'UAC cancellation exits before either profile-specific folder is deleted'
Assert-Contract (
    $uninstaller.Contains('[IO.Path]::IsPathRooted($systemDirectory)') -and
    $uninstaller.Contains('$appDataRoot = [string]$env:APPDATA') -and
    $uninstaller.Contains('$localAppDataRoot = [string]$env:LOCALAPPDATA') -and
    $uninstaller.Contains('$startMenu = Join-Path $appDataRoot') -and
    $uninstaller.Contains('$installDir = Join-Path $localAppDataRoot')
) 'Profile-specific paths are derived from the validated original-user environment'
Assert-Contract ($uninstaller.Contains('Administrator permission was not granted') -and $uninstaller.Contains('application and user files were left in place')) 'Cancelling task-removal UAC leaves application files intact'
Assert-Contract ($uninstaller.Contains("Read-Host 'Type OUI to continue'")) 'Uninstallation requires explicit confirmation'
Assert-Contract ($uninstaller.Contains("`$taskFolder = `$taskService.GetFolder('\')")) 'The Task Scheduler root folder is resolved with a single separator'
Assert-Contract (
    $uninstaller.Contains("New-Object -ComObject 'Schedule.Service'") -and
    $uninstaller.Contains('$taskService.Connect()') -and
    $uninstaller.Contains('$taskFolder.GetTasks(1)') -and
    $uninstaller.Contains('[StringComparison]::OrdinalIgnoreCase')
) 'Scheduled task inventory uses the Task Scheduler COM API'
Assert-Contract (
    $uninstaller.Contains('$systemDirectory = [string][System.Environment]::SystemDirectory') -and
    $uninstaller.Contains("Join-Path $systemDirectory 'schtasks.exe'") -and
    $uninstaller.Contains('& $taskExe /Delete') -and
    -not $uninstaller.Contains('$env:SystemRoot') -and
    -not $uninstaller.Contains('$systemRoot') -and
    -not $uninstaller.Contains('& schtasks.exe')
) 'Both task deletion attempts use the OS-provided system directory, independent of the inherited SystemRoot and PATH'

$taskInventoryStart = $uninstaller.IndexOf('$taskFolder.GetTasks(1)',[System.StringComparison]::Ordinal)
$taskInventoryFailure = $uninstaller.IndexOf('Could not inspect scheduled task',[System.StringComparison]::Ordinal)
$taskExeAssignment = $uninstaller.IndexOf('$taskExe = Join-Path $systemDirectory', [System.StringComparison]::Ordinal)
$taskExeValidation = $uninstaller.IndexOf('Test-Path -LiteralPath $taskExe -PathType Leaf', $taskExeAssignment, [System.StringComparison]::Ordinal)
$taskDeleteStart = $uninstaller.IndexOf('& $taskExe /Delete',[System.StringComparison]::Ordinal)

$systemRootValidation = $uninstaller.IndexOf('The Windows system directory could not be resolved.',[System.StringComparison]::Ordinal)
$appDataValidation = $uninstaller.IndexOf('The current user APPDATA directory could not be resolved.',[System.StringComparison]::Ordinal)
$localAppDataValidation = $uninstaller.IndexOf('The current user LOCALAPPDATA directory could not be resolved.',[System.StringComparison]::Ordinal)
$startMenuPathAssignment = $uninstaller.IndexOf('$startMenu = Join-Path $appDataRoot',[System.StringComparison]::Ordinal)
$installPathAssignment = $uninstaller.IndexOf('$installDir = Join-Path $localAppDataRoot',[System.StringComparison]::Ordinal)
Assert-Contract (
    $systemRootValidation -ge 0 -and
    $appDataValidation -gt $systemRootValidation -and
    $localAppDataValidation -gt $appDataValidation -and
    $startMenuPathAssignment -gt $localAppDataValidation -and
    $installPathAssignment -gt $startMenuPathAssignment -and
    $uninstaller.Contains('$systemDirectory = [string][System.Environment]::SystemDirectory') -and
    $uninstaller.Contains('[IO.Path]::IsPathRooted($systemDirectory)') -and
    $uninstaller.Contains('Test-Path -LiteralPath $systemDirectory -PathType Container') -and
    -not $uninstaller.Contains('$env:SystemRoot') -and
    $uninstaller.Contains('[IO.Path]::IsPathRooted($appDataRoot)') -and
    $uninstaller.Contains('[IO.Path]::IsPathRooted($localAppDataRoot)') -and
    $taskInventoryStart -gt $installPathAssignment -and
    $taskExeAssignment -gt $taskInventoryStart -and
    $taskExeValidation -gt $taskExeAssignment -and
    $taskDeleteStart -gt $taskExeValidation -and
    $startMenuRemoval -gt $taskDeleteStart -and
    $installFolderRemoval -gt $startMenuRemoval
) 'Windows and both profile removal targets are validated before task or file removal'

$taskExitCodeCheck = $uninstaller.IndexOf('$taskProcess.ExitCode -ne 0',[System.StringComparison]::Ordinal)
$taskExitFailure = $uninstaller.IndexOf('Could not remove the MultiInstanceGuard scheduled task',$taskExitCodeCheck,[System.StringComparison]::Ordinal)
Assert-Contract (
    $taskExitCodeCheck -gt $taskDeleteStart -and
    $taskExitFailure -gt $taskExitCodeCheck -and
    $startMenuRemoval -gt $taskExitFailure -and
    $installFolderRemoval -gt $taskExitFailure
) 'A non-zero elevated task-removal exit code aborts before profile folder deletion'

$postDeleteVerification = $uninstaller.IndexOf('$taskStillExists = Test-ScheduledTaskExists -TaskName $task',[System.StringComparison]::Ordinal)
$postDeleteFailure = $uninstaller.IndexOf('still exists after the deletion attempt',$postDeleteVerification,[System.StringComparison]::Ordinal)
$leaveInstallDir = $uninstaller.IndexOf('Set-Location -LiteralPath $systemDirectory',[System.StringComparison]::Ordinal)
Assert-Contract (
    $postDeleteVerification -gt $taskExitFailure -and
    $postDeleteFailure -gt $postDeleteVerification -and
    $leaveInstallDir -gt $postDeleteFailure -and
    $startMenuRemoval -gt $postDeleteFailure -and
    $installFolderRemoval -gt $postDeleteFailure
) 'The scheduled task is confirmed absent after deletion before profile folders are removed'
Assert-Contract (
    $taskInventoryStart -ge 0 -and
    $taskInventoryFailure -gt $taskInventoryStart -and
    $taskDeleteStart -gt $taskInventoryFailure -and
    $startMenuRemoval -gt $taskInventoryFailure -and
    $installFolderRemoval -gt $taskInventoryFailure
) 'Task Scheduler query failures abort before attempting task or file removal'
Assert-Contract ($uninstaller.Contains('ReleaseComObject($comObject)')) 'Task Scheduler COM references are released'
Assert-Contract ($uninstaller.Contains('Microsoft\Windows\Start Menu\Programs\MultiInstance Guard')) 'The application Start Menu group is removed'
Assert-Contract ($uninstaller.Contains('Programs\MultiInstanceGuard') -and $uninstaller.Contains('Remove-Item -LiteralPath $installDir')) 'The current-user application folder is removed'
$moveProcessWorkingDirectory = $uninstaller.IndexOf('[System.IO.Directory]::SetCurrentDirectory($systemDirectory)',[System.StringComparison]::Ordinal)
Assert-Contract (
    $leaveInstallDir -gt $uacFailureThrow -and
    $moveProcessWorkingDirectory -gt $leaveInstallDir -and
    $startMenuRemoval -gt $moveProcessWorkingDirectory -and
    $installFolderRemoval -gt $moveProcessWorkingDirectory
) 'The uninstaller leaves its installed working directory before removing profile folders'


$uninstallerMutexCreation = $uninstaller.IndexOf('[System.Threading.Mutex]::new($false, $uninstallerMutexName)',[System.StringComparison]::Ordinal)
$uninstallerMutexAcquire = $uninstaller.IndexOf('$uninstallerMutex.WaitOne(0)',[System.StringComparison]::Ordinal)
$uninstallerMutexBusy = $uninstaller.IndexOf('Another MultiInstance Guard installation, upgrade or uninstallation is already running.',[System.StringComparison]::Ordinal)
$uninstallerAbandoned = $uninstaller.IndexOf('catch [System.Threading.AbandonedMutexException]',[System.StringComparison]::Ordinal)
$uninstallerAbandonedAbort = $uninstaller.IndexOf('Uninstallation aborted because the previous operation left an abandoned lock.',[System.StringComparison]::Ordinal)
$uninstallerTaskCheck = $uninstaller.IndexOf('$taskExists = Test-ScheduledTaskExists',[System.StringComparison]::Ordinal)
$uninstallerMutexRelease = $uninstaller.IndexOf('$uninstallerMutex.ReleaseMutex()',[System.StringComparison]::Ordinal)
$uninstallerMutexDispose = $uninstaller.IndexOf('$uninstallerMutex.Dispose()',[System.StringComparison]::Ordinal)
Assert-Contract (
    $uninstaller.Contains('[System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value') -and
    $uninstaller.Contains('Global\MultiInstanceGuardInstaller-') -and
    $uninstallerMutexCreation -ge 0 -and
    $uninstallerMutexAcquire -gt $uninstallerMutexCreation -and
    $uninstallerMutexBusy -gt $uninstallerMutexAcquire -and
    $uninstallerAbandoned -gt $uninstallerMutexAcquire -and
    $uninstallerAbandonedAbort -gt $uninstallerAbandoned -and
    $uninstallerAbandonedAbort -lt $uninstallerTaskCheck -and
    $uninstallerTaskCheck -gt $uninstallerMutexBusy -and
    $uninstallerMutexRelease -gt $installFolderRemoval -and
    $uninstallerMutexDispose -gt $uninstallerMutexRelease -and
    -not $uninstaller.Contains('exit 1')
) 'Installer and uninstaller share a per-user mutex; abandoned locks fail closed and the uninstaller releases its mutex after file removal'

Assert-Contract ($uninstaller.Contains('%APPDATA%\MultiInstanceGuard') -and $uninstaller -notmatch 'Remove-Item\s+.*\$env:APPDATA') 'User settings and activity logs are preserved'


$manifestPath = Join-Path $repositoryRoot 'SHA256SUMS.txt'
$manifestLines = @(Get-Content -LiteralPath $manifestPath -ErrorAction Stop)
$shaProvider = [System.Security.Cryptography.SHA256]::Create()
try {
    foreach ($entry in @(
        [pscustomobject]@{ Path=$installerPath; Name='Install-MultiInstanceGuard.ps1' }
        [pscustomobject]@{ Path=$uninstallerPath; Name='Uninstall-MultiInstanceGuard.ps1' }
    )) {
        $manifestEntry = @(
            $manifestLines | Where-Object {
                $_ -match ('^[A-Fa-f0-9]{64}\s+' + [regex]::Escape($entry.Name) + '\s*' + '$')
            }
        )
        Assert-Contract ($manifestEntry.Count -eq 1) ("Exactly one checksum entry exists for {0}" -f $entry.Name)
        $sourceText = [System.IO.File]::ReadAllText($entry.Path)
        $sourceText = $sourceText.Replace(([string][char]13 + [string][char]10),[string][char]10)
        $encoding = New-Object System.Text.UTF8Encoding($true)
        $sourceBytes = [byte[]]($encoding.GetPreamble() + $encoding.GetBytes($sourceText))
        $actualHash = ([BitConverter]::ToString($shaProvider.ComputeHash($sourceBytes))).Replace('-','').ToLowerInvariant()
        $expectedHash = ($manifestEntry[0] -split '\s+')[0].ToLowerInvariant()
        Assert-Contract ($actualHash -eq $expectedHash) ("SHA-256 manifest matches {0}" -f $entry.Name)
    }
}
finally {
    $shaProvider.Dispose()
}

Write-Host 'All installer/uninstaller contract checks passed.' -ForegroundColor Green
