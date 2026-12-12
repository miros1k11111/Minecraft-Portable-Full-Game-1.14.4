@echo off
setlocal enabledelayedexpansion

SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"

echo ==================================================
echo   Minecraft Portable 1.16.5 - Setup
echo ==================================================
echo.
echo This script downloads official Minecraft 1.16.5 files
echo (client, server, libraries, natives, assets) from Mojang
echo and configures portable launch scripts in this folder.
echo Existing saves, resourcepacks, shaderpacks, and runtime are kept.
echo.

set "CLEAN_FLAG="
set /p CLEAN_CHOICE=Remove old 1.14.4 binaries after setup? [y/N]: 
if /i "%CLEAN_CHOICE%"=="y" set "CLEAN_FLAG=-CleanOldVersion"

echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%DIR%\scripts\setup-1.16.5.ps1" %CLEAN_FLAG%
if errorlevel 1 (
  echo.
  echo [ERROR] Setup failed. Check your internet connection and try again.
  pause
  exit /b 1
)

echo.
echo Setup completed successfully!
pause
