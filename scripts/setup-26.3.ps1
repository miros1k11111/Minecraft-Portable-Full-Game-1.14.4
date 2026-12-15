param(
    [switch]$SkipAssets,
    [switch]$SkipJava,
    [switch]$SetDefault,
    [int]$Workers = 12,
    [string]$Memory = "4G"
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

Add-Type -AssemblyName System.IO.Compression.FileSystem

$RootDir = Split-Path -Parent $PSScriptRoot
$VersionId = "26.3"
$ManifestUrls = @(
    "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json",
    "https://launchermeta.mojang.com/mc/game/version_manifest_v2.json"
)
$JavaRuntimeManifestUrl = "https://piston-meta.mojang.com/v1/products/java-runtime/2ec0cc96c44e5a76b9c8b7c39df7210883d12871/all.json"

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
            $wc.Headers.Add("User-Agent", "Minecraft-Portable-Setup/26.3")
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

function Test-RulesAllowed($rules) {
    if (-not $rules -or $rules.Count -eq 0) {
        return $true
    }
    $allowed = $false
    $osVersion = [System.Environment]::OSVersion.Version.ToString()
    foreach ($rule in $rules) {
        if ($rule.features) { continue }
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
            if ($name -notmatch '\.dll$') {
                # Only skip non-dlls if we're extracting modern combined native JARs,
                # or skip META-INF for classic natives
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
            }

            $outPath = Join-Path $NativesDir ($name -replace '/', '\')
            Ensure-Dir (Split-Path -Parent $outPath)
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $outPath, $true)
        }
    } finally {
        $zip.Dispose()
    }
}

function Invoke-ParallelDownloads {
    param(
        [System.Collections.Generic.List[hashtable]]$Items,
        [int]$MaxWorkers,
        [string]$Label
    )
    if (-not $Items -or $Items.Count -eq 0) { return }

    $pool = [runspacefactory]::CreateRunspacePool(1, [Math]::Max(1, $MaxWorkers))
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
                    $wc.Headers.Add("User-Agent", "Minecraft-Portable-Setup/26.3")
                    $wc.DownloadFile($Url, $tmp)
                    if (-not [string]::IsNullOrEmpty($ExpectedHash)) {
                        $fs = [System.IO.File]::OpenRead($tmp)
                        try {
                            $actual = ([System.BitConverter]::ToString($sha1.ComputeHash($fs)) -replace '-', '').ToLowerInvariant()
                        } finally {
                            $fs.Dispose()
                        }
                        if ($actual -ne $ExpectedHash) {
                            throw "SHA1 mismatch for $ExpectedHash"
                        }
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

    foreach ($item in $Items) {
        $ps = [powershell]::Create()
        $ps.RunspacePool = $pool
        [void]$ps.AddScript($workerScript).AddArgument($item.Url).AddArgument($item.Dest).AddArgument($item.Hash)
        $handle = $ps.BeginInvoke()
        [void]$jobs.Add(@{ PS = $ps; Handle = $handle })
    }

    $done = 0
    $total = $jobs.Count
    foreach ($job in $jobs) {
        try {
            [void]$job.PS.EndInvoke($job.Handle)
        } finally {
            $job.PS.Dispose()
        }
        $done++
        if (($done % 100 -eq 0) -or ($done -eq $total)) {
            Write-Host "  Downloaded $done / $total $Label..."
        }
    }
    $pool.Close()
    $pool.Dispose()
}

function Install-PortableJava {
    param(
        [string]$Component,
        [int]$MajorVersion,
        [string]$TargetDir,
        [int]$MaxWorkers
    )

    $javawPath = Join-Path (Join-Path $TargetDir "bin") "javaw.exe"
    if (Test-Path -LiteralPath $javawPath) {
        Write-Host "  Java $MajorVersion runtime already present at $TargetDir"
        return
    }

    Ensure-Dir $TargetDir

    # 1. Try official Mojang Java runtime manifest
    try {
        Write-Host "  Downloading Mojang Java runtime ($Component / Java $MajorVersion)..."
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add("User-Agent", "Minecraft-Portable-Setup/26.3")
        $allRaw = $wc.DownloadString($JavaRuntimeManifestUrl)
        $wc.Dispose()
        $allJson = $allRaw | ConvertFrom-Json

        $win64 = $allJson."windows-x64"
        $compProp = $win64.PSObject.Properties[$Component]
        if ($compProp -and $compProp.Value -and $compProp.Value.Count -gt 0) {
            $rtManifestUrl = $compProp.Value[0].manifest.url
            $wc2 = New-Object System.Net.WebClient
            $wc2.Headers.Add("User-Agent", "Minecraft-Portable-Setup/26.3")
            $rtRaw = $wc2.DownloadString($rtManifestUrl)
            $wc2.Dispose()
            $rtJson = $rtRaw | ConvertFrom-Json

            $rtItems = New-Object System.Collections.Generic.List[hashtable]
            foreach ($prop in $rtJson.files.PSObject.Properties) {
                $entry = $prop.Value
                $rel = ($prop.Name -replace '/', '\')
                $dest = Join-Path $TargetDir $rel
                if ($entry.type -eq "directory") {
                    Ensure-Dir $dest
                } elseif ($entry.type -eq "file" -and $entry.downloads -and $entry.downloads.raw) {
                    $hash = ([string]$entry.downloads.raw.sha1).ToLowerInvariant()
                    if ((Test-Path -LiteralPath $dest) -and ((Get-FileSha1 $dest) -eq $hash)) {
                        continue
                    }
                    [void]$rtItems.Add(@{
                        Url  = $entry.downloads.raw.url
                        Dest = $dest
                        Hash = $hash
                    })
                }
            }
            Write-Host "  Downloading $($rtItems.Count) Java $MajorVersion runtime files..."
            Invoke-ParallelDownloads -Items $rtItems -MaxWorkers $MaxWorkers -Label "runtime files"
            if (Test-Path -LiteralPath $javawPath) {
                return
            }
        }
    } catch {
        Write-Warning "Mojang Java runtime fetch failed, falling back to Adoptium Temurin $MajorVersion : $($_.Exception.Message)"
    }

    # 2. Fallback: Adoptium Temurin API
    $zipPath = Join-Path $RootDir "runtime\_java_${MajorVersion}.zip"
    $downloaded = $false
    foreach ($imgType in @("jre", "jdk")) {
        $apiUrl = "https://api.adoptium.net/v3/binary/latest/$MajorVersion/ga/windows/x64/$imgType/hotspot/normal/eclipse"
        try {
            Write-Host "  Trying Adoptium Temurin $MajorVersion ($imgType)..."
            [void](Download-VerifiedFile -Url $apiUrl -DestPath $zipPath)
            $downloaded = $true
            break
        } catch {
            Write-Warning "Adoptium $imgType failed: $($_.Exception.Message)"
        }
    }
    if (-not $downloaded) {
        throw "Could not download Java $MajorVersion runtime from Mojang or Adoptium."
    }

    $extractTmp = Join-Path $RootDir "runtime\_java_${MajorVersion}_extract"
    if (Test-Path -LiteralPath $extractTmp) {
        Remove-Item -LiteralPath $extractTmp -Recurse -Force
    }
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractTmp)
    Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue

    $subDirs = Get-ChildItem -LiteralPath $extractTmp -Directory
    $sourceRoot = if ($subDirs.Count -eq 1 -and -not (Test-Path -LiteralPath (Join-Path $extractTmp "bin"))) {
        $subDirs[0].FullName
    } else {
        $extractTmp
    }
    Copy-Item -Path (Join-Path $sourceRoot "*") -Destination $TargetDir -Recurse -Force
    Remove-Item -LiteralPath $extractTmp -Recurse -Force

    if (-not (Test-Path -LiteralPath $javawPath)) {
        throw "Java $MajorVersion installation failed: $javawPath not found."
    }
}

function Write-BatFile([string]$Path, [string]$Content) {
    $crlf = ($Content -replace "`r`n", "`n") -replace "`n", "`r`n"
    [System.IO.File]::WriteAllText($Path, $crlf, [System.Text.Encoding]::ASCII)
}

function Get-JvmArgsString($vJson) {
    $tokens = New-Object System.Collections.Generic.List[string]
    if ($vJson.arguments -and $vJson.arguments.jvm) {
        foreach ($arg in $vJson.arguments.jvm) {
            if ($arg -is [string]) {
                [void]$tokens.Add($arg)
            } elseif ($arg.rules -and (Test-RulesAllowed $arg.rules)) {
                if ($arg.value -is [System.Array]) {
                    foreach ($v in $arg.value) { [void]$tokens.Add([string]$v) }
                } else {
                    [void]$tokens.Add([string]$arg.value)
                }
            }
        }
    }

    $mapped = New-Object System.Collections.Generic.List[string]
    $hasCp = $false
    $hasNativePath = $false
    foreach ($tok in $tokens) {
        $t = $tok `
            -replace '\$\{natives_directory\}', '%LIBRARIES%' `
            -replace '\$\{launcher_name\}', 'java-minecraft-launcher' `
            -replace '\$\{launcher_version\}', '2.2.1' `
            -replace '\$\{classpath\}', '%CLASSPATH%'
        if ($t -eq "-cp" -or $t -eq "%CLASSPATH%") {
            $hasCp = $true
            continue
        }
        if ($t -like "-Djava.library.path=*") { $hasNativePath = $true }
        if ($t -match '\s') {
            [void]$mapped.Add("`"$t`"")
        } else {
            [void]$mapped.Add($t)
        }
    }
    if (-not $hasNativePath) { [void]$mapped.Add("-Djava.library.path=%LIBRARIES%") }
    [void]$mapped.Add("@versions\26.3\cp.arg")
    return ($mapped -join " ")
}

Write-Host "=== Minecraft Portable $VersionId Setup ===" -ForegroundColor Cyan
Write-Host "Workspace: $RootDir"

# 1. Fetch version_manifest_v2.json
$manifestJson = $null
foreach ($mUrl in $ManifestUrls) {
    try {
        Write-Host "[1/7] Fetching Mojang version manifest from $mUrl ..."
        $wc = New-Object System.Net.WebClient
        $wc.Headers.Add("User-Agent", "Minecraft-Portable-Setup/26.3")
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

# 2. Download 26.3.json & 26.3.jar
Write-Host "[2/7] Downloading $VersionId metadata and client JAR..."
$verSha1 = if ($versionEntry.sha1) { [string]$versionEntry.sha1 } else { "" }
[void](Download-VerifiedFile -Url $versionEntry.url -DestPath $versionJsonPath -ExpectedSha1 $verSha1)

$vJson = Get-Content -LiteralPath $versionJsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
[void](Download-VerifiedFile -Url $vJson.downloads.client.url -DestPath $versionJarPath -ExpectedSha1 $vJson.downloads.client.sha1)

# 3. Ensure Java 25 portable runtime
$javaComponent = if ($vJson.javaVersion -and $vJson.javaVersion.component) { [string]$vJson.javaVersion.component } else { "java-runtime-epsilon" }
$javaMajor = if ($vJson.javaVersion -and $vJson.javaVersion.majorVersion) { [int]$vJson.javaVersion.majorVersion } else { 25 }
$java25Dir = Join-Path (Join-Path $RootDir "runtime") "jre-$javaMajor-x64"

if (-not $SkipJava) {
    Write-Host "[3/7] Ensuring portable Java $javaMajor runtime ($javaComponent)..."
    Install-PortableJava -Component $javaComponent -MajorVersion $javaMajor -TargetDir $java25Dir -MaxWorkers $Workers
} else {
    Write-Host "[3/7] Skipping Java runtime setup (-SkipJava)."
}

# 4. Download libraries & extract Windows natives
Write-Host "[4/7] Downloading libraries and extracting Windows x64 natives..."
$classpathList = New-Object System.Collections.Generic.List[string]
$classpathSet = New-Object System.Collections.Generic.HashSet[string] ([System.StringComparer]::OrdinalIgnoreCase)

foreach ($lib in $vJson.libraries) {
    if (-not (Test-RulesAllowed $lib.rules)) { continue }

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
        if ($relWin -match '-natives-windows.*\.jar$') {
            Expand-NativeJar -JarPath $destLib -NativesDir $nativesDir -ExcludePrefixes @("META-INF/")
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
[System.IO.File]::WriteAllText((Join-Path $versionDir "cp.arg"), "-cp`r`n$classpathStr`r`n", [System.Text.Encoding]::ASCII)

# 5. Download assets
$assetIndexId = [string]$vJson.assetIndex.id
[System.IO.File]::WriteAllText((Join-Path $versionDir "asset_index.txt"), $assetIndexId, [System.Text.Encoding]::ASCII)
$assetIndexPath = Join-Path (Join-Path (Join-Path $RootDir "assets") "indexes") "$assetIndexId.json"

if (-not $SkipAssets) {
    Write-Host "[5/7] Downloading asset index ($assetIndexId) and verifying objects..."
    [void](Download-VerifiedFile -Url $vJson.assetIndex.url -DestPath $assetIndexPath -ExpectedSha1 $vJson.assetIndex.sha1)

    $assetIndexJson = Get-Content -LiteralPath $assetIndexPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $objectsDir = Join-Path (Join-Path $RootDir "assets") "objects"
    Ensure-Dir $objectsDir

    $pending = New-Object System.Collections.Generic.List[hashtable]
    $seenHashes = New-Object System.Collections.Generic.HashSet[string] ([System.StringComparer]::OrdinalIgnoreCase)
    $totalAssets = 0
    $skippedAssets = 0

    foreach ($prop in $assetIndexJson.objects.PSObject.Properties) {
        $totalAssets++
        $hash = ([string]$prop.Value.hash).ToLowerInvariant()
        if (-not $seenHashes.Add($hash)) { continue }
        $sub = $hash.Substring(0, 2)
        $destObj = Join-Path (Join-Path $objectsDir $sub) $hash
        if (Test-Path -LiteralPath $destObj) {
            if ((Get-FileSha1 $destObj) -eq $hash) {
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

    Write-Host "  Unique objects: $($seenHashes.Count) | Cached: $skippedAssets | To download: $($pending.Count)"
    Invoke-ParallelDownloads -Items $pending -MaxWorkers $Workers -Label "assets"
} else {
    Write-Host "[5/7] Skipping asset download (-SkipAssets)."
}

# 6. Download server JAR
Write-Host "[6/7] Downloading Minecraft Server $VersionId..."
$serverDir = Join-Path $RootDir "server"
Ensure-Dir $serverDir
$serverJarPath = Join-Path $serverDir "minecraft_server.$VersionId.jar"
[void](Download-VerifiedFile -Url $vJson.downloads.server.url -DestPath $serverJarPath -ExpectedSha1 $vJson.downloads.server.sha1)

$eulaPath = Join-Path $serverDir "eula.txt"
if (-not (Test-Path -LiteralPath $eulaPath)) {
    [System.IO.File]::WriteAllText($eulaPath, "eula=true`r`n", [System.Text.Encoding]::ASCII)
}

# 7. Generate 26.3 launch scripts
Write-Host "[7/7] Generating Portable $VersionId launcher scripts..."
$mainClass = if ($vJson.mainClass) { [string]$vJson.mainClass } else { "net.minecraft.client.main.Main" }
$jvmArgsFromJson = Get-JvmArgsString $vJson

$client263Content = @"
@echo off
setlocal enabledelayedexpansion

SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\runtime\jre-$javaMajor-x64"
SET "JAVA=%JAVA_HOME%\bin\javaw.exe"
if not exist "%JAVA%" SET "JAVA=javaw"

if not exist "%DIR%\versions\26.3\26.3.jar" (
  echo [ERROR] Minecraft 26.3 files are not downloaded yet.
  echo Please run "Setup 26.3.bat" first.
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
SET "MAIN_CLASS=$mainClass"
SET "JAVA_OPTIONS=-Xmx%MAX_MEM% -XX:+UnlockExperimentalVMOptions -XX:+UseG1GC -XX:G1NewSizePercent=20 -XX:G1ReservePercent=20 -XX:MaxGCPauseMillis=50 -XX:G1HeapRegionSize=32M -Dlog4j2.formatMsgNoLookups=true $jvmArgsFromJson %MAIN_CLASS%"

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

start "" /D "%DIR%" /I /HIGH "%JAVA%" %JAVA_OPTIONS% --version 26.3 --gameDir . --assetsDir assets --assetIndex $assetIndexId --accessToken 1337535510N --userType legacy --versionType release --uuid !UUID! --username !NICK!
"@
Write-BatFile (Join-Path $RootDir "Client 26.3.bat") $client263Content

$serverConsoleContent = @"
@echo off
SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\runtime\jre-$javaMajor-x64"
SET "JAVA=%JAVA_HOME%\bin\java.exe"
if not exist "%JAVA%" SET "JAVA=java"
SET "MAX_MEM=$Memory"

if not exist "%DIR%\server\minecraft_server.26.3.jar" (
  echo [ERROR] server\minecraft_server.26.3.jar not found.
  echo Please run "Setup 26.3.bat" first.
  pause
  exit /b 1
)

start "" /D "%DIR%\server" /I /HIGH "%JAVA%" -Xmx%MAX_MEM% -Xms1024M -Dlog4j2.formatMsgNoLookups=true -jar minecraft_server.26.3.jar nogui
"@
Write-BatFile (Join-Path $RootDir "Start Server 26.3 (Console).bat") $serverConsoleContent

$serverGuiContent = @"
@echo off
SET "DIR=%~dp0"
if "%DIR:~-1%"=="\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\runtime\jre-$javaMajor-x64"
SET "JAVA=%JAVA_HOME%\bin\javaw.exe"
if not exist "%JAVA%" SET "JAVA=javaw"
SET "MAX_MEM=$Memory"

if not exist "%DIR%\server\minecraft_server.26.3.jar" (
  echo [ERROR] server\minecraft_server.26.3.jar not found.
  echo Please run "Setup 26.3.bat" first.
  pause
  exit /b 1
)

start "" /D "%DIR%\server" /I /HIGH "%JAVA%" -Xmx%MAX_MEM% -Xms1024M -Dlog4j2.formatMsgNoLookups=true -jar minecraft_server.26.3.jar
"@
Write-BatFile (Join-Path $RootDir "Start Server 26.3 (GUI).bat") $serverGuiContent

if ($SetDefault) {
    Write-BatFile (Join-Path $RootDir "Client.bat") $client263Content
    Write-BatFile (Join-Path $RootDir "Start Server (Console).bat") $serverConsoleContent
    Write-BatFile (Join-Path $RootDir "Start Server (GUI).bat") $serverGuiContent
}

# Check if an OptiFine 26.3 installer JAR is already present in RootDir
$ofInstallers = @()
$ofInstallers += Get-ChildItem -LiteralPath $RootDir -Filter "OptiFine_26.3_*.jar" -File -ErrorAction SilentlyContinue
$ofInstallers += Get-ChildItem -LiteralPath $RootDir -Filter "preview_OptiFine_26.3_*.jar" -File -ErrorAction SilentlyContinue
if ($ofInstallers -and $ofInstallers.Count -gt 0) {
    $ofScript = Join-Path $PSScriptRoot "setup-optifine-26.3.ps1"
    if (Test-Path -LiteralPath $ofScript) {
        $newestOf = $ofInstallers | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        Write-Host "Found OptiFine 26.3 installer: $($newestOf.Name). Installing..." -ForegroundColor Yellow
        & $ofScript -InstallerPath $newestOf.FullName -Memory $Memory
    }
}

Write-Host ""
Write-Host "Done! Minecraft Portable 26.3 is ready." -ForegroundColor Green
Write-Host "Java runtime:  runtime\jre-$javaMajor-x64"
Write-Host "Launch game:   Client 26.3.bat"
Write-Host "Launch server: Start Server 26.3 (Console).bat"
