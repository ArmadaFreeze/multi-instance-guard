@echo off
rem SECURITY: run only from a non-elevated user session; never use "Run as administrator".
rem The installer manages any privileged operation after PowerShell has started.
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-MultiInstanceGuard.ps1"
if errorlevel 1 pause
endlocal
