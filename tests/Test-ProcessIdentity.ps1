#requires -Version 5.1
<#
.SYNOPSIS
  Non-destructive tests for process identity and termination safety decisions.
.DESCRIPTION
  The test extracts only pure decision functions from the application AST.
  It does not start WPF or open, signal, or terminate operating-system processes.
#>
$ErrorActionPreference = 'Stop'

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

$policyFunction = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Get-GuardTerminationBlockReason'
}, $true)
if ($null -eq $policyFunction) {
    throw 'Get-GuardTerminationBlockReason function was not found in MultiInstanceGuard.ps1.'
}

. ([scriptblock]::Create($identityFunction.Extent.Text))
. ([scriptblock]::Create($policyFunction.Extent.Text))

$startTime = [datetime]::Parse('2026-01-02T03:04:05Z').ToUniversalTime()
$otherStartTime = $startTime.AddSeconds(1)
$unknownTime = [datetime]::MaxValue

$identityCases = @(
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
    [pscustomobject]@{
        Name = 'An unavailable scan-time executable path is rejected'
        Expected = $false
        ExpectedPath = $null
        ActualPath = 'C:\Tools\Sample.exe'
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
    [pscustomobject]@{
        Name = 'A blank current executable path is rejected'
        Expected = $false
        ExpectedPath = 'C:\Tools\Sample.exe'
        ActualPath = ' '
        ExpectedStartTime = $startTime
        ActualStartTime = $startTime
    }
)

foreach ($case in $identityCases) {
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

$policyBaseline = @{
    ExpectedId = 120
    ActualId = 120
    ExpectedPath = 'C:\Tools\Sample.exe'
    ActualPath = 'C:\Tools\Sample.exe'
    ExpectedStartTime = $startTime
    ActualStartTime = $startTime
    ApplicationId = 999
    WindowsRoot = 'C:\Windows\'
    ApplicationImagePath = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe'
    RequireApplicationImagePath = $true
}

$policyCases = @(
    [pscustomobject]@{
        Name = 'A complete ordinary process identity is permitted'
        Blocked = $false
        Overrides = @{}
    }
    [pscustomobject]@{
        Name = 'Case-insensitive ordinary paths are permitted'
        Blocked = $false
        Overrides = @{ ExpectedPath = 'c:\tools\SAMPLE.exe' }
    }
    [pscustomobject]@{
        Name = 'The current application PID is always blocked'
        Blocked = $true
        Overrides = @{ ExpectedId = 999; ActualId = 999 }
    }
    [pscustomobject]@{
        Name = 'A fresh lookup returning the application PID is blocked'
        Blocked = $true
        Overrides = @{ ActualId = 999 }
    }
    [pscustomobject]@{
        Name = 'A changed PID is blocked'
        Blocked = $true
        Overrides = @{ ActualId = 121 }
    }
    [pscustomobject]@{
        Name = 'A changed executable path is blocked'
        Blocked = $true
        Overrides = @{ ActualPath = 'C:\Other\Sample.exe' }
    }
    [pscustomobject]@{
        Name = 'A missing expected path is blocked'
        Blocked = $true
        Overrides = @{ ExpectedPath = $null }
    }
    [pscustomobject]@{
        Name = 'A missing current path is blocked'
        Blocked = $true
        Overrides = @{ ActualPath = '' }
    }
    [pscustomobject]@{
        Name = 'An unavailable captured start time is blocked'
        Blocked = $true
        Overrides = @{ ExpectedStartTime = $unknownTime }
    }
    [pscustomobject]@{
        Name = 'An unavailable current start time is blocked'
        Blocked = $true
        Overrides = @{ ActualStartTime = $unknownTime }
    }
    [pscustomobject]@{
        Name = 'A changed start time is blocked'
        Blocked = $true
        Overrides = @{ ActualStartTime = $otherStartTime }
    }
    [pscustomobject]@{
        Name = 'A critical Windows process name is blocked'
        Blocked = $true
        Overrides = @{ ExpectedPath = 'C:\Tools\csrss.exe'; ActualPath = 'C:\Tools\csrss.exe' }
    }
    [pscustomobject]@{
        Name = 'An executable below the Windows directory is blocked'
        Blocked = $true
        Overrides = @{ ExpectedPath = 'C:\Windows\System32\unlisted.exe'; ActualPath = 'C:\Windows\System32\unlisted.exe' }
    }
    [pscustomobject]@{
        Name = 'The Windows directory check is case-insensitive'
        Blocked = $true
        Overrides = @{ ExpectedPath = 'c:\WINDOWS\System32\unlisted.exe'; ActualPath = 'c:\WINDOWS\System32\unlisted.exe' }
    }
    [pscustomobject]@{
        Name = 'A sibling directory named Windows.old is not mistaken for Windows'
        Blocked = $false
        Overrides = @{ ExpectedPath = 'C:\Windows.old\Sample.exe'; ActualPath = 'C:\Windows.old\Sample.exe' }
    }
    [pscustomobject]@{
        Name = 'A sibling folder named Windows.old is not treated as the Windows directory'
        Blocked = $false
        Overrides = @{
            ExpectedPath = 'C:\Windows.old\Sample.exe'
            ActualPath = 'C:\Windows.old\Sample.exe'
        }
    }
    [pscustomobject]@{
        Name = 'The application executable image is blocked'
        Blocked = $true
        Overrides = @{
            ExpectedPath = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe'
            ActualPath = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe'
        }
    }
    [pscustomobject]@{
        Name = 'The application executable image is blocked on current path too'
        Blocked = $true
        Overrides = @{
            ActualPath = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe'
        }
    }
    [pscustomobject]@{
        Name = 'A compiled build with an unknown application image fails closed'
        Blocked = $true
        Overrides = @{
            ApplicationImagePath = $null
            RequireApplicationImagePath = $true
        }
    }
    [pscustomobject]@{
        Name = 'A script-hosted build does not require a separate application image'
        Blocked = $false
        Overrides = @{
            ApplicationImagePath = $null
            RequireApplicationImagePath = $false
        }
    }
)

foreach ($case in $policyCases) {
    $arguments = @{}
    foreach ($key in $policyBaseline.Keys) {
        $arguments[$key] = $policyBaseline[$key]
    }
    foreach ($key in $case.Overrides.Keys) {
        $arguments[$key] = $case.Overrides[$key]
    }

    $reason = Get-GuardTerminationBlockReason @arguments
    $hasReason = -not [string]::IsNullOrWhiteSpace([string]$reason)
    if ([bool]$hasReason -ne [bool]$case.Blocked) {
        throw ("FAIL: {0} (blocked expected {1}; reason was '{2}')" -f $case.Name,$case.Blocked,$reason)
    }
    Write-Host ("PASS: {0}" -f $case.Name)
}

$totalCases = $identityCases.Count + $policyCases.Count
Write-Host ("All {0} process identity and termination policy tests passed." -f $totalCases) -ForegroundColor Green
