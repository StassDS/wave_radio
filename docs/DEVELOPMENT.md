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

**Android (APK).** Нужны Android SDK и JDK 17 (`flutter doctor`). Без настройки
APK подписывается отладочным ключом этого компьютера, см. «Подпись APK» ниже.
`build_android_apk.sh --split` дополнительно делает меньшие APK под каждую
архитектуру.

### Подпись APK

Имя приложения на Android (`io.github.stassds.wave_radio`) задаёт
`scripts/patch_platforms.py`. Не меняйте его: для телефона это будет другая программа.

Android ставит обновление поверх старой версии, только если обе подписаны одним
ключом. Поэтому релизы на GitHub подписываются постоянным ключом из секретов
репозитория (Settings → Secrets and variables → Actions):

| Секрет | Что в нём |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | файл ключа `.jks` в виде base64 |
| `ANDROID_KEYSTORE_PASSWORD` | пароль к нему |

Создать ключ (`keytool` есть в любом JDK). Имя ключа внутри файла должно быть `wave`:

```bash
keytool -genkeypair -v -storetype PKCS12 -keystore wave-radio.jks -alias wave \
  -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=Wave Radio"
```

Храните копию файла и пароль вне репозитория: без них обновления перестанут
ставиться поверх. Сборка по тегу без секретов останавливается с ошибкой, а ручной
запуск (Run workflow) предупреждает и берёт отладочный ключ.

Тем же ключом можно подписать локальную сборку. Нужны `ANDROID_HOME`, а также
`java` и `keytool` в `PATH`:

```bash
export WAVE_KEYSTORE=/полный/путь/wave-radio.jks
read -rs WAVE_KEYSTORE_PASSWORD && export WAVE_KEYSTORE_PASSWORD
./scripts/build_android_apk.sh
```

После сборки скрипт сверяет подпись APK с ключом и печатает отпечаток сертификата.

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
  audio/                    настоящий звук для визуализаторов
    sound_tap.dart          второй, беззвучный libmpv и совмещение со слышимым местом
    stream_relay.dart       одно соединение со станцией на плеер и анализ
    pcm_pipe.dart           канал в памяти, по которому libmpv отдаёт звук
    spectrum.dart           спектр, басы, удары
    orphans.dart            Android: закрывает libmpv, оставшийся от прошлого запуска
  visualizer/
    live_sound.dart         сглаженный звук для рисования (общий для фона и сцен)
    visualizer_*.dart       визуализатор на фоне и его пресеты
    scenes/                 полноэкранные сцены: список, рендерер, подбор чёткости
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
    theme_manager.dart      загрузка тем и картинок, слежение за папкой, импорт, цвета по обложке
    image_palette.dart      цвета темы из картинки или под её фон
  ui/                       экраны (каталог, избранное, темы, каркас)
  widgets/                  плеер, карточки станций, логотип
shaders/                    сцены полноэкранного визуализатора (GLSL)
assets/themes/              встроенные темы (images/ — их картинки)
docs/                       документация тем для LLM, JSON Schema
assets/icon/                иконка приложения
scripts/                    патчи платформ и сборка AppImage / APK / Windows
.github/workflows/          сборка всех платформ в GitHub Actions
```

## Телевизор

`DeviceKind.isTv` (`lib/services/device_kind.dart`) узнаёт телевизор через канал в `MainActivity`; канал,
карточку в меню ТВ и строки манифеста добавляет `patch_platforms.py`. Посмотреть ТВ-режим на компьютере
(управление стрелками и Enter): `flutter run -d windows --dart-define=WAVE_TV=true`.

- `lib/widgets/tv.dart` — правила пульта: `TvScope` (поля ввода, удержание «OK»), `TvCard` (карточка с рамкой,
  кнопки внутри пропускаются), `tvTheme` (подсветка), `TvFocusObserver` (первый пункт в окнах и меню).
- `lib/widgets/tv_rail.dart` — меню слева. Раскладка — `_tvBody` в `home_shell.dart`.
- Новая карточка со своими кнопками на ТВ оборачивается в `TvCard`, иначе пульт будет ходить по кнопкам внутри.

## Как добавить сцену визуализатора

1. Положите шейдер в `shaders/<id>.frag`. Первой строкой после `precision` подключите `common.glsl`:
   там звук (`BASS`, `MID`, `TREBLE`, `BEAT`, `uLevel`, `band(x)`), время, путь, поворот и цвета.
2. Впишите файл в раздел `shaders` в `pubspec.yaml`, а сцену с её цветами — в `VisualScene.all`
   (`lib/visualizer/scenes/scene.dart`). Кнопки, настройки и тест подхватят её сами.
3. Посмотреть кадры без запуска программы:
   `SCENE_SHOTS=<папка> flutter test test/scenes_test.dart`.

`uLite` равен 1 в экономном режиме (телевизоры и слабые видеочипы, см. `SceneBudget`): уменьшите в нём число
шагов и дальность. На приставке с Mali-G31 сцена должна укладываться в 30 мс при 400×225.

Порядок `uniform` в `common.glsl` должен совпадать с `SceneRenderer.render`. Сцене с `feedback: true`
вторым сэмплером передаётся её прошлый кадр. Сцене с `smooth: true` (полёт камеры) звук даётся сильнее сглаженным.

## Тесты

`flutter test` проверяет плеер, запись, «Откат», разбор потоков и вёрстку экранов. Интернет не нужен:
станцию изображает локальный сервер (`test/support/fake_radio.dart`), звук декодирует настоящий libmpv.

- Windows: сначала соберите программу (`flutter build windows --release`), тесты возьмут её `libmpv-2.dll`.
- Linux: нужен системный `libmpv.so.2`.
- Другая библиотека: переменная `LIBMPV_PATH`. Если libmpv не найден, тесты плеера пропускаются.
