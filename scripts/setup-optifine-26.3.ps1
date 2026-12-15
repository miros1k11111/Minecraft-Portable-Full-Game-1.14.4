param(
    [string]$InstallerPath = "",
    [string]$Memory = "4G"
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression.FileSystem

$RootDir = Split-Path -Parent $PSScriptRoot
$VersionId = "26.3"
$VersionDir = Join-Path (Join-Path $RootDir "versions") $VersionId
$VanillaJar = Join-Path $VersionDir "$VersionId.jar"
$ClasspathFile = Join-Path $VersionDir "classpath.txt"
$AssetIndexFile = Join-Path $VersionDir "asset_index.txt"
$JavaExe = Join-Path (Join-Path (Join-Path (Join-Path $RootDir "runtime") "jre-25-x64") "bin") "java.exe"
if (-not (Test-Path -LiteralPath $JavaExe)) {
    $JavaExe = "java"
}

if (-not (Test-Path -LiteralPath $VanillaJar) -or -not (Test-Path -LiteralPath $ClasspathFile)) {
    throw "Minecraft 26.3 is not set up yet. Run Setup 26.3.bat first."
}

if ([string]::IsNullOrWhiteSpace($InstallerPath)) {
    $candidates = @()
    $patterns = @("OptiFine_26.3_*.jar", "preview_OptiFine_26.3_*.jar")
    foreach ($pat in $patterns) {
        $candidates += Get-ChildItem -LiteralPath $RootDir -Filter $pat -File -ErrorAction SilentlyContinue
        $ofDir = Join-Path $RootDir "optifine"
        if (Test-Path -LiteralPath $ofDir) {
            $candidates += Get-ChildItem -LiteralPath $ofDir -Filter $pat -File -ErrorAction SilentlyContinue
        }
    }
    if (-not $candidates -or $candidates.Count -eq 0) {
        Write-Host "No OptiFine_26.3_*.jar or preview_OptiFine_26.3_*.jar installer found." -ForegroundColor Yellow
        Write-Host "Download OptiFine 26.3 from https://optifine.net/downloads (check Preview Versions if needed)"
        Write-Host "Place it in: $RootDir"
        Write-Host "Then run Setup OptiFine 26.3.bat again."
        exit 1
    }
    $InstallerPath = ($candidates | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
}

if (-not (Test-Path -LiteralPath $InstallerPath)) {
    throw "OptiFine installer not found: $InstallerPath"
}

$baseName = [System.IO.Path]::GetFileNameWithoutExtension($InstallerPath)
if ($baseName -match "^(?:preview_)?OptiFine_(.+)$") {
    $ofVer = $Matches[1]
} else {
    $ofVer = $baseName
}

Write-Host "Installing OptiFine ($ofVer) for 26.3 from $InstallerPath ..." -ForegroundColor Cyan

# Extract launchwrapper-of-*.jar from installer
$lwRelPath = ""
$zip = [System.IO.Compression.ZipFile]::OpenRead($InstallerPath)
try {
    $lwEntry = $zip.Entries | Where-Object { $_.FullName -match "(?:^|[\\/])launchwrapper-of-(.+)\.jar$" } | Select-Object -First 1
    if ($lwEntry) {
        if ($lwEntry.FullName -match "launchwrapper-of-(.+)\.jar$") {
            $lwVer = $Matches[1]
        } else {
            $lwVer = "2.3"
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

# Run optifine.Patcher using Java 25 to build the patched OptiFine library JAR
$ofLibDir = Join-Path (Join-Path (Join-Path (Join-Path $RootDir "libraries") "optifine") "OptiFine") $ofVer
[void][System.IO.Directory]::CreateDirectory($ofLibDir)
$ofLibName = "OptiFine-$ofVer.jar"
$ofLibDest = Join-Path $ofLibDir $ofLibName
$ofRelPath = "libraries\optifine\OptiFine\$ofVer\$ofLibName"

Write-Host "  + patching 26.3.jar -> $ofRelPath ..."
& $JavaExe -cp $InstallerPath optifine.Patcher $VanillaJar $InstallerPath $ofLibDest
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $ofLibDest)) {
    throw "OptiFine patcher failed with exit code $LASTEXITCODE"
}

$vanillaCp = (Get-Content -LiteralPath $ClasspathFile -Raw).Trim()
$ofClasspath = "$ofRelPath;$lwRelPath;$vanillaCp"
$cpArgPath = Join-Path $VersionDir "cp-optifine.arg"
[System.IO.File]::WriteAllText($cpArgPath, "-cp`r`n$ofClasspath`r`n", [System.Text.Encoding]::ASCII)

$assetIndexId = "26.3"
if (Test-Path -LiteralPath $AssetIndexFile) {
    $assetIndexId = (Get-Content -LiteralPath $AssetIndexFile -Raw).Trim()
}

$batContent = @"
@echo off
setlocal enabledelayedexpansion

SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\runtime\jre-25-x64"
SET "JAVA=%JAVA_HOME%\bin\javaw.exe"
if not exist "%JAVA%" SET "JAVA=javaw"

if not exist "%DIR%\versions\26.3\cp-optifine.arg" (
  echo [ERROR] OptiFine for 26.3 is not configured yet.
  echo Please run "Setup OptiFine 26.3.bat" first.
  pause
  exit /b 1
)

SET "MAX_MEM=$Memory"
if exist "%DIR%\ram.txt" (
  set /p RAM_CFG=<"%DIR%\ram.txt"
  set "RAM_CFG=!RAM_CFG: =!"
  if not "!RAM_CFG!"=="" SET "MAX_MEM=!RAM_CFG!"
)

SET "LIBRARIES=versions\26.3\26.3-natives"
SET "MAIN_CLASS=net.minecraft.launchwrapper.Launch"
SET "JAVA_OPTIONS=-Xmx%MAX_MEM% -XX:+UnlockExperimentalVMOptions -XX:+UseG1GC -XX:G1NewSizePercent=20 -XX:G1ReservePercent=20 -XX:MaxGCPauseMillis=50 -XX:G1HeapRegionSize=32M -Dlog4j2.formatMsgNoLookups=true -Djava.library.path=%LIBRARIES% -Dminecraft.launcher.brand=java-minecraft-launcher -Dminecraft.launcher.version=2.2.1 @versions\26.3\cp-optifine.arg %MAIN_CLASS%"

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

start "" /D "%DIR%" /I /HIGH "%JAVA%" %JAVA_OPTIONS% --version 26.3 --gameDir . --assetsDir assets --assetIndex $assetIndexId --accessToken 1337535510N --userType legacy --versionType release --tweakClass optifine.OptiFineTweaker --uuid !UUID! --username !NICK!
"@

$crlf = ($batContent -replace "`r`n", "`n") -replace "`n", "`r`n"
$outBat = Join-Path $RootDir "Client 26.3 (OptiFine).bat"
[System.IO.File]::WriteAllText($outBat, $crlf, [System.Text.Encoding]::ASCII)

Write-Host "Done! Generated: Client 26.3 (OptiFine).bat" -ForegroundColor Green
