#!/usr/bin/env bash
# Собирает переносимый AppImage: dist/WaveRadio-<версия>-<arch>.AppImage
#
# libmpv и его зависимости кладутся внутрь образа, поэтому mpv на целевой
# машине ставить не нужно. GTK3 берётся из системы (есть в любом GNOME/KDE).
# Для максимальной совместимости собирайте на самом старом дистрибутиве,
# где хотите запускать (в CI это Ubuntu 22.04).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
APP=wave_radio

command -v flutter >/dev/null || { echo "Flutter не найден"; exit 1; }
[ -d linux ] || ./setup.sh

VERSION="$(grep -E '^version:' pubspec.yaml | head -1 | sed -E 's/version:[[:space:]]*([0-9.]+).*/\1/')"
MACHINE="$(uname -m)"
case "$MACHINE" in
  x86_64|aarch64) ;;
  *) echo "Архитектура $MACHINE не поддерживается"; exit 1 ;;
esac

echo "==> Сборка Flutter (release)"
flutter pub get
python3 scripts/patch_platforms.py
flutter build linux --release
BUNDLE="$(echo build/linux/*/release/bundle)"
[ -x "$BUNDLE/$APP" ] || { echo "Не найден $BUNDLE/$APP"; exit 1; }

echo "==> Поиск libmpv"
MPV_LIB="$(ldconfig -p 2>/dev/null | awk '/libmpv\.so\.2 /{print $NF; exit}')"
if [ -z "$MPV_LIB" ]; then
  MPV_LIB="$(find /usr/lib /usr/lib64 -name 'libmpv.so.2*' 2>/dev/null | head -1 || true)"
fi
[ -n "$MPV_LIB" ] || { echo "libmpv.so.2 не найден. Установите mpv / libmpv-dev."; exit 1; }
echo "    $MPV_LIB"

WORK="$ROOT/build/appimage"
APPDIR="$WORK/AppDir"
TOOLS="$WORK/tools"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin" "$TOOLS" "$ROOT/dist"

echo "==> Формирование AppDir"
cp -r "$BUNDLE"/. "$APPDIR/usr/bin/"
cp assets/icon/icon_256.png "$WORK/wave-radio.png"
cat > "$WORK/wave-radio.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Волна
Comment=Интернет-радио
Exec=wave_radio
Icon=wave-radio
Categories=AudioVideo;Audio;Player;
Terminal=false
EOF

fetch() { # url файл
  if [ ! -f "$2" ]; then
    echo "    загрузка $(basename "$1")"
    curl -fL --retry 3 -o "$2" "$1"
  fi
  chmod +x "$2"
}
fetch "https://github.com/linuxdeploy/linuxdeploy/releases/download/continuous/linuxdeploy-$MACHINE.AppImage" "$TOOLS/linuxdeploy"
fetch "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-$MACHINE.AppImage" "$TOOLS/appimagetool"

echo "==> Добавление libmpv и зависимостей"
export NO_STRIP=1
export LD_LIBRARY_PATH="$APPDIR/usr/bin/lib:${LD_LIBRARY_PATH:-}"
"$TOOLS/linuxdeploy" --appimage-extract-and-run \
  --appdir "$APPDIR" \
  --library "$MPV_LIB" \
  --desktop-file "$WORK/wave-radio.desktop" \
  --icon-file "$WORK/wave-radio.png"

# приложение ищет именно libmpv.so.2
if [ ! -e "$APPDIR/usr/lib/libmpv.so.2" ]; then
  real="$(ls "$APPDIR"/usr/lib/libmpv.so.2* 2>/dev/null | head -1 || true)"
  [ -n "$real" ] && ln -sf "$(basename "$real")" "$APPDIR/usr/lib/libmpv.so.2"
fi

# linuxdeploy намеренно не берёт в образ системные библиотеки вроде PipeWire, но
# без них libmpv не загрузится вовсе (чёрное окно). Кладём запасные копии: AppRun
# подключит каждую, только если в системе её нет.
FALLBACK="$APPDIR/usr/fallback"
mkdir -p "$FALLBACK"
export LC_ALL=C
ldd "$MPV_LIB" | awk '$3 ~ /^\// {print $1, $3}' | while read -r so path; do
  [ -e "$APPDIR/usr/lib/$so" ] && continue
  case "$so" in
    # ядро системы и видеодрайвер: чужие копии только навредят
    libc.so.*|libm.so.*|libdl.so.*|libpthread.so.*|librt.so.*|libresolv.so.*) continue ;;
    libstdc++.so.*|libgcc_s.so.*) continue ;;
    libGL*|libEGL*|libgbm*|libdrm*|libglapi*|libva*|libvdpau*|libvulkan*) continue ;;
    libX*|libxcb*|libwayland*|libudev*|libsystemd*) continue ;;
  esac
  mkdir -p "$FALLBACK/$so"
  cp -L "$path" "$FALLBACK/$so/$so"
  echo "    запасная $so"
done
unset LC_ALL

# собственный AppRun: подключает библиотеки из образа
rm -f "$APPDIR/AppRun"
cat > "$APPDIR/AppRun" <<'EOF'
#!/bin/sh
HERE="$(dirname "$(readlink -f "$0")")"
SYSTEM_LIBS="$( (ldconfig -p || /sbin/ldconfig -p) 2>/dev/null)"
EXTRA=""
for dir in "$HERE"/usr/fallback/*/; do
  [ -d "$dir" ] || continue
  case "$SYSTEM_LIBS" in
    *"$(basename "$dir") "*) ;;
    *) EXTRA="$EXTRA:${dir%/}" ;;
  esac
done
export LD_LIBRARY_PATH="$HERE/usr/lib:$HERE/usr/bin/lib$EXTRA${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$HERE/usr/bin/wave_radio" "$@"
EOF
chmod +x "$APPDIR/AppRun"

echo "==> Упаковка AppImage"
OUT="$ROOT/dist/WaveRadio-$VERSION-$MACHINE.AppImage"
ARCH="$MACHINE" "$TOOLS/appimagetool" --appimage-extract-and-run "$APPDIR" "$OUT"

echo
echo "Готово: $OUT"
