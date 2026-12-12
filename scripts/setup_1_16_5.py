#!/usr/bin/env python3
"""
Cross-platform builder for Minecraft Portable (1.16.5 and 26.3).
Uses only the Python 3 standard library.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import hashlib
import json
import shutil
import sys
import time
import urllib.request
import zipfile
from pathlib import Path
from typing import Dict, List, Optional, Tuple

VERSION_ID = "1.16.5"
DEFAULT_MANIFEST_URLS = [
    "https://piston-meta.mojang.com/mc/game/version_manifest_v2.json",
    "https://launchermeta.mojang.com/mc/game/version_manifest_v2.json",
]
DEFAULT_JAVA_RUNTIME_URL = (
    "https://piston-meta.mojang.com/v1/products/java-runtime/"
    "2ec0cc96c44e5a76b9c8b7c39df7210883d12871/all.json"
)
DEFAULT_ASSET_BASE_URL = "https://resources.download.minecraft.net"


def sha1_file(path: Path) -> str:
    h = hashlib.sha1()
    with path.open("rb") as f:
        while True:
            chunk = f.read(65536)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest().lower()


def download_verified(
    url: str,
    dest: Path,
    expected_sha1: Optional[str] = None,
    retries: int = 3,
    timeout: int = 30,
) -> bool:
    expected = expected_sha1.lower() if expected_sha1 else None
    if dest.is_file():
        if not expected or sha1_file(dest) == expected:
            return False

    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = dest.with_name(dest.name + ".tmp")

    for attempt in range(1, retries + 1):
        try:
            req = urllib.request.Request(
                url, headers={"User-Agent": "Minecraft-Portable-Setup/1.0"}
            )
            with urllib.request.urlopen(req, timeout=timeout) as resp, tmp_path.open("wb") as out:
                shutil.copyfileobj(resp, out)

            if expected:
                actual = sha1_file(tmp_path)
                if actual != expected:
                    raise ValueError(
                        f"SHA1 mismatch for {dest}: expected {expected}, got {actual}"
                    )

            tmp_path.replace(dest)
            return True
        except Exception:
            if tmp_path.exists():
                tmp_path.unlink(missing_ok=True)
            if attempt == retries:
                raise
            time.sleep(min(5, attempt * 1.5))
    return False


def fetch_json(url: str, timeout: int = 30) -> dict:
    req = urllib.request.Request(
        url, headers={"User-Agent": "Minecraft-Portable-Setup/1.0"}
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def is_rules_allowed(rules: Optional[List[dict]], target_os: str = "windows", arch: str = "64") -> bool:
    if not rules:
        return True
    allowed = False
    for rule in rules:
        if rule.get("features"):
            continue
        matches = True
        os_rule = rule.get("os")
        if os_rule:
            if "name" in os_rule and os_rule["name"] != target_os:
                matches = False
            if "arch" in os_rule:
                rule_arch = os_rule["arch"]
                if (rule_arch == "x86" and arch != "32") or (
                    rule_arch == "x64" and arch != "64"
                ):
                    matches = False
        if matches:
            allowed = rule.get("action") == "allow"
    return allowed


def is_library_allowed(lib: dict, target_os: str = "windows", arch: str = "64") -> bool:
    return is_rules_allowed(lib.get("rules"), target_os=target_os, arch=arch)


def extract_native_jar(
    jar_path: Path, natives_dir: Path, exclude_prefixes: Optional[List[str]] = None
) -> None:
    natives_dir.mkdir(parents=True, exist_ok=True)
    excludes = [p.replace("\\", "/") for p in (exclude_prefixes or ["META-INF/"])]
    with zipfile.ZipFile(jar_path, "r") as zf:
        for member in zf.infolist():
            name = member.filename.replace("\\", "/")
            if name.endswith("/") or member.is_dir():
                continue
            if any(name.lower().startswith(prefix.lower()) for prefix in excludes):
                continue
            target = (natives_dir / name).resolve()
            if not str(target).startswith(str(natives_dir.resolve())):
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(member, "r") as src, target.open("wb") as dst:
                shutil.copyfileobj(src, dst)


def write_bat(path: Path, content: str) -> None:
    normalized = content.replace("\r\n", "\n").replace("\n", "\r\n")
    path.write_bytes(normalized.encode("ascii"))


def install_portable_java(
    root_dir: Path,
    component: str,
    major_version: int,
    java_runtime_url: str = DEFAULT_JAVA_RUNTIME_URL,
    target_os: str = "windows",
    workers: int = 12,
) -> Path:
    target_dir = root_dir / "runtime" / f"jre-{major_version}-x64"
    java_bin = "javaw.exe" if target_os == "windows" else "java"
    if (target_dir / "bin" / java_bin).is_file():
        return target_dir

    platform_key = {
        "windows": "windows-x64",
        "linux": "linux",
        "osx": "mac-os-arm64",
    }.get(target_os, "windows-x64")

    all_runtimes = fetch_json(java_runtime_url)
    entries = all_runtimes.get(platform_key, {}).get(component, [])
    if not entries:
        raise RuntimeError(f"Java runtime {component} not found for {platform_key}")

    rt_manifest = fetch_json(entries[0]["manifest"]["url"])
    target_dir.mkdir(parents=True, exist_ok=True)
    pending: List[Tuple[str, Path, Optional[str]]] = []

    for rel, info in rt_manifest.get("files", {}).items():
        dest = target_dir / rel
        if info.get("type") == "directory":
            dest.mkdir(parents=True, exist_ok=True)
        elif info.get("type") == "file":
            raw = info.get("downloads", {}).get("raw")
            if raw:
                pending.append((raw["url"], dest, raw.get("sha1")))

    if pending:
        with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, workers)) as pool:
            futs = [pool.submit(download_verified, u, d, h) for (u, d, h) in pending]
            for fut in concurrent.futures.as_completed(futs):
                fut.result()

    return target_dir


def build_client_bat(
    classpath: str,
    asset_index_id: str,
    version_id: str = "1.16.5",
    java_dir_name: str = "jre-x64",
    memory: str = "2G",
    main_class: str = "net.minecraft.client.main.Main",
    extra_args: str = "",
    use_cp_argfile: bool = False,
) -> str:
    extra = f" {extra_args.strip()}" if extra_args.strip() else ""
    if use_cp_argfile:
        cp_block = ""
        cp_opt = f"@versions\\{version_id}\\cp.arg"
    else:
        cp_block = f'SET "CLASSPATH={classpath}"\n'
        cp_opt = "-cp %CLASSPATH%"

    return f"""@echo off
setlocal enabledelayedexpansion

SET "DIR=%~dp0"
if "%DIR:~-1%"=="\\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\\runtime\\{java_dir_name}"
SET "JAVA=%JAVA_HOME%\\bin\\javaw.exe"
if not exist "%JAVA%" SET "JAVA=javaw"

if not exist "%DIR%\\versions\\{version_id}\\{version_id}.jar" (
  echo [ERROR] Minecraft {version_id} files are not downloaded yet.
  echo Please run "Setup {version_id}.bat" first.
  pause
  exit /b 1
)

SET "MAX_MEM={memory}"
if exist "%DIR%\\ram.txt" (
  set /p RAM_CFG=<"%DIR%\\ram.txt"
  set "RAM_CFG=!RAM_CFG: =!"
  if not "!RAM_CFG!"=="" SET "MAX_MEM=!RAM_CFG!"
)

SET "LIBRARIES=versions\\{version_id}\\{version_id}-natives"
SET "MAIN_CLASS={main_class}"
{cp_block}SET "JAVA_OPTIONS=-Xmx%MAX_MEM% -XX:+UnlockExperimentalVMOptions -XX:+UseG1GC -XX:G1NewSizePercent=20 -XX:G1ReservePercent=20 -XX:MaxGCPauseMillis=50 -XX:G1HeapRegionSize=32M -XX:HeapDumpPath=MojangTricksIntelDriversForPerformance_javaw.exe_minecraft.exe.heapdump -Dlog4j2.formatMsgNoLookups=true -Djava.library.path=%LIBRARIES% -Dminecraft.launcher.brand=java-minecraft-launcher -Dminecraft.launcher.version=2.2.1 {cp_opt} %MAIN_CLASS%"

set "NICK="
if exist "%DIR%\\nick.txt" set /p NICK=<"%DIR%\\nick.txt"
set "NICK=!NICK: =!"
if "!NICK!"=="" (
  set /p NICK=Enter a nickname: 
  echo.
  set "NICK=!NICK: =!"
  if "!NICK!"=="" set "NICK=Player"
  >"%DIR%\\nick.txt" echo !NICK!
)

set "UUID="
if exist "%DIR%\\uuid.txt" set /p UUID=<"%DIR%\\uuid.txt"
set "UUID=!UUID: =!"
if "!UUID!"=="" (
  set "HEX=abcdef0123456789"
  set "UUID="
  for /L %%i in (1,1,32) do (
    set /a "RND=!random! %% 16"
    for %%x in (!RND!) do set "UUID=!UUID!!HEX:~%%x,1!"
  )
  >"%DIR%\\uuid.txt" echo !UUID!
)

start "" /D "%DIR%" /I /HIGH "%JAVA%" %JAVA_OPTIONS% --version {version_id} --gameDir . --assetsDir assets --assetIndex {asset_index_id} --accessToken 1337535510N --userType legacy --versionType release{extra} --uuid !UUID! --username !NICK!
"""


def build_server_bat(
    version_id: str = "1.16.5",
    java_dir_name: str = "jre-x64",
    memory: str = "2G",
    gui: bool = False,
) -> str:
    java_bin = "javaw.exe" if gui else "java.exe"
    fallback = "javaw" if gui else "java"
    nogui_flag = "" if gui else " nogui"
    return f"""@echo off
SET "DIR=%~dp0"
if "%DIR:~-1%"=="\\" SET "DIR=%DIR:~0,-1%"
SET "JAVA_HOME=%DIR%\\runtime\\{java_dir_name}"
SET "JAVA=%JAVA_HOME%\\bin\\{java_bin}"
if not exist "%JAVA%" SET "JAVA={fallback}"
SET "MAX_MEM={memory}"

if not exist "%DIR%\\server\\minecraft_server.{version_id}.jar" (
  echo [ERROR] server\\minecraft_server.{version_id}.jar not found.
  echo Please run "Setup {version_id}.bat" first.
  pause
  exit /b 1
)

start "" /D "%DIR%\\server" /I /HIGH "%JAVA%" -Xmx%MAX_MEM% -Xms1024M -Dlog4j2.formatMsgNoLookups=true -jar minecraft_server.{version_id}.jar{nogui_flag}
"""


def setup_portable(
    root_dir: Path,
    version_id: str = VERSION_ID,
    manifest_urls: Optional[List[str]] = None,
    java_runtime_url: str = DEFAULT_JAVA_RUNTIME_URL,
    asset_base_url: str = DEFAULT_ASSET_BASE_URL,
    target_os: str = "windows",
    workers: int = 12,
    memory: Optional[str] = None,
    skip_assets: bool = False,
    skip_java: bool = False,
    clean_old_version: bool = False,
    overwrite_default_launchers: Optional[bool] = None,
) -> Dict[str, object]:
    if memory is None:
        memory = "4G" if version_id != "1.16.5" else "2G"
    if overwrite_default_launchers is None:
        overwrite_default_launchers = (version_id == "1.16.5")

    urls = manifest_urls or DEFAULT_MANIFEST_URLS
    manifest = None
    last_err = None
    for url in urls:
        try:
            print(f"[1/6] Fetching manifest: {url}")
            manifest = fetch_json(url)
            break
        except Exception as exc:
            last_err = exc
            print(f"  Warning: {exc}", file=sys.stderr)
    if manifest is None:
        raise RuntimeError(f"Could not fetch version manifest: {last_err}")

    ver_entry = next(
        (v for v in manifest.get("versions", []) if v.get("id") == version_id), None
    )
    if not ver_entry:
        raise RuntimeError(f"Version {version_id} not found in manifest")

    version_dir = root_dir / "versions" / version_id
    version_json_path = version_dir / f"{version_id}.json"
    version_jar_path = version_dir / f"{version_id}.jar"
    natives_dir = version_dir / f"{version_id}-natives"

    print(f"[2/6] Downloading {version_id} metadata and client JAR...")
    download_verified(ver_entry["url"], version_json_path, ver_entry.get("sha1"))
    v_json = json.loads(version_json_path.read_text(encoding="utf-8"))

    client_dl = v_json["downloads"]["client"]
    download_verified(client_dl["url"], version_jar_path, client_dl.get("sha1"))

    java_info = v_json.get("javaVersion", {})
    java_major = int(java_info.get("majorVersion", 8))
    java_component = java_info.get("component")
    java_dir_name = "jre-x64" if java_major <= 8 else f"jre-{java_major}-x64"
    if java_major > 8 and not skip_java and java_component:
        print(f"  Ensuring portable Java {java_major} ({java_component})...")
        install_portable_java(
            root_dir=root_dir,
            component=java_component,
            major_version=java_major,
            java_runtime_url=java_runtime_url,
            target_os=target_os,
            workers=workers,
        )

    print(f"[3/6] Downloading libraries and natives for {target_os}...")
    cp_entries: List[str] = []
    cp_seen = set()
    sep = "\\" if target_os == "windows" else "/"

    for lib in v_json.get("libraries", []):
        if not is_library_allowed(lib, target_os=target_os, arch="64"):
            continue
        downloads = lib.get("downloads", {})
        artifact = downloads.get("artifact")
        if artifact:
            rel_path = artifact["path"]
            dest_lib = root_dir / "libraries" / rel_path
            download_verified(artifact["url"], dest_lib, artifact.get("sha1"))
            cp_str = f"libraries{sep}{rel_path.replace('/', sep)}"
            if cp_str.lower() not in cp_seen:
                cp_seen.add(cp_str.lower())
                cp_entries.append(cp_str)
            if target_os == "windows" and rel_path.endswith("-natives-windows.jar"):
                extract_native_jar(dest_lib, natives_dir, ["META-INF/"])

        natives = lib.get("natives", {})
        if target_os in natives:
            classifier_key = natives[target_os].replace("${arch}", "64")
            native_art = downloads.get("classifiers", {}).get(classifier_key)
            if native_art:
                dest_nat = root_dir / "libraries" / native_art["path"]
                download_verified(native_art["url"], dest_nat, native_art.get("sha1"))
                excludes = lib.get("extract", {}).get("exclude", ["META-INF/"])
                extract_native_jar(dest_nat, natives_dir, excludes)

    client_cp = f"versions{sep}{version_id}{sep}{version_id}.jar"
    if client_cp.lower() not in cp_seen:
        cp_entries.append(client_cp)

    classpath_str = (";" if target_os == "windows" else ":").join(cp_entries)
    (version_dir / "classpath.txt").write_text(classpath_str, encoding="ascii")
    if java_major > 8:
        (version_dir / "cp.arg").write_bytes(
            f"-cp\r\n{classpath_str}\r\n".encode("ascii")
        )

    asset_index_info = v_json["assetIndex"]
    asset_index_id = asset_index_info["id"]
    (version_dir / "asset_index.txt").write_text(asset_index_id, encoding="ascii")
    asset_index_path = root_dir / "assets" / "indexes" / f"{asset_index_id}.json"

    downloaded_assets = 0
    cached_assets = 0
    if not skip_assets:
        print(f"[4/6] Downloading asset index ({asset_index_id}) and objects...")
        download_verified(
            asset_index_info["url"], asset_index_path, asset_index_info.get("sha1")
        )
        asset_index = json.loads(asset_index_path.read_text(encoding="utf-8"))
        objects = asset_index.get("objects", {})
        objects_dir = root_dir / "assets" / "objects"
        objects_dir.mkdir(parents=True, exist_ok=True)

        pending: List[Tuple[str, Path, str]] = []
        seen_hashes = set()
        base = asset_base_url.rstrip("/")
        for obj in objects.values():
            h = obj["hash"].lower()
            if h in seen_hashes:
                continue
            seen_hashes.add(h)
            sub = h[:2]
            dest_obj = objects_dir / sub / h
            if dest_obj.is_file() and sha1_file(dest_obj) == h:
                cached_assets += 1
                continue
            pending.append((f"{base}/{sub}/{h}", dest_obj, h))

        print(f"  Cached: {cached_assets} | To download: {len(pending)}")
        if pending:
            with concurrent.futures.ThreadPoolExecutor(
                max_workers=max(1, workers)
            ) as pool:
                futures = [
                    pool.submit(download_verified, u, d, h) for (u, d, h) in pending
                ]
                for idx, fut in enumerate(concurrent.futures.as_completed(futures), 1):
                    fut.result()
                    downloaded_assets += 1
                    if idx % 100 == 0 or idx == len(pending):
                        print(f"  Downloaded {idx} / {len(pending)} assets...")

    print(f"[5/6] Downloading Minecraft Server {version_id}...")
    server_dir = root_dir / "server"
    server_dir.mkdir(parents=True, exist_ok=True)
    server_dl = v_json["downloads"]["server"]
    server_jar = server_dir / f"minecraft_server.{version_id}.jar"
    download_verified(server_dl["url"], server_jar, server_dl.get("sha1"))

    eula_path = server_dir / "eula.txt"
    if not eula_path.exists():
        eula_path.write_bytes(b"eula=true\r\n")

    print(f"[6/6] Generating Portable {version_id} launch scripts...")
    main_class = v_json.get("mainClass", "net.minecraft.client.main.Main")
    if target_os == "windows":
        client_bat = build_client_bat(
            classpath=classpath_str,
            asset_index_id=asset_index_id,
            version_id=version_id,
            java_dir_name=java_dir_name,
            memory=memory,
            main_class=main_class,
            use_cp_argfile=(java_major > 8),
        )
        server_console_bat = build_server_bat(
            version_id=version_id, java_dir_name=java_dir_name, memory=memory, gui=False
        )
        server_gui_bat = build_server_bat(
            version_id=version_id, java_dir_name=java_dir_name, memory=memory, gui=True
        )

        write_bat(root_dir / f"Client {version_id}.bat", client_bat)
        write_bat(
            root_dir / f"Start Server {version_id} (Console).bat", server_console_bat
        )
        write_bat(root_dir / f"Start Server {version_id} (GUI).bat", server_gui_bat)

        if overwrite_default_launchers:
            default_client = root_dir / "Client.bat"
            backup_client = root_dir / "Client 1.14.4.bat"
            if (
                default_client.is_file()
                and not backup_client.exists()
                and "1.14.4" in default_client.read_text(encoding="utf-8", errors="ignore")
            ):
                shutil.copy2(default_client, backup_client)
            write_bat(default_client, client_bat)
            write_bat(root_dir / "Start Server (Console).bat", server_console_bat)
            write_bat(root_dir / "Start Server (GUI).bat", server_gui_bat)
    else:
        sh_path = root_dir / f"client-{version_id}.sh"
        sh_content = f"""#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${{BASH_SOURCE[0]}}")" && pwd)"
cd "$DIR"
NICK="$(tr -d ' \\r\\n' < nick.txt 2>/dev/null || echo Player)"
UUID="$(tr -d ' \\r\\n' < uuid.txt 2>/dev/null || echo 9caf827d757f0d77e7d8203185369941)"
exec java -Xmx{memory} -Dlog4j2.formatMsgNoLookups=true \\
  -Djava.library.path="versions/{version_id}/{version_id}-natives" \\
  -cp "{classpath_str}" {main_class} \\
  --version {version_id} --gameDir . --assetsDir assets --assetIndex {asset_index_id} \\
  --accessToken 1337535510N --userType legacy --versionType release \\
  --uuid "$UUID" --username "$NICK"
"""
        sh_path.write_text(sh_content, encoding="utf-8")
        sh_path.chmod(0o755)

    if clean_old_version:
        for old_path in [
            root_dir / "versions" / "1.14.4",
            root_dir / "server" / "minecraft_server.1.14.4.jar",
            root_dir / "assets" / "indexes" / "1.14.json",
            root_dir / "Client 1.14.4.bat",
            root_dir / "Client (OptiFine HD F2 Ultra).bat",
        ]:
            if old_path.is_dir():
                shutil.rmtree(old_path)
            elif old_path.is_file():
                old_path.unlink()

    print(f"Done! Minecraft Portable {version_id} is ready.")
    return {
        "version": version_id,
        "java_major": java_major,
        "asset_index": asset_index_id,
        "classpath_count": len(cp_entries),
        "cached_assets": cached_assets,
        "downloaded_assets": downloaded_assets,
    }


def setup_portable_1_16_5(
    root_dir: Path,
    manifest_urls: Optional[List[str]] = None,
    asset_base_url: str = DEFAULT_ASSET_BASE_URL,
    target_os: str = "windows",
    workers: int = 12,
    memory: str = "2G",
    skip_assets: bool = False,
    clean_old_version: bool = False,
    overwrite_default_launchers: bool = True,
) -> Dict[str, object]:
    return setup_portable(
        root_dir=root_dir,
        version_id="1.16.5",
        manifest_urls=manifest_urls,
        asset_base_url=asset_base_url,
        target_os=target_os,
        workers=workers,
        memory=memory,
        skip_assets=skip_assets,
        clean_old_version=clean_old_version,
        overwrite_default_launchers=overwrite_default_launchers,
    )


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Build Minecraft Portable (1.16.5 / 26.3)")
    parser.add_argument("--version", default="1.16.5", help="Minecraft version (e.g. 1.16.5, 26.3)")
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="Portable Minecraft root directory",
    )
    parser.add_argument("--target-os", choices=["windows", "linux", "osx"], default="windows")
    parser.add_argument("--workers", type=int, default=12)
    parser.add_argument("--memory", default=None)
    parser.add_argument("--skip-assets", action="store_true")
    parser.add_argument("--skip-java", action="store_true")
    parser.add_argument("--clean-1.14.4", dest="clean_1_14_4", action="store_true")
    parser.add_argument("--no-default-overwrite", action="store_true")
    parser.add_argument("--set-default", action="store_true")
    args = parser.parse_args(argv)

    overwrite = True if args.set_default else (False if args.no_default_overwrite else None)
    setup_portable(
        root_dir=args.root.resolve(),
        version_id=args.version,
        target_os=args.target_os,
        workers=args.workers,
        memory=args.memory,
        skip_assets=args.skip_assets,
        skip_java=args.skip_java,
        clean_old_version=args.clean_1_14_4,
        overwrite_default_launchers=overwrite,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
