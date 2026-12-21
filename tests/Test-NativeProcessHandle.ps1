#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') {
    throw 'Test-NativeProcessHandle.ps1 must run on Windows.'
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$applicationPath = Join-Path $repositoryRoot 'MultiInstanceGuard.ps1'
if (-not (Test-Path -LiteralPath $applicationPath -PathType Leaf)) {
    throw "Application script not found: $applicationPath"
}

$applicationContent = [System.IO.File]::ReadAllText($applicationPath)
$nativeSourceMatch = [regex]::Match(
    $applicationContent,
    '\$nativeProcessSafetySource\s*=\s*@''\r?\n(?<source>.*?)\r?\n''@',
    [System.Text.RegularExpressions.RegexOptions]::Singleline
)
if (-not $nativeSourceMatch.Success) {
    throw 'The embedded NativeProcessSafety C# source was not found.'
}

# Compile the exact native helper from production. The test never invokes its
# termination method; it only opens a minimal-rights handle to this test process.
if (-not ('MultiInstanceGuard.NativeProcessSafety' -as [type])) {
    Add-Type -TypeDefinition $nativeSourceMatch.Groups['source'].Value -ErrorAction Stop | Out-Null
}

function Assert-NativeProcessHandleCase {
    param([bool]$Condition,[string]$Description)
    if (-not $Condition) {
        throw ("FAIL: {0}" -f $Description)
    }
    $script:NativeProcessHandleTestCount++
    Write-Host ("PASS: {0}" -f $Description)
}

$script:NativeProcessHandleTestCount = 0
$currentProcess = [System.Diagnostics.Process]::GetCurrentProcess()
$targetHandle = [IntPtr]::Zero
$verificationHandle = [IntPtr]::Zero

try {
    $expectedId = [int]$PID
    $expectedStartTime = $currentProcess.StartTime
    $invalidError = 0
    $invalidHandle = [MultiInstanceGuard.NativeProcessSafety]::OpenProcessForTermination(0,[ref]$invalidError)
    Assert-NativeProcessHandleCase (
        ($invalidHandle -eq [IntPtr]::Zero) -and ($invalidError -eq 87)
    ) 'An invalid PID is rejected with ERROR_INVALID_PARAMETER'

    $nativeError = 0
    $targetHandle = [MultiInstanceGuard.NativeProcessSafety]::OpenProcessForTermination(
        $expectedId,
        [ref]$nativeError
    )
    Assert-NativeProcessHandleCase (
        ($targetHandle -ne [IntPtr]::Zero) -and ($nativeError -eq 0)
    ) 'A minimal-rights handle opens successfully for the current test process'

    $actualId = 0
    [string]$actualPath = [string]::Empty
    $actualStartTime = [datetime]::MaxValue
    $nativeError = 0
    $identityRead = [MultiInstanceGuard.NativeProcessSafety]::TryGetProcessIdentity(
        $targetHandle,
        [ref]$actualId,
        [ref]$actualPath,
        [ref]$actualStartTime,
        [ref]$nativeError
    )
    Assert-NativeProcessHandleCase $identityRead 'PID, executable path and creation time can be read from the same native handle'
    Assert-NativeProcessHandleCase (
        ($actualId -eq $expectedId) -and
        [IO.Path]::IsPathRooted($actualPath) -and
        ($actualStartTime -eq $expectedStartTime)
    ) 'The native handle reports the current process identity and exact creation time'

    $isCritical = $false
    $criticalQuerySucceeded = [MultiInstanceGuard.NativeProcessSafety]::IsProcessCritical(
        $targetHandle,
        [ref]$isCritical
    )
    Assert-NativeProcessHandleCase $criticalQuerySucceeded 'IsProcessCritical succeeds with the minimal-rights handle'

    $verificationError = 0
    $verificationHandle = [MultiInstanceGuard.NativeProcessSafety]::OpenProcessForVerification(
        $expectedId,
        [ref]$verificationError
    )
    Assert-NativeProcessHandleCase (
        ($verificationHandle -ne [IntPtr]::Zero) -and ($verificationError -eq 0)
    ) 'A separate keeper-verification handle opens with query and synchronize rights'

    $isRunning = $false
    $waitError = 0
    $waitSucceeded = [MultiInstanceGuard.NativeProcessSafety]::TryIsProcessRunning(
        $verificationHandle,
        [ref]$isRunning,
        [ref]$waitError
    )
    Assert-NativeProcessHandleCase (
        $waitSucceeded -and $isRunning -and ($waitError -eq 0)
    ) 'The synchronized native handle reports the current test process is still running'

    $keeperId = 0
    [string]$keeperPath = [string]::Empty
    $keeperStartTime = [datetime]::MaxValue
    $keeperIdentityError = 0
    $keeperIdentityRead = [MultiInstanceGuard.NativeProcessSafety]::TryGetProcessIdentity(
        $verificationHandle,
        [ref]$keeperId,
        [ref]$keeperPath,
        [ref]$keeperStartTime,
        [ref]$keeperIdentityError
    )
    Assert-NativeProcessHandleCase $keeperIdentityRead 'Keeper PID, image path and creation time are read from the pinned verification handle'
    Assert-NativeProcessHandleCase (
        ($keeperId -eq $expectedId) -and
        [IO.Path]::IsPathRooted($keeperPath) -and
        ($keeperStartTime -eq $expectedStartTime)
    ) 'The pinned keeper handle reports the expected PID, path and local creation time'
}
finally {
    if ($verificationHandle -ne [IntPtr]::Zero) {
        [MultiInstanceGuard.NativeProcessSafety]::CloseProcessHandle($verificationHandle)
    }
    if ($targetHandle -ne [IntPtr]::Zero) {
        [MultiInstanceGuard.NativeProcessSafety]::CloseProcessHandle($targetHandle)
    }
    if ($null -ne $currentProcess) {
        $currentProcess.Dispose()
    }
}

if ($script:NativeProcessHandleTestCount -ne 9) {
    throw ("Expected 9 native process handle tests, got {0}." -f $script:NativeProcessHandleTestCount)
}
Write-Host 'All 9 native process handle integration tests passed.' -ForegroundColor Green
