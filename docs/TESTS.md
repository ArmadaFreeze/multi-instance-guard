# Tests and validation

## Automated Windows PowerShell 5.1 checks

GitHub Actions runs the following checks on every pull request targeting `main` and every push to `main`:

1. Parse every repository `.ps1` file with the Windows PowerShell 5.1 parser.
2. Run `tests/Test-ProcessIdentity.ps1` to validate the identity gate used before automatic process closure.

Run the focused identity tests locally from the repository root:

```powershell
powershell.exe -NoProfile -File .\tests\Test-ProcessIdentity.ps1
```

The test extracts only the pure `Test-ProcessIdentity` function from the application script. It does not start WPF or terminate any process. It covers matching identity, case-insensitive path comparison, a changed path, a changed start time, and unavailable identity fields.

## What the automated checks do not validate

The CI job does **not** launch the WPF interface, interact with the Windows notification area, exercise UAC, run the installer or uninstaller, build the PS2EXE package, or validate long-running process monitoring. These checks require a Windows desktop test environment and must not be reported as passed solely because the static workflow succeeds.

## Manual Windows validation

Use the acceptance scenarios in [CAHIER_DES_CHARGES.md](CAHIER_DES_CHARGES.md), especially:

- Tray icon: reduce, right-click, open the menu, scan, pause, resume, restore, and quit.
- Monitoring: use controlled test executables only; verify preview mode never closes them.
- Automatic closure: verify that the process is left untouched when its path or start time cannot be read, when its path changes, or when its PID has been reused.
- Installation: clean install, upgrade, preserve settings, uninstall, and reinstall.
- EXE: build with PS2EXE and test the generated EXE independently from script mode.
