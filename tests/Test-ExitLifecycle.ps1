#requires -Version 5.1
[CmdletBinding()]
param()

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

function Get-ApplicationFunctionAst {
    param([string]$Name)
    $functionAst = $ast.Find({
        param($node)
        ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
            ($node.Name -eq $Name)
    }, $true)
    if ($null -eq $functionAst) {
        throw ("Function not found in MultiInstanceGuard.ps1: {0}" -f $Name)
    }
    return $functionAst
}

$scanAdmissionAst = Get-ApplicationFunctionAst -Name 'Test-ScanAdmission'
$trayGestureAst = Get-ApplicationFunctionAst -Name 'Test-TrayRestoreGesture'
$queuedActionAst = Get-ApplicationFunctionAst -Name 'New-QueuedUiCallback'
. ([scriptblock]::Create($scanAdmissionAst.Extent.Text))
. ([scriptblock]::Create($trayGestureAst.Extent.Text))
. ([scriptblock]::Create($queuedActionAst.Extent.Text))

function Assert-ExitLifecycleCase {
    param([bool]$Condition,[string]$Description)
    if (-not $Condition) {
        throw ("FAIL: {0}" -f $Description)
    }
    Write-Host ("PASS: {0}" -f $Description)
}

# The scan-admission decision must reject shutdown before a runspace can start.
Assert-ExitLifecycleCase (
    -not (Test-ScanAdmission -ExitRequested $true)
) 'A process scan is refused after ExitRequested becomes true'
Assert-ExitLifecycleCase (
    (Test-ScanAdmission -ExitRequested $false)
) 'A process scan remains admissible before shutdown begins'

# Model an action that was already queued before ExitRequested changed. Create
# the real delegate first, then flip the referenced flag before invoking it.
$script:ExitRequested = $false
$script:QueuedActionInvoked = $false
$queuedCallback = New-QueuedUiCallback -Action {
    $script:QueuedActionInvoked = $true
}
$script:ExitRequested = $true
$queuedCallback.Invoke()
Assert-ExitLifecycleCase (
    -not $script:QueuedActionInvoked
) 'A previously queued dispatcher delegate is ignored after shutdown begins'

$script:ExitRequested = $false
$script:QueuedActionInvoked = $false
$allowedCallback = New-QueuedUiCallback -Action {
    $script:QueuedActionInvoked = $true
}
$allowedCallback.Invoke()
Assert-ExitLifecycleCase (
    $script:QueuedActionInvoked
) 'A queued dispatcher delegate still runs during normal application lifetime'

# The two gesture preferences are independent: a double-click must not be
# treated as a single-click restoration, and right-button gestures are ignored.
Assert-ExitLifecycleCase (
    (Test-TrayRestoreGesture -Gesture SingleClick -IsLeftButton $true -RestoreOnTrayClick $true -RestoreOnTrayDoubleClick $false)
) 'A left single-click follows its own enabled preference'
Assert-ExitLifecycleCase (
    -not (Test-TrayRestoreGesture -Gesture SingleClick -IsLeftButton $true -RestoreOnTrayClick $false -RestoreOnTrayDoubleClick $true)
) 'A left single-click is not enabled by the double-click preference'
Assert-ExitLifecycleCase (
    -not (Test-TrayRestoreGesture -Gesture DoubleClick -IsLeftButton $true -RestoreOnTrayClick $true -RestoreOnTrayDoubleClick $false)
) 'A left double-click is not enabled by the single-click preference'
Assert-ExitLifecycleCase (
    (Test-TrayRestoreGesture -Gesture DoubleClick -IsLeftButton $true -RestoreOnTrayClick $false -RestoreOnTrayDoubleClick $true)
) 'A left double-click follows its own enabled preference'
Assert-ExitLifecycleCase (
    -not (Test-TrayRestoreGesture -Gesture SingleClick -IsLeftButton $false -RestoreOnTrayClick $true -RestoreOnTrayDoubleClick $true)
) 'A right single-click never requests window restoration'
Assert-ExitLifecycleCase (
    -not (Test-TrayRestoreGesture -Gesture DoubleClick -IsLeftButton $false -RestoreOnTrayClick $true -RestoreOnTrayDoubleClick $true)
) 'A right double-click never requests window restoration'

# Tie the pure decisions to their production call sites. In particular, keep
# the scan gate before Busy/RunspaceFactory and the callback gate inside the
# delegate that is passed to Dispatcher.BeginInvoke.
$scanFunction = Get-ApplicationFunctionAst -Name 'Invoke-GuardScan'
$scanBody = $scanFunction.Extent.Text
$scanGateIndex = $scanBody.IndexOf('Test-ScanAdmission -ExitRequested ([bool]$script:ExitRequested)',[StringComparison]::Ordinal)
$busyCheckIndex = $scanBody.IndexOf('if ($script:Busy)',[StringComparison]::Ordinal)
$runspaceIndex = $scanBody.IndexOf('CreateRunspace()',[StringComparison]::Ordinal)
Assert-ExitLifecycleCase (
    $scanGateIndex -ge 0 -and
    $busyCheckIndex -gt $scanGateIndex -and
    $runspaceIndex -gt $scanGateIndex
) 'The shutdown admission gate precedes scan state changes and runspace creation'

$queueFunction = Get-ApplicationFunctionAst -Name 'Queue-UiAction'
$queueBody = $queueFunction.Extent.Text
$queuedGuardIndex = $queueBody.IndexOf('New-QueuedUiCallback -Action $Action',[StringComparison]::Ordinal)
$beginInvokeIndex = $queueBody.IndexOf('$dispatcher.BeginInvoke($callback',[StringComparison]::Ordinal)
Assert-ExitLifecycleCase (
    $queuedGuardIndex -ge 0 -and
    $beginInvokeIndex -gt $queuedGuardIndex
) 'Queue-UiAction wraps the deferred delegate with an execution-time shutdown check'

# A real window close (when minimize-to-tray is disabled) must also mark
# shutdown before stopping timers. The hide-to-tray branch must still return
# without setting ExitRequested.
$applicationContent = [System.IO.File]::ReadAllText($applicationPath)
$closingStart = $applicationContent.IndexOf('$script:Window.Add_Closing({',[StringComparison]::Ordinal)
$closedStart = $applicationContent.IndexOf('$script:Window.Add_Closed({',$closingStart,[StringComparison]::Ordinal)
Assert-ExitLifecycleCase (
    $closingStart -ge 0 -and $closedStart -gt $closingStart
) 'The WPF Closing handler is present and can be inspected'
$closingBody = $applicationContent.Substring($closingStart,$closedStart - $closingStart)
$cancelReturnIndex = $closingBody.IndexOf('return',[StringComparison]::Ordinal)
$closeExitFlagIndex = $closingBody.IndexOf('$script:ExitRequested = $true',[StringComparison]::Ordinal)
$closeTimerStopIndex = $closingBody.IndexOf('$script:Timer.Stop()',[StringComparison]::Ordinal)
$closePollStopIndex = $closingBody.IndexOf('$script:ScanPollTimer.Stop()',[StringComparison]::Ordinal)
Assert-ExitLifecycleCase (
    $cancelReturnIndex -ge 0 -and
    $closeExitFlagIndex -gt $cancelReturnIndex -and
    $closeTimerStopIndex -gt $closeExitFlagIndex -and
    $closePollStopIndex -gt $closeExitFlagIndex
) 'A direct window close marks shutdown after the minimize-to-tray return and before stopping timers'

Write-Host 'All exit lifecycle regression tests passed.' -ForegroundColor Green
