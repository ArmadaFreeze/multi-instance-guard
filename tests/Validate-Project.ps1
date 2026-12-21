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

# Regression guards for safety-critical defaults and process identity checks.
Assert-Check ($mainContent -match '\$script:EnforcementEnabled\s*=\s*\$false') 'Fermeture automatique désactivée par défaut'
Assert-Check ($mainContent -match '\$script:GlobalEnabled\s*=\s*\$false') 'Mode global désactivé par défaut'
Assert-Check ($mainContent -match '\$proc\.Id\s+-eq\s+\$PID') 'PID du processus applicatif ignoré pendant le scan'

Assert-Check (
    $mainContent.Contains('$script:ApplicationExecutableIdentityRequired = [string]::IsNullOrWhiteSpace([string]$PSCommandPath)') -and
    $mainContent.Contains('$currentProcess = [Diagnostics.Process]::GetCurrentProcess()') -and
    $mainContent.Contains('$script:ProtectedApplicationImagePath = [IO.Path]::GetFullPath($currentImage)')
) 'Identité de l’EXE compilé capturée avec politique de refus si inconnue'

$scanStart = $mainContent.IndexOf('function Invoke-GuardScan {', [System.StringComparison]::Ordinal)
$scanEnd = $mainContent.IndexOf('function Queue-UiAction {', $scanStart, [System.StringComparison]::Ordinal)
Assert-Check (($scanStart -ge 0) -and ($scanEnd -gt $scanStart)) 'Fonction de scan isolée trouvée'
$scanBody = $mainContent.Substring($scanStart, $scanEnd - $scanStart)
$ownImageFilterIndex = $scanBody.IndexOf('$script:ProtectedApplicationImagePath', [System.StringComparison]::Ordinal)
$processSnapshotIndex = $scanBody.IndexOf('$processes.Add([pscustomobject]@{', [System.StringComparison]::Ordinal)
Assert-Check (($ownImageFilterIndex -ge 0) -and ($processSnapshotIndex -gt $ownImageFilterIndex)) 'EXE applicatif exclu du snapshot avant regroupement'

$stopStart = $mainContent.IndexOf('function Stop-GuardDuplicate {', [System.StringComparison]::Ordinal)
$stopEnd = $mainContent.IndexOf('function Select-Keeper {', $stopStart, [System.StringComparison]::Ordinal)
Assert-Check (($stopStart -ge 0) -and ($stopEnd -gt $stopStart)) 'Fonction de fermeture isolée trouvée'
$stopBody = $mainContent.Substring($stopStart, $stopEnd - $stopStart)
$lookupIndex = $stopBody.IndexOf('[Diagnostics.Process]::GetProcessById', [System.StringComparison]::Ordinal)
$guardCallIndex = $stopBody.IndexOf('Get-GuardTerminationBlockReason', [System.StringComparison]::Ordinal)
$blockIndex = $stopBody.IndexOf('if ($blockReason)', [System.StringComparison]::Ordinal)
$killIndex = $stopBody.IndexOf('$fresh.Kill()', [System.StringComparison]::Ordinal)
Assert-Check (
    ($lookupIndex -ge 0) -and
    ($guardCallIndex -gt $lookupIndex) -and
    ($blockIndex -gt $guardCallIndex) -and
    ($killIndex -gt $blockIndex)
) 'Garde de sécurité fail-closed exécutée après relecture du PID et avant Kill()'

$decisionStart = $mainContent.IndexOf('function Get-GuardTerminationBlockReason {', [System.StringComparison]::Ordinal)
$decisionEnd = $mainContent.IndexOf('function Stop-GuardDuplicate {', $decisionStart, [System.StringComparison]::Ordinal)
Assert-Check (($decisionStart -ge 0) -and ($decisionEnd -gt $decisionStart)) 'Fonction pure de décision de fermeture présente'
$decisionBody = $mainContent.Substring($decisionStart, $decisionEnd - $decisionStart)
$decisionGuards = (
    $decisionBody.Contains('$ExpectedId -eq $ApplicationId') -and
    $decisionBody.Contains('$ActualId -eq $ApplicationId') -and
    $decisionBody.Contains('[string]::IsNullOrWhiteSpace($ExpectedPath)') -and
    $decisionBody.Contains('[string]::IsNullOrWhiteSpace($ActualPath)') -and
    $decisionBody.Contains('$RequireApplicationImagePath -and') -and
    $decisionBody.Contains('$ApplicationImagePath') -and
    $decisionBody.Contains('$criticalNames -contains') -and
    $decisionBody.Contains('$ExpectedPath.StartsWith($WindowsRoot') -and
    $decisionBody.Contains('$ExpectedStartTime -eq [datetime]::MaxValue') -and
    $decisionBody.Contains('$ActualStartTime -eq [datetime]::MaxValue') -and
    $decisionBody.Contains('[StringComparison]::OrdinalIgnoreCase')
)
Assert-Check $decisionGuards 'PID, chemin, horodatage, EXE applicatif et chemins Windows contrôlés'

$scanIdentityCalls = [regex]::Matches($mainContent, '-ExpectedStartTime \(\[datetime\]\$item\.StartTime\)')
Assert-Check ($scanIdentityCalls.Count -eq 2) 'Horodatage capturé transmis aux modes global et règle'

Assert-Check (
    $stopBody -notmatch '\$script:Options\.ProtectCriticalProcesses\s*-and'
) 'Protection des processus critiques indépendante des préférences utilisateur'

$criticalControl = $xamlDocument.SelectSingleNode('//*[@x:Name="ProtectCriticalCheck"]', $namespaceManager)
Assert-Check (
    ($null -ne $criticalControl) -and
    ($criticalControl.GetAttribute('IsEnabled') -eq 'False') -and
    ($criticalControl.GetAttribute('IsChecked') -eq 'True')
) 'Protection critique cochée et non désactivable dans WPF'

$configStart = $mainContent.IndexOf('function Import-ConfigurationObject {', [System.StringComparison]::Ordinal)
$configEnd = $mainContent.IndexOf('function Load-Configuration {', $configStart, [System.StringComparison]::Ordinal)
Assert-Check (($configStart -ge 0) -and ($configEnd -gt $configStart)) 'Importateur de configuration isolé'
$configBody = $mainContent.Substring($configStart, $configEnd - $configStart)
Assert-Check ($configBody.Contains('$script:Options.ProtectCriticalProcesses = $true')) 'Anciennes configurations incapables de désactiver la protection critique'
Assert-Check (
    $mainContent.Contains('$script:Options.ProtectCriticalProcesses = $true')
) 'Sauvegarde des paramètres conserve la protection critique active'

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

foreach ($check in $script:PassedChecks) {
    Write-Host ("[OK] {0}" -f $check) -ForegroundColor Green
}
Write-Host ("Validation statique terminée : {0} contrôle(s) réussi(s)." -f $script:PassedChecks.Count) -ForegroundColor Cyan
Write-Host 'Ces contrôles ne remplacent pas les essais fonctionnels WPF / shell sur Windows.' -ForegroundColor Yellow
