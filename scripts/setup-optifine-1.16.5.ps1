param(
    [string]$InstallerPath = "",
    [string]$Memory = "2G"
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression.FileSystem

$RootDir = Split-Path -Parent $PSScriptRoot
$VersionId = "1.16.5"
$VanillaJar = Join-Path (Join-Path (Join-Path $RootDir "versions") $VersionId) "$VersionId.jar"
$ClasspathFile = Join-Path (Join-Path (Join-Path $RootDir "versions") $VersionId) "classpath.txt"
$JavaExe = Join-Path (Join-Path (Join-Path (Join-Path $RootDir "runtime") "jre-x64") "bin") "java.exe"
if (-not (Test-Path -LiteralPath $JavaExe)) {
    $JavaExe = "java"
}

if (-not (Test-Path -LiteralPath $VanillaJar) -or -not (Test-Path -LiteralPath $ClasspathFile)) {
    throw "Minecraft 1.16.5 is not set up yet. Run Setup 1.16.5.bat first."
}

if ([string]::IsNullOrWhiteSpace($InstallerPath)) {
    $candidates = @()
    $candidates += Get-ChildItem -LiteralPath $RootDir -Filter "OptiFine_1.16.5_*.jar" -File -ErrorAction SilentlyContinue
    $ofDir = Join-Path $RootDir "optifine"
    if (Test-Path -LiteralPath $ofDir) {
        $candidates += Get-ChildItem -LiteralPath $ofDir -Filter "OptiFine_1.16.5_*.jar" -File -ErrorAction SilentlyContinue
    }
    if (-not $candidates -or $candidates.Count -eq 0) {
        Write-Host "No OptiFine_1.16.5_*.jar installer found." -ForegroundColor Yellow
        Write-Host "Download OptiFine 1.16.5 (e.g. OptiFine_1.16.5_HD_U_G8.jar) from https://optifine.net/downloads"
        Write-Host "Place it in: $RootDir"
        Write-Host "Then run Setup OptiFine 1.16.5.bat again."
        exit 1
    }
    $InstallerPath = $candidates[0].FullName
}

if (-not (Test-Path -LiteralPath $InstallerPath)) {
    throw "OptiFine installer not found: $InstallerPath"
}

$baseName = [System.IO.Path]::GetFileNameWithoutExtension($InstallerPath)
if ($baseName -match "^OptiFine_(.+)$") {
    $ofVer = $Matches[1]
} else {
    $ofVer = $baseName
}

Write-Host "Installing OptiFine ($ofVer) from $InstallerPath ..." -ForegroundColor Cyan

# Extract launchwrapper-of-*.jar from installer
$lwRelPath = ""
$zip = [System.IO.Compression.ZipFile]::OpenRead($InstallerPath)
try {
    $lwEntry = $zip.Entries | Where-Object { $_.FullName -match "^launchwrapper-of-(.+)\.jar$" } | Select-Object -First 1
    if ($lwEntry) {
        if ($lwEntry.FullName -match "^launchwrapper-of-(.+)\.jar$") {
            $lwVer = $Matches[1]
        } else {
            $lwVer = "2.2"
        }
        $lwDir = Join-Path (Join-Path (Join-Path (Join-Path $RootDir "libraries") "optifine") "launchwrapper-of") $lwVer
        [void][System.IO.Directory]::CreateDirectory($lwDir)
        $lwName = "launchwrapper-of-$lwVer.jar"
        $lwDest = Join-Path $lwDir $lwName
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($lwEntry, $lwDest, $true)
        $lwRelPath = "libraries\optifine\launchwrapper-of\$lwVer\$lwName"
        Write-Host "  + extracted: $lwRelPath"
    } else {
        throw "Could not find launchwrapper-of-*.jar inside $InstallerPath"
    }
} finally {
    $zip.Dispose()
}

# Run optifine.Patcher to build the patched OptiFine library JAR
$ofLibDir = Join-Path (Join-Path (Join-Path (Join-Path $RootDir "libraries") "optifine") "OptiFine") $ofVer
[void][System.IO.Directory]::CreateDirectory($ofLibDir)
$ofLibName = "OptiFine-$ofVer.jar"
$ofLibDest = Join-Path $ofLibDir $ofLibName
$ofRelPath = "libraries\optifine\OptiFine\$ofVer\$ofLibName"

Write-Host "  + patching 1.16.5.jar -> $ofRelPath ..."
& $JavaExe -cp $InstallerPath optifine.Patcher $VanillaJar $InstallerPath $ofLibDest
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $ofLibDest)) {
    throw "OptiFine patcher failed with exit code $LASTEXITCODE"
}

$vanillaCp = (Get-Content -LiteralPath $ClasspathFile -Raw).Trim()
$ofClasspath = "$ofRelPath;$lwRelPath;$vanillaCp"

$batContent = @"
@echo off
setlocal enabledelayedexpansion

SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\runtime\jre-x64"
SET "JAVA=%JAVA_HOME%\bin\javaw.exe"
if not exist "%JAVA%" SET "JAVA=javaw"

SET "MAX_MEM=$Memory"
if exist "%DIR%\ram.txt" (
  set /p RAM_CFG=<"%DIR%\ram.txt"
  set "RAM_CFG=!RAM_CFG: =!"
  if not "!RAM_CFG!"=="" SET "MAX_MEM=!RAM_CFG!"
)

SET "LIBRARIES=versions\1.16.5\1.16.5-natives"
SET "MAIN_CLASS=net.minecraft.launchwrapper.Launch"
SET "CLASSPATH=$ofClasspath"
SET "JAVA_OPTIONS=-Xmx%MAX_MEM% -XX:+UnlockExperimentalVMOptions -XX:+UseG1GC -XX:G1NewSizePercent=20 -XX:G1ReservePercent=20 -XX:MaxGCPauseMillis=50 -XX:G1HeapRegionSize=32M -XX:HeapDumpPath=MojangTricksIntelDriversForPerformance_javaw.exe_minecraft.exe.heapdump -Dlog4j2.formatMsgNoLookups=true -Djava.library.path=%LIBRARIES% -Dminecraft.launcher.brand=java-minecraft-launcher -Dminecraft.launcher.version=2.2.1 -cp %CLASSPATH% %MAIN_CLASS%"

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

start "" /D "%DIR%" /I /HIGH "%JAVA%" %JAVA_OPTIONS% --version 1.16.5 --gameDir . --assetsDir assets --assetIndex 1.16 --accessToken 1337535510N --userType legacy --versionType release --tweakClass optifine.OptiFineTweaker --uuid !UUID! --username !NICK!
"@

$crlf = ($batContent -replace "`r`n", "`n") -replace "`n", "`r`n"
$outBat = Join-Path $RootDir "Client 1.16.5 (OptiFine).bat"
[System.IO.File]::WriteAllText($outBat, $crlf, [System.Text.Encoding]::ASCII)

Write-Host "Done! Generated: Client 1.16.5 (OptiFine).bat" -ForegroundColor Green
