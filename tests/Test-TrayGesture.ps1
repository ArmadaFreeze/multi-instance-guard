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
Write-Host 'All 8 tray gesture tests passed.' -ForegroundColor Green
