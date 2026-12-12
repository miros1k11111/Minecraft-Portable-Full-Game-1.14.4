param(
    [switch]$CleanOldVersion,
    [switch]$SkipAssets,
    [switch]$NoDefaultOverwrite,
    [int]$Workers = 12,
    [string]$Memory = "2G"
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

Add-Type -AssemblyName System.IO.Compression.FileSystem

$RootDir = Split-Path -Parent $PSScriptRoot
$VersionId = "1.16.5"
$ManifestUrls = @(
    "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json",
    "https://launchermeta.mojang.com/mc/game/version_manifest_v2.json"
)

function Ensure-Dir([string]$Path) {
    if (-not [string]::IsNullOrWhiteSpace($Path)) {
        [void][System.IO.Directory]::CreateDirectory($Path)
    }
}

function Get-FileSha1([string]$Path) {
    $sha1 = [System.Security.Cryptography.SHA1]::Create()
    try {
        $stream = [System.IO.File]::OpenRead($Path)
        try {
            $hash = $sha1.ComputeHash($stream)
            return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
        } finally {
            $stream.Dispose()
        }
    } finally {
        $sha1.Dispose()
    }
}

function Download-VerifiedFile {
    param(
        [string]$Url,
        [string]$DestPath,
        [string]$ExpectedSha1 = "",
        [int]$Retries = 3
    )

    if (Test-Path -LiteralPath $DestPath) {
        if ([string]::IsNullOrEmpty($ExpectedSha1)) {
            return $false
        }
        $existingHash = Get-FileSha1 $DestPath
        if ($existingHash -eq $ExpectedSha1.ToLowerInvariant()) {
            return $false
        }
    }

    Ensure-Dir (Split-Path -Parent $DestPath)
    $tmpPath = "$DestPath.tmp"

    for ($attempt = 1; $attempt -le $Retries; $attempt++) {
        $wc = New-Object System.Net.WebClient
        try {
            $wc.Headers.Add("User-Agent", "Minecraft-Portable-Setup/1.16.5")
            $wc.DownloadFile($Url, $tmpPath)

            if (-not [string]::IsNullOrEmpty($ExpectedSha1)) {
                $actualHash = Get-FileSha1 $tmpPath
                if ($actualHash -ne $ExpectedSha1.ToLowerInvariant()) {
                    throw "SHA1 mismatch for $DestPath (expected $ExpectedSha1, got $actualHash)"
                }
            }

            if (Test-Path -LiteralPath $DestPath) {
                Remove-Item -LiteralPath $DestPath -Force
            }
            Move-Item -LiteralPath $tmpPath -Destination $DestPath -Force
            return $true
        } catch {
            if (Test-Path -LiteralPath $tmpPath) {
                Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
            }
            if ($attempt -eq $Retries) {
                throw "Failed to download $Url after $Retries attempts: $($_.Exception.Message)"
            }
            Start-Sleep -Seconds ([Math]::Min(5, $attempt * 2))
        } finally {
            $wc.Dispose()
        }
    }
}

function Test-LibraryAllowed($lib) {
    if (-not $lib.rules -or $lib.rules.Count -eq 0) {
        return $true
    }
    $allowed = $false
    $osVersion = [System.Environment]::OSVersion.Version.ToString()
    foreach ($rule in $lib.rules) {
        $matches = $true
        if ($rule.os) {
            if ($rule.os.name -and $rule.os.name -ne "windows") {
                $matches = $false
            }
            if ($rule.os.arch -and $rule.os.arch -eq "x86") {
                $matches = $false
            }
            if ($rule.os.version -and ($osVersion -notmatch $rule.os.version)) {
                $matches = $false
            }
        }
        if ($matches) {
            $allowed = ($rule.action -eq "allow")
        }
    }
    return $allowed
}

function Expand-NativeJar {
    param(
        [string]$JarPath,
        [string]$NativesDir,
        [string[]]$ExcludePrefixes
    )
    Ensure-Dir $NativesDir
    $zip = [System.IO.Compression.ZipFile]::OpenRead($JarPath)
    try {
        foreach ($entry in $zip.Entries) {
            $name = $entry.FullName -replace '\\', '/'
            if ($name.EndsWith("/")) { continue }

            $skip = $false
            if ($ExcludePrefixes) {
                foreach ($prefix in $ExcludePrefixes) {
                    $normPrefix = $prefix -replace '\\', '/'
                    if ($name.StartsWith($normPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
                        $skip = $true
                        break
                    }
                }
            }
            if ($skip) { continue }

            $outPath = Join-Path $NativesDir ($name -replace '/', '\')
            Ensure-Dir (Split-Path -Parent $outPath)
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $outPath, $true)
        }
    } finally {
        $zip.Dispose()
    }
}

function Write-BatFile([string]$Path, [string]$Content) {
    $crlf = ($Content -replace "`r`n", "`n") -replace "`n", "`r`n"
    [System.IO.File]::WriteAllText($Path, $crlf, [System.Text.Encoding]::ASCII)
}

function Build-ClientBat {
    param(
        [string]$Classpath,
        [string]$AssetIndexId,
        [string]$MainClass = "net.minecraft.client.main.Main",
        [string]$ExtraGameArgs = "",
        [string]$DefaultMem = "2G"
    )
    $extra = ""
    if (-not [string]::IsNullOrWhiteSpace($ExtraGameArgs)) {
        $extra = " " + $ExtraGameArgs.Trim()
    }
    return @"
@echo off
setlocal enabledelayedexpansion

SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\runtime\jre-x64"
SET "JAVA=%JAVA_HOME%\bin\javaw.exe"
if not exist "%JAVA%" SET "JAVA=javaw"

if not exist "%DIR%\versions\1.16.5\1.16.5.jar" (
  echo [ERROR] Minecraft 1.16.5 files are not downloaded yet.
  echo Please run "Setup 1.16.5.bat" first.
  pause
  exit /b 1
)

SET "MAX_MEM=$DefaultMem"
if exist "%DIR%\ram.txt" (
  set /p RAM_CFG=<"%DIR%\ram.txt"
  set "RAM_CFG=!RAM_CFG: =!"
  if not "!RAM_CFG!"=="" SET "MAX_MEM=!RAM_CFG!"
)

SET "LIBRARIES=versions\1.16.5\1.16.5-natives"
SET "MAIN_CLASS=$MainClass"
SET "CLASSPATH=$Classpath"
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

start "" /D "%DIR%" /I /HIGH "%JAVA%" %JAVA_OPTIONS% --version 1.16.5 --gameDir . --assetsDir assets --assetIndex $AssetIndexId --accessToken 1337535510N --userType legacy --versionType release$extra --uuid !UUID! --username !NICK!
"@
}

Write-Host "=== Minecraft Portable $VersionId Setup ===" -ForegroundColor Cyan
Write-Host "Workspace: $RootDir"

# 1. Fetch version_manifest_v2.json
$manifestJson = $null
foreach ($mUrl in $ManifestUrls) {
    try {
        Write-Host "[1/6] Fetching Mojang version manifest from $mUrl ..."
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add("User-Agent", "Minecraft-Portable-Setup/1.16.5")
        $raw = $wc.DownloadString($mUrl)
        $wc.Dispose()
        $manifestJson = $raw | ConvertFrom-Json
        break
    } catch {
        Write-Warning "Failed to fetch $mUrl : $($_.Exception.Message)"
    }
}
if (-not $manifestJson) {
    throw "Could not download Mojang version_manifest_v2.json."
}

$versionEntry = $manifestJson.versions | Where-Object { $_.id -eq $VersionId } | Select-Object -First 1
if (-not $versionEntry) {
    throw "Version $VersionId not found in Mojang version manifest."
}

$versionDir = Join-Path (Join-Path $RootDir "versions") $VersionId
$versionJsonPath = Join-Path $versionDir "$VersionId.json"
$versionJarPath = Join-Path $versionDir "$VersionId.jar"
$nativesDir = Join-Path $versionDir "$VersionId-natives"

# 2. Download 1.16.5.json & 1.16.5.jar
Write-Host "[2/6] Downloading $VersionId metadata and client JAR..."
$verSha1 = if ($versionEntry.sha1) { [string]$versionEntry.sha1 } else { "" }
[void](Download-VerifiedFile -Url $versionEntry.url -DestPath $versionJsonPath -ExpectedSha1 $verSha1)

$vJson = Get-Content -LiteralPath $versionJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
[void](Download-VerifiedFile -Url $vJson.downloads.client.url -DestPath $versionJarPath -ExpectedSha1 $vJson.downloads.client.sha1)

# 3. Download libraries and extract natives
Write-Host "[3/6] Downloading libraries and extracting Windows x64 natives..."
$classpathList = New-Object System.Collections.Generic.List[string]
$classpathSet = New-Object System.Collections.Generic.HashSet[string] ([System.StringComparer]::OrdinalIgnoreCase)

$libTotal = $vJson.libraries.Count
$libIdx = 0
foreach ($lib in $vJson.libraries) {
    $libIdx++
    if (-not (Test-LibraryAllowed $lib)) { continue }

    if ($lib.downloads -and $lib.downloads.artifact) {
        $art = $lib.downloads.artifact
        $relWin = ($art.path -replace '/', '\')
        $destLib = Join-Path (Join-Path $RootDir "libraries") $relWin
        $downloaded = Download-VerifiedFile -Url $art.url -DestPath $destLib -ExpectedSha1 $art.sha1
        if ($downloaded) {
            Write-Host "  + library: $relWin"
        }
        $cpEntry = "libraries\$relWin"
        if ($classpathSet.Add($cpEntry)) {
            [void]$classpathList.Add($cpEntry)
        }
    }

    if ($lib.natives -and $lib.natives.windows) {
        $classifierKey = $lib.natives.windows -replace '\$\{arch\}', '64'
        $clfProp = $lib.downloads.classifiers.PSObject.Properties[$classifierKey]
        if ($clfProp -and $clfProp.Value) {
            $nativeArt = $clfProp.Value
            $relNat = ($nativeArt.path -replace '/', '\')
            $destNat = Join-Path (Join-Path $RootDir "libraries") $relNat
            [void](Download-VerifiedFile -Url $nativeArt.url -DestPath $destNat -ExpectedSha1 $nativeArt.sha1)
            $excludes = @("META-INF/")
            if ($lib.extract -and $lib.extract.exclude) {
                $excludes = @($lib.extract.exclude)
            }
            Expand-NativeJar -JarPath $destNat -NativesDir $nativesDir -ExcludePrefixes $excludes
        }
    }
}

$clientCp = "versions\$VersionId\$VersionId.jar"
if ($classpathSet.Add($clientCp)) {
    [void]$classpathList.Add($clientCp)
}
$classpathStr = ($classpathList -join ";")
[System.IO.File]::WriteAllText((Join-Path $versionDir "classpath.txt"), $classpathStr, [System.Text.Encoding]::ASCII)

# 4. Download assets
$assetIndexId = [string]$vJson.assetIndex.id
$assetIndexPath = Join-Path (Join-Path (Join-Path $RootDir "assets") "indexes") "$assetIndexId.json"

if (-not $SkipAssets) {
    Write-Host "[4/6] Downloading asset index ($assetIndexId) and verifying objects..."
    [void](Download-VerifiedFile -Url $vJson.assetIndex.url -DestPath $assetIndexPath -ExpectedSha1 $vJson.assetIndex.sha1)

    $assetIndexJson = Get-Content -LiteralPath $assetIndexPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $objectsDir = Join-Path (Join-Path $RootDir "assets") "objects"
    Ensure-Dir $objectsDir

    $pending = New-Object System.Collections.Generic.List[hashtable]
    $totalAssets = 0
    $skippedAssets = 0

    foreach ($prop in $assetIndexJson.objects.PSObject.Properties) {
        $totalAssets++
        $hash = ([string]$prop.Value.hash).ToLowerInvariant()
        $sub = $hash.Substring(0, 2)
        $subDir = Join-Path $objectsDir $sub
        $destObj = Join-Path $subDir $hash
        if (Test-Path -LiteralPath $destObj) {
            $existingHash = Get-FileSha1 $destObj
            if ($existingHash -eq $hash) {
                $skippedAssets++
                continue
            }
        }
        [void]$pending.Add(@{
            Hash = $hash
            Url  = "https://resources.download.minecraft.net/$sub/$hash"
            Dest = $destObj
        })
    }

    Write-Host "  Total assets: $totalAssets | Already cached: $skippedAssets | To download: $($pending.Count)"

    if ($pending.Count -gt 0) {
        $pool = [runspacefactory]::CreateRunspacePool(1, [Math]::Max(1, $Workers))
        $pool.Open()
        $jobs = New-Object System.Collections.Generic.List[hashtable]

        $workerScript = {
            param($Url, $Dest, $ExpectedHash)
            [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
            $parent = Split-Path -Parent $Dest
            if (-not (Test-Path -LiteralPath $parent)) {
                [void][System.IO.Directory]::CreateDirectory($parent)
            }
            $tmp = "$Dest.tmp"
            $sha1 = [System.Security.Cryptography.SHA1]::Create()
            try {
                for ($i = 1; $i -le 3; $i++) {
                    $wc = New-Object System.Net.WebClient
                    try {
                        $wc.Headers.Add("User-Agent", "Minecraft-Portable-Setup/1.16.5")
                        $wc.DownloadFile($Url, $tmp)
                        $fs = [System.IO.File]::OpenRead($tmp)
                        try {
                            $actual = ([System.BitConverter]::ToString($sha1.ComputeHash($fs)) -replace '-', '').ToLowerInvariant()
                        } finally {
                            $fs.Dispose()
                        }
                        if ($actual -ne $ExpectedHash) {
                            throw "SHA1 mismatch for $ExpectedHash"
                        }
                        if (Test-Path -LiteralPath $Dest) {
                            Remove-Item -LiteralPath $Dest -Force
                        }
                        Move-Item -LiteralPath $tmp -Destination $Dest -Force
                        return $true
                    } catch {
                        if (Test-Path -LiteralPath $tmp) {
                            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
                        }
                        if ($i -eq 3) { throw }
                        Start-Sleep -Milliseconds (500 * $i)
                    } finally {
                        $wc.Dispose()
                    }
                }
            } finally {
                $sha1.Dispose()
            }
        }

        foreach ($item in $pending) {
            $ps = [powershell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript($workerScript).AddArgument($item.Url).AddArgument($item.Dest).AddArgument($item.Hash)
            $handle = $ps.BeginInvoke()
            [void]$jobs.Add(@{ PS = $ps; Handle = $handle; Hash = $item.Hash })
        }

        $done = 0
        $totalPending = $jobs.Count
        foreach ($job in $jobs) {
            try {
                [void]$job.PS.EndInvoke($job.Handle)
            } finally {
                $job.PS.Dispose()
            }
            $done++
            if (($done % 100 -eq 0) -or ($done -eq $totalPending)) {
                Write-Host "  Downloaded $done / $totalPending assets..."
            }
        }
        $pool.Close()
        $pool.Dispose()
    }
} else {
    Write-Host "[4/6] Skipping asset download (--SkipAssets)."
}

# 5. Download server JAR
Write-Host "[5/6] Downloading Minecraft Server $VersionId..."
$serverDir = Join-Path $RootDir "server"
Ensure-Dir $serverDir
$serverJarPath = Join-Path $serverDir "minecraft_server.$VersionId.jar"
[void](Download-VerifiedFile -Url $vJson.downloads.server.url -DestPath $serverJarPath -ExpectedSha1 $vJson.downloads.server.sha1)

$eulaPath = Join-Path $serverDir "eula.txt"
if (-not (Test-Path -LiteralPath $eulaPath)) {
    [System.IO.File]::WriteAllText($eulaPath, "eula=true`r`n", [System.Text.Encoding]::ASCII)
}

# 6. Generate 1.16.5 launch scripts
Write-Host "[6/6] Generating Portable 1.16.5 launcher scripts..."
$client1165Content = Build-ClientBat -Classpath $classpathStr -AssetIndexId $assetIndexId -DefaultMem $Memory
Write-BatFile (Join-Path $RootDir "Client 1.16.5.bat") $client1165Content

$serverConsoleContent = @"
@echo off
SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\runtime\jre-x64"
SET "JAVA=%JAVA_HOME%\bin\java.exe"
if not exist "%JAVA%" SET "JAVA=java"
SET "MAX_MEM=$Memory"

if not exist "%DIR%\server\minecraft_server.1.16.5.jar" (
  echo [ERROR] server\minecraft_server.1.16.5.jar not found.
  echo Please run "Setup 1.16.5.bat" first.
  pause
  exit /b 1
)

start "" /D "%DIR%\server" /I /HIGH "%JAVA%" -Xmx%MAX_MEM% -Xms1024M -Dlog4j2.formatMsgNoLookups=true -jar minecraft_server.1.16.5.jar nogui
"@
Write-BatFile (Join-Path $RootDir "Start Server 1.16.5 (Console).bat") $serverConsoleContent

$serverGuiContent = @"
@echo off
SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\runtime\jre-x64"
SET "JAVA=%JAVA_HOME%\bin\javaw.exe"
if not exist "%JAVA%" SET "JAVA=javaw"
SET "MAX_MEM=$Memory"

if not exist "%DIR%\server\minecraft_server.1.16.5.jar" (
  echo [ERROR] server\minecraft_server.1.16.5.jar not found.
  echo Please run "Setup 1.16.5.bat" first.
  pause
  exit /b 1
)

start "" /D "%DIR%\server" /I /HIGH "%JAVA%" -Xmx%MAX_MEM% -Xms1024M -Dlog4j2.formatMsgNoLookups=true -jar minecraft_server.1.16.5.jar
"@
Write-BatFile (Join-Path $RootDir "Start Server 1.16.5 (GUI).bat") $serverGuiContent

if (-not $NoDefaultOverwrite) {
    $oldClient = Join-Path $RootDir "Client.bat"
    if ((Test-Path -LiteralPath $oldClient) -and -not (Test-Path -LiteralPath (Join-Path $RootDir "Client 1.14.4.bat"))) {
        $oldText = Get-Content -LiteralPath $oldClient -Raw
        if ($oldText -match "1\.14\.4") {
            Copy-Item -LiteralPath $oldClient -Destination (Join-Path $RootDir "Client 1.14.4.bat") -Force
        }
    }
    Write-BatFile $oldClient $client1165Content
    Write-BatFile (Join-Path $RootDir "Start Server (Console).bat") $serverConsoleContent
    Write-BatFile (Join-Path $RootDir "Start Server (GUI).bat") $serverGuiContent
}

# Check if an OptiFine 1.16.5 installer JAR is already present in RootDir
$ofInstallers = Get-ChildItem -LiteralPath $RootDir -Filter "OptiFine_1.16.5_*.jar" -File -ErrorAction SilentlyContinue
if ($ofInstallers -and $ofInstallers.Count -gt 0) {
    $ofScript = Join-Path $PSScriptRoot "setup-optifine-1.16.5.ps1"
    if (Test-Path -LiteralPath $ofScript) {
        Write-Host "Found OptiFine 1.16.5 installer: $($ofInstallers[0].Name). Installing..." -ForegroundColor Yellow
        & $ofScript -InstallerPath $ofInstallers[0].FullName
    }
}

if ($CleanOldVersion) {
    Write-Host "Cleaning up old 1.14.4 binaries..." -ForegroundColor Yellow
    $toRemove = @(
        (Join-Path (Join-Path $RootDir "versions") "1.14.4"),
        (Join-Path $serverDir "minecraft_server.1.14.4.jar"),
        (Join-Path (Join-Path (Join-Path $RootDir "assets") "indexes") "1.14.json"),
        (Join-Path $RootDir "Client 1.14.4.bat"),
        (Join-Path $RootDir "Client (OptiFine HD F2 Ultra).bat")
    )
    foreach ($p in $toRemove) {
        if (Test-Path -LiteralPath $p) {
            Remove-Item -LiteralPath $p -Recurse -Force
            Write-Host "  - removed: $p"
        }
    }
}

Write-Host ""
Write-Host "Done! Minecraft Portable 1.16.5 is ready." -ForegroundColor Green
Write-Host "Launch game:   Client 1.16.5.bat  (or Client.bat)"
Write-Host "Launch server: Start Server 1.16.5 (Console).bat"
