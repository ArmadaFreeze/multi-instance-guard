#requires -Version 5.1
<#
.SYNOPSIS
  Tests the fail-closed process termination decision.
.DESCRIPTION
  The test extracts only the pure decision function from the application AST.
  It never starts WPF and never opens or terminates an operating-system process.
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

$decisionFunction = $ast.Find({
    param($node)
    $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $node.Name -eq 'Get-GuardTerminationBlockReason'
}, $true)
if ($null -eq $decisionFunction) {
    throw 'Get-GuardTerminationBlockReason function was not found in MultiInstanceGuard.ps1.'
}

. ([scriptblock]::Create($decisionFunction.Extent.Text))

$startTime = [datetime]::Parse('2026-01-02T03:04:05Z').ToUniversalTime()
$otherStartTime = $startTime.AddSeconds(1)
$unknownTime = [datetime]::MaxValue
$applicationImage = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe'

$baseline = @{
    ExpectedId = 120
    ActualId = 120
    ExpectedPath = 'C:\Tools\Sample.exe'
    ActualPath = 'C:\Tools\Sample.exe'
    ExpectedStartTime = $startTime
    ActualStartTime = $startTime
    ApplicationId = 999
    ApplicationImagePath = $applicationImage
    RequireApplicationImagePath = $true
    WindowsRoot = 'C:\Windows\'
}

$cases = @(
    [pscustomobject]@{
        Name = 'Matching PID, path and start time are allowed'
        Allowed = $true
        Overrides = @{}
    }
    [pscustomobject]@{
        Name = 'Executable path comparison is case-insensitive'
        Allowed = $true
        Overrides = @{ ExpectedPath = 'C:\Tools\Sample.exe'; ActualPath = 'c:\tools\SAMPLE.EXE' }
    }
    [pscustomobject]@{
        Name = 'The current application PID is blocked when detected'
        Allowed = $false
        Overrides = @{ ExpectedId = 999; ActualId = 999 }
    }
    [pscustomobject]@{
        Name = 'The current application PID is blocked after PID lookup'
        Allowed = $false
        Overrides = @{ ActualId = 999 }
    }
    [pscustomobject]@{
        Name = 'A changed PID is blocked'
        Allowed = $false
        Overrides = @{ ActualId = 121 }
    }
    [pscustomobject]@{
        Name = 'A changed executable path is blocked'
        Allowed = $false
        Overrides = @{ ActualPath = 'C:\Other\Sample.exe' }
    }
    [pscustomobject]@{
        Name = 'An unavailable scan-time executable path is blocked'
        Allowed = $false
        Overrides = @{ ExpectedPath = $null }
    }
    [pscustomobject]@{
        Name = 'An unavailable current executable path is blocked'
        Allowed = $false
        Overrides = @{ ActualPath = '' }
    }
    [pscustomobject]@{
        Name = 'An unavailable scan-time start time is blocked'
        Allowed = $false
        Overrides = @{ ExpectedStartTime = $unknownTime }
    }
    [pscustomobject]@{
        Name = 'An unavailable current start time is blocked'
        Allowed = $false
        Overrides = @{ ActualStartTime = $unknownTime }
    }
    [pscustomobject]@{
        Name = 'A changed start time is blocked'
        Allowed = $false
        Overrides = @{ ActualStartTime = $otherStartTime }
    }
    [pscustomobject]@{
        Name = 'A critical Windows process name is always blocked'
        Allowed = $false
        Overrides = @{ ExpectedPath = 'C:\Apps\csrss.exe'; ActualPath = 'C:\Apps\csrss.exe' }
    }
    [pscustomobject]@{
        Name = 'An executable under the Windows directory is blocked'
        Allowed = $false
        Overrides = @{ ExpectedPath = 'C:\Windows\System32\unlisted.exe'; ActualPath = 'C:\Windows\System32\unlisted.exe' }
    }
    [pscustomobject]@{
        Name = 'The Windows directory check is case-insensitive'
        Allowed = $false
        Overrides = @{ ExpectedPath = 'c:\WINDOWS\System32\unlisted.exe'; ActualPath = 'c:\WINDOWS\System32\unlisted.exe' }
    }
    [pscustomobject]@{
        Name = 'The packaged application executable is always blocked'
        Allowed = $false
        Overrides = @{ ExpectedPath = $applicationImage; ActualPath = $applicationImage }
    }
    [pscustomobject]@{
        Name = 'A packaged build with an unreadable own image fails closed'
        Allowed = $false
        Overrides = @{ ApplicationImagePath = $null; RequireApplicationImagePath = $true }
    }
    [pscustomobject]@{
        Name = 'A Windows.old path is not mistaken for the Windows directory'
        Allowed = $true
        Overrides = @{ ExpectedPath = 'C:\Windows.old\Sample.exe'; ActualPath = 'C:\Windows.old\Sample.exe' }
    }
)

foreach ($case in $cases) {
    $arguments = @{}
    foreach ($key in $baseline.Keys) { $arguments[$key] = $baseline[$key] }
    foreach ($key in $case.Overrides.Keys) { $arguments[$key] = $case.Overrides[$key] }

    $blockReason = Get-GuardTerminationBlockReason @arguments
    $allowed = [string]::IsNullOrWhiteSpace([string]$blockReason)
    if ($allowed -ne [bool]$case.Allowed) {
        throw ("FAIL: {0} (expected allowed={1}; block reason='{2}')" -f $case.Name,$case.Allowed,$blockReason)
    }
    Write-Host ("PASS: {0}" -f $case.Name)
}

Write-Host ("All {0} process termination decision tests passed." -f $cases.Count) -ForegroundColor Green
