@echo off
setlocal
set "APP_SCRIPT=%~dp0MultiInstanceGuard.ps1"
if not exist "%APP_SCRIPT%" (
  echo MultiInstance Guard est introuvable : "%APP_SCRIPT%"
  pause
  exit /b 1
)
start "" powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%APP_SCRIPT%" %*
endlocal
