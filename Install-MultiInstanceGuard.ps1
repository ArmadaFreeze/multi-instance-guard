#requires -Version 5.1
$ErrorActionPreference = 'Stop'

$installDir = Join-Path $env:LOCALAPPDATA 'Programs\MultiInstanceGuard'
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
if (-not (Test-Path -LiteralPath $installDir -PathType Container)) {
    New-Item -ItemType Directory -Path $installDir -Force | Out-Null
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

$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\MultiInstance Guard'
if (-not (Test-Path -LiteralPath $startMenu -PathType Container)) {
    New-Item -ItemType Directory -Path $startMenu -Force | Out-Null
}

$powerShellExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$wsh = New-Object -ComObject WScript.Shell
try {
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
finally {
    if ($null -ne $wsh) {
        try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) } catch { }
    }
}

Write-Host "MultiInstance Guard installed in: $installDir" -ForegroundColor Green
Write-Host "Start Menu shortcuts created in: $startMenu" -ForegroundColor Green
Write-Host 'The application requests administrator rights when launched.' -ForegroundColor Yellow
Write-Host 'Close the application before upgrading or uninstalling it.' -ForegroundColor Yellow
