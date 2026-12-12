@echo off
setlocal

SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"

echo ==================================================
echo   Minecraft Portable 1.16.5 - OptiFine Setup
echo ==================================================
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%DIR%\scripts\setup-optifine-1.16.5.ps1"
if errorlevel 1 (
  echo.
  echo [INFO] Place OptiFine_1.16.5_HD_U_G8.jar in this folder and run again.
  pause
  exit /b 1
)

echo.
pause
