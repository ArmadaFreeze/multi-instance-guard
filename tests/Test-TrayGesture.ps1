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

$gestureFunction = $ast.Find({
    param($node)
    ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
        ($node.Name -eq 'Test-TrayRestoreGesture')
}, $true)
if ($null -eq $gestureFunction) {
    throw 'Test-TrayRestoreGesture was not found in MultiInstanceGuard.ps1.'
}
. ([scriptblock]::Create($gestureFunction.Extent.Text))

function Assert-TrayGestureCase {
    param([bool]$Condition,[string]$Description)
    if (-not $Condition) {
        throw ("FAIL: {0}" -f $Description)
    }
    $script:TrayGestureTestCount++
    Write-Host ("PASS: {0}" -f $Description)
}

$script:TrayGestureTestCount = 0

$cases = @(
    [pscustomobject]@{
        Name = 'A left single-click restores when its preference is enabled'
        Gesture = 'SingleClick'; IsLeftButton = $true
        RestoreOnTrayClick = $true; RestoreOnTrayDoubleClick = $false
        Expected = $true
    }
    [pscustomobject]@{
        Name = 'A left single-click does not restore when its preference is disabled'
        Gesture = 'SingleClick'; IsLeftButton = $true
        RestoreOnTrayClick = $false; RestoreOnTrayDoubleClick = $true
        Expected = $false
    }
    [pscustomobject]@{
        Name = 'A left double-click restores when its preference is enabled'
        Gesture = 'DoubleClick'; IsLeftButton = $true
        RestoreOnTrayClick = $false; RestoreOnTrayDoubleClick = $true
        Expected = $true
    }
    [pscustomobject]@{
        Name = 'A left double-click does not inherit the single-click preference'
        Gesture = 'DoubleClick'; IsLeftButton = $true
        RestoreOnTrayClick = $true; RestoreOnTrayDoubleClick = $false
        Expected = $false
    }
    [pscustomobject]@{
        Name = 'A right single-click never restores the window'
        Gesture = 'SingleClick'; IsLeftButton = $false
        RestoreOnTrayClick = $true; RestoreOnTrayDoubleClick = $true
        Expected = $false
    }
    [pscustomobject]@{
        Name = 'A right double-click never restores the window'
        Gesture = 'DoubleClick'; IsLeftButton = $false
        RestoreOnTrayClick = $true; RestoreOnTrayDoubleClick = $true
        Expected = $false
    }
    [pscustomobject]@{
        Name = 'Disabling both restore preferences suppresses a single-click'
        Gesture = 'SingleClick'; IsLeftButton = $true
        RestoreOnTrayClick = $false; RestoreOnTrayDoubleClick = $false
        Expected = $false
    }
    [pscustomobject]@{
        Name = 'Disabling both restore preferences suppresses a double-click'
        Gesture = 'DoubleClick'; IsLeftButton = $true
        RestoreOnTrayClick = $false; RestoreOnTrayDoubleClick = $false
        Expected = $false
    }
)

foreach ($case in $cases) {
    $actual = Test-TrayRestoreGesture -Gesture $case.Gesture -IsLeftButton $case.IsLeftButton -RestoreOnTrayClick $case.RestoreOnTrayClick -RestoreOnTrayDoubleClick $case.RestoreOnTrayDoubleClick
    Assert-TrayGestureCase (
        [bool]$actual -eq [bool]$case.Expected
    ) $case.Name
}

if ($script:TrayGestureTestCount -ne 8) {
    throw ("Expected 8 tray gesture tests, got {0}." -f $script:TrayGestureTestCount)
}

# The pending debounce timer must not survive any real application exit path.
$applicationContent = [System.IO.File]::ReadAllText($applicationPath)
$exitGuardStart = $applicationContent.IndexOf('function Exit-Guard {',[StringComparison]::Ordinal)
$exportStart = $applicationContent.IndexOf('function Export-ActivityLog {',$exitGuardStart,[StringComparison]::Ordinal)
$closingStart = $applicationContent.IndexOf('$script:Window.Add_Closing({',[StringComparison]::Ordinal)
$closedStart = $applicationContent.IndexOf('$script:Window.Add_Closed({',$closingStart,[StringComparison]::Ordinal)
$initialStateStart = $applicationContent.IndexOf('# Initial state, first scan, and lifetime.',$closedStart,[StringComparison]::Ordinal)
if ($exitGuardStart -lt 0 -or $exportStart -le $exitGuardStart -or
    $closingStart -lt 0 -or $closedStart -le $closingStart -or $initialStateStart -le $closedStart) {
    throw 'FAIL: The application exit and window lifecycle handlers could not be located.'
}
$exitGuardBody = $applicationContent.Substring($exitGuardStart,$exportStart - $exitGuardStart)
$closingBody = $applicationContent.Substring($closingStart,$closedStart - $closingStart)
$closedBody = $applicationContent.Substring($closedStart,$initialStateStart - $closedStart)
if (-not $exitGuardBody.Contains('$script:TraySingleClickTimer.Stop()') -or
    -not $closingBody.Contains('$script:TraySingleClickTimer.Stop()') -or
    -not $closedBody.Contains('$script:TraySingleClickTimer.Stop()')) {
    throw 'FAIL: The pending single-click timer must stop in Exit-Guard, accepted Closing and Closed.'
}
Write-Host 'PASS: The pending tray gesture timer is stopped on every real exit path.'

Write-Host 'All 8 tray gesture tests passed.' -ForegroundColor Green
