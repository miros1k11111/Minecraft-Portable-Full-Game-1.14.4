@echo off
setlocal

SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"

echo ==================================================
echo   Minecraft Portable 26.3 - OptiFine Setup
echo ==================================================
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%DIR%\scripts\setup-optifine-26.3.ps1"
if errorlevel 1 (
  echo.
  echo [INFO] Place OptiFine_26.3_*.jar or preview_OptiFine_26.3_*.jar in this folder and run again.
  pause
  exit /b 1
)

echo.
pause
