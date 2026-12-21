#requires -Version 5.1
<#
.SYNOPSIS
  Tests the fail-closed process identity comparison used before automatic closure.
.DESCRIPTION
  The test extracts only the pure helper function from the application AST. It does
  not start the WPF application and does not open or terminate real processes.
#>
$ErrorActionPreference = 'Stop'
$mainSource = [System.IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'MultiInstanceGuard.ps1'))
if ($mainSource.Contains('ProtectCriticalProcesses')) {
    throw 'Critical process protection must not be configurable through legacy settings.'
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$applicationPath = Join-Path $repositoryRoot 'MultiInstanceGuard.ps1'
if (-not (Test-Path -LiteralPath $applicationPath)) {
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

$identityFunction = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Test-ProcessIdentity'
}, $true)
if ($null -eq $identityFunction) {
    throw 'Test-ProcessIdentity function was not found in MultiInstanceGuard.ps1.'
}

. ([scriptblock]::Create($identityFunction.Extent.Text))

$startTime = [datetime]::Parse('2026-01-02T03:04:05Z').ToUniversalTime()
$otherStartTime = $startTime.AddSeconds(1)
$unknownTime = [datetime]::MaxValue
$cases = @(
    [pscustomobject]@{
        Name = 'Matching executable path and start time are accepted'
        Expected = $true
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'Executable path comparison is case-insensitive'
        Expected = $true
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'c:\tools\SAMPLE.EXE'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'A changed executable path is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Other\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'A changed start time is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $otherStartTime
    }
    [pscustomobject]@{
        Name = 'An unavailable scan-time start time is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $unknownTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'An unavailable current start time is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $unknownTime
    }
    [pscustomobject]@{
        Name = 'An unavailable current executable path is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = $null
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
)

foreach ($case in $cases) {
    $arguments = @{
        ExpectedPath = $case.ExpectedPath
        ActualPath = $case.ActualPath
        ExpectedStartTime = $case.ExpectedStartTime
        ActualStartTime = $case.ActualStartTime
    }
    $actual = Test-ProcessIdentity @arguments
    if ([bool]$actual -ne [bool]$case.Expected) {
        throw ("FAIL: {0} (expected {1}, got {2})" -f $case.Name,$case.Expected,$actual)
    }
    Write-Host ("PASS: {0}" -f $case.Name)
}

Write-Host ("All {0} process identity tests passed." -f $cases.Count) -ForegroundColor Green

$protectedNameFunction = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Test-IsProtectedProcessName'
}, $true)
if ($null -eq $protectedNameFunction) {
    throw 'Test-IsProtectedProcessName function was not found in MultiInstanceGuard.ps1.'
}
. ([scriptblock]::Create($protectedNameFunction.Extent.Text))

$protectedCases = @(
    [pscustomobject]@{ Name='LSASS is always protected'; Path='C:\Windows\System32\lsass.exe'; Expected=$true }
    [pscustomobject]@{ Name='Winlogon is always protected'; Path='C:\Windows\System32\winlogon.exe'; Expected=$true }
    [pscustomobject]@{ Name='A normal user executable is not in the critical deny-list'; Path='C:\Tools\Sample.exe'; Expected=$false }
    [pscustomobject]@{ Name='An unknown path is not a protected executable name'; Path=$null; Expected=$false }
)
foreach ($case in $protectedCases) {
    $actual = Test-IsProtectedProcessName -Path $case.Path
    if ([bool]$actual -ne [bool]$case.Expected) {
        throw ("FAIL: {0} (expected {1}, got {2})" -f $case.Name,$case.Expected,$actual)
    }
    Write-Host ("PASS: {0}" -f $case.Name)
}
Write-Host ("All {0} mandatory critical-process protection tests passed." -f $protectedCases.Count) -ForegroundColor Green

