[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = Split-Path -Parent $PSScriptRoot
$mainScriptPath = Join-Path $repoRoot 'MultiInstanceGuard.ps1'
$failures = New-Object 'System.Collections.Generic.List[string]'

if (-not (Test-Path -LiteralPath $mainScriptPath -PathType Leaf)) {
    throw "Required application script not found: $mainScriptPath"
}

# Parse every PowerShell source file with the Windows PowerShell parser.
$scriptFiles = @(
    Get-ChildItem -LiteralPath $repoRoot -Filter '*.ps1' -File -Recurse |
        Where-Object {
            $_.FullName -notmatch '[\\/](\.git|dist)[\\/]'
        } |
        Sort-Object FullName
)

if ($scriptFiles.Count -eq 0) {
    throw 'No PowerShell scripts were found to validate.'
}

foreach ($file in $scriptFiles) {
    $tokens = $null
    $parseErrors = $null
    [System.Management.Automation.Language.Parser]::ParseFile(
        $file.FullName,
        [ref]$tokens,
        [ref]$parseErrors
    ) | Out-Null

    $relativePath = $file.FullName.Substring($repoRoot.Length).TrimStart('\', '/')
    if ($parseErrors.Count -gt 0) {
        foreach ($parseError in $parseErrors) {
            $failures.Add(("{0}:{1}:{2}: {3}" -f
                $relativePath,
                $parseError.Extent.StartLineNumber,
                $parseError.Extent.StartColumnNumber,
                $parseError.Message))
        }
        Write-Host "[FAIL] PowerShell parse: $relativePath" -ForegroundColor Red
    }
    else {
        Write-Host "[PASS] PowerShell parse: $relativePath" -ForegroundColor Green
    }
}

# Extract and parse the XAML embedded in the main application script.
$mainScriptText = Get-Content -LiteralPath $mainScriptPath -Raw
$xamlMatch = [regex]::Match(
    $mainScriptText,
    '(?s)\[xml\]\s*\$xaml\s*=\s*@"\r?\n(?<body>.*?)\r?\n"@'
)

if (-not $xamlMatch.Success) {
    $failures.Add('Could not locate the embedded [xml]$xaml here-string in MultiInstanceGuard.ps1.')
}
else {
    $stringReader = $null
    $xmlReader = $null

    try {
        $xmlSettings = New-Object System.Xml.XmlReaderSettings
        $xmlSettings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
        $xmlSettings.XmlResolver = $null

        $stringReader = [System.IO.StringReader]::new($xamlMatch.Groups['body'].Value)
        $xmlReader = [System.Xml.XmlReader]::Create($stringReader, $xmlSettings)

        $xmlDocument = New-Object System.Xml.XmlDocument
        $xmlDocument.XmlResolver = $null
        $xmlDocument.Load($xmlReader)

        $xamlNamespace = 'http://schemas.microsoft.com/winfx/2006/xaml'
        $namespaces = [System.Xml.XmlNamespaceManager]::new($xmlDocument.NameTable)
        $namespaces.AddNamespace('x', $xamlNamespace)

        $namedNodes = $xmlDocument.SelectNodes('//*[@x:Name]', $namespaces)
        $controlNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
        $duplicateNames = New-Object 'System.Collections.Generic.List[string]'

        foreach ($node in $namedNodes) {
            $controlName = $node.GetAttribute('Name', $xamlNamespace)
            if (-not $controlNames.Add($controlName)) {
                $duplicateNames.Add($controlName)
            }
        }

        if ($namedNodes.Count -eq 0) {
            $failures.Add('The embedded XAML contains no x:Name controls.')
        }
        elseif ($duplicateNames.Count -gt 0) {
            $failures.Add(('Duplicate XAML x:Name values: {0}' -f
                (($duplicateNames | Sort-Object -Unique) -join ', ')))
        }
        else {
            Write-Host ("[PASS] XAML is well-formed; {0} named controls are unique." -f
                $namedNodes.Count) -ForegroundColor Green
        }

        # Check each literal Get-Control reference against the names in XAML.
        $controlReferences = [regex]::Matches(
            $mainScriptText,
            "Get-Control\s+'(?<name>[^']+)'"
        )
        $missingControls = New-Object 'System.Collections.Generic.List[string]'

        foreach ($match in $controlReferences) {
            $referencedName = $match.Groups['name'].Value
            if (-not $controlNames.Contains($referencedName)) {
                $missingControls.Add($referencedName)
            }
        }

        if ($controlReferences.Count -eq 0) {
            $failures.Add('No literal Get-Control references were found to validate.')
        }
        elseif ($missingControls.Count -gt 0) {
            $failures.Add(('Get-Control references missing from XAML: {0}' -f
                (($missingControls | Sort-Object -Unique) -join ', ')))
        }
        else {
            Write-Host ("[PASS] All {0} literal Get-Control references resolve to XAML controls." -f
                $controlReferences.Count) -ForegroundColor Green
        }
    }
    catch {
        $failures.Add(("Embedded XAML validation failed: {0}" -f $_.Exception.Message))
    }
    finally {
        if ($null -ne $xmlReader) {
            $xmlReader.Dispose()
        }
        if ($null -ne $stringReader) {
            $stringReader.Dispose()
        }
    }
}

if ($failures.Count -gt 0) {
    Write-Host ''
    Write-Host ("Validation failed with {0} error(s):" -f $failures.Count) -ForegroundColor Red
    foreach ($failure in $failures) {
        Write-Host (" - {0}" -f $failure) -ForegroundColor Red
    }
    exit 1
}

Write-Host ''
Write-Host ("Static validation passed: {0} PowerShell file(s), embedded WPF XAML, and control references." -f
    $scriptFiles.Count) -ForegroundColor Green
