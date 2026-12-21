@echo off
rem SECURITY: run only from a non-elevated user session; never use "Run as administrator".
rem The script requests UAC only when privileged task removal is needed.
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Uninstall-MultiInstanceGuard.ps1"
if errorlevel 1 pause
endlocal
