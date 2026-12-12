@echo off
setlocal enabledelayedexpansion

SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"

if not exist "%DIR%\versions\26.3\26.3.jar" (
  echo Minecraft 26.3 files are not downloaded yet.
  set /p RUN_SETUP=Run "Setup 26.3.bat" now? [Y/n]: 
  if /i "!RUN_SETUP!"=="n" exit /b 1
  call "%DIR%\Setup 26.3.bat"
  if not exist "%DIR%\versions\26.3\26.3.jar" exit /b 1
)

if not exist "%DIR%\versions\26.3\cp.arg" (
  echo [ERROR] versions\26.3\cp.arg is missing. Run "Setup 26.3.bat".
  pause
  exit /b 1
)

SET "JAVA_HOME=%DIR%\runtime\jre-25-x64"
SET "JAVA=%JAVA_HOME%\bin\javaw.exe"
if not exist "%JAVA%" SET "JAVA=javaw"

SET "MAX_MEM=4G"
if exist "%DIR%\ram.txt" (
  set /p RAM_CFG=<"%DIR%\ram.txt"
  set "RAM_CFG=!RAM_CFG: =!"
  if not "!RAM_CFG!"=="" SET "MAX_MEM=!RAM_CFG!"
)

SET "ASSET_IDX=26.3"
if exist "%DIR%\versions\26.3\asset_index.txt" (
  set /p ASSET_IDX=<"%DIR%\versions\26.3\asset_index.txt"
  set "ASSET_IDX=!ASSET_IDX: =!"
)

SET "LIBRARIES=versions\26.3\26.3-natives"
SET "MAIN_CLASS=net.minecraft.client.main.Main"
SET "JAVA_OPTIONS=-Xmx%MAX_MEM% -XX:+UnlockExperimentalVMOptions -XX:+UseG1GC -XX:G1NewSizePercent=20 -XX:G1ReservePercent=20 -XX:MaxGCPauseMillis=50 -XX:G1HeapRegionSize=32M -Dlog4j2.formatMsgNoLookups=true -Djava.library.path=%LIBRARIES% -Dminecraft.launcher.brand=java-minecraft-launcher -Dminecraft.launcher.version=2.2.1 @versions\26.3\cp.arg %MAIN_CLASS%"

set "NICK="
if exist "%DIR%\nick.txt" set /p NICK=<"%DIR%\nick.txt"
set "NICK=!NICK: =!"
if "!NICK!"=="" (
  set /p NICK=Enter a nickname: 
  echo.
  set "NICK=!NICK: =!"
  if "!NICK!"=="" set "NICK=Player"
  >"%DIR%\nick.txt" echo !NICK!
)

set "UUID="
if exist "%DIR%\uuid.txt" set /p UUID=<"%DIR%\uuid.txt"
set "UUID=!UUID: =!"
if "!UUID!"=="" (
  set "HEX=abcdef0123456789"
  set "UUID="
  for /L %%i in (1,1,32) do (
    set /a "RND=!random! %% 16"
    for %%x in (!RND!) do set "UUID=!UUID!!HEX:~%%x,1!"
  )
  >"%DIR%\uuid.txt" echo !UUID!
)

start "" /D "%DIR%" /I /HIGH "%JAVA%" %JAVA_OPTIONS% --version 26.3 --gameDir . --assetsDir assets --assetIndex !ASSET_IDX! --accessToken 1337535510N --userType legacy --versionType release --uuid !UUID! --username !NICK!
