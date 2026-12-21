#requires -Version 5.1
<#
.SYNOPSIS
  Static and isolated safety regression checks for MultiInstance Guard.
.DESCRIPTION
  Parses the PowerShell sources, validates embedded WPF XAML and named controls,
  then executes the pure process-termination identity guard with test values.
  It does not launch WPF or terminate any process.
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$mainPath = Join-Path $root 'MultiInstanceGuard.ps1'

$scriptFiles = @(Get-ChildItem -LiteralPath $root -Filter '*.ps1' -File -Recurse |
    Where-Object { $_.FullName -notmatch '[\\/](dist|\.git)[\\/]' })
if ($scriptFiles.Count -eq 0) { throw 'No PowerShell scripts were found.' }

foreach ($file in $scriptFiles) {
    $tokens = $null
    $parseErrors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$parseErrors) | Out-Null
    if ($parseErrors.Count -gt 0) {
        $details = @($parseErrors | ForEach-Object {
            '{0}:{1}: {2}' -f $_.Extent.StartLineNumber,$_.Extent.StartColumnNumber,$_.Message
        }) -join [Environment]::NewLine
        throw ("PowerShell parsing failed for {0}:{1}{2}" -f $file.FullName,[Environment]::NewLine,$details)
    }
    Write-Host ("PASS PowerShell parse: {0}" -f $file.FullName)
}

$source = [IO.File]::ReadAllText($mainPath)
$xamlMatch = [regex]::Match($source,'(?ms)^\[xml\]\$xaml\s*=\s*@"\r?\n(?<markup>.*?)^\s*"@')
if (-not $xamlMatch.Success) { throw 'The embedded WPF XAML here-string could not be located.' }

$document = New-Object System.Xml.XmlDocument
$document.XmlResolver = $null
try { $document.LoadXml($xamlMatch.Groups['markup'].Value) }
catch { throw ("Embedded WPF XAML is not valid XML: {0}" -f $_.Exception.Message) }
Write-Host 'PASS embedded WPF XAML XML'

$namespaceManager = New-Object System.Xml.XmlNamespaceManager($document.NameTable)
$namespaceManager.AddNamespace('x','http://schemas.microsoft.com/winfx/2006/xaml')
$namedNodes = @($document.SelectNodes('//*[@x:Name]',$namespaceManager))
$names = @($namedNodes | ForEach-Object { $_.GetAttribute('Name','http://schemas.microsoft.com/winfx/2006/xaml') })
$duplicates = @($names | Group-Object | Where-Object { $_.Count -gt 1 })
if ($duplicates.Count -gt 0) {
    throw ('Duplicate WPF control names: ' + (($duplicates | ForEach-Object { $_.Name }) -join ', '))
}
$controlReferences = @(
    [regex]::Matches($source,"Get-Control\s+'(?<name>[^']+)'") |
        ForEach-Object { $_.Groups['name'].Value } | Sort-Object -Unique
)
$missingControls = @($controlReferences | Where-Object { $_ -notin $names })
if ($missingControls.Count -gt 0) {
    throw ('Get-Control references missing from XAML: ' + ($missingControls -join ', '))
}
Write-Host ("PASS WPF names: {0} unique; Get-Control references: {1} resolved" -f $names.Count,$controlReferences.Count)

$criticalControl = $document.SelectSingleNode('//*[@x:Name="ProtectCriticalCheck"]',$namespaceManager)
if ($null -eq $criticalControl -or $criticalControl.GetAttribute('IsEnabled') -ne 'False' -or $criticalControl.GetAttribute('IsChecked') -ne 'True') {
    throw 'The mandatory critical-process protection control must be checked and disabled.'
}

$tokens = $null
$parseErrors = $null
$mainAst = [System.Management.Automation.Language.Parser]::ParseFile($mainPath,[ref]$tokens,[ref]$parseErrors)
$guardAst = $mainAst.Find({
    param($candidate)
    $candidate -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $candidate.Name -eq 'Get-GuardTerminationBlockReason'
},$true)
if ($null -eq $guardAst) { throw 'Get-GuardTerminationBlockReason was not found.' }
Invoke-Expression $guardAst.Extent.Text

$stopAst = $mainAst.Find({
    param($candidate)
    $candidate -is [System.Management.Automation.Language.FunctionDefinitionAst] -and
        $candidate.Name -eq 'Stop-GuardDuplicate'
},$true)
if ($null -eq $stopAst) { throw 'Stop-GuardDuplicate was not found.' }
$stopText = $stopAst.Extent.Text
if ($stopText -match '\$script:Options\.ProtectCriticalProcesses\s*-and') {
    throw 'The critical-process safeguard must not depend on a user-configurable option.'
}
if ($stopText -notmatch '(?s)\$blockReason\s*=\s*Get-GuardTerminationBlockReason.*?if\s*\(\$blockReason\).*?return.*?\$fresh\.Kill\(\)') {
    throw 'The identity guard must block termination before Process.Kill().'
}
Write-Host 'PASS termination guard is mandatory and runs before Process.Kill()'

$start = [datetime]'2026-01-01T12:00:00'
$baseline = @{
    ExpectedId = 120
    ActualId = 120
    ExpectedPath = 'C:\Apps\sample.exe'
    ActualPath = 'C:\Apps\sample.exe'
    ExpectedStartTime = $start
    ActualStartTime = $start
    ApplicationId = 999
    WindowsRoot = 'C:\Windows\'
}
$reason = Get-GuardTerminationBlockReason @baseline
if ($null -ne $reason) { throw ("A verified ordinary process should be eligible; got block reason: {0}" -f $reason) }
Write-Host 'PASS verified process identity is accepted'

function Assert-Blocked {
    param([string]$Name,[hashtable]$Overrides)
    $case = @{}
    foreach ($key in $baseline.Keys) { $case[$key] = $baseline[$key] }
    foreach ($key in $Overrides.Keys) { $case[$key] = $Overrides[$key] }
    $blockReason = Get-GuardTerminationBlockReason @case
    if ([string]::IsNullOrWhiteSpace([string]$blockReason)) {
        throw ("Unsafe process identity was not blocked: {0}" -f $Name)
    }
    Write-Host ("PASS blocked unsafe identity: {0}" -f $Name)
}

Assert-Blocked 'application PID' @{ ExpectedId = 999; ActualId = 999 }
Assert-Blocked 'PID mismatch' @{ ActualId = 121 }
Assert-Blocked 'path mismatch' @{ ActualPath = 'C:\Apps\different.exe' }
Assert-Blocked 'unreadable expected start time' @{ ExpectedStartTime = [datetime]::MaxValue }
Assert-Blocked 'unreadable current start time' @{ ActualStartTime = [datetime]::MaxValue }
Assert-Blocked 'reused PID / changed start time' @{ ActualStartTime = $start.AddSeconds(1) }
Assert-Blocked 'critical Windows process name' @{ ExpectedPath = 'C:\Apps\csrss.exe'; ActualPath = 'C:\Apps\csrss.exe' }
Assert-Blocked 'Windows directory executable' @{ ExpectedPath = 'C:\Windows\System32\unlisted.exe'; ActualPath = 'C:\Windows\System32\unlisted.exe' }
Assert-Blocked 'missing executable path' @{ ExpectedPath = ''; ActualPath = '' }

Write-Host 'All static and isolated safety checks passed.'
