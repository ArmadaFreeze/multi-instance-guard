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
$requiredUiNames = @('RulesEmptyState','ExclusionsEmptyState','ProcessesEmptyState','ActivityEmptyState')
$missingUiNames = @($requiredUiNames | Where-Object { $controlNames -cnotcontains $_ })
Assert-Check ($missingUiNames.Count -eq 0) 'États vides présents dans les trois listes principales'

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

# Regression guards for safety-critical defaults and process identity checks.
Assert-Check ($mainContent -match '\$script:EnforcementEnabled\s*=\s*\$false') 'Fermeture automatique désactivée par défaut'
Assert-Check ($mainContent -match '\$script:GlobalEnabled\s*=\s*\$false') 'Mode global désactivé par défaut'
Assert-Check ($mainContent -match '\$proc\.Id\s+-eq\s+\$PID') 'PID du processus applicatif ignoré pendant le scan'

$stopStart = $mainContent.IndexOf('function Stop-GuardDuplicate {', [System.StringComparison]::Ordinal)
$stopEnd = $mainContent.IndexOf('function Select-Keeper {', $stopStart, [System.StringComparison]::Ordinal)
Assert-Check (($stopStart -ge 0) -and ($stopEnd -gt $stopStart)) 'Fonction de fermeture isolée trouvée'
$stopBody = $mainContent.Substring($stopStart, $stopEnd - $stopStart)
$lookupIndex = $stopBody.IndexOf('[Diagnostics.Process]::GetProcessById', [System.StringComparison]::Ordinal)
$pathCheckIndex = $stopBody.IndexOf('[string]::Equals($freshPath,$Path', [System.StringComparison]::Ordinal)
$startTimeCheckIndex = $stopBody.IndexOf('$expectedStart', [System.StringComparison]::Ordinal)
$killIndex = $stopBody.IndexOf('$fresh.Kill()', [System.StringComparison]::Ordinal)
Assert-Check (
    ($lookupIndex -ge 0) -and
    ($pathCheckIndex -gt $lookupIndex) -and
    ($startTimeCheckIndex -gt $pathCheckIndex) -and
    ($killIndex -gt $startTimeCheckIndex)
) 'Identité du processus revalidée avant Kill()'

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


# UI quality regression guards: keyboard feedback, truthful versioning and
# selection-dependent actions should stay predictable after process refreshes.
Assert-Check (
    $mainContent.Contains('Property="IsKeyboardFocused"') -and
    $mainContent.Contains('Value="#8DB8FF"')
) 'États de focus clavier visibles sur les contrôles principaux'
Assert-Check (
    $mainContent.Contains('Text="VERSION 2.0.2"') -and
    $mainContent.Contains('$script:AppVersion = ''2.0.2''')
) 'Version affichée synchronisée avec la version de l’application'
Assert-Check (
    $mainContent.Contains('ToolTipService.ShowOnDisabled="True"') -and
    $mainContent.Contains('IsEnabled = $hasProcessSelection')
) 'Actions de processus indisponibles sans sélection et expliquées'
Assert-Check (
    $mainContent.Contains('$selectedProcessId = [int]$script:ProcessGrid.SelectedItem.PID') -and
    $mainContent.Contains('[string]::Equals($_.Path,$selectedProcessPath,[StringComparison]::OrdinalIgnoreCase)') -and
    $mainContent.Contains('$script:ProcessGrid.SelectedItem = $selectedRow')
) 'Sélection de processus conservée pendant le rafraîchissement si le processus existe toujours'
Assert-Check (
    $mainContent.Contains('Aucun programme ne correspond à cette recherche.') -and
    $mainContent.Contains('Aucun processus ne correspond à cette recherche.') -and
    $mainContent.Contains('Déjà dans les règles')
) 'États vides différenciés et retour visuel lorsqu’un processus est déjà protégé'
Assert-Check (
    $mainContent.Contains('$program.IndexOf($filter,[StringComparison]::OrdinalIgnoreCase)') -and
    $mainContent.Contains('$proc.Path.IndexOf($filter,[StringComparison]::OrdinalIgnoreCase)')
) 'Recherche textuelle littérale insensible à la casse dans les règles et les processus'
Assert-Check (
    $mainContent.Contains('AutomationProperties.Name="Recherche dans les programmes protégés"') -and
    $mainContent.Contains('AutomationProperties.Name="Recherche dans les processus"') -and
    $mainContent.Contains('AutomationProperties.Name="Recherche dans le journal d’activité"')
) 'Champs de recherche nommés pour les technologies d’assistance'
Assert-Check (
    $mainContent.Contains('function Update-ActivityEmptyState') -and
    $mainContent.Contains('Aucun événement ne correspond à cette recherche.') -and
    $mainContent.Contains('Aucun événement enregistré pour le moment.')
) 'État vide du journal synchronisé avec le filtre et le contenu affiché'


# The expensive process metadata enumeration must stay off the WPF dispatcher.
$scanStart = $mainContent.IndexOf('function Invoke-GuardScan {',[System.StringComparison]::Ordinal)
$completionStart = $mainContent.IndexOf('function Complete-GuardScan {',$scanStart,[System.StringComparison]::Ordinal)
Assert-Check (($scanStart -ge 0) -and ($completionStart -gt $scanStart)) 'Fonctions de lancement et de finalisation asynchrones présentes'
$scanLauncher = $mainContent.Substring($scanStart,$completionStart - $scanStart)
Assert-Check (
    $mainContent.Contains('param([int]$CurrentProcessId)') -and
    $mainContent.Contains('[Diagnostics.Process]::GetProcesses()') -and
    $mainContent.Contains('$script:ScanPowerShell.BeginInvoke()') -and
    $mainContent.Contains('$script:ScanPowerShell.EndInvoke($script:ScanAsyncResult)') -and
    $mainContent.Contains('$script:ScanAsyncResult.IsCompleted')
) 'Énumération des processus exécutée de façon asynchrone'
Assert-Check (
    -not $scanLauncher.Contains('[Diagnostics.Process]::GetProcesses()') -and
    $mainContent.Contains('Id = $processId') -and
    $mainContent.Contains('StartTime = $startTime') -and
    $mainContent.Contains('$rawProcess.Dispose()')
) 'Seuls des instantanés de métadonnées quittent le runspace et les handles Process sont libérés'
Assert-Check (
    $mainContent.Contains('if (-not $script:ScanRunspace)') -and
    $mainContent.Contains('Dispose-ScanResources -CloseRunspace')
) 'Runspace réutilisé entre les scans et fermé explicitement à la sortie'
Assert-Check (
    $mainContent.Contains('$script:ScanCompletionTimer.Interval = [TimeSpan]::FromMilliseconds(150)') -and
    $mainContent.Contains('Complete-GuardScan') -and
    $mainContent.Contains('Visibility = [System.Windows.Visibility]::Visible') -and
    $mainContent.Contains('Visibility = [System.Windows.Visibility]::Collapsed')
) 'Retour des résultats sur le dispatcher avec indicateur de progression'
Assert-Check (
    $mainContent.Contains('$script:ScanPowerShell.Stop()') -and
    $mainContent.Contains('Dispose-ScanResources')
) 'Arrêt et libération des ressources de scan à la fermeture de l’application'


# Keep the distributed application checksum aligned with the actual source bytes.
$manifestPath = Join-Path $repositoryRoot 'SHA256SUMS.txt'
$manifestLines = @(Get-Content -LiteralPath $manifestPath -ErrorAction Stop)
$mainManifestEntry = @(
    $manifestLines | Where-Object {
        $_ -match '^[A-Fa-f0-9]{64}\s+MultiInstanceGuard\.ps1\s* Invoke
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

    }
)
Assert-Check ($mainManifestEntry.Count -eq 1) 'Une empreinte SHA-256 unique existe pour le script principal'
$sourceText = [System.IO.File]::ReadAllText($mainScriptPath)
$sourceText = $sourceText.Replace(([string][char]13 + [string][char]10),[string][char]10)
$sourceEncoding = New-Object System.Text.UTF8Encoding($true)
$sourceBytes = [byte[]]($sourceEncoding.GetPreamble() + $sourceEncoding.GetBytes($sourceText))
$shaProvider = [System.Security.Cryptography.SHA256]::Create()
try {
    $sourceHash = ([BitConverter]::ToString($shaProvider.ComputeHash($sourceBytes))).Replace('-','').ToLowerInvariant()
} finally {
    $shaProvider.Dispose()
}
$expectedSourceHash = ($mainManifestEntry[0] -split '\s+')[0].ToLowerInvariant()
Assert-Check ($sourceHash -eq $expectedSourceHash) 'Le manifeste SHA-256 correspond au script principal'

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
