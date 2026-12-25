#!/usr/bin/env bash
# Собирает APK: dist/WaveRadio-<версия>-android.apk
# Нужны Android SDK и JDK 17 (`flutter doctor` покажет, чего не хватает).
#
# Чем подписан APK:
#   WAVE_KEYSTORE (полный путь к .jks) и WAVE_KEYSTORE_PASSWORD заданы — постоянным
#   ключом, такие сборки ставятся поверх друг друга;
#   не заданы — отладочным ключом этого компьютера.
# Подробности: docs/DEVELOPMENT.md, раздел «Подпись APK».
#
# Ключ --split добавляет APK по архитектурам (меньше размер).
set -euo pipefail
cd "$(dirname "$0")/.."

command -v flutter >/dev/null || { echo "Flutter не найден"; exit 1; }
[ -d android ] || ./setup.sh

VERSION="$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/version:[[:space:]]*([0-9.]+).*/\1/')"
mkdir -p dist

# Сверяет подпись APK с постоянным ключом: лучше остановить сборку, чем выпустить
# файл, который не установится поверх прошлой версии.
check_signature() {
  [ -n "${WAVE_KEYSTORE:-}" ] || return 0
  local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}" signer want got
  signer="$(ls "$sdk"/build-tools/*/lib/apksigner.jar 2>/dev/null | sort -V | tail -1 || true)"
  [ -n "$signer" ] || { echo "apksigner не найден: проверьте ANDROID_HOME"; exit 1; }
  want="$(keytool -exportcert -keystore "$WAVE_KEYSTORE" -alias "${WAVE_KEY_ALIAS:-wave}" \
    -storepass:env WAVE_KEYSTORE_PASSWORD 2>/dev/null | sha256sum | cut -d' ' -f1)"
  got="$(java -jar "$signer" verify --print-certs "$1" \
    | sed -nE 's/.*certificate SHA-256 digest: ([0-9a-f]{64}).*/\1/p' | sort -u)"
  if [ -z "$got" ] || [ "$got" != "$want" ]; then
    echo "Подпись $1 не совпадает с постоянным ключом"; exit 1
  fi
  echo "Подпись верна, SHA-256 сертификата: $got"
}

if [ -z "${WAVE_KEYSTORE:-}" ]; then
  echo "Постоянный ключ не задан: APK будет подписан отладочным ключом"
fi

flutter pub get
python3 scripts/patch_platforms.py
flutter build apk --release
check_signature build/app/outputs/flutter-apk/app-release.apk
cp build/app/outputs/flutter-apk/app-release.apk "dist/WaveRadio-$VERSION-android.apk"

if [ "${1:-}" = "--split" ]; then
  flutter build apk --release --split-per-abi
  for f in build/app/outputs/flutter-apk/app-*-release.apk; do
    abi="$(basename "$f" | sed -E 's/app-(.*)-release\.apk/\1/')"
    check_signature "$f"
    cp "$f" "dist/WaveRadio-$VERSION-android-$abi.apk"
  done
fi

echo
echo "Готово:"
ls -1 dist/*.apk
