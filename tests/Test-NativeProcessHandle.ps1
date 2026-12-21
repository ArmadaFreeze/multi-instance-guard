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
# termination method; it opens handles only to this test process and a child
# PowerShell process created here, which exits naturally.
if (-not ('MultiInstanceGuard.NativeProcessSafety' -as [type])) {
    Add-Type -TypeDefinition $nativeSourceMatch.Groups['source'].Value -ErrorAction Stop | Out-Null
}

# Compile the production BeginStop callback as well. This CLR delegate must be
# valid without relying on a PowerShell scriptblock/default runspace.
$stopCallbackSourceMatch = [regex]::Match(
    $applicationContent,
    '\$scanStopCallbackSource\s*=\s*@''\r?\n(?<source>.*?)\r?\n''@',
    [System.Text.RegularExpressions.RegexOptions]::Singleline
)
if (-not $stopCallbackSourceMatch.Success) {
    throw 'The embedded ScanStopCallback C# source was not found.'
}
# A test-only CLR wrapper signals after the production callback has returned.
# This lets the test wait for complete cleanup, not merely Runspace.State == Closed.
$stopCallbackProbeSource = @'
namespace MultiInstanceGuard
{
    public static class ScanStopCallbackTestProbe
    {
        private static readonly System.Threading.ManualResetEvent Completed =
            new System.Threading.ManualResetEvent(false);
        private static string CompletedPipelineState = System.String.Empty;

        public static readonly System.AsyncCallback Handler = CompleteStop;
        public static string PipelineState { get { return CompletedPipelineState; } }

        public static void Reset()
        {
            CompletedPipelineState = System.String.Empty;
            Completed.Reset();
        }

        private static void CompleteStop(System.IAsyncResult stopResult)
        {
            try
            {
                System.Management.Automation.PowerShell stoppedPowerShell =
                    stopResult == null ? null : stopResult.AsyncState as System.Management.Automation.PowerShell;
                CompletedPipelineState = stoppedPowerShell == null
                    ? System.String.Empty
                    : stoppedPowerShell.InvocationStateInfo.State.ToString();
                ScanStopCallback.Handler(stopResult);
            }
            finally { Completed.Set(); }
        }

        public static bool Wait(int millisecondsTimeout)
        {
            return Completed.WaitOne(millisecondsTimeout);
        }
    }
}
'@
if (-not ('MultiInstanceGuard.ScanStopCallbackTestProbe' -as [type])) {
    if ('MultiInstanceGuard.ScanStopCallback' -as [type]) {
        throw 'The production callback was preloaded without its test completion probe; run this isolated test in a fresh PowerShell process.'
    }
    $stopCallbackCompilationSource = $stopCallbackSourceMatch.Groups['source'].Value + [Environment]::NewLine + $stopCallbackProbeSource
    Add-Type -TypeDefinition $stopCallbackCompilationSource -ErrorAction Stop | Out-Null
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
Assert-NativeProcessHandleCase (
    $null -ne ('MultiInstanceGuard.ScanStopCallback' -as [type]) -and
    ([MultiInstanceGuard.ScanStopCallback]::Handler -is [System.AsyncCallback])
) 'The compiled BeginStop callback exposes a CLR AsyncCallback delegate'

$currentProcess = [System.Diagnostics.Process]::GetCurrentProcess()
$targetHandle = [IntPtr]::Zero
$verificationHandle = [IntPtr]::Zero
$childVerificationHandle = [IntPtr]::Zero
$childProcess = $null
$stopTestRunspace = $null
$stopTestPowerShell = $null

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

    # Keep a handle open on a short-lived child. After it exits, that same
    # handle must remain signaled; a reused PID cannot make the old handle live.
    $childProcess = New-Object System.Diagnostics.Process
    $childProcess.StartInfo.FileName = Join-Path $PSHOME 'powershell.exe'
    $childProcess.StartInfo.Arguments = '-NoProfile -NonInteractive -WindowStyle Hidden -Command "Start-Sleep -Seconds 2"'
    $childProcess.StartInfo.UseShellExecute = $false
    $childProcess.StartInfo.CreateNoWindow = $true
    $childStarted = $childProcess.Start()
    Assert-NativeProcessHandleCase $childStarted 'A controlled child PowerShell process starts for the keeper-exit check'

    $childNativeError = 0
    $childVerificationHandle = [MultiInstanceGuard.NativeProcessSafety]::OpenProcessForVerification(
        [int]$childProcess.Id,
        [ref]$childNativeError
    )
    Assert-NativeProcessHandleCase (
        ($childVerificationHandle -ne [IntPtr]::Zero) -and ($childNativeError -eq 0)
    ) 'A query-and-synchronize handle opens on the controlled child process'

    $childRunning = $false
    $childWaitError = 0
    $childWaitSucceeded = [MultiInstanceGuard.NativeProcessSafety]::TryIsProcessRunning(
        $childVerificationHandle,
        [ref]$childRunning,
        [ref]$childWaitError
    )
    Assert-NativeProcessHandleCase (
        $childWaitSucceeded -and $childRunning -and ($childWaitError -eq 0)
    ) 'The child keeper handle initially reports the process as running'

    $childExited = $childProcess.WaitForExit(15000)
    Assert-NativeProcessHandleCase $childExited 'The controlled child exits naturally within the timeout'

    $childRunningAfterExit = $true
    $childWaitError = 0
    $childWaitSucceeded = [MultiInstanceGuard.NativeProcessSafety]::TryIsProcessRunning(
        $childVerificationHandle,
        [ref]$childRunningAfterExit,
        [ref]$childWaitError
    )
    Assert-NativeProcessHandleCase (
        $childWaitSucceeded -and (-not $childRunningAfterExit) -and ($childWaitError -eq 0)
    ) 'The same pinned keeper handle remains signaled after the original PID exits'

    # Exercise the actual CLR callback on a running PowerShell pipeline. The
    # callback must finish EndStop and close/dispose the dedicated runspace.
    $stopTestRunspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $stopTestRunspace.Open()
    $stopTestPowerShell = [System.Management.Automation.PowerShell]::Create()
    $stopTestPowerShell.Runspace = $stopTestRunspace
    $null = $stopTestPowerShell.AddScript('Start-Sleep -Seconds 30')
    $stopTestInvocation = $stopTestPowerShell.BeginInvoke()
    $startDeadline = [datetime]::UtcNow.AddSeconds(5)
    while (
        $stopTestPowerShell.InvocationStateInfo.State.ToString() -ne 'Running' -and
        [datetime]::UtcNow -lt $startDeadline
    ) {
        [System.Threading.Thread]::Sleep(20)
    }
    $stopPipelineStarted = ($stopTestPowerShell.InvocationStateInfo.State.ToString() -eq 'Running')
    $callbackClosedRunspace = $false
    $callbackStoppedPipeline = $false
    $callbackCompleted = $false
    $callbackProductionCompleted = $false
    if ($stopPipelineStarted) {
        [MultiInstanceGuard.ScanStopCallbackTestProbe]::Reset()
        [MultiInstanceGuard.ScanStopCallback]::BeginStopPipeline(
            $stopTestPowerShell,
            [MultiInstanceGuard.ScanStopCallbackTestProbe]::Handler
        )
        # The probe captures the pipeline state before production Dispose(),
        # then signals only after EndStop/Dispose/Close/Dispose fully returns.
        $callbackCompleted = [MultiInstanceGuard.ScanStopCallbackTestProbe]::Wait(15000)
        $callbackProductionCompleted = [MultiInstanceGuard.ScanStopCallback]::WaitForCompletion(0)
        $callbackClosedRunspace = ($stopTestRunspace.StateInfo.State.ToString() -eq 'Closed')
        $callbackStoppedPipeline = (
            [MultiInstanceGuard.ScanStopCallbackTestProbe]::PipelineState -eq 'Stopped'
        )
    }
    Assert-NativeProcessHandleCase (
        $stopPipelineStarted -and $callbackCompleted -and $callbackProductionCompleted -and $callbackStoppedPipeline -and $callbackClosedRunspace
    ) 'The compiled BeginStop callback stops a running pipeline and completes runspace cleanup'
}
finally {
    if ($null -ne $stopTestPowerShell) {
        try { $stopTestPowerShell.Stop() } catch { }
        try { $stopTestPowerShell.Dispose() } catch { }
    }
    if ($null -ne $stopTestRunspace) {
        try { $stopTestRunspace.Close() } catch { }
        try { $stopTestRunspace.Dispose() } catch { }
    }
    if ($childVerificationHandle -ne [IntPtr]::Zero) {
        [MultiInstanceGuard.NativeProcessSafety]::CloseProcessHandle($childVerificationHandle)
    }
    if ($null -ne $childProcess) {
        $childProcess.Dispose()
    }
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

if ($script:NativeProcessHandleTestCount -ne 16) {
    throw ("Expected 16 native process handle tests, got {0}." -f $script:NativeProcessHandleTestCount)
}
Write-Host 'All 16 native process handle integration tests passed.' -ForegroundColor Green
