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
Assert-Check ($mainContent -match '\$process\.Id\s+-eq\s+\$ExcludedProcessId' -and $mainContent -match '\$powerShell\.AddArgument\(\[int\]\$PID\)') 'PID du processus applicatif transmis et exclu dans le worker'

$stopStart = $mainContent.IndexOf('function Stop-GuardDuplicate {', [System.StringComparison]::Ordinal)
$stopEnd = $mainContent.IndexOf('function Select-Keeper {', $stopStart, [System.StringComparison]::Ordinal)
Assert-Check (($stopStart -ge 0) -and ($stopEnd -gt $stopStart)) 'Fonction de fermeture isolée trouvée'
$stopBody = $mainContent.Substring($stopStart, $stopEnd - $stopStart)
$lookupIndex = $stopBody.IndexOf('[Diagnostics.Process]::GetProcessById', [System.StringComparison]::Ordinal)
$guardCallIndex = $stopBody.IndexOf('Get-GuardTerminationBlockReason', [System.StringComparison]::Ordinal)
$blockIndex = $stopBody.IndexOf('if ($blockReason)', [System.StringComparison]::Ordinal)
$killIndex = $stopBody.IndexOf('$fresh.Kill()', [System.StringComparison]::Ordinal)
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
    $mainContent.Contains('$ApplicationImagePath')
)
Assert-Check (
    ($lookupIndex -ge 0) -and
    ($guardCallIndex -gt $lookupIndex) -and
    ($blockIndex -gt $guardCallIndex) -and
    ($killIndex -gt $blockIndex) -and
    ($guardFunctionIndex -ge 0) -and
    $guardFailClosed
) 'Identité du processus et barrières de sécurité vérifiées avant Kill()'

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

Assert-Check (
    $mainContent.Contains('$script:ProtectedApplicationImagePath') -and
    $mainContent.Contains('$ExcludedApplicationImagePath') -and
    $mainContent.Contains('$powerShell.AddArgument([string]$script:ProtectedApplicationImagePath)') -and
    $mainContent.Contains('function Get-ApplicationFilePath')
) 'Chemin de l’EXE applicatif protégé dans l’inventaire et avant fermeture'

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
Assert-Check (
    $completionBody.Contains('$script:MonitoringPaused -and -not $script:ManualScanPending') -and
    $completionBody.Contains('Stop-GuardDuplicate $item')
) 'Pause vérifiée avant traitement des résultats et actions de surveillance'
$stopScanStart = $mainContent.IndexOf('function Stop-GuardScan {', [System.StringComparison]::Ordinal)
$stopScanEnd = $mainContent.IndexOf('function Queue-UiAction {', $stopScanStart, [System.StringComparison]::Ordinal)
$stopScanBody = $mainContent.Substring($stopScanStart, $stopScanEnd - $stopScanStart)
Assert-Check (
    $stopScanBody.Contains('$powerShellToStop.BeginStop') -and
    $stopScanBody.Contains('$stoppedPowerShell.EndStop')
) 'Arrêt asynchrone du worker lors de la fermeture'

# Verify the scan-time identity is carried into both enforcement paths.
$scanIdentityCaptured = $scanBody.Contains('StartTime = $startTime')
$stopIdentityRead = $stopBody.Contains('$expectedStart = Get-ProcessStartTime $Process')
$globalStopCall = $completionBody.Contains("Stop-GuardDuplicate $item $path 'GLOBAL'")
$ruleStopCall = $completionBody.Contains("Stop-GuardDuplicate $item $path 'RÈGLE'")
Assert-Check (
    $scanIdentityCaptured -and
    $stopIdentityRead -and
    $globalStopCall -and
    $ruleStopCall
) 'Heure de démarrage capturée au scan et transmise aux deux chemins de fermeture'

# The source checksum manifest must describe the exact checked-in application script.
$manifestPath = Join-Path $repositoryRoot 'SHA256SUMS.txt'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw 'SHA256SUMS.txt was not found.'
}
$manifestLines = @(Get-Content -LiteralPath $manifestPath -ErrorAction Stop)
$sourceHashEntries = @(
    $manifestLines | Where-Object {
        $_ -match '^[A-Fa-f0-9]{64}\s+MultiInstanceGuard\.ps1\s*$'
    }
)
Assert-Check ($sourceHashEntries.Count -eq 1) 'Une seule entrée de hash source existe dans SHA256SUMS.txt'
$expectedSourceHash = ($sourceHashEntries[0] -split '\s+')[0].ToLowerInvariant()
# Normalize the working-tree line endings so the manifest hash matches the
# canonical Git blob on Windows runners with either LF or CRLF checkout.
$sourceText = [System.IO.File]::ReadAllText($mainScriptPath)
$sourceText = $sourceText.Replace("`r`n","`n")
$utf8WithBom = New-Object System.Text.UTF8Encoding($true)
$sourceBytes = [byte[]]($utf8WithBom.GetPreamble() + $utf8WithBom.GetBytes($sourceText))
$shaProvider = [System.Security.Cryptography.SHA256]::Create()
try {
    $actualSourceHash = ([BitConverter]::ToString($shaProvider.ComputeHash($sourceBytes))).Replace('-','').ToLowerInvariant()
} finally {
    $shaProvider.Dispose()
}
Assert-Check ($actualSourceHash -eq $expectedSourceHash) 'SHA256SUMS.txt correspond au script MultiInstanceGuard.ps1'

foreach ($check in $script:PassedChecks) {
    Write-Host ("[OK] {0}" -f $check) -ForegroundColor Green
}
Write-Host ("Validation statique terminée : {0} contrôle(s) réussi(s)." -f $script:PassedChecks.Count) -ForegroundColor Cyan
Write-Host 'Ces contrôles ne remplacent pas les essais fonctionnels WPF / shell sur Windows.' -ForegroundColor Yellow
