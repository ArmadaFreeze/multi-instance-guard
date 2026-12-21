#requires -Version 5.1
<#
.SYNOPSIS
  Non-destructive unit tests for process identity and the permanent critical-process deny-list.
.DESCRIPTION
  The test extracts only pure decision functions from the application AST.
  It never starts, kills, or otherwise changes a real process.
#>
$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$applicationPath = Join-Path $repositoryRoot 'MultiInstanceGuard.ps1'
if (-not (Test-Path -LiteralPath $applicationPath -PathType Leaf)) {
    throw "Application script not found: $applicationPath"
}

$applicationContent = [System.IO.File]::ReadAllText($applicationPath)
$tokens = $null
$parseErrors = $null
$applicationAst = [System.Management.Automation.Language.Parser]::ParseFile(
    $applicationPath,
    [ref]$tokens,
    [ref]$parseErrors
)
if ($parseErrors -and $parseErrors.Count -gt 0) {
    $details = @($parseErrors | ForEach-Object { $_.Message }) -join '; '
    throw "Application PowerShell parse failed: $details"
}

function Get-ApplicationFunctionAst {
    param(
        [System.Management.Automation.Language.Ast]$Root,
        [string]$Name
    )

    return $Root.Find({
        param($Node)
        $Node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
            $Node.Name -eq $Name
    }, $true)
}

$identityAst = Get-ApplicationFunctionAst -Root $applicationAst -Name 'Test-ProcessIdentity'
$criticalAst = Get-ApplicationFunctionAst -Root $applicationAst -Name 'Test-CriticalProcessName'
if ($null -eq $identityAst -or $null -eq $criticalAst) {
    throw 'One or more pure process-safety functions were not found in the application source.'
}

. ([scriptblock]::Create($identityAst.Extent.Text))
. ([scriptblock]::Create($criticalAst.Extent.Text))

function Assert-Case {
    param(
        [bool]$Actual,
        [bool]$Expected,
        [string]$Description
    )

    if ($Actual -ne $Expected) {
        throw ("FAIL: {0} (expected {1}, got {2})" -f $Description,$Expected,$Actual)
    }
    Write-Host ("PASS: {0}" -f $Description)
}

# Simulate a legacy configuration that explicitly tried to disable this setting.
# The critical-process policy function has no dependency on this value.
$script:Options = [ordered]@{
    ProtectCriticalProcesses = $false
}

$startTime = [datetime]::Parse('2026-01-02T03:04:05Z').ToUniversalTime()
$otherStartTime = $startTime.AddSeconds(1)
$unknownTime = [datetime]::MaxValue
$identityCases = @(
    [pscustomobject]@{
        Description = 'Matching executable path and start time are accepted'
        Expected = $true
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Description = 'Executable path comparison is case-insensitive'
        Expected = $true
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'c:\tools\SAMPLE.EXE'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Description = 'A changed executable path is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Other\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Description = 'A changed start time is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $otherStartTime
    }
    [pscustomobject]@{
        Description = 'An unavailable scan-time start time is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $unknownTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Description = 'An unavailable current start time is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $unknownTime
    }
    [pscustomobject]@{
        Description = 'An unavailable current executable path is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = $null
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
)

foreach ($case in $identityCases) {
    $actual = Test-ProcessIdentity -ExpectedPath $case.ExpectedPath -ActualPath $case.ActualPath -ExpectedStartTime $case.ExpectedStartTime -ActualStartTime $case.ActualStartTime
    Assert-Case -Actual ([bool]$actual) -Expected ([bool]$case.Expected) -Description $case.Description
}

$criticalCases = @(
    [pscustomobject]@{ Name = 'system'; Expected = $true }
    [pscustomobject]@{ Name = 'LSASS'; Expected = $true }
    [pscustomobject]@{ Name = 'svchost'; Expected = $true }
    [pscustomobject]@{ Name = 'registry'; Expected = $true }
    [pscustomobject]@{ Name = 'notepad'; Expected = $false }
    [pscustomobject]@{ Name = 'powershell'; Expected = $false }
)

foreach ($case in $criticalCases) {
    $actual = Test-CriticalProcessName -ProcessName $case.Name
    Assert-Case -Actual ([bool]$actual) -Expected ([bool]$case.Expected) -Description ("Critical deny-list: {0}" -f $case.Name)
}

# Verify the application does not consult the obsolete, user-controlled setting.
if ($applicationContent.Contains('ProtectCriticalProcesses') -or
    $applicationContent.Contains('ProtectCriticalCheck') -or
    -not $applicationContent.Contains('if (Test-CriticalProcessName $processName)')) {
    throw 'The critical-process deny-list is still user-configurable or is not called unconditionally.'
}

Write-Host ("All {0} non-destructive process-safety cases passed." -f ($identityCases.Count + $criticalCases.Count)) -ForegroundColor Green
