#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$applicationPath = Join-Path $repositoryRoot 'MultiInstanceGuard.ps1'
if (-not (Test-Path -LiteralPath $applicationPath -PathType Leaf)) {
    throw "Application script not found: $applicationPath"
}

$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile(
    $applicationPath,
    [ref]$tokens,
    [ref]$parseErrors
)
if ($parseErrors -and $parseErrors.Count -gt 0) {
    $details = ($parseErrors | ForEach-Object { $_.Message }) -join '; '
    throw "Application PowerShell parse failed: $details"
}

$pathListFunction = $ast.Find({
    param($node)
    ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
        ($node.Name -eq 'Test-PathInList')
}, $true)
if ($null -eq $pathListFunction) {
    throw 'Test-PathInList function was not found.'
}
. ([scriptblock]::Create($pathListFunction.Extent.Text))

$globalExclusionFunction = $ast.Find({
    param($node)
    ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
        ($node.Name -eq 'Test-GlobalPathExcluded')
}, $true)
if ($null -eq $globalExclusionFunction) {
    throw 'Test-GlobalPathExcluded function was not found.'
}
. ([scriptblock]::Create($globalExclusionFunction.Extent.Text))

# Synthetic application settings; these tests do not start WPF or inspect
# operating-system processes.
$script:WindowsRoot = 'C:\Windows\'
$script:Options = [ordered]@{
    ExcludeWindowsFolder = $true
    ExcludeWindowsApps = $true
    UseBuiltInExclusions = $true
}
$script:ExcludedPaths = @('C:\Tools\Ignored.exe')
$script:DefaultExcludedProcessNames = @('chrome','steam')

function Assert-GlobalExclusionCase {
    param(
        [bool]$Expected,
        [AllowNull()][string]$Path,
        [string]$Description
    )

    $actual = Test-GlobalPathExcluded -Path $Path
    if ([bool]$actual -ne $Expected) {
        throw ("FAIL: {0}; expected {1}, got {2}." -f $Description,$Expected,$actual)
    }
    Write-Host ("PASS: {0}" -f $Description)
}

Assert-GlobalExclusionCase $true 'C:\Windows\System32\example.exe' 'Windows-folder exclusion applies to global mode'
Assert-GlobalExclusionCase $true 'c:\WINDOWS\System32\example.exe' 'Windows-folder exclusion is case-insensitive'
Assert-GlobalExclusionCase $true 'C:\Program Files\WindowsApps\Vendor\App.exe' 'WindowsApps exclusion applies to global mode'
Assert-GlobalExclusionCase $true 'C:\Tools\Ignored.exe' 'Custom executable exclusion applies'
Assert-GlobalExclusionCase $true 'c:\tools\IGNORED.EXE' 'Custom executable exclusion is case-insensitive'
Assert-GlobalExclusionCase $true 'C:\Browser\chrome.exe' 'Built-in process exclusion applies'
Assert-GlobalExclusionCase $false 'C:\Tools\Sample.exe' 'An ordinary executable is not excluded'

$script:Options.ExcludeWindowsFolder = $false
Assert-GlobalExclusionCase $false 'C:\Windows\System32\example.exe' 'The Windows-folder preference can disable this global exclusion'
$script:Options.ExcludeWindowsFolder = $true
$script:Options.ExcludeWindowsApps = $false
Assert-GlobalExclusionCase $false 'C:\Program Files\WindowsApps\Vendor\App.exe' 'The WindowsApps preference can disable this global exclusion'
$script:Options.ExcludeWindowsApps = $true
$script:Options.UseBuiltInExclusions = $false
Assert-GlobalExclusionCase $false 'C:\Browser\chrome.exe' 'The built-in exclusion preference can disable this global exclusion'
$script:Options.UseBuiltInExclusions = $true
$script:ExcludedPaths = @()
Assert-GlobalExclusionCase $false 'C:\Tools\Ignored.exe' 'A removed custom exclusion no longer filters global monitoring'
Assert-GlobalExclusionCase $true $null 'An unknown executable path is excluded from global processing'

# Ensure the global-only predicate gates the global pass, never the individual
# rule pass. This structural assertion protects the documented scope boundary.
$completeScanFunction = $ast.Find({
    param($node)
    ($node -is [System.Management.Automation.Language.FunctionDefinitionAst]) -and
        ($node.Name -eq 'Complete-GuardScan')
}, $true)
if ($null -eq $completeScanFunction) {
    throw 'Complete-GuardScan function was not found.'
}
$completeScanBody = $completeScanFunction.Extent.Text
$predicateIndex = $completeScanBody.IndexOf('$globalPathExcluded = Test-GlobalPathExcluded -Path $path',[StringComparison]::Ordinal)
$globalConditionIndex = $completeScanBody.IndexOf('if ($script:GlobalEnabled -and -not $globalPathExcluded -and $items.Count -gt 1)',[StringComparison]::Ordinal)
$individualRulesIndex = $completeScanBody.IndexOf('# Per-executable rules remain active independently of global mode.',[StringComparison]::Ordinal)
if ($individualRulesIndex -lt 0) {
    $individualRulesIndex = $completeScanBody.IndexOf('# Per-executable rules remain active', [StringComparison]::Ordinal)
}
if ($predicateIndex -lt 0 -or $globalConditionIndex -lt $predicateIndex -or $individualRulesIndex -lt $globalConditionIndex) {
    throw 'FAIL: The global exclusion predicate is not confined to the global-monitoring pass.'
}
$individualRulesBody = $completeScanBody.Substring($individualRulesIndex)
if ($individualRulesBody.Contains('Test-GlobalPathExcluded') -or $individualRulesBody.Contains('$globalPathExcluded')) {
    throw 'FAIL: Global exclusions are still referenced by individual-rule processing.'
}
Write-Host 'PASS: Global exclusions do not short-circuit individual executable rules.'
Write-Host 'All global exclusion scope regression tests passed.' -ForegroundColor Green
