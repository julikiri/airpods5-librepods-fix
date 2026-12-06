@echo off
chcp 65001 >nul
setlocal
title AirPods LibrePods One-Click Fix
cd /d "%~dp0"

echo.
echo ============================================================
echo   AirPods / LibrePods One-Click Fix
echo   Keep the phone connected by USB and unlocked.
echo ============================================================
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0fix.ps1"
set "RC=%ERRORLEVEL%"

echo.
echo ------------------------------------------------------------
if "%RC%"=="0" (
  echo Done. Press any key to close.
) else (
  echo Failed with code %RC%. Read the messages above.
)
echo ------------------------------------------------------------
pause >nul
exit /b %RC%
