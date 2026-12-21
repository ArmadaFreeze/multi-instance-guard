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
$queuedActionAst = Get-ApplicationFunctionAst -Name 'Invoke-QueuedUiAction'
. ([scriptblock]::Create($scanAdmissionAst.Extent.Text))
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

# Model an action that was already queued before ExitRequested changed. The
# dispatcher callback must evaluate the flag again when the action is invoked.
$script:QueuedActionInvoked = $false
$blockedActionResult = Invoke-QueuedUiAction -Action {
    $script:QueuedActionInvoked = $true
} -ExitRequested $true
Assert-ExitLifecycleCase (
    (-not $blockedActionResult) -and (-not $script:QueuedActionInvoked)
) 'A previously queued dispatcher action is ignored after shutdown begins'

$allowedActionResult = Invoke-QueuedUiAction -Action {
    $script:QueuedActionInvoked = $true
} -ExitRequested $false
Assert-ExitLifecycleCase (
    $allowedActionResult -and $script:QueuedActionInvoked
) 'A queued dispatcher action still runs during normal application lifetime'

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
$queuedGuardIndex = $queueBody.IndexOf('Invoke-QueuedUiAction -Action $Action -ExitRequested ([bool]$script:ExitRequested)',[StringComparison]::Ordinal)
$beginInvokeIndex = $queueBody.IndexOf('$dispatcher.BeginInvoke($callback',[StringComparison]::Ordinal)
Assert-ExitLifecycleCase (
    $queuedGuardIndex -ge 0 -and
    $beginInvokeIndex -gt $queuedGuardIndex
) 'Queue-UiAction wraps the deferred delegate with an execution-time shutdown check'

Write-Host 'All exit lifecycle regression tests passed.' -ForegroundColor Green
