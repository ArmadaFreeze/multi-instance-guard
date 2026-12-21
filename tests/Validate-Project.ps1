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
    $mainContent.Contains('$script:ProtectedApplicationImagePath = $null') -and
    $mainContent.Contains('$currentProcess = [Diagnostics.Process]::GetCurrentProcess()') -and
    $mainContent.Contains('$script:ProtectedApplicationImagePath = [IO.Path]::GetFullPath($currentImage)')
) 'Chemin de l’EXE MultiInstance Guard identifié pour protection'
Assert-Check (
    $mainContent.Contains('[string]::Equals($path,$script:ProtectedApplicationImagePath,[StringComparison]::OrdinalIgnoreCase)')
) 'Toutes les instances du binaire applicatif sont exclues du scan'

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
) 'Garde d’identité fail-closed exécutée avant Kill()'

Assert-Check (
    $stopBody -notmatch '\$script:Options\.ProtectCriticalProcesses\s*-and' -and
    $stopBody.Contains('-ApplicationPath $script:ProtectedApplicationImagePath')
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

# Execute only the pure decision function extracted from the source AST. These
# scenarios do not instantiate or terminate an operating-system process.
$mainTokens = $null
$mainParseErrors = $null
$mainAst = [System.Management.Automation.Language.Parser]::ParseInput(
    $mainContent,
    [ref]$mainTokens,
    [ref]$mainParseErrors
)
$guardAst = $mainAst.Find({
    param($candidate)
    ($candidate -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
        ($candidate.Name -eq 'Get-GuardTerminationBlockReason')
}, $true)
Assert-Check ($null -ne $guardAst) 'Fonction de décision de sécurité présente'
Invoke-Expression $guardAst.Extent.Text

$testStartTime = [datetime]'2026-01-01T12:00:00'
$baselineIdentity = @{
    ExpectedId = 120
    ActualId = 120
    ExpectedPath = 'C:\Apps\sample.exe'
    ActualPath = 'C:\Apps\sample.exe'
    ExpectedStartTime = $testStartTime
    ActualStartTime = $testStartTime
    ApplicationId = 999
    WindowsRoot = 'C:\Windows\'
    ApplicationPath = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe'
}
$baselineReason = Get-GuardTerminationBlockReason @baselineIdentity
Assert-Check ($null -eq $baselineReason) 'Identité ordinaire et complète acceptée'

function Assert-BlockedIdentity {
    param([string]$Description,[hashtable]$Overrides)
    $identity = @{}
    foreach ($key in $baselineIdentity.Keys) { $identity[$key] = $baselineIdentity[$key] }
    foreach ($key in $Overrides.Keys) { $identity[$key] = $Overrides[$key] }
    $reason = Get-GuardTerminationBlockReason @identity
    Assert-Check (-not [string]::IsNullOrWhiteSpace([string]$reason)) $Description
}

Assert-BlockedIdentity 'PID de l’application toujours bloqué' @{ ExpectedId = 999; ActualId = 999 }
Assert-BlockedIdentity 'PID réutilisé ou modifié bloqué' @{ ActualId = 121 }
Assert-BlockedIdentity 'Chemin exécutable modifié bloqué' @{ ActualPath = 'C:\Apps\different.exe' }
Assert-BlockedIdentity 'Heure de démarrage initiale inaccessible bloquée' @{ ExpectedStartTime = [datetime]::MaxValue }
Assert-BlockedIdentity 'Heure de démarrage actuelle inaccessible bloquée' @{ ActualStartTime = [datetime]::MaxValue }
Assert-BlockedIdentity 'Heure de démarrage différente bloquée' @{ ActualStartTime = $testStartTime.AddSeconds(1) }
$script:Options = [ordered]@{ ProtectCriticalProcesses = $false }
Assert-BlockedIdentity 'Nom de processus Windows critique bloqué même si l’ancienne option est false' @{ ExpectedPath = 'C:\Apps\csrss.exe'; ActualPath = 'C:\Apps\csrss.exe' }
$script:Options.ProtectCriticalProcesses = $true
Assert-BlockedIdentity 'Exécutable de MultiInstance Guard protégé' @{ ExpectedPath = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe'; ActualPath = 'C:\Program Files\MultiInstance Guard\MultiInstanceGuard.exe' }
Assert-BlockedIdentity 'Exécutable de MultiInstance Guard protégé sans sensibilité à la casse' @{ ExpectedPath = 'c:\program files\multiinstance guard\MULTIINSTANCEGUARD.EXE'; ActualPath = 'c:\program files\multiinstance guard\MULTIINSTANCEGUARD.EXE' }
Assert-BlockedIdentity 'Chemin sous Windows bloqué' @{ ExpectedPath = 'C:\Windows\System32\unlisted.exe'; ActualPath = 'C:\Windows\System32\unlisted.exe' }
Assert-BlockedIdentity 'Chemin Windows détecté sans sensibilité à la casse' @{ ExpectedPath = 'c:\WINDOWS\System32\unlisted.exe'; ActualPath = 'c:\WINDOWS\System32\unlisted.exe' }
Assert-BlockedIdentity 'Chemin inaccessible bloqué' @{ ExpectedPath = ''; ActualPath = '' }

Assert-Check (
    [regex]::IsMatch($mainContent, 'Stop-GuardDuplicate -Process \$item\.Process -Path \$path -Mode ''GLOBAL'' -ExpectedStartTime \(\[datetime\]\$item\.StartTime\)') -and
    [regex]::IsMatch($mainContent, 'Stop-GuardDuplicate -Process \$item\.Process -Path \$path -Mode ''RÈGLE'' -ExpectedStartTime \(\[datetime\]\$item\.StartTime\)')
) 'Heure de démarrage capturée transmise aux deux modes de surveillance'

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
