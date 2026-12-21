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
$installerBatchPath = Join-Path $repositoryRoot 'Install-MultiInstanceGuard.bat'
$uninstallerBatchPath = Join-Path $repositoryRoot 'Uninstall-MultiInstanceGuard.bat'
$installer = [System.IO.File]::ReadAllText($installerPath)
$uninstaller = [System.IO.File]::ReadAllText($uninstallerPath)
$installerBatch = [System.IO.File]::ReadAllText($installerBatchPath)
$uninstallerBatch = [System.IO.File]::ReadAllText($uninstallerBatchPath)

Assert-Contract ($installer.Contains('$env:LOCALAPPDATA') -and $installer.Contains('Programs\MultiInstanceGuard')) 'Installation is scoped to the current user LocalAppData'
Assert-Contract ($installer.Contains("'Uninstall-MultiInstanceGuard.ps1'") -and $installer.Contains("'Uninstall-MultiInstanceGuard.bat'")) 'The installed package includes both uninstaller entry points'
Assert-Contract ($installer.Contains('Désinstaller MultiInstance Guard.lnk')) 'A Start Menu uninstaller shortcut is created'
Assert-Contract ($installer.Contains('$uninstallShortcut.TargetPath = $powerShellExe')) 'The uninstaller shortcut launches Windows PowerShell'
Assert-Contract ($installer.Contains('Uninstall-MultiInstanceGuard.ps1') -and $installer.Contains('$uninstallShortcut.WorkingDirectory = $installDir')) 'The Start Menu uninstaller targets the installed script and directory'
Assert-Contract ($installerBatch.Contains('Install-MultiInstanceGuard.ps1')) 'The installer batch file invokes the PowerShell installer'
Assert-Contract ($uninstallerBatch.Contains('Uninstall-MultiInstanceGuard.ps1')) 'The uninstaller batch file invokes the PowerShell uninstaller'

Assert-Contract ($uninstaller.Contains('Start-Process -FilePath $taskExe') -and $uninstaller.Contains('-Verb RunAs -Wait -PassThru')) 'Only scheduled-task removal is elevated through UAC'
$elevationStart = $uninstaller.IndexOf('Start-Process -FilePath $taskExe',[System.StringComparison]::Ordinal)
$uacFailureExit = $uninstaller.IndexOf('exit 1',$elevationStart,[System.StringComparison]::Ordinal)
$startMenuRemoval = $uninstaller.IndexOf('Remove-Item -LiteralPath $startMenu',[System.StringComparison]::Ordinal)
$installFolderRemoval = $uninstaller.IndexOf('Remove-Item -LiteralPath $installDir',[System.StringComparison]::Ordinal)
Assert-Contract (
    $elevationStart -ge 0 -and
    $uacFailureExit -gt $elevationStart -and
    $startMenuRemoval -gt $uacFailureExit -and
    $installFolderRemoval -gt $startMenuRemoval
) 'UAC cancellation exits before either profile-specific folder is deleted'
Assert-Contract ($uninstaller.Contains('$startMenu = Join-Path $env:APPDATA') -and $uninstaller.Contains('$installDir = Join-Path $env:LOCALAPPDATA')) 'Profile-specific paths are resolved in the original user session'
Assert-Contract ($uninstaller.Contains('Administrator permission was not granted') -and $uninstaller.Contains('application and user files were left in place')) 'Cancelling task-removal UAC leaves application files intact'
Assert-Contract ($uninstaller.Contains("Read-Host 'Type OUI to continue'")) 'Uninstallation requires explicit confirmation'
Assert-Contract (
    $uninstaller.Contains("New-Object -ComObject 'Schedule.Service'") -and
    $uninstaller.Contains('$taskService.Connect()') -and
    $uninstaller.Contains('$taskFolder.GetTasks(1)') -and
    $uninstaller.Contains('[StringComparison]::OrdinalIgnoreCase')
) 'Scheduled task inventory uses the Task Scheduler COM API'
Assert-Contract ($uninstaller.Contains('schtasks.exe /Delete')) 'The optional logon task is removed'

$taskInventoryStart = $uninstaller.IndexOf('$taskFolder.GetTasks(1)',[System.StringComparison]::Ordinal)
$taskInventoryFailure = $uninstaller.IndexOf('Could not inspect scheduled task',[System.StringComparison]::Ordinal)
$taskDeleteStart = $uninstaller.IndexOf('& schtasks.exe /Delete',[System.StringComparison]::Ordinal)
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
$leaveInstallDir = $uninstaller.IndexOf('Set-Location -LiteralPath $systemRoot',[System.StringComparison]::Ordinal)
$moveProcessWorkingDirectory = $uninstaller.IndexOf('[System.IO.Directory]::SetCurrentDirectory($systemRoot)',[System.StringComparison]::Ordinal)
Assert-Contract (
    $leaveInstallDir -gt $uacFailureExit -and
    $moveProcessWorkingDirectory -gt $leaveInstallDir -and
    $startMenuRemoval -gt $moveProcessWorkingDirectory -and
    $installFolderRemoval -gt $moveProcessWorkingDirectory
) 'The uninstaller leaves its installed working directory before removing profile folders'
$leaveInstallDir = $uninstaller.IndexOf('Set-Location -LiteralPath $systemRoot',[System.StringComparison]::Ordinal)
$moveProcessWorkingDirectory = $uninstaller.IndexOf('[System.IO.Directory]::SetCurrentDirectory($systemRoot)',[System.StringComparison]::Ordinal)
Assert-Contract (
    $leaveInstallDir -gt $uacFailureExit -and
    $moveProcessWorkingDirectory -gt $leaveInstallDir -and
    $startMenuRemoval -gt $moveProcessWorkingDirectory -and
    $installFolderRemoval -gt $moveProcessWorkingDirectory
) 'The uninstaller leaves its installed working directory before removing profile folders'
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
