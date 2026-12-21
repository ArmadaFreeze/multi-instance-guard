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
    if ($script:ApplicationScriptPath -and (Test-Path -LiteralPath $script:ApplicationScriptPath)) { return $script:ApplicationScriptPath }
    # PS2EXE does not preserve the usual script-path automatic variables; in a
    # compiled build the current process image is the application executable.
    try {
        $currentImage = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        if ($currentImage -and [IO.Path]::GetExtension($currentImage) -ieq '.exe' -and
            [IO.Path]::GetFileNameWithoutExtension($currentImage) -notin @('powershell','pwsh')) {
            return $currentImage
        }
    } catch { }
    return $null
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
        $launchParams = @{ FilePath=(Join-Path $PSHOME 'powershell.exe'); ArgumentList=$launchArgs; WindowStyle='Hidden'; ErrorAction='Stop' }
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

[System.Windows.Forms.Application]::EnableVisualStyles()

$script:AppName = 'MultiInstance Guard'
$script:AppVersion = '2.0.2'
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
$script:StartWithWindows = $false
$script:MinimizeToTray = $true
$script:NotificationsEnabled = $true
$script:SoundEnabled = $true
$script:Busy = $false
$script:ScanPowerShell = $null
$script:ScanRunspace = $null
$script:ScanAsyncResult = $null
$script:ScanPollTimer = $null
$script:ScanManualPending = $false
$script:ScanCancelledByPause = $false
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
    RestoreOnTrayDoubleClick = $true
    RememberWindowPosition = $false
    ShowDetectionInLog = $true
    ConfirmGlobalMode = $true
    ConfirmEnforcement = $true
    StartPaused = $false
}

$script:WindowsRoot = [IO.Path]::GetFullPath($env:WINDIR).TrimEnd('\') + '\'

function Ensure-DataDirectory {
    if (-not (Test-Path -LiteralPath $script:DataDirectory)) {
        New-Item -ItemType Directory -Path $script:DataDirectory -Force | Out-Null
    }
}


function Format-ActivityLogLine {
    param([Parameter(Mandatory=$true)]$Entry)
    return ('{0:HH:mm:ss}  [{1}]  {2}' -f $Entry.Time,$Entry.Level,$Entry.Message)
}

function Update-ActivityEmptyState {
    if ($null -eq $script:LogBox -or $null -eq $script:Window) { return }
    $activityEmptyState = $script:Window.FindName('ActivityEmptyState')
    if ($null -eq $activityEmptyState) { return }

    if ($script:LogBox.Items.Count -eq 0) {
        if ($script:LogEntries.Count -eq 0) {
            $activityEmptyState.Text = 'Aucun événement pour le moment.'
        } else {
            $activityEmptyState.Text = 'Aucun événement ne correspond à votre recherche.'
        }
        $activityEmptyState.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $activityEmptyState.Visibility = [System.Windows.Visibility]::Collapsed
    }
}

function Refresh-ActivityLog {
    param([switch]$ScrollToEnd)
    if ($null -eq $script:LogBox) { return }

    $filter = ''
    if ($null -ne $script:ActivitySearch) { $filter = [string]$script:ActivitySearch.Text }
    $escapedFilter = [regex]::Escape($filter)
    $script:LogBox.Items.Clear()
    foreach ($entry in $script:LogEntries) {
        $line = Format-ActivityLogLine -Entry $entry
        if (-not $filter -or $line -match $escapedFilter) {
            [void]$script:LogBox.Items.Add($line)
        }
    }

    Update-ActivityEmptyState
    if ($ScrollToEnd -and $script:AutoScrollLog -and $script:LogBox.Items.Count -gt 0) {
        $script:LogBox.ScrollIntoView($script:LogBox.Items[$script:LogBox.Items.Count - 1])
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
    $removedEntries = $false
    while ($script:LogEntries.Count -gt $script:MaxLogEntries) {
        $script:LogEntries.RemoveAt(0)
        $removedEntries = $true
    }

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
            $displayLine = Format-ActivityLogLine -Entry $entry

            if ($removedEntries) {
                # Rebuild after rotation so filtered rows removed from the history
                # cannot remain visible as stale entries.
                Refresh-ActivityLog -ScrollToEnd
            } else {
                if (-not $filter -or $displayLine -match [regex]::Escape($filter)) {
                    [void]$script:LogBox.Items.Add($displayLine)
                    if ($script:AutoScrollLog -and $script:LogBox.Items.Count -gt 0) {
                        $script:LogBox.ScrollIntoView($script:LogBox.Items[$script:LogBox.Items.Count - 1])
                    }
                }
                Update-ActivityEmptyState
            }
        } catch { }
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
        foreach ($name in @('GlobalEnabled','EnforcementEnabled','MonitoringPaused','StartWithWindows','MinimizeToTray','NotificationsEnabled','SoundEnabled','AutoScrollLog')) {
            if ($null -ne $Data.PSObject.Properties[$name]) {
                Set-Variable -Name $name -Scope Script -Value ([bool]$Data.$name)
            }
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

function Set-StartupTask {
    param([bool]$Enable)
    if ($Enable) {
        $appPath = Get-ApplicationFilePath
        if (-not $appPath -or -not (Test-Path -LiteralPath $appPath)) {
            throw 'Impossible de déterminer le chemin de lʼapplication.'
        }
        if ([IO.Path]::GetExtension($appPath) -ieq '.exe' -and [IO.Path]::GetFileNameWithoutExtension($appPath) -notin @('powershell','pwsh')) {
            $taskRun = '"{0}" -StartMinimized' -f $appPath
        } else {
            $powershellExe = Join-Path $PSHOME 'powershell.exe'
            $taskRun = '"{0}" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{1}" -StartMinimized' -f $powershellExe, $appPath
        }
        & schtasks.exe /Create /TN $script:StartupTaskName /TR $taskRun /SC ONLOGON /RL HIGHEST /F | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Échec de création de la tâche planifiée (code $LASTEXITCODE)." }
        $script:StartWithWindows = $true
        Add-Log 'Démarrage automatique configuré.' 'SUCCESS'
    } else {
        & schtasks.exe /Delete /TN $script:StartupTaskName /F 2>$null | Out-Null
        $script:StartWithWindows = $false
        Add-Log 'Démarrage automatique désactivé.'
    }
    Save-Configuration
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

function Get-ProcessPath {
    param($Process)
    try { return [IO.Path]::GetFullPath($Process.MainModule.FileName) } catch { return $null }
}

function Get-ProcessStartTime {
    param($Process)
    try { return $Process.StartTime } catch { return [datetime]::MaxValue }
}

function Stop-GuardDuplicate {
    param($Process,[string]$Path,[string]$Mode)
    $criticalNames = @('system','idle','smss','csrss','wininit','winlogon','services','lsass','lsaiso','svchost','registry','fontdrvhost','dwm')
    $processName = [IO.Path]::GetFileNameWithoutExtension($Path).ToLowerInvariant()
    if ($script:Options.ProtectCriticalProcesses -and $criticalNames -contains $processName) {
        Add-Log "Protection de sécurité : fermeture refusée pour $processName (PID $($Process.Id))." 'WARN'
        return
    }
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
    $fresh = $null
    try {
        $fresh = [Diagnostics.Process]::GetProcessById([int]$Process.Id)
        $freshPath = Get-ProcessPath $fresh
        if (-not $freshPath -or -not [string]::Equals($freshPath,$Path,[StringComparison]::OrdinalIgnoreCase)) {
            Add-Log "Sécurité : PID $($Process.Id) ignoré car son chemin a changé." 'WARN'
            return
        }
        $expectedStart = Get-ProcessStartTime $Process
        $actualStart = Get-ProcessStartTime $fresh
        if ($expectedStart -eq [datetime]::MaxValue -or $actualStart -eq [datetime]::MaxValue) {
            Add-Log "Sécurité : PID $($Process.Id) ignoré car l’heure de démarrage n’a pas pu être vérifiée." 'WARN'
            return
        }
        if ($expectedStart -ne $actualStart) {
            Add-Log "Sécurité : PID $($Process.Id) ignoré car il a été réutilisé." 'WARN'
            return
        }
        $fresh.Kill()
        Add-Log ("{0} : instance supplémentaire fermée — {1} (PID {2})." -f $Mode,[IO.Path]::GetFileName($Path),$Process.Id) 'SUCCESS'
        Show-GuardNotification 'Instance supplémentaire fermée' ("{0} • PID {1}" -f [IO.Path]::GetFileName($Path),$Process.Id) 'Info' ($Path + ':' + $Process.Id)
    } catch {
        Add-Log ("Impossible de fermer {0} (PID {1}) : {2}" -f [IO.Path]::GetFileName($Path),$Process.Id,$_.Exception.Message) 'ERROR'
    } finally {
        if ($null -ne $fresh) { try { $fresh.Dispose() } catch { } }
    }
}

function Set-KeeperIdentity {
    param(
        [Parameter(Mandatory=$true)][hashtable]$KeeperTable,
        [Parameter(Mandatory=$true)][string]$Key,
        [Parameter(Mandatory=$true)]$Process
    )
    $KeeperTable[$Key] = [pscustomobject]@{
        Id = [int]$Process.Id
        Path = [string]$Process.Path
        StartTime = [datetime]$Process.StartTime
    }
}

function Select-Keeper {
    param([object[]]$Processes,[hashtable]$KeeperTable,[string]$Key)
    $keeper = $null
    $storedIdentity = $KeeperTable[$Key]

    # Never trust a keeper PID by itself. Windows may reuse it for another
    # instance of the same executable between two scans.
    if (
        $null -ne $storedIdentity -and
        $null -ne $storedIdentity.PSObject.Properties['Id'] -and
        $null -ne $storedIdentity.PSObject.Properties['Path'] -and
        $null -ne $storedIdentity.PSObject.Properties['StartTime']
    ) {
        $storedStartTime = [datetime]$storedIdentity.StartTime
        if ($storedStartTime -ne [datetime]::MaxValue) {
            $keeper = $Processes | Where-Object {
                ([int]$_.Id -eq [int]$storedIdentity.Id) -and
                ([datetime]$_.StartTime -ne [datetime]::MaxValue) -and
                ([datetime]$_.StartTime -eq $storedStartTime) -and
                [string]::Equals([string]$_.Path,[string]$storedIdentity.Path,[StringComparison]::OrdinalIgnoreCase)
            } | Select-Object -First 1
        }
    }

    if (-not $keeper) {
        if ($script:Options.KeepOldestInstance) {
            $keeper = $Processes | Sort-Object @{Expression={ Get-ProcessStartTime $_ }},Id | Select-Object -First 1
        } else {
            $keeper = $Processes | Sort-Object Id | Select-Object -First 1
        }
        if ($keeper) { Set-KeeperIdentity -KeeperTable $KeeperTable -Key $Key -Process $keeper }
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
            $emptyState.Text = 'Aucun programme ne correspond à votre recherche.'
        }
        $emptyState.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $emptyState.Visibility = [System.Windows.Visibility]::Collapsed
    }
    Update-SelectionActionStates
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
    Update-SelectionActionStates
}

function Refresh-ProcessGrid {
    if ($null -eq $script:ProcessGrid) { return }
    $filter = ''
    if ($null -ne $script:ProcessSearch) { $filter = [string]$script:ProcessSearch.Text }
    $rows = @(
        foreach ($proc in $script:ProcessSnapshot) {
            if (-not $filter -or $proc.Name -like "*$filter*" -or $proc.Path -like "*$filter*" -or [string]$proc.Id -like "*$filter*") {
                [pscustomobject]@{ Name=$proc.Name; PID=$proc.Id; Instances=$proc.Instances; Path=$proc.Path; StartTime=$proc.StartTime }
            }
        }
    )
    # Avoid rebinding the grid when the process list has not changed. This keeps
    # the current scroll position and selection stable during periodic scans.
    $existingRows = @($script:ProcessGrid.ItemsSource)
    $rowsChanged = ($existingRows.Count -ne $rows.Count)
    # A selected row with an unknown start time cannot be proven to be the
    # same process instance after a scan; force a rebind and drop its selection.
    if (
        $null -ne $script:ProcessGrid.SelectedItem -and
        [datetime]$script:ProcessGrid.SelectedItem.StartTime -eq [datetime]::MaxValue
    ) {
        $rowsChanged = $true
    }
    if (-not $rowsChanged) {
        for ($index = 0; $index -lt $rows.Count; $index++) {
            $oldRow = $existingRows[$index]
            $newRow = $rows[$index]
            if (
                ([int]$oldRow.PID -ne [int]$newRow.PID) -or
                ($oldRow.Name -ne $newRow.Name) -or
                ([int]$oldRow.Instances -ne [int]$newRow.Instances) -or
                ([datetime]$oldRow.StartTime -ne [datetime]$newRow.StartTime) -or
                -not [string]::Equals([string]$oldRow.Path,[string]$newRow.Path,[StringComparison]::OrdinalIgnoreCase)
            ) {
                $rowsChanged = $true
                break
            }
        }
    }

    if ($rowsChanged) {
        # Keep a user's selected process stable when a real list update is needed.
        $selectedProcessId = $null
        $selectedProcessPath = $null
        $selectedProcessStartTime = $null
        if ($null -ne $script:ProcessGrid.SelectedItem) {
            $selectedProcessId = [int]$script:ProcessGrid.SelectedItem.PID
            $selectedProcessPath = [string]$script:ProcessGrid.SelectedItem.Path
            $selectedProcessStartTime = [datetime]$script:ProcessGrid.SelectedItem.StartTime
            if ($selectedProcessStartTime -eq [datetime]::MaxValue) {
                $selectedProcessId = $null
            }
        }
        $script:ProcessGrid.ItemsSource = $null
        $script:ProcessGrid.ItemsSource = $rows
        if ($null -ne $selectedProcessId) {
            $selectedRow = $rows | Where-Object {
                ([int]$_.PID -eq $selectedProcessId) -and
                ([datetime]$selectedProcessStartTime -ne [datetime]::MaxValue) -and
                ([datetime]$_.StartTime -ne [datetime]::MaxValue) -and
                ([datetime]$_.StartTime -eq $selectedProcessStartTime) -and
                [string]::Equals([string]$_.Path,$selectedProcessPath,[StringComparison]::OrdinalIgnoreCase)
            } | Select-Object -First 1
            if ($null -ne $selectedRow) {
                $script:ProcessGrid.SelectedItem = $selectedRow
            }
        }
    }
    $emptyState = Get-Control 'ProcessesEmptyState'
    if ($rows.Count -eq 0) {
        if ($script:ProcessSnapshot.Count -eq 0) {
            $emptyState.Text = 'Aucun processus accessible. Cliquez sur Actualiser pour relancer une analyse.'
        } else {
            $emptyState.Text = 'Aucun processus ne correspond à votre recherche.'
        }
        $emptyState.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $emptyState.Visibility = [System.Windows.Visibility]::Collapsed
    }
    Update-SelectionActionStates
}

function Update-PauseUiState {
    $isPaused = [bool]$script:MonitoringPaused
    $pauseButton = Get-Control 'PauseResumeButton'
    if ($pauseButton) {
        if ($isPaused) {
            $pauseButton.Content = 'Reprendre la surveillance'
            $pauseButton.ToolTip = 'Relancer la détection automatique.'
        } else {
            $pauseButton.Content = 'Mettre en pause'
            $pauseButton.ToolTip = 'Suspendre temporairement la détection automatique.'
        }
    }

    if ($script:TrayPauseMenu) {
        if ($isPaused) {
            $script:TrayPauseMenu.Text = 'Reprendre la surveillance'
            $script:TrayPauseMenu.ToolTipText = 'Relancer la détection automatique.'
        } else {
            $script:TrayPauseMenu.Text = 'Mettre en pause'
            $script:TrayPauseMenu.ToolTipText = 'Suspendre temporairement la détection automatique.'
        }
    }
}

function Set-ScanUiBusy {
    param([bool]$Busy)
    Update-PauseUiState

    # A pause requested during an active scan invalidates its eventual result,
    # even if monitoring is resumed before the worker finishes.
    if ($Busy -and $script:MonitoringPaused) {
        $script:ScanCancelledByPause = $true
    }

    $canStart = (-not $Busy) -and (-not $script:MonitoringPaused)
    $tooltip = $null
    if ($script:MonitoringPaused) {
        $tooltip = 'Reprenez la surveillance pour lancer une analyse.'
    } elseif ($Busy) {
        $tooltip = 'Une analyse est déjà en cours.'
    }

    $scanButton = Get-Control 'ScanNowButton'
    $refreshButton = Get-Control 'RefreshProcessesButton'
    if ($scanButton) {
        $scanButton.IsEnabled = $canStart
        $scanButton.ToolTip = $tooltip
    }
    if ($refreshButton) {
        $refreshButton.IsEnabled = $canStart
        $refreshButton.ToolTip = $tooltip
    }
}

function Invoke-GuardScan {
    param([switch]$Manual)
    if ($script:Busy -or $script:MonitoringPaused) { return $false }

    $workerScript = @'
$ErrorActionPreference = 'Stop'
$processes = New-Object 'System.Collections.Generic.List[object]'
$rawProcesses = $null
try {
    # Keep the path and start-time semantics aligned with Get-ProcessPath/Get-ProcessStartTime.
# Emit plain metadata records only; no live Process handle crosses the runspace boundary.
$rawProcesses = [Diagnostics.Process]::GetProcesses()
    foreach ($proc in $rawProcesses) {
        try {
            if ($proc.Id -eq $PID) { continue }
            $path = $null
            try { $path = [IO.Path]::GetFullPath([string]$proc.MainModule.FileName) } catch { continue }
            if (-not $path) { continue }
            $name = [string]$proc.ProcessName
            $startTime = [datetime]::MaxValue
            try { $startTime = $proc.StartTime } catch { }
            [void]$processes.Add([pscustomobject]@{
                Id = [int]$proc.Id
                Name = $name
                Path = $path
                StartTime = $startTime
            })
        } catch { }
    }
    $processes.ToArray()
} finally {
    if ($null -ne $rawProcesses) {
        foreach ($rawProcess in $rawProcesses) {
            try { $rawProcess.Dispose() } catch { }
        }
    }
}
'@

    $scanRunspace = $null
    $scanPowerShell = $null
    try {
        # The worker only reads process metadata. Detection, keeper updates,
        # notifications, logging and any process termination remain on WPF's UI thread.
        $scanRunspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
        $scanRunspace.ApartmentState = [System.Threading.ApartmentState]::MTA
        $scanRunspace.ThreadOptions = [System.Management.Automation.Runspaces.PSThreadOptions]::ReuseThread
        $scanRunspace.Open()

        $scanPowerShell = [System.Management.Automation.PowerShell]::Create()
        $scanPowerShell.Runspace = $scanRunspace
        [void]$scanPowerShell.AddScript($workerScript)
        $asyncResult = $scanPowerShell.BeginInvoke()

        $script:ScanRunspace = $scanRunspace
        $script:ScanPowerShell = $scanPowerShell
        $script:ScanAsyncResult = $asyncResult
        $script:ScanManualPending = [bool]$Manual
        $script:ScanCancelledByPause = $false
        $script:Busy = $true
        Set-ScanUiBusy -Busy $true
        (Get-Control 'FooterStatus').Text = 'Analyse des processus en cours…'
        if ($script:ScanPollTimer) { $script:ScanPollTimer.Start() }
        return $true
    } catch {
        if ($script:ScanPollTimer) { $script:ScanPollTimer.Stop() }
        $script:ScanPowerShell = $null
        $script:ScanRunspace = $null
        $script:ScanAsyncResult = $null
        $script:Busy = $false
        $script:ScanManualPending = $false
        $script:ScanCancelledByPause = $false

        if ($null -ne $scanPowerShell) {
            try { $scanPowerShell.Stop() } catch { }
            try { $scanPowerShell.Dispose() } catch { }
        }
        if ($null -ne $scanRunspace) {
            try { $scanRunspace.Close() } catch { }
            try { $scanRunspace.Dispose() } catch { }
        }
        Set-ScanUiBusy -Busy $false
        throw
    }
}

function Complete-GuardScan {
    if (
        $null -eq $script:ScanPowerShell -or
        $null -eq $script:ScanAsyncResult -or
        -not $script:ScanAsyncResult.IsCompleted
    ) { return }

    $manual = [bool]$script:ScanManualPending
    $cancelledByPause = [bool]$script:ScanCancelledByPause
    $processItems = @()
    $scanError = $null
    $scanPowerShell = $script:ScanPowerShell
    $scanRunspace = $script:ScanRunspace

    try {
        $scanOutput = $scanPowerShell.EndInvoke($script:ScanAsyncResult)
        if ($null -ne $scanOutput) { $processItems = @($scanOutput) }
        if ($scanPowerShell.Streams.Error.Count -gt 0) {
            $scanError = [string]$scanPowerShell.Streams.Error[0]
        }
    } catch {
        $scanError = $_.Exception.Message
    } finally {
        if ($script:ScanPollTimer) { $script:ScanPollTimer.Stop() }
        $script:ScanPowerShell = $null
        $script:ScanRunspace = $null
        $script:ScanAsyncResult = $null
        $script:ScanManualPending = $false
        $script:ScanCancelledByPause = $false
        $script:Busy = $false
        Set-ScanUiBusy -Busy $false

        try { $scanPowerShell.Dispose() } catch { }
        if ($null -ne $scanRunspace) {
            try { $scanRunspace.Close() } catch { }
            try { $scanRunspace.Dispose() } catch { }
        }
    }

    if ($script:ExitRequested) { return }
    if ($scanError) {
        Add-Log ("Échec de la collecte des processus : {0}" -f $scanError) 'ERROR'
        (Get-Control 'FooterStatus').Text = 'Échec de l’analyse'
        return
    }

    # A pause requested at any point during collection invalidates this result,
    # including a manual scan and even when monitoring is resumed before it ends.
    if ($cancelledByPause -or $script:MonitoringPaused) {
        (Get-Control 'FooterStatus').Text = 'Surveillance en pause'
        Add-Log 'Résultat d’analyse ignoré : la surveillance a été mise en pause avant la fin du scan.'
        return
    }

    try {
        Apply-GuardScanResults -ProcessItems $processItems
        (Get-Control 'FooterStatus').Text = ('Analyse : ' + (Get-Date).ToString('HH:mm:ss'))
        if ($manual) { Add-Log 'Analyse manuelle terminée.' 'SUCCESS' }
    } catch {
        Add-Log ("Erreur pendant le traitement de l’analyse : {0}" -f $_.Exception.Message) 'ERROR'
        (Get-Control 'FooterStatus').Text = 'Erreur de traitement'
    }
}

function Apply-GuardScanResults {
    param([AllowEmptyCollection()][object[]]$ProcessItems = @())

    # This function is called only by the WPF dispatcher after worker completion.
    # All mutable configuration and keeper state therefore stays single-threaded.
    $groups = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $ProcessItems) {
        if (-not $item -or -not $item.Path) { continue }
        if (-not $groups.ContainsKey($item.Path)) {
            $groups.Add($item.Path,(New-Object 'System.Collections.Generic.List[object]'))
        }
        $groups[$item.Path].Add($item)
    }

    $detectedIds = New-Object 'System.Collections.Generic.HashSet[int]'
    $handledIds = New-Object 'System.Collections.Generic.HashSet[int]'
    foreach ($path in $groups.Keys) {
        $items = @($groups[$path].ToArray())
        $processName = [IO.Path]::GetFileNameWithoutExtension($path).ToLowerInvariant()
        if ($script:Options.ExcludeWindowsFolder -and $path.StartsWith($script:WindowsRoot,[StringComparison]::OrdinalIgnoreCase)) { continue }
        if ($script:Options.ExcludeWindowsApps -and $path -match '\\WindowsApps\\') { continue }
        if (Test-PathInList $script:ExcludedPaths $path) { continue }
        if ($script:Options.UseBuiltInExclusions -and $script:DefaultExcludedProcessNames -contains $processName) { continue }

        if ($script:GlobalEnabled -and $items.Count -gt 1) {
            $keeper = Select-Keeper -Processes $items -KeeperTable $script:GlobalKeepers -Key $path
            foreach ($item in $items) {
                if ($keeper -and $item.Id -ne $keeper.Id) {
                    [void]$detectedIds.Add([int]$item.Id)
                    if ($handledIds.Add([int]$item.Id)) { Stop-GuardDuplicate $item $path 'GLOBAL' }
                }
            }
        } elseif ($script:GlobalEnabled -and $items.Count -eq 1) {
            Set-KeeperIdentity -KeeperTable $script:GlobalKeepers -Key $path -Process $items[0]
        }
    }

    # Per-executable rules always operate, independently of global mode.
    foreach ($rule in @($script:Rules | Where-Object { $_.Enabled })) {
        $path = [IO.Path]::GetFullPath($rule.Path)
        if (-not $groups.ContainsKey($path)) { [void]$script:Keepers.Remove($path); continue }
        $items = @($groups[$path].ToArray())
        if ($items.Count -lt 2) { if ($items.Count -eq 1) { Set-KeeperIdentity -KeeperTable $script:Keepers -Key $path -Process $items[0] }; continue }
        $keeper = Select-Keeper -Processes $items -KeeperTable $script:Keepers -Key $path
        foreach ($item in $items) {
            if ($keeper -and $item.Id -ne $keeper.Id) {
                [void]$detectedIds.Add([int]$item.Id)
                if ($handledIds.Add([int]$item.Id)) { Stop-GuardDuplicate $item $path 'RÈGLE' }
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
}

function Queue-UiAction {
    param([Parameter(Mandatory=$true)][scriptblock]$Action)

    # NotifyIcon events originate in the WinForms native window. Queue their
    # work on the WPF dispatcher so the shell callback always returns quickly.
    if ($null -eq $script:Window) { return }
    try {
        $dispatcher = $script:Window.Dispatcher
        if ($dispatcher.HasShutdownStarted -or $dispatcher.HasShutdownFinished) { return }
        $callback = [Action]$Action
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

function Stop-GuardScanWorker {
    if ($script:ScanPollTimer) { $script:ScanPollTimer.Stop() }
    $scanPowerShell = $script:ScanPowerShell
    $scanRunspace = $script:ScanRunspace
    $script:ScanPowerShell = $null
    $script:ScanRunspace = $null
    $script:ScanAsyncResult = $null
    $script:ScanManualPending = $false
    $script:ScanCancelledByPause = $false
    $script:Busy = $false
    Set-ScanUiBusy -Busy $false

    if ($null -ne $scanPowerShell) {
        try { $scanPowerShell.Stop() } catch { }
        try { $scanPowerShell.Dispose() } catch { }
    }
    if ($null -ne $scanRunspace) {
        try { $scanRunspace.Close() } catch { }
        try { $scanRunspace.Dispose() } catch { }
    }
}

function Exit-Guard {
    $script:ExitRequested = $true
    if ($null -ne $script:Timer) { $script:Timer.Stop() }
    Stop-GuardScanWorker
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
    $taskQuery = & schtasks.exe /Query /TN $script:StartupTaskName 2>$null
    $script:StartWithWindows = ($LASTEXITCODE -eq 0)
} catch { $script:StartWithWindows = $false }
if ($script:Options.StartPaused) { $script:MonitoringPaused = $true }

# ------------------------------ WPF interface ------------------------------
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="MultiInstance Guard" Height="820" Width="1320" MinHeight="650" MinWidth="980"
        WindowStartupLocation="CenterScreen" Background="#0A1020" Foreground="#E7EDF7"
        FontFamily="Segoe UI" ResizeMode="CanResize" UseLayoutRounding="True"
        SnapsToDevicePixels="True" TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <SolidColorBrush x:Key="Surface" Color="#111B2D"/>
    <SolidColorBrush x:Key="SurfaceAlt" Color="#17243A"/>
    <SolidColorBrush x:Key="Stroke" Color="#2B3E5A"/>
    <SolidColorBrush x:Key="Muted" Color="#91A2BA"/>
    <SolidColorBrush x:Key="Accent" Color="#4D8DFF"/>
    <SolidColorBrush x:Key="Focus" Color="#A8C9FF"/>
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#F7FAFF"/><Setter Property="Background" Value="#22334F"/>
      <Setter Property="BorderBrush" Value="#344B6C"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="15,9"/><Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="MinHeight" Value="36"/>
      <Setter Property="FontSize" Value="12.5"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8" Padding="{TemplateBinding Padding}"
                SnapsToDevicePixels="True">
          <ContentPresenter HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}" RecognizesAccessKey="True"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter TargetName="Bd" Property="Background" Value="#30496C"/>
            <Setter TargetName="Bd" Property="BorderBrush" Value="#5276A5"/>
          </Trigger>
          <Trigger Property="IsPressed" Value="True"><Setter TargetName="Bd" Property="Opacity" Value="0.82"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True">
            <Setter TargetName="Bd" Property="BorderBrush" Value="{StaticResource Focus}"/>
            <Setter TargetName="Bd" Property="BorderThickness" Value="2"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Bd" Property="Opacity" Value="0.42"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Foreground" Value="#EDF3FC"/><Setter Property="Background" Value="#0D1728"/>
      <Setter Property="BorderBrush" Value="#30435F"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="10,7"/><Setter Property="MinHeight" Value="34"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/><Setter Property="FontSize" Value="12"/>
      <Setter Property="CaretBrush" Value="#FFFFFF"/>
      <Setter Property="SelectionBrush" Value="#345F9C"/>
      <Style.Triggers>
        <Trigger Property="IsKeyboardFocused" Value="True">
          <Setter Property="BorderBrush" Value="{StaticResource Focus}"/>
          <Setter Property="BorderThickness" Value="1.5"/>
        </Trigger>
        <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.55"/></Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="#DCE6F4"/><Setter Property="FontSize" Value="12.5"/>
      <Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="MinHeight" Value="30"/><Setter Property="Padding" Value="2"/>
      <Setter Property="Margin" Value="0,4,12,4"/>
    </Style>
    <Style TargetType="DataGrid">
      <Setter Property="Background" Value="#101A2B"/><Setter Property="Foreground" Value="#E5EDF8"/>
      <Setter Property="BorderBrush" Value="#2B3E5A"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="RowBackground" Value="#111C2E"/>
      <Setter Property="AlternatingRowBackground" Value="#152239"/><Setter Property="GridLinesVisibility" Value="Horizontal"/>
      <Setter Property="HorizontalGridLinesBrush" Value="#26364E"/><Setter Property="VerticalGridLinesBrush" Value="#26364E"/>
      <Setter Property="HeadersVisibility" Value="Column"/><Setter Property="CanUserAddRows" Value="False"/>
      <Setter Property="IsReadOnly" Value="True"/><Setter Property="AutoGenerateColumns" Value="False"/>
      <Setter Property="RowHeaderWidth" Value="0"/><Setter Property="FontSize" Value="12"/>
      <Setter Property="SelectionMode" Value="Single"/><Setter Property="SelectionUnit" Value="FullRow"/>
      <Setter Property="CanUserResizeRows" Value="False"/><Setter Property="MinRowHeight" Value="36"/>
      <Setter Property="EnableRowVirtualization" Value="True"/><Setter Property="EnableColumnVirtualization" Value="True"/>
      <Setter Property="VirtualizingPanel.IsVirtualizing" Value="True"/>
      <Setter Property="VirtualizingPanel.VirtualizationMode" Value="Recycling"/>
      <Setter Property="ScrollViewer.CanContentScroll" Value="True"/><Setter Property="ColumnHeaderHeight" Value="38"/>
      <Setter Property="RowStyle"><Setter.Value><Style TargetType="DataGridRow">
        <Setter Property="MinHeight" Value="36"/><Setter Property="SnapsToDevicePixels" Value="True"/>
        <Style.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#1A2B43"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="#1D3A61"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
        </Style.Triggers>
      </Style></Setter.Value></Setter>
      <Setter Property="CellStyle"><Setter.Value><Style TargetType="DataGridCell">
        <Setter Property="Padding" Value="9,7"/><Setter Property="BorderThickness" Value="0"/>
        <Setter Property="Background" Value="Transparent"/>
        <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
        <Style.Triggers>
          <Trigger Property="IsMouseOver" Value="True">
            <Setter Property="Background" Value="#1A2B43"/>
          </Trigger>
          <Trigger Property="IsSelected" Value="True">
            <Setter Property="Background" Value="#28558A"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
          </Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True">
            <Setter Property="BorderBrush" Value="{StaticResource Focus}"/>
            <Setter Property="BorderThickness" Value="1"/>
          </Trigger>
        </Style.Triggers>
      </Style></Setter.Value></Setter>
    </Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Background" Value="#1B2A42"/><Setter Property="Foreground" Value="#AFC1D8"/>
      <Setter Property="BorderBrush" Value="#2B3E5A"/><Setter Property="Padding" Value="11,10"/>
      <Setter Property="FontSize" Value="10.5"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="MinHeight" Value="38"/>
    </Style>
    <Style TargetType="ListBox">
      <Setter Property="Background" Value="#0E192B"/><Setter Property="Foreground" Value="#DCE6F4"/>
      <Setter Property="BorderBrush" Value="#2B3E5A"/><Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="6"/><Setter Property="FontSize" Value="11.5"/>
      <Setter Property="ScrollViewer.CanContentScroll" Value="True"/>
      <Setter Property="VirtualizingPanel.IsVirtualizing" Value="True"/>
      <Setter Property="VirtualizingPanel.VirtualizationMode" Value="Recycling"/>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="9,7"/><Setter Property="Margin" Value="1"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="ItemBd" Background="Transparent" BorderBrush="Transparent" BorderThickness="1"
                CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ContentPresenter VerticalAlignment="{TemplateBinding VerticalContentAlignment}"
                            HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ItemBd" Property="Background" Value="#182942"/></Trigger>
          <Trigger Property="IsSelected" Value="True">
            <Setter TargetName="ItemBd" Property="Background" Value="#1D3A61"/>
            <Setter TargetName="ItemBd" Property="BorderBrush" Value="#355B8D"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
          </Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="ItemBd" Property="BorderBrush" Value="{StaticResource Focus}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TabItem">
      <Setter Property="Foreground" Value="#A9BAD1"/><Setter Property="Background" Value="Transparent"/>
      <Setter Property="Padding" Value="18,12"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TabItem">
        <Border x:Name="TabBd" Background="{TemplateBinding Background}" BorderBrush="Transparent"
                BorderThickness="1" CornerRadius="8,8,0,0" Padding="{TemplateBinding Padding}" Margin="0,0,4,0">
          <ContentPresenter ContentSource="Header" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsSelected" Value="True">
            <Setter TargetName="TabBd" Property="Background" Value="#1A2C49"/>
            <Setter TargetName="TabBd" Property="BorderBrush" Value="#2F4D75"/>
            <Setter Property="Foreground" Value="#FFFFFF"/>
          </Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="TabBd" Property="Background" Value="#17263D"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="TabBd" Property="BorderBrush" Value="{StaticResource Focus}"/></Trigger>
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
          <TextBlock Text="VERSION 2.0.2" Foreground="#AFC2DC" FontSize="10" FontWeight="Bold"/>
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
                <TextBox x:Name="RuleSearch" Grid.Row="1" Margin="0,10,0,9" ToolTip="Rechercher un programme ou un chemin" AutomationProperties.Name="Rechercher un programme protégé ou un chemin"/>
                <DataGrid x:Name="RulesGrid" Grid.Row="2" AlternationCount="2" EnableRowVirtualization="True" EnableColumnVirtualization="True" AutomationProperties.Name="Liste des programmes protégés">
                  <DataGrid.Columns><DataGridTextColumn Header="ÉTAT" Binding="{Binding State}" Width="75"/><DataGridTextColumn Header="PROGRAMME" Binding="{Binding Program}" Width="160"/><DataGridTextColumn Header="CHEMIN" Binding="{Binding Path}" Width="*"/></DataGrid.Columns>
                </DataGrid>
                <TextBlock x:Name="RulesEmptyState" Grid.Row="2" Margin="22" HorizontalAlignment="Center"
                           VerticalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap"
                           Foreground="{StaticResource Muted}" FontSize="11.5" IsHitTestVisible="False"
                           Visibility="Collapsed"/>
                <WrapPanel Grid.Row="3" Margin="0,10,0,0">
                  <Button x:Name="AddRuleButton" Content="+ Ajouter EXE" Background="#2864D7" BorderBrush="#2864D7"/>
                  <Button x:Name="ToggleRuleButton" Content="Activer / désactiver"/>
                  <Button x:Name="RemoveRuleButton" Content="Supprimer" Background="#512B3B" BorderBrush="#71354A"/>
                </WrapPanel>
              </Grid>
            </Border>
            <Border Grid.Column="2" Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="14">
              <Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                <StackPanel><TextBlock Text="Exclusions du mode global" FontSize="16" FontWeight="SemiBold"/><TextBlock Text="Ces chemins ne seront pas traités par le mode global." Foreground="{StaticResource Muted}" FontSize="11" TextWrapping="Wrap" Margin="0,3,0,10"/></StackPanel>
                <ListBox x:Name="ExcludeList" Grid.Row="1" AutomationProperties.Name="Liste des exclusions du mode global"/>
                <TextBlock x:Name="ExclusionsEmptyState" Grid.Row="1" Margin="18" HorizontalAlignment="Center"
                           VerticalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap"
                           Foreground="{StaticResource Muted}" FontSize="11.5" IsHitTestVisible="False"
                           Text="Aucune exclusion personnalisée. Les exclusions intégrées restent gérées dans les paramètres."
                           Visibility="Collapsed"/>
                <WrapPanel Grid.Row="2" Margin="0,10,0,0"><Button x:Name="AddExcludeButton" Content="+ Ajouter EXE" Background="#2864D7" BorderBrush="#2864D7"/><Button x:Name="RemoveExcludeButton" Content="Retirer" Background="#512B3B" BorderBrush="#71354A"/></WrapPanel>
              </Grid>
            </Border>
          </Grid>
          <Border Grid.Row="2" Background="{StaticResource Surface}" BorderBrush="{StaticResource Stroke}" BorderThickness="1" CornerRadius="12" Padding="14">
            <Grid><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <DockPanel><StackPanel><TextBlock Text="Explorateur de processus" FontSize="16" FontWeight="SemiBold"/><TextBlock Text="Ajoutez directement un exécutable actuellement lancé à vos règles." Foreground="{StaticResource Muted}" FontSize="11" Margin="0,3,0,0"/></StackPanel><Button x:Name="RefreshProcessesButton" DockPanel.Dock="Right" Content="Actualiser" Margin="10,0,0,0"/></DockPanel>
              <TextBox x:Name="ProcessSearch" Grid.Row="1" Margin="0,9,0,9" ToolTip="Filtrer par nom, PID ou chemin" AutomationProperties.Name="Filtrer les processus par nom, PID ou chemin"/>
              <DataGrid x:Name="ProcessGrid" Grid.Row="2" AlternationCount="2" EnableRowVirtualization="True" EnableColumnVirtualization="True" AutomationProperties.Name="Explorateur des processus Windows">
                <DataGrid.Columns><DataGridTextColumn Header="PROCESSUS" Binding="{Binding Name}" Width="150"/><DataGridTextColumn Header="PID" Binding="{Binding PID}" Width="75"/><DataGridTextColumn Header="INSTANCES" Binding="{Binding Instances}" Width="85"/><DataGridTextColumn Header="CHEMIN EXÉCUTABLE" Binding="{Binding Path}" Width="*"/></DataGrid.Columns>
              </DataGrid>
              <TextBlock x:Name="ProcessesEmptyState" Grid.Row="2" Margin="22" HorizontalAlignment="Center"
                         VerticalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap"
                         Foreground="{StaticResource Muted}" FontSize="11.5" IsHitTestVisible="False"
                         Visibility="Collapsed"/>
              <WrapPanel Grid.Row="3" Margin="0,9,0,0"><Button x:Name="ProtectSelectedProcessButton" Content="Protéger le processus sélectionné" Background="#2864D7" BorderBrush="#2864D7"/><Button x:Name="OpenSelectedProcessButton" Content="Ouvrir lʼemplacement"/><Button x:Name="CopySelectedProcessButton" Content="Copier le chemin"/></WrapPanel>
            </Grid>
          </Border>
        </Grid>
      </TabItem>
      <!-- ACTIVITY -->
      <TabItem Header="Journal dʼactivité">
        <Grid Margin="14"><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <DockPanel Margin="0,0,0,10"><StackPanel><TextBlock Text="Historique des événements" FontSize="18" FontWeight="SemiBold"/><TextBlock Text="Détections, actions, erreurs et changements de configuration." Foreground="{StaticResource Muted}" FontSize="11" Margin="0,3,0,0"/></StackPanel><TextBox x:Name="ActivitySearch" Width="260" Height="34" DockPanel.Dock="Right" VerticalContentAlignment="Center" Margin="10,0,0,0" ToolTip="Filtrer le journal" AutomationProperties.Name="Filtrer les événements du journal"/></DockPanel>
          <ListBox x:Name="LogBox" Grid.Row="1" FontFamily="Consolas" FontSize="11.5" AutomationProperties.Name="Journal des événements"/>
          <TextBlock x:Name="ActivityEmptyState" Grid.Row="1" Margin="22" HorizontalAlignment="Center"
                     VerticalAlignment="Center" TextAlignment="Center" TextWrapping="Wrap"
                     Foreground="{StaticResource Muted}" FontSize="11.5" IsHitTestVisible="False"
                     Text="Aucun événement pour le moment." Visibility="Collapsed"/>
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
                <CheckBox x:Name="ProtectCriticalCheck" Content="Ne jamais fermer les processus système critiques"/>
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
      <TextBlock x:Name="FooterStatus" Text="Prêt" Foreground="#91A2BA" FontSize="10.5" VerticalAlignment="Center" HorizontalAlignment="Right" Margin="0,0,12,0"/>
    </DockPanel>
  </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$script:Window = [Windows.Markup.XamlReader]::Load($reader)

function Get-Control([string]$Name) { return $script:Window.FindName($Name) }

function Update-SelectionActionStates {
    $hasRule = ($null -ne $script:RulesGrid -and $null -ne $script:RulesGrid.SelectedItem)
    $hasExclusion = ($null -ne $script:ExcludeList -and $null -ne $script:ExcludeList.SelectedItem)
    $hasProcess = ($null -ne $script:ProcessGrid -and $null -ne $script:ProcessGrid.SelectedItem)

    (Get-Control 'ToggleRuleButton').IsEnabled = $hasRule
    (Get-Control 'RemoveRuleButton').IsEnabled = $hasRule
    (Get-Control 'RemoveExcludeButton').IsEnabled = $hasExclusion
    (Get-Control 'OpenSelectedProcessButton').IsEnabled = $hasProcess
    (Get-Control 'CopySelectedProcessButton').IsEnabled = $hasProcess

    $protectButton = Get-Control 'ProtectSelectedProcessButton'
    $protectButton.Content = 'Protéger le processus sélectionné'
    $protectButton.IsEnabled = $false
    if ($hasProcess) {
        $selectedPath = [string]$script:ProcessGrid.SelectedItem.Path
        $alreadyProtected = @($script:Rules | Where-Object {
            [string]::Equals($_.Path,$selectedPath,[StringComparison]::OrdinalIgnoreCase)
        }).Count -gt 0
        if ($alreadyProtected) {
            $protectButton.Content = 'Déjà dans les règles'
        } else {
            $protectButton.IsEnabled = $true
        }
    }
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
Refresh-ActivityLog
$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromSeconds($script:ScanIntervalSeconds)
$script:ScanPollTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ScanPollTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$script:ScanPollTimer.Add_Tick({
    if ($script:ScanAsyncResult -and $script:ScanAsyncResult.IsCompleted) {
        $script:ScanPollTimer.Stop()
        Complete-GuardScan
    }
})

# Populate all settings from the persisted configuration.
(Get-Control 'StartupCheck').IsChecked = $script:StartWithWindows
(Get-Control 'TrayCheck').IsChecked = $script:MinimizeToTray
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
(Get-Control 'ProtectCriticalCheck').IsChecked = $script:Options.ProtectCriticalProcesses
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
Set-ScanUiBusy -Busy $script:Busy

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
$script:TrayPauseMenu = $menuPause
[void]$trayMenu.Items.Add($menuPause)
Update-PauseUiState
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
    try {
        if (Invoke-GuardScan -Manual) {
            Add-Log 'Actualisation de la liste des processus démarrée.'
        } else {
            Add-Log 'Une analyse est déjà en cours.' 'WARN'
        }
    } catch { Add-Log $_.Exception.Message 'ERROR' }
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
    try {
        if (Invoke-GuardScan -Manual) {
            Add-Log 'Analyse manuelle démarrée.'
        } else {
            Add-Log 'Une analyse est déjà en cours.' 'WARN'
        }
    } catch { Add-Log ("Erreur de démarrage de l’analyse : {0}" -f $_.Exception.Message) 'ERROR' }
})
(Get-Control 'PauseResumeButton').Add_Click({
    $script:MonitoringPaused = -not $script:MonitoringPaused
    $script:PauseCheck.IsChecked = $script:MonitoringPaused
    $menuPause.Checked = $script:MonitoringPaused
    Set-ScanUiBusy -Busy $script:Busy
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
    $script:MonitoringPaused = [bool]$script:PauseCheck.IsChecked
    $menuPause.Checked = $script:MonitoringPaused
    Set-ScanUiBusy -Busy $script:Busy
    Save-Configuration; Refresh-Dashboard
    if ($script:MonitoringPaused) { $statusMessage = 'Surveillance mise en pause.' } else { $statusMessage = 'Surveillance reprise.' }
    Add-Log $statusMessage
})

# Tray menu mirrors the main controls. All menu actions are queued on the
# WPF dispatcher instead of running inside the shell/WinForms callback. This
# avoids re-entrancy and deadlocks while the main window is minimized to tray.
$menuShow.Add_Click({ Queue-UiAction { Show-MainWindow } })
$script:NotifyIcon.Add_DoubleClick({
    Queue-UiAction {
        if ($script:Options.RestoreOnTrayDoubleClick) { Show-MainWindow }
    }
})
$menuScan.Add_Click({
    Queue-UiAction {
        $script:MonitoringPaused = $false
        $script:PauseCheck.IsChecked = $false
        $menuPause.Checked = $false
        Set-ScanUiBusy -Busy $script:Busy
        try {
            if (Invoke-GuardScan -Manual) {
                Add-Log 'Analyse depuis la zone de notification démarrée.'
            } else {
                Add-Log 'Une analyse est déjà en cours.' 'WARN'
            }
        } catch {
            Add-Log $_.Exception.Message 'ERROR'
        }
    }
})
$menuPause.Add_Click({
    Queue-UiAction {
        $script:MonitoringPaused = [bool]$menuPause.Checked
        $script:PauseCheck.IsChecked = $script:MonitoringPaused
        Set-ScanUiBusy -Busy $script:Busy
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
    $script:ScanIntervalSeconds = $ival; $script:NotificationCooldownSeconds = $cool; $script:MaxLogEntries = $maxRows
    $script:Timer.Interval = [TimeSpan]::FromSeconds($ival)
    $script:StartWithWindows = [bool](Get-Control 'StartupCheck').IsChecked
    $script:MinimizeToTray = [bool](Get-Control 'TrayCheck').IsChecked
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
    $script:Options.ProtectCriticalProcesses = [bool](Get-Control 'ProtectCriticalCheck').IsChecked
    $script:Options.ExcludeWindowsFolder = [bool](Get-Control 'ExcludeWindowsCheck').IsChecked
    $script:Options.ExcludeWindowsApps = [bool](Get-Control 'ExcludeAppsCheck').IsChecked
    $script:Options.UseBuiltInExclusions = [bool](Get-Control 'BuiltInExclusionsCheck').IsChecked
    $script:Options.KeepOldestInstance = [bool](Get-Control 'KeepOldestCheck').IsChecked
    $script:Options.ConfirmGlobalMode = [bool](Get-Control 'ConfirmGlobalCheck').IsChecked
    $script:Options.ConfirmEnforcement = [bool](Get-Control 'ConfirmEnforceCheck').IsChecked
    $script:Options.LogToFile = [bool](Get-Control 'LogToFileCheck').IsChecked
    try {
        if ($script:StartWithWindows) { Set-StartupTask $true } else { Set-StartupTask $false }
        Save-Configuration; Refresh-Dashboard
        Add-Log 'Paramètres enregistrés et appliqués.' 'SUCCESS'
        [System.Windows.MessageBox]::Show('Les paramètres ont été enregistrés.','MultiInstance Guard',[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Information) | Out-Null
    } catch {
        Add-Log ("Erreur dʼenregistrement des paramètres : {0}" -f $_.Exception.Message) 'ERROR'
        [System.Windows.MessageBox]::Show($_.Exception.Message,'Erreur',[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error) | Out-Null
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
        Save-Configuration
        # Refresh values in every visible settings control.
        $script:GlobalCheck.IsChecked = $script:GlobalEnabled
        $script:EnforceCheck.IsChecked = $script:EnforcementEnabled
        $script:PauseCheck.IsChecked = $script:MonitoringPaused
        Set-ScanUiBusy -Busy $script:Busy
        (Get-Control 'StartupCheck').IsChecked = $script:StartWithWindows
        (Get-Control 'TrayCheck').IsChecked = $script:MinimizeToTray
        (Get-Control 'NotificationsCheck').IsChecked = $script:NotificationsEnabled
        (Get-Control 'SoundCheck').IsChecked = $script:SoundEnabled
        (Get-Control 'AutoScrollCheck').IsChecked = $script:AutoScrollLog
        (Get-Control 'AutoScrollSettingsCheck').IsChecked = $script:AutoScrollLog
        (Get-Control 'NotifyDetectionCheck').IsChecked = $script:Options.NotifyOnDetection
        (Get-Control 'NotifyClosureCheck').IsChecked = $script:Options.NotifyOnClosure
        (Get-Control 'SoundDetectionCheck').IsChecked = $script:Options.SoundOnDetection
        (Get-Control 'SoundClosureCheck').IsChecked = $script:Options.SoundOnClosure
        (Get-Control 'DeduplicateNotificationsCheck').IsChecked = $script:Options.DeduplicateNotifications
        (Get-Control 'ProtectCriticalCheck').IsChecked = $script:Options.ProtectCriticalProcesses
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

# Selection-aware actions: avoid no-op clicks and make unavailable actions explicit.
$script:RulesGrid.Add_SelectionChanged({ Update-SelectionActionStates })
$script:ExcludeList.Add_SelectionChanged({ Update-SelectionActionStates })
$script:ProcessGrid.Add_SelectionChanged({ Update-SelectionActionStates })
Update-SelectionActionStates

# Live text filters.
$script:RuleSearch.Add_TextChanged({ Refresh-RuleList })
$script:ProcessSearch.Add_TextChanged({ Refresh-ProcessGrid })
$script:ActivitySearch.Add_TextChanged({
    Refresh-ActivityLog
})
(Get-Control 'AutoScrollCheck').Add_Click({
    $script:AutoScrollLog = [bool](Get-Control 'AutoScrollCheck').IsChecked
    (Get-Control 'AutoScrollSettingsCheck').IsChecked = $script:AutoScrollLog
})

# The periodic timer starts scans; the completion timer marshals results back
# to the WPF dispatcher before any UI, keeper, logging or enforcement work.
$script:Timer.Add_Tick({
    if (-not $script:MonitoringPaused -and -not $script:Busy) {
        try { [void](Invoke-GuardScan) }
        catch { Add-Log ("Erreur de démarrage de la surveillance : {0}" -f $_.Exception.Message) 'ERROR' }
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
    if ($script:Options.RememberWindowPosition) {
        $script:WindowGeometry = [pscustomobject]@{
            Left=[double]$script:Window.Left; Top=[double]$script:Window.Top
            Width=[double]$script:Window.Width; Height=[double]$script:Window.Height
        }
        try { Save-Configuration } catch { }
    }
    if ($script:Timer) { $script:Timer.Stop() }
})
$script:Window.Add_Closed({
    param($sender,$eventArgs)
    if ($script:Timer) { $script:Timer.Stop() }
    Stop-GuardScanWorker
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
if ($script:Options.ScanAtStartup) {
    try { [void](Invoke-GuardScan) } catch { Add-Log ("Analyse initiale impossible : {0}" -f $_.Exception.Message) 'ERROR' }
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
