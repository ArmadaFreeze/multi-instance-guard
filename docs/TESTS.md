# Validation and test strategy

## Automated validation

The `Windows PowerShell validation` workflow runs on a Windows GitHub Actions runner. It explicitly checks that it is using Windows PowerShell 5.1 and then runs:

- The official PowerShell language parser against every repository `.ps1` file (excluding build output folders).
- XML well-formedness of the WPF XAML embedded in `MultiInstanceGuard.ps1`.
- Uniqueness of WPF `x:Name` values and resolution of literal `Get-Control` references.
- Safety regressions around preview-by-default, disabled automatic termination, self-process exclusion, PID/path/start-time revalidation and critical-process protection.
- Presence of the WPF dispatcher hand-off and tray-icon disposal paths.

Run the same checks locally from the repository root in Windows PowerShell 5.1:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-StaticValidation.ps1
```

The checks are intentionally dependency-free: they use the parser and .NET XML APIs included with Windows PowerShell / Windows.

## What the workflow does not test

A green workflow is **not** evidence that the WPF application has been launched or that the Windows shell has delivered real notification-area messages. It does not perform any of the following:

- Launch the application, request UAC elevation or exercise the WPF dispatcher at runtime.
- Exercise NotifyIcon left-click, right-click, menu navigation, minimize/restore or repeated shutdown cycles.
- Start controlled duplicate executable instances or verify process-enforcement behavior against live processes.
- Test user-profile installation, scheduled-task creation, uninstallation or configuration preservation.
- Generate or execute the PS2EXE output.

These checks require a dedicated Windows 10/11 test machine and must be recorded separately from static CI results. Do not describe static validation as a successful runtime test.

## Manual Windows test matrix

Run these scenarios only on a disposable test machine or VM. Use a purpose-built, harmless test executable for duplicate-process tests; never use Windows services or other critical system processes.

| Area | Scenario | Expected result |
|---|---|---|
| Startup | Launch from the BAT file and approve UAC | One application instance starts in STA mode |
| Tray | Minimize, open the context menu, select Open | The menu responds and the main window is restored |
| Tray | Run Analyze now, Pause, Resume | Each action is handled once and the menu remains responsive |
| Tray | Repeat minimize/restore/menu cycles | No UI hang or stranded process |
| Shutdown | Exit from the tray menu | The timer, NotifyIcon and menu are released and the app exits |
| Rules | Add, disable, enable and remove an executable rule | The rule list and persisted configuration remain consistent |
| Detection | Run two copies of the test executable in preview mode | A duplicate is logged; neither copy is terminated |
| Enforcement | Explicitly enable enforcement for the test executable | Only the verified extra test instance is acted upon |
| Exclusions | Exclude the test executable in global mode | The excluded executable is not acted upon by global monitoring |
| Persistence | Save, restart and restore configuration | Settings and rules are preserved; imports are validated |
| Packaging | Install, launch, uninstall and reinstall | Shortcuts and installed files are managed; user data is preserved |
| EXE | Build and run the PS2EXE output | Startup, UAC, tray and shutdown work as expected |

For every manual run, record the Windows edition/build, PowerShell version, application commit, exact scenario, result and any logs. Mark unexecuted tests as **not run** rather than assuming success.
