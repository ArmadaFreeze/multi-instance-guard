#requires -Version 5.1
$ErrorActionPreference = 'Stop'

# Validate all profile and Windows paths before creating folders or copying files.
$systemRoot = [string]$env:SystemRoot
if ([string]::IsNullOrWhiteSpace($systemRoot) -or -not [IO.Path]::IsPathRooted($systemRoot) -or -not (Test-Path -LiteralPath $systemRoot -PathType Container)) {
    throw 'The Windows system directory could not be resolved. No application files were copied.'
}
$appDataRoot = [string]$env:APPDATA
if ([string]::IsNullOrWhiteSpace($appDataRoot) -or -not [IO.Path]::IsPathRooted($appDataRoot) -or -not (Test-Path -LiteralPath $appDataRoot -PathType Container)) {
    throw 'The current user APPDATA directory could not be resolved. No application files were copied.'
}
$localAppDataRoot = [string]$env:LOCALAPPDATA
if ([string]::IsNullOrWhiteSpace($localAppDataRoot) -or -not [IO.Path]::IsPathRooted($localAppDataRoot) -or -not (Test-Path -LiteralPath $localAppDataRoot -PathType Container)) {
    throw 'The current user LOCALAPPDATA directory could not be resolved. No application files were copied.'
}
$installDir = Join-Path $localAppDataRoot 'Programs\MultiInstanceGuard'
$startMenu = Join-Path $appDataRoot 'Microsoft\Windows\Start Menu\Programs\MultiInstance Guard'
$powerShellExe = Join-Path $systemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if (-not (Test-Path -LiteralPath $powerShellExe -PathType Leaf)) {
    throw 'Windows PowerShell 5.1 could not be found. No application files were copied.'
}
$sourceScript = Join-Path $PSScriptRoot 'MultiInstanceGuard.ps1'
$requiredFiles = @(
    'MultiInstanceGuard.ps1',
    'Launch-MultiInstanceGuard.bat',
    'Uninstall-MultiInstanceGuard.ps1',
    'Uninstall-MultiInstanceGuard.bat'
)

foreach ($file in $requiredFiles) {
    $source = Join-Path $PSScriptRoot $file
    if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {
        throw "Required package file is missing: $file"
    }
}

if (-not (Test-Path -LiteralPath $sourceScript -PathType Leaf)) {
    throw 'MultiInstanceGuard.ps1 is missing from this package.'
}
$createdInstallDir = $false
$createdStartMenu = $false
$wsh = New-Object -ComObject WScript.Shell -ErrorAction Stop
try {
    if (-not (Test-Path -LiteralPath $installDir -PathType Container)) {
        New-Item -ItemType Directory -Path $installDir -Force | Out-Null
        $createdInstallDir = $true
    }
    if (-not (Test-Path -LiteralPath $startMenu -PathType Container)) {
        New-Item -ItemType Directory -Path $startMenu -Force | Out-Null
        $createdStartMenu = $true
    }

    $packageFiles = @(
        'MultiInstanceGuard.ps1',
        'Launch-MultiInstanceGuard.bat',
        'Build-EXE.ps1',
        'Uninstall-MultiInstanceGuard.ps1',
        'Uninstall-MultiInstanceGuard.bat',
        'MultiInstanceGuard.ico',
        'README.txt'
    )
    foreach ($file in $packageFiles) {
        $source = Join-Path $PSScriptRoot $file
        if (Test-Path -LiteralPath $source -PathType Leaf) {
            Copy-Item -LiteralPath $source -Destination (Join-Path $installDir $file) -Force
        }
    }

    $appShortcut = $wsh.CreateShortcut((Join-Path $startMenu 'MultiInstance Guard.lnk'))
    $appShortcut.TargetPath = $powerShellExe
    $appShortcut.Arguments = '-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + (Join-Path $installDir 'MultiInstanceGuard.ps1') + '"'
    $appShortcut.WorkingDirectory = $installDir
    $appShortcut.Description = 'Surveillance des instances de programmes Windows'
    $iconFile = Join-Path $installDir 'MultiInstanceGuard.ico'
    if (Test-Path -LiteralPath $iconFile -PathType Leaf) {
        $appShortcut.IconLocation = $iconFile
    }
    $appShortcut.Save()

    $uninstallShortcut = $wsh.CreateShortcut((Join-Path $startMenu 'Désinstaller MultiInstance Guard.lnk'))
    $uninstallShortcut.TargetPath = $powerShellExe
    $uninstallShortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $installDir 'Uninstall-MultiInstanceGuard.ps1') + '"'
    $uninstallShortcut.WorkingDirectory = $installDir
    $uninstallShortcut.Description = 'Désinstaller MultiInstance Guard en conservant les données utilisateur'
    if (Test-Path -LiteralPath $iconFile -PathType Leaf) {
        $uninstallShortcut.IconLocation = $iconFile
    }
    $uninstallShortcut.Save()
}
catch {
    # Roll back only directories created by this invocation. Existing
    # installations and pre-existing Start Menu content are never removed.
    if ($createdStartMenu) {
        try {
            if (Test-Path -LiteralPath $startMenu -PathType Container) {
                Remove-Item -LiteralPath $startMenu -Recurse -Force -ErrorAction Stop
            }
        } catch { }
    }
    if ($createdInstallDir) {
        try {
            if (Test-Path -LiteralPath $installDir -PathType Container) {
                Remove-Item -LiteralPath $installDir -Recurse -Force -ErrorAction Stop
            }
        } catch { }
    }
    throw
}
finally {
    if ($null -ne $wsh) {
        try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) } catch { }
    }
}

Write-Host "MultiInstance Guard installed in: $installDir" -ForegroundColor Green
Write-Host "Start Menu shortcuts created in: $startMenu" -ForegroundColor Green
Write-Host 'The application requests administrator rights when launched.' -ForegroundColor Yellow
Write-Host 'Close the application before upgrading or uninstalling it.' -ForegroundColor Yellow
