[CmdletBinding()]
param(
    [string]$RepositoryRoot
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) {
    $RepositoryRoot = Split-Path -Parent $PSScriptRoot
}
$RepositoryRoot = (Resolve-Path -LiteralPath $RepositoryRoot).Path

Write-Host 'Validating PowerShell syntax with the Windows PowerShell parser...' -ForegroundColor Cyan
$scriptFiles = @(
    Get-ChildItem -LiteralPath $RepositoryRoot -Filter '*.ps1' -Recurse -File |
        Where-Object {
            $_.FullName -notmatch '[\\/](\.git|dist|packages|vendor)[\\/]'
        }
)
if ($scriptFiles.Count -eq 0) {
    throw 'No PowerShell scripts were found.'
}

$parseFailures = New-Object 'System.Collections.Generic.List[string]'
foreach ($file in $scriptFiles) {
    $tokens = $null
    $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile(
        $file.FullName,
        [ref]$tokens,
        [ref]$errors
    )
    foreach ($parseError in $errors) {
        $parseFailures.Add(('{0}:{1}:{2}: {3}' -f
            $file.FullName,
            $parseError.Extent.StartLineNumber,
            $parseError.Extent.StartColumnNumber,
            $parseError.Message
        ))
    }
}
if ($parseFailures.Count -gt 0) {
    $parseFailures | ForEach-Object { Write-Error $_ }
    throw ('PowerShell parsing failed for {0} error(s).' -f $parseFailures.Count)
}
Write-Host ('PowerShell parsing passed for {0} script(s).' -f $scriptFiles.Count) -ForegroundColor Green

Write-Host 'Validating embedded WPF XAML...' -ForegroundColor Cyan
$applicationPath = Join-Path $RepositoryRoot 'MultiInstanceGuard.ps1'
if (-not (Test-Path -LiteralPath $applicationPath -PathType Leaf)) {
    throw 'MultiInstanceGuard.ps1 was not found.'
}
$applicationText = [System.IO.File]::ReadAllText($applicationPath)
$xamlMatch = [regex]::Match(
    $applicationText,
    '(?s)\[xml\]\$xaml\s*=\s*@"\r?\n(.*?)\r?\n"@'
)
if (-not $xamlMatch.Success) {
    throw 'Could not locate the embedded WPF XAML here-string.'
}

try {
    [xml]$xamlDocument = $xamlMatch.Groups[1].Value
} catch {
    throw ('Embedded WPF XAML is not well-formed XML: {0}' -f $_.Exception.Message)
}

$nameMatches = [regex]::Matches($xamlMatch.Groups[1].Value, 'x:Name="([^"]+)"')
$knownNames = @{}
foreach ($nameMatch in $nameMatches) {
    $controlName = $nameMatch.Groups[1].Value
    if ($knownNames.ContainsKey($controlName)) {
        throw ('Duplicate WPF control name: {0}' -f $controlName)
    }
    $knownNames[$controlName] = $true
}
if ($knownNames.Count -eq 0) {
    throw 'No named WPF controls were found in the embedded XAML.'
}

$controlReferences = [regex]::Matches($applicationText, "Get-Control\s+'([^']+)'")
$missingNames = New-Object 'System.Collections.Generic.List[string]'
foreach ($reference in $controlReferences) {
    $controlName = $reference.Groups[1].Value
    if (-not $knownNames.ContainsKey($controlName)) {
        $missingNames.Add($controlName)
    }
}
if ($missingNames.Count -gt 0) {
    $missingNames | Sort-Object -Unique | ForEach-Object {
        Write-Error ('Get-Control reference has no matching x:Name: {0}' -f $_)
    }
    throw 'One or more WPF control references are unresolved.'
}

Write-Host ('WPF XML is valid; {0} unique control names and {1} Get-Control references checked.' -f
    $knownNames.Count,
    $controlReferences.Count
) -ForegroundColor Green

Write-Host 'Static validation completed. This does not execute WPF, the Windows shell, process actions, or the PS2EXE build.' -ForegroundColor Yellow
