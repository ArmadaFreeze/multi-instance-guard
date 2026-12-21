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

# Unsafe BAT launchers were removed because bare powershell.exe lookup can
# select a lookalike from the current directory or PATH before application code
# can validate the trusted system directory.
$obsoleteBatchLauncherNames = @(
    'Launch-MultiInstanceGuard.bat',
    'Install-MultiInstanceGuard.bat',
    'Uninstall-MultiInstanceGuard.bat'
)
$obsoleteBatchLaunchersAbsent = $true
foreach ($obsoleteBatchLauncherName in $obsoleteBatchLauncherNames) {
    if (Test-Path -LiteralPath (Join-Path $repositoryRoot $obsoleteBatchLauncherName) -PathType Leaf) {
        $obsoleteBatchLaunchersAbsent = $false
    }
}
Assert-Check $obsoleteBatchLaunchersAbsent 'Aucun ancien lanceur BAT potentiellement détournable n’est distribué'

$launcherReadmePath = Join-Path $repositoryRoot 'README.md'
$launcherReadmeTextPath = Join-Path $repositoryRoot 'README.txt'
$launcherInstallGuidePath = Join-Path $repositoryRoot 'docs/INSTALLATION.md'
$launcherDocumentationValid = (
    (Test-Path -LiteralPath $launcherReadmePath -PathType Leaf) -and
    (Test-Path -LiteralPath $launcherReadmeTextPath -PathType Leaf) -and
    (Test-Path -LiteralPath $launcherInstallGuidePath -PathType Leaf)
)
if ($launcherDocumentationValid) {
    $launcherReadmeContent = [System.IO.File]::ReadAllText($launcherReadmePath)
    $launcherReadmeTextContent = [System.IO.File]::ReadAllText($launcherReadmeTextPath)
    $launcherGuideContent = [System.IO.File]::ReadAllText($launcherInstallGuidePath)
    $launcherDocumentationValid = (
        $launcherReadmeContent.Contains('Windows PowerShell 5.1') -and
        $launcherReadmeContent.Contains('menu Démarrer') -and
        $launcherReadmeTextContent.Contains('Windows PowerShell 5.1') -and
        $launcherReadmeTextContent.Contains('menu Démarrer') -and
        $launcherGuideContent.Contains('Windows PowerShell 5.1') -and
        $launcherGuideContent.Contains('chemin complet')
    )
}
Assert-Check $launcherDocumentationValid 'Les guides documentent l’exécution des scripts depuis Windows PowerShell 5.1 ouvert depuis le menu Démarrer'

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

# Keep the application label and generated EXE metadata aligned with the
# single application-version constant so release updates cannot drift silently.
$appVersionMatches = [regex]::Matches(
    $mainContent,
    '(?m)^\$script:AppVersion\s*=\s*''(?<version>\d+\.\d+\.\d+)'''
)
Assert-Check ($appVersionMatches.Count -eq 1) 'Une seule constante AppVersion existe'
$appVersion = $appVersionMatches[0].Groups['version'].Value
$displayVersionMatch = [regex]::Match(
    $xamlMatch.Groups['xml'].Value,
    'Text="VERSION (?<version>[^"]+)"'
)
Assert-Check (
    $displayVersionMatch.Success -and
    $displayVersionMatch.Groups['version'].Value -eq $appVersion
) 'Version affichée dans le bandeau WPF cohérente avec AppVersion'
$buildScriptPath = Join-Path $repositoryRoot 'Build-EXE.ps1'
$buildContent = [System.IO.File]::ReadAllText($buildScriptPath)
$exeVersionMatches = [regex]::Matches(
    $buildContent,
    '-version\s+''(?<version>\d+\.\d+\.\d+\.\d+)'''
)
Assert-Check (
    $exeVersionMatches.Count -eq 2 -and
    $exeVersionMatches[0].Groups['version'].Value -eq ($appVersion + '.0') -and
    $exeVersionMatches[1].Groups['version'].Value -eq ($appVersion + '.0')
) 'Métadonnées des deux variantes PS2EXE cohérentes avec AppVersion'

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


# Process explorer refreshes must preserve only the same full process identity.
$processGridStart = $mainContent.IndexOf('function Refresh-ProcessGrid {',[System.StringComparison]::Ordinal)
$processGridEnd = $mainContent.IndexOf('function Invoke-GuardScan {',$processGridStart,[System.StringComparison]::Ordinal)
Assert-Check (($processGridStart -ge 0) -and ($processGridEnd -gt $processGridStart)) 'Rafraîchissement de la grille des processus trouvé'
$processGridBody = $mainContent.Substring($processGridStart,$processGridEnd - $processGridStart)
$selectionCapture = $processGridBody.IndexOf('$selectedProcessId = [int]$script:ProcessGrid.SelectedItem.PID',[System.StringComparison]::Ordinal)
$itemsSourceReset = $processGridBody.IndexOf('$script:ProcessGrid.ItemsSource = $null',[System.StringComparison]::Ordinal)
$selectionRestore = $processGridBody.IndexOf('$script:ProcessGrid.SelectedItem = $selectedRow',[System.StringComparison]::Ordinal)
$selectionIdentityStart = $mainContent.IndexOf('function Test-ProcessSelectionIdentity {',[System.StringComparison]::Ordinal)
$keeperIdentityStart = $mainContent.IndexOf('function Test-KeeperProcessIdentity {',$selectionIdentityStart,[System.StringComparison]::Ordinal)
$selectionIdentityBody = if ($selectionIdentityStart -ge 0 -and $keeperIdentityStart -gt $selectionIdentityStart) {
    $mainContent.Substring($selectionIdentityStart,$keeperIdentityStart - $selectionIdentityStart)
} else {
    ''
}
Assert-Check (
    $selectionIdentityBody.Contains('$ExpectedId -le 0 -or $ExpectedId -ne $ActualId') -and
    $selectionIdentityBody.Contains('Test-ProcessIdentity -ExpectedPath $ExpectedPath -ActualPath $ActualPath') -and
    $processGridBody.Contains('Test-ProcessSelectionIdentity -ExpectedId $selectedProcessId') -and
    $processGridBody.Contains('$selectedProcessStartTime -ne [datetime]::MaxValue') -and
    $processGridBody.Contains('StartTime = $proc.StartTime') -and
    $mainContent.Contains('StartTime = $item.StartTime')
) 'La sélection délègue à une décision d’identité pure exigeant PID, chemin et heure de démarrage vérifiables'

# Keyboard accessibility, actionable selection states and list scalability.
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
Assert-Check ($disabledSelectionActions.Count -eq $selectionActionNames.Count) 'Les six actions contextuelles sont désactivées tant qu’aucune sélection valide n’existe'
Assert-Check (
    $mainContent.Contains('function Update-SelectionActions') -and
    $mainContent.Contains('$script:RulesGrid.Add_SelectionChanged') -and
    $mainContent.Contains('$script:ExcludeList.Add_SelectionChanged') -and
    $mainContent.Contains('$script:ProcessGrid.Add_SelectionChanged') -and
    $mainContent.Contains('$protectButton.IsEnabled = ($hasProcessSelection -and -not $alreadyProtected)') -and
    $mainContent.Contains("'Déjà dans les règles'")
) 'Disponibilité des actions synchronisée avec la sélection et les règles existantes'
Assert-Check (
    $mainContent.Contains('EnableRowVirtualization') -and
    $mainContent.Contains('EnableColumnVirtualization') -and
    $mainContent.Contains('VirtualizingPanel.IsVirtualizing" Value="True"') -and
    $mainContent.Contains('VirtualizingPanel.VirtualizationMode" Value="Recycling"') -and
    $mainContent.Contains('ScrollViewer.CanContentScroll" Value="True"')
) 'Tableaux et listes virtualisés avec recyclage des conteneurs'
Assert-Check (
    $mainContent.Contains('Property="IsKeyboardFocused"') -and
    $mainContent.Contains('Property="IsKeyboardFocusWithin"') -and
    $mainContent.Contains('x:Key="Focus"')
) 'États de focus clavier visibles sur boutons, champs, lignes et listes'
Assert-Check (
    $xamlMatch.Groups['xml'].Value.Contains('AutomationProperties.Name="Recherche dans les programmes protégés"') -and
    $xamlMatch.Groups['xml'].Value.Contains('AutomationProperties.Name="Liste des règles de protection"') -and
    $xamlMatch.Groups['xml'].Value.Contains('AutomationProperties.Name="Liste des exclusions du mode global"') -and
    $xamlMatch.Groups['xml'].Value.Contains('AutomationProperties.Name="Recherche dans les processus"') -and
    $xamlMatch.Groups['xml'].Value.Contains('AutomationProperties.Name="Liste des processus en cours"') -and
    $xamlMatch.Groups['xml'].Value.Contains('AutomationProperties.Name="Recherche dans le journal d’activité"') -and
    $xamlMatch.Groups['xml'].Value.Contains('AutomationProperties.Name="Journal d’activité"')
) 'Noms accessibles présents sur les principaux champs et vues de listes'
Assert-Check (
    $xamlMatch.Groups['xml'].Value.Contains('x:Name="VersionText"') -and
    $mainContent.Contains('$versionText.Text = ''VERSION '' + $script:AppVersion')
) 'Badge de version lié à la constante applicative'

# Empty-state text must track each filtered list rather than showing a blank panel.
Assert-Check (
    $xamlMatch.Groups['xml'].Value.Contains('x:Name="RulesEmptyState"') -and
    $xamlMatch.Groups['xml'].Value.Contains('x:Name="ExclusionsEmptyState"') -and
    $xamlMatch.Groups['xml'].Value.Contains('x:Name="ProcessesEmptyState"') -and
    $xamlMatch.Groups['xml'].Value.Contains('x:Name="ActivityEmptyState"') -and
    $mainContent.Contains("'Aucun programme ne correspond à cette recherche.'") -and
    $mainContent.Contains("'Aucun processus ne correspond à cette recherche.'") -and
    $mainContent.Contains('function Update-ActivityEmptyState') -and
    $mainContent.Contains("'Aucun événement ne correspond à cette recherche.'")
) 'États vides explicites pour règles, exclusions, processus et journal'

# Every refresh must update its empty-state overlay and refresh action availability.
$ruleRefreshStart = $mainContent.IndexOf('function Refresh-RuleList {',[System.StringComparison]::Ordinal)
$exclusionRefreshStart = $mainContent.IndexOf('function Refresh-ExclusionList {',$ruleRefreshStart,[System.StringComparison]::Ordinal)
$processRefreshStart = $mainContent.IndexOf('function Refresh-ProcessGrid {',$exclusionRefreshStart,[System.StringComparison]::Ordinal)
$scanStart = $mainContent.IndexOf('function Invoke-GuardScan {',$processRefreshStart,[System.StringComparison]::Ordinal)
$ruleRefreshBody = $mainContent.Substring($ruleRefreshStart,$exclusionRefreshStart - $ruleRefreshStart)
$exclusionRefreshBody = $mainContent.Substring($exclusionRefreshStart,$processRefreshStart - $exclusionRefreshStart)
$processRefreshBody = $mainContent.Substring($processRefreshStart,$scanStart - $processRefreshStart)
Assert-Check (
    $ruleRefreshBody.Contains("Get-Control 'RulesEmptyState'") -and
    $ruleRefreshBody.Contains('[System.Windows.Visibility]::Visible') -and
    $ruleRefreshBody.Contains('[System.Windows.Visibility]::Collapsed') -and
    $ruleRefreshBody.Contains('Update-SelectionActions') -and
    $exclusionRefreshBody.Contains("Get-Control 'ExclusionsEmptyState'") -and
    $exclusionRefreshBody.Contains('[System.Windows.Visibility]::Visible') -and
    $exclusionRefreshBody.Contains('[System.Windows.Visibility]::Collapsed') -and
    $exclusionRefreshBody.Contains('Update-SelectionActions') -and
    $processRefreshBody.Contains("Get-Control 'ProcessesEmptyState'") -and
    $processRefreshBody.Contains('[System.Windows.Visibility]::Visible') -and
    $processRefreshBody.Contains('[System.Windows.Visibility]::Collapsed') -and
    $processRefreshBody.Contains('Update-SelectionActions')
) 'Chaque actualisation synchronise l’état vide et les actions contextuelles'

$activityStateStart = $mainContent.IndexOf('function Update-ActivityEmptyState {',[System.StringComparison]::Ordinal)
$saveConfigurationStart = $mainContent.IndexOf('function Save-Configuration {',$activityStateStart,[System.StringComparison]::Ordinal)
$activityStateBody = $mainContent.Substring($activityStateStart,$saveConfigurationStart - $activityStateStart)
$activityFilterStart = $mainContent.IndexOf('$script:ActivitySearch.Add_TextChanged({',[System.StringComparison]::Ordinal)
$activityFilterEnd = $mainContent.IndexOf('})',$activityFilterStart,[System.StringComparison]::Ordinal)
$activityFilterBody = $mainContent.Substring($activityFilterStart,$activityFilterEnd - $activityFilterStart)
$logListInitStart = $mainContent.IndexOf('$script:LogBox = Get-Control ''LogBox''',[System.StringComparison]::Ordinal)
$logListTimerStart = $mainContent.IndexOf('$script:Timer = New-Object System.Windows.Threading.DispatcherTimer',$logListInitStart,[System.StringComparison]::Ordinal)
$logListInitBody = $mainContent.Substring($logListInitStart,$logListTimerStart - $logListInitStart)
Assert-Check (
    $activityStateBody.Contains('[System.Windows.Visibility]::Visible') -and
    $activityStateBody.Contains('[System.Windows.Visibility]::Collapsed') -and
    $activityFilterBody.Contains('Update-ActivityEmptyState') -and
    $logListInitBody.Contains('Update-ActivityEmptyState')
) 'L’état vide du journal suit les recherches et l’initialisation'
Assert-Check (
    [regex]::Matches($xamlMatch.Groups['xml'].Value,'x:Name="(?:RulesEmptyState|ExclusionsEmptyState|ProcessesEmptyState|ActivityEmptyState)"[^>]*IsHitTestVisible="False"').Count -eq 4
) 'Les messages d’état vide ne bloquent pas les interactions avec les listes'

# The user must receive a visible, accessible progress cue while the existing
# background inventory is active, and that cue must clear on every completion.
$invokeScanStart = $mainContent.IndexOf('function Invoke-GuardScan {',[System.StringComparison]::Ordinal)
$completeScanStart = $mainContent.IndexOf('function Complete-GuardScan {',$invokeScanStart,[System.StringComparison]::Ordinal)
$stopScanStart = $mainContent.IndexOf('function Stop-GuardScan {',$completeScanStart,[System.StringComparison]::Ordinal)
$invokeScanBody = $mainContent.Substring($invokeScanStart,$completeScanStart - $invokeScanStart)
$completeScanBody = $mainContent.Substring($completeScanStart,$stopScanStart - $completeScanStart)
Assert-Check (
    $xamlMatch.Groups['xml'].Value.Contains('x:Name="ScanProgress"') -and
    $xamlMatch.Groups['xml'].Value.Contains('AutomationProperties.Name="Inventaire des processus en cours"') -and
    $xamlMatch.Groups['xml'].Value.Contains('IsIndeterminate="True"')
) 'Indicateur d’inventaire accessible présent dans le bandeau inférieur'
Assert-Check (
    $invokeScanBody.Contains('$script:ScanAsyncResult = $powerShell.BeginInvoke()') -and
    $invokeScanBody.Contains("(Get-Control 'ScanProgress').Visibility = [System.Windows.Visibility]::Visible") -and
    $invokeScanBody.Contains("(Get-Control 'ScanProgress').Visibility = [System.Windows.Visibility]::Collapsed")
) 'L’indicateur de progression apparaît au démarrage et disparaît si le worker ne démarre pas'
Assert-Check (
    $completeScanBody.Contains("(Get-Control 'ScanProgress').Visibility = [System.Windows.Visibility]::Collapsed") -and
    $completeScanBody.Contains('finally {')
) 'L’indicateur de progression est masqué dans le finally du scan'

# Regression guards for safety-critical defaults and process identity checks.
Assert-Check ($mainContent -match '\$script:EnforcementEnabled\s*=\s*\$false') 'Fermeture automatique désactivée par défaut'
Assert-Check ($mainContent -match '\$script:GlobalEnabled\s*=\s*\$false') 'Mode global désactivé par défaut'
Assert-Check ($mainContent -match '\$process\.Id\s+-eq\s+\$ExcludedProcessId' -and $mainContent -match '\$powerShell\.AddArgument\(\[int\]\$PID\)') 'PID du processus applicatif transmis et exclu dans le worker'

$systemDirectoryAssignment = $mainContent.IndexOf('$script:SystemDirectory = [string][System.Environment]::SystemDirectory', [System.StringComparison]::Ordinal)
$systemDirectoryValidation = $mainContent.IndexOf('if ([string]::IsNullOrWhiteSpace($script:SystemDirectory) -or -not [IO.Path]::IsPathRooted($script:SystemDirectory)', $systemDirectoryAssignment, [System.StringComparison]::Ordinal)
$windowsRootAssignment = $mainContent.IndexOf('$script:WindowsRoot = [IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($script:SystemDirectory))', $systemDirectoryValidation, [System.StringComparison]::Ordinal)
Assert-Check (
    $systemDirectoryAssignment -ge 0 -and
    $systemDirectoryValidation -gt $systemDirectoryAssignment -and
    $windowsRootAssignment -gt $systemDirectoryValidation -and
    -not $mainContent.Contains('$script:WindowsRoot = [IO.Path]::GetFullPath($env:WINDIR)')
) 'La racine Windows protégée dérive du dossier système validé par l’API Windows, pas de WINDIR'

$elevationRelaunchStart = $mainContent.IndexOf('if (-not $isAdministrator -or -not $isSta) {',[System.StringComparison]::Ordinal)
$elevationRelaunchEnd = $mainContent.IndexOf('Add-Type -AssemblyName PresentationFramework',$elevationRelaunchStart,[System.StringComparison]::Ordinal)
$elevationRelaunchBody = if ($elevationRelaunchStart -ge 0 -and $elevationRelaunchEnd -gt $elevationRelaunchStart) {
    $mainContent.Substring($elevationRelaunchStart,$elevationRelaunchEnd - $elevationRelaunchStart)
} else { [string]::Empty }
Assert-Check (
    $elevationRelaunchBody.Contains('$systemDirectory = [string][System.Environment]::SystemDirectory') -and
    $elevationRelaunchBody.Contains('$trustedPowerShellExe = Join-Path $systemDirectory ''WindowsPowerShell\v1.0\powershell.exe''') -and
    $elevationRelaunchBody.Contains('Test-Path -LiteralPath $trustedPowerShellExe -PathType Leaf') -and
    $elevationRelaunchBody.Contains('Start-Process @launchParams') -and
    -not $elevationRelaunchBody.Contains('Join-Path $PSHOME')
) 'Le redémarrage UAC PowerShell utilise le chemin absolu résolu depuis SystemDirectory, jamais PSHOME'
Assert-Check (
    $mainContent.Contains('$powershellExe = Get-WindowsSystemExecutablePath -FileName ''powershell.exe''') -and
    -not $mainContent.Contains('$powershellExe = Join-Path $PSHOME ''powershell.exe''') -and
    $mainContent.Contains('$taskRun = ''"{0}" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "{1}" -StartMinimized'' -f $powershellExe, $appPath')
) 'La tâche de démarrage utilise le chemin PowerShell absolu du répertoire système'

$stopStart = $mainContent.IndexOf('function Stop-GuardDuplicate {', [System.StringComparison]::Ordinal)
$stopEnd = $mainContent.IndexOf('function Select-Keeper {', $stopStart, [System.StringComparison]::Ordinal)
Assert-Check (($stopStart -ge 0) -and ($stopEnd -gt $stopStart)) 'Fonction de fermeture isolée trouvée'
$stopBody = $mainContent.Substring($stopStart, $stopEnd - $stopStart)
$openHandleIndex = $stopBody.IndexOf('OpenProcessForTermination', [System.StringComparison]::Ordinal)
$identityReadIndex = $stopBody.IndexOf('TryGetProcessIdentity', [System.StringComparison]::Ordinal)
$criticalCheckIndex = $stopBody.IndexOf('Test-WindowsCriticalProcess -ProcessHandle $targetHandle', [System.StringComparison]::Ordinal)
$criticalFailureCatchIndex = $stopBody.IndexOf('} catch {', $criticalCheckIndex, [System.StringComparison]::Ordinal)
$criticalFailureReturnIndex = $stopBody.IndexOf('return', $criticalFailureCatchIndex, [System.StringComparison]::Ordinal)
$guardCallIndex = $stopBody.IndexOf('Get-GuardTerminationBlockReason', [System.StringComparison]::Ordinal)
$blockIndex = $stopBody.IndexOf('if ($blockReason)', [System.StringComparison]::Ordinal)
$killIndex = $stopBody.IndexOf('TerminateProcessOnHandle', [System.StringComparison]::Ordinal)
$closeHandleIndex = $stopBody.IndexOf('CloseProcessHandle($targetHandle)', [System.StringComparison]::Ordinal)
$guardFunctionIndex = $mainContent.IndexOf('function Get-GuardTerminationBlockReason {', [System.StringComparison]::Ordinal)
$guardFailClosed = (
    $mainContent.Contains('$ExpectedId -eq $ApplicationId -or $ActualId -eq $ApplicationId') -and
    $mainContent.Contains('[string]::IsNullOrWhiteSpace($ExpectedPath)') -and
    $mainContent.Contains('[string]::IsNullOrWhiteSpace($ActualPath)') -and
    $mainContent.Contains('$ExpectedId -ne $ActualId') -and
    $mainContent.Contains('$ExpectedStartTime -eq [datetime]::MaxValue') -and
    $mainContent.Contains('$ActualStartTime -eq [datetime]::MaxValue') -and
    $mainContent.Contains('$ExpectedPath.StartsWith($WindowsRoot,[StringComparison]::OrdinalIgnoreCase)') -and
    $mainContent.Contains('$ActualPath.StartsWith($WindowsRoot,[StringComparison]::OrdinalIgnoreCase)') -and
    $mainContent.Contains('$ApplicationImagePath') -and
    $mainContent.Contains('$RequireApplicationImagePath -and [string]::IsNullOrWhiteSpace($ApplicationImagePath)') -and
    $mainContent.Contains('$script:ApplicationExecutableIdentityRequired = -not (') -and
    $mainContent.Contains('(Test-Path -LiteralPath $script:ApplicationScriptPath)')
)
Assert-Check (
    $stopBody.Contains('-RequireApplicationImagePath $script:ApplicationExecutableIdentityRequired')
) 'Politique de chemin EXE compilé transmise à la décision de fermeture'

$nativeCriticalStart = $mainContent.IndexOf('function Test-WindowsCriticalProcess {', [System.StringComparison]::Ordinal)
$nativeCriticalEnd = $mainContent.IndexOf('function Get-GuardTerminationBlockReason {', $nativeCriticalStart, [System.StringComparison]::Ordinal)
$nativeCriticalBody = if ($nativeCriticalStart -ge 0 -and $nativeCriticalEnd -gt $nativeCriticalStart) {
    $mainContent.Substring($nativeCriticalStart,$nativeCriticalEnd - $nativeCriticalStart)
} else { '' }
Assert-Check (
    $mainContent.Contains('IsProcessCritical') -and
    $nativeCriticalBody.Contains('[MultiInstanceGuard.NativeProcessSafety]::IsProcessCritical') -and
    $nativeCriticalBody.Contains('$ProcessHandle') -and
    $nativeCriticalBody.Contains('GetLastWin32Error') -and
    $nativeCriticalBody.Contains('throw') -and
    -not $nativeCriticalBody.Contains('[IntPtr]$Process.Handle')
) 'API Windows IsProcessCritical interrogée sur le handle natif vérifié, toute erreur bloque la fermeture'

Assert-Check (
    $mainContent.Contains('PROCESS_QUERY_LIMITED_INFORMATION = 0x1000') -and
    $mainContent.Contains('PROCESS_TERMINATE = 0x0001') -and
    $mainContent.Contains('PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE') -and
    $mainContent.Contains('QueryFullProcessImageNameW') -and
    $mainContent.Contains('GetProcessTimes') -and
    $mainContent.Contains('DateTime.FromFileTime(fileTime)') -and
    -not $mainContent.Contains('DateTime.FromFileTimeUtc(fileTime)') -and
    $mainContent.Contains('error = 13; // ERROR_INVALID_DATA') -and
    $mainContent.Contains('OpenProcessForTermination') -and
    $mainContent.Contains('TryGetProcessIdentity') -and
    $mainContent.Contains('TerminateProcessOnHandle') -and
    $mainContent.Contains('CloseProcessHandle')
) 'Handle cible limité aux droits QueryLimitedInformation/Terminate et identité PID/chemin/création liée au handle'

$keeperWaitChecks = ([regex]::Matches(
    $stopBody,
    [regex]::Escape('Test-NativeProcessHandleRunning -ProcessHandle $KeeperHandle')
)).Count
Assert-Check (
    $mainContent.Contains('SYNCHRONIZE = 0x00100000') -and
    $mainContent.Contains('WAIT_OBJECT_0 = 0x00000000') -and
    $mainContent.Contains('WAIT_TIMEOUT = 0x00000102') -and
    $mainContent.Contains('WaitForSingleObject') -and
    $mainContent.Contains('OpenProcessForVerification') -and
    $mainContent.Contains('TryIsProcessRunning') -and
    $mainContent.Contains('function Get-VerifiedKeeperHandle') -and
    $mainContent.Contains('function Test-NativeProcessHandleRunning') -and
    $keeperWaitChecks -eq 2 -and
    $mainContent.Contains('CloseProcessHandle($keeperHandle)')
) 'Handle keeper synchronisé : identité vérifiée et processus vivant confirmé avant chaque fermeture'

Assert-Check (
    -not $stopBody.Contains('$fresh.Kill()') -and
    $stopBody.Contains('TryGetProcessIdentity($targetHandle') -and
    $stopBody.Contains('Test-WindowsCriticalProcess -ProcessHandle $targetHandle') -and
    $stopBody.Contains('TerminateProcessOnHandle(') -and
    $stopBody.Contains('CloseProcessHandle($targetHandle)')
) 'Vérification d’identité, criticité et terminaison utilisent le même handle fermé dans finally'

Assert-Check (
    ($openHandleIndex -ge 0) -and
    ($identityReadIndex -gt $openHandleIndex) -and
    ($criticalCheckIndex -gt $identityReadIndex) -and
    ($criticalFailureCatchIndex -gt $criticalCheckIndex) -and
    ($criticalFailureReturnIndex -gt $criticalFailureCatchIndex) -and
    ($guardCallIndex -gt $criticalFailureReturnIndex) -and
    ($blockIndex -gt $guardCallIndex) -and
    ($killIndex -gt $blockIndex) -and
    ($closeHandleIndex -gt $killIndex) -and
    ($guardFunctionIndex -ge 0) -and
    $guardFailClosed
) 'Identité du handle cible et barrières de sécurité vérifiées avant TerminateProcess()'

Assert-Check (
    $stopBody -notmatch '\$script:Options\.ProtectCriticalProcesses\s*-and'
) 'Protection des processus critiques indépendante des paramètres utilisateur'

$criticalControl = $xamlDocument.SelectSingleNode('//*[@x:Name="ProtectCriticalCheck"]', $namespaceManager)
Assert-Check (
    ($null -ne $criticalControl) -and
    ($criticalControl.GetAttribute('IsEnabled') -eq 'False') -and
    ($criticalControl.GetAttribute('IsChecked') -eq 'True')
) 'Protection des processus critiques cochée et non désactivable'

Assert-Check (
    $mainContent -match '\$script:Options\.ProtectCriticalProcesses\s*=\s*\$true' -and
    $mainContent -notmatch '\$script:Options\.ProtectCriticalProcesses\s*=\s*\[bool\]\(Get-Control'
) 'Configuration existante incapable de désactiver la protection critique'

$guardEnd = $mainContent.IndexOf('function Stop-GuardDuplicate {', $guardFunctionIndex, [System.StringComparison]::Ordinal)
$guardBody = $mainContent.Substring($guardFunctionIndex, $guardEnd - $guardFunctionIndex)
Assert-Check (
    $guardBody.Contains("'multiinstanceguard'") -and
    $guardBody.Contains("'powershell'") -and
    $guardBody.Contains("'pwsh'") -and
    $guardBody -notmatch '\$script:Options\.ProtectCriticalProcesses'
) 'Protection fixe des processus applicatifs et PowerShell non désactivable'

# Exercise the pure termination decision helper. These tests do not create or
# terminate operating-system processes.
$mainTokens = $null
$mainParseErrors = $null
$mainAst = [System.Management.Automation.Language.Parser]::ParseInput(
    $mainContent,
    [ref]$mainTokens,
    [ref]$mainParseErrors
)
$identityFunctionAst = $mainAst.Find({
    param($candidate)
    ($candidate -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
        ($candidate.Name -eq 'Test-ProcessIdentity')
}, $true)
Assert-Check ($null -ne $identityFunctionAst) 'Fonction de comparaison d’identité présente'
Invoke-Expression $identityFunctionAst.Extent.Text

$keeperIdentityFunctionAst = $mainAst.Find({
    param($candidate)
    ($candidate -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
        ($candidate.Name -eq 'Test-KeeperProcessIdentity')
}, $true)
Assert-Check ($null -ne $keeperIdentityFunctionAst) 'Fonction de validation d’identité du keeper présente'
Invoke-Expression $keeperIdentityFunctionAst.Extent.Text

$guardFunctionAst = $mainAst.Find({
    param($candidate)
    ($candidate -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
        ($candidate.Name -eq 'Get-GuardTerminationBlockReason')
}, $true)
Assert-Check ($null -ne $guardFunctionAst) 'Fonction de décision de fermeture présente'
Invoke-Expression $guardFunctionAst.Extent.Text

$testStartTime = [datetime]'2026-01-01T12:00:00'
$terminationBaseline = @{
    ExpectedId = 120
    ActualId = 120
    ExpectedPath = 'C:\Apps\sample.exe'
    ActualPath = 'C:\Apps\sample.exe'
    ExpectedStartTime = $testStartTime
    ActualStartTime = $testStartTime
    ApplicationId = 999
    WindowsRoot = 'C:\Windows\'
    ApplicationImagePath = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe'
    RequireApplicationImagePath = $true
}
$script:Options = [ordered]@{ ProtectCriticalProcesses = $false }
Assert-Check (
    $null -eq (Get-GuardTerminationBlockReason @terminationBaseline)
) 'Identité ordinaire et complète autorisée en mode de test'

function Assert-BlockedTermination {
    param([string]$Description,[hashtable]$Overrides)
    $identity = @{}
    foreach ($key in $terminationBaseline.Keys) { $identity[$key] = $terminationBaseline[$key] }
    foreach ($key in $Overrides.Keys) { $identity[$key] = $Overrides[$key] }
    $reason = Get-GuardTerminationBlockReason @identity
    Assert-Check (-not [string]::IsNullOrWhiteSpace([string]$reason)) $Description
}

Assert-BlockedTermination 'PID courant MultiInstance Guard bloqué' @{ ExpectedId = 999; ActualId = 999 }
Assert-BlockedTermination 'PID modifié ou réutilisé bloqué' @{ ActualId = 121 }
Assert-BlockedTermination 'Nom critique csrss bloqué même si l’option legacy est false' @{ ExpectedPath = 'C:\Apps\csrss.exe'; ActualPath = 'C:\Apps\csrss.exe' }
Assert-BlockedTermination 'Chemin sous Windows bloqué' @{ ExpectedPath = 'C:\Windows\System32\unlisted.exe'; ActualPath = 'C:\Windows\System32\unlisted.exe' }
Assert-BlockedTermination 'Chemin Windows bloqué sans sensibilité à la casse' @{ ExpectedPath = 'c:\WINDOWS\System32\unlisted.exe'; ActualPath = 'c:\WINDOWS\System32\unlisted.exe' }
Assert-BlockedTermination 'Binaire MultiInstance Guard protégé par chemin' @{ ExpectedPath = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe'; ActualPath = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe' }
Assert-BlockedTermination 'Binaire MultiInstance Guard protégé par chemin sans sensibilité à la casse' @{ ExpectedPath = 'c:\program files\multiinstance guard\MULTIINSTANCEGUARD.EXE'; ActualPath = 'c:\program files\multiinstance guard\MULTIINSTANCEGUARD.EXE' }
Assert-BlockedTermination 'Hôte PowerShell du mode script protégé' @{ ExpectedPath = 'C:\Program Files\PowerShell\7\pwsh.exe'; ActualPath = 'C:\Program Files\PowerShell\7\pwsh.exe'; ApplicationImagePath = $null; RequireApplicationImagePath = $false }
Assert-BlockedTermination 'Nom du binaire applicatif protégé si le chemin image est inaccessible' @{ ExpectedPath = 'C:\Apps\MultiInstanceGuard.exe'; ActualPath = 'C:\Apps\MultiInstanceGuard.exe'; ApplicationImagePath = $null; RequireApplicationImagePath = $false }
Assert-BlockedTermination 'Build EXE sans chemin image vérifiable : fermeture refusée' @{ ApplicationImagePath = $null; RequireApplicationImagePath = $true }
Assert-BlockedTermination 'Heure de démarrage inconnue bloquée' @{ ExpectedStartTime = [datetime]::MaxValue }
Assert-BlockedTermination 'Chemin exécutable inconnu bloqué' @{ ActualPath = '' }

Assert-Check (
    $mainContent.Contains('$script:ProtectedApplicationImagePath') -and
    $mainContent.Contains('$ExcludedApplicationImagePath') -and
    $mainContent.Contains('$powerShell.AddArgument([string]$script:ProtectedApplicationImagePath)') -and
    $mainContent.Contains('function Get-ApplicationFilePath')
) 'Chemin de l’EXE applicatif protégé dans l’inventaire et avant fermeture'

# The uninstaller must validate both profile paths and remove the startup task
# before touching either profile folder. UAC is limited to the task operation.
$uninstallerPath = Join-Path $repositoryRoot 'Uninstall-MultiInstanceGuard.ps1'
Assert-Check (Test-Path -LiteralPath $uninstallerPath -PathType Leaf) 'Désinstallateur présent'
$uninstallerContent = [System.IO.File]::ReadAllText($uninstallerPath)
$confirmationStart = $uninstallerContent.IndexOf("Read-Host 'Type OUI to continue'", [System.StringComparison]::Ordinal)
$systemRootValidation = $uninstallerContent.IndexOf('The Windows system directory could not be resolved.', [System.StringComparison]::Ordinal)
$appDataValidation = $uninstallerContent.IndexOf('The current user APPDATA directory could not be resolved.', [System.StringComparison]::Ordinal)
$localAppDataValidation = $uninstallerContent.IndexOf('The current user LOCALAPPDATA directory could not be resolved.', [System.StringComparison]::Ordinal)
$startMenuPathAssignment = $uninstallerContent.IndexOf('$startMenu = Join-Path $appDataRoot', [System.StringComparison]::Ordinal)
$installPathAssignment = $uninstallerContent.IndexOf('$installDir = Join-Path $localAppDataRoot', [System.StringComparison]::Ordinal)
$taskInventoryStart = $uninstallerContent.IndexOf('$taskFolder.GetTasks(1)', [System.StringComparison]::Ordinal)
$taskInventoryFailure = $uninstallerContent.IndexOf('Could not inspect scheduled task', [System.StringComparison]::Ordinal)
$taskExeAssignment = $uninstallerContent.IndexOf('$taskExe = Join-Path $systemDirectory', [System.StringComparison]::Ordinal)
$taskExeValidation = $uninstallerContent.IndexOf('Test-Path -LiteralPath $taskExe -PathType Leaf', $taskExeAssignment, [System.StringComparison]::Ordinal)
$taskDeleteStart = $uninstallerContent.IndexOf('& $taskExe /Delete', [System.StringComparison]::Ordinal)
$elevationStart = $uninstallerContent.IndexOf('Start-Process -FilePath $taskExe', [System.StringComparison]::Ordinal)
$uacFailureExit = $uninstallerContent.IndexOf('exit 1', $elevationStart, [System.StringComparison]::Ordinal)
$taskExitCodeCheck = $uninstallerContent.IndexOf('$taskProcess.ExitCode -ne 0', [System.StringComparison]::Ordinal)
$taskExitFailure = $uninstallerContent.IndexOf('Could not remove the MultiInstanceGuard scheduled task', $taskExitCodeCheck, [System.StringComparison]::Ordinal)
$postDeleteVerification = $uninstallerContent.IndexOf('$taskStillExists = Test-ScheduledTaskExists -TaskName $task', [System.StringComparison]::Ordinal)
$postDeleteFailure = $uninstallerContent.IndexOf('still exists after the deletion attempt', $postDeleteVerification, [System.StringComparison]::Ordinal)
$leaveInstallDir = $uninstallerContent.IndexOf('Set-Location -LiteralPath $systemDirectory', [System.StringComparison]::Ordinal)
$moveProcessWorkingDirectory = $uninstallerContent.IndexOf('[System.IO.Directory]::SetCurrentDirectory($systemDirectory)', [System.StringComparison]::Ordinal)
$startMenuRemoval = $uninstallerContent.IndexOf('Remove-Item -LiteralPath $startMenu', [System.StringComparison]::Ordinal)
$installFolderRemoval = $uninstallerContent.IndexOf('Remove-Item -LiteralPath $installDir', [System.StringComparison]::Ordinal)
Assert-Check (
    $confirmationStart -ge 0 -and
    $systemRootValidation -gt $confirmationStart -and
    $appDataValidation -gt $systemRootValidation -and
    $localAppDataValidation -gt $appDataValidation -and
    $startMenuPathAssignment -gt $localAppDataValidation -and
    $installPathAssignment -gt $startMenuPathAssignment -and
    $taskInventoryStart -gt $installPathAssignment -and
    $taskInventoryFailure -gt $taskInventoryStart -and
    $taskExeAssignment -gt $taskInventoryFailure -and
    $taskExeValidation -gt $taskExeAssignment -and
    $taskDeleteStart -gt $taskExeValidation -and
    $elevationStart -gt $taskDeleteStart -and
    $uacFailureExit -gt $elevationStart -and
    $taskExitCodeCheck -gt $elevationStart -and
    $taskExitFailure -gt $taskExitCodeCheck -and
    $postDeleteVerification -gt $taskExitFailure -and
    $postDeleteFailure -gt $postDeleteVerification -and
    $leaveInstallDir -gt $postDeleteFailure -and
    $moveProcessWorkingDirectory -gt $leaveInstallDir -and
    $startMenuRemoval -gt $moveProcessWorkingDirectory -and
    $installFolderRemoval -gt $moveProcessWorkingDirectory -and
    $uninstallerContent.Contains('$systemDirectory = [string][System.Environment]::SystemDirectory') -and
    -not $uninstallerContent.Contains('$env:SystemRoot') -and
    -not $uninstallerContent.Contains('$systemRoot') -and
    $uninstallerContent.Contains('[IO.Path]::IsPathRooted($systemDirectory)') -and
    $uninstallerContent.Contains('[IO.Path]::IsPathRooted($appDataRoot)') -and
    $uninstallerContent.Contains('[IO.Path]::IsPathRooted($localAppDataRoot)') -and
    $uninstallerContent.Contains("New-Object -ComObject 'Schedule.Service'") -and
    $uninstallerContent.Contains('$taskFolder.GetTasks(1)') -and
    $uninstallerContent.Contains('ReleaseComObject($comObject)') -and
    $uninstallerContent.Contains('$taskExe = Join-Path $systemDirectory') -and
    $uninstallerContent.Contains('Test-Path -LiteralPath $taskExe -PathType Leaf') -and
    $uninstallerContent.Contains('& $taskExe /Delete') -and
    -not $uninstallerContent.Contains('& schtasks.exe') -and
    $uninstallerContent.Contains('-Verb RunAs -Wait -PassThru') -and
    $uninstallerContent.Contains('Administrator permission was not granted') -and
    $uninstallerContent.Contains('%APPDATA%\MultiInstanceGuard') -and
    -not $uninstallerContent.Contains('Remove-Item -LiteralPath $env:APPDATA')
) 'Désinstallation confirmée, chemins validés, UAC limité à la tâche et absence vérifiée avant suppression des fichiers'

$trayMouseClickStart = $mainContent.IndexOf('$script:NotifyIcon.Add_MouseClick({', [System.StringComparison]::Ordinal)
$trayMouseDoubleClickStart = $mainContent.IndexOf('$script:NotifyIcon.Add_MouseDoubleClick({', $trayMouseClickStart, [System.StringComparison]::Ordinal)
$trayMouseClickBody = if ($trayMouseClickStart -ge 0 -and $trayMouseDoubleClickStart -gt $trayMouseClickStart) {
    $mainContent.Substring($trayMouseClickStart,$trayMouseDoubleClickStart - $trayMouseClickStart)
} else { '' }
Assert-Check (
    $trayMouseClickStart -ge 0 -and
    $trayMouseDoubleClickStart -gt $trayMouseClickStart -and
    $trayMouseClickBody.Contains('Test-TrayRestoreGesture -Gesture SingleClick') -and
    $trayMouseClickBody.Contains('$eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Left') -and
    $trayMouseClickBody.Contains('$script:TraySingleClickTimer.Stop()') -and
    $trayMouseClickBody.Contains('$script:TraySingleClickTimer.Start()') -and
    $mainContent.Contains('x:Name="RestoreOnTrayClickCheck"')
) 'Clic gauche simple distinct et différé pendant la fenêtre de double-clic système'

$trayMouseDoubleClickStart = $mainContent.IndexOf('$script:NotifyIcon.Add_MouseDoubleClick({', [System.StringComparison]::Ordinal)
$trayMenuScanStart = $mainContent.IndexOf('$menuScan.Add_Click({', $trayMouseDoubleClickStart, [System.StringComparison]::Ordinal)
$trayMouseDoubleClickBody = if ($trayMouseDoubleClickStart -ge 0 -and $trayMenuScanStart -gt $trayMouseDoubleClickStart) {
    $mainContent.Substring($trayMouseDoubleClickStart,$trayMenuScanStart - $trayMouseDoubleClickStart)
} else { '' }
$doubleClickControlBinding = '(Get-Control ''RestoreOnTrayDoubleClickCheck'').IsChecked = $script:Options.RestoreOnTrayDoubleClick'
$doubleClickPendingStop = $trayMouseDoubleClickBody.IndexOf('$script:TraySingleClickTimer.Stop()', [System.StringComparison]::Ordinal)
$doubleClickGestureCheck = $trayMouseDoubleClickBody.IndexOf('Test-TrayRestoreGesture -Gesture DoubleClick', [System.StringComparison]::Ordinal)
Assert-Check (
    $trayMouseDoubleClickStart -ge 0 -and
    $trayMenuScanStart -gt $trayMouseDoubleClickStart -and
    $doubleClickPendingStop -ge 0 -and
    $doubleClickGestureCheck -gt $doubleClickPendingStop -and
    $trayMouseDoubleClickBody.Contains('$eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Left') -and
    $trayMouseDoubleClickBody.Contains('Queue-UiAction { Show-MainWindow }') -and
    $mainContent.Contains('x:Name="RestoreOnTrayDoubleClickCheck"') -and
    ([regex]::Matches($mainContent,[regex]::Escape($doubleClickControlBinding))).Count -eq 2
) 'Double-clic gauche distinct, annule le clic simple en attente et respecte sa préférence'

$trayTimerCreate = $mainContent.IndexOf('$script:TraySingleClickTimer = New-Object System.Windows.Threading.DispatcherTimer', [System.StringComparison]::Ordinal)
$trayTimerInterval = $mainContent.IndexOf('$script:TraySingleClickTimer.Interval = [TimeSpan]::FromMilliseconds([System.Windows.Forms.SystemInformation]::DoubleClickTime)', [System.StringComparison]::Ordinal)
$trayTimerTick = $mainContent.IndexOf('$script:TraySingleClickTimer.Add_Tick({', [System.StringComparison]::Ordinal)
$trayTimerStop = $mainContent.IndexOf('$script:TraySingleClickTimer.Stop()', $trayTimerTick, [System.StringComparison]::Ordinal)
$trayTimerExitGuard = $mainContent.IndexOf('if ($script:ExitRequested) { return }', $trayTimerStop, [System.StringComparison]::Ordinal)
$trayTimerGesture = $mainContent.IndexOf('Test-TrayRestoreGesture -Gesture SingleClick', $trayTimerExitGuard, [System.StringComparison]::Ordinal)
Assert-Check (
    $trayTimerCreate -ge 0 -and
    $trayTimerInterval -gt $trayTimerCreate -and
    $trayTimerTick -gt $trayTimerInterval -and
    $trayTimerStop -gt $trayTimerTick -and
    $trayTimerExitGuard -gt $trayTimerStop -and
    $trayTimerGesture -gt $trayTimerExitGuard
) 'Le timer attend le délai système, s’arrête au tick et refuse toute restauration après sortie'

$trayExitStart = $mainContent.IndexOf('function Exit-Guard {', [System.StringComparison]::Ordinal)
$trayExitEnd = $mainContent.IndexOf('function Export-ActivityLog {', $trayExitStart, [System.StringComparison]::Ordinal)
$trayExitBody = if ($trayExitStart -ge 0 -and $trayExitEnd -gt $trayExitStart) {
    $mainContent.Substring($trayExitStart,$trayExitEnd - $trayExitStart)
} else { '' }
$trayClosingStart = $mainContent.IndexOf('$script:Window.Add_Closing({', [System.StringComparison]::Ordinal)
$trayClosedStart = $mainContent.IndexOf('$script:Window.Add_Closed({', $trayClosingStart, [System.StringComparison]::Ordinal)
$trayClosedEnd = $mainContent.IndexOf('# Initial state, first scan, and lifetime.', $trayClosedStart, [System.StringComparison]::Ordinal)
$trayClosingBody = if ($trayClosingStart -ge 0 -and $trayClosedStart -gt $trayClosingStart) {
    $mainContent.Substring($trayClosingStart,$trayClosedStart - $trayClosingStart)
} else { '' }
$trayClosedBody = if ($trayClosedStart -ge 0 -and $trayClosedEnd -gt $trayClosedStart) {
    $mainContent.Substring($trayClosedStart,$trayClosedEnd - $trayClosedStart)
} else { '' }
$exitFlagIndex = $trayExitBody.IndexOf('$script:ExitRequested = $true', [System.StringComparison]::Ordinal)
$exitTimerIndex = $trayExitBody.IndexOf('$script:TraySingleClickTimer.Stop()', [System.StringComparison]::Ordinal)
$closingFlagIndex = $trayClosingBody.IndexOf('$script:ExitRequested = $true', [System.StringComparison]::Ordinal)
$closingTimerIndex = $trayClosingBody.IndexOf('$script:TraySingleClickTimer.Stop()', [System.StringComparison]::Ordinal)
Assert-Check (
    $exitFlagIndex -ge 0 -and $exitTimerIndex -gt $exitFlagIndex -and
    $closingFlagIndex -ge 0 -and $closingTimerIndex -gt $closingFlagIndex -and
    $trayClosedBody.Contains('$script:TraySingleClickTimer.Stop()')
) 'Le timer de clic simple est arrêté dans Exit-Guard, Closing et Closed après la demande de sortie'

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

# Regression guards for the asynchronous process inventory.
$scanStart = $mainContent.IndexOf('function Invoke-GuardScan {', [System.StringComparison]::Ordinal)
$completionStart = $mainContent.IndexOf('function Complete-GuardScan {', $scanStart, [System.StringComparison]::Ordinal)
$queueStart = $mainContent.IndexOf('function Queue-UiAction {', $completionStart, [System.StringComparison]::Ordinal)
Assert-Check (
    ($scanStart -ge 0) -and
    ($completionStart -gt $scanStart) -and
    ($queueStart -gt $completionStart)
) 'Fonctions d’inventaire et de finalisation asynchrones présentes'

$scanBody = $mainContent.Substring($scanStart, $completionStart - $scanStart)
$completionBody = $mainContent.Substring($completionStart, $queueStart - $completionStart)
# Shutdown admission is now delegated to the pure Test-ScanAdmission
# function and exercised with dispatcher callback tests in Test-ExitLifecycle.ps1.
$scanExitGuardIndex = $scanBody.IndexOf('Test-ScanAdmission -ExitRequested ([bool]$script:ExitRequested)', [System.StringComparison]::Ordinal)
$scanBusyGuardIndex = $scanBody.IndexOf('if ($script:Busy)', [System.StringComparison]::Ordinal)
Assert-Check (
    ($scanExitGuardIndex -ge 0) -and
    ($scanBusyGuardIndex -gt $scanExitGuardIndex)
) 'Le contrôle d’arrêt refuse tout nouveau scan avant la vérification Busy'
Assert-Check (
    $scanBody.Contains('RunspaceFactory]::CreateRunspace()') -and
    $scanBody.Contains('$powerShell.BeginInvoke()')
) 'Inventaire démarré dans un runspace en arrière-plan'
Assert-Check (
    $scanBody.Contains('[System.Diagnostics.Process]::GetProcesses()') -and
    $scanBody.Contains('$process.Dispose()') -and
    $scanBody.Contains('Write-Output $item')
) 'Handles de processus libérés dans le worker et métadonnées retournées'
Assert-Check (
    $scanBody.Contains('$script:Busy') -and
    -not $scanBody.Contains('$item.Process')
) 'Analyses non chevauchantes et absence de transfert des objets Process'
$scanVersionCaptured = $scanBody.Contains('$script:ScanMonitoringStateVersion = [int]$script:MonitoringStateVersion')
$resultVersionValidated = (
    $completionBody.Contains('Test-ScanResultValidity') -and
    $completionBody.Contains('$script:ScanMonitoringStateVersion') -and
    $completionBody.Contains('$script:MonitoringStateVersion') -and
    $completionBody.Contains('Stop-GuardDuplicate -Process $item')
)
$pauseSetterStart = $mainContent.IndexOf('function Set-MonitoringPaused {', [System.StringComparison]::Ordinal)
$pauseValidityStart = $mainContent.IndexOf('function Test-ScanResultValidity {', $pauseSetterStart, [System.StringComparison]::Ordinal)
$pauseSetterBody = $mainContent.Substring($pauseSetterStart, $pauseValidityStart - $pauseSetterStart)
$pauseSetterConnected = (
    $pauseSetterBody.Contains('$script:MonitoringPaused = [bool]$Paused') -and
    $pauseSetterBody.Contains('$script:MonitoringStateVersion++') -and
    $mainContent.Contains('Set-MonitoringPaused -Paused (-not [bool]$script:MonitoringPaused)') -and
    $mainContent.Contains('Set-MonitoringPaused -Paused ([bool]$script:PauseCheck.IsChecked)') -and
    $mainContent.Contains('Set-MonitoringPaused -Paused ([bool]$menuPause.Checked)') -and
    $mainContent.Contains('Set-MonitoringPaused -Paused ([bool]$Data.MonitoringPaused)')
)
Assert-Check (
    $scanVersionCaptured -and $resultVersionValidated -and $pauseSetterConnected
) 'Pause/reprise invalide tout ancien résultat automatique, même après reprise'

$trayScanStart = $mainContent.IndexOf('$menuScan.Add_Click({', [System.StringComparison]::Ordinal)
$trayPauseStart = $mainContent.IndexOf('$menuPause.Add_Click({', $trayScanStart, [System.StringComparison]::Ordinal)
$trayScanBody = $mainContent.Substring($trayScanStart, $trayPauseStart - $trayScanStart)
Assert-Check (
    ($trayScanStart -ge 0) -and
    ($trayPauseStart -gt $trayScanStart) -and
    $trayScanBody.Contains('Invoke-GuardScan -Manual') -and
    -not $trayScanBody.Contains('Set-MonitoringPaused -Paused $false') -and
    -not $trayScanBody.Contains('$script:PauseCheck.IsChecked = $false') -and
    -not $trayScanBody.Contains('$menuPause.Checked = $false')
) 'Analyse manuelle depuis le menu de notification sans reprise implicite de la surveillance'
$stopScanStart = $mainContent.IndexOf('function Stop-GuardScan {', [System.StringComparison]::Ordinal)
$stopScanEnd = $mainContent.IndexOf('function Queue-UiAction {', $stopScanStart, [System.StringComparison]::Ordinal)
Assert-Check (($stopScanStart -ge 0) -and ($stopScanEnd -gt $stopScanStart)) 'Fonction d’arrêt du worker isolée'
$stopScanBody = $mainContent.Substring($stopScanStart, $stopScanEnd - $stopScanStart)
$stopBeginIndex = $stopScanBody.IndexOf('[MultiInstanceGuard.ScanStopCallback]::BeginStopPipeline($powerShellToStop)', [System.StringComparison]::Ordinal)
$stopCallbackDelegateDeclared = $mainContent.Contains('public static readonly AsyncCallback Handler = CompleteStop;')
$stopCompletionEventDeclared = $mainContent.Contains('private static readonly System.Threading.ManualResetEvent StopCompleted =')
$stopCompletionMethodsDeclared = (
    $mainContent.Contains('public static void BeginStopPipeline(PowerShell pipeline, AsyncCallback callback)') -and
    $mainContent.Contains('StopCompleted.Reset();') -and
    $mainContent.Contains('StopCompleted.Set();') -and
    $mainContent.Contains('public static bool WaitForCompletion(int millisecondsTimeout)')
)
$stopCallbackMethodDeclared = $mainContent.Contains('private static void CompleteStop(IAsyncResult stopResult)')
$stopAsyncStateRead = $mainContent.Contains('stopResult.AsyncState as PowerShell')
$stopEndIndex = $mainContent.IndexOf('stoppedPowerShell.EndStop(stopResult)', [System.StringComparison]::Ordinal)
$stopPowerShellDisposeIndex = $mainContent.IndexOf('stoppedPowerShell.Dispose()', [System.StringComparison]::Ordinal)
$stopRunspaceCloseIndex = $mainContent.IndexOf('stoppedRunspace.Close()', [System.StringComparison]::Ordinal)
$stopRunspaceDisposeIndex = $mainContent.IndexOf('stoppedRunspace.Dispose()', [System.StringComparison]::Ordinal)
$stopReferenceClearIndex = $stopScanBody.IndexOf('$script:ScanPowerShell = $null', $stopBeginIndex, [System.StringComparison]::Ordinal)
$stopFallbackEndInvokeIndex = $stopScanBody.IndexOf('$powerShellToStop.EndInvoke($asyncResult)', [System.StringComparison]::Ordinal)
$stopCallbackDoesNotUsePowerShellScriptBlock = (
    -not $mainContent.Contains('$stopCallback = [System.AsyncCallback]{') -and
    -not $stopScanBody.Contains('[System.AsyncCallback]')
)
Assert-Check (
    $stopBeginIndex -ge 0 -and
    $mainContent.Contains('public static class ScanStopCallback') -and
    $stopCompletionEventDeclared -and
    $stopCompletionMethodsDeclared -and
    $stopCallbackDelegateDeclared -and
    $stopCallbackMethodDeclared -and
    $stopAsyncStateRead -and
    $stopEndIndex -ge 0 -and
    $stopPowerShellDisposeIndex -gt $stopEndIndex -and
    $stopRunspaceCloseIndex -gt $stopPowerShellDisposeIndex -and
    $stopRunspaceDisposeIndex -gt $stopRunspaceCloseIndex -and
    $stopCallbackDoesNotUsePowerShellScriptBlock -and
    $stopReferenceClearIndex -gt $stopBeginIndex -and
    $stopFallbackEndInvokeIndex -gt $stopBeginIndex
) 'BeginStop utilise un callback CLR compilé, indépendant du runspace PowerShell, puis libère PowerShell et Runspace'

$dispatcherRunIndex = $mainContent.IndexOf('[System.Windows.Threading.Dispatcher]::Run()', [System.StringComparison]::Ordinal)
$stopCompletionWaitIndex = $mainContent.IndexOf('[MultiInstanceGuard.ScanStopCallback]::WaitForCompletion(15000)', [System.StringComparison]::Ordinal)
Assert-Check (
    $dispatcherRunIndex -ge 0 -and
    $stopCompletionWaitIndex -gt $dispatcherRunIndex -and
    $mainContent.Contains('Nettoyage du scan asynchrone non confirmé avant le délai de fermeture.')
) 'Le processus hôte attend la fin du callback du scan après la fermeture du Dispatcher, avec un délai maximal'

$exitGuardStart = $mainContent.IndexOf('function Exit-Guard {', [System.StringComparison]::Ordinal)
$exitGuardEnd = $mainContent.IndexOf('function Export-ActivityLog {', $exitGuardStart, [System.StringComparison]::Ordinal)
Assert-Check (($exitGuardStart -ge 0) -and ($exitGuardEnd -gt $exitGuardStart)) 'Fonction de sortie applicative isolée'
$exitGuardBody = $mainContent.Substring($exitGuardStart, $exitGuardEnd - $exitGuardStart)
$exitMainTimerStop = $exitGuardBody.IndexOf('$script:Timer.Stop()', [System.StringComparison]::Ordinal)
$exitPollTimerStop = $exitGuardBody.IndexOf('$script:ScanPollTimer.Stop()', [System.StringComparison]::Ordinal)
$exitWorkerStop = $exitGuardBody.IndexOf('Stop-GuardScan', [System.StringComparison]::Ordinal)
$exitNotifyDispose = $exitGuardBody.IndexOf('$script:NotifyIcon.Dispose()', [System.StringComparison]::Ordinal)
$exitWindowClose = $exitGuardBody.IndexOf('$script:Window.Close()', [System.StringComparison]::Ordinal)
Assert-Check (
    $exitMainTimerStop -ge 0 -and
    $exitPollTimerStop -gt $exitMainTimerStop -and
    $exitWorkerStop -gt $exitPollTimerStop -and
    $exitNotifyDispose -gt $exitWorkerStop -and
    $exitWindowClose -gt $exitNotifyDispose
) 'La sortie arrête les timers et le worker avant de détruire la zone de notification et la fenêtre'

$closedHandlerStart = $mainContent.IndexOf('$script:Window.Add_Closed({', [System.StringComparison]::Ordinal)
$closedHandlerEnd = $mainContent.IndexOf('# Initial state, first scan, and lifetime.', $closedHandlerStart, [System.StringComparison]::Ordinal)
Assert-Check (($closedHandlerStart -ge 0) -and ($closedHandlerEnd -gt $closedHandlerStart)) 'Gestionnaire Closed de la fenêtre isolé'
$closedHandlerBody = $mainContent.Substring($closedHandlerStart, $closedHandlerEnd - $closedHandlerStart)
$closedStopWorker = $closedHandlerBody.IndexOf('Stop-GuardScan', [System.StringComparison]::Ordinal)
$closedNotifyDispose = $closedHandlerBody.IndexOf('$script:NotifyIcon.Dispose()', [System.StringComparison]::Ordinal)
$closedDispatcherShutdown = $closedHandlerBody.IndexOf('$dispatcher.BeginInvokeShutdown', [System.StringComparison]::Ordinal)
Assert-Check (
    $closedStopWorker -ge 0 -and
    $closedNotifyDispose -gt $closedStopWorker -and
    $closedDispatcherShutdown -gt $closedNotifyDispose
) 'La fermeture réelle de la fenêtre répète le nettoyage et arrête le Dispatcher en dernier'

# Exercise the pause-generation decision without starting a worker or WPF UI.
$scanValidityStart = $mainContent.IndexOf('function Test-ScanResultValidity {', [System.StringComparison]::Ordinal)
$scanValidityEnd = $mainContent.IndexOf('function Import-ConfigurationObject {', $scanValidityStart, [System.StringComparison]::Ordinal)
$scanValidityAst = $mainAst.Find({
    param($candidate)
    ($candidate -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
        ($candidate.Name -eq 'Test-ScanResultValidity')
}, $true)
Assert-Check ($null -ne $scanValidityAst) 'Fonction de validité des résultats de scan présente'
Invoke-Expression $scanValidityAst.Extent.Text
Assert-Check (
    (Test-ScanResultValidity -ManualScan $false -MonitoringPaused $false -ScanStateVersion 4 -CurrentStateVersion 4) -eq $true
) 'Résultat automatique accepté lorsque la surveillance est restée inchangée'
Assert-Check (
    (Test-ScanResultValidity -ManualScan $false -MonitoringPaused $false -ScanStateVersion 4 -CurrentStateVersion 6) -eq $false
) 'Résultat automatique rejeté après pause puis reprise pendant le scan'
Assert-Check (
    (Test-ScanResultValidity -ManualScan $false -MonitoringPaused $true -ScanStateVersion 4 -CurrentStateVersion 5) -eq $false
) 'Résultat automatique rejeté si la surveillance est toujours en pause'
Assert-Check (
    (Test-ScanResultValidity -ManualScan $true -MonitoringPaused $true -ScanStateVersion 4 -CurrentStateVersion 6) -eq $true
) 'Analyse manuelle explicitement indépendante des transitions de pause'

# A tray-triggered manual scan is allowed during pause but must not resume
# automatic monitoring as a side effect of the one-shot request.
$trayScanStart = $mainContent.IndexOf('$menuScan.Add_Click({', [System.StringComparison]::Ordinal)
$trayPauseStart = $mainContent.IndexOf('$menuPause.Add_Click({', $trayScanStart, [System.StringComparison]::Ordinal)
Assert-Check (($trayScanStart -ge 0) -and ($trayPauseStart -gt $trayScanStart)) 'Action Analyser de la zone de notification trouvée'
$trayScanBody = $mainContent.Substring($trayScanStart, $trayPauseStart - $trayScanStart)
Assert-Check (
    $trayScanBody.Contains('Invoke-GuardScan -Manual') -and
    -not $trayScanBody.Contains('Set-MonitoringPaused') -and
    -not $trayScanBody.Contains('$script:MonitoringPaused =')
) 'Analyse manuelle depuis la zone de notification sans reprise automatique de la surveillance'


# Verify the scan-time identity is carried into both enforcement paths.
$scanIdentityCaptured = $scanBody.Contains('StartTime = $startTime')
$stopIdentityRead = $stopBody.Contains('$expectedStart = Get-ProcessStartTime $Process')
$globalStopCall = $completionBody.Contains('Stop-GuardDuplicate -Process $item -Path $path -Mode ''GLOBAL'' -KeeperHandle $keeperHandle')
$ruleStopCall = $completionBody.Contains('Stop-GuardDuplicate -Process $item -Path $path -Mode ''RÈGLE'' -KeeperHandle $keeperHandle')
$keeperNullGuardIndex = $stopBody.IndexOf('if ($KeeperHandle -eq [IntPtr]::Zero)', [System.StringComparison]::Ordinal)
$keeperFirstRunningCheck = $stopBody.IndexOf('Test-NativeProcessHandleRunning -ProcessHandle $KeeperHandle', [System.StringComparison]::Ordinal)
$targetOpenIndex = $stopBody.IndexOf('OpenProcessForTermination', [System.StringComparison]::Ordinal)
$targetIdentityIndex = $stopBody.IndexOf('TryGetProcessIdentity', [System.StringComparison]::Ordinal)
$targetCriticalIndex = $stopBody.IndexOf('Test-WindowsCriticalProcess -ProcessHandle $targetHandle', [System.StringComparison]::Ordinal)
$keeperSecondRunningCheck = $stopBody.IndexOf('Test-NativeProcessHandleRunning -ProcessHandle $KeeperHandle', $keeperFirstRunningCheck + 1, [System.StringComparison]::Ordinal)
$targetTerminateIndex = $stopBody.IndexOf('TerminateProcessOnHandle', [System.StringComparison]::Ordinal)
$targetCloseIndex = $stopBody.IndexOf('CloseProcessHandle($targetHandle)', [System.StringComparison]::Ordinal)
$keeperHandleValidated = (
    $stopBody.Contains('[IntPtr]$KeeperHandle') -and
    ($keeperNullGuardIndex -ge 0) -and
    ($keeperFirstRunningCheck -gt $keeperNullGuardIndex) -and
    ($targetOpenIndex -gt $keeperFirstRunningCheck) -and
    ($targetIdentityIndex -gt $targetOpenIndex) -and
    ($targetCriticalIndex -gt $targetIdentityIndex) -and
    ($keeperSecondRunningCheck -gt $targetCriticalIndex) -and
    ($targetTerminateIndex -gt $keeperSecondRunningCheck) -and
    ($targetCloseIndex -gt $targetTerminateIndex)
)
$keeperVerificationFailedSkips = ([regex]::Matches($completionBody,[regex]::Escape('-not $keeperVerificationFailed'))).Count
$keeperHandleDisposals = ([regex]::Matches($completionBody,[regex]::Escape('CloseProcessHandle($keeperHandle)'))).Count
$verifiedKeeperStart = $mainContent.IndexOf('function Get-VerifiedKeeperHandle {', [System.StringComparison]::Ordinal)
$verifiedKeeperEnd = -1
$verifiedKeeperBody = ''
if ($verifiedKeeperStart -ge 0) {
    $verifiedKeeperEnd = $mainContent.IndexOf('function Stop-GuardDuplicate {', $verifiedKeeperStart, [System.StringComparison]::Ordinal)
    if ($verifiedKeeperEnd -gt $verifiedKeeperStart) {
        $verifiedKeeperBody = $mainContent.Substring($verifiedKeeperStart,$verifiedKeeperEnd-$verifiedKeeperStart)
    }
}
$verifiedKeeperCalls = ([regex]::Matches($completionBody,[regex]::Escape('Get-VerifiedKeeperHandle -Keeper $keeper -ExpectedPath $path'))).Count
Assert-Check (
    $scanIdentityCaptured -and
    $stopIdentityRead -and
    $globalStopCall -and
    $ruleStopCall -and
    $keeperHandleValidated -and
    $verifiedKeeperCalls -eq 2 -and
    $verifiedKeeperBody.Contains('OpenProcessForVerification') -and
    $verifiedKeeperBody.Contains('TryGetProcessIdentity') -and
    $verifiedKeeperBody.Contains('Test-KeeperProcessIdentity') -and
    $verifiedKeeperBody.Contains('Test-NativeProcessHandleRunning') -and
    $verifiedKeeperBody.Contains('CloseProcessHandle($keeperHandle)') -and
    $verifiedKeeperBody.Contains('$verifiedHandle = $keeperHandle') -and
    $keeperVerificationFailedSkips -eq 2 -and
    $keeperHandleDisposals -eq 2
) 'Identité vérifiée sur le handle natif, keeper épinglé et revérifié avant les deux chemins de terminaison'

$keeperStart = $mainContent.IndexOf('function Select-Keeper {', [System.StringComparison]::Ordinal)
$keeperEnd = $mainContent.IndexOf('function Refresh-Dashboard {', $keeperStart, [System.StringComparison]::Ordinal)
Assert-Check (($keeperStart -ge 0) -and ($keeperEnd -gt $keeperStart)) 'Fonction de sélection du keeper présente'
$keeperBody = $mainContent.Substring($keeperStart, $keeperEnd - $keeperStart)
Assert-Check (
    $keeperBody.Contains('$storedIdentity.StartTime') -and
    $keeperBody.Contains('Test-ProcessIdentity') -and
    $keeperBody.Contains('StartTime = [datetime]$keeper.StartTime') -and
    -not $mainContent.Contains('$script:GlobalKeepers[$path] = [int]$items[0].Id') -and
    -not $mainContent.Contains('$script:Keepers[$path] = [int]$items[0].Id')
) 'Identité du keeper revalidée par PID et heure de démarrage ; PID seul refusé'

$ruleSectionStart = $mainContent.IndexOf('# Per-executable rules remain active when global mode is disabled.', [System.StringComparison]::Ordinal)
$ruleSectionEnd = $mainContent.IndexOf('# Drop stale keeper entries', $ruleSectionStart, [System.StringComparison]::Ordinal)
Assert-Check (($ruleSectionStart -ge 0) -and ($ruleSectionEnd -gt $ruleSectionStart)) 'Section des règles individuelles trouvée'
$ruleSectionBody = $mainContent.Substring($ruleSectionStart, $ruleSectionEnd - $ruleSectionStart)
Assert-Check (
    $ruleSectionBody.Contains('$ruleKeeperTable = $script:Keepers') -and
    $ruleSectionBody.Contains('if ($script:GlobalEnabled) { $ruleKeeperTable = $script:GlobalKeepers }') -and
    $ruleSectionBody.Contains('-KeeperTable $ruleKeeperTable') -and
    -not $ruleSectionBody.Contains('-KeeperTable $script:Keepers')
) 'Mode global et règles individuelles partagent le même keeper pour un exécutable'

# Startup-task changes fail closed when Task Scheduler cannot be inspected.
$startupQueryStart = $mainContent.IndexOf('function Test-StartupTaskExists {', [System.StringComparison]::Ordinal)
$startupQueryEnd = $mainContent.IndexOf('function Set-StartupTask {', $startupQueryStart, [System.StringComparison]::Ordinal)
Assert-Check (($startupQueryStart -ge 0) -and ($startupQueryEnd -gt $startupQueryStart)) 'Fonction de vérification de la tâche planifiée trouvée'
$startupQueryBody = $mainContent.Substring($startupQueryStart, $startupQueryEnd - $startupQueryStart)
Assert-Check (
    $startupQueryBody.Contains("New-Object -ComObject 'Schedule.Service'") -and
    $startupQueryBody.Contains('$rootFolder.GetTasks(1)') -and
    $startupQueryBody.Contains('[System.Runtime.InteropServices.Marshal]::FinalReleaseComObject') -and
    $startupQueryBody.Contains("Impossible de vérifier l'état de la tâche de démarrage")
) 'Inspection exacte de la tâche de démarrage et libération des objets COM'

$startupLoadStart = $mainContent.IndexOf('# Load config before building the interface.', [System.StringComparison]::Ordinal)
$startupLoadEnd = $mainContent.IndexOf('# ------------------------------ WPF interface', $startupLoadStart, [System.StringComparison]::Ordinal)
Assert-Check (($startupLoadStart -ge 0) -and ($startupLoadEnd -gt $startupLoadStart)) 'Initialisation de la tâche de démarrage trouvée'
$startupLoadBody = $mainContent.Substring($startupLoadStart, $startupLoadEnd - $startupLoadStart)
Assert-Check (
    $startupLoadBody.Contains('$script:StartWithWindows = [bool](Test-StartupTaskExists)') -and
    $startupLoadBody.Contains('La dernière valeur enregistrée est conservée') -and
    -not $startupLoadBody.Contains('schtasks.exe /Query') -and
    -not $startupLoadBody.Contains('$script:StartWithWindows = $false')
) 'Au démarrage, une erreur du planificateur ne devient pas un faux état désactivé'

$systemExecutablePathStart = $mainContent.IndexOf('function Get-WindowsSystemExecutablePath {', [System.StringComparison]::Ordinal)
$startupCommandStart = $mainContent.IndexOf('function Invoke-Schtasks {', [System.StringComparison]::Ordinal)
$systemExecutablePathBody = ''
if ($systemExecutablePathStart -ge 0 -and $startupCommandStart -gt $systemExecutablePathStart) {
    $systemExecutablePathBody = $mainContent.Substring($systemExecutablePathStart, $startupCommandStart - $systemExecutablePathStart)
}
Assert-Check (
    $systemExecutablePathBody.Contains('$systemDirectory = [string][System.Environment]::SystemDirectory') -and
    $systemExecutablePathBody.Contains('[IO.Path]::GetFileName($FileName) -cne $FileName') -and
    $systemExecutablePathBody.Contains('Join-Path $systemDirectory $FileName') -and
    $systemExecutablePathBody.Contains('Test-Path -LiteralPath $executablePath -PathType Leaf') -and
    -not $systemExecutablePathBody.Contains('$env:SystemRoot')
) 'Le chemin des exécutables système provient de l’API du système et refuse un nom contenant un chemin alternatif'

$startupCommandEnd = $mainContent.IndexOf('function Set-StartupTask {', $startupCommandStart, [System.StringComparison]::Ordinal)
Assert-Check (($startupCommandStart -ge 0) -and ($startupCommandEnd -gt $startupCommandStart)) 'Wrapper schtasks.exe isolé du PATH'
$startupCommandBody = $mainContent.Substring($startupCommandStart, $startupCommandEnd - $startupCommandStart)
Assert-Check (
    $startupCommandBody.Contains("Get-WindowsSystemExecutablePath -FileName 'schtasks.exe'") -and
    $startupCommandBody.Contains('& $taskExe @Arguments') -and
    -not $startupCommandBody.Contains('$env:SystemRoot') -and
    -not $startupCommandBody.Contains('& schtasks.exe') -and
    -not $mainContent.Contains('& schtasks.exe')
) 'schtasks.exe est résolu via Get-WindowsSystemExecutablePath, indépendamment de SystemRoot et de PATH'

$startupTaskStart = $startupCommandEnd
$startupTaskEnd = $mainContent.IndexOf('function Show-GuardNotification {', $startupTaskStart, [System.StringComparison]::Ordinal)
Assert-Check ($startupTaskEnd -gt $startupTaskStart) 'Fonction de configuration de la tâche planifiée trouvée'
$startupTaskBody = $mainContent.Substring($startupTaskStart, $startupTaskEnd - $startupTaskStart)
$unregisterTaskCall = $startupTaskBody.IndexOf('Unregister-ScheduledTask -TaskName $script:StartupTaskName -TaskPath', [System.StringComparison]::Ordinal)
$taskExistsGuard = $startupTaskBody.IndexOf('if ($taskExists)', [System.StringComparison]::Ordinal)
$deletePresenceCheck = $startupTaskBody.IndexOf('if (Test-StartupTaskExists)', $unregisterTaskCall, [System.StringComparison]::Ordinal)
$disabledStateUpdate = $startupTaskBody.IndexOf('$script:StartWithWindows = $false', [System.StringComparison]::Ordinal)
Assert-Check (
    $startupTaskBody.Contains('$taskExists = Test-StartupTaskExists') -and
    $startupTaskBody.Contains('$createExitCode = Invoke-Schtasks -Arguments @(') -and
    -not $startupTaskBody.Contains('$LASTEXITCODE') -and
    $startupTaskBody.Contains('if ($createExitCode -ne 0)') -and
    $startupTaskBody.Contains('if (-not (Test-StartupTaskExists))') -and
    ($taskExistsGuard -ge 0) -and
    ($unregisterTaskCall -gt $taskExistsGuard) -and
    ($deletePresenceCheck -gt $unregisterTaskCall) -and
    ($disabledStateUpdate -gt $deletePresenceCheck) -and
    $startupTaskBody.Contains('-Confirm:$false -ErrorAction Stop')
) 'Création/suppression contrôlée et vérifiée avant mise à jour de l’état'

# Settings must restore the checkbox and reconcile the requested value after errors.
$saveSettingsStart = $mainContent.IndexOf("(Get-Control 'SaveSettingsButton').Add_Click({", [System.StringComparison]::Ordinal)
$saveSettingsEnd = $mainContent.IndexOf("(Get-Control 'BackupConfigButton').Add_Click({", $saveSettingsStart, [System.StringComparison]::Ordinal)
Assert-Check (($saveSettingsStart -ge 0) -and ($saveSettingsEnd -gt $saveSettingsStart)) 'Gestionnaire d’enregistrement des paramètres trouvé'
$saveSettingsBody = $mainContent.Substring($saveSettingsStart, $saveSettingsEnd - $saveSettingsStart)
Assert-Check (
    $saveSettingsBody.Contains('$previousStartWithWindows = [bool]$script:StartWithWindows') -and
    $saveSettingsBody.Contains('$requestedStartWithWindows = [bool](Get-Control ''StartupCheck'').IsChecked') -and
    $saveSettingsBody.Contains('$script:Options.RestoreOnTrayDoubleClick = [bool](Get-Control ''RestoreOnTrayDoubleClickCheck'').IsChecked') -and
    $saveSettingsBody.Contains('Set-StartupTask -Enable $requestedStartWithWindows') -and
    $saveSettingsBody.Contains('$script:StartWithWindows = [bool](Test-StartupTaskExists)') -and
    $saveSettingsBody.Contains('(Get-Control ''StartupCheck'').IsChecked = [bool]$script:StartWithWindows')
) 'Enregistrement restaure l’état connu et la case UI si la tâche ne peut pas être appliquée'

# Restore must update both the visible controls and the live runtime state.
$restoreStart = $mainContent.IndexOf("(Get-Control 'RestoreConfigButton').Add_Click({", [System.StringComparison]::Ordinal)
$restoreEnd = $mainContent.IndexOf('# Live text filters.', $restoreStart, [System.StringComparison]::Ordinal)
Assert-Check (($restoreStart -ge 0) -and ($restoreEnd -gt $restoreStart)) 'Gestionnaire de restauration de configuration trouvé'
$restoreBody = $mainContent.Substring($restoreStart, $restoreEnd - $restoreStart)
Assert-Check (
    $restoreBody.Contains('Import-ConfigurationObject $data') -and
    $restoreBody.Contains('(Get-Control ''RestoreOnTrayDoubleClickCheck'').IsChecked = $script:Options.RestoreOnTrayDoubleClick') -and
    $restoreBody.Contains('$script:Timer.Interval = [TimeSpan]::FromSeconds($script:ScanIntervalSeconds)') -and
    $restoreBody.Contains('$menuPause.Checked = $script:MonitoringPaused') -and
    $restoreBody.Contains('$menuGlobal.Checked = $script:GlobalEnabled') -and
    $restoreBody.Contains('$menuEnforce.Checked = $script:EnforcementEnabled') -and
    $restoreBody.Contains('Set-StartupTask -Enable ([bool]$script:StartWithWindows)') -and
    $restoreBody.Contains('Test-StartupTaskExists') -and
    $restoreBody.Contains('$previousStartWithWindows') -and
    $restoreBody.Contains('(Get-Control ''StartupCheck'').IsChecked = [bool]$script:StartWithWindows') -and
    $restoreBody.Contains('Save-Configuration')
) 'Restauration synchronise timer, menu, tâche réelle et case UI après vérification'
# Verify every entry in the source checksum manifest, including text and binary files.
$manifestPath = Join-Path $repositoryRoot 'SHA256SUMS.txt'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw 'SHA256SUMS.txt was not found.'
}
$manifestLines = @(Get-Content -LiteralPath $manifestPath -ErrorAction Stop)
$manifestEntryPattern = '^(?<hash>[A-Fa-f0-9]{64})\s+(?<name>[A-Za-z0-9_.-]+)\s*$'
$manifestEntries = @(
    foreach ($manifestLine in $manifestLines) {
        if ([string]::IsNullOrWhiteSpace($manifestLine)) { continue }
        if ($manifestLine -notmatch $manifestEntryPattern) {
            throw ("Invalid SHA256SUMS.txt entry: {0}" -f $manifestLine)
        }
        [pscustomobject]@{
            Hash = $Matches['hash'].ToLowerInvariant()
            Name = $Matches['name']
        }
    }
)
$expectedManifestNames = @(
    'MultiInstanceGuard.ps1',
    'Install-MultiInstanceGuard.ps1',
    'Uninstall-MultiInstanceGuard.ps1',
    'Build-EXE.ps1',
    'MultiInstanceGuard.ico',
    'README.txt',
    'VALIDATION.txt'
) | Sort-Object
$actualManifestNames = @($manifestEntries | ForEach-Object { $_.Name } | Sort-Object)
$manifestDifferences = @(
    Compare-Object -ReferenceObject $expectedManifestNames -DifferenceObject $actualManifestNames -CaseSensitive
)
$duplicateManifestNames = @(
    $manifestEntries | Group-Object -Property Name | Where-Object { $_.Count -ne 1 }
)
Assert-Check (
    $manifestEntries.Count -eq 7 -and
    $manifestDifferences.Count -eq 0 -and
    $duplicateManifestNames.Count -eq 0
) 'SHA256SUMS.txt contient exactement les sept fichiers attendus, sans doublon'
$shaProvider = [System.Security.Cryptography.SHA256]::Create()
$utf8WithoutBom = New-Object System.Text.UTF8Encoding($false)
$utf8WithBom = New-Object System.Text.UTF8Encoding($true)
try {
    foreach ($entry in $manifestEntries) {
        $entryPath = Join-Path $repositoryRoot $entry.Name
        if (-not (Test-Path -LiteralPath $entryPath -PathType Leaf)) {
            throw ("SHA256SUMS.txt references a missing file: {0}" -f $entry.Name)
        }

        if ($entry.Name -ieq 'MultiInstanceGuard.ico') {
            # Binary assets are hashed byte-for-byte, without text conversion.
            $entryBytes = [System.IO.File]::ReadAllBytes($entryPath)
        } else {
            # Normalize checkout line endings while preserving the original UTF-8 BOM.
            $rawEntryBytes = [System.IO.File]::ReadAllBytes($entryPath)
            $hasUtf8Bom = (
                $rawEntryBytes.Length -ge 3 -and
                $rawEntryBytes[0] -eq 0xEF -and
                $rawEntryBytes[1] -eq 0xBB -and
                $rawEntryBytes[2] -eq 0xBF
            )
            $entryText = [System.IO.File]::ReadAllText($entryPath)
            $entryText = $entryText.Replace(([string][char]13 + [string][char]10),[string][char]10)
            $entryBytes = $utf8WithoutBom.GetBytes($entryText)
            if ($hasUtf8Bom) {
                $entryBytes = [byte[]]($utf8WithBom.GetPreamble() + $entryBytes)
            }
        }

        $actualHash = ([BitConverter]::ToString($shaProvider.ComputeHash($entryBytes))).Replace('-','').ToLowerInvariant()
        Assert-Check ($actualHash -eq $entry.Hash) ("SHA256SUMS.txt correspond à {0}" -f $entry.Name)
    }
} finally {
    $shaProvider.Dispose()
}

# Run the focused identity/policy suite from the same Windows PowerShell 5.1
# process used by the base-branch workflow. This avoids relying on workflow-file
# changes inside the PR, which GitHub may not use for pull_request events.
# Exercise process explorer row preservation as a pure PID/path/start-time decision.
$processSelectionTestPath = Join-Path $PSScriptRoot 'Test-ProcessSelectionIdentity.ps1'
if (-not (Test-Path -LiteralPath $processSelectionTestPath -PathType Leaf)) {
    throw 'tests/Test-ProcessSelectionIdentity.ps1 was not found.'
}
$processSelectionTestContent = [System.IO.File]::ReadAllText($processSelectionTestPath)
$processSelectionCaseCount = [regex]::Matches(
    $processSelectionTestContent,
    '(?m)^\s*Name\s*='
).Count
Assert-Check (
    $processSelectionTestContent.Contains('Test-ProcessSelectionIdentity') -and
    $processSelectionTestContent.Contains('A reused PID with a different start time is rejected') -and
    $processSelectionTestContent.Contains('An unknown captured start time is rejected') -and
    $processSelectionTestContent.Contains('An unknown current start time is rejected') -and
    $processSelectionCaseCount -eq 9
) 'La suite de sélection vérifie les neuf cas PID/chemin/heure de démarrage'
& $processSelectionTestPath

$processIdentityTestPath = Join-Path $PSScriptRoot 'Test-ProcessIdentity.ps1'
if (-not (Test-Path -LiteralPath $processIdentityTestPath -PathType Leaf)) {
    throw 'tests/Test-ProcessIdentity.ps1 was not found.'
}
$processIdentityTestContent = [System.IO.File]::ReadAllText($processIdentityTestPath)
Assert-Check (
    $processIdentityTestContent.Contains('$identityCases.Count -ne 9') -and
    $processIdentityTestContent.Contains('$policyCases.Count -ne 20') -and
    $processIdentityTestContent.Contains('$keeperIdentityCases.Count -ne 4') -and
    $processIdentityTestContent.Contains('$keeperTestCount -ne 7') -and
    $processIdentityTestContent.Contains('$totalCases -ne 40')
) 'La suite verrouille les 40 cas attendus selon la répartition 9/20/4/7'
& $processIdentityTestPath

# Compile the production C# helper and exercise native queries against
# this test process and a controlled child that exits naturally. The test never
# invokes the native termination method.
$nativeProcessHandleTestPath = Join-Path $PSScriptRoot 'Test-NativeProcessHandle.ps1'
if (-not (Test-Path -LiteralPath $nativeProcessHandleTestPath -PathType Leaf)) {
    throw 'tests/Test-NativeProcessHandle.ps1 was not found.'
}
$nativeProcessHandleTestContent = [System.IO.File]::ReadAllText($nativeProcessHandleTestPath)
Assert-Check (
    $nativeProcessHandleTestContent.Contains('Add-Type -TypeDefinition $nativeSourceMatch.Groups') -and
    $nativeProcessHandleTestContent.Contains('$scanStopCallbackSource') -and
    $nativeProcessHandleTestContent.Contains("'\`$scanStopCallbackSource\s*=") -and
    $nativeProcessHandleTestContent.Contains('Add-Type -TypeDefinition $stopCallbackCompilationSource') -and
    $nativeProcessHandleTestContent.Contains('ScanStopCallbackTestProbe]::Handler') -and
    $nativeProcessHandleTestContent.Contains('[MultiInstanceGuard.ScanStopCallback]::BeginStopPipeline(') -and
    $nativeProcessHandleTestContent.Contains('ScanStopCallback]::WaitForCompletion(0)') -and
    $nativeProcessHandleTestContent.Contains('ScanStopCallbackTestProbe]::Reset()') -and
    $nativeProcessHandleTestContent.Contains('public static void Reset()') -and
    $nativeProcessHandleTestContent.Contains('Completed.Reset();') -and
    $nativeProcessHandleTestContent.Contains('ScanStopCallbackTestProbe]::Wait(15000)') -and
    $nativeProcessHandleTestContent.Contains('finally { Completed.Set(); }') -and
    $nativeProcessHandleTestContent.Contains('$callbackCompleted -and $callbackProductionCompleted -and $callbackStoppedPipeline -and $callbackClosedRunspace') -and
    $nativeProcessHandleTestContent.Contains('OpenProcessForTermination(0,[ref]$invalidError)') -and
    $nativeProcessHandleTestContent.Contains('TryGetProcessIdentity(') -and
    $nativeProcessHandleTestContent.Contains('IsProcessCritical(') -and
    $nativeProcessHandleTestContent.Contains('OpenProcessForVerification(') -and
    $nativeProcessHandleTestContent.Contains('TryIsProcessRunning(') -and
    $nativeProcessHandleTestContent.Contains('$verificationHandle -ne [IntPtr]::Zero') -and
    $nativeProcessHandleTestContent.Contains('WaitForExit(15000)') -and
    $nativeProcessHandleTestContent.Contains('$childVerificationHandle') -and
    $nativeProcessHandleTestContent.Contains('remains signaled after the original PID exits') -and
    $nativeProcessHandleTestContent.Contains('$script:NativeProcessHandleTestCount -ne 16') -and
    $nativeProcessHandleTestContent.Contains('BeginStop callback stops a running pipeline and completes runspace cleanup') -and
    $nativeProcessHandleTestContent.Contains('CompletedPipelineState = stoppedPowerShell == null') -and
    $nativeProcessHandleTestContent.Contains("PipelineState -eq 'Stopped'") -and
    $nativeProcessHandleTestContent.Contains('StateInfo.State.ToString() -ne ''Closed''') -and
    -not $nativeProcessHandleTestContent.Contains('::TerminateProcessOnHandle(')
) 'La suite native compile les deux helpers C# de production, attend le retour complet du callback BeginStop et verrouille seize assertions sans terminer de processus'
& $nativeProcessHandleTestPath

# Verify that global exclusions do not suppress individually configured rules.
$globalExclusionTestPath = Join-Path $PSScriptRoot 'Test-GlobalExclusions.ps1'
if (-not (Test-Path -LiteralPath $globalExclusionTestPath -PathType Leaf)) {
    throw 'tests/Test-GlobalExclusions.ps1 was not found.'
}
& $globalExclusionTestPath


# Exercise shutdown admission and deferred-dispatcher callback guards without WPF.
$exitLifecycleTestPath = Join-Path $PSScriptRoot 'Test-ExitLifecycle.ps1'
if (-not (Test-Path -LiteralPath $exitLifecycleTestPath -PathType Leaf)) {
    throw 'tests/Test-ExitLifecycle.ps1 was not found.'
}
$exitLifecycleTestContent = [System.IO.File]::ReadAllText($exitLifecycleTestPath)
$exitLifecycleAssertionCount = [regex]::Matches(
    $exitLifecycleTestContent,
    '(?m)^\s*Assert-ExitLifecycleCase\s*\('
).Count
Assert-Check (
    $exitLifecycleTestContent.Contains('Test-ScanAdmission') -and
    $exitLifecycleTestContent.Contains('New-QueuedUiCallback') -and
    $exitLifecycleTestContent.Contains('$script:Window.Add_Closing({') -and
    $exitLifecycleAssertionCount -eq 8
) 'La suite du cycle d’arrêt verrouille les huit contrôles, y compris la fermeture directe de la fenêtre'
& $exitLifecycleTestPath

# Test the independent single/double-click decision independently of WPF.
$trayGestureTestPath = Join-Path $PSScriptRoot 'Test-TrayGesture.ps1'
if (-not (Test-Path -LiteralPath $trayGestureTestPath -PathType Leaf)) {
    throw 'tests/Test-TrayGesture.ps1 was not found.'
}
$trayGestureTestContent = [System.IO.File]::ReadAllText($trayGestureTestPath)
$trayGestureCaseCount = [regex]::Matches(
    $trayGestureTestContent,
    '(?m)^\s*Name\s*='
).Count
Assert-Check (
    $trayGestureTestContent.Contains("'Test-TrayRestoreGesture'") -and
    $trayGestureTestContent.Contains('$script:TrayGestureTestCount -ne 8') -and
    $trayGestureTestContent.Contains('The pending single-click timer must stop in Exit-Guard, accepted Closing and Closed.') -and
    $trayGestureTestContent.Contains('$script:Window.Add_Closing({') -and
    $trayGestureTestContent.Contains('$script:Window.Add_Closed({') -and
    $trayGestureCaseCount -eq 8
) 'La suite NotifyIcon verrouille les huit combinaisons et la libération du timer sur les trois chemins de sortie'
& $trayGestureTestPath

# Run mocked startup-task behavior tests. Their command shims guarantee that
# no real Windows scheduled task is created, queried or removed by this suite.
$startupTaskTestPath = Join-Path $PSScriptRoot 'Test-StartupTask.ps1'
if (-not (Test-Path -LiteralPath $startupTaskTestPath -PathType Leaf)) {
    throw 'tests/Test-StartupTask.ps1 was not found.'
}
$startupTaskTestContent = [System.IO.File]::ReadAllText($startupTaskTestPath)
Assert-Check (
    $startupTaskTestContent.Contains('function Test-StartupTaskExists') -and
    $startupTaskTestContent.Contains('function Unregister-ScheduledTask') -and
    $startupTaskTestContent.Contains('function Invoke-Schtasks') -and
    $startupTaskTestContent.Contains('$script:StartupTaskTestCount -ne 9')
) 'La suite de démarrage utilise des mocks et verrouille les neuf scénarios attendus'
& $startupTaskTestPath

# Run installation/uninstallation contracts in the same Windows PowerShell 5.1
# job. This checks profile-scoped paths, shortcut creation, UAC-only task
# elevation, task postconditions and the installer/uninstaller SHA manifest.
$installerContractTestPath = Join-Path $PSScriptRoot 'Validate-Installer.ps1'
if (-not (Test-Path -LiteralPath $installerContractTestPath -PathType Leaf)) {
    throw 'tests/Validate-Installer.ps1 was not found.'
}
& $installerContractTestPath

# Exercise installer filesystem transactions with isolated temporary profile paths
# and a fake WScript.Shell object. No real COM shortcut, scheduled task or UAC
# operation is invoked by this integration suite.
$installerTransactionTestPath = Join-Path $PSScriptRoot 'Test-InstallerTransaction.ps1'
if (-not (Test-Path -LiteralPath $installerTransactionTestPath -PathType Leaf)) {
    throw 'tests/Test-InstallerTransaction.ps1 was not found.'
}
$installerTransactionTestContent = [System.IO.File]::ReadAllText($installerTransactionTestPath)
$transactionAssertionCount = [regex]::Matches(
    $installerTransactionTestContent,
    '(?m)^\s*Assert-TransactionTest -Condition\b'
).Count
Assert-Check (
    $installerTransactionTestContent.Contains('ExistingUpgradeRollback') -and
    $installerTransactionTestContent.Contains('FreshInstallRollback') -and
    $installerTransactionTestContent.Contains('SuccessfulUpgrade') -and
    $installerTransactionTestContent.Contains('ConcurrentInstallAndUninstallBlocked') -and
    $installerTransactionTestContent.Contains('InstallerTransactionUninstallerPath') -and
    $installerTransactionTestContent.Contains('function Invoke-InstallerTransactionMutexProbe') -and
    $installerTransactionTestContent.Contains('BeginInvoke()') -and
    $transactionAssertionCount -eq 24 -and
    $installerTransactionTestContent.Contains('Unmanaged files and legacy BAT wrappers are restored after rollback') -and
    $installerTransactionTestContent.Contains('An upgrade starts with all three legacy BAT wrappers and completes successfully') -and
    $installerTransactionTestContent.Contains('A successful upgrade preserves user data and removes all legacy BAT wrappers') -and
    $installerTransactionTestContent.Contains('A spoofed inherited SystemRoot cannot redirect the uninstaller shortcut away from the OS SystemDirectory') -and
    $installerTransactionTestContent.Contains('WriteAllText($this.Path, [string]$this.TargetPath') -and
    $installerTransactionTestContent.Contains('Do not place a PowerShell executable inside it')
) 'La suite transactionnelle couvre les quatre scénarios et verrouille ses 24 assertions, dont la résistance à SystemRoot falsifié et la restauration des deux raccourcis'
& $installerTransactionTestPath



foreach ($check in $script:PassedChecks) {
    Write-Host ("[OK] {0}" -f $check) -ForegroundColor Green
}
Write-Host ("Validation statique terminée : {0} contrôle(s) réussi(s)." -f $script:PassedChecks.Count) -ForegroundColor Cyan
Write-Host 'Ces contrôles ne remplacent pas les essais fonctionnels WPF / shell sur Windows.' -ForegroundColor Yellow
