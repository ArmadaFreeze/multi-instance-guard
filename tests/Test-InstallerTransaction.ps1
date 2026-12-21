#requires -Version 5.1
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') {
    throw 'Test-InstallerTransaction.ps1 must run on Windows.'
}

class InstallerTransactionTestShortcut {
    [object]$Owner
    [string]$Path
    [string]$TargetPath
    [string]$Arguments
    [string]$WorkingDirectory
    [string]$Description
    [string]$IconLocation

    InstallerTransactionTestShortcut([object]$owner, [string]$path) {
        $this.Owner = $owner
        $this.Path = $path
    }

    [void] Save() {
        $currentCalls = [int]$this.Owner.SaveCalls
        $this.Owner.SaveCalls = $currentCalls + 1
        if ([int]$this.Owner.FailOnSave -eq $this.Owner.SaveCalls) {
            throw 'Injected shortcut Save failure.'
        }
        [System.IO.File]::WriteAllText($this.Path, [string]$this.TargetPath)
    }
}

class InstallerTransactionTestWshShell {
    [int]$SaveCalls
    [int]$FailOnSave

    InstallerTransactionTestWshShell([int]$failOnSave) {
        $this.SaveCalls = 0
        $this.FailOnSave = $failOnSave
    }

    [InstallerTransactionTestShortcut] CreateShortcut([string]$path) {
        return [InstallerTransactionTestShortcut]::new($this, $path)
    }
}

# Replace only the installer’s WScript.Shell COM activation. Other New-Object
# calls are delegated to the real cmdlet, including the rollback error list.
function New-Object {
    [CmdletBinding(DefaultParameterSetName='TypeName')]
    param(
        [Parameter(Position=0, ParameterSetName='TypeName')]
        [string]$TypeName,
        [Parameter(Mandatory=$true, ParameterSetName='ComObject')]
        [string]$ComObject,
        [Parameter(ParameterSetName='TypeName')]
        [object[]]$ArgumentList,
        [object]$Property,
        [switch]$Strict
    )

    if ($PSCmdlet.ParameterSetName -eq 'ComObject') {
        if ($ComObject -eq 'WScript.Shell') {
            return $script:InstallerTransactionTestShell
        }
        throw ("Unexpected COM activation in installer transaction test: {0}" -f $ComObject)
    }

    return Microsoft.PowerShell.Utility\New-Object @PSBoundParameters
}

function Assert-TransactionTest {
    param(
        [Parameter(Mandatory=$true)][bool]$Condition,
        [Parameter(Mandatory=$true)][string]$Description
    )
    if (-not $Condition) {
        throw ("INSTALL TRANSACTION TEST FAILED: {0}" -f $Description)
    }
    Write-Host ("PASS: {0}" -f $Description)
}

function Write-TransactionTestFile {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][string]$Content
    )
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force -ErrorAction Stop | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $Content)
}

function New-InstallerTransactionFixture {
    param([Parameter(Mandatory=$true)][string]$Name)

    $root = Join-Path $script:InstallerTransactionTestRoot $Name
    $systemRoot = Join-Path $root 'Windows'
    $appDataRoot = Join-Path $root 'AppData'
    $localAppDataRoot = Join-Path $root 'LocalAppData'
    $powerShellExe = Join-Path $systemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

    # $env:SystemRoot will be pointed at this decoy directory. Do not place a
    # PowerShell executable inside it: the installer must ignore the inherited
    # value and resolve the real system executable through Environment.SystemDirectory.
    New-Item -ItemType Directory -Path $systemRoot,$appDataRoot,$localAppDataRoot -Force -ErrorAction Stop | Out-Null

    return [pscustomobject]@{
        Root = $root
        SystemRoot = $systemRoot
        AppDataRoot = $appDataRoot
        LocalAppDataRoot = $localAppDataRoot
        PowerShellExe = $powerShellExe
        InstallDir = (Join-Path $localAppDataRoot 'Programs\MultiInstanceGuard')
        StartMenu = (Join-Path $appDataRoot 'Microsoft\Windows\Start Menu\Programs\MultiInstance Guard')
    }
}

function Set-InstallerTransactionEnvironment {
    param([Parameter(Mandatory=$true)]$Fixture)
    $env:SystemRoot = $Fixture.SystemRoot
    $env:APPDATA = $Fixture.AppDataRoot
    $env:LOCALAPPDATA = $Fixture.LocalAppDataRoot
}

function Invoke-InstallerTransactionFixture {
    param(
        [Parameter(Mandatory=$true)]$Fixture,
        [int]$FailOnSave = 0
    )

    Set-InstallerTransactionEnvironment -Fixture $Fixture
    $script:InstallerTransactionTestShell = [InstallerTransactionTestWshShell]::new($FailOnSave)
    $failed = $false
    $failureMessage = $null

    try {
        & $script:InstallerTransactionScriptPath
    } catch {
        $failed = $true
        $failureMessage = $_.Exception.Message
    }

    return [pscustomobject]@{
        Failed = $failed
        FailureMessage = $failureMessage
        Shell = $script:InstallerTransactionTestShell
    }
}

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$script:InstallerTransactionScriptPath = Join-Path $repositoryRoot 'Install-MultiInstanceGuard.ps1'
$script:InstallerTransactionUninstallerPath = Join-Path $repositoryRoot 'Uninstall-MultiInstanceGuard.ps1'
if (-not (Test-Path -LiteralPath $script:InstallerTransactionScriptPath -PathType Leaf)) {
    throw 'Install-MultiInstanceGuard.ps1 was not found.'
}
if (-not (Test-Path -LiteralPath $script:InstallerTransactionUninstallerPath -PathType Leaf)) {
    throw 'Uninstall-MultiInstanceGuard.ps1 was not found.'
}

# Run a second pipeline on a different runspace/thread so mutex ownership is
# genuinely contended (a mutex is recursive for the thread that owns it).
$script:InstallerTransactionMutexProbeScript = @'
param([string]$ScriptPath)

function New-Object {
    [CmdletBinding(DefaultParameterSetName='TypeName')]
    param(
        [Parameter(Position=0, ParameterSetName='TypeName')]
        [string]$TypeName,
        [Parameter(Mandatory=$true, ParameterSetName='ComObject')]
        [string]$ComObject,
        [Parameter(ParameterSetName='TypeName')]
        [object[]]$ArgumentList,
        [object]$Property,
        [switch]$Strict
    )

    if ($PSCmdlet.ParameterSetName -eq 'ComObject') {
        throw ("Unexpected COM activation before mutex contention was reported: {0}" -f $ComObject)
    }
    return Microsoft.PowerShell.Utility\New-Object @PSBoundParameters
}

function Read-Host {
    param([string]$Prompt)
    return 'OUI'
}

try {
    & $ScriptPath
    'Script returned without mutex contention.'
} catch {
    [string]$_.Exception.Message
}
'@

function Invoke-InstallerTransactionMutexProbe {
    param([Parameter(Mandatory=$true)][string]$ScriptPath)

    $probeRunspace = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace()
    $probePowerShell = $null
    try {
        $probeRunspace.Open()
        $probePowerShell = [System.Management.Automation.PowerShell]::Create()
        $probePowerShell.Runspace = $probeRunspace
        [void]$probePowerShell.AddScript($script:InstallerTransactionMutexProbeScript).AddArgument($ScriptPath)
        $probeAsyncResult = $probePowerShell.BeginInvoke()
        $probeOutput = @($probePowerShell.EndInvoke($probeAsyncResult))
        return [string]($probeOutput | Select-Object -Last 1)
    } finally {
        if ($null -ne $probePowerShell) {
            try { $probePowerShell.Dispose() } catch { }
        }
        if ($null -ne $probeRunspace) {
            try { $probeRunspace.Close() } catch { }
            try { $probeRunspace.Dispose() } catch { }
        }
    }
}

$script:InstallerTransactionTestRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('MultiInstanceGuard-Transaction-Test-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $script:InstallerTransactionTestRoot -Force -ErrorAction Stop | Out-Null

$originalEnvironment = @{
    SystemRoot = [Environment]::GetEnvironmentVariable('SystemRoot', 'Process')
    APPDATA = [Environment]::GetEnvironmentVariable('APPDATA', 'Process')
    LOCALAPPDATA = [Environment]::GetEnvironmentVariable('LOCALAPPDATA', 'Process')
}
$suitePassed = $false

try {
    # Existing upgrade: allow the application shortcut to be overwritten,
    # then fail the uninstaller shortcut save and verify both destinations restore.
    $existingFixture = New-InstallerTransactionFixture -Name 'ExistingUpgradeRollback'
    New-Item -ItemType Directory -Path $existingFixture.InstallDir,$existingFixture.StartMenu -Force -ErrorAction Stop | Out-Null
    Write-TransactionTestFile -Path (Join-Path $existingFixture.InstallDir 'MultiInstanceGuard.ps1') -Content 'old application version'
    Write-TransactionTestFile -Path (Join-Path $existingFixture.InstallDir 'README.txt') -Content 'old package readme'
    Write-TransactionTestFile -Path (Join-Path $existingFixture.InstallDir 'user-preserved.txt') -Content 'existing unrelated file'
    Write-TransactionTestFile -Path (Join-Path $existingFixture.InstallDir 'Launch-MultiInstanceGuard.bat') -Content 'old unsafe portable wrapper'
    Write-TransactionTestFile -Path (Join-Path $existingFixture.InstallDir 'Install-MultiInstanceGuard.bat') -Content 'old unsafe installer wrapper'
    Write-TransactionTestFile -Path (Join-Path $existingFixture.InstallDir 'Uninstall-MultiInstanceGuard.bat') -Content 'old unsafe uninstaller wrapper'
    Write-TransactionTestFile -Path (Join-Path $existingFixture.StartMenu 'MultiInstance Guard.lnk') -Content 'old application shortcut'
    Write-TransactionTestFile -Path (Join-Path $existingFixture.StartMenu 'Désinstaller MultiInstance Guard.lnk') -Content 'old uninstaller shortcut'
    Write-TransactionTestFile -Path (Join-Path $existingFixture.StartMenu 'old-shortcut-marker.txt') -Content 'old Start Menu content'

    $existingRollback = Invoke-InstallerTransactionFixture -Fixture $existingFixture -FailOnSave 2
    Assert-TransactionTest -Condition $existingRollback.Failed -Description 'Injected shortcut failure aborts an existing upgrade'
    Assert-TransactionTest -Condition ($existingRollback.FailureMessage -like '*Injected shortcut Save failure*') -Description 'The original deployment error is propagated after successful rollback'
    Assert-TransactionTest -Condition ([System.IO.File]::ReadAllText((Join-Path $existingFixture.InstallDir 'MultiInstanceGuard.ps1')) -eq 'old application version') -Description 'The previous application script is restored after an upgrade failure'
    Assert-TransactionTest -Condition ([System.IO.File]::ReadAllText((Join-Path $existingFixture.InstallDir 'README.txt')) -eq 'old package readme') -Description 'The previous package readme is restored after an upgrade failure'
    Assert-TransactionTest -Condition (
        ([System.IO.File]::ReadAllText((Join-Path $existingFixture.InstallDir 'user-preserved.txt')) -eq 'existing unrelated file') -and
        ([System.IO.File]::ReadAllText((Join-Path $existingFixture.InstallDir 'Launch-MultiInstanceGuard.bat')) -eq 'old unsafe portable wrapper') -and
        ([System.IO.File]::ReadAllText((Join-Path $existingFixture.InstallDir 'Install-MultiInstanceGuard.bat')) -eq 'old unsafe installer wrapper') -and
        ([System.IO.File]::ReadAllText((Join-Path $existingFixture.InstallDir 'Uninstall-MultiInstanceGuard.bat')) -eq 'old unsafe uninstaller wrapper')
    ) -Description 'Unmanaged files and legacy BAT wrappers are restored after rollback'
    Assert-TransactionTest -Condition ([System.IO.File]::ReadAllText((Join-Path $existingFixture.StartMenu 'MultiInstance Guard.lnk')) -eq 'old application shortcut') -Description 'The application shortcut overwritten before failure is restored'
    Assert-TransactionTest -Condition ([System.IO.File]::ReadAllText((Join-Path $existingFixture.StartMenu 'Désinstaller MultiInstance Guard.lnk')) -eq 'old uninstaller shortcut') -Description 'The previous uninstaller shortcut is restored after the second shortcut save fails'
    Assert-TransactionTest -Condition ([System.IO.File]::ReadAllText((Join-Path $existingFixture.StartMenu 'old-shortcut-marker.txt')) -eq 'old Start Menu content') -Description 'Unrelated files in the previous Start Menu group survive rollback'
    Assert-TransactionTest -Condition ($existingRollback.Shell.SaveCalls -eq 2) -Description 'The upgrade failure is injected at the second shortcut save, after the application shortcut was overwritten'

    # First install: no existing destinations are present. A shortcut failure
    # must remove only the directories created by this invocation.
    $freshFixture = New-InstallerTransactionFixture -Name 'FreshInstallRollback'
    $freshRollback = Invoke-InstallerTransactionFixture -Fixture $freshFixture -FailOnSave 1
    Assert-TransactionTest -Condition $freshRollback.Failed -Description 'Injected shortcut failure aborts a first installation'
    Assert-TransactionTest -Condition (-not (Test-Path -LiteralPath $freshFixture.InstallDir)) -Description 'A failed first install removes its newly created program directory'
    Assert-TransactionTest -Condition (-not (Test-Path -LiteralPath $freshFixture.StartMenu)) -Description 'A failed first install removes its newly created Start Menu group'

    # Successful upgrade: package files are replaced, unrelated existing data
    # is retained, and both shortcuts are written by the test WSH double.
    $successFixture = New-InstallerTransactionFixture -Name 'SuccessfulUpgrade'
    New-Item -ItemType Directory -Path $successFixture.InstallDir,$successFixture.StartMenu -Force -ErrorAction Stop | Out-Null
    Write-TransactionTestFile -Path (Join-Path $successFixture.InstallDir 'MultiInstanceGuard.ps1') -Content 'old application version'
    Write-TransactionTestFile -Path (Join-Path $successFixture.InstallDir 'Launch-MultiInstanceGuard.bat') -Content 'powershell.exe legacy launcher'
    Write-TransactionTestFile -Path (Join-Path $successFixture.InstallDir 'Uninstall-MultiInstanceGuard.bat') -Content 'powershell.exe legacy uninstaller'
    Write-TransactionTestFile -Path (Join-Path $successFixture.InstallDir 'user-preserved.txt') -Content 'existing unrelated file'
    Write-TransactionTestFile -Path (Join-Path $successFixture.InstallDir 'Launch-MultiInstanceGuard.bat') -Content 'old unsafe portable wrapper'
    Write-TransactionTestFile -Path (Join-Path $successFixture.InstallDir 'Install-MultiInstanceGuard.bat') -Content 'old unsafe installer wrapper'
    Write-TransactionTestFile -Path (Join-Path $successFixture.InstallDir 'Uninstall-MultiInstanceGuard.bat') -Content 'old unsafe uninstaller wrapper'
    Write-TransactionTestFile -Path (Join-Path $successFixture.StartMenu 'old-shortcut-marker.txt') -Content 'old Start Menu content'

    $successfulUpgrade = Invoke-InstallerTransactionFixture -Fixture $successFixture -FailOnSave 0
    $sourceApplication = [System.IO.File]::ReadAllText((Join-Path $repositoryRoot 'MultiInstanceGuard.ps1'))
    $installedApplication = [System.IO.File]::ReadAllText((Join-Path $successFixture.InstallDir 'MultiInstanceGuard.ps1'))
    Assert-TransactionTest -Condition (-not $successfulUpgrade.Failed) -Description 'An upgrade with both shortcut saves succeeds'
    Assert-TransactionTest -Condition ($installedApplication -ceq $sourceApplication) -Description 'A successful upgrade installs the exact application script from the package'
    Assert-TransactionTest -Condition (
        -not (Test-Path -LiteralPath (Join-Path $successFixture.InstallDir 'Launch-MultiInstanceGuard.bat') -PathType Leaf) -and
        -not (Test-Path -LiteralPath (Join-Path $successFixture.InstallDir 'Uninstall-MultiInstanceGuard.bat') -PathType Leaf)
    ) -Description 'A successful upgrade removes legacy BAT wrappers that could resolve a lookalike PowerShell host'
    Assert-TransactionTest -Condition (
        ([System.IO.File]::ReadAllText((Join-Path $successFixture.InstallDir 'user-preserved.txt')) -eq 'existing unrelated file') -and
        -not (Test-Path -LiteralPath (Join-Path $successFixture.InstallDir 'Launch-MultiInstanceGuard.bat') -PathType Leaf) -and
        -not (Test-Path -LiteralPath (Join-Path $successFixture.InstallDir 'Install-MultiInstanceGuard.bat') -PathType Leaf) -and
        -not (Test-Path -LiteralPath (Join-Path $successFixture.InstallDir 'Uninstall-MultiInstanceGuard.bat') -PathType Leaf)
    ) -Description 'A successful upgrade preserves user data and removes all legacy BAT wrappers'
    Assert-TransactionTest -Condition (Test-Path -LiteralPath (Join-Path $successFixture.StartMenu 'MultiInstance Guard.lnk') -PathType Leaf) -Description 'A successful upgrade creates the application shortcut'
    Assert-TransactionTest -Condition (Test-Path -LiteralPath (Join-Path $successFixture.StartMenu 'Désinstaller MultiInstance Guard.lnk') -PathType Leaf) -Description 'A successful upgrade creates the uninstaller shortcut'
    Assert-TransactionTest -Condition ($successfulUpgrade.Shell.SaveCalls -eq 2) -Description 'Both Start Menu shortcuts are saved on a successful upgrade'
    $installedPowerShellTarget = [System.IO.File]::ReadAllText((Join-Path $successFixture.StartMenu 'Désinstaller MultiInstance Guard.lnk'))
    $trustedPowerShellTarget = Join-Path ([System.Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    Assert-TransactionTest -Condition (
        ($env:SystemRoot -eq $successFixture.SystemRoot) -and
        -not (Test-Path -LiteralPath $successFixture.PowerShellExe -PathType Leaf) -and
        ($installedPowerShellTarget -eq $trustedPowerShellTarget)
    ) -Description 'A spoofed inherited SystemRoot cannot redirect the uninstaller shortcut away from the OS SystemDirectory'

    # The installer and uninstaller share the same per-user mutex. Run each
    # contender on another thread so WaitOne(0) observes real contention.
    $mutexSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $mutexName = 'Global\MultiInstanceGuardInstaller-' + $mutexSid
    $heldMutex = [System.Threading.Mutex]::new($false, $mutexName)
    $ownsHeldMutex = $false
    try {
        $ownsHeldMutex = $heldMutex.WaitOne(0)
        Assert-TransactionTest -Condition $ownsHeldMutex -Description 'The test acquired the shared per-user installer/uninstaller mutex'
        $lockedFixture = New-InstallerTransactionFixture -Name 'ConcurrentInstallAndUninstallBlocked'
        New-Item -ItemType Directory -Path $lockedFixture.InstallDir,$lockedFixture.StartMenu -Force -ErrorAction Stop | Out-Null
        Write-TransactionTestFile -Path (Join-Path $lockedFixture.InstallDir 'locked-install-marker.txt') -Content 'installation must remain untouched'
        Write-TransactionTestFile -Path (Join-Path $lockedFixture.StartMenu 'locked-shortcut-marker.txt') -Content 'shortcuts must remain untouched'
        Set-InstallerTransactionEnvironment -Fixture $lockedFixture

        $concurrentInstallFailure = Invoke-InstallerTransactionMutexProbe -ScriptPath $script:InstallerTransactionScriptPath
        Assert-TransactionTest -Condition ($concurrentInstallFailure -like '*Another MultiInstance Guard installation or upgrade is already running*') -Description 'A separate PowerShell runspace is rejected while another installer holds the mutex'

        $concurrentUninstallFailure = Invoke-InstallerTransactionMutexProbe -ScriptPath $script:InstallerTransactionUninstallerPath
        Assert-TransactionTest -Condition ($concurrentUninstallFailure -like '*Another MultiInstance Guard installation, upgrade or uninstallation is already running*') -Description 'A separate PowerShell runspace is rejected while an installer/uninstaller holds the shared mutex'

        Assert-TransactionTest -Condition ([System.IO.File]::ReadAllText((Join-Path $lockedFixture.InstallDir 'locked-install-marker.txt')) -eq 'installation must remain untouched') -Description 'A concurrent install/uninstall attempt leaves the program directory unchanged'
        Assert-TransactionTest -Condition ([System.IO.File]::ReadAllText((Join-Path $lockedFixture.StartMenu 'locked-shortcut-marker.txt')) -eq 'shortcuts must remain untouched') -Description 'A concurrent install/uninstall attempt leaves the Start Menu unchanged'
    } finally {
        if ($ownsHeldMutex) {
            try { $heldMutex.ReleaseMutex() } catch { }
        }
        $heldMutex.Dispose()
    }

    $suitePassed = $true
    Write-Host 'All installer transaction integration scenarios passed.' -ForegroundColor Green
} finally {
    foreach ($name in @('SystemRoot','APPDATA','LOCALAPPDATA')) {
        $value = $originalEnvironment[$name]
        if ($null -eq $value) {
            [Environment]::SetEnvironmentVariable($name, $null, 'Process')
        } else {
            [Environment]::SetEnvironmentVariable($name, $value, 'Process')
        }
    }

    if ($suitePassed) {
        try {
            Remove-Item -LiteralPath $script:InstallerTransactionTestRoot -Recurse -Force -ErrorAction Stop
        } catch {
            Write-Warning ("Installer transaction test files could not be removed: {0}" -f $script:InstallerTransactionTestRoot)
        }
    } else {
        Write-Warning ("Installer transaction test files were retained for inspection: {0}" -f $script:InstallerTransactionTestRoot)
    }
}
