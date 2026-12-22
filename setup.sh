#!/usr/bin/env bash
# Подготовка проекта: создаёт платформенные папки (linux, android, windows),
# донастраивает их (scripts/patch_platforms.py), ставит зависимости, делает иконки.
# Скрипт можно запускать повторно.
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v flutter >/dev/null 2>&1; then
  echo "Flutter не найден. Установите: https://docs.flutter.dev/get-started/install"
  exit 1
fi

PY="$(command -v python3 || command -v python || true)"
if [ -z "$PY" ]; then
  echo "Нужен Python 3 (для scripts/patch_platforms.py)"
  exit 1
fi

if [ ! -d linux ] || [ ! -d android ] || [ ! -d windows ]; then
  # flutter create не должен затронуть наши файлы — делаем резервную копию
  BACKUP="$(mktemp -d)"
  cp pubspec.yaml "$BACKUP/pubspec.yaml"
  cp -r lib "$BACKUP/lib"

  flutter create --project-name wave_radio --org com.example \
    --platforms=linux,android,windows .

  cp "$BACKUP/pubspec.yaml" pubspec.yaml
  rm -rf lib
  cp -r "$BACKUP/lib" lib
  rm -f test/widget_test.dart
  rm -rf "$BACKUP"
fi

"$PY" scripts/patch_platforms.py

flutter pub get
# media_kit скачан — теперь можно отключить Lua-скрипты libmpv (иначе SIGSEGV)
"$PY" scripts/patch_platforms.py

# Иконки приложения (Android, Windows). Не критично, если не получится.
dart run flutter_launcher_icons || echo "Иконки не сгенерированы (не критично)"

echo
echo "Готово."
echo "  Запуск на Linux:    flutter run -d linux"
echo "  Запуск на Android:  flutter run -d <устройство>"
echo "  Сборка релизов:     scripts/build_linux_appimage.sh | build_android_apk.sh | build_windows.ps1"
