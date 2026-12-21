#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$task = 'MultiInstanceGuard'

function Test-StartupTaskExists {
    # Query the Task Scheduler API so an inspection failure cannot be mistaken
    # for an absent task. The installer registers this task in the root folder.
    $scheduler = $null
    $rootFolder = $null
    $tasks = $null
    try {
        $scheduler = New-Object -ComObject 'Schedule.Service' -ErrorAction Stop
        $scheduler.Connect()
        $rootFolder = $scheduler.GetFolder('\')
        $tasks = $rootFolder.GetTasks(1)
        for ($index = 1; $index -le [int]$tasks.Count; $index++) {
            $registeredTask = $null
            try {
                $registeredTask = $tasks.Item($index)
                if ([string]::Equals([string]$registeredTask.Name,$task,[StringComparison]::OrdinalIgnoreCase)) {
                    return $true
                }
            } finally {
                if ($null -ne $registeredTask) {
                    try {
                        if ([System.Runtime.InteropServices.Marshal]::IsComObject($registeredTask)) {
                            [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($registeredTask)
                        }
                    } catch { }
                }
            }
        }
        return $false
    } catch {
        throw ("Impossible de vérifier la tâche planifiée avant désinstallation : {0}" -f $_.Exception.Message)
    } finally {
        foreach ($comObject in @($tasks,$rootFolder,$scheduler)) {
            if ($null -ne $comObject) {
                try {
                    if ([System.Runtime.InteropServices.Marshal]::IsComObject($comObject)) {
                        [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($comObject)
                    }
                } catch { }
            }
        }
    }
}

# Do not remove the files while a registered logon task may still target them.
$taskExists = Test-StartupTaskExists
if ($taskExists) {
    Import-Module ScheduledTasks -ErrorAction Stop
    Unregister-ScheduledTask -TaskName $task -TaskPath '\' -Confirm:$false -ErrorAction Stop
}
if (Test-StartupTaskExists) {
    throw 'La tâche de démarrage existe toujours ; désinstallation interrompue pour éviter une tâche orpheline.'
}

$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\MultiInstance Guard'
if (Test-Path -LiteralPath $startMenu) { Remove-Item -LiteralPath $startMenu -Recurse -Force }
$installDir = Join-Path $env:LOCALAPPDATA 'Programs\MultiInstanceGuard'
if (Test-Path -LiteralPath $installDir) { Remove-Item -LiteralPath $installDir -Recurse -Force }
Write-Host 'Application removed. Your settings and activity log in %APPDATA%\MultiInstanceGuard were kept.' -ForegroundColor Green
