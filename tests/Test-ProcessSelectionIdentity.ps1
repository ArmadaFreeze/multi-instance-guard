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

$processIdentityAst = Get-ApplicationFunctionAst -Name 'Test-ProcessIdentity'
$selectionIdentityAst = Get-ApplicationFunctionAst -Name 'Test-ProcessSelectionIdentity'
. ([scriptblock]::Create($processIdentityAst.Extent.Text))
. ([scriptblock]::Create($selectionIdentityAst.Extent.Text))

function Assert-ProcessSelectionCase {
    param([bool]$Condition,[string]$Description)
    if (-not $Condition) {
        throw ("FAIL: {0}" -f $Description)
    }
    Write-Host ("PASS: {0}" -f $Description)
}

$startTime = [datetime]::Parse('2026-01-02T03:04:05')
$otherStartTime = $startTime.AddSeconds(1)
$unknownTime = [datetime]::MaxValue
$cases = @(
    [pscustomobject]@{
        Name = 'The exact PID, path and known start time preserve selection'
        Expected = $true
        ExpectedId = 120
        ActualId = 120
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'Process path comparison is case-insensitive'
        Expected = $true
        ExpectedId = 120
        ActualId = 120
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'c:\tools\SAMPLE.EXE'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'A different PID is rejected even when path and time match'
        Expected = $false
        ExpectedId = 120
        ActualId = 121
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'A reused PID with a different start time is rejected'
        Expected = $false
        ExpectedId = 120
        ActualId = 120
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $otherStartTime
    }
    [pscustomobject]@{
        Name = 'A changed executable path is rejected'
        Expected = $false
        ExpectedId = 120
        ActualId = 120
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Other\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'An unknown captured start time is rejected'
        Expected = $false
        ExpectedId = 120
        ActualId = 120
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $unknownTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'An unknown current start time is rejected'
        Expected = $false
        ExpectedId = 120
        ActualId = 120
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $unknownTime
    }
    [pscustomobject]@{
        Name = 'A missing captured executable path is rejected'
        Expected = $false
        ExpectedId = 120
        ActualId = 120
        ExpectedPath = $null
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'A missing current executable path is rejected'
        Expected = $false
        ExpectedId = 120
        ActualId = 120
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = ' '
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
)

foreach ($case in $cases) {
    $arguments = @{
        ExpectedId = $case.ExpectedId
        ActualId = $case.ActualId
        ExpectedPath = $case.ExpectedPath
        ActualPath = $case.ActualPath
        ExpectedStartTime = $case.ExpectedStartTime
        ActualStartTime = $case.ActualStartTime
    }
    $actual = Test-ProcessSelectionIdentity @arguments
    Assert-ProcessSelectionCase (
        [bool]$actual -eq [bool]$case.Expected
    ) $case.Name
}

if ($cases.Count -ne 9) {
    throw ("FAIL: Expected nine process selection identity cases, got {0}." -f $cases.Count)
}
Write-Host ("All {0} process selection identity tests passed." -f $cases.Count) -ForegroundColor Green
