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
Assert-Check (
    $mainContent.Contains('HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}"') -and
    $mainContent.Contains('VerticalAlignment="{TemplateBinding VerticalContentAlignment}"') -and
    $mainContent.Contains('x:Name="AddRuleQuickButton" Content="+ Ajouter un programme à protéger" HorizontalContentAlignment="Left"') -and
    $mainContent.Contains('x:Name="ExportLogQuickButton" Content="Exporter le journal dʼactivité" HorizontalContentAlignment="Left"') -and
    $mainContent.Contains('x:Name="OpenDataFolderButton" Content="Ouvrir le dossier de lʼapplication" HorizontalContentAlignment="Left"')
) 'Template WPF et boutons rapides conservent leur alignement gauche déclaré'
Assert-Check (
    $mainContent.Contains('IsKeyboardFocused') -and
    $mainContent.Contains('StaticResource Focus') -and
    $mainContent.Contains('Property="IsSelected" Value="True"')
) 'États de focus et de sélection visibles dans les styles WPF'
Assert-Check (-not $mainContent.Contains('SelectionTextBrush')) 'Aucune dépendance WPF .NET 4.8 non déclarée introduite'
Assert-Check (
    $mainContent.Contains('VirtualizingPanel.IsVirtualizing') -and
    $mainContent.Contains('VirtualizingPanel.VirtualizationMode')
) 'Virtualisation et recyclage des listes WPF activés'
Assert-Check (
    $mainContent.Contains('function Update-SelectionActionStates') -and
    $mainContent.Contains('Add_SelectionChanged({ Update-SelectionActionStates })')
) 'Actions contextuelles activées selon la sélection'
Assert-Check (
    $mainContent.Contains('RunspaceFactory]::CreateRunspace()') -and
    $mainContent.Contains('$scanPowerShell.BeginInvoke()') -and
    $mainContent.Contains('function Complete-GuardScan') -and
    $mainContent.Contains('function Apply-GuardScanResults')
) 'Collecte des processus asynchrone avec traitement des résultats séparé'
Assert-Check (
    $mainContent.Contains('Stop-GuardDuplicate $item $path') -and
    $mainContent.Contains('function Stop-GuardScanWorker') -and
    $mainContent.Contains('$scanPowerShell.Stop()')
) 'Fermeture de processus reste côté UI et le worker est annulé à la fermeture'
Assert-Check (
    $mainContent.Contains('$script:ScanPollTimer.Interval = [TimeSpan]::FromMilliseconds(150)') -and
    $mainContent.Contains('$script:ScanPollTimer.Start()') -and
    $mainContent.Contains('$script:ScanPollTimer.Stop()')
) 'Résultats asynchrones repris sur le Dispatcher WPF'
$testDocPath = Join-Path $repositoryRoot 'docs/TESTS.md'
$testDocContent = [System.IO.File]::ReadAllText($testDocPath)
Assert-Check (
    $testDocContent.Contains('| Domaine | Vérification | Critère attendu |') -and
    $testDocContent.Contains('| Pause pendant une collecte |') -and
    $testDocContent.Contains('| Recherche du journal |')
) 'Matrice manuelle Windows avec colonnes de critères attendus complète'

Assert-Check (
    $mainContent.Contains('function Format-ActivityLogLine') -and
    $mainContent.Contains('$displayLine -match [regex]::Escape($filter)') -and
    $mainContent.Contains('function Refresh-ActivityLog') -and
    $mainContent.Contains('$script:ActivitySearch.Add_TextChanged({')
) 'Recherche du journal cohérente sur l’heure, le niveau et le message'
Assert-Check (
    $mainContent.Contains('$removedEntries = $true') -and
    $mainContent.Contains('Refresh-ActivityLog -ScrollToEnd')
) 'Vue filtrée reconstruite après rotation pour retirer les anciennes entrées'

Assert-Check (
    $mainContent.Contains('function Set-ScanUiBusy') -and
    $mainContent.Contains('$canStart = (-not $Busy) -and (-not $script:MonitoringPaused)') -and
    $mainContent.Contains('$scanButton.IsEnabled = $canStart') -and
    $mainContent.Contains('$refreshButton.IsEnabled = $canStart')
) 'Commandes de scan désactivées pendant une collecte ou une pause et réactivées ensuite'
$pauseUiStart = $mainContent.IndexOf('function Update-PauseUiState {', [System.StringComparison]::Ordinal)
$pauseUiEnd = $mainContent.IndexOf('function Set-ScanUiBusy {', $pauseUiStart, [System.StringComparison]::Ordinal)
$pauseUiBody = ''
if ($pauseUiStart -ge 0 -and $pauseUiEnd -gt $pauseUiStart) {
    $pauseUiBody = $mainContent.Substring($pauseUiStart, $pauseUiEnd - $pauseUiStart)
}
Assert-Check (
    $pauseUiBody.Contains('$pauseButton.Content = ''Reprendre la surveillance''') -and
    $pauseUiBody.Contains('$pauseButton.Content = ''Mettre en pause''') -and
    $pauseUiBody.Contains('$script:TrayPauseMenu.Text = ''Reprendre la surveillance''') -and
    $pauseUiBody.Contains('$script:TrayPauseMenu.Text = ''Mettre en pause''') -and
    $mainContent.Contains('$script:TrayPauseMenu = $menuPause') -and
    $mainContent.Contains('Update-PauseUiState')
) 'Libellés Pause/Reprendre synchronisés dans la fenêtre et la zone de notification'
$workerStart = $mainContent.IndexOf('$workerScript = @''', [System.StringComparison]::Ordinal)
$workerEnd = -1
if ($workerStart -ge 0) {
    $workerEnd = $mainContent.IndexOf("'@", $workerStart, [System.StringComparison]::Ordinal)
}
$workerBody = ''
if ($workerStart -ge 0 -and $workerEnd -gt $workerStart) {
    $workerBody = $mainContent.Substring($workerStart, $workerEnd - $workerStart)
}
Assert-Check (
    $workerBody.Contains('[Diagnostics.Process]::GetProcesses()') -and
    $workerBody.Contains('MainModule.FileName') -and
    $workerBody.Contains('Id = [int]$proc.Id') -and
    $workerBody.Contains('Name = $name') -and
    $workerBody.Contains('Path = $path') -and
    $workerBody.Contains('StartTime = $startTime') -and
    -not $workerBody.Contains('Stop-GuardDuplicate') -and
    -not $workerBody.Contains('Add-Log') -and
    -not $workerBody.Contains('Refresh-ProcessGrid')
) 'Worker limité à la collecte des métadonnées sans effet de bord UI ou fermeture'
Assert-Check (
    $mainContent.Contains('function Get-ProcessPath') -and
    $mainContent.Contains('$Process.MainModule.FileName') -and
    $mainContent.Contains('function Get-ProcessStartTime') -and
    $mainContent.Contains('Get-ProcessStartTime $_')
) 'Sémantique du chemin et du démarrage conservée pour la sélection du keeper'
Assert-Check (
    $mainContent.Contains('$cancelledByPause -or $script:MonitoringPaused') -and
    $mainContent.Contains('$script:ScanCancelledByPause = $true') -and
    $mainContent.Contains('Stop-GuardScanWorker')
) 'Pause pendant une collecte invalide aussi les résultats manuels et automatiques'
$completeStart = $mainContent.IndexOf('function Complete-GuardScan {', [System.StringComparison]::Ordinal)
$completeEnd = $mainContent.IndexOf('function Apply-GuardScanResults {', $completeStart, [System.StringComparison]::Ordinal)
$completeBody = ''
if ($completeStart -ge 0 -and $completeEnd -gt $completeStart) {
    $completeBody = $mainContent.Substring($completeStart, $completeEnd - $completeStart)
}
$pauseCaptureIndex = $completeBody.IndexOf('$cancelledByPause = [bool]$script:ScanCancelledByPause', [System.StringComparison]::Ordinal)
$pauseResetIndex = $completeBody.IndexOf('$script:ScanCancelledByPause = $false', [System.StringComparison]::Ordinal)
$pauseApplyGuardIndex = $completeBody.IndexOf('if ($cancelledByPause -or $script:MonitoringPaused)', [System.StringComparison]::Ordinal)
Assert-Check (
    ($pauseCaptureIndex -ge 0) -and
    ($pauseResetIndex -gt $pauseCaptureIndex) -and
    ($pauseApplyGuardIndex -gt $pauseResetIndex)
) 'Annulation par pause conservée même si la surveillance reprend avant la fin du worker'
Assert-Check (
    $mainContent.Contains('try { [void](Invoke-GuardScan) }') -and
    $mainContent.Contains("if (Invoke-GuardScan -Manual)")
) 'Appels de scan asynchrone consommés sans sortie parasite et contrôlés en manuel'
Assert-Check (
    $mainContent.Contains('$selectedProcessId = [int]$script:ProcessGrid.SelectedItem.PID') -and
    $mainContent.Contains('$selectedProcessPath = [string]$script:ProcessGrid.SelectedItem.Path') -and
    $mainContent.Contains('$selectedProcessStartTime = [datetime]$script:ProcessGrid.SelectedItem.StartTime') -and
    $mainContent.Contains('([datetime]$_.StartTime -eq $selectedProcessStartTime)') -and
    $mainContent.Contains('[string]::Equals([string]$_.Path,$selectedProcessPath') -and
    $mainContent.Contains('$script:ProcessGrid.SelectedItem = $selectedRow')
) 'Sélection conservée uniquement si le PID, le chemin et la date de démarrage correspondent'
Assert-Check (
    $mainContent.Contains('[datetime]$script:ProcessGrid.SelectedItem.StartTime -eq [datetime]::MaxValue') -and
    $mainContent.Contains('if ($selectedProcessStartTime -eq [datetime]::MaxValue)') -and
    $mainContent.Contains('([datetime]$_.StartTime -ne [datetime]::MaxValue)')
) 'Sélection non restaurée lorsqu’une identité de processus ne possède pas d’heure de démarrage fiable'
Assert-Check (
    $mainContent.Contains('$rowsChanged = ($existingRows.Count -ne $rows.Count)') -and
    $mainContent.Contains('([datetime]$oldRow.StartTime -ne [datetime]$newRow.StartTime)') -and
    $mainContent.Contains('StartTime = $item.StartTime') -and
    $mainContent.Contains('if ($rowsChanged) {')
) 'Tableau de processus non reconstruit si les données, dont l’identité de l’instance, sont inchangées'
Assert-Check (
    $mainContent.Contains('AutomationProperties.Name="Liste des programmes protégés"') -and
    $mainContent.Contains('AutomationProperties.Name="Explorateur des processus Windows"') -and
    $mainContent.Contains('AutomationProperties.Name="Journal des événements"')
) 'Noms accessibles définis pour les listes et tableaux principaux'
Assert-Check (
    $mainContent.Contains('x:Name="RulesEmptyState"') -and
    $mainContent.Contains('x:Name="ExclusionsEmptyState"') -and
    $mainContent.Contains('x:Name="ProcessesEmptyState"') -and
    $mainContent.Contains('x:Name="ActivityEmptyState"') -and
    $mainContent.Contains('Visibility]::Visible') -and
    $mainContent.Contains('Visibility]::Collapsed')
) 'États vides explicites présents et gérés par l’interface'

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

$keeperStart = $mainContent.IndexOf('function Select-Keeper {', [System.StringComparison]::Ordinal)
$keeperEnd = $mainContent.IndexOf('function Refresh-Dashboard {', $keeperStart, [System.StringComparison]::Ordinal)
$keeperBody = ''
if ($keeperStart -ge 0 -and $keeperEnd -gt $keeperStart) {
    $keeperBody = $mainContent.Substring($keeperStart, $keeperEnd - $keeperStart)
}
Assert-Check (
    $mainContent.Contains('function Set-KeeperIdentity') -and
    $keeperBody.Contains('$storedIdentity.Id') -and
    $keeperBody.Contains('$storedIdentity.Path') -and
    $keeperBody.Contains('$storedIdentity.StartTime') -and
    $keeperBody.Contains('([datetime]$_.StartTime -eq $storedStartTime)') -and
    $keeperBody.Contains('[string]::Equals([string]$_.Path,[string]$storedIdentity.Path') -and
    -not $keeperBody.Contains('$keeperId = $KeeperTable[$Key]') -and
    $mainContent.Contains('Set-KeeperIdentity -KeeperTable $script:GlobalKeepers') -and
    $mainContent.Contains('Set-KeeperIdentity -KeeperTable $script:Keepers')
) 'Identité keeper vérifiée par PID, chemin et heure de démarrage ; PID seul jamais réutilisé'

# Regression guards for safety-critical defaults and process identity checks.
Assert-Check ($mainContent -match '\$script:EnforcementEnabled\s*=\s*\$false') 'Fermeture automatique désactivée par défaut'
Assert-Check ($mainContent -match '\$script:GlobalEnabled\s*=\s*\$false') 'Mode global désactivé par défaut'
Assert-Check (
    ($mainContent -match "\`$script:AppVersion\s*=\s*'(?<version>[^']+)'") -and
    $mainContent.Contains(('TextBlock Text="VERSION ' + $Matches['version'] + '"'))
) 'Version affichée dans l’en-tête alignée sur la version applicative'
Assert-Check ($mainContent -match '\$proc\.Id\s+-eq\s+\$PID') 'PID du processus applicatif ignoré pendant le scan'

$stopStart = $mainContent.IndexOf('function Stop-GuardDuplicate {', [System.StringComparison]::Ordinal)
$stopEnd = $mainContent.IndexOf('function Select-Keeper {', $stopStart, [System.StringComparison]::Ordinal)
Assert-Check (($stopStart -ge 0) -and ($stopEnd -gt $stopStart)) 'Fonction de fermeture isolée trouvée'
$stopBody = $mainContent.Substring($stopStart, $stopEnd - $stopStart)
$lookupIndex = $stopBody.IndexOf('[Diagnostics.Process]::GetProcessById', [System.StringComparison]::Ordinal)
$pathCheckIndex = $stopBody.IndexOf('[string]::Equals($freshPath,$Path', [System.StringComparison]::Ordinal)
$startTimeCheckIndex = $stopBody.IndexOf('$expectedStart', [System.StringComparison]::Ordinal)
$unknownStartGuardIndex = $stopBody.IndexOf('$expectedStart -eq [datetime]::MaxValue -or $actualStart -eq [datetime]::MaxValue', [System.StringComparison]::Ordinal)
$startTimeMatchIndex = $stopBody.IndexOf('if ($expectedStart -ne $actualStart)', [System.StringComparison]::Ordinal)
$killIndex = $stopBody.IndexOf('$fresh.Kill()', [System.StringComparison]::Ordinal)
Assert-Check (
    ($lookupIndex -ge 0) -and
    ($pathCheckIndex -gt $lookupIndex) -and
    ($startTimeCheckIndex -gt $pathCheckIndex) -and
    ($unknownStartGuardIndex -gt $startTimeCheckIndex) -and
    ($startTimeMatchIndex -gt $unknownStartGuardIndex) -and
    ($killIndex -gt $startTimeMatchIndex)
) 'Identité complète du processus requise avant Kill() ; heure inconnue bloquée'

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
