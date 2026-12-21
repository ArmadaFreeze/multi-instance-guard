# Contributing

Thank you for helping improve MultiInstance Guard.

## Development environment

- Windows 10 or Windows 11.
- Windows PowerShell 5.1.
- WPF and Windows Forms components available on Windows.
- A dedicated Windows test machine or VM for runtime, tray, installer and process tests.

The application currently uses a single PowerShell entry point with embedded WPF XAML. Keep changes compatible with Windows PowerShell 5.1; do not assume PowerShell 7-only syntax or APIs are available.

## Branches and pull requests

- Do not develop directly on `main`.
- Create a focused branch from the latest `main` for each coherent change.
- Keep unrelated changes in separate pull requests.
- Explain the user-visible or technical problem, the implementation and any risks.
- Include test results, distinguishing static checks, runtime checks, tests not run and tests blocked by the environment.
- Do not merge a change that weakens process-safety protections or introduces unverified destructive behavior.

## Validation

Run the repository's static validation from Windows PowerShell 5.1:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-StaticValidation.ps1
```

See [docs/TESTS.md](docs/TESTS.md) for the automated scope and the manual Windows test matrix.

Changes affecting WPF, the notification-area icon, process detection/enforcement, installation, scheduled tasks or EXE packaging require appropriate manual Windows verification. Static checks do not replace those tests.

## Process-safety requirements

- Keep preview mode as the default.
- Keep automatic termination disabled unless the user explicitly enables it.
- Never target a process by name alone.
- Revalidate process identity immediately before any enforcement action.
- Do not act on inaccessible or unverifiable processes.
- Use only controlled test processes for enforcement testing.
