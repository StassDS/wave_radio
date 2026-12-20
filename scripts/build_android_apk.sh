#!/usr/bin/env bash
# Собирает APK: dist/WaveRadio-<версия>-android.apk
# Нужны Android SDK и JDK 17 (`flutter doctor` покажет, чего не хватает).
#
# APK подписывается отладочным ключом — этого достаточно, чтобы установить его
# на свой телефон. Для публикации в магазине настройте собственный ключ:
# https://docs.flutter.dev/deployment/android#sign-the-app
#
# Ключ --split добавляет APK по архитектурам (меньше размер).
set -euo pipefail
cd "$(dirname "$0")/.."

command -v flutter >/dev/null || { echo "Flutter не найден"; exit 1; }
[ -d android ] || ./setup.sh

VERSION="$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/version:[[:space:]]*([0-9.]+).*/\1/')"
mkdir -p dist

flutter pub get
python3 scripts/patch_platforms.py
flutter build apk --release
cp build/app/outputs/flutter-apk/app-release.apk "dist/WaveRadio-$VERSION-android.apk"

if [ "${1:-}" = "--split" ]; then
  flutter build apk --release --split-per-abi
  for f in build/app/outputs/flutter-apk/app-*-release.apk; do
    abi="$(basename "$f" | sed -E 's/app-(.*)-release\.apk/\1/')"
    cp "$f" "dist/WaveRadio-$VERSION-android-$abi.apk"
  done
fi

echo
echo "Готово:"
ls -1 dist/*.apk
