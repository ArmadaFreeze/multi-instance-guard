#requires -Version 5.1
<#
.SYNOPSIS
  Non-destructive unit tests for Windows startup-task state transitions.
.DESCRIPTION
  Extracts Set-StartupTask from the application AST and replaces the task
  scheduler, log and the schtasks invocation helper with in-memory test doubles.
  No real scheduled task is created, queried or removed.
#>
$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$applicationPath = Join-Path $repositoryRoot 'MultiInstanceGuard.ps1'
if (-not (Test-Path -LiteralPath $applicationPath -PathType Leaf)) {
    throw "Application script not found: $applicationPath"
}

$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile(
    $applicationPath,
    [ref]$tokens,
    [ref]$parseErrors
)
if ($parseErrors -and $parseErrors.Count -gt 0) {
    $details = ($parseErrors | ForEach-Object { $_.Message }) -join '; '
    throw "Application PowerShell parse failed: $details"
}

$startupFunction = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Set-StartupTask'
}, $true)
if ($null -eq $startupFunction) {
    throw 'Set-StartupTask function was not found in MultiInstanceGuard.ps1.'
}
. ([scriptblock]::Create($startupFunction.Extent.Text))

$systemExecutablePathFunction = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Get-WindowsSystemExecutablePath'
}, $true)
if ($null -eq $systemExecutablePathFunction) {
    throw 'Get-WindowsSystemExecutablePath function was not found in MultiInstanceGuard.ps1.'
}
. ([scriptblock]::Create($systemExecutablePathFunction.Extent.Text))

$script:StartupTaskName = 'MultiInstanceGuard-Test'
$script:StartupTaskTestApplicationPath = $applicationPath
$script:StartupTaskStates = @()
$script:StartupTaskStateIndex = 0
$script:StartupTaskQueryThrows = $false
$script:StartupTaskUnregisterCalls = 0
$script:StartupTaskUnregisterShouldFail = $false
$script:StartupTaskUnregisterArguments = $null
$script:StartupTaskCreateExitCode = 0
$script:StartupTaskCommandArguments = @()
$script:StartupTaskTestCount = 0
$script:StartWithWindows = $false

function Reset-StartupTaskHarness {
    param(
        [bool[]]$States = @(),
        [bool]$QueryThrows = $false,
        [bool]$UnregisterShouldFail = $false,
        [int]$CreateExitCode = 0
    )
    $script:StartupTaskStates = @($States)
    $script:StartupTaskStateIndex = 0
    $script:StartupTaskQueryThrows = $QueryThrows
    $script:StartupTaskUnregisterCalls = 0
    $script:StartupTaskUnregisterShouldFail = $UnregisterShouldFail
    $script:StartupTaskUnregisterArguments = $null
    $script:StartupTaskCreateExitCode = $CreateExitCode
    $script:StartupTaskCommandArguments = @()
}

function Test-StartupTaskExists {
    if ($script:StartupTaskQueryThrows) {
        throw 'Simulated Task Scheduler inspection failure.'
    }
    if ($script:StartupTaskStateIndex -ge $script:StartupTaskStates.Count) {
        throw 'Unexpected Task Scheduler state query.'
    }
    $state = $script:StartupTaskStates[$script:StartupTaskStateIndex]
    $script:StartupTaskStateIndex++
    return [bool]$state
}

function Unregister-ScheduledTask {
    [CmdletBinding()]
    param(
        [string]$TaskName,
        [string]$TaskPath,
        [switch]$Confirm
    )
    $script:StartupTaskUnregisterCalls++
    $script:StartupTaskUnregisterArguments = [pscustomobject]@{
        TaskName = $TaskName
        TaskPath = $TaskPath
        Confirm = [bool]$Confirm
    }
    if ($script:StartupTaskUnregisterShouldFail) {
        throw 'Simulated access denied while unregistering the task.'
    }
}

function Invoke-Schtasks {
    param([Parameter(Mandatory=$true)][string[]]$Arguments)
    $script:StartupTaskCommandArguments = @($Arguments)
    return [int]$script:StartupTaskCreateExitCode
}

function Get-ApplicationFilePath {
    return $script:StartupTaskTestApplicationPath
}

function Add-Log {
    param([string]$Message,[string]$Level = 'INFO')
}

function Assert-StartupTaskCase {
    param([bool]$Condition,[string]$Name)
    if (-not $Condition) {
        throw "FAIL: $Name"
    }
    $script:StartupTaskTestCount++
    Write-Host "PASS: $Name"
}

# 1. An already absent task is an idempotent disable operation.
Reset-StartupTaskHarness -States @($false)
$script:StartWithWindows = $true
Set-StartupTask -Enable:$false
Assert-StartupTaskCase (
    (-not $script:StartWithWindows) -and
    ($script:StartupTaskUnregisterCalls -eq 0) -and
    ($script:StartupTaskStateIndex -eq 1)
) 'An already absent task is accepted without an unregister call'

# 2. A successful removal must use the expected task identity and confirm absence.
Reset-StartupTaskHarness -States @($true,$false)
$script:StartWithWindows = $true
Set-StartupTask -Enable:$false
Assert-StartupTaskCase (
    (-not $script:StartWithWindows) -and
    ($script:StartupTaskUnregisterCalls -eq 1) -and
    ($script:StartupTaskUnregisterArguments.TaskName -eq $script:StartupTaskName) -and
    ($script:StartupTaskUnregisterArguments.TaskPath -eq '\') -and
    (-not $script:StartupTaskUnregisterArguments.Confirm) -and
    ($script:StartupTaskStateIndex -eq 2)
) 'A successful unregister is confirmed absent before the disabled state is stored'

# 3. An unregister error must propagate without changing the saved state.
Reset-StartupTaskHarness -States @($true) -UnregisterShouldFail $true
$script:StartWithWindows = $true
$unregisterFailed = $false
try { Set-StartupTask -Enable:$false } catch { $unregisterFailed = $true }
Assert-StartupTaskCase (
    $unregisterFailed -and
    $script:StartWithWindows -and
    ($script:StartupTaskUnregisterCalls -eq 1) -and
    ($script:StartupTaskStateIndex -eq 1)
) 'An unregister failure propagates and does not claim the task is disabled'

# 4. A task that remains after the unregister call must not be marked disabled.
Reset-StartupTaskHarness -States @($true,$true)
$script:StartWithWindows = $true
$taskStillPresent = $false
try { Set-StartupTask -Enable:$false } catch { $taskStillPresent = $true }
Assert-StartupTaskCase (
    $taskStillPresent -and
    $script:StartWithWindows -and
    ($script:StartupTaskUnregisterCalls -eq 1) -and
    ($script:StartupTaskStateIndex -eq 2)
) 'A task that remains present after unregister is not marked disabled'

# 5. An inspection failure must not be interpreted as an absent task.
Reset-StartupTaskHarness -QueryThrows $true
$script:StartWithWindows = $true
$queryFailed = $false
try { Set-StartupTask -Enable:$false } catch { $queryFailed = $true }
Assert-StartupTaskCase (
    $queryFailed -and
    $script:StartWithWindows -and
    ($script:StartupTaskUnregisterCalls -eq 0)
) 'A Task Scheduler inspection failure is propagated without changing state'

# 6. Creation succeeds only when the command succeeds and the task is then visible.
# The registered executable must come from the OS system directory, not PSHOME/PATH.
$expectedTaskPowerShell = Join-Path ([System.Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
$expectedTaskRun = '"{0}" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{1}" -StartMinimized' -f $expectedTaskPowerShell, $applicationPath
Reset-StartupTaskHarness -States @($false,$true) -CreateExitCode 0
$script:StartWithWindows = $false
Set-StartupTask -Enable:$true
Assert-StartupTaskCase (
    $script:StartWithWindows -and
    ($script:StartupTaskStateIndex -eq 2) -and
    ($script:StartupTaskCommandArguments.Count -gt 4) -and
    ($script:StartupTaskCommandArguments[0] -eq '/Create') -and
    ($script:StartupTaskCommandArguments[3] -eq '/TR') -and
    ($script:StartupTaskCommandArguments[4] -eq $expectedTaskRun)
) 'A successful create command is followed by a positive task-existence check'

# 7. A non-zero create result must propagate and leave the state disabled.
Reset-StartupTaskHarness -States @($false) -CreateExitCode 5
$script:StartWithWindows = $false
$createFailed = $false
try { Set-StartupTask -Enable:$true } catch { $createFailed = $_.Exception.Message -like '*code 5*' }
Assert-StartupTaskCase (
    $createFailed -and
    (-not $script:StartWithWindows) -and
    ($script:StartupTaskStateIndex -eq 1)
) 'A non-zero create result propagates and does not enable the stored state'

# 8. A successful create command without an observable task is still a failure.
Reset-StartupTaskHarness -States @($false,$false) -CreateExitCode 0
$script:StartWithWindows = $false
$createNotVisible = $false
try { Set-StartupTask -Enable:$true } catch { $createNotVisible = $true }
Assert-StartupTaskCase (
    $createNotVisible -and
    (-not $script:StartWithWindows) -and
    ($script:StartupTaskStateIndex -eq 2)
) 'A created task must become visible before startup is marked enabled'

# 9. An inherited SystemRoot containing a fake schtasks.exe must not influence
# the executable path returned from the OS system-directory API.
$originalSystemRoot = $env:SystemRoot
$fakeSystemRoot = Join-Path ([IO.Path]::GetTempPath()) ('MultiInstanceGuard-FakeSystemRoot-' + [Guid]::NewGuid().ToString('N'))
$fakeSystemDirectory = Join-Path $fakeSystemRoot 'System32'
$fakeTaskExe = Join-Path $fakeSystemDirectory 'schtasks.exe'
try {
    New-Item -ItemType Directory -Path $fakeSystemDirectory -Force | Out-Null
    [IO.File]::WriteAllText($fakeTaskExe, 'This is a decoy, not a Windows executable.')
    $env:SystemRoot = $fakeSystemRoot
    $resolvedTaskExe = Get-WindowsSystemExecutablePath -FileName 'schtasks.exe'
    $expectedTaskExe = Join-Path ([System.Environment]::SystemDirectory) 'schtasks.exe'
    Assert-StartupTaskCase (
        (Test-Path -LiteralPath $fakeTaskExe -PathType Leaf) -and
        ($resolvedTaskExe -eq $expectedTaskExe) -and
        ($resolvedTaskExe -ne $fakeTaskExe) -and
        ($resolvedTaskExe.StartsWith([System.Environment]::SystemDirectory,[StringComparison]::OrdinalIgnoreCase))
    ) 'A spoofed SystemRoot with a decoy schtasks.exe cannot redirect the OS-resolved executable path'
}
finally {
    $env:SystemRoot = $originalSystemRoot
    if (Test-Path -LiteralPath $fakeSystemRoot -PathType Container) {
        Remove-Item -LiteralPath $fakeSystemRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($script:StartupTaskTestCount -ne 9) {
    throw "Expected 9 startup-task tests, got $script:StartupTaskTestCount."
}
Write-Host 'All 9 mocked startup-task behavior tests passed.' -ForegroundColor Green
