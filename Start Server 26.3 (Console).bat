@echo off
SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\runtime\jre-25-x64"
SET "JAVA=%JAVA_HOME%\bin\java.exe"
if not exist "%JAVA%" SET "JAVA=java"
SET "MAX_MEM=4G"

if not exist "%DIR%\server\minecraft_server.26.3.jar" (
  echo [ERROR] server\minecraft_server.26.3.jar not found.
  echo Please run "Setup 26.3.bat" first.
  pause
  exit /b 1
)

start "" /D "%DIR%\server" /I /HIGH "%JAVA%" -Xmx%MAX_MEM% -Xms1024M -Dlog4j2.formatMsgNoLookups=true -jar minecraft_server.26.3.jar nogui
