#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$script:PassedChecks = New-Object 'System.Collections.Generic.List[string]'

function Assert-Check {
    param(
        [bool]$Condition,
        [string]$Description
    )

    if (-not $Condition) {
        throw "ÉCHEC : $Description"
    }

    $script:PassedChecks.Add($Description)
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$hostVersion = $PSVersionTable.PSVersion
Assert-Check (($hostVersion.Major -eq 5) -and ($hostVersion.Minor -eq 1)) 'Exécution sous Windows PowerShell 5.1'

# Parse every PowerShell source file without executing application code.
$scriptFiles = @(Get-ChildItem -LiteralPath $repositoryRoot -Filter '*.ps1' -File -Recurse)
Assert-Check ($scriptFiles.Count -gt 0) 'Fichiers PowerShell présents'

foreach ($file in $scriptFiles) {
    $tokens = $null
    $parseErrors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile(
        $file.FullName,
        [ref]$tokens,
        [ref]$parseErrors
    )

    if ($parseErrors -and $parseErrors.Count -gt 0) {
        $details = @(
            foreach ($parseError in $parseErrors) {
                '{0}:{1}: {2}' -f $parseError.Extent.StartLineNumber, $parseError.Extent.StartColumnNumber, $parseError.Message
            }
        ) -join [Environment]::NewLine
        throw "Erreurs de parsing dans $($file.FullName):$([Environment]::NewLine)$details"
    }
}

Assert-Check $true ("Parsing PowerShell réussi ({0} fichier(s))" -f $scriptFiles.Count)

# Validate the XAML embedded in the main script as XML, without creating WPF windows.
$mainScriptPath = Join-Path $repositoryRoot 'MultiInstanceGuard.ps1'
$mainContent = [System.IO.File]::ReadAllText($mainScriptPath)
$xamlMatch = [regex]::Match(
    $mainContent,
    '\[xml\]\$xaml\s*=\s*@"\r?\n(?<xml>.*?)\r?\n"@',
    [System.Text.RegularExpressions.RegexOptions]::Singleline
)
Assert-Check $xamlMatch.Success 'Bloc XAML embarqué trouvé'

$xamlDocument = New-Object System.Xml.XmlDocument
$xamlDocument.XmlResolver = $null
$xamlDocument.LoadXml($xamlMatch.Groups['xml'].Value)
Assert-Check ($null -ne $xamlDocument.DocumentElement) 'XAML bien formé'

$xamlNamespace = 'http://schemas.microsoft.com/winfx/2006/xaml'
$namespaceManager = New-Object System.Xml.XmlNamespaceManager($xamlDocument.NameTable)
$namespaceManager.AddNamespace('x', $xamlNamespace)
$namedNodes = $xamlDocument.SelectNodes('//*[@x:Name]', $namespaceManager)
$controlNames = @(
    foreach ($node in $namedNodes) {
        $node.GetAttribute('Name', $xamlNamespace)
    }
)
$duplicateNames = @($controlNames | Group-Object | Where-Object { $_.Count -gt 1 })
Assert-Check ($duplicateNames.Count -eq 0) 'Noms x:Name uniques'

# Catch stale literal names used by Get-Control before they fail at runtime.
$controlMatches = [regex]::Matches($mainContent, "Get-Control\s+'(?<name>[^']+)'")
$controlReferences = @(
    $controlMatches |
        ForEach-Object { $_.Groups['name'].Value } |
        Sort-Object -Unique
)
$missingControls = @(
    $controlReferences |
        Where-Object { $controlNames -cnotcontains $_ }
)
Assert-Check ($controlReferences.Count -gt 0) 'Références Get-Control détectées'
if ($missingControls.Count -gt 0) {
    throw ('Contrôles WPF introuvables : ' + ($missingControls -join ', '))
}
Assert-Check $true ("Références Get-Control résolues ({0})" -f $controlReferences.Count)

# Asynchronous process-enumeration regression guards.
Assert-Check (
    $mainContent.Contains('public static Task<ProcessSnapshotResult> Start(int excludedProcessId, CancellationToken cancellationToken)') -and
    $mainContent.Contains('TaskCreationOptions.LongRunning') -and
    $mainContent.Contains('cancellationToken.ThrowIfCancellationRequested()') -and
    $mainContent.Contains('Process.GetProcesses()') -and
    $mainContent.Contains('BuildSnapshot(') -and
    $mainContent.Contains('mutableGroups') -and
    $mainContent.Contains('entries.Sort(') -and
    $mainContent.Contains('entry.SetInstanceCount(groupEntries.Length)') -and
    $mainContent.Contains('internal void SetInstanceCount(int count)')
) 'Énumération, regroupement et tri effectués par la tâche .NET dédiée'
Assert-Check (
    $mainContent.Contains('function Complete-GuardScan') -and
    $mainContent.Contains('$scanTask.Result') -and
    $mainContent.Contains('$script:ScanCompletionTimer.Add_Tick')
) 'Résultats du worker consommés sur le Dispatcher WPF'
Assert-Check (
    $mainContent.Contains('Stop-GuardDuplicate $item $path') -and
    -not $mainContent.Contains('Stop-GuardDuplicate $item.Process $path')
) 'Décisions de protection basées sur les métadonnées détachées'

# Grouping and sorting are precomputed by the worker; no process-group
# materialization or sorting remains in the completion callback.
$completeStart = $mainContent.IndexOf('function Complete-GuardScan {',[System.StringComparison]::Ordinal)
$completeEnd = $mainContent.IndexOf('function Invoke-GuardScan {',$completeStart,[System.StringComparison]::Ordinal)
if (($completeStart -lt 0) -or ($completeEnd -le $completeStart)) {
    throw 'La fonction Complete-GuardScan est introuvable ou mal délimitée.'
}
$completeBody = $mainContent.Substring($completeStart,$completeEnd-$completeStart)
Assert-Check (
    $completeBody.Contains('$groups = $snapshot.Groups') -and
    $completeBody.Contains('$processes = @($snapshot.Entries)') -and
    -not $completeBody.Contains('foreach ($item in $processes)') -and
    -not $completeBody.Contains('Sort-Object Name,Id') -and
    -not $completeBody.Contains('New-Object ''System.Collections.Generic.Dictionary[string,object]''')
) 'Callback UI limité à la consommation des groupes déjà calculés'

$keeperStart = $mainContent.IndexOf('function Select-Keeper {',[System.StringComparison]::Ordinal)
$keeperEnd = $mainContent.IndexOf('function Refresh-Dashboard {',$keeperStart,[System.StringComparison]::Ordinal)
if (($keeperStart -lt 0) -or ($keeperEnd -le $keeperStart)) {
    throw 'La fonction Select-Keeper est introuvable ou mal délimitée.'
}
$keeperBody = $mainContent.Substring($keeperStart,$keeperEnd-$keeperStart)
Assert-Check (
    $keeperBody.Contains('foreach ($candidate in $Processes)') -and
    -not $keeperBody.Contains('Sort-Object') -and
    -not $keeperBody.Contains('Where-Object')
) 'Sélection du processus conservé réalisée en un seul passage'
Assert-Check (
    $mainContent.Contains('public int PID { get { return Id; } }') -and
    $mainContent.Contains('public int Instances { get; private set; }') -and
    $mainContent.Contains('$rows = $script:ProcessSnapshot')
) 'Enregistrements de snapshot réutilisés directement par la grille des processus'


# Process explorer responsiveness and stable selection.
Assert-Check (
    $mainContent.Contains('EnableRowVirtualization') -and
    $mainContent.Contains('EnableColumnVirtualization') -and
    $mainContent.Contains('VirtualizingPanel.VirtualizationMode" Value="Recycling"')
) 'Virtualisation et recyclage des lignes de tableaux activés'
$refreshStart = $mainContent.IndexOf('function Refresh-ProcessGrid {',[System.StringComparison]::Ordinal)
$refreshEnd = $mainContent.IndexOf('function Complete-GuardScan {',$refreshStart,[System.StringComparison]::Ordinal)
if (($refreshStart -lt 0) -or ($refreshEnd -le $refreshStart)) {
    throw 'La fonction Refresh-ProcessGrid est introuvable ou mal délimitée.'
}
$refreshBody = $mainContent.Substring($refreshStart,$refreshEnd - $refreshStart)
Assert-Check (
    $refreshBody.Contains('$selectedProcessId') -and
    $refreshBody.Contains('$selectedProcessPath') -and
    $refreshBody.Contains('$selectedProcessStartTime') -and
    $refreshBody.Contains('[datetime]$_.StartTime -eq $selectedProcessStartTime') -and
    $refreshBody.Contains('$script:ProcessGrid.SelectedItem = $selectedRow') -and
    $refreshBody.Contains('Update-SelectionActions')
) 'Sélection du processus conservée lorsque PID, chemin et heure de démarrage restent identiques'

# Manual refresh feedback must distinguish a newly started worker from a rejected request.
$refreshButtonStart = $mainContent.IndexOf("(Get-Control 'RefreshProcessesButton').Add_Click({",[System.StringComparison]::Ordinal)
$refreshButtonEnd = $mainContent.IndexOf("(Get-Control 'ProtectSelectedProcessButton').Add_Click({",$refreshButtonStart,[System.StringComparison]::Ordinal)
if (($refreshButtonStart -lt 0) -or ($refreshButtonEnd -le $refreshButtonStart)) {
    throw 'The process refresh button handler could not be located.'
}
$refreshButtonBody = $mainContent.Substring($refreshButtonStart,$refreshButtonEnd-$refreshButtonStart)
Assert-Check (
    $refreshButtonBody.Contains('$previousTask = $script:ScanTask') -and
    $refreshButtonBody.Contains('$null -eq $previousTask -and $null -ne $script:ScanTask') -and
    $refreshButtonBody.Contains('aucune seconde actualisation n’a été lancée')
) 'Retour de l’actualisation cohérent avec le démarrage effectif du worker'

# UI feedback and accessibility regression guards.
Assert-Check (
    $mainContent.Contains('x:Name="VersionText"') -and
    $mainContent.Contains("Get-Control 'VersionText'") -and
    $mainContent.Contains('$versionText.Text = ''VERSION '' + $script:AppVersion')
) 'Badge de version lié à la version applicative'

$selectionActionNames = @(
    'ToggleRuleButton','RemoveRuleButton','RemoveExcludeButton',
    'ProtectSelectedProcessButton','OpenSelectedProcessButton','CopySelectedProcessButton'
)
$disabledSelectionActions = @(
    foreach ($actionName in $selectionActionNames) {
        $buttonPattern = '<Button(?=[^>]*x:Name="' + [regex]::Escape($actionName) + '")(?=[^>]*IsEnabled="False")[^>]*/>'
        if ([regex]::IsMatch($mainContent,$buttonPattern)) { $actionName }
    }
)
Assert-Check ($disabledSelectionActions.Count -eq $selectionActionNames.Count) 'Actions contextuelles désactivées sans sélection initiale'
Assert-Check (
    $mainContent.Contains('function Update-SelectionActions') -and
    $mainContent.Contains('$script:RulesGrid.Add_SelectionChanged') -and
    $mainContent.Contains('$script:ExcludeList.Add_SelectionChanged') -and
    $mainContent.Contains('$script:ProcessGrid.Add_SelectionChanged')
) 'Actions contextuelles réactivées selon la sélection courante'
Assert-Check (
    $mainContent.Contains('Property="IsKeyboardFocused"') -and
    $mainContent.Contains('Property="IsKeyboardFocusWithin"')
) 'États de focus clavier visibles sur les contrôles interactifs'

# Tray scan requests must not report a new scan when one is already in progress.
$trayScanStart = $mainContent.IndexOf('$menuScan.Add_Click({',[System.StringComparison]::Ordinal)
$trayScanEnd = $mainContent.IndexOf('$menuPause.Add_Click({',$trayScanStart,[System.StringComparison]::Ordinal)
if (($trayScanStart -lt 0) -or ($trayScanEnd -le $trayScanStart)) {
    throw 'The tray scan handler could not be located.'
}
$trayScanBody = $mainContent.Substring($trayScanStart,$trayScanEnd - $trayScanStart)
Assert-Check (
    $trayScanBody.Contains('$previousTask = $script:ScanTask') -and
    $trayScanBody.Contains('$null -eq $previousTask -and $null -ne $script:ScanTask')
) 'Retour du menu de notification cohérent avec le démarrage effectif du scan'

# A pause or shutdown must cancel a running worker and reject its snapshot before
# any detection or enforcement can be applied.
Assert-Check (
    $mainContent.Contains('function Cancel-GuardScan') -and
    $mainContent.Contains('$script:ScanCancellation.Cancel()') -and
    $mainContent.Contains('if ($script:DiscardScanResult) { return }') -and
    $mainContent.Contains('$script:ScanCancellation.Dispose()')
) 'Annulation et rejet des snapshots lors de la pause ou de l’arrêt'
Assert-Check (
    $mainContent.Contains('function Test-GuardProcessIdentity') -and
    $mainContent.Contains('if ($expectedStart -eq [datetime]::MaxValue -or $actualStart -eq [datetime]::MaxValue)') -and
    $mainContent.Contains('if (-not (Test-GuardProcessIdentity -Snapshot $Process -CurrentProcess $fresh -ExpectedPath $Path))')
) 'Toute fermeture exige une identité complète et des horodatages lisibles'
$pauseButtonStart = $mainContent.IndexOf("(Get-Control 'PauseResumeButton').Add_Click({",[System.StringComparison]::Ordinal)
$pauseButtonEnd = $mainContent.IndexOf("(Get-Control 'OpenProtectionButton').Add_Click({",$pauseButtonStart,[System.StringComparison]::Ordinal)
$pauseCheckStart = $mainContent.IndexOf('$script:PauseCheck.Add_Click({',[System.StringComparison]::Ordinal)
$pauseCheckEnd = $mainContent.IndexOf('# Tray menu mirrors',$pauseCheckStart,[System.StringComparison]::Ordinal)
$trayPauseStart = $mainContent.IndexOf('$menuPause.Add_Click({',$pauseCheckEnd,[System.StringComparison]::Ordinal)
$trayPauseEnd = $mainContent.IndexOf('$menuGlobal.Add_Click({',$trayPauseStart,[System.StringComparison]::Ordinal)
Assert-Check (
    $pauseButtonStart -ge 0 -and $pauseButtonEnd -gt $pauseButtonStart -and
    $pauseCheckStart -ge 0 -and $pauseCheckEnd -gt $pauseCheckStart -and
    $trayPauseStart -ge 0 -and $trayPauseEnd -gt $trayPauseStart -and
    $mainContent.Substring($pauseButtonStart,$pauseButtonEnd-$pauseButtonStart).Contains('Cancel-GuardScan') -and
    $mainContent.Substring($pauseCheckStart,$pauseCheckEnd-$pauseCheckStart).Contains('Cancel-GuardScan') -and
    $mainContent.Substring($trayPauseStart,$trayPauseEnd-$trayPauseStart).Contains('Cancel-GuardScan')
) 'Les trois commandes pause annulent le scan en cours'
Assert-Check (
    $mainContent.Contains('$menuPause.Checked = $script:MonitoringPaused') -and
    $mainContent.Contains('if ($script:MonitoringPaused) { Cancel-GuardScan }')
) 'Restauration de configuration synchronise le menu et annule une analyse si nécessaire'

# Exercise the real keeper-selection function using detached metadata records.
$parseTokens = $null
$parseErrors = $null
$functionAst = [System.Management.Automation.Language.Parser]::ParseInput(
    $mainContent,[ref]$parseTokens,[ref]$parseErrors
)
$keeperFunctionAst = $functionAst.Find({
    param($node)
    ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
    ($node.Name -eq 'Select-Keeper')
}, $false)
$startTimeFunctionAst = $functionAst.Find({
    param($node)
    ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
    ($node.Name -eq 'Get-ProcessStartTime')
}, $false)
$processPathFunctionAst = $functionAst.Find({
    param($node)
    ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
    ($node.Name -eq 'Get-ProcessPath')
}, $false)
$identityFunctionAst = $functionAst.Find({
    param($node)
    ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
    ($node.Name -eq 'Test-GuardProcessIdentity')
}, $false)
Assert-Check (
    ($null -ne $keeperFunctionAst) -and
    ($null -ne $startTimeFunctionAst) -and
    ($null -ne $processPathFunctionAst) -and
    ($null -ne $identityFunctionAst)
) 'Fonctions de keeper et de validation d’identité extraites pour tests unitaires'
Invoke-Expression $processPathFunctionAst.Extent.Text
Invoke-Expression $startTimeFunctionAst.Extent.Text
Invoke-Expression $identityFunctionAst.Extent.Text
Invoke-Expression $keeperFunctionAst.Extent.Text

$sampleProcesses = @(
    [pscustomobject]@{ Id=42; StartTime=[datetime]'2026-01-03T10:00:00' }
    [pscustomobject]@{ Id=7; StartTime=[datetime]'2026-01-01T10:00:00' }
    [pscustomobject]@{ Id=19; StartTime=[datetime]'2026-01-02T10:00:00' }
)
$script:Options = [pscustomobject]@{ KeepOldestInstance = $true }
$sampleKeeperTable = @{}
$oldest = Select-Keeper -Processes $sampleProcesses -KeeperTable $sampleKeeperTable -Key 'sample'
Assert-Check ($oldest.Id -eq 7) 'Sélection linéaire de l’instance la plus ancienne'

$sampleProcesses[0].StartTime = [datetime]'2026-01-01T10:00:00'
$sampleProcesses[1].StartTime = [datetime]'2026-01-04T10:00:00'
$sampleProcesses[2].StartTime = [datetime]'2026-01-01T10:00:00'
$oldestTie = Select-Keeper -Processes $sampleProcesses -KeeperTable @{} -Key 'tie'
Assert-Check ($oldestTie.Id -eq 19) 'Départage déterministe par PID en cas d’heure identique'

$sampleKeeperTable['sample'] = 42
$retained = Select-Keeper -Processes $sampleProcesses -KeeperTable $sampleKeeperTable -Key 'sample'
Assert-Check ($retained.Id -eq 42) 'Conservation du keeper existant tant qu’il est présent'

$script:Options.KeepOldestInstance = $false
$lowestPid = Select-Keeper -Processes $sampleProcesses -KeeperTable @{} -Key 'lowest'
Assert-Check ($lowestPid.Id -eq 7) 'Sélection linéaire du PID le plus faible lorsque l’option ancienneté est désactivée'
$emptyKeeper = Select-Keeper -Processes @() -KeeperTable @{} -Key 'empty'
Assert-Check ($null -eq $emptyKeeper) 'Absence de keeper pour un groupe vide'

# Strict identity checks are exercised with detached objects only; these tests
# never open, inspect or terminate a real operating-system process.
$identityPath = 'C:\Apps\sample.exe'
$identityStart = [datetime]'2026-03-10T12:30:00'
$identitySnapshot = [pscustomobject]@{
    Id = 42
    Path = $identityPath
    StartTime = $identityStart
}
$matchingCurrentProcess = [pscustomobject]@{
    Id = 42
    StartTime = $identityStart
    MainModule = [pscustomobject]@{ FileName = $identityPath }
}
Assert-Check (
    (Test-GuardProcessIdentity -Snapshot $identitySnapshot -CurrentProcess $matchingCurrentProcess -ExpectedPath $identityPath) -eq $true
) 'Identité acceptée lorsque PID, chemin et heure concordent'

$wrongPidProcess = [pscustomobject]@{
    Id = 43
    StartTime = $identityStart
    MainModule = [pscustomobject]@{ FileName = $identityPath }
}
Assert-Check (
    -not (Test-GuardProcessIdentity -Snapshot $identitySnapshot -CurrentProcess $wrongPidProcess -ExpectedPath $identityPath)
) 'Identité refusée lorsque le PID diffère'

$wrongPathProcess = [pscustomobject]@{
    Id = 42
    StartTime = $identityStart
    MainModule = [pscustomobject]@{ FileName = 'C:\Apps\other.exe' }
}
Assert-Check (
    -not (Test-GuardProcessIdentity -Snapshot $identitySnapshot -CurrentProcess $wrongPathProcess -ExpectedPath $identityPath)
) 'Identité refusée lorsque le chemin diffère'

$wrongStartProcess = [pscustomobject]@{
    Id = 42
    StartTime = $identityStart.AddSeconds(1)
    MainModule = [pscustomobject]@{ FileName = $identityPath }
}
Assert-Check (
    -not (Test-GuardProcessIdentity -Snapshot $identitySnapshot -CurrentProcess $wrongStartProcess -ExpectedPath $identityPath)
) 'Identité refusée lorsque l’heure de démarrage diffère'

$unknownSnapshot = [pscustomobject]@{
    Id = 42
    Path = $identityPath
    StartTime = [datetime]::MaxValue
}
Assert-Check (
    -not (Test-GuardProcessIdentity -Snapshot $unknownSnapshot -CurrentProcess $matchingCurrentProcess -ExpectedPath $identityPath)
) 'Fermeture refusée lorsque l’heure du snapshot est inconnue'

$unknownCurrentProcess = [pscustomobject]@{
    Id = 42
    StartTime = [datetime]::MaxValue
    MainModule = [pscustomobject]@{ FileName = $identityPath }
}
Assert-Check (
    -not (Test-GuardProcessIdentity -Snapshot $identitySnapshot -CurrentProcess $unknownCurrentProcess -ExpectedPath $identityPath)
) 'Fermeture refusée lorsque l’heure actuelle est inconnue'

$unreadablePathProcess = [pscustomobject]@{
    Id = 42
    StartTime = $identityStart
    MainModule = [pscustomobject]@{ FileName = $null }
}
Assert-Check (
    -not (Test-GuardProcessIdentity -Snapshot $identitySnapshot -CurrentProcess $unreadablePathProcess -ExpectedPath $identityPath)
) 'Fermeture refusée lorsque le chemin actuel est illisible'

# Compile the embedded C# process reader with the .NET compiler available to
# Windows PowerShell 5.1. This validates the actual worker source without
# starting a process scan or changing any process state.
$workerSourceMatch = [regex]::Match(
    $mainContent,
    "Add-Type\s+-TypeDefinition\s+@'\r?\n(?<source>.*?)\r?\n'@\s+-Language\s+CSharp",
    [System.Text.RegularExpressions.RegexOptions]::Singleline
)
Assert-Check $workerSourceMatch.Success 'Source C# du lecteur de processus embarquée trouvée'
if ($workerSourceMatch.Success -and -not ('MultiInstanceGuard.Threading.ProcessSnapshotReader' -as [type])) {
    Add-Type -TypeDefinition $workerSourceMatch.Groups['source'].Value -Language CSharp -ErrorAction Stop
}
Assert-Check ($null -ne ('MultiInstanceGuard.Threading.ProcessSnapshotReader' -as [type])) 'Lecteur C# compilé par le compilateur .NET Windows'

# Exercise the C# snapshot builder with synthetic entries. No system process
# enumeration is started, and no real process is opened or terminated.
$snapshotEntries = [MultiInstanceGuard.Threading.ProcessSnapshotEntry[]]@(
    [MultiInstanceGuard.Threading.ProcessSnapshotEntry]::new(21,'zeta','C:\Apps\Tool.exe',[datetime]'2026-03-10T12:00:00')
    [MultiInstanceGuard.Threading.ProcessSnapshotEntry]::new(8,'Alpha','c:\apps\tool.EXE',[datetime]'2026-03-10T11:00:00')
    [MultiInstanceGuard.Threading.ProcessSnapshotEntry]::new(12,'alpha','C:\Apps\Other.exe',[datetime]'2026-03-10T10:00:00')
)
$snapshotCancellation = New-Object System.Threading.CancellationTokenSource
try {
    $syntheticSnapshot = [MultiInstanceGuard.Threading.ProcessSnapshotReader]::BuildSnapshot(
        $snapshotEntries,$snapshotCancellation.Token
    )
    Assert-Check ($syntheticSnapshot.Groups.Count -eq 2) 'Regroupement du snapshot insensible à la casse sur les chemins'
    Assert-Check ($syntheticSnapshot.Groups['C:\Apps\Tool.exe'].Length -eq 2) 'Nombre d’instances correct pour un même exécutable'
    Assert-Check (
        (@($syntheticSnapshot.Entries | ForEach-Object { $_.Id }) -join ',') -eq '8,12,21'
    ) 'Tri stable du snapshot par nom puis PID'
    Assert-Check (
        (@($syntheticSnapshot.Entries | Where-Object { $_.Path -like '*Tool.exe' } | ForEach-Object { $_.Instances } | Sort-Object -Unique) -join ',') -eq '2'
    ) 'Comptage d’instances propagé aux lignes du snapshot'
} finally {
    $snapshotCancellation.Dispose()
}

$cancelledSnapshotSource = New-Object System.Threading.CancellationTokenSource
try {
    $cancelledSnapshotSource.Cancel()
    $cancelledSnapshotRejected = $false
    try {
        [void][MultiInstanceGuard.Threading.ProcessSnapshotReader]::BuildSnapshot(
            $snapshotEntries,$cancelledSnapshotSource.Token
        )
    } catch [System.OperationCanceledException] {
        $cancelledSnapshotRejected = $true
    }
    Assert-Check $cancelledSnapshotRejected 'Constructeur de snapshot annulable avant la fin du regroupement'
} finally {
    $cancelledSnapshotSource.Dispose()
}


Assert-Check (
    $mainContent.Contains('$script:ScanCompletionTimer.Stop()') -and
    $mainContent.Contains('$script:Busy = $false') -and
    $mainContent.Contains('$script:ScanTask = $null')
) 'Nettoyage du worker et des timers pendant l’arrêt'

# Regression guards for safety-critical defaults and process identity checks.
Assert-Check ($mainContent -match '\$script:EnforcementEnabled\s*=\s*\$false') 'Fermeture automatique désactivée par défaut'
Assert-Check ($mainContent -match '\$script:GlobalEnabled\s*=\s*\$false') 'Mode global désactivé par défaut'
Assert-Check (
    $mainContent.Contains('process.Id == excludedProcessId') -and
    $mainContent.Contains('::Start([int]$PID)')
) 'PID du processus applicatif ignoré par le lecteur de snapshot'

$stopStart = $mainContent.IndexOf('function Stop-GuardDuplicate {', [System.StringComparison]::Ordinal)
$stopEnd = $mainContent.IndexOf('function Select-Keeper {', $stopStart, [System.StringComparison]::Ordinal)
Assert-Check (($stopStart -ge 0) -and ($stopEnd -gt $stopStart)) 'Fonction de fermeture isolée trouvée'
$stopBody = $mainContent.Substring($stopStart, $stopEnd - $stopStart)
$lookupIndex = $stopBody.IndexOf('[Diagnostics.Process]::GetProcessById', [System.StringComparison]::Ordinal)
$identityCheckIndex = $stopBody.IndexOf('Test-GuardProcessIdentity', [System.StringComparison]::Ordinal)
$killIndex = $stopBody.IndexOf('$fresh.Kill()', [System.StringComparison]::Ordinal)
Assert-Check (
    ($lookupIndex -ge 0) -and
    ($identityCheckIndex -gt $lookupIndex) -and
    ($killIndex -gt $identityCheckIndex) -and
    $stopBody.Contains('if (-not (Test-GuardProcessIdentity')
) 'Identité complète du processus requise avant Kill()'

# Regression guards for tray callback dispatch and orderly resource cleanup.
Assert-Check (
    $mainContent.Contains('function Queue-UiAction') -and
    $mainContent.Contains('$dispatcher.BeginInvoke($callback') -and
    $mainContent.Contains('Queue-UiAction {')
) 'Actions de la zone de notification envoyées au Dispatcher WPF'
Assert-Check (
    $mainContent.Contains('$script:NotifyIcon.Dispose()') -and
    $mainContent.Contains('$script:TrayMenu.Dispose()')
) 'Ressources de notification libérées explicitement'
Assert-Check (
    $mainContent.Contains('[void]$script:Window.Show()') -and
    $mainContent.Contains('[System.Windows.Threading.Dispatcher]::Run()')
) 'Fenêtre WPF non modale et boucle Dispatcher explicite'

# Pull-request events use the workflow definition from the base branch. Invoke
# installer contracts from this existing Windows PowerShell 5.1 validation job
# so the new installer workflow does not need to exist on main before the PR.
$installerValidationPath = Join-Path $PSScriptRoot 'Validate-Installer.ps1'
if (-not (Test-Path -LiteralPath $installerValidationPath -PathType Leaf)) {
    throw 'tests/Validate-Installer.ps1 was not found.'
}
& $installerValidationPath

foreach ($check in $script:PassedChecks) {
    Write-Host ("[OK] {0}" -f $check) -ForegroundColor Green
}
Write-Host ("Validation statique terminée : {0} contrôle(s) réussi(s)." -f $script:PassedChecks.Count) -ForegroundColor Cyan
Write-Host 'Ces contrôles ne remplacent pas les essais fonctionnels WPF / shell sur Windows.' -ForegroundColor Yellow
