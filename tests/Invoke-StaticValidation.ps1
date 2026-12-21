#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$RepositoryRoot = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = 'Stop'
$RepositoryRoot = [IO.Path]::GetFullPath($RepositoryRoot)
$script:Failures = New-Object 'System.Collections.Generic.List[string]'

function Add-Check {
    param(
        [Parameter(Mandatory=$true)][string]$Name,
        [Parameter(Mandatory=$true)][bool]$Passed,
        [string]$Details = ''
    )

    if ($Passed) {
        Write-Host ("[PASS] {0}" -f $Name) -ForegroundColor Green
    } else {
        $message = $Name
        if ($Details) { $message += " — $Details" }
        $script:Failures.Add($message)
        Write-Host ("[FAIL] {0}" -f $message) -ForegroundColor Red
    }
}

if (-not (Test-Path -LiteralPath $RepositoryRoot -PathType Container)) {
    throw "Repository root does not exist: $RepositoryRoot"
}

Write-Host ("Validating repository: {0}" -f $RepositoryRoot) -ForegroundColor Cyan
Write-Host ("Runtime: Windows PowerShell {0}" -f $PSVersionTable.PSVersion)

# Use the PowerShell parser shipped with the current Windows PowerShell runtime.
$powerShellFiles = @(
    Get-ChildItem -LiteralPath $RepositoryRoot -Filter '*.ps1' -File -Recurse |
        Where-Object { $_.FullName -notmatch '[\\/](dist|bin|obj)[\\/]' }
)

Add-Check -Name 'PowerShell source files were found' -Passed ($powerShellFiles.Count -gt 0)
foreach ($file in $powerShellFiles) {
    $tokens = $null
    $parseErrors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile(
        $file.FullName,
        [ref]$tokens,
        [ref]$parseErrors
    )

    $relativePath = $file.FullName.Substring($RepositoryRoot.Length) -replace '^[\\/]+', ''
    if (@($parseErrors).Count -eq 0) {
        Add-Check -Name ("PowerShell parse: {0}" -f $relativePath) -Passed $true
    } else {
        $details = (@($parseErrors) | ForEach-Object {
            "line $($_.Extent.StartLineNumber), column $($_.Extent.StartColumnNumber): $($_.Message)"
        }) -join '; '
        Add-Check -Name ("PowerShell parse: {0}" -f $relativePath) -Passed $false -Details $details
    }
}

# Extract the application's embedded here-string instead of executing the WPF app.
$mainScriptPath = Join-Path $RepositoryRoot 'MultiInstanceGuard.ps1'
if (Test-Path -LiteralPath $mainScriptPath -PathType Leaf) {
    $mainContent = Get-Content -LiteralPath $mainScriptPath -Raw -Encoding UTF8
    $xamlMatch = [regex]::Match(
        $mainContent,
        '(?ms)^\[xml\]\s*\$xaml\s*=\s*@"\r?\n(?<markup>.*?)^\s*"@\s*$'
    )

    Add-Check -Name 'Embedded WPF XAML block was found' -Passed $xamlMatch.Success
    if ($xamlMatch.Success) {
        try {
            $xml = New-Object System.Xml.XmlDocument
            $xml.XmlResolver = $null
            $xml.LoadXml($xamlMatch.Groups['markup'].Value)
            Add-Check -Name 'Embedded WPF XAML is well-formed XML' -Passed $true

            $namespaces = [System.Xml.XmlNamespaceManager]::new($xml.NameTable)
            $namespaces.AddNamespace('x', 'http://schemas.microsoft.com/winfx/2006/xaml')
            $namedNodes = $xml.SelectNodes('//*[@x:Name]', $namespaces)
            $controlNames = @{}
            $duplicates = New-Object 'System.Collections.Generic.List[string]'
            foreach ($node in $namedNodes) {
                $name = [string]$node.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml')
                if ($controlNames.ContainsKey($name)) {
                    $duplicates.Add($name)
                } else {
                    $controlNames[$name] = $true
                }
            }

            Add-Check -Name 'WPF x:Name values are unique' -Passed ($duplicates.Count -eq 0) -Details (($duplicates | Select-Object -Unique) -join ', ')
            $controlReferences = [regex]::Matches($mainContent, "Get-Control\s+'(?<name>[^']+)'")
            $missingControls = New-Object 'System.Collections.Generic.List[string]'
            foreach ($reference in $controlReferences) {
                $name = $reference.Groups['name'].Value
                if (-not $controlNames.ContainsKey($name)) { $missingControls.Add($name) }
            }
            $uniqueMissing = @($missingControls | Select-Object -Unique)
            Add-Check -Name 'Literal Get-Control references resolve to XAML controls' -Passed ($uniqueMissing.Count -eq 0) -Details ($uniqueMissing -join ', ')
        } catch {
            Add-Check -Name 'Embedded WPF XAML is well-formed XML' -Passed $false -Details $_.Exception.Message
        }
    }

    # These are deliberately narrow regression checks for safety-critical defaults.
    Add-Check -Name 'Global monitoring is disabled by default' -Passed ([regex]::IsMatch($mainContent, '(?m)^\$script:GlobalEnabled\s*=\s*\$false\s*$'))
    Add-Check -Name 'Automatic termination is disabled by default' -Passed ([regex]::IsMatch($mainContent, '(?m)^\$script:EnforcementEnabled\s*=\s*\$false\s*$'))
    Add-Check -Name 'The current MultiInstance Guard process is excluded from scanning' -Passed ([regex]::IsMatch($mainContent, 'if\s*\(\$proc\.Id\s+-eq\s+\$PID\)\s*\{\s*continue\s*\}'))

    $stopMatch = [regex]::Match($mainContent, '(?ms)^function Stop-GuardDuplicate\s*\{(?<body>.*?)^\}')
    Add-Check -Name 'Process enforcement function exists' -Passed $stopMatch.Success
    if ($stopMatch.Success) {
        $stopBody = $stopMatch.Groups['body'].Value
        $previewIndex = $stopBody.IndexOf('if (-not $script:EnforcementEnabled)', [StringComparison]::Ordinal)
        $previewReturnIndex = -1
        $killIndex = $stopBody.IndexOf('$fresh.Kill()', [StringComparison]::Ordinal)
        if ($previewIndex -ge 0) {
            $previewReturnIndex = $stopBody.IndexOf('return', $previewIndex, [StringComparison]::Ordinal)
        }
        Add-Check -Name 'Preview mode returns before any process termination' -Passed ($previewIndex -ge 0 -and $previewReturnIndex -gt $previewIndex -and $killIndex -gt $previewReturnIndex)
        Add-Check -Name 'A candidate is reopened by PID immediately before enforcement' -Passed ([regex]::IsMatch($stopBody, 'GetProcessById\(\[int\]\$Process\.Id\)'))
        Add-Check -Name 'The executable path is revalidated case-insensitively' -Passed ([regex]::IsMatch($stopBody, 'Get-ProcessPath\s+\$fresh') -and [regex]::IsMatch($stopBody, 'StringComparison\]::OrdinalIgnoreCase'))
        Add-Check -Name 'The process start time is compared when available' -Passed ([regex]::IsMatch($stopBody, 'Get-ProcessStartTime\s+\$fresh') -and [regex]::IsMatch($stopBody, '\$expectedStart\s*-ne\s*\[datetime\]::MaxValue'))
        Add-Check -Name 'Critical Windows process names remain protected' -Passed ([regex]::IsMatch($stopBody, '\$criticalNames\s*=') -and [regex]::IsMatch($stopBody, 'ProtectCriticalProcesses'))
    }

    Add-Check -Name 'Tray actions are queued on the WPF dispatcher' -Passed (
        [regex]::IsMatch($mainContent, '(?s)function Queue-UiAction\s*\{.*?Dispatcher.*?BeginInvoke')
    )
    Add-Check -Name 'The tray icon is explicitly disposed during shutdown' -Passed (
        [regex]::IsMatch($mainContent, '(?s)\$script:NotifyIcon\.Visible\s*=\s*\$false.*?\$script:NotifyIcon\.Dispose\(\)')
    )
} else {
    Add-Check -Name 'Main application script exists' -Passed $false -Details $mainScriptPath
}

Write-Host ''
if ($script:Failures.Count -gt 0) {
    Write-Host ("Static validation failed: {0} check(s)." -f $script:Failures.Count) -ForegroundColor Red
    foreach ($failure in $script:Failures) { Write-Host (" - {0}" -f $failure) -ForegroundColor Red }
    exit 1
}

Write-Host 'Static validation passed.' -ForegroundColor Green
