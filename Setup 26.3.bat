@echo off
setlocal enabledelayedexpansion

SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"

echo ==================================================
echo   Minecraft Portable 26.3 - Setup
echo ==================================================
echo.
echo This script downloads official Minecraft 26.3 files:
echo   - Portable Java 25 runtime (runtime\jre-25-x64)
echo   - Client, server, libraries, Windows x64 natives
echo   - Assets (reusing existing objects in assets\objects)
echo   - Portable launch scripts for 26.3
echo Existing 1.14.4 / 1.16.5 files, saves, and packs are kept.
echo.

set "DEFAULT_FLAG="
set /p DEF_CHOICE=Set Client.bat and Start Server.bat to launch 26.3 by default? [y/N]: 
if /i "%DEF_CHOICE%"=="y" set "DEFAULT_FLAG=-SetDefault"

echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%DIR%\scripts\setup-26.3.ps1" %DEFAULT_FLAG%
if errorlevel 1 (
  echo.
  echo [ERROR] Setup failed. Check your internet connection and try again.
  pause
  exit /b 1
)

echo.
echo Setup 26.3 completed successfully!
pause
