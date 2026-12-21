# Changelog

## [2.0.3] - 2026-12-21

### Security
- Make the Windows-critical process deny-list permanent and independent of user settings.
- Refuse termination unless the detected PID, executable path, and scan-time start time match the live process.
- Protect the current MultiInstance Guard PID and exclude every instance of the packaged application executable from monitoring.
- Refuse termination for executables located under the Windows directory.

### Validation
- Extend the Windows PowerShell 5.1 static checks with isolated safety-decision cases.
- Preserve the explicit distinction between static CI checks and WPF, notification-area, installer, and PS2EXE runtime tests, which still require a Windows desktop environment.
