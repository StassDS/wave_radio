# Разработка и сборка

## Запуск из исходников

1. Установите Flutter и системные пакеты.
   - Debian/Ubuntu: `sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev mpv libmpv-dev`
   - Fedora: `sudo dnf install mpv-libs-devel`
   - Arch: `sudo pacman -S --needed base-devel git cmake ninja clang pkgconf gtk3 mpv`
2. В папке проекта:
   ```bash
   chmod +x setup.sh
   ./setup.sh
   flutter run -d linux        # или: flutter run -d <устройство Android>
   ```
   `setup.sh` создаёт папки `linux/`, `android/`, `windows/`, донастраивает их
   (`scripts/patch_platforms.py`: разрешения Android, фоновое воспроизведение,
   цвет заголовка окна GNOME), ставит зависимости и делает иконки. Файлы в `lib/`
   он не трогает, запускать можно повторно. Папки платформ в репозиторий не
   попадают (см. `.gitignore`).

Телефон: включите отладку по USB, проверьте `flutter devices`.

## Если программа падает с SIGSEGV (Linux)

В `coredumpctl info wave_radio` в стеке видны `libluajit` и поток `lua/stats`.
Причина: системный libmpv собран с LuaJIT, и любая ошибка во встроенных Lua-скриптах
libmpv (stats, console, osc) роняет процесс из-за конфликта с libflutter_linux_gtk.so.
Плееру эти скрипты не нужны, поэтому `setup.sh` отключает их патчем пакета `media_kit`
(`scripts/patch_platforms.py`). Патч применяется заново после каждого `flutter pub get`
и очистки кэша; если сбросили кэш пакетов, выполните `python3 scripts/patch_platforms.py`
и **полностью перезапустите** приложение (hot reload не подходит).

## Сборка готовых файлов

Все файлы появляются в папке `dist/`.

| Платформа | Команда | Результат |
|---|---|---|
| Linux | `scripts/build_linux_appimage.sh` | `WaveRadio-<версия>-x86_64.AppImage` (libmpv внутри) |
| Android | `scripts/build_android_apk.sh` | `WaveRadio-<версия>-android.apk` |
| Windows | `scripts\build_windows.ps1` (PowerShell) | `WaveRadio-<версия>-windows-portable.zip` |

Каждую платформу собирают на ней самой: Windows-версию нельзя собрать на Linux
и наоборот. Если нужной системы под рукой нет, используйте **GitHub Actions**:
загрузите проект в репозиторий и откройте Actions → «Сборка» → Run workflow.
Все три файла соберутся на серверах GitHub, их можно скачать из результатов
запуска. При публикации тега `v0.3.0` они прикрепятся к релизу.

**Linux (AppImage).** Нужны те же пакеты, что и для запуска (`mpv`, `libmpv-dev`),
плюс `curl`. Скрипт сам скачает `linuxdeploy` и `appimagetool`. Запуск:
`chmod +x WaveRadio-*.AppImage && ./WaveRadio-*.AppImage`. Если AppImage не
стартует, поставьте `libfuse2` (или запустите с `--appimage-extract-and-run`).
GTK3 берётся из системы. Для широкой совместимости собирайте на старом
дистрибутиве (в CI это Ubuntu 24.04: в 22.04 нет libmpv.so.2); образ, собранный на свежем Arch, может не
запуститься на старых системах.

**Windows (без установки).** Один `.exe` Flutter не делает: рядом лежат
`flutter_windows.dll`, libmpv и папка `data`. Поэтому результат — zip. Распакуйте
его куда угодно и запускайте `wave_radio.exe`. Нужны Flutter и Visual Studio с
компонентом «Разработка классических приложений на C++».

**Android (APK).** Нужны Android SDK и JDK 17 (`flutter doctor`). APK подписан
отладочным ключом: его можно ставить на свой телефон (разрешите установку из
неизвестных источников). Для публикации в магазине нужен собственный ключ.
`build_android_apk.sh --split` дополнительно делает меньшие APK под каждую
архитектуру.

## Устранение проблем со сборкой

- **Устройства не видят друг друга при запуске из исходников.** Файрвол: TCP 48730, UDP 48731, UDP 5353 (см. `docs/DEVICES.md`).
- **`mimalloc.o missing` на Linux.** Плагин `media_kit_libs_linux` при сборке скачивает и собирает mimalloc.
  После сорванной попытки остаётся недособранный каталог. Решение: `rm -rf build linux/flutter/ephemeral`,
  затем `./setup.sh` и `flutter run -d linux`. Нужны `make`, `git`, доступ к GitHub.
- **Ошибки кодировки при запуске скриптов на Windows.** Задайте `PYTHONUTF8=1`.
- **`libmpv.so.2 не найден`** при сборке AppImage: нужна система с mpv 0.35+ (Ubuntu 24.04, Arch, Fedora).
- **Windows, ошибка STL1011 (`/await`).** `patch_platforms.py` добавляет в `windows/CMakeLists.txt`
  макрос `_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS`.

## Структура проекта

```
lib/
  main.dart                 точка входа, провайдеры
  models/                   станция, запись, элемент истории
  services/
    radio_browser_api.dart  поиск станций
    player_service.dart     воспроизведение, переподключение, запись, таймер сна
    app_settings.dart       настройки
    cover_service.dart      обложки треков (iTunes, Deezer)
    window_chrome.dart      цвет заголовка окна / системных панелей
    audio_handler.dart      Android: фон, уведомление, кнопки гарнитуры
    favorites_store.dart    избранное
    stream_recorder.dart    запись с разбиением по трекам
    recordings_store.dart   список записей (recordings.json)
    id3_tagger.dart         запись ID3v2.3 (источник, обложка)
  theme/
    radio_theme.dart        JSON -> ThemeData + параметры раскладки
    theme_drawing.dart      рисунки, движение и частицы темы, контуры SVG
    theme_images.dart       картинки темы: фон и объекты, разбор и размеры
    theme_manager.dart      загрузка тем и картинок, слежение за папкой, импорт
  ui/                       экраны (каталог, избранное, темы, каркас)
  widgets/                  плеер, карточки станций, логотип
assets/themes/              встроенные темы (images/ — их картинки)
docs/                       документация тем для LLM, JSON Schema
assets/icon/                иконка приложения
scripts/                    патчи платформ и сборка AppImage / APK / Windows
.github/workflows/          сборка всех платформ в GitHub Actions
```

## Тесты

`flutter test` проверяет плеер, запись, «Откат», разбор потоков и вёрстку экранов. Интернет не нужен:
станцию изображает локальный сервер (`test/support/fake_radio.dart`), звук декодирует настоящий libmpv.

- Windows: сначала соберите программу (`flutter build windows --release`), тесты возьмут её `libmpv-2.dll`.
- Linux: нужен системный `libmpv.so.2`.
- Другая библиотека: переменная `LIBMPV_PATH`. Если libmpv не найден, тесты плеера пропускаются.
