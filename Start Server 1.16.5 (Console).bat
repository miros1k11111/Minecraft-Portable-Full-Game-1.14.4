@echo off
SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\runtime\jre-x64"
SET "JAVA=%JAVA_HOME%\bin\java.exe"
if not exist "%JAVA%" SET "JAVA=java"
SET "MAX_MEM=2G"

if not exist "%DIR%\server\minecraft_server.1.16.5.jar" (
  echo [ERROR] server\minecraft_server.1.16.5.jar not found.
  echo Please run "Setup 1.16.5.bat" first.
  pause
  exit /b 1
)

start "" /D "%DIR%\server" /I /HIGH "%JAVA%" -Xmx%MAX_MEM% -Xms1024M -Dlog4j2.formatMsgNoLookups=true -jar minecraft_server.1.16.5.jar nogui
