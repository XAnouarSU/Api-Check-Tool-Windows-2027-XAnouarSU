@echo off
setlocal
title XANOUARSU TOOL - Windows API Checker
echo Starting XANOUARSU TOOL Windows API Checker...
echo.
where powershell.exe >nul 2>&1
if errorlevel 1 (
  echo Windows PowerShell was not found.
  echo This tool requires Windows PowerShell 5.1 or later.
  echo.
  pause
  exit /b 1
)
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0win-api_check_windows.ps1"
set "SCRIPT_EXIT=%ERRORLEVEL%"
echo.
echo Press any key to close this window.
pause >nul
exit /b %SCRIPT_EXIT%
