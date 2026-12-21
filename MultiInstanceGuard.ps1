#requires -Version 5.1
<#
.SYNOPSIS
  MultiInstance Guard - Windows desktop application.
.DESCRIPTION
  Monitors duplicate instances of executable files. Rules can be configured per
  executable or globally. Automatic termination is opt-in and disabled by default.
#>
[CmdletBinding()]
param([switch]$StartMinimized)

$script:ApplicationScriptPath = $PSCommandPath
$ErrorActionPreference = 'Stop'

if ($env:OS -ne 'Windows_NT') { throw 'MultiInstance Guard nécessite Windows.' }

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-ApplicationFilePath {
    if ($script:ApplicationScriptPath -and (Test-Path -LiteralPath $script:ApplicationScriptPath)) {
        try { return [IO.Path]::GetFullPath($script:ApplicationScriptPath) }
        catch { return $script:ApplicationScriptPath }
    }

    # PS2EXE does not preserve the usual script-path automatic variables; in a
    # compiled build the current process image is the application executable.
    $currentProcess = $null
    try {
        $currentProcess = [Diagnostics.Process]::GetCurrentProcess()
        $currentImage = [string]$currentProcess.MainModule.FileName
        if ($currentImage -and [IO.Path]::GetExtension($currentImage) -ieq '.exe' -and
            [IO.Path]::GetFileNameWithoutExtension($currentImage) -notin @('powershell','pwsh')) {
            return [IO.Path]::GetFullPath($currentImage)
        }
    } catch { }
    finally {
        if ($null -ne $currentProcess) { try { $currentProcess.Dispose() } catch { } }
    }
    return $null
}

# In a compiled build, protect every instance of this exact application image,
# not only the current PID. The path is passed explicitly into the scan runspace.
$script:ApplicationExecutableIdentityRequired = -not (
    $script:ApplicationScriptPath -and
    (Test-Path -LiteralPath $script:ApplicationScriptPath)
)
$script:ProtectedApplicationImagePath = $null
if ($script:ApplicationExecutableIdentityRequired) {
    $script:ProtectedApplicationImagePath = Get-ApplicationFilePath
}

# Keep the original application's elevated monitoring model, but show a useful
# message when the UAC request is cancelled instead of leaving a half-running UI.
$isAdministrator = Test-Administrator
$isSta = ([Threading.Thread]::CurrentThread.ApartmentState -eq [Threading.ApartmentState]::STA)
if (-not $isAdministrator -or -not $isSta) {
    $appPath = Get-ApplicationFilePath
    $minimizedArg = if ($StartMinimized) { ' -StartMinimized' } else { '' }
    if ($appPath -and [IO.Path]::GetExtension($appPath) -ieq '.exe' -and [IO.Path]::GetFileNameWithoutExtension($appPath) -notin @('powershell','pwsh')) {
        $launchParams = @{ FilePath=$appPath; ArgumentList=$minimizedArg.Trim(); WindowStyle='Hidden'; ErrorAction='Stop' }
    } else {
        if (-not $appPath) { Write-Warning 'Chemin de lʼapplication introuvable.'; exit }
        $launchArgs = '-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"{1}' -f $appPath, $minimizedArg
        $systemDirectory = [string][System.Environment]::SystemDirectory
        if ([string]::IsNullOrWhiteSpace($systemDirectory) -or -not [IO.Path]::IsPathRooted($systemDirectory) -or -not (Test-Path -LiteralPath $systemDirectory -PathType Container)) {
            Write-Warning 'Répertoire système Windows introuvable ; lancement administrateur refusé.'
            exit
        }
        $trustedPowerShellExe = Join-Path $systemDirectory 'WindowsPowerShell\v1.0\powershell.exe'
        if (-not (Test-Path -LiteralPath $trustedPowerShellExe -PathType Leaf)) {
            Write-Warning 'Windows PowerShell 5.1 est introuvable dans le répertoire système ; lancement administrateur refusé.'
            exit
        }
        $launchParams = @{ FilePath=$trustedPowerShellExe; ArgumentList=$launchArgs; WindowStyle='Hidden'; ErrorAction='Stop' }
    }
    if (-not $isAdministrator) { $launchParams.Verb = 'RunAs' }
    try {
        Start-Process @launchParams
    } catch {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            [System.Windows.Forms.MessageBox]::Show(
                'La demande de droits administrateur a été refusée. MultiInstance Guard ne peut pas démarrer.',
                'MultiInstance Guard',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        } catch { Write-Warning 'Droits administrateur non accordés. MultiInstance Guard ne démarre pas.' }
    }
    exit
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Windows 10/11 expose IsProcessCritical. This adds an OS-level check to the
# fixed process-name and path protections before any automatic termination.
if (-not ('MultiInstanceGuard.NativeProcessSafety' -as [type])) {
    $nativeProcessSafetySource = @'
using System;
using System.Text;
using System.Runtime.InteropServices;

namespace MultiInstanceGuard
{
    public static class NativeProcessSafety
    {
        // Request only the rights required to inspect and, when explicitly
        // enabled, terminate this exact process instance.
        private const uint PROCESS_TERMINATE = 0x0001;
        private const uint PROCESS_QUERY_LIMITED_INFORMATION = 0x1000;
        private const uint SYNCHRONIZE = 0x00100000;
        private const uint WAIT_OBJECT_0 = 0x00000000;
        private const uint WAIT_TIMEOUT = 0x00000102;
        private const uint WAIT_FAILED = 0xFFFFFFFF;

        [StructLayout(LayoutKind.Sequential)]
        private struct FILETIME
        {
            public uint Low;
            public uint High;
        }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(uint desiredAccess, bool inheritHandle, uint processId);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool CloseHandle(IntPtr handle);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint GetProcessId(IntPtr processHandle);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);

        [DllImport("kernel32.dll", EntryPoint = "QueryFullProcessImageNameW",
            CharSet = CharSet.Unicode, SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool QueryFullProcessImageName(
            IntPtr processHandle, uint flags, StringBuilder imageName, ref uint size);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetProcessTimes(
            IntPtr processHandle, out FILETIME creationTime, out FILETIME exitTime,
            out FILETIME kernelTime, out FILETIME userTime);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool IsProcessCritical(
            IntPtr processHandle,
            [MarshalAs(UnmanagedType.Bool)] out bool critical);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool TerminateProcess(IntPtr processHandle, uint exitCode);

        public static IntPtr OpenProcessForTermination(int processId, out int error)
        {
            if (processId <= 0)
            {
                error = 87; // ERROR_INVALID_PARAMETER
                return IntPtr.Zero;
            }

            IntPtr handle = OpenProcess(
                PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE,
                false,
                (uint)processId);

            error = handle == IntPtr.Zero ? Marshal.GetLastWin32Error() : 0;
            return handle;
        }

        public static IntPtr OpenProcessForVerification(int processId, out int error)
        {
            if (processId <= 0)
            {
                error = 87; // ERROR_INVALID_PARAMETER
                return IntPtr.Zero;
            }

            IntPtr handle = OpenProcess(
                PROCESS_QUERY_LIMITED_INFORMATION | SYNCHRONIZE,
                false,
                (uint)processId);

            error = handle == IntPtr.Zero ? Marshal.GetLastWin32Error() : 0;
            return handle;
        }

        public static bool TryGetProcessIdentity(
            IntPtr processHandle,
            out int processId,
            out string imagePath,
            out DateTime creationTime,
            out int error)
        {
            processId = 0;
            imagePath = null;
            creationTime = DateTime.MaxValue;
            error = 0;

            uint nativeProcessId = GetProcessId(processHandle);
            if (nativeProcessId == 0)
            {
                error = Marshal.GetLastWin32Error();
                return false;
            }

            StringBuilder path = new StringBuilder(32768);
            uint pathLength = (uint)path.Capacity;
            if (!QueryFullProcessImageName(processHandle, 0, path, ref pathLength))
            {
                error = Marshal.GetLastWin32Error();
                return false;
            }

            FILETIME creation, exit, kernel, user;
            if (!GetProcessTimes(processHandle, out creation, out exit, out kernel, out user))
            {
                error = Marshal.GetLastWin32Error();
                return false;
            }

            try
            {
                long fileTime = ((long)creation.High << 32) | creation.Low;
                creationTime = DateTime.FromFileTime(fileTime);
            }
            catch (ArgumentOutOfRangeException)
            {
                error = 13; // ERROR_INVALID_DATA
                return false;
            }

            processId = unchecked((int)nativeProcessId);
            imagePath = path.ToString();
            if (String.IsNullOrWhiteSpace(imagePath))
            {
                error = 13; // ERROR_INVALID_DATA
                return false;
            }
            return true;
        }

        // The keeper handle includes SYNCHRONIZE. A signaled handle is the
        // original process instance exiting; PID reuse cannot change that state.
        public static bool TryIsProcessRunning(IntPtr processHandle, out bool isRunning, out int error)
        {
            uint waitResult = WaitForSingleObject(processHandle, 0);
            if (waitResult == WAIT_OBJECT_0)
            {
                isRunning = false;
                error = 0;
                return true;
            }
            if (waitResult == WAIT_TIMEOUT)
            {
                isRunning = true;
                error = 0;
                return true;
            }

            isRunning = false;
            error = waitResult == WAIT_FAILED ? Marshal.GetLastWin32Error() : 6; // ERROR_INVALID_HANDLE
            if (error == 0) error = 6;
            return false;
        }

        public static bool TerminateProcessOnHandle(IntPtr processHandle, uint exitCode, out int error)
        {
            bool terminated = TerminateProcess(processHandle, exitCode);
            error = terminated ? 0 : Marshal.GetLastWin32Error();
            return terminated;
        }

        public static void CloseProcessHandle(IntPtr processHandle)
        {
            if (processHandle != IntPtr.Zero && processHandle != new IntPtr(-1))
                CloseHandle(processHandle);
        }
    }
}
'@
    Add-Type -TypeDefinition $nativeProcessSafetySource -ErrorAction Stop | Out-Null
}

# BeginStop callbacks can run on a thread without a PowerShell default runspace.
# Keep the completion delegate in compiled .NET code; never cast a script block
# to AsyncCallback for PowerShell pipeline completion.
if (-not ('MultiInstanceGuard.ScanStopCallback' -as [type])) {
    $scanStopCallbackSource = @'
using System;
using System.Management.Automation;
using System.Management.Automation.Runspaces;

namespace MultiInstanceGuard
{
    public static class ScanStopCallback
    {
        // The WPF dispatcher may return before a queued thread-pool callback runs.
        // Keep the PowerShell host alive briefly after the window closes so the
        // pipeline and runspace can finish their cleanup before process exit.
        private static readonly System.Threading.ManualResetEvent StopCompleted =
            new System.Threading.ManualResetEvent(true);

        public static readonly AsyncCallback Handler = CompleteStop;

        public static void BeginStopPipeline(PowerShell pipeline)
        {
            BeginStopPipeline(pipeline, Handler);
        }

        public static void BeginStopPipeline(PowerShell pipeline, AsyncCallback callback)
        {
            if (pipeline == null) throw new ArgumentNullException("pipeline");
            if (callback == null) throw new ArgumentNullException("callback");

            StopCompleted.Reset();
            try { pipeline.BeginStop(callback, pipeline); }
            catch
            {
                StopCompleted.Set();
                throw;
            }
        }

        public static bool WaitForCompletion(int millisecondsTimeout)
        {
            return StopCompleted.WaitOne(millisecondsTimeout);
        }

        private static void CompleteStop(IAsyncResult stopResult)
        {
            PowerShell stoppedPowerShell = stopResult == null
                ? null
                : stopResult.AsyncState as PowerShell;
            if (stoppedPowerShell == null)
            {
                StopCompleted.Set();
                return;
            }

            try
            {
                Runspace stoppedRunspace = null;
                try { stoppedRunspace = stoppedPowerShell.Runspace; } catch { }
                try { stoppedPowerShell.EndStop(stopResult); } catch { }
                try { stoppedPowerShell.Dispose(); } catch { }

                if (stoppedRunspace != null)
                {
                    try { stoppedRunspace.Close(); } catch { }
                    try { stoppedRunspace.Dispose(); } catch { }
                }
            }
            finally
            {
                StopCompleted.Set();
            }
        }
    }
}
'@
    Add-Type -TypeDefinition $scanStopCallbackSource -ErrorAction Stop | Out-Null
}

[System.Windows.Forms.Application]::EnableVisualStyles()

$script:AppName = 'MultiInstance Guard'
$script:AppVersion = '2.0.4'
$script:DataDirectory = Join-Path $env:APPDATA 'MultiInstanceGuard'
$script:ConfigPath = Join-Path $script:DataDirectory 'config.json'
$script:BackupPath = Join-Path $script:DataDirectory 'config.backup.json'
$script:LogPath = Join-Path $script:DataDirectory 'activity.log'
$script:StartupTaskName = 'MultiInstanceGuard'
$script:Rules = New-Object 'System.Collections.Generic.List[object]'
$script:ExcludedPaths = New-Object 'System.Collections.Generic.List[string]'
$script:Keepers = @{}
$script:GlobalKeepers = @{}
$script:NotificationTimes = @{}
$script:DetectionLogTimes = @{}
$script:LogEntries = New-Object 'System.Collections.Generic.List[object]'
$script:ProcessSnapshot = @()
$script:ScanIntervalSeconds = 3
$script:NotificationCooldownSeconds = 60
$script:MaxLogEntries = 500
$script:GlobalEnabled = $false
$script:EnforcementEnabled = $false
$script:MonitoringPaused = $false
$script:MonitoringStateVersion = 0
$script:ScanMonitoringStateVersion = 0
$script:StartWithWindows = $false
$script:MinimizeToTray = $true
$script:NotificationsEnabled = $true
$script:SoundEnabled = $true
$script:Busy = $false
$script:ExitRequested = $false
$script:ScanCount = 0
$script:LastScan = $null
$script:DetectedDuplicates = 0
$script:AutoScrollLog = $true
$script:WindowGeometry = $null
$script:NotifyIcon = $null
$script:TrayMenu = $null
$script:Window = $null
$script:Timer = $null
$script:ScanPollTimer = $null
$script:TraySingleClickTimer = $null
$script:ScanPowerShell = $null
$script:ScanRunspace = $null
$script:ScanAsyncResult = $null
$script:ManualScanPending = $false
$script:LogBox = $null
$script:StatusText = $null
$script:RulesGrid = $null
$script:ExcludeList = $null
$script:ProcessGrid = $null
$script:ActivitySearch = $null
$script:GlobalCheck = $null
$script:EnforceCheck = $null
$script:PauseCheck = $null
$script:StatRules = $null
$script:StatProcesses = $null
$script:StatDuplicates = $null
$script:StatScans = $null
$script:DefaultExcludedProcessNames = @(
    'chrome','msedge','firefox','brave','opera','opera_gx','vivaldi','browser',
    'steam','steamwebhelper','steamservice','steamerrorreporter',
    'discord','update','squirrel','teams','ms-teams','msteams','outlook',
    'onedrive','officeclicktorun','winword','excel','powerpnt',
    'acrobat','acrord32','adobeipcbroker','creative cloud','ccxprocess',
    'photoshop','illustrator','premiere pro','afterfx',
    'epicgameslauncher','epicwebhelper','eosoverlayrenderer',
    'ubisoftconnect','upc','battle.net','agent','blizzard',
    'riotclientservices','riotclientux','leagueclient','valorant','vgc',
    'eadesktop','eabackgroundservice','origin','galaxyclient','gog galaxy',
    'rockstar games launcher','socialclubhelper',
    'nvidia share','nvcontainer','nvdisplay.container','nvsphelper64',
    'amdow','radeonsoftware','atieclxx','atiesrxx',
    'widgetservice','widgets','searchhost','startmenuexperiencehost',
    'shellexperiencehost','textinputhost','applicationframehost',
    'runtimebroker','ctfmon','dllhost','werfault','wermgr',
    'audiodg','fontdrvhost','conhost','taskhostw','backgroundtaskhost',
    'lockapp','logonui','securityhealthservice','securityhealthsystray',
    'spoolsv','wudfhost','dashost','devicecensus',
    # Shells and scripting hosts are frequently run in parallel by developers.
    'powershell','pwsh','cmd','windowsterminal','wt'
) | ForEach-Object { $_.Trim().ToLowerInvariant() }
$script:Options = [ordered]@{
    ProtectCriticalProcesses = $true
    ExcludeWindowsFolder = $true
    ExcludeWindowsApps = $true
    UseBuiltInExclusions = $true
    KeepOldestInstance = $true
    NotifyOnDetection = $true
    NotifyOnClosure = $true
    SoundOnDetection = $true
    SoundOnClosure = $true
    DeduplicateNotifications = $true
    LogToFile = $true
    ScanAtStartup = $true
    ShowHideBalloon = $true
    RestoreOnTrayClick = $true
    RestoreOnTrayDoubleClick = $true
    RememberWindowPosition = $false
    ShowDetectionInLog = $true
    ConfirmGlobalMode = $true
    ConfirmEnforcement = $true
    StartPaused = $false
}

$script:SystemDirectory = [string][System.Environment]::SystemDirectory
if ([string]::IsNullOrWhiteSpace($script:SystemDirectory) -or -not [IO.Path]::IsPathRooted($script:SystemDirectory) -or -not (Test-Path -LiteralPath $script:SystemDirectory -PathType Container)) {
    throw 'Impossible de déterminer le dossier système de Windows.'
}
$script:WindowsRoot = [IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($script:SystemDirectory)).TrimEnd('\') + '\'

function Ensure-DataDirectory {
    if (-not (Test-Path -LiteralPath $script:DataDirectory)) {
        New-Item -ItemType Directory -Path $script:DataDirectory -Force | Out-Null
    }
}

function Add-Log {
    param(
        [Parameter(Mandatory=$true)][string]$Message,
        [ValidateSet('INFO','WARN','ERROR','SUCCESS')][string]$Level = 'INFO'
    )
    $entry = [pscustomobject]@{
        Time = Get-Date
        Level = $Level
        Message = $Message
    }
    $script:LogEntries.Add($entry)
    while ($script:LogEntries.Count -gt $script:MaxLogEntries) { $script:LogEntries.RemoveAt(0) }

    if ($script:Options.LogToFile) {
        try {
            Ensure-DataDirectory
            $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f $entry.Time, $Level, $Message
            Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8
            $logInfo = Get-Item -LiteralPath $script:LogPath -ErrorAction SilentlyContinue
            if ($logInfo -and $logInfo.Length -gt 5MB) {
                $recentLines = @(Get-Content -LiteralPath $script:LogPath -Tail 10000 -ErrorAction SilentlyContinue)
                [IO.File]::WriteAllLines($script:LogPath,$recentLines,([System.Text.UTF8Encoding]::new($false)))
            }
        } catch { }
    }

    if ($null -ne $script:LogBox) {
        try {
            $filter = ''
            if ($null -ne $script:ActivitySearch) { $filter = [string]$script:ActivitySearch.Text }
            if (-not $filter -or $Message -match [regex]::Escape($filter)) {
                [void]$script:LogBox.Items.Add(('{0:HH:mm:ss}  [{1}]  {2}' -f $entry.Time, $Level, $Message))
                while ($script:LogBox.Items.Count -gt $script:MaxLogEntries) { $script:LogBox.Items.RemoveAt(0) }
                if ($script:AutoScrollLog -and $script:LogBox.Items.Count -gt 0) {
                    $script:LogBox.ScrollIntoView($script:LogBox.Items[$script:LogBox.Items.Count - 1])
                }
            }
        } catch { }
    }
    try { Update-ActivityEmptyState } catch { }
}

function Update-ActivityEmptyState {
    if ($null -eq $script:LogBox -or $null -eq $script:Window) { return }
    $emptyState = $script:Window.FindName('ActivityEmptyState')
    if ($null -eq $emptyState) { return }

    if ($script:LogBox.Items.Count -eq 0) {
        if ($script:LogEntries.Count -eq 0) {
            $emptyState.Text = 'Aucun événement pour le moment.'
        } else {
            $emptyState.Text = 'Aucun événement ne correspond à cette recherche.'
        }
        $emptyState.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $emptyState.Visibility = [System.Windows.Visibility]::Collapsed
    }
}

function Save-Configuration {
    Ensure-DataDirectory
    $ruleData = @(
        foreach ($rule in $script:Rules) {
            [pscustomobject]@{ Path = [string]$rule.Path; Enabled = [bool]$rule.Enabled }
        }
    )
    $excludedData = @($script:ExcludedPaths | ForEach-Object { [string]$_ })
    $config = [pscustomobject]@{
        ConfigVersion = 2
        AppVersion = $script:AppVersion
        GlobalEnabled = [bool]$script:GlobalEnabled
        EnforcementEnabled = [bool]$script:EnforcementEnabled
        MonitoringPaused = [bool]$script:MonitoringPaused
        ScanIntervalSeconds = [int]$script:ScanIntervalSeconds
        NotificationCooldownSeconds = [int]$script:NotificationCooldownSeconds
        MaxLogEntries = [int]$script:MaxLogEntries
        StartWithWindows = [bool]$script:StartWithWindows
        MinimizeToTray = [bool]$script:MinimizeToTray
        NotificationsEnabled = [bool]$script:NotificationsEnabled
        SoundEnabled = [bool]$script:SoundEnabled
        AutoScrollLog = [bool]$script:AutoScrollLog
        WindowGeometry = $script:WindowGeometry
        Options = $script:Options
        Rules = $ruleData
        ExcludedPaths = $excludedData
    }
    $json = ConvertTo-Json -InputObject $config -Depth 8
    $tempPath = $script:ConfigPath + '.tmp'
    [IO.File]::WriteAllText($tempPath, $json, ([System.Text.UTF8Encoding]::new($false)))
    if (Test-Path -LiteralPath $script:ConfigPath) {
        try { Copy-Item -LiteralPath $script:ConfigPath -Destination $script:BackupPath -Force } catch { }
    }
    Move-Item -LiteralPath $tempPath -Destination $script:ConfigPath -Force
}

function Set-MonitoringPaused {
    param([bool]$Paused)

    $previousState = [bool]$script:MonitoringPaused
    $script:MonitoringPaused = [bool]$Paused
    if ($previousState -ne $script:MonitoringPaused) {
        $script:MonitoringStateVersion++
    }
}

function Test-ScanResultValidity {
    param(
        [bool]$ManualScan,
        [bool]$MonitoringPaused,
        [int]$ScanStateVersion,
        [int]$CurrentStateVersion
    )

    # An explicitly requested manual scan is independent of automatic pause state.
    if ($ManualScan) { return $true }
    return (-not $MonitoringPaused -and $ScanStateVersion -eq $CurrentStateVersion)
}

# Keep the shutdown admission decision pure so it can be exercised without WPF.
function Test-ScanAdmission {
    param([bool]$ExitRequested)
    return (-not $ExitRequested)
}

# Keep the single- and double-click preferences independent. NotifyIcon raises
# MouseClick for the first click before it knows whether a second click follows.
function Test-TrayRestoreGesture {
    param(
        [ValidateSet('SingleClick','DoubleClick')][string]$Gesture,
        [bool]$IsLeftButton,
        [bool]$RestoreOnTrayClick,
        [bool]$RestoreOnTrayDoubleClick
    )

    if (-not $IsLeftButton) { return $false }
    if ($Gesture -eq 'SingleClick') { return [bool]$RestoreOnTrayClick }
    return [bool]$RestoreOnTrayDoubleClick
}

# Capture the action and a live reference to the application exit flag. The
# dispatcher may execute this delegate after Queue-UiAction has returned and
# after Exit-Guard has changed the flag.
function New-QueuedUiCallback {
    param([Parameter(Mandatory=$true)][scriptblock]$Action)

    $actionToRun = $Action
    $exitRequestedReference = [ref]$script:ExitRequested
    $callbackScript = {
        if ([bool]$exitRequestedReference.Value) { return }
        & $actionToRun
    }.GetNewClosure()

    return [Action]$callbackScript
}

function Import-ConfigurationObject {
    param([Parameter(Mandatory=$true)]$Data)
    $script:Rules.Clear()
    $script:ExcludedPaths.Clear()
    $script:Keepers.Clear()
    $script:GlobalKeepers.Clear()

    if ($Data -is [array] -or $Data -is [System.Collections.IList]) {
        $savedRules = @($Data)
    } elseif ($null -ne $Data.PSObject.Properties['Rules']) {
        $savedRules = @($Data.Rules)
        foreach ($name in @('GlobalEnabled','EnforcementEnabled','StartWithWindows','MinimizeToTray','NotificationsEnabled','SoundEnabled','AutoScrollLog')) {
            if ($null -ne $Data.PSObject.Properties[$name]) {
                Set-Variable -Name $name -Scope Script -Value ([bool]$Data.$name)
            }
        }
        if ($null -ne $Data.PSObject.Properties['MonitoringPaused']) {
            Set-MonitoringPaused -Paused ([bool]$Data.MonitoringPaused)
        }
        if ($null -ne $Data.PSObject.Properties['ScanIntervalSeconds']) {
            $script:ScanIntervalSeconds = [Math]::Max(2, [Math]::Min(30, [int]$Data.ScanIntervalSeconds))
        }
        if ($null -ne $Data.PSObject.Properties['NotificationCooldownSeconds']) {
            $script:NotificationCooldownSeconds = [Math]::Max(5, [Math]::Min(600, [int]$Data.NotificationCooldownSeconds))
        }
        if ($null -ne $Data.PSObject.Properties['MaxLogEntries']) {
            $script:MaxLogEntries = [Math]::Max(50, [Math]::Min(5000, [int]$Data.MaxLogEntries))
        }
        if ($null -ne $Data.PSObject.Properties['WindowGeometry']) { $script:WindowGeometry = $Data.WindowGeometry }
        if ($null -ne $Data.PSObject.Properties['Options'] -and $null -ne $Data.Options) {
            foreach ($key in @($script:Options.Keys)) {
                if ($null -ne $Data.Options.PSObject.Properties[$key]) {
                    $script:Options[$key] = [bool]$Data.Options.$key
                }
            }
        }
        foreach ($pathValue in @($Data.ExcludedPaths)) {
            if ($pathValue) {
                try {
                    $full = [IO.Path]::GetFullPath([string]$pathValue)
                    if (-not (Test-PathInList $script:ExcludedPaths $full)) { $script:ExcludedPaths.Add($full) }
                } catch { }
            }
        }
    } else {
        $savedRules = @()
    }
    # Critical-process protection is a mandatory safety boundary. Ignore any
    # legacy configuration that attempted to disable it.
    $script:Options.ProtectCriticalProcesses = $true

    foreach ($item in $savedRules) {
        if (-not $item.Path) { continue }
        try {
            $fullPath = [IO.Path]::GetFullPath([string]$item.Path)
            $existing = @($script:Rules | Where-Object { [string]::Equals($_.Path,$fullPath,[StringComparison]::OrdinalIgnoreCase) })
            if ($existing.Count -eq 0) {
                $enabled = $true
                if ($null -ne $item.PSObject.Properties['Enabled']) { $enabled = [bool]$item.Enabled }
                $script:Rules.Add([pscustomobject]@{ Path=$fullPath; Enabled=$enabled })
            }
        } catch { }
    }
}

function Load-Configuration {
    if (-not (Test-Path -LiteralPath $script:ConfigPath)) { return }
    try {
        $data = Get-Content -LiteralPath $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
        Import-ConfigurationObject $data
    } catch {
        try {
            $corruptName = $script:ConfigPath + '.corrupt-' + (Get-Date -Format 'yyyyMMdd-HHmmss')
            Copy-Item -LiteralPath $script:ConfigPath -Destination $corruptName -Force
        } catch { }
        [System.Windows.MessageBox]::Show(
            "La configuration est illisible. Une copie a été conservée pour diagnostic.`r`n`r`n$($_.Exception.Message)",
            $script:AppName, [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
    }
}

function Load-ActivityHistory {
    if (-not (Test-Path -LiteralPath $script:LogPath)) { return }
    try {
        $history = @(Get-Content -LiteralPath $script:LogPath -Tail $script:MaxLogEntries -ErrorAction Stop)
        foreach ($line in $history) {
            $when = Get-Date
            $level = 'INFO'
            $message = [string]$line
            if ($line -match '^(?<date>\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}) \[(?<level>INFO|WARN|ERROR|SUCCESS)\] (?<message>.*)$') {
                try { $when = [datetime]::Parse($Matches.date) } catch { }
                $level = $Matches.level
                $message = $Matches.message
            } elseif ($line.Length -ge 19 -and $line.Substring(0,19) -match '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$') {
                try { $when = [datetime]::Parse($line.Substring(0,19)) } catch { }
                $message = $line.Substring([Math]::Min(22,$line.Length)).Trim()
            }
            $script:LogEntries.Add([pscustomobject]@{Time=$when;Level=$level;Message=$message})
        }
    } catch { }
}

function Test-StartupTaskExists {
    # Enumerate the root task folder through the Task Scheduler API. Unlike
    # parsing schtasks.exe output, this distinguishes "not present" from an
    # inspection failure without depending on the Windows display language.
    $scheduler = $null
    $rootFolder = $null
    $tasks = $null
    try {
        $scheduler = New-Object -ComObject 'Schedule.Service' -ErrorAction Stop
        $scheduler.Connect()
        $rootFolder = $scheduler.GetFolder('\')
        $tasks = $rootFolder.GetTasks(1)
        for ($index = 1; $index -le [int]$tasks.Count; $index++) {
            $task = $null
            try {
                $task = $tasks.Item($index)
                if ([string]::Equals([string]$task.Name,[string]$script:StartupTaskName,[StringComparison]::OrdinalIgnoreCase)) {
                    return $true
                }
            } finally {
                if ($null -ne $task) {
                    try {
                        if ([System.Runtime.InteropServices.Marshal]::IsComObject($task)) {
                            [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($task)
                        }
                    } catch { }
                }
            }
        }
        return $false
    } catch {
        throw ("Impossible de vérifier l'état de la tâche de démarrage : {0}" -f $_.Exception.Message)
    } finally {
        foreach ($comObject in @($tasks,$rootFolder,$scheduler)) {
            if ($null -ne $comObject) {
                try {
                    if ([System.Runtime.InteropServices.Marshal]::IsComObject($comObject)) {
                        [void][System.Runtime.InteropServices.Marshal]::FinalReleaseComObject($comObject)
                    }
                } catch { }
            }
        }
    }
}

function Get-WindowsSystemExecutablePath {
    param([Parameter(Mandatory=$true)][string]$FileName)

    # Accept only a leaf name; callers cannot smuggle an alternate directory.
    if ([string]::IsNullOrWhiteSpace($FileName) -or [IO.Path]::GetFileName($FileName) -cne $FileName) {
        throw 'Nom de fichier système invalide.'
    }
    # Environment.SystemDirectory calls the OS API. Unlike $env:SystemRoot, it
    # cannot be redirected by an inherited environment block.
    $systemDirectory = [string][System.Environment]::SystemDirectory
    if ([string]::IsNullOrWhiteSpace($systemDirectory) -or -not [IO.Path]::IsPathRooted($systemDirectory) -or -not (Test-Path -LiteralPath $systemDirectory -PathType Container)) {
        throw 'Impossible de déterminer le dossier système Windows.'
    }

    $executablePath = Join-Path $systemDirectory $FileName
    if (-not (Test-Path -LiteralPath $executablePath -PathType Leaf)) {
        throw ("Exécutable système introuvable : {0}" -f $executablePath)
    }
    return $executablePath
}

function Invoke-Schtasks {
    param([Parameter(Mandatory=$true)][string[]]$Arguments)

    # This helper anchors the executable to the OS-returned system directory,
    # never to PATH or the inherited SystemRoot environment variable.
    $taskExe = Get-WindowsSystemExecutablePath -FileName 'schtasks.exe'
    & $taskExe @Arguments | Out-Null
    return [int]$LASTEXITCODE
}

function Set-StartupTask {
    param([bool]$Enable)
    # A failed inspection is an error, never evidence that the task is absent.
    $taskExists = Test-StartupTaskExists
    if ($Enable) {
        $appPath = Get-ApplicationFilePath
        if (-not $appPath -or -not (Test-Path -LiteralPath $appPath)) {
            throw 'Impossible de déterminer le chemin de lʼapplication.'
        }
        if ([IO.Path]::GetExtension($appPath) -ieq '.exe' -and [IO.Path]::GetFileNameWithoutExtension($appPath) -notin @('powershell','pwsh')) {
            $taskRun = '"{0}" -StartMinimized' -f $appPath
        } else {
            $powershellExe = Get-WindowsSystemExecutablePath -FileName 'powershell.exe'
            $taskRun = '"{0}" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{1}" -StartMinimized' -f $powershellExe, $appPath
        }
        $createExitCode = Invoke-Schtasks -Arguments @(
            '/Create','/TN',$script:StartupTaskName,'/TR',$taskRun,
            '/SC','ONLOGON','/RL','HIGHEST','/F'
        )
        if ($createExitCode -ne 0) { throw "Échec de création de la tâche planifiée (code $createExitCode)." }
        if (-not (Test-StartupTaskExists)) { throw 'La tâche de démarrage reste introuvable après sa création.' }
        $script:StartWithWindows = $true
        Add-Log 'Démarrage automatique configuré.' 'SUCCESS'
    } else {
        if ($taskExists) {
            # The task was confirmed to exist above. Propagate any module,
            # access or scheduler error; verify absence before marking it disabled.
            Unregister-ScheduledTask -TaskName $script:StartupTaskName -TaskPath '\' -Confirm:$false -ErrorAction Stop
            if (Test-StartupTaskExists) { throw 'La tâche de démarrage est toujours présente après sa suppression.' }
        }
        # The task is either confirmed absent already or confirmed deleted.
        $script:StartWithWindows = $false
        Add-Log 'Démarrage automatique désactivé.'
    }
}

function Show-GuardNotification {
    param([string]$Title,[string]$Message,[ValidateSet('Info','Warning','Error')][string]$Kind='Info',[string]$DedupKey='')
    if (-not $script:NotificationsEnabled -or $null -eq $script:NotifyIcon) { return }
    if ($Kind -eq 'Warning' -and -not $script:Options.NotifyOnDetection) { return }
    if ($Kind -eq 'Info' -and -not $script:Options.NotifyOnClosure) { return }
    if ($DedupKey -and $script:Options.DeduplicateNotifications) {
        $now = Get-Date
        if ($script:NotificationTimes.ContainsKey($DedupKey) -and
            ($now - $script:NotificationTimes[$DedupKey]).TotalSeconds -lt $script:NotificationCooldownSeconds) { return }
        $script:NotificationTimes[$DedupKey] = $now
    }
    $play = $script:SoundEnabled
    if ($Kind -eq 'Warning' -and -not $script:Options.SoundOnDetection) { $play = $false }
    if ($Kind -eq 'Info' -and -not $script:Options.SoundOnClosure) { $play = $false }
    if ($play) {
        try {
            switch ($Kind) {
                'Warning' { [System.Media.SystemSounds]::Exclamation.Play() }
                'Error' { [System.Media.SystemSounds]::Hand.Play() }
                default { [System.Media.SystemSounds]::Asterisk.Play() }
            }
        } catch { }
    }
    try {
        $icon = [System.Windows.Forms.ToolTipIcon]::Info
        if ($Kind -eq 'Warning') { $icon = [System.Windows.Forms.ToolTipIcon]::Warning }
        if ($Kind -eq 'Error') { $icon = [System.Windows.Forms.ToolTipIcon]::Error }
        $script:NotifyIcon.BalloonTipTitle = $Title
        $script:NotifyIcon.BalloonTipText = $Message
        $script:NotifyIcon.BalloonTipIcon = $icon
        $script:NotifyIcon.ShowBalloonTip(4500)
    } catch { }
}

function Test-PathInList {
    param([System.Collections.IEnumerable]$List,[string]$Path)
    foreach ($candidate in $List) {
        if ([string]::Equals([string]$candidate,$Path,[StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# These exclusions belong to global monitoring only. Individual executable
# rules are evaluated independently later in Complete-GuardScan.
function Test-GlobalPathExcluded {
    param([AllowNull()][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) { return $true }
    if ($script:Options.ExcludeWindowsFolder -and $script:WindowsRoot -and
        $Path.StartsWith($script:WindowsRoot,[StringComparison]::OrdinalIgnoreCase)) { return $true }
    if ($script:Options.ExcludeWindowsApps -and $Path -match '\\WindowsApps\\') { return $true }
    if (Test-PathInList $script:ExcludedPaths $Path) { return $true }

    $processName = [IO.Path]::GetFileNameWithoutExtension($Path).ToLowerInvariant()
    if ($script:Options.UseBuiltInExclusions -and $script:DefaultExcludedProcessNames -contains $processName) { return $true }

    return $false
}

function Get-ProcessPath {
    param($Process)
    try { return [IO.Path]::GetFullPath($Process.MainModule.FileName) } catch { return $null }
}

function Get-ProcessStartTime {
    param($Process)
    try { return $Process.StartTime } catch { return [datetime]::MaxValue }
}

# A process may be terminated only when both the scan-time identity and the
# freshly queried identity are complete and equal. Missing access is a denial.
function Test-ProcessIdentity {
    param(
        [AllowNull()][string]$ExpectedPath,
        [AllowNull()][string]$ActualPath,
        [datetime]$ExpectedStartTime = [datetime]::MaxValue,
        [datetime]$ActualStartTime = [datetime]::MaxValue
    )
    if ([string]::IsNullOrWhiteSpace($ExpectedPath) -or [string]::IsNullOrWhiteSpace($ActualPath)) {
        return $false
    }
    if ($ExpectedStartTime -eq [datetime]::MaxValue -or $ActualStartTime -eq [datetime]::MaxValue) {
        return $false
    }
    if (-not [string]::Equals($ExpectedPath,$ActualPath,[StringComparison]::OrdinalIgnoreCase)) {
        return $false
    }
    return ($ExpectedStartTime -eq $ActualStartTime)
}

# Selection is stricter than a display row: PID, full image path and a known
# process start time must all identify the exact same instance.
function Test-ProcessSelectionIdentity {
    param(
        [int]$ExpectedId,
        [AllowNull()][string]$ExpectedPath,
        [datetime]$ExpectedStartTime = [datetime]::MaxValue,
        [int]$ActualId,
        [AllowNull()][string]$ActualPath,
        [datetime]$ActualStartTime = [datetime]::MaxValue
    )
    if ($ExpectedId -le 0 -or $ExpectedId -ne $ActualId) { return $false }
    return (Test-ProcessIdentity -ExpectedPath $ExpectedPath -ActualPath $ActualPath -ExpectedStartTime $ExpectedStartTime -ActualStartTime $ActualStartTime)
}

# Keeper identity is checked independently from duplicate identity. A remembered
# PID is not sufficient: the exact image and process start time must still match.
function Test-KeeperProcessIdentity {
    param(
        [int]$ExpectedId,
        [int]$ActualId,
        [AllowNull()][string]$ExpectedPath,
        [AllowNull()][string]$ActualPath,
        [datetime]$ExpectedStartTime = [datetime]::MaxValue,
        [datetime]$ActualStartTime = [datetime]::MaxValue
    )
    if ($ExpectedId -le 0 -or $ExpectedId -ne $ActualId) { return $false }
    return (Test-ProcessIdentity -ExpectedPath $ExpectedPath -ActualPath $ActualPath -ExpectedStartTime $ExpectedStartTime -ActualStartTime $ActualStartTime)
}

function Test-WindowsCriticalProcess {
    param([Parameter(Mandatory=$true)][IntPtr]$ProcessHandle)

    $critical = $false
    $querySucceeded = [MultiInstanceGuard.NativeProcessSafety]::IsProcessCritical(
        $ProcessHandle,
        [ref]$critical
    )
    if (-not $querySucceeded) {
        $errorCode = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        $nativeError = New-Object System.ComponentModel.Win32Exception -ArgumentList $errorCode
        throw ("Impossible de vérifier l’état critique du processus : {0}" -f $nativeError.Message)
    }

    return [bool]$critical
}

function Get-GuardTerminationBlockReason {
    param(
        [int]$ExpectedId,
        [int]$ActualId,
        [AllowNull()][string]$ExpectedPath,
        [AllowNull()][string]$ActualPath,
        [datetime]$ExpectedStartTime = [datetime]::MaxValue,
        [datetime]$ActualStartTime = [datetime]::MaxValue,
        [int]$ApplicationId,
        [AllowNull()][string]$WindowsRoot,
        [AllowNull()][string]$ApplicationImagePath,
        [bool]$RequireApplicationImagePath,
        [bool]$IsCriticalProcess = $false
    )

    # These are hard safety boundaries, not user-configurable preferences.
    $criticalNames = @('system','idle','smss','csrss','wininit','winlogon','services','lsass','lsaiso','svchost','registry','fontdrvhost','dwm','multiinstanceguard','powershell','pwsh')

    if ($ExpectedId -eq $ApplicationId -or $ActualId -eq $ApplicationId) {
        return 'la cible correspond au PID de MultiInstance Guard'
    }
    if ($IsCriticalProcess) {
        return 'Windows signale que le processus est critique'
    }
    if ([string]::IsNullOrWhiteSpace($ExpectedPath) -or [string]::IsNullOrWhiteSpace($ActualPath)) {
        return 'le chemin exécutable n’est pas vérifiable'
    }
    if ($RequireApplicationImagePath -and [string]::IsNullOrWhiteSpace($ApplicationImagePath)) {
        return 'le chemin de l’EXE applicatif compilé n’est pas vérifiable'
    }
    if ($criticalNames -contains [IO.Path]::GetFileNameWithoutExtension($ExpectedPath).ToLowerInvariant()) {
        return 'le nom correspond à un processus Windows critique'
    }
    if ($WindowsRoot -and (
        $ExpectedPath.StartsWith($WindowsRoot,[StringComparison]::OrdinalIgnoreCase) -or
        $ActualPath.StartsWith($WindowsRoot,[StringComparison]::OrdinalIgnoreCase)
    )) {
        return 'l’exécutable se trouve dans le dossier Windows'
    }
    if ($ApplicationImagePath -and (
        [string]::Equals($ExpectedPath,$ApplicationImagePath,[StringComparison]::OrdinalIgnoreCase) -or
        [string]::Equals($ActualPath,$ApplicationImagePath,[StringComparison]::OrdinalIgnoreCase)
    )) {
        return 'le chemin correspond à l’exécutable de MultiInstance Guard'
    }
    if ($ExpectedId -ne $ActualId) {
        return 'le PID relu ne correspond plus au PID détecté'
    }
    if (-not (Test-ProcessIdentity -ExpectedPath $ExpectedPath -ActualPath $ActualPath -ExpectedStartTime $ExpectedStartTime -ActualStartTime $ActualStartTime)) {
        if ($ExpectedStartTime -eq [datetime]::MaxValue -or $ActualStartTime -eq [datetime]::MaxValue) {
            return 'l’heure de démarrage n’est pas accessible ; l’identité ne peut pas être confirmée'
        }
        if (-not [string]::Equals($ExpectedPath,$ActualPath,[StringComparison]::OrdinalIgnoreCase)) {
            return 'le chemin exécutable a changé'
        }
        return 'l’heure de démarrage a changé ; le PID a pu être réutilisé'
    }

    return $null
}

# Open and verify a live handle to the selected keeper before closing any
# duplicate. The Process handle remains bound to that process instance, so a
# recycled PID cannot silently become the survivor while this group is handled.
function Test-NativeProcessHandleRunning {
    param([Parameter(Mandatory=$true)][IntPtr]$ProcessHandle)

    if ($ProcessHandle -eq [IntPtr]::Zero) {
        throw 'Le handle du keeper est invalide.'
    }

    $isRunning = $false
    $nativeError = 0
    $querySucceeded = [MultiInstanceGuard.NativeProcessSafety]::TryIsProcessRunning(
        $ProcessHandle,
        [ref]$isRunning,
        [ref]$nativeError
    )
    if (-not $querySucceeded) {
        $nativeException = New-Object System.ComponentModel.Win32Exception -ArgumentList $nativeError
        throw ("Impossible de vérifier l’état du keeper sur son handle : {0}" -f $nativeException.Message)
    }

    return [bool]$isRunning
}

# Pin the keeper's exact kernel process object. Its query and synchronize rights
# are sufficient to verify identity and observe exit without reopening a PID.
function Get-VerifiedKeeperHandle {
    param($Keeper,[string]$ExpectedPath)

    $keeperHandle = [IntPtr]::Zero
    try {
        if ($null -eq $Keeper -or [int]$Keeper.Id -le 0 -or
            [datetime]$Keeper.StartTime -eq [datetime]::MaxValue) { return [IntPtr]::Zero }

        $nativeError = 0
        $keeperHandle = [MultiInstanceGuard.NativeProcessSafety]::OpenProcessForVerification(
            [int]$Keeper.Id,
            [ref]$nativeError
        )
        if ($keeperHandle -eq [IntPtr]::Zero) { return [IntPtr]::Zero }

        $actualId = 0
        $actualPath = $null
        $actualStartTime = [datetime]::MaxValue
        $nativeError = 0
        $identityRead = [MultiInstanceGuard.NativeProcessSafety]::TryGetProcessIdentity(
            $keeperHandle,
            [ref]$actualId,
            [ref]$actualPath,
            [ref]$actualStartTime,
            [ref]$nativeError
        )
        if (-not $identityRead) { return [IntPtr]::Zero }

        $identityMatches = Test-KeeperProcessIdentity -ExpectedId ([int]$Keeper.Id) -ActualId $actualId -ExpectedPath $ExpectedPath -ActualPath $actualPath -ExpectedStartTime ([datetime]$Keeper.StartTime) -ActualStartTime $actualStartTime
        if (-not $identityMatches) { return [IntPtr]::Zero }
        if (-not (Test-NativeProcessHandleRunning -ProcessHandle $keeperHandle)) { return [IntPtr]::Zero }

        # Transfer ownership to the caller; all failure paths close locally.
        $verifiedHandle = $keeperHandle
        $keeperHandle = [IntPtr]::Zero
        return $verifiedHandle
    } catch {
        return [IntPtr]::Zero
    } finally {
        if ($keeperHandle -ne [IntPtr]::Zero) {
            [MultiInstanceGuard.NativeProcessSafety]::CloseProcessHandle($keeperHandle)
        }
    }
}

function Stop-GuardDuplicate {
    param($Process,[string]$Path,[string]$Mode,[IntPtr]$KeeperHandle)
    if (-not $script:EnforcementEnabled) {
        $detectionKey = '{0}|{1}|{2}' -f $Mode,$Path,$Process.Id
        $now = Get-Date
        $shouldLog = $true
        if ($script:DetectionLogTimes.ContainsKey($detectionKey) -and
            ($now - $script:DetectionLogTimes[$detectionKey]).TotalSeconds -lt $script:NotificationCooldownSeconds) { $shouldLog = $false }
        if ($shouldLog) { $script:DetectionLogTimes[$detectionKey] = $now }
        if ($script:Options.ShowDetectionInLog -and $shouldLog) {
            Add-Log ("APERÇU {0} : {1} supplémentaire détecté (PID {2}) — aucune fermeture." -f $Mode,[IO.Path]::GetFileName($Path),$Process.Id) 'WARN'
        }
        Show-GuardNotification 'Instance supplémentaire détectée' ("{0} • PID {1} (aperçu)" -f [IO.Path]::GetFileName($Path),$Process.Id) 'Warning' $detectionKey
        return
    }
    if ($KeeperHandle -eq [IntPtr]::Zero) {
        Add-Log ("Sécurité : fermeture refusée pour {0} (PID {1}) : l’instance à conserver n’est pas vérifiée." -f [IO.Path]::GetFileName($Path),$Process.Id) 'WARN'
        return
    }
    $targetHandle = [IntPtr]::Zero
    try {
        try {
            $keeperStillRunning = Test-NativeProcessHandleRunning -ProcessHandle $KeeperHandle
        } catch {
            Add-Log ("Sécurité : fermeture refusée pour {0} (PID {1}) : l’état du keeper ne peut pas être vérifié ({2})." -f [IO.Path]::GetFileName($Path),$Process.Id,$_.Exception.Message) 'WARN'
            return
        }
        if (-not $keeperStillRunning) {
            Add-Log ("Sécurité : fermeture refusée pour {0} (PID {1}) : l’instance à conserver a quitté." -f [IO.Path]::GetFileName($Path),$Process.Id) 'WARN'
            return
        }

        # Open one handle with only query-limited-information and terminate
        # rights. Identity, criticality and termination all use this same
        # process-bound handle, avoiding Process.Handle's broader access mask
        # and preventing a PID lookup from being swapped before Kill().
        $nativeError = 0
        $targetHandle = [MultiInstanceGuard.NativeProcessSafety]::OpenProcessForTermination(
            [int]$Process.Id,
            [ref]$nativeError
        )
        if ($targetHandle -eq [IntPtr]::Zero) {
            $nativeException = New-Object System.ComponentModel.Win32Exception -ArgumentList $nativeError
            throw ("Impossible d’ouvrir le processus avec les droits minimaux requis : {0}" -f $nativeException.Message)
        }

        $actualId = 0
        $freshPath = $null
        $actualStart = [datetime]::MaxValue
        $nativeError = 0
        $identityRead = [MultiInstanceGuard.NativeProcessSafety]::TryGetProcessIdentity(
            $targetHandle,
            [ref]$actualId,
            [ref]$freshPath,
            [ref]$actualStart,
            [ref]$nativeError
        )
        if (-not $identityRead) {
            $nativeException = New-Object System.ComponentModel.Win32Exception -ArgumentList $nativeError
            throw ("Impossible de vérifier l’identité du processus sur son handle : {0}" -f $nativeException.Message)
        }

        $expectedStart = Get-ProcessStartTime $Process
        $isCriticalProcess = $false
        try {
            $isCriticalProcess = Test-WindowsCriticalProcess -ProcessHandle $targetHandle
        } catch {
            Add-Log ("Sécurité : fermeture refusée pour le PID {0} ({1}) : l’état critique Windows ne peut pas être vérifié ({2})." -f $Process.Id,[IO.Path]::GetFileName($Path),$_.Exception.Message) 'WARN'
            return
        }

        $blockReason = Get-GuardTerminationBlockReason -ExpectedId ([int]$Process.Id) -ActualId $actualId -ExpectedPath $Path -ActualPath $freshPath -ExpectedStartTime $expectedStart -ActualStartTime $actualStart -ApplicationId ([int]$PID) -WindowsRoot $script:WindowsRoot -ApplicationImagePath $script:ProtectedApplicationImagePath -RequireApplicationImagePath $script:ApplicationExecutableIdentityRequired -IsCriticalProcess $isCriticalProcess
        if ($blockReason) {
            Add-Log ("Sécurité : fermeture refusée pour le PID {0} ({1}) : {2}." -f $Process.Id,[IO.Path]::GetFileName($Path),$blockReason) 'WARN'
            return
        }

        # The keeper is checked again immediately before terminating the
        # exact target instance whose identity and critical flag were queried.
        try {
            $keeperStillRunning = Test-NativeProcessHandleRunning -ProcessHandle $KeeperHandle
        } catch {
            Add-Log ("Sécurité : fermeture refusée pour {0} (PID {1}) : l’état du keeper ne peut pas être vérifié ({2})." -f [IO.Path]::GetFileName($Path),$Process.Id,$_.Exception.Message) 'WARN'
            return
        }
        if (-not $keeperStillRunning) {
            Add-Log ("Sécurité : fermeture refusée pour {0} (PID {1}) : l’instance à conserver a quitté." -f [IO.Path]::GetFileName($Path),$Process.Id) 'WARN'
            return
        }

        $nativeError = 0
        $terminated = [MultiInstanceGuard.NativeProcessSafety]::TerminateProcessOnHandle(
            $targetHandle,
            0,
            [ref]$nativeError
        )
        if (-not $terminated) {
            $nativeException = New-Object System.ComponentModel.Win32Exception -ArgumentList $nativeError
            throw ("La fermeture du processus a échoué : {0}" -f $nativeException.Message)
        }
        Add-Log ("{0} : instance supplémentaire fermée — {1} (PID {2})." -f $Mode,[IO.Path]::GetFileName($Path),$Process.Id) 'SUCCESS'
        Show-GuardNotification 'Instance supplémentaire fermée' ("{0} • PID {1}" -f [IO.Path]::GetFileName($Path),$Process.Id) 'Info' ($Path + ':' + $Process.Id)
    } catch {
        Add-Log ("Impossible de fermer {0} (PID {1}) : {2}" -f [IO.Path]::GetFileName($Path),$Process.Id,$_.Exception.Message) 'ERROR'
    } finally {
        if ($targetHandle -ne [IntPtr]::Zero) {
            [MultiInstanceGuard.NativeProcessSafety]::CloseProcessHandle($targetHandle)
        }
    }
}

function Select-Keeper {
    param([object[]]$Processes,[hashtable]$KeeperTable,[string]$Key)
    $keeper = $null
    $storedIdentity = $KeeperTable[$Key]

    # A PID can be reused after the original process exits. Keep the existing
    # keeper only when both its PID and its captured start time still match.
    if ($null -ne $storedIdentity -and
        $null -ne $storedIdentity.PSObject.Properties['Id'] -and
        $null -ne $storedIdentity.PSObject.Properties['StartTime']) {
        try {
            $storedId = [int]$storedIdentity.Id
            $storedStartTime = [datetime]$storedIdentity.StartTime
            if ($storedStartTime -ne [datetime]::MaxValue) {
                $keeper = $Processes | Where-Object {
                    ([int]$_.Id -eq $storedId) -and
                    (Test-ProcessIdentity -ExpectedPath $Key -ActualPath ([string]$_.Path) -ExpectedStartTime $storedStartTime -ActualStartTime ([datetime]$_.StartTime))
                } | Select-Object -First 1
            }
        } catch {
            $keeper = $null
        }
    }

    if (-not $keeper) {
        if ($script:Options.KeepOldestInstance) {
            $keeper = $Processes | Sort-Object @{Expression={ $_.StartTime }},Id | Select-Object -First 1
        } else {
            $keeper = $Processes | Sort-Object Id | Select-Object -First 1
        }
    }
    if ($keeper) {
        $KeeperTable[$Key] = [pscustomobject]@{
            Id = [int]$keeper.Id
            StartTime = [datetime]$keeper.StartTime
        }
    }
    return $keeper
}

function Refresh-Dashboard {
    if ($null -eq $script:StatRules) { return }
    $activeRules = @($script:Rules | Where-Object { $_.Enabled }).Count
    $script:StatRules.Text = [string]$activeRules
    $script:StatProcesses.Text = [string]($script:ProcessSnapshot.Count)
    $script:StatDuplicates.Text = [string]$script:DetectedDuplicates
    $script:StatScans.Text = [string]$script:ScanCount
    if ($null -ne $script:StatusText) {
        if ($script:MonitoringPaused) {
            $script:StatusText.Text = 'EN PAUSE  •  La détection automatique est suspendue.'
        } elseif ($script:EnforcementEnabled) {
            $script:StatusText.Text = 'PROTECTION ACTIVE  •  Les instances supplémentaires peuvent être fermées.'
        } else {
            $script:StatusText.Text = 'MODE APERÇU  •  Détection active, aucune fermeture automatique.'
        }
    }
}

function Refresh-RuleList {
    if ($null -eq $script:RulesGrid) { return }
    $filter = ''
    if ($null -ne $script:RuleSearch) { $filter = [string]$script:RuleSearch.Text }
    $rows = @(
        foreach ($rule in $script:Rules) {
            $program = [IO.Path]::GetFileName($rule.Path)
            if (-not $filter -or $program -like "*$filter*" -or $rule.Path -like "*$filter*") {
                [pscustomobject]@{
                    State = if ($rule.Enabled) { 'ACTIF' } else { 'INACTIF' }
                    Program = $program
                    Path = $rule.Path
                    Enabled = [bool]$rule.Enabled
                }
            }
        }
    )
    $script:RulesGrid.ItemsSource = $null
    $script:RulesGrid.ItemsSource = $rows
    $emptyState = Get-Control 'RulesEmptyState'
    if ($rows.Count -eq 0) {
        if ($script:Rules.Count -eq 0) {
            $emptyState.Text = 'Aucune règle configurée. Ajoutez un exécutable pour commencer.'
        } else {
            $emptyState.Text = 'Aucun programme ne correspond à cette recherche.'
        }
        $emptyState.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $emptyState.Visibility = [System.Windows.Visibility]::Collapsed
    }
    Update-SelectionActions
}

function Refresh-ExclusionList {
    if ($null -eq $script:ExcludeList) { return }
    $script:ExcludeList.Items.Clear()
    foreach ($path in $script:ExcludedPaths) { [void]$script:ExcludeList.Items.Add($path) }
    $emptyState = Get-Control 'ExclusionsEmptyState'
    if ($script:ExcludedPaths.Count -eq 0) {
        $emptyState.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $emptyState.Visibility = [System.Windows.Visibility]::Collapsed
    }
    Update-SelectionActions
}

function Refresh-ProcessGrid {
    if ($null -eq $script:ProcessGrid) { return }

    # A PID can be reused by the same executable. Preserve a row only when its
    # complete identity (PID, path and start time) is still present in the new snapshot.
    $selectedProcessId = $null
    $selectedProcessPath = $null
    $selectedProcessStartTime = $null
    if ($null -ne $script:ProcessGrid.SelectedItem) {
        $selectedProcessId = [int]$script:ProcessGrid.SelectedItem.PID
        $selectedProcessPath = [string]$script:ProcessGrid.SelectedItem.Path
        $selectedProcessStartTime = [datetime]$script:ProcessGrid.SelectedItem.StartTime
    }

    $filter = ''
    if ($null -ne $script:ProcessSearch) { $filter = [string]$script:ProcessSearch.Text }
    $rows = @(
        foreach ($proc in $script:ProcessSnapshot) {
            if (-not $filter -or $proc.Name -like "*$filter*" -or $proc.Path -like "*$filter*" -or [string]$proc.Id -like "*$filter*") {
                [pscustomobject]@{
                    Name = $proc.Name
                    PID = $proc.Id
                    Instances = $proc.Instances
                    Path = $proc.Path
                    StartTime = $proc.StartTime
                }
            }
        }
    )
    $script:ProcessGrid.ItemsSource = $null
    $script:ProcessGrid.ItemsSource = $rows

    # Unknown start times cannot prove that the selected process is still the
    # same instance, so fail closed and leave the selection cleared.
    if ($null -ne $selectedProcessId -and
        $selectedProcessPath -and
        $selectedProcessStartTime -ne [datetime]::MaxValue) {
        $selectedRow = $rows | Where-Object {
            Test-ProcessSelectionIdentity -ExpectedId $selectedProcessId -ExpectedPath $selectedProcessPath -ExpectedStartTime $selectedProcessStartTime -ActualId ([int]$_.PID) -ActualPath ([string]$_.Path) -ActualStartTime ([datetime]$_.StartTime)
        } | Select-Object -First 1
        if ($null -ne $selectedRow) {
            $script:ProcessGrid.SelectedItem = $selectedRow
        }
    }
    $emptyState = Get-Control 'ProcessesEmptyState'
    if ($rows.Count -eq 0) {
        if ($script:ProcessSnapshot.Count -eq 0) {
            $emptyState.Text = 'Aucun processus accessible pour le moment. Lancez une actualisation.'
        } else {
            $emptyState.Text = 'Aucun processus ne correspond à cette recherche.'
        }
        $emptyState.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $emptyState.Visibility = [System.Windows.Visibility]::Collapsed
    }
    Update-SelectionActions
}

function Invoke-GuardScan {
    param([switch]$Manual)

    # A queued dispatcher action must not start a new worker after shutdown begins.
    if (-not (Test-ScanAdmission -ExitRequested ([bool]$script:ExitRequested))) { return $false }

    if ($script:Busy) {
        if ($Manual) { Add-Log 'Une analyse est déjà en cours ; la nouvelle demande a été ignorée.' 'WARN' }
        return $false
    }
    if ($script:MonitoringPaused -and -not $Manual) { return $false }

    $script:ScanMonitoringStateVersion = [int]$script:MonitoringStateVersion
    $script:Busy = $true
    $script:ManualScanPending = [bool]$Manual
    $runspace = $null
    $powerShell = $null
    try {
        # The worker returns immutable metadata only. Process handles stay inside
        # the worker and are disposed there, before the result reaches the UI.
        $runspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $runspace.Open()
        $powerShell = [System.Management.Automation.PowerShell]::Create()
        $powerShell.Runspace = $runspace

        $inventoryWorker = {
            param([int]$ExcludedProcessId,[string]$ExcludedApplicationImagePath)

            $inventory = New-Object 'System.Collections.Generic.List[object]'
            $processes = [System.Diagnostics.Process]::GetProcesses()
            foreach ($process in $processes) {
                try {
                    if ($process.Id -eq $ExcludedProcessId) { continue }

                    $path = $process.MainModule.FileName
                    if ([string]::IsNullOrWhiteSpace($path)) { continue }
                    $path = [IO.Path]::GetFullPath($path)
                    if ($ExcludedApplicationImagePath -and
                        [string]::Equals($path,$ExcludedApplicationImagePath,[StringComparison]::OrdinalIgnoreCase)) { continue }

                    try { $startTime = $process.StartTime }
                    catch { $startTime = [datetime]::MaxValue }

                    $inventory.Add([pscustomobject]@{
                        Id = [int]$process.Id
                        Name = [string]$process.ProcessName
                        Path = $path
                        StartTime = $startTime
                    })
                } catch {
                    # Access denied and processes that exit during enumeration
                    # are expected conditions; they are not grounds for action.
                } finally {
                    try { $process.Dispose() } catch { }
                }
            }

            foreach ($item in $inventory) { Write-Output $item }
        }

        $null = $powerShell.AddScript($inventoryWorker.ToString())
        $null = $powerShell.AddArgument([int]$PID)
        $null = $powerShell.AddArgument([string]$script:ProtectedApplicationImagePath)
        $script:ScanRunspace = $runspace
        $script:ScanPowerShell = $powerShell
        $script:ScanAsyncResult = $powerShell.BeginInvoke()
        (Get-Control 'FooterStatus').Text = 'Inventaire des processus en cours…'
        (Get-Control 'ScanProgress').Visibility = [System.Windows.Visibility]::Visible

        if ($Manual) { Add-Log 'Analyse manuelle démarrée en arrière-plan.' }
        return $true
    } catch {
        if ($null -ne $powerShell) { try { $powerShell.Dispose() } catch { } }
        if ($null -ne $runspace) {
            try { $runspace.Close(); $runspace.Dispose() } catch { }
        }
        $script:ScanPowerShell = $null
        $script:ScanRunspace = $null
        $script:ScanAsyncResult = $null
        $script:ManualScanPending = $false
        $script:Busy = $false
        (Get-Control 'ScanProgress').Visibility = [System.Windows.Visibility]::Collapsed
        throw
    }
}

function Complete-GuardScan {
    if ($null -eq $script:ScanAsyncResult -or -not $script:ScanAsyncResult.IsCompleted) { return }

    try {
        $processes = @($script:ScanPowerShell.EndInvoke($script:ScanAsyncResult))
        if ($script:ScanPowerShell.Streams.Error.Count -gt 0) {
            $workerError = [string]$script:ScanPowerShell.Streams.Error[0]
            throw "Échec de l'inventaire des processus : $workerError"
        }
        if (-not (Test-ScanResultValidity -ManualScan ([bool]$script:ManualScanPending) -MonitoringPaused ([bool]$script:MonitoringPaused) -ScanStateVersion ([int]$script:ScanMonitoringStateVersion) -CurrentStateVersion ([int]$script:MonitoringStateVersion))) {
            Add-Log 'Résultat d’analyse automatique ignoré : la surveillance a changé d’état pendant l’inventaire.' 'INFO'
            return
        }

        $groups = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
        foreach ($item in $processes) {
            if ($null -eq $item -or [string]::IsNullOrWhiteSpace([string]$item.Path)) { continue }
            $path = [string]$item.Path
            if (-not $groups.ContainsKey($path)) {
                $groups.Add($path,(New-Object 'System.Collections.Generic.List[object]'))
            }
            $groups[$path].Add($item)
        }

        $detectedIds = New-Object 'System.Collections.Generic.HashSet[int]'
        $handledIds = New-Object 'System.Collections.Generic.HashSet[int]'
        foreach ($path in $groups.Keys) {
            $items = @($groups[$path].ToArray())
            $globalPathExcluded = Test-GlobalPathExcluded -Path $path

            if ($script:GlobalEnabled -and -not $globalPathExcluded -and $items.Count -gt 1) {
                $keeper = Select-Keeper -Processes $items -KeeperTable $script:GlobalKeepers -Key $path
                $keeperHandle = [IntPtr]::Zero
                $keeperVerificationFailed = $false
                if ($script:EnforcementEnabled) {
                    $keeperHandle = Get-VerifiedKeeperHandle -Keeper $keeper -ExpectedPath $path
                    if ($keeperHandle -eq [IntPtr]::Zero) {
                        $keeperVerificationFailed = $true
                        Add-Log ("Sécurité : aucune instance ne sera fermée pour {0} (GLOBAL) car le keeper n’est plus vérifiable." -f [IO.Path]::GetFileName($path)) 'WARN'
                    }
                }
                try {
                    foreach ($item in $items) {
                        if ($keeper -and $item.Id -ne $keeper.Id) {
                            [void]$detectedIds.Add([int]$item.Id)
                            if ($handledIds.Add([int]$item.Id) -and -not $keeperVerificationFailed) {
                                Stop-GuardDuplicate -Process $item -Path $path -Mode 'GLOBAL' -KeeperHandle $keeperHandle
                            }
                        }
                    }
                } finally {
                    if ($keeperHandle -ne [IntPtr]::Zero) {
                        [MultiInstanceGuard.NativeProcessSafety]::CloseProcessHandle($keeperHandle)
                    }
                }
            } elseif ($script:GlobalEnabled -and $items.Count -eq 1) {
                $null = Select-Keeper -Processes $items -KeeperTable $script:GlobalKeepers -Key $path
            }
        }

        # Per-executable rules remain active when global mode is disabled.
        # If both modes apply, share one keeper identity to avoid competing survivors.
        $ruleKeeperTable = $script:Keepers
        if ($script:GlobalEnabled) { $ruleKeeperTable = $script:GlobalKeepers }
        foreach ($rule in @($script:Rules | Where-Object { $_.Enabled })) {
            $path = [IO.Path]::GetFullPath($rule.Path)
            if (-not $groups.ContainsKey($path)) { [void]$script:Keepers.Remove($path); continue }
            $items = @($groups[$path].ToArray())
            if ($items.Count -lt 2) {
                if ($items.Count -eq 1) {
                    $null = Select-Keeper -Processes $items -KeeperTable $ruleKeeperTable -Key $path
                }
                continue
            }
            $keeper = Select-Keeper -Processes $items -KeeperTable $ruleKeeperTable -Key $path
            $keeperHandle = [IntPtr]::Zero
            $keeperVerificationFailed = $false
            if ($script:EnforcementEnabled) {
                $keeperHandle = Get-VerifiedKeeperHandle -Keeper $keeper -ExpectedPath $path
                if ($keeperHandle -eq [IntPtr]::Zero) {
                    $keeperVerificationFailed = $true
                    Add-Log ("Sécurité : aucune instance ne sera fermée pour {0} (RÈGLE) car le keeper n’est plus vérifiable." -f [IO.Path]::GetFileName($path)) 'WARN'
                }
            }
            try {
                foreach ($item in $items) {
                    if ($keeper -and $item.Id -ne $keeper.Id) {
                        [void]$detectedIds.Add([int]$item.Id)
                        if ($handledIds.Add([int]$item.Id) -and -not $keeperVerificationFailed) {
                            Stop-GuardDuplicate -Process $item -Path $path -Mode 'RÈGLE' -KeeperHandle $keeperHandle
                        }
                    }
                }
            } finally {
                if ($keeperHandle -ne [IntPtr]::Zero) {
                    [MultiInstanceGuard.NativeProcessSafety]::CloseProcessHandle($keeperHandle)
                }
            }
        }

        # Drop stale keeper entries so a relaunched program can establish a new keeper.
        foreach ($key in @($script:GlobalKeepers.Keys)) { if (-not $groups.ContainsKey($key)) { $script:GlobalKeepers.Remove($key) } }
        foreach ($key in @($script:Keepers.Keys)) { if (-not $groups.ContainsKey($key)) { $script:Keepers.Remove($key) } }

        $script:DetectedDuplicates = $detectedIds.Count
        $snapshotRows = @(
            foreach ($path in $groups.Keys) {
                $items = @($groups[$path].ToArray())
                foreach ($item in $items) {
                    [pscustomobject]@{
                        Name = $item.Name
                        Id = $item.Id
                        Instances = $items.Count
                        Path = $path
                        StartTime = $item.StartTime
                    }
                }
            }
        ) | Sort-Object Name,Id
        $script:ProcessSnapshot = $snapshotRows
        Refresh-ProcessGrid
        $script:ScanCount++
        $script:LastScan = Get-Date
        Refresh-Dashboard
        if ($null -ne $script:LastScanText) { $script:LastScanText.Text = 'Dernière analyse : ' + $script:LastScan.ToString('HH:mm:ss') }
        (Get-Control 'FooterStatus').Text = 'Analyse terminée : ' + $script:LastScan.ToString('HH:mm:ss')
        if ($script:ManualScanPending) { Add-Log 'Analyse manuelle terminée.' 'SUCCESS' }
    } catch {
        Add-Log ("Erreur de surveillance : {0}" -f $_.Exception.Message) 'ERROR'
    } finally {
        if ($null -ne $script:ScanPowerShell) { try { $script:ScanPowerShell.Dispose() } catch { } }
        if ($null -ne $script:ScanRunspace) {
            try { $script:ScanRunspace.Close(); $script:ScanRunspace.Dispose() } catch { }
        }
        $script:ScanPowerShell = $null
        $script:ScanRunspace = $null
        $script:ScanAsyncResult = $null
        $script:ManualScanPending = $false
        $script:Busy = $false
        (Get-Control 'ScanProgress').Visibility = [System.Windows.Visibility]::Collapsed
    }
}

function Stop-GuardScan {
    if ($null -eq $script:ScanPowerShell) {
        $script:ScanAsyncResult = $null
        $script:ScanRunspace = $null
        $script:Busy = $false
        $script:ManualScanPending = $false
        return
    }

    $powerShellToStop = $script:ScanPowerShell
    $asyncResult = $script:ScanAsyncResult
    if ($null -ne $asyncResult -and -not $asyncResult.IsCompleted) {
        try {
            # Stop the background pipeline asynchronously so application shutdown
            # never waits on a slow or inaccessible process.
            [MultiInstanceGuard.ScanStopCallback]::BeginStopPipeline($powerShellToStop)
            $script:ScanPowerShell = $null
            $script:ScanRunspace = $null
            $script:ScanAsyncResult = $null
            $script:Busy = $false
            $script:ManualScanPending = $false
            return
        } catch {
            # Fall through to best-effort cleanup if asynchronous stopping is unavailable.
        }
    } elseif ($null -ne $asyncResult) {
        try { $null = $powerShellToStop.EndInvoke($asyncResult) } catch { }
    }

    try { $powerShellToStop.Dispose() } catch { }
    if ($null -ne $script:ScanRunspace) {
        try { $script:ScanRunspace.Close(); $script:ScanRunspace.Dispose() } catch { }
    }
    $script:ScanPowerShell = $null
    $script:ScanRunspace = $null
    $script:ScanAsyncResult = $null
    $script:Busy = $false
    $script:ManualScanPending = $false
}

function Queue-UiAction {
    param([Parameter(Mandatory=$true)][scriptblock]$Action)

    # NotifyIcon events originate in the WinForms native window. Queue their
    # work on the WPF dispatcher so the shell callback always returns quickly.
    if ($null -eq $script:Window) { return }
    try {
        $dispatcher = $script:Window.Dispatcher
        if ($dispatcher.HasShutdownStarted -or $dispatcher.HasShutdownFinished) { return }
        $callback = New-QueuedUiCallback -Action $Action
        $null = $dispatcher.BeginInvoke($callback, [System.Windows.Threading.DispatcherPriority]::Normal)
    } catch {
        # During shutdown the shell can still deliver a final tray message.
        # Ignore it rather than wedging the notification-area callback.
    }
}

function Show-MainWindow {
    if ($null -eq $script:Window) { return }
    if (-not $script:Window.IsVisible) { $script:Window.Show() }
    $script:Window.ShowInTaskbar = $true
    $script:Window.WindowState = [System.Windows.WindowState]::Normal
    $script:Window.Activate() | Out-Null
}

function Exit-Guard {
    $script:ExitRequested = $true
    if ($null -ne $script:TraySingleClickTimer) { $script:TraySingleClickTimer.Stop() }
    if ($null -ne $script:Timer) { $script:Timer.Stop() }
    if ($null -ne $script:ScanPollTimer) { $script:ScanPollTimer.Stop() }
    Stop-GuardScan
    if ($null -ne $script:NotifyIcon) {
        try {
            $script:NotifyIcon.Visible = $false
            $script:NotifyIcon.ContextMenuStrip = $null
            $script:NotifyIcon.Dispose()
        } catch { }
        $script:NotifyIcon = $null
    }
    if ($null -ne $script:TrayMenu) {
        try { $script:TrayMenu.Dispose() } catch { }
        $script:TrayMenu = $null
    }
    if ($null -ne $script:Window) {
        try { $script:Window.Close() }
        catch {
            try {
                $script:Window.Dispatcher.BeginInvokeShutdown([System.Windows.Threading.DispatcherPriority]::Background)
            } catch { }
        }
    }
}

function Export-ActivityLog {
    $dialog = New-Object System.Windows.Forms.SaveFileDialog
    $dialog.Title = 'Exporter le journal de MultiInstance Guard'
    $dialog.Filter = 'Fichier texte (*.txt)|*.txt|Fichier CSV (*.csv)|*.csv'
    $dialog.FileName = 'MultiInstanceGuard-journal.txt'
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    try {
        if ([IO.Path]::GetExtension($dialog.FileName).ToLowerInvariant() -eq '.csv') {
            $script:LogEntries | Select-Object @{N='Date';E={$_.Time.ToString('s')}},Level,Message |
                Export-Csv -LiteralPath $dialog.FileName -NoTypeInformation -Encoding UTF8
        } else {
            $lines = @($script:LogEntries | ForEach-Object { '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f $_.Time,$_.Level,$_.Message })
            [IO.File]::WriteAllLines($dialog.FileName,$lines,([System.Text.UTF8Encoding]::new($true)))
        }
        Add-Log "Journal exporté : $($dialog.FileName)" 'SUCCESS'
    } catch {
        [System.Windows.MessageBox]::Show($_.Exception.Message,'Export impossible',[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error) | Out-Null
    }
}

function Add-ExecutableRule {
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = 'Sélectionner un ou plusieurs programmes à protéger'
    $dialog.Filter = 'Applications Windows (*.exe)|*.exe|Tous les fichiers (*.*)|*.*'
    $dialog.Multiselect = $true
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    foreach ($file in $dialog.FileNames) {
        try {
            $path = [IO.Path]::GetFullPath($file)
            $exists = @($script:Rules | Where-Object { [string]::Equals($_.Path,$path,[StringComparison]::OrdinalIgnoreCase) }).Count -gt 0
            if (-not $exists) {
                $script:Rules.Add([pscustomobject]@{Path=$path;Enabled=$true})
                Add-Log "Règle ajoutée : $([IO.Path]::GetFileName($path))" 'SUCCESS'
            }
        } catch { Add-Log "Chemin ignoré : $file" 'WARN' }
    }
    Refresh-RuleList
    Refresh-Dashboard
    Save-Configuration
}

function Add-ExecutableExclusion {
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = 'Sélectionner des exécutables à exclure du mode global'
    $dialog.Filter = 'Applications Windows (*.exe)|*.exe|Tous les fichiers (*.*)|*.*'
    $dialog.Multiselect = $true
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    foreach ($file in $dialog.FileNames) {
        try {
            $path = [IO.Path]::GetFullPath($file)
            if (-not (Test-PathInList $script:ExcludedPaths $path)) {
                $script:ExcludedPaths.Add($path)
                Add-Log "Exclusion ajoutée : $([IO.Path]::GetFileName($path))" 'SUCCESS'
            }
        } catch { }
    }
    Refresh-ExclusionList
    Save-Configuration
}

# Load config before building the interface.
Ensure-DataDirectory
Load-Configuration
Load-ActivityHistory
try {
    $script:StartWithWindows = [bool](Test-StartupTaskExists)
} catch {
    # Preserve the last saved value when Task Scheduler cannot be inspected.
    Add-Log ("Impossible de vérifier l'état de la tâche de démarrage : {0}. La dernière valeur enregistrée est conservée." -f $_.Exception.Message) 'WARN'
}
if ($script:Options.StartPaused) { Set-MonitoringPaused -Paused $true }

# ------------------------------ WPF interface ------------------------------
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="MultiInstance Guard" Height="820" Width="1320" MinHeight="650" MinWidth="980"
        WindowStartupLocation="CenterScreen" Background="#0A1020" Foreground="#E7EDF7"
        FontFamily="Segoe UI" ResizeMode="CanResize" UseLayoutRounding="True">
  <Window.Resources>
    <SolidColorBrush x:Key="Surface" Color="#111B2D"/>
    <SolidColorBrush x:Key="SurfaceAlt" Color="#17243A"/>
    <SolidColorBrush x:Key="Stroke" Color="#283A55"/>
    <SolidColorBrush x:Key="Muted" Color="#91A2BA"/>
    <SolidColorBrush x:Key="Accent" Color="#4D8DFF"/>
    <SolidColorBrush x:Key="Focus" Color="#A9CBFF"/>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#F7FAFF"/><Setter Property="Background" Value="#22334F"/>
      <Setter Property="BorderBrush" Value="#344B6C"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="15,9"/><Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="MinHeight" Value="36"/>
      <Setter Property="FontSize" Value="12.5"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="{TemplateBinding Padding}">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="Background" Value="#30496C"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True">
            <Setter TargetName="Bd" Property="BorderBrush" Value="{StaticResource Focus}"/>
            <Setter TargetName="Bd" Property="BorderThickness" Value="2"/>
          </Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.78"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Foreground" Value="#EDF3FC"/><Setter Property="Background" Value="#0D1728"/>
      <Setter Property="BorderBrush" Value="#30435F"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="10,7"/><Setter Property="MinHeight" Value="34"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="FontSize" Value="12"/>
      <Setter Property="CaretBrush" Value="#FFFFFF"/>
      <Style.Triggers>
        <Trigger Property="IsKeyboardFocused" Value="True">
          <Setter Property="BorderBrush" Value="#80ADFF"/>
          <Setter Property="BorderThickness" Value="1.5"/>
        </Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.55"/></Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#DCE6F4"/><Setter Property="FontSize" Value="12.5"/>
      <Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,5,12,5"/>
      <Style.Triggers>
        <Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="DataGrid">
      <Setter Property="Background" Value="#101A2B"/><Setter Property="Foreground" Value="#E5EDF8"/>
      <Setter Property="BorderBrush" Value="#283A55"/><Setter Property="RowBackground" Value="#111C2E"/>
      <Setter Property="AlternatingRowBackground" Value="#152239"/><Setter Property="GridLinesVisibility" Value="Horizontal"/>
      <Setter Property="HorizontalGridLinesBrush" Value="#26364E"/><Setter Property="VerticalGridLinesBrush" Value="#26364E"/>
      <Setter Property="HeadersVisibility" Value="Column"/><Setter Property="CanUserAddRows" Value="False"/>
      <Setter Property="IsReadOnly" Value="True"/><Setter Property="AutoGenerateColumns" Value="False"/>
      <Setter Property="RowHeaderWidth" Value="0"/><Setter Property="FontSize" Value="12"/>
      <Setter Property="SelectionMode" Value="Single"/><Setter Property="SelectionUnit" Value="FullRow"/>
      <Setter Property="CanUserResizeRows" Value="False"/>
      <Setter Property="EnableRowVirtualization" Value="True"/>
      <Setter Property="EnableColumnVirtualization" Value="True"/>
      <Setter Property="VirtualizingPanel.IsVirtualizing" Value="True"/>
      <Setter Property="VirtualizingPanel.VirtualizationMode" Value="Recycling"/>
      <Setter Property="ScrollViewer.CanContentScroll" Value="True"/>
      <Setter Property="RowStyle">
        <Setter.Value>
          <Style TargetType="DataGridRow">
            <Setter Property="Foreground" Value="#E5EDF8"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Style.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#1B2F4A"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="#25436B"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
            </Style.Triggers>
          </Style>
        </Setter.Value>
      </Setter>
      <Setter Property="CellStyle">
        <Setter.Value>
          <Style TargetType="DataGridCell">
            <Setter Property="Padding" Value="8,6"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#E5EDF8"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Style.Triggers>
              <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="Transparent"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
              <Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter Property="BorderBrush" Value="{StaticResource Focus}"/><Setter Property="BorderThickness" Value="1"/></Trigger>
            </Style.Triggers>
          </Style>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Background" Value="#1B2A42"/><Setter Property="Foreground" Value="#9FB3CC"/>
      <Setter Property="BorderBrush" Value="#283A55"/><Setter Property="Padding" Value="10,10"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style TargetType="ListBox">
      <Setter Property="Background" Value="#0E192B"/><Setter Property="Foreground" Value="#DCE6F4"/>
      <Setter Property="BorderBrush" Value="#283A55"/><Setter Property="Padding" Value="7"/><Setter Property="FontSize" Value="11.5"/>
      <Setter Property="VirtualizingPanel.IsVirtualizing" Value="True"/>
      <Setter Property="VirtualizingPanel.VirtualizationMode" Value="Recycling"/>
      <Setter Property="ScrollViewer.CanContentScroll" Value="True"/>
      <Setter Property="ItemContainerStyle">
        <Setter.Value>
          <Style TargetType="ListBoxItem">
            <Setter Property="Padding" Value="8,7"/>
            <Setter Property="Margin" Value="0,1"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderBrush" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
            <Setter Property="Template">
              <Setter.Value>
                <ControlTemplate TargetType="ListBoxItem">
                  <Border x:Name="ItemBd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                    <ContentPresenter VerticalAlignment="Center"/>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ItemBd" Property="Background" Value="#1B2F4A"/></Trigger>
                    <Trigger Property="IsSelected" Value="True"><Setter TargetName="ItemBd" Property="Background" Value="#25436B"/><Setter TargetName="ItemBd" Property="BorderBrush" Value="#4D8DFF"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
                    <Trigger Property="IsKeyboardFocusWithin" Value="True"><Setter TargetName="ItemBd" Property="BorderBrush" Value="{StaticResource Focus}"/></Trigger>
                    <Trigger Property="IsEnabled" Value="False"><Setter TargetName="ItemBd" Property="Opacity" Value="0.45"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate>
              </Setter.Value>
            </Setter>
          </Style>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="#A9BAD1"/><Setter Property="Background" Value="Transparent"/>
      <Setter Property="Padding" Value="18,12"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TabItem">
        <Border x:Name="TabBd" Background="{TemplateBinding Background}" CornerRadius="8,8,0,0" Padding="{TemplateBinding Padding}" Margin="0,0,4,0">
          <ContentPresenter ContentSource="Header" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="TabBd" Property="Background" Value="#1A2C49"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="TabBd" Property="Background" Value="#17263D"/></Trigger>
          <Trigger Property="IsKeyboardFocusWithin" Value="True">
            <Setter TargetName="TabBd" Property="BorderBrush" Value="{StaticResource Focus}"/>
            <Setter TargetName="TabBd" Property="BorderThickness" Value="1"/>
          </Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <Grid Margin="20">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
    <!-- Application header -->
    <Grid Grid.Row="0" Margin="0,0,0,18">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <Border Width="52" Height="52" CornerRadius="15" Background="#1B3765" Margin="0,0,14,0">
          <TextBlock Text="&#xE72E;" FontFamily="Segoe MDL2 Assets" FontSize="25" Foreground="#80B0FF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="MultiInstance Guard" FontSize="24" FontWeight="Bold" Foreground="#F7FAFF"/>
          <TextBlock Text="Surveillance intelligente des instances Windows" FontSize="12" Foreground="#91A2BA" Margin="0,3,0,0"/>
        </StackPanel>
      </StackPanel>
      <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
        <Border Background="#13352F" BorderBrush="#245E4F" BorderThickness="1" CornerRadius="18" Padding="12,8" Margin="0,0,10,0">
          <StackPanel Orientation="Horizontal"><Ellipse Width="8" Height="8" Fill="#34D399" Margin="0,0,8,0"/><TextBlock Text="ADMINISTRATEUR" Foreground="#8BE6C5" FontSize="10" FontWeight="Bold"/></StackPanel>
        </Border>
        <Border Background="#18263C" BorderBrush="#2D405E" BorderThickness="1" CornerRadius="18" Padding="12,8">
          <TextBlock x:Name="VersionText" Text="VERSION 2.0.4" Foreground="#AFC2DC" FontSize="10" FontWeight="Bold"/>
        </Border>
      </StackPanel>
    </Grid>
    <!-- At-a-glance state and safety banner -->
    <Border Grid.Row="1" Background="#13233B" BorderBrush="#2B4A73" BorderThickness="1" CornerRadius="12" Padding="14" Margin="0,0,0,14">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <StackPanel>
          <TextBlock Text="ÉTAT DE LA SURVEILLANCE" Foreground="#80ADFF" FontSize="10" FontWeight="Bold"/>
          <TextBlock x:Name="StatusText" Text="Initialisation…" Foreground="#EEF4FD" FontSize="14" FontWeight="SemiBold" Margin="0,5,0,2"/>
          <TextBlock x:Name="LastScanText" Text="Aucune analyse effectuée" Foreground="#9FB3CC" FontSize="11"/>
        </StackPanel>
        <StackPanel Grid.Column="1" VerticalAlignment="Center" Orientation="Horizontal">
          <CheckBox x:Name="PauseCheck" Content="Mettre en pause" Margin="0,0,16,0"/>
          <CheckBox x:Name="GlobalCheck" Content="Mode global" FontWeight="SemiBold" Margin="0,0,16,0"/>
          <CheckBox x:Name="EnforceCheck" Content="Fermeture automatique" Foreground="#F6C779" FontWeight="SemiBold" Margin="0"/>
        </StackPanel>
      </Grid>
    </Border>
    <TabControl x:Name="MainTabs" Grid.Row="2" Background="Transparent" BorderBrush="#283A55" BorderThickness="1">
      <!-- DASHBOARD -->
      <TabItem Header="Vue dʼensemble">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel Margin="16">
            <TextBlock Text="Tableau de bord" FontSize="21" FontWeight="SemiBold" Foreground="#F4F7FC"/>
            <TextBlock Text="Un résumé clair de la protection et de lʼactivité de votre système." FontSize="12" Foreground="#91A2BA" Margin="0,4,0,17"/>
            <UniformGrid Columns="4" Margin="0,0,0,16">
              <Border Background="#14243B" BorderBrush="#2B4160" BorderThickness="1" CornerRadius="11" Padding="15" Margin="0,0,10,0">
                <StackPanel><TextBlock Text="RÈGLES ACTIVES" Foreground="#9EB4D0" FontSize="10" FontWeight="Bold"/><TextBlock x:Name="StatRules" Text="0" FontSize="28" FontWeight="Bold" Foreground="#83B3FF" Margin="0,7,0,0"/><TextBlock Text="Programmes surveillés" Foreground="#8296B0" FontSize="11"/></StackPanel>
              </Border>
              <Border Background="#14243B" BorderBrush="#2B4160" BorderThickness="1" CornerRadius="11" Padding="15" Margin="0,0,10,0">
                <StackPanel><TextBlock Text="PROCESSUS VISIBLES" Foreground="#9EB4D0" FontSize="10" FontWeight="Bold"/><TextBlock x:Name="StatProcesses" Text="0" FontSize="28" FontWeight="Bold" Foreground="#C6D7EF" Margin="0,7,0,0"/><TextBlock Text="Exécutables accessibles" Foreground="#8296B0" FontSize="11"/></StackPanel>
              </Border>
              <Border Background="#14243B" BorderBrush="#2B4160" BorderThickness="1" CornerRadius="11" Padding="15" Margin="0,0,10,0">
                <StackPanel><TextBlock Text="DOUBLONS DÉTECTÉS" Foreground="#9EB4D0" FontSize="10" FontWeight="Bold"/><TextBlock x:Name="StatDuplicates" Text="0" FontSize="28" FontWeight="Bold" Foreground="#F2C477" Margin="0,7,0,0"/><TextBlock Text="Lors de la dernière analyse" Foreground="#8296B0" FontSize="11"/></StackPanel>
              </Border>
              <Border Background="#14243B" BorderBrush="#2B4160" BorderThickness="1" CornerRadius="11" Padding="15">
                <StackPanel><TextBlock Text="ANALYSES" Foreground="#9EB4D0" FontSize="10" FontWeight="Bold"/><TextBlock x:Name="StatScans" Text="0" FontSize="28" FontWeight="Bold" Foreground="#7CE0BA" Margin="0,7,0,0"/><TextBlock Text="Depuis le démarrage" Foreground="#8296B0" FontSize="11"/></StackPanel>
              </Border>
            </UniformGrid>
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="1.1*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="0.9*"/></Grid.ColumnDefinitions>
              <Border Grid.Column="0" Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="17">
                <StackPanel>
                  <TextBlock Text="Protection" FontSize="16" FontWeight="SemiBold"/>
                  <TextBlock Text="Les règles individuelles fonctionnent même lorsque le mode global est désactivé." FontSize="11" Foreground="{StaticResource Muted}" TextWrapping="Wrap" Margin="0,4,0,12"/>
                  <WrapPanel>
                    <Button x:Name="ScanNowButton" Content="Analyser maintenant" Background="#2864D7" BorderBrush="#2864D7"/>
                    <Button x:Name="PauseResumeButton" Content="Mettre en pause"/>
                    <Button x:Name="OpenProtectionButton" Content="Gérer les règles"/>
                  </WrapPanel>
                  <Border Background="#1B2A40" CornerRadius="8" Padding="12" Margin="0,13,0,0">
                    <StackPanel>
                      <TextBlock Text="MODE APERÇU PAR DÉFAUT" Foreground="#F2C477" FontSize="10" FontWeight="Bold"/>
                      <TextBlock Text="Les doublons sont signalés sans être fermés. Activez explicitement la fermeture automatique après avoir vérifié vos règles et exclusions." Foreground="#B7C6D9" FontSize="11" TextWrapping="Wrap" Margin="0,5,0,0"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </Border>
              <Border Grid.Column="2" Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="17">
                <StackPanel>
                  <TextBlock Text="Accès rapide" FontSize="16" FontWeight="SemiBold" Margin="0,0,0,10"/>
                  <Button x:Name="AddRuleQuickButton" Content="+ Ajouter un programme à protéger" HorizontalContentAlignment="Left" Margin="0,0,0,8"/>
                  <Button x:Name="ExportLogQuickButton" Content="Exporter le journal dʼactivité" HorizontalContentAlignment="Left" Margin="0,0,0,8"/>
                  <Button x:Name="OpenDataFolderButton" Content="Ouvrir le dossier de lʼapplication" HorizontalContentAlignment="Left" Margin="0"/>
                  <TextBlock Text="Données locales : configuration, sauvegarde et journal sont stockés dans AppData." Foreground="#8397B1" FontSize="10.5" TextWrapping="Wrap" Margin="0,13,0,0"/>
                </StackPanel>
              </Border>
            </Grid>
            <Border Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="17" Margin="0,14,0,0">
              <StackPanel>
                <DockPanel><TextBlock Text="À savoir" FontSize="15" FontWeight="SemiBold"/><TextBlock DockPanel.Dock="Right" Text="SÉCURITÉ" Foreground="#8DA8CA" FontSize="10" FontWeight="Bold"/></DockPanel>
                <TextBlock Text="Le mode global ignore par défaut les dossiers Windows, WindowsApps et une liste dʼapplications multi-processus courantes. Cette protection réduit le risque, mais ne peut pas garantir quʼun doublon soit inutile. Commencez en mode aperçu et ajoutez des exclusions si nécessaire." Foreground="#AFC0D6" FontSize="11.5" TextWrapping="Wrap" Margin="0,7,0,0"/>
              </StackPanel>
            </Border>
          </StackPanel>
        </ScrollViewer>
      </TabItem>
      <!-- PROTECTION -->
      <TabItem Header="Protection et processus">
        <Grid Margin="14">
          <Grid.RowDefinitions><RowDefinition Height="1.15*"/><RowDefinition Height="14"/><RowDefinition Height="1.2*"/></Grid.RowDefinitions>
          <Grid Grid.Row="0">
            <Grid.ColumnDefinitions><ColumnDefinition Width="1.15*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="0.85*"/></Grid.ColumnDefinitions>
            <Border Grid.Column="0" Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="14">
              <Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                <StackPanel><TextBlock Text="Programmes protégés" FontSize="16" FontWeight="SemiBold"/><TextBlock Text="Une règle par chemin exact de fichier EXE." Foreground="{StaticResource Muted}" FontSize="11" Margin="0,3,0,0"/></StackPanel>
                <TextBox x:Name="RuleSearch" Grid.Row="1" Margin="0,10,0,9" ToolTip="Rechercher un programme ou un chemin" AutomationProperties.Name="Recherche dans les programmes protégés"/>
                <DataGrid x:Name="RulesGrid" Grid.Row="2" AlternationCount="2" AutomationProperties.Name="Liste des règles de protection">
                  <DataGrid.Columns><DataGridTextColumn Header="ÉTAT" Binding="{Binding State}" Width="75"/><DataGridTextColumn Header="PROGRAMME" Binding="{Binding Program}" Width="160"/><DataGridTextColumn Header="CHEMIN" Binding="{Binding Path}" Width="*"/></DataGrid.Columns>
                </DataGrid>
                <TextBlock x:Name="RulesEmptyState" Grid.Row="2" Text="Aucune règle configurée." Foreground="{StaticResource Muted}" FontSize="12" TextAlignment="Center" TextWrapping="Wrap" HorizontalAlignment="Center" VerticalAlignment="Center" MaxWidth="320" Margin="20" Visibility="Collapsed" IsHitTestVisible="False" Focusable="False"/>
                <WrapPanel Grid.Row="3" Margin="0,10,0,0">
                  <Button x:Name="AddRuleButton" Content="+ Ajouter EXE" Background="#2864D7" BorderBrush="#2864D7"/>
                  <Button x:Name="ToggleRuleButton" Content="Activer / désactiver" IsEnabled="False" ToolTip="Sélectionnez une règle pour modifier son état."/>
                  <Button x:Name="RemoveRuleButton" Content="Supprimer" Background="#512B3B" BorderBrush="#71354A" IsEnabled="False" ToolTip="Sélectionnez une règle à supprimer."/>
                </WrapPanel>
              </Grid>
            </Border>
            <Border Grid.Column="2" Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="14">
              <Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                <StackPanel><TextBlock Text="Exclusions du mode global" FontSize="16" FontWeight="SemiBold"/><TextBlock Text="Ces chemins ne seront pas traités par le mode global." Foreground="{StaticResource Muted}" FontSize="11" TextWrapping="Wrap" Margin="0,3,0,10"/></StackPanel>
                <ListBox x:Name="ExcludeList" Grid.Row="1" AutomationProperties.Name="Liste des exclusions du mode global"/>
                <TextBlock x:Name="ExclusionsEmptyState" Grid.Row="1" Text="Aucune exclusion personnalisée." Foreground="{StaticResource Muted}" FontSize="12" TextAlignment="Center" TextWrapping="Wrap" HorizontalAlignment="Center" VerticalAlignment="Center" MaxWidth="260" Margin="18" Visibility="Collapsed" IsHitTestVisible="False" Focusable="False"/>
                <WrapPanel Grid.Row="2" Margin="0,10,0,0"><Button x:Name="AddExcludeButton" Content="+ Ajouter EXE" Background="#2864D7" BorderBrush="#2864D7"/><Button x:Name="RemoveExcludeButton" Content="Retirer" Background="#512B3B" BorderBrush="#71354A" IsEnabled="False" ToolTip="Sélectionnez une exclusion à retirer."/></WrapPanel>
              </Grid>
            </Border>
          </Grid>
          <Border Grid.Row="2" Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="14">
            <Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <DockPanel><StackPanel><TextBlock Text="Explorateur de processus" FontSize="16" FontWeight="SemiBold"/><TextBlock Text="Ajoutez directement un exécutable actuellement lancé à vos règles." Foreground="{StaticResource Muted}" FontSize="11" Margin="0,3,0,0"/></StackPanel><Button x:Name="RefreshProcessesButton" DockPanel.Dock="Right" Content="Actualiser" Margin="10,0,0,0"/></DockPanel>
              <TextBox x:Name="ProcessSearch" Grid.Row="1" Margin="0,9,0,9" ToolTip="Filtrer par nom, PID ou chemin" AutomationProperties.Name="Recherche dans les processus"/>
              <DataGrid x:Name="ProcessGrid" Grid.Row="2" AlternationCount="2" AutomationProperties.Name="Liste des processus en cours">
                <DataGrid.Columns><DataGridTextColumn Header="PROCESSUS" Binding="{Binding Name}" Width="150"/><DataGridTextColumn Header="PID" Binding="{Binding PID}" Width="75"/><DataGridTextColumn Header="INSTANCES" Binding="{Binding Instances}" Width="85"/><DataGridTextColumn Header="CHEMIN EXÉCUTABLE" Binding="{Binding Path}" Width="*"/></DataGrid.Columns>
              </DataGrid>
              <TextBlock x:Name="ProcessesEmptyState" Grid.Row="2" Text="Aucun processus accessible." Foreground="{StaticResource Muted}" FontSize="12" TextAlignment="Center" TextWrapping="Wrap" HorizontalAlignment="Center" VerticalAlignment="Center" MaxWidth="360" Margin="20" Visibility="Collapsed" IsHitTestVisible="False" Focusable="False"/>
              <WrapPanel Grid.Row="3" Margin="0,9,0,0"><Button x:Name="ProtectSelectedProcessButton" Content="Protéger le processus sélectionné" Background="#2864D7" BorderBrush="#2864D7" IsEnabled="False" ToolTip="Sélectionnez un processus non protégé dans le tableau."/><Button x:Name="OpenSelectedProcessButton" Content="Ouvrir lʼemplacement" IsEnabled="False" ToolTip="Sélectionnez un processus dans le tableau."/><Button x:Name="CopySelectedProcessButton" Content="Copier le chemin" IsEnabled="False" ToolTip="Sélectionnez un processus dans le tableau."/></WrapPanel>
            </Grid>
          </Border>
        </Grid>
      </TabItem>
      <!-- ACTIVITY -->
      <TabItem Header="Journal dʼactivité">
        <Grid Margin="14"><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <DockPanel Margin="0,0,0,10"><StackPanel><TextBlock Text="Historique des événements" FontSize="18" FontWeight="SemiBold"/><TextBlock Text="Détections, actions, erreurs et changements de configuration." Foreground="{StaticResource Muted}" FontSize="11" Margin="0,3,0,0"/></StackPanel><TextBox x:Name="ActivitySearch" Width="260" Height="34" DockPanel.Dock="Right" VerticalContentAlignment="Center" Margin="10,0,0,0" ToolTip="Filtrer le journal" AutomationProperties.Name="Recherche dans le journal d’activité"/></DockPanel>
          <ListBox x:Name="LogBox" Grid.Row="1" FontFamily="Consolas" FontSize="11.5" AutomationProperties.Name="Journal d’activité"/>
          <TextBlock x:Name="ActivityEmptyState" Grid.Row="1" Text="Aucun événement pour le moment." Foreground="{StaticResource Muted}" FontSize="12" TextAlignment="Center" TextWrapping="Wrap" HorizontalAlignment="Center" VerticalAlignment="Center" MaxWidth="420" Margin="20" Visibility="Collapsed" IsHitTestVisible="False" Focusable="False"/>
          <DockPanel Grid.Row="2" Margin="0,10,0,0"><CheckBox x:Name="AutoScrollCheck" Content="Défilement automatique" IsChecked="True" DockPanel.Dock="Left"/><WrapPanel HorizontalAlignment="Right"><Button x:Name="ExportLogButton" Content="Exporter le journal" Background="#2864D7" BorderBrush="#2864D7"/><Button x:Name="ClearLogButton" Content="Effacer lʼaffichage"/></WrapPanel></DockPanel>
        </Grid>
      </TabItem>
      <!-- SETTINGS -->
      <TabItem Header="Paramètres">
        <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel Margin="17">
          <TextBlock Text="Paramètres de lʼapplication" FontSize="21" FontWeight="SemiBold"/>
          <TextBlock Text="Personnalisez la surveillance, la sécurité et le comportement de la fenêtre." Foreground="{StaticResource Muted}" FontSize="11.5" Margin="0,4,0,16"/>
          <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Border Grid.Column="0" Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="16">
              <StackPanel><TextBlock Text="Démarrage et confort" FontSize="15" FontWeight="SemiBold" Margin="0,0,0,8"/>
                <CheckBox x:Name="StartupCheck" Content="Démarrer avec Windows"/>
                <CheckBox x:Name="TrayCheck" Content="Réduire dans la zone de notification"/>
                <CheckBox x:Name="RestoreOnTrayClickCheck" Content="Restaurer au clic gauche sur lʼicône"/>
                <CheckBox x:Name="RestoreOnTrayDoubleClickCheck" Content="Restaurer au double-clic sur lʼicône"/>
                <CheckBox x:Name="NotificationsCheck" Content="Activer les notifications"/>
                <CheckBox x:Name="SoundCheck" Content="Activer les sons"/>
                <CheckBox x:Name="NotifyDetectionCheck" Content="Notifier à la détection dʼun doublon"/>
                <CheckBox x:Name="NotifyClosureCheck" Content="Notifier après une fermeture"/>
                <CheckBox x:Name="SoundDetectionCheck" Content="Son à la détection"/>
                <CheckBox x:Name="SoundClosureCheck" Content="Son après fermeture"/>
                <CheckBox x:Name="DeduplicateNotificationsCheck" Content="Limiter les notifications répétées"/>
                <CheckBox x:Name="AutoScrollSettingsCheck" Content="Défilement automatique du journal"/>
                <CheckBox x:Name="RememberWindowCheck" Content="Mémoriser la taille et la position"/>
                <CheckBox x:Name="ShowTrayHintCheck" Content="Afficher une info-bulle lors de la réduction"/>
              </StackPanel>
            </Border>
            <Border Grid.Column="2" Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="16">
              <StackPanel><TextBlock Text="Sécurité et exclusions" FontSize="15" FontWeight="SemiBold" Margin="0,0,0,8"/>
                <CheckBox x:Name="ProtectCriticalCheck" Content="Protection obligatoire des processus Windows critiques" IsChecked="True" IsEnabled="False" ToolTip="Cette protection est permanente ; les processus critiques et les exécutables situés sous le dossier Windows ne seront jamais fermés."/>
                <CheckBox x:Name="ExcludeWindowsCheck" Content="Exclure le dossier Windows du mode global"/>
                <CheckBox x:Name="ExcludeAppsCheck" Content="Exclure les applications WindowsApps"/>
                <CheckBox x:Name="BuiltInExclusionsCheck" Content="Utiliser les exclusions intégrées (navigateurs, jeux, etc.)"/>
                <CheckBox x:Name="KeepOldestCheck" Content="Conserver lʼinstance la plus ancienne"/>
                <CheckBox x:Name="ConfirmGlobalCheck" Content="Confirmer lʼactivation du mode global"/>
                <CheckBox x:Name="ConfirmEnforceCheck" Content="Confirmer lʼactivation de la fermeture automatique"/>
                <CheckBox x:Name="LogToFileCheck" Content="Enregistrer aussi le journal dans un fichier"/>
              </StackPanel>
            </Border>
          </Grid>
          <Border Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="16" Margin="0,14,0,0">
            <StackPanel><TextBlock Text="Fréquence et maintenance" FontSize="15" FontWeight="SemiBold" Margin="0,0,0,10"/>
              <WrapPanel VerticalAlignment="Center"><TextBlock Text="Intervalle dʼanalyse (2 à 30 secondes)" VerticalAlignment="Center" Margin="0,0,12,0"/><TextBox x:Name="IntervalBox" Width="70"/><TextBlock Text="Délai anti-notification (5 à 600 secondes)" VerticalAlignment="Center" Margin="22,0,12,0"/><TextBox x:Name="CooldownBox" Width="70"/><TextBlock Text="Lignes conservées (50 à 5000)" VerticalAlignment="Center" Margin="22,0,12,0"/><TextBox x:Name="MaxLogBox" Width="75"/></WrapPanel>
              <WrapPanel Margin="0,14,0,0"><Button x:Name="SaveSettingsButton" Content="Enregistrer les paramètres" Background="#2864D7" BorderBrush="#2864D7"/><Button x:Name="BackupConfigButton" Content="Sauvegarder la configuration"/><Button x:Name="RestoreConfigButton" Content="Restaurer une configuration"/><Button x:Name="OpenConfigFolderButton" Content="Ouvrir le dossier des données"/></WrapPanel>
            </StackPanel>
          </Border>
        </StackPanel></ScrollViewer>
      </TabItem>
    </TabControl>
    <DockPanel Grid.Row="3" Margin="2,12,2,0">
      <TextBlock Text="MultiInstance Guard  •  Surveillance locale uniquement" Foreground="#7589A5" FontSize="10.5" DockPanel.Dock="Left" VerticalAlignment="Center"/>
      <Button x:Name="ExitButton" Content="Quitter" DockPanel.Dock="Right" Background="#512B3B" BorderBrush="#71354A" Margin="8,0,0,0"/>
      <ProgressBar x:Name="ScanProgress" DockPanel.Dock="Right" Width="76" Height="4" IsIndeterminate="True" Visibility="Collapsed" VerticalAlignment="Center" Margin="0,0,12,0" AutomationProperties.Name="Inventaire des processus en cours"/>
      <TextBlock x:Name="FooterStatus" Text="Prêt" Foreground="#91A2BA" FontSize="10.5" VerticalAlignment="Center" HorizontalAlignment="Right" Margin="0,0,12,0"/>
    </DockPanel>
  </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$script:Window = [Windows.Markup.XamlReader]::Load($reader)

function Get-Control([string]$Name) { return $script:Window.FindName($Name) }

# Keep the visible version label tied to the single application version constant.
$versionText = Get-Control 'VersionText'
$versionText.Text = 'VERSION ' + $script:AppVersion

function Update-SelectionActions {
    $hasRuleSelection = ($null -ne $script:RulesGrid -and $null -ne $script:RulesGrid.SelectedItem)
    $hasExclusionSelection = ($null -ne $script:ExcludeList -and $null -ne $script:ExcludeList.SelectedItem)
    $hasProcessSelection = ($null -ne $script:ProcessGrid -and $null -ne $script:ProcessGrid.SelectedItem)

    $alreadyProtected = $false
    if ($hasProcessSelection) {
        $selectedPath = [string]$script:ProcessGrid.SelectedItem.Path
        foreach ($rule in $script:Rules) {
            if ([string]::Equals([string]$rule.Path,$selectedPath,[StringComparison]::OrdinalIgnoreCase)) {
                $alreadyProtected = $true
                break
            }
        }
    }

    (Get-Control 'ToggleRuleButton').IsEnabled = $hasRuleSelection
    (Get-Control 'RemoveRuleButton').IsEnabled = $hasRuleSelection
    (Get-Control 'RemoveExcludeButton').IsEnabled = $hasExclusionSelection

    $protectButton = Get-Control 'ProtectSelectedProcessButton'
    $protectButton.IsEnabled = ($hasProcessSelection -and -not $alreadyProtected)
    $protectButton.Content = if ($alreadyProtected) { 'Déjà dans les règles' } else { 'Protéger le processus sélectionné' }
    (Get-Control 'OpenSelectedProcessButton').IsEnabled = $hasProcessSelection
    (Get-Control 'CopySelectedProcessButton').IsEnabled = $hasProcessSelection
}

$script:StatusText = Get-Control 'StatusText'
$script:LastScanText = Get-Control 'LastScanText'
$script:RulesGrid = Get-Control 'RulesGrid'
$script:ExcludeList = Get-Control 'ExcludeList'
$script:ProcessGrid = Get-Control 'ProcessGrid'
$script:LogBox = Get-Control 'LogBox'
$script:ActivitySearch = Get-Control 'ActivitySearch'
$script:RuleSearch = Get-Control 'RuleSearch'
$script:ProcessSearch = Get-Control 'ProcessSearch'
$script:GlobalCheck = Get-Control 'GlobalCheck'
$script:EnforceCheck = Get-Control 'EnforceCheck'
$script:PauseCheck = Get-Control 'PauseCheck'
$script:StatRules = Get-Control 'StatRules'
$script:StatProcesses = Get-Control 'StatProcesses'
$script:StatDuplicates = Get-Control 'StatDuplicates'
$script:StatScans = Get-Control 'StatScans'
$script:RulesGrid.Add_SelectionChanged({ Update-SelectionActions })
$script:ExcludeList.Add_SelectionChanged({ Update-SelectionActions })
$script:ProcessGrid.Add_SelectionChanged({ Update-SelectionActions })
Update-SelectionActions
foreach ($entry in $script:LogEntries) {
    [void]$script:LogBox.Items.Add(('{0:HH:mm:ss}  [{1}]  {2}' -f $entry.Time,$entry.Level,$entry.Message))
}
Update-ActivityEmptyState
$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromSeconds($script:ScanIntervalSeconds)
$script:ScanPollTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ScanPollTimer.Interval = [TimeSpan]::FromMilliseconds(250)
$script:ScanPollTimer.Add_Tick({
    if ($script:ScanAsyncResult -and $script:ScanAsyncResult.IsCompleted) {
        Complete-GuardScan
    }
})

# Wait for the operating-system double-click interval before treating a left
# MouseClick as a single click. NotifyIcon reports the first click immediately;
# a subsequent DoubleClick must be allowed to cancel this pending restoration.
$script:TraySingleClickTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:TraySingleClickTimer.Interval = [TimeSpan]::FromMilliseconds([System.Windows.Forms.SystemInformation]::DoubleClickTime)
$script:TraySingleClickTimer.Add_Tick({
    $script:TraySingleClickTimer.Stop()
    if ($script:ExitRequested) { return }
    if (Test-TrayRestoreGesture -Gesture SingleClick -IsLeftButton $true -RestoreOnTrayClick ([bool]$script:Options.RestoreOnTrayClick) -RestoreOnTrayDoubleClick ([bool]$script:Options.RestoreOnTrayDoubleClick)) {
        Queue-UiAction { Show-MainWindow }
    }
})

# Populate all settings from the persisted configuration.
(Get-Control 'StartupCheck').IsChecked = $script:StartWithWindows
(Get-Control 'TrayCheck').IsChecked = $script:MinimizeToTray
(Get-Control 'RestoreOnTrayClickCheck').IsChecked = $script:Options.RestoreOnTrayClick
(Get-Control 'RestoreOnTrayDoubleClickCheck').IsChecked = $script:Options.RestoreOnTrayDoubleClick
(Get-Control 'NotificationsCheck').IsChecked = $script:NotificationsEnabled
(Get-Control 'SoundCheck').IsChecked = $script:SoundEnabled
(Get-Control 'NotifyDetectionCheck').IsChecked = $script:Options.NotifyOnDetection
(Get-Control 'NotifyClosureCheck').IsChecked = $script:Options.NotifyOnClosure
(Get-Control 'SoundDetectionCheck').IsChecked = $script:Options.SoundOnDetection
(Get-Control 'SoundClosureCheck').IsChecked = $script:Options.SoundOnClosure
(Get-Control 'DeduplicateNotificationsCheck').IsChecked = $script:Options.DeduplicateNotifications
(Get-Control 'AutoScrollCheck').IsChecked = $script:AutoScrollLog
(Get-Control 'AutoScrollSettingsCheck').IsChecked = $script:AutoScrollLog
(Get-Control 'RememberWindowCheck').IsChecked = $script:Options.RememberWindowPosition
(Get-Control 'ShowTrayHintCheck').IsChecked = $script:Options.ShowHideBalloon
(Get-Control 'ProtectCriticalCheck').IsChecked = $true
(Get-Control 'ExcludeWindowsCheck').IsChecked = $script:Options.ExcludeWindowsFolder
(Get-Control 'ExcludeAppsCheck').IsChecked = $script:Options.ExcludeWindowsApps
(Get-Control 'BuiltInExclusionsCheck').IsChecked = $script:Options.UseBuiltInExclusions
(Get-Control 'KeepOldestCheck').IsChecked = $script:Options.KeepOldestInstance
(Get-Control 'ConfirmGlobalCheck').IsChecked = $script:Options.ConfirmGlobalMode
(Get-Control 'ConfirmEnforceCheck').IsChecked = $script:Options.ConfirmEnforcement
(Get-Control 'LogToFileCheck').IsChecked = $script:Options.LogToFile
(Get-Control 'IntervalBox').Text = [string]$script:ScanIntervalSeconds
(Get-Control 'CooldownBox').Text = [string]$script:NotificationCooldownSeconds
(Get-Control 'MaxLogBox').Text = [string]$script:MaxLogEntries
$script:GlobalCheck.IsChecked = $script:GlobalEnabled
$script:EnforceCheck.IsChecked = $script:EnforcementEnabled
$script:PauseCheck.IsChecked = $script:MonitoringPaused

if ($script:Options.RememberWindowPosition -and $script:WindowGeometry) {
    try {
        $script:Window.Width = [Math]::Max(980,[double]$script:WindowGeometry.Width)
        $script:Window.Height = [Math]::Max(650,[double]$script:WindowGeometry.Height)
        $script:Window.Left = [double]$script:WindowGeometry.Left
        $script:Window.Top = [double]$script:WindowGeometry.Top
    } catch { }
}

# Tray icon and context menu. Keep the menu in script scope so it survives
# while the main window is hidden and can be disposed cleanly at shutdown.
$script:NotifyIcon = New-Object System.Windows.Forms.NotifyIcon
$script:NotifyIcon.Icon = [System.Drawing.SystemIcons]::Shield
$script:NotifyIcon.Text = 'MultiInstance Guard'
$script:NotifyIcon.Visible = $true
$script:TrayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$script:TrayMenu.ShowCheckMargin = $true
$script:TrayMenu.ShowImageMargin = $false
$script:TrayMenu.AutoClose = $true
$trayMenu = $script:TrayMenu
$menuShow = $trayMenu.Items.Add('Ouvrir MultiInstance Guard')
$null = $trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$menuScan = $trayMenu.Items.Add('Analyser maintenant')
$menuPause = New-Object System.Windows.Forms.ToolStripMenuItem('Mettre en pause')
$menuPause.CheckOnClick = $true; $menuPause.Checked = $script:MonitoringPaused
[void]$trayMenu.Items.Add($menuPause)
$menuGlobal = New-Object System.Windows.Forms.ToolStripMenuItem('Mode global')
$menuGlobal.CheckOnClick = $true; $menuGlobal.Checked = $script:GlobalEnabled
[void]$trayMenu.Items.Add($menuGlobal)
$menuEnforce = New-Object System.Windows.Forms.ToolStripMenuItem('Fermeture automatique')
$menuEnforce.CheckOnClick = $true; $menuEnforce.Checked = $script:EnforcementEnabled
[void]$trayMenu.Items.Add($menuEnforce)
$null = $trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$menuExit = $trayMenu.Items.Add('Quitter')
$script:NotifyIcon.ContextMenuStrip = $script:TrayMenu

# A persisted destructive setting is re-confirmed at startup unless the user
# explicitly disabled this safeguard in Settings.
if ($script:EnforcementEnabled -and $script:Options.ConfirmEnforcement) {
    $startupConsent = [System.Windows.MessageBox]::Show(
        'La configuration précédente avait activé la fermeture automatique. Les instances supplémentaires pourront être arrêtées de force pendant la surveillance. Souhaitez-vous conserver ce réglage ?',
        'Confirmer la fermeture automatique',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
    if ($startupConsent -ne [System.Windows.MessageBoxResult]::Yes) {
        $script:EnforcementEnabled = $false
        $script:EnforceCheck.IsChecked = $false
        $menuEnforce.Checked = $false
        Save-Configuration
    }
}

# Main window actions.
(Get-Control 'AddRuleButton').Add_Click({ Add-ExecutableRule })
(Get-Control 'AddRuleQuickButton').Add_Click({ Add-ExecutableRule })
(Get-Control 'AddExcludeButton').Add_Click({ Add-ExecutableExclusion })
(Get-Control 'ToggleRuleButton').Add_Click({
    if ($null -eq $script:RulesGrid.SelectedItem) { return }
    $path = [string]$script:RulesGrid.SelectedItem.Path
    $rule = $script:Rules | Where-Object { [string]::Equals($_.Path,$path,[StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
    if ($rule) {
        $rule.Enabled = -not $rule.Enabled
        if (-not $rule.Enabled) { [void]$script:Keepers.Remove($path) }
        Refresh-RuleList; Refresh-Dashboard; Save-Configuration
        Add-Log ("Règle {0} : {1}" -f $(if ($rule.Enabled) {'activée'} else {'désactivée'}),[IO.Path]::GetFileName($path))
    }
})
(Get-Control 'RemoveRuleButton').Add_Click({
    if ($null -eq $script:RulesGrid.SelectedItem) { return }
    $path = [string]$script:RulesGrid.SelectedItem.Path
    $rule = $script:Rules | Where-Object { [string]::Equals($_.Path,$path,[StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
    if ($rule) {
        [void]$script:Rules.Remove($rule); [void]$script:Keepers.Remove($path)
        Refresh-RuleList; Refresh-Dashboard; Save-Configuration
        Add-Log "Règle supprimée : $([IO.Path]::GetFileName($path))"
    }
})
(Get-Control 'RemoveExcludeButton').Add_Click({
    if ($null -eq $script:ExcludeList.SelectedItem) { return }
    $path = [string]$script:ExcludeList.SelectedItem
    [void]$script:ExcludedPaths.Remove($path)
    Refresh-ExclusionList; Save-Configuration; Add-Log "Exclusion retirée : $([IO.Path]::GetFileName($path))"
})
(Get-Control 'RefreshProcessesButton').Add_Click({
    try { $null = Invoke-GuardScan -Manual } catch { Add-Log $_.Exception.Message 'ERROR' }
})
(Get-Control 'ProtectSelectedProcessButton').Add_Click({
    if ($null -eq $script:ProcessGrid.SelectedItem) { return }
    $path = [string]$script:ProcessGrid.SelectedItem.Path
    if (-not ($script:Rules | Where-Object { [string]::Equals($_.Path,$path,[StringComparison]::OrdinalIgnoreCase) })) {
        $script:Rules.Add([pscustomobject]@{Path=$path;Enabled=$true})
        Refresh-RuleList; Refresh-Dashboard; Save-Configuration
        Add-Log "Processus ajouté aux règles : $([IO.Path]::GetFileName($path))" 'SUCCESS'
    }
})
(Get-Control 'OpenSelectedProcessButton').Add_Click({
    if ($null -eq $script:ProcessGrid.SelectedItem) { return }
    $path = [string]$script:ProcessGrid.SelectedItem.Path
    try { Start-Process explorer.exe -ArgumentList ('/select,"{0}"' -f $path) } catch { Add-Log $_.Exception.Message 'ERROR' }
})
(Get-Control 'CopySelectedProcessButton').Add_Click({
    if ($null -eq $script:ProcessGrid.SelectedItem) { return }
    try { [System.Windows.Clipboard]::SetText([string]$script:ProcessGrid.SelectedItem.Path); Add-Log 'Chemin copié dans le presse-papiers.' 'SUCCESS' } catch { Add-Log $_.Exception.Message 'ERROR' }
})
(Get-Control 'ScanNowButton').Add_Click({
    try { $null = Invoke-GuardScan -Manual } catch { Add-Log ("Erreur dʼanalyse : {0}" -f $_.Exception.Message) 'ERROR' }
})
(Get-Control 'PauseResumeButton').Add_Click({
    Set-MonitoringPaused -Paused (-not [bool]$script:MonitoringPaused)
    $script:PauseCheck.IsChecked = $script:MonitoringPaused
    $menuPause.Checked = $script:MonitoringPaused
    Save-Configuration; Refresh-Dashboard
    if ($script:MonitoringPaused) { $statusMessage = 'Surveillance mise en pause.' } else { $statusMessage = 'Surveillance reprise.' }
    Add-Log $statusMessage
})
(Get-Control 'OpenProtectionButton').Add_Click({ (Get-Control 'MainTabs').SelectedIndex = 1 })
(Get-Control 'ExportLogButton').Add_Click({ Export-ActivityLog })
(Get-Control 'ExportLogQuickButton').Add_Click({ Export-ActivityLog })
(Get-Control 'ClearLogButton').Add_Click({ $script:LogBox.Items.Clear(); Add-Log 'Affichage du journal vidé.' })
(Get-Control 'OpenDataFolderButton').Add_Click({
    Ensure-DataDirectory
    Start-Process explorer.exe -ArgumentList ('"{0}"' -f $script:DataDirectory)
})
(Get-Control 'OpenConfigFolderButton').Add_Click({
    Ensure-DataDirectory
    Start-Process explorer.exe -ArgumentList ('"{0}"' -f $script:DataDirectory)
})
(Get-Control 'ExitButton').Add_Click({ Exit-Guard })

# Top-level mode and safety toggles.
$script:GlobalCheck.Add_Click({
    $newValue = [bool]$script:GlobalCheck.IsChecked
    if ($newValue -and $script:Options.ConfirmGlobalMode) {
        $answer = [System.Windows.MessageBox]::Show(
            "Le mode global examine les exécutables accessibles et peut signaler des applications dont plusieurs instances sont légitimes. Les exclusions Windows, intégrées et personnalisées sont appliquées.`r`n`r`nActiver le mode global ?",
            'Confirmation du mode global',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { $script:GlobalCheck.IsChecked = $false; return }
    }
    $script:GlobalEnabled = $newValue; $menuGlobal.Checked = $newValue
    Save-Configuration
    if ($newValue) { $statusMessage = 'Mode global activé.' } else { $statusMessage = 'Mode global désactivé.' }
    Add-Log $statusMessage
    Refresh-Dashboard
})
$script:EnforceCheck.Add_Click({
    $newValue = [bool]$script:EnforceCheck.IsChecked
    if ($newValue -and $script:Options.ConfirmEnforcement) {
        $answer = [System.Windows.MessageBox]::Show(
            "ATTENTION : lʼapplication va fermer de force les instances supplémentaires détectées. Cela peut interrompre des programmes et entraîner une perte de données. Le mode aperçu est plus sûr.`r`n`r`nActiver la fermeture automatique ?",
            'Confirmation de sécurité',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
        if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { $script:EnforceCheck.IsChecked = $false; return }
    }
    $script:EnforcementEnabled = $newValue; $menuEnforce.Checked = $newValue
    Save-Configuration
    if ($newValue) { $statusMessage = 'Fermeture automatique ACTIVÉE.'; $statusLevel = 'WARN' } else { $statusMessage = 'Fermeture automatique désactivée : mode aperçu.'; $statusLevel = 'INFO' }
    Add-Log $statusMessage $statusLevel
    Refresh-Dashboard
})
$script:PauseCheck.Add_Click({
    Set-MonitoringPaused -Paused ([bool]$script:PauseCheck.IsChecked)
    $menuPause.Checked = $script:MonitoringPaused
    Save-Configuration; Refresh-Dashboard
    if ($script:MonitoringPaused) { $statusMessage = 'Surveillance mise en pause.' } else { $statusMessage = 'Surveillance reprise.' }
    Add-Log $statusMessage
})

# Tray menu mirrors the main controls. All menu actions are queued on the
# WPF dispatcher instead of running inside the shell/WinForms callback. This
# avoids re-entrancy and deadlocks while the main window is minimized to tray.
$menuShow.Add_Click({ Queue-UiAction { Show-MainWindow } })
$script:NotifyIcon.Add_MouseClick({
    param($sender,$eventArgs)
    if (Test-TrayRestoreGesture -Gesture SingleClick -IsLeftButton ($eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Left) -RestoreOnTrayClick ([bool]$script:Options.RestoreOnTrayClick) -RestoreOnTrayDoubleClick ([bool]$script:Options.RestoreOnTrayDoubleClick)) {
        $script:TraySingleClickTimer.Stop()
        $script:TraySingleClickTimer.Start()
    }
})
$script:NotifyIcon.Add_MouseDoubleClick({
    param($sender,$eventArgs)
    if ($eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        $script:TraySingleClickTimer.Stop()
        if (Test-TrayRestoreGesture -Gesture DoubleClick -IsLeftButton $true -RestoreOnTrayClick ([bool]$script:Options.RestoreOnTrayClick) -RestoreOnTrayDoubleClick ([bool]$script:Options.RestoreOnTrayDoubleClick)) {
            Queue-UiAction { Show-MainWindow }
        }
    }
})
$menuScan.Add_Click({
    Queue-UiAction {
        # A manual scan is allowed while automatic monitoring is paused. Do not
        # change the pause state merely because the user requested one scan.
        try {
            $null = Invoke-GuardScan -Manual
            Add-Log 'Analyse demandée depuis la zone de notification.'
        } catch {
            Add-Log $_.Exception.Message 'ERROR'
        }
    }
})
$menuPause.Add_Click({
    Queue-UiAction {
        Set-MonitoringPaused -Paused ([bool]$menuPause.Checked)
        $script:PauseCheck.IsChecked = $script:MonitoringPaused
        Save-Configuration
        Refresh-Dashboard
        if ($script:MonitoringPaused) {
            $statusMessage = 'Surveillance mise en pause depuis la zone de notification.'
        } else {
            $statusMessage = 'Surveillance reprise depuis la zone de notification.'
        }
        Add-Log $statusMessage
    }
})
$menuGlobal.Add_Click({
    Queue-UiAction {
        $newValue = [bool]$menuGlobal.Checked
        if ($newValue -and $script:Options.ConfirmGlobalMode) {
            $answer = [System.Windows.MessageBox]::Show(
                'Le mode global peut signaler comme doublons des applications qui acceptent plusieurs instances. Activer quand même ?',
                'Confirmation du mode global',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
            if ($answer -ne [System.Windows.MessageBoxResult]::Yes) {
                $menuGlobal.Checked = $false
                return
            }
        }
        $script:GlobalEnabled = $newValue
        $script:GlobalCheck.IsChecked = $newValue
        Save-Configuration
        Refresh-Dashboard
        if ($newValue) {
            $statusMessage = 'Mode global activé depuis la zone de notification.'
        } else {
            $statusMessage = 'Mode global désactivé depuis la zone de notification.'
        }
        Add-Log $statusMessage
    }
})
$menuEnforce.Add_Click({
    Queue-UiAction {
        $newValue = [bool]$menuEnforce.Checked
        if ($newValue -and $script:Options.ConfirmEnforcement) {
            $answer = [System.Windows.MessageBox]::Show(
                'Activer la fermeture forcée des instances supplémentaires ?',
                'Confirmation de sécurité',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
            if ($answer -ne [System.Windows.MessageBoxResult]::Yes) {
                $menuEnforce.Checked = $false
                return
            }
        }
        $script:EnforcementEnabled = $newValue
        $script:EnforceCheck.IsChecked = $newValue
        Save-Configuration
        Refresh-Dashboard
        if ($newValue) {
            $statusMessage = 'Fermeture automatique activée depuis la zone de notification.'
        } else {
            $statusMessage = 'Fermeture automatique désactivée depuis la zone de notification.'
        }
        Add-Log $statusMessage
    }
})
$menuExit.Add_Click({ Queue-UiAction { Exit-Guard } })

# Settings save, with validation performed before changing live state.
(Get-Control 'SaveSettingsButton').Add_Click({
    $ival = 0; $cool = 0; $maxRows = 0
    if (-not [int]::TryParse((Get-Control 'IntervalBox').Text,[ref]$ival) -or $ival -lt 2 -or $ival -gt 30) {
        [System.Windows.MessageBox]::Show('Lʼintervalle dʼanalyse doit être compris entre 2 et 30 secondes.','Paramètre invalide') | Out-Null; return
    }
    if (-not [int]::TryParse((Get-Control 'CooldownBox').Text,[ref]$cool) -or $cool -lt 5 -or $cool -gt 600) {
        [System.Windows.MessageBox]::Show('Le délai anti-notification doit être compris entre 5 et 600 secondes.','Paramètre invalide') | Out-Null; return
    }
    if (-not [int]::TryParse((Get-Control 'MaxLogBox').Text,[ref]$maxRows) -or $maxRows -lt 50 -or $maxRows -gt 5000) {
        [System.Windows.MessageBox]::Show('Le nombre de lignes doit être compris entre 50 et 5000.','Paramètre invalide') | Out-Null; return
    }
    $previousStartWithWindows = [bool]$script:StartWithWindows
    $requestedStartWithWindows = [bool](Get-Control 'StartupCheck').IsChecked
    $script:ScanIntervalSeconds = $ival; $script:NotificationCooldownSeconds = $cool; $script:MaxLogEntries = $maxRows
    $script:Timer.Interval = [TimeSpan]::FromSeconds($ival)
    $script:MinimizeToTray = [bool](Get-Control 'TrayCheck').IsChecked
    $script:Options.RestoreOnTrayClick = [bool](Get-Control 'RestoreOnTrayClickCheck').IsChecked
    $script:Options.RestoreOnTrayDoubleClick = [bool](Get-Control 'RestoreOnTrayDoubleClickCheck').IsChecked
    $script:NotificationsEnabled = [bool](Get-Control 'NotificationsCheck').IsChecked
    $script:SoundEnabled = [bool](Get-Control 'SoundCheck').IsChecked
    $script:Options.NotifyOnDetection = [bool](Get-Control 'NotifyDetectionCheck').IsChecked
    $script:Options.NotifyOnClosure = [bool](Get-Control 'NotifyClosureCheck').IsChecked
    $script:Options.SoundOnDetection = [bool](Get-Control 'SoundDetectionCheck').IsChecked
    $script:Options.SoundOnClosure = [bool](Get-Control 'SoundClosureCheck').IsChecked
    $script:Options.DeduplicateNotifications = [bool](Get-Control 'DeduplicateNotificationsCheck').IsChecked
    $script:AutoScrollLog = [bool](Get-Control 'AutoScrollSettingsCheck').IsChecked
    $script:Options.RememberWindowPosition = [bool](Get-Control 'RememberWindowCheck').IsChecked
    $script:Options.ShowHideBalloon = [bool](Get-Control 'ShowTrayHintCheck').IsChecked
    $script:Options.ProtectCriticalProcesses = $true
    $script:Options.ExcludeWindowsFolder = [bool](Get-Control 'ExcludeWindowsCheck').IsChecked
    $script:Options.ExcludeWindowsApps = [bool](Get-Control 'ExcludeAppsCheck').IsChecked
    $script:Options.UseBuiltInExclusions = [bool](Get-Control 'BuiltInExclusionsCheck').IsChecked
    $script:Options.KeepOldestInstance = [bool](Get-Control 'KeepOldestCheck').IsChecked
    $script:Options.ConfirmGlobalMode = [bool](Get-Control 'ConfirmGlobalCheck').IsChecked
    $script:Options.ConfirmEnforcement = [bool](Get-Control 'ConfirmEnforceCheck').IsChecked
    $script:Options.LogToFile = [bool](Get-Control 'LogToFileCheck').IsChecked
    try {
        Set-StartupTask -Enable $requestedStartWithWindows
        Save-Configuration
        Refresh-Dashboard
        Add-Log 'Paramètres enregistrés et appliqués.' 'SUCCESS'
        [System.Windows.MessageBox]::Show('Les paramètres ont été enregistrés.','MultiInstance Guard',[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Information) | Out-Null
    } catch {
        $saveError = $_.Exception.Message
        try {
            $script:StartWithWindows = [bool](Test-StartupTaskExists)
        } catch {
            $script:StartWithWindows = $previousStartWithWindows
            Add-Log ("Impossible de vérifier l'état réel du démarrage Windows ; dernière valeur connue conservée : {0}" -f $_.Exception.Message) 'WARN'
        }
        (Get-Control 'StartupCheck').IsChecked = [bool]$script:StartWithWindows
        Add-Log ("Erreur dʼenregistrement des paramètres : {0}" -f $saveError) 'ERROR'
        [System.Windows.MessageBox]::Show($saveError,'Erreur',[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error) | Out-Null
    }
})

(Get-Control 'BackupConfigButton').Add_Click({
    try {
        Save-Configuration
        $dialog = New-Object System.Windows.Forms.SaveFileDialog
        $dialog.Title = 'Sauvegarder la configuration'
        $dialog.Filter = 'Configuration JSON (*.json)|*.json'
        $dialog.FileName = 'MultiInstanceGuard-config.json'
        if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
            Copy-Item -LiteralPath $script:ConfigPath -Destination $dialog.FileName -Force
            Add-Log "Configuration sauvegardée : $($dialog.FileName)" 'SUCCESS'
        }
    } catch { Add-Log $_.Exception.Message 'ERROR' }
})
(Get-Control 'RestoreConfigButton').Add_Click({
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = 'Choisir une configuration à restaurer'
    $dialog.Filter = 'Configuration JSON (*.json)|*.json'
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
    $answer = [System.Windows.MessageBox]::Show('La configuration actuelle sera remplacée. Continuer ?','Restaurer la configuration',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
    if ($answer -ne [System.Windows.MessageBoxResult]::Yes) { return }
    $previousStartWithWindows = [bool]$script:StartWithWindows
    try {
        $data = Get-Content -LiteralPath $dialog.FileName -Raw -Encoding UTF8 | ConvertFrom-Json
        $importConfirmEnforcement = [bool]$script:Options.ConfirmEnforcement
        if ($null -ne $data.PSObject.Properties['Options'] -and $null -ne $data.Options.PSObject.Properties['ConfirmEnforcement']) {
            $importConfirmEnforcement = [bool]$data.Options.ConfirmEnforcement
        }
        if ($null -ne $data.PSObject.Properties['EnforcementEnabled'] -and [bool]$data.EnforcementEnabled -and $importConfirmEnforcement) {
            $consent = [System.Windows.MessageBox]::Show(
                'La configuration importée active la fermeture automatique des processus. Les programmes supplémentaires peuvent être arrêtés de force. Continuer ?',
                'Confirmation de sécurité',[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning)
            if ($consent -ne [System.Windows.MessageBoxResult]::Yes) { $data.EnforcementEnabled = $false }
        }
        Import-ConfigurationObject $data
        # Keep the live dispatcher cadence, native tray toggles and Windows
        # startup task aligned with the imported configuration.
        $script:Timer.Interval = [TimeSpan]::FromSeconds($script:ScanIntervalSeconds)
        $menuPause.Checked = $script:MonitoringPaused
        $menuGlobal.Checked = $script:GlobalEnabled
        $menuEnforce.Checked = $script:EnforcementEnabled
        try {
            Set-StartupTask -Enable ([bool]$script:StartWithWindows)
        } catch {
            Add-Log ("Impossible dʼappliquer le démarrage Windows restauré : {0}" -f $_.Exception.Message) 'WARN'
            try {
                $script:StartWithWindows = [bool](Test-StartupTaskExists)
            } catch {
                $script:StartWithWindows = $previousStartWithWindows
                Add-Log ("Impossible de vérifier l'état réel du démarrage Windows ; dernière valeur connue conservée : {0}" -f $_.Exception.Message) 'WARN'
            }
        }
        (Get-Control 'StartupCheck').IsChecked = [bool]$script:StartWithWindows
        Save-Configuration
        # Refresh values in every visible settings control.
        $script:GlobalCheck.IsChecked = $script:GlobalEnabled
        $script:EnforceCheck.IsChecked = $script:EnforcementEnabled
        $script:PauseCheck.IsChecked = $script:MonitoringPaused
        (Get-Control 'StartupCheck').IsChecked = $script:StartWithWindows
        (Get-Control 'TrayCheck').IsChecked = $script:MinimizeToTray
(Get-Control 'RestoreOnTrayClickCheck').IsChecked = $script:Options.RestoreOnTrayClick
(Get-Control 'RestoreOnTrayDoubleClickCheck').IsChecked = $script:Options.RestoreOnTrayDoubleClick
        (Get-Control 'NotificationsCheck').IsChecked = $script:NotificationsEnabled
        (Get-Control 'SoundCheck').IsChecked = $script:SoundEnabled
        (Get-Control 'AutoScrollCheck').IsChecked = $script:AutoScrollLog
        (Get-Control 'AutoScrollSettingsCheck').IsChecked = $script:AutoScrollLog
        (Get-Control 'NotifyDetectionCheck').IsChecked = $script:Options.NotifyOnDetection
        (Get-Control 'NotifyClosureCheck').IsChecked = $script:Options.NotifyOnClosure
        (Get-Control 'SoundDetectionCheck').IsChecked = $script:Options.SoundOnDetection
        (Get-Control 'SoundClosureCheck').IsChecked = $script:Options.SoundOnClosure
        (Get-Control 'DeduplicateNotificationsCheck').IsChecked = $script:Options.DeduplicateNotifications
        (Get-Control 'ProtectCriticalCheck').IsChecked = $true
        (Get-Control 'ExcludeWindowsCheck').IsChecked = $script:Options.ExcludeWindowsFolder
        (Get-Control 'ExcludeAppsCheck').IsChecked = $script:Options.ExcludeWindowsApps
        (Get-Control 'BuiltInExclusionsCheck').IsChecked = $script:Options.UseBuiltInExclusions
        (Get-Control 'KeepOldestCheck').IsChecked = $script:Options.KeepOldestInstance
        (Get-Control 'ConfirmGlobalCheck').IsChecked = $script:Options.ConfirmGlobalMode
        (Get-Control 'ConfirmEnforceCheck').IsChecked = $script:Options.ConfirmEnforcement
        (Get-Control 'LogToFileCheck').IsChecked = $script:Options.LogToFile
        (Get-Control 'RememberWindowCheck').IsChecked = $script:Options.RememberWindowPosition
        (Get-Control 'ShowTrayHintCheck').IsChecked = $script:Options.ShowHideBalloon
        (Get-Control 'IntervalBox').Text = [string]$script:ScanIntervalSeconds
        (Get-Control 'CooldownBox').Text = [string]$script:NotificationCooldownSeconds
        (Get-Control 'MaxLogBox').Text = [string]$script:MaxLogEntries
        Refresh-RuleList; Refresh-ExclusionList; Refresh-Dashboard
        Add-Log 'Configuration restaurée.' 'SUCCESS'
    } catch { Add-Log ("Échec de restauration : {0}" -f $_.Exception.Message) 'ERROR' }
})

# Live text filters.
$script:RuleSearch.Add_TextChanged({ Refresh-RuleList })
$script:ProcessSearch.Add_TextChanged({ Refresh-ProcessGrid })
$script:ActivitySearch.Add_TextChanged({
    $query = [string]$script:ActivitySearch.Text
    $script:LogBox.Items.Clear()
    foreach ($entry in $script:LogEntries) {
        $line = '{0:HH:mm:ss}  [{1}]  {2}' -f $entry.Time,$entry.Level,$entry.Message
        if (-not $query -or $line -match [regex]::Escape($query)) { [void]$script:LogBox.Items.Add($line) }
    }
    Update-ActivityEmptyState
})
(Get-Control 'AutoScrollCheck').Add_Click({
    $script:AutoScrollLog = [bool](Get-Control 'AutoScrollCheck').IsChecked
    (Get-Control 'AutoScrollSettingsCheck').IsChecked = $script:AutoScrollLog
})

# Timer events remain on the WPF dispatcher so every UI update is thread-safe.
$script:Timer.Add_Tick({
    if (-not $script:MonitoringPaused -and -not $script:Busy) {
        try { $null = Invoke-GuardScan }
        catch { Add-Log ("Erreur de surveillance : {0}" -f $_.Exception.Message) 'ERROR' }
    }
})
$script:Window.Add_StateChanged({
    if ($script:Window.WindowState -eq [System.Windows.WindowState]::Minimized -and $script:MinimizeToTray) {
        $script:Window.ShowInTaskbar = $false
        $script:Window.Hide()
        if ($script:Options.ShowHideBalloon -and $script:NotifyIcon) {
            $script:NotifyIcon.BalloonTipTitle = $script:AppName
            $script:NotifyIcon.BalloonTipText = 'Lʼapplication continue de fonctionner dans la zone de notification.'
            $script:NotifyIcon.ShowBalloonTip(1800)
        }
    }
})
$script:Window.Add_Closing({
    param($sender,$eventArgs)
    if (-not $script:ExitRequested -and $script:MinimizeToTray) {
        $eventArgs.Cancel = $true
        $script:Window.ShowInTaskbar = $false
        $script:Window.Hide()
        return
    }
    # Closing the window is a real shutdown when minimize-to-tray did not
    # cancel the event. Set the flag before stopping timers so queued callbacks
    # are rejected before the Dispatcher begins shutting down.
    $script:ExitRequested = $true
    if ($script:TraySingleClickTimer) { $script:TraySingleClickTimer.Stop() }
    if ($script:Options.RememberWindowPosition) {
        $script:WindowGeometry = [pscustomobject]@{
            Left=[double]$script:Window.Left; Top=[double]$script:Window.Top
            Width=[double]$script:Window.Width; Height=[double]$script:Window.Height
        }
        try { Save-Configuration } catch { }
    }
    if ($script:Timer) { $script:Timer.Stop() }
    if ($script:ScanPollTimer) { $script:ScanPollTimer.Stop() }
})
$script:Window.Add_Closed({
    param($sender,$eventArgs)
    if ($script:Timer) { $script:Timer.Stop() }
    if ($script:ScanPollTimer) { $script:ScanPollTimer.Stop() }
    if ($script:TraySingleClickTimer) { $script:TraySingleClickTimer.Stop() }
    Stop-GuardScan
    if ($script:NotifyIcon) {
        try {
            $script:NotifyIcon.Visible = $false
            $script:NotifyIcon.ContextMenuStrip = $null
            $script:NotifyIcon.Dispose()
        } catch { }
        $script:NotifyIcon = $null
    }
    if ($script:TrayMenu) {
        try { $script:TrayMenu.Dispose() } catch { }
        $script:TrayMenu = $null
    }
    # The main window is modeless (not ShowDialog), so explicitly end the
    # dispatcher when the user really exits the application.
    try {
        $dispatcher = $sender.Dispatcher
        if (-not $dispatcher.HasShutdownStarted -and -not $dispatcher.HasShutdownFinished) {
            $dispatcher.BeginInvokeShutdown([System.Windows.Threading.DispatcherPriority]::Background)
        }
    } catch { }
})

# Initial state, first scan, and lifetime.
Refresh-RuleList
Refresh-ExclusionList
Refresh-Dashboard
Add-Log 'Application prête. Mode aperçu actif : aucune instance ne sera fermée sans activation explicite.' 'SUCCESS'
if ($script:MonitoringPaused) { Add-Log 'La surveillance est actuellement en pause.' 'WARN' }
if ($script:GlobalEnabled) { Add-Log 'Mode global chargé depuis la configuration.' }
if ($script:EnforcementEnabled) { Add-Log 'Attention : la fermeture automatique est déjà activée dans la configuration.' 'WARN' }
$script:ScanPollTimer.Start()
if ($script:Options.ScanAtStartup) {
    try { $null = Invoke-GuardScan } catch { Add-Log ("Analyse initiale impossible : {0}" -f $_.Exception.Message) 'ERROR' }
}
$script:Timer.Start()
# Run the main window modelessly. ShowDialog() creates a modal WPF frame;
# hiding that modal window to the tray can interfere with WinForms NotifyIcon
# context menus (especially when the user clicks the tray icon repeatedly).
# A regular Show() plus Dispatcher.Run() keeps the app responsive and still
# allows the tray icon and its native context menu to receive shell messages.
[void]$script:Window.Show()
if ($StartMinimized) {
    $script:Window.Dispatcher.BeginInvoke([Action]{
        if ($script:Window -and $script:Window.IsVisible) {
            $script:Window.WindowState = [System.Windows.WindowState]::Minimized
        }
    }, [System.Windows.Threading.DispatcherPriority]::ApplicationIdle) | Out-Null
}
[System.Windows.Threading.Dispatcher]::Run()

# The window and tray are already closed. Wait for the worker callback before
# the PowerShell host returns, otherwise its thread-pool cleanup could be cut
# short when the process exits. The timeout keeps shutdown bounded.
if (-not [MultiInstanceGuard.ScanStopCallback]::WaitForCompletion(15000)) {
    try {
        $warning = '{0:yyyy-MM-dd HH:mm:ss} [WARN] Nettoyage du scan asynchrone non confirmé avant le délai de fermeture.' -f (Get-Date)
        [IO.File]::AppendAllText($script:LogPath,$warning + [Environment]::NewLine,([System.Text.UTF8Encoding]::new($false)))
    } catch { }
}
