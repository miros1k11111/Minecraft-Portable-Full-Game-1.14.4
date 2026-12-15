# Minecraft Portable (1.16.5 & 26.3)

Портативная сборка **Minecraft: Java Edition** с поддержкой версий **1.16.5** и **26.3** (клиент + сервер) в одной папке, с сохранением ваших миров (`saves/`), ресурспаков (`resourcepacks/`), шейдеров (`shaderpacks/`), `nick.txt` и `uuid.txt`.

## Версии

| Версия | Скрипт установки | Запуск клиента | Запуск сервера | Java |
| --- | --- | --- | --- | --- |
| **1.16.5** | `Setup 1.16.5.bat` | `Client 1.16.5.bat` / `Client.bat` | `Start Server 1.16.5 (Console).bat` | Java 8 (`runtime/jre-x64`, уже в сборке) |
| **26.3** | `Setup 26.3.bat` | `Client 26.3.bat` | `Start Server 26.3 (Console).bat` | Java 25 (`runtime/jre-25-x64`, скачивается автоматически) |

## Быстрый старт (Windows)

### Для 1.16.5
1. Запустите **`Setup 1.16.5.bat`**.
2. Запустите **`Client 1.16.5.bat`** (или `Client.bat`).

### Для 26.3 (Wilderness Bound)
1. Запустите **`Setup 26.3.bat`** — скрипт скачает официальные файлы Minecraft **26.3** с серверов Mojang с проверкой SHA-1, установит портативную **Java 25** в `runtime/jre-25-x64/` и переиспользует уже имеющиеся объекты из `assets/objects/`.
2. Запустите **`Client 26.3.bat`**.

## OptiFine / Шейдеры

- **Для 1.16.5**: скачайте `OptiFine_1.16.5_HD_U_G8.jar` с `optifine.net`, положите в корень папки (или в `optifine/`) и запустите **`Setup OptiFine 1.16.5.bat`** — появится **`Client 1.16.5 (OptiFine).bat`**.
- **Для 26.3**: скачайте `OptiFine_26.3_*.jar` (или `preview_OptiFine_26.3_*.jar` из раздела Preview Versions на `optifine.net`), положите в корень папки (или в `optifine/`) и запустите **`Setup OptiFine 26.3.bat`** — появится **`Client 26.3 (OptiFine).bat`**. (Если положить файл заранее до первого запуска `Setup 26.3.bat`, он установится автоматически.)

## Настройки

- **Никнейм**: `nick.txt` (если пустой — спросит при запуске).
- **UUID**: `uuid.txt` (если пустой — сгенерируется автоматически).
- **Память (RAM)**: по умолчанию `2G` для 1.16.5 и `4G` для 26.3. Чтобы задать свой объём для всех лаунчеров, создайте файл `ram.txt` со строкой, например `4G` или `6G`.
- **Безопасность**: во все скрипты запуска добавлен флаг `-Dlog4j2.formatMsgNoLookups=true`.

## Кроссплатформенная сборка (Python 3)

```bash
python3 scripts/setup_1_16_5.py --target-os windows
python3 scripts/setup_26_3.py --target-os windows
```

Дополнительные параметры: `--memory 4G`, `--workers 16`, `--skip-assets`, `--set-default`, `--target-os linux`.
