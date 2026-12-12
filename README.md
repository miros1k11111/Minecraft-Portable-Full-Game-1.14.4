# Minecraft Portable 1.16.5

Портативная сборка **Minecraft: Java Edition 1.16.5** (клиент + сервер) на базе встроенной `runtime/jre-x64` (`Java 1.8.0_51`).

## Быстрый старт (Windows)

1. Запустите **`Setup 1.16.5.bat`**.
   - Скрипт автоматически скачает официальные файлы Minecraft **1.16.5** с серверов Mojang (`piston-meta.mojang.com` / `resources.download.minecraft.net`) с проверкой SHA-1:
     - `versions/1.16.5/1.16.5.json` и `versions/1.16.5/1.16.5.jar`
     - недостающие библиотеки в `libraries/` и нативные DLL в `versions/1.16.5/1.16.5-natives/`
     - индекс ресурсов `assets/indexes/1.16.json` и недостающие объекты в `assets/objects/` (уже имеющиеся файлы из 1.14.4 используются повторно)
     - сервер `server/minecraft_server.1.16.5.jar`
   - Обновит скрипты запуска:
     - `Client 1.16.5.bat` и `Client.bat`
     - `Start Server 1.16.5 (Console).bat` и `Start Server (Console).bat`
     - `Start Server 1.16.5 (GUI).bat` и `Start Server (GUI).bat`
   - При желании удалит устаревшие бинарники `1.14.4` (при этом `saves/`, `resourcepacks/`, `shaderpacks/`, `options*.txt`, `nick.txt`, `uuid.txt` и `runtime/` всегда сохраняются).

2. Запустите **`Client 1.16.5.bat`** (или `Client.bat`).

## Установка OptiFine 1.16.5 (опционально)

1. Скачайте установщик OptiFine для 1.16.5 (например, `OptiFine_1.16.5_HD_U_G8.jar`) с официального сайта `optifine.net`.
2. Положите файл `OptiFine_1.16.5_*.jar` в корень папки (рядом с `Setup OptiFine 1.16.5.bat`).
3. Запустите **`Setup OptiFine 1.16.5.bat`** — он распакует `launchwrapper-of`, пропатчит клиент и создаст **`Client 1.16.5 (OptiFine).bat`**.

## Настройки

- **Никнейм**: файл `nick.txt` (если пустой — спросит при запуске).
- **UUID**: файл `uuid.txt` (если пустой — сгенерируется автоматически).
- **Память (RAM)**: по умолчанию выделяется `2G`. Чтобы изменить объём (например, на `4G`), создайте файл `ram.txt` со строкой `4G`.
- **Безопасность**: во все скрипты запуска клиента и сервера 1.16.5 добавлен флаг `-Dlog4j2.formatMsgNoLookups=true`.

## Кроссплатформенная сборка (Python 3)

При необходимости подготовить папку сборки можно и через Python 3 (без сторонних зависимостей):

```bash
python3 scripts/setup_1_16_5.py --target-os windows
```

Дополнительные параметры:
- `--clean-1.14.4` — удалить старые файлы `1.14.4` после завершения
- `--memory 4G` — задать объём памяти по умолчанию
- `--workers 16` — число потоков загрузки ресурсов
- `--target-os linux` — сгенерировать `client-1.16.5.sh` вместо `.bat`
