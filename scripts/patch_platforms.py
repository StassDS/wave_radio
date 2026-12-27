#!/usr/bin/env python3
"""Донастраивает платформенные папки, которые создаёт `flutter create`.

Скрипт идемпотентный — его можно запускать сколько угодно раз.

media_kit: отключает Lua-скрипты libmpv (см. patch_media_kit) — без этого на
         Linux с системным libmpv+LuaJIT программа падает с SIGSEGV.
Android: интернет, http-потоки, фоновое воспроизведение (audio_service),
         название приложения, подпись постоянным ключом, Android TV.
Linux:   цвет заголовка окна из Dart (канал wave_radio/window), название
         и размер окна.
"""
import json
import os
import re
import sys
from pathlib import Path
from urllib.parse import unquote, urlparse

# На Windows консоль может быть в cp1252: печатаем русский текст как UTF-8.
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8")
    except Exception:
        pass

ROOT = Path(__file__).resolve().parent.parent


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def write(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8")


# ----------------------------------------------------------------------
# Android
# ----------------------------------------------------------------------
ANDROID_PERMISSIONS = [
    "android.permission.INTERNET",
    "android.permission.WAKE_LOCK",
    "android.permission.FOREGROUND_SERVICE",
    "android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK",
    "android.permission.POST_NOTIFICATIONS",
    "android.permission.ACCESS_NETWORK_STATE",
    "android.permission.ACCESS_WIFI_STATE",
    "android.permission.CHANGE_WIFI_MULTICAST_STATE",
]

ANDROID_SERVICES = """
        <service
            android:name="com.ryanheise.audioservice.AudioService"
            android:foregroundServiceType="mediaPlayback"
            android:exported="true"
            tools:ignore="Instantiatable">
            <intent-filter>
                <action android:name="android.media.browse.MediaBrowserService" />
            </intent-filter>
        </service>
        <receiver
            android:name="com.ryanheise.audioservice.MediaButtonReceiver"
            android:exported="true"
            tools:ignore="Instantiatable">
            <intent-filter>
                <action android:name="android.intent.action.MEDIA_BUTTON" />
            </intent-filter>
        </receiver>
"""


STAT_ICON = """<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24"
    android:tint="#FFFFFF">
    <path
        android:fillColor="#FFFFFF"
        android:pathData="M3,10h2v4H3zM7,6h2v12H7zM11,3h2v18h-2zM15,7h2v10h-2zM19,10h2v4h-2z" />
</vector>
"""



# Кнопки карточки плеера в шторке. Свой «крестик»: стандартный «стоп» —
# большой белый квадрат, который выглядит как ошибка загрузки значка.
MEDIA_ICONS = {
    "ic_media_favorite": "M12,21.35l-1.45,-1.32C5.4,15.36 2,12.28 2,8.5 2,5.42 4.42,3 7.5,3c1.74,0 3.41,0.81 4.5,2.09C13.09,3.81 14.76,3 16.5,3 19.58,3 22,5.42 22,8.5c0,3.78 -3.4,6.86 -8.55,11.54L12,21.35z",
    "ic_media_favorite_border": "M16.5,3c-1.74,0 -3.41,0.81 -4.5,2.09C10.91,3.81 9.24,3 7.5,3 4.42,3 2,5.42 2,8.5c0,3.78 3.4,6.86 8.55,11.54L12,21.35l1.45,-1.32C18.6,15.36 22,12.28 22,8.5 22,5.42 19.58,3 16.5,3zM12.1,18.55l-0.1,0.1 -0.1,-0.1C7.14,14.24 4,11.39 4,8.5 4,6.5 5.5,5 7.5,5c1.54,0 3.04,0.99 3.57,2.36h1.87C13.46,5.99 14.96,5 16.5,5c2,0 3.5,1.5 3.5,3.5 0,2.89 -3.14,5.74 -7.9,10.05z",
    "ic_media_close": "M19,6.41L17.59,5 12,10.59 6.41,5 5,6.41 10.59,12 5,17.59 6.41,19 12,13.41 17.59,19 19,17.59 13.41,12z",
}


# Постоянный ключ берётся из переменных окружения: путь к файлу и пароль. Без них
# сборка остаётся на отладочном ключе. Ключ и пароль в репозиторий не попадают.
ANDROID_SIGNING = """
    // Wave Radio: постоянный ключ (см. scripts/patch_platforms.py)
    val waveKeystore = System.getenv("WAVE_KEYSTORE").orEmpty()
    if (waveKeystore.isNotEmpty()) {
        signingConfigs.create("wave") {
            storeFile = file(waveKeystore)
            storePassword = System.getenv("WAVE_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("WAVE_KEY_ALIAS") ?: "wave"
            keyPassword = System.getenv("WAVE_KEYSTORE_PASSWORD")
        }
    }

"""


# Имя, по которому Android отличает программы друг от друга. После смены это для
# телефона другая программа: обновление поверх не встанет, данные не перенесутся.
# На Windows и Linux имя не трогаем: от него зависит папка с настройками.
ANDROID_APP_ID = "io.github.stassds.wave_radio"


def patch_android_app_id() -> None:
    gradle = ROOT / "android/app/build.gradle.kts"
    if not gradle.exists():
        return
    text = read(gradle)
    new, n = re.subn(
        r'applicationId = "[^"]*"', f'applicationId = "{ANDROID_APP_ID}"', text, count=1
    )
    if not n:
        sys.exit("Android: не нашёл applicationId в build.gradle.kts")
    if new != text:
        write(gradle, new)
        print(f"Android: имя приложения {ANDROID_APP_ID}")


def patch_android_focus() -> None:
    """Без рамки вокруг всего экрана при управлении пультом или клавиатурой.

    Android обводит выбранный элемент, а для него вся программа — один элемент.
    Внутри программы выбранную кнопку подсвечивает сам Flutter.
    """
    item = '<item name="android:defaultFocusHighlightEnabled">false</item>'
    for f in (ROOT / "android/app/src/main/res").glob("values*/styles.xml"):
        s = read(f)
        if item in s:
            continue
        s = re.sub(r'(<style name="(?:Launch|Normal)Theme"[^>]*>\n)',
                   lambda m: f"{m.group(1)}        {item}\n", s)
        write(f, s)


def patch_android_signing() -> None:
    gradle = ROOT / "android/app/build.gradle.kts"
    text = read(gradle) if gradle.exists() else ""
    if "WAVE_KEYSTORE" in text:
        return
    types = "    buildTypes {\n"
    debug = 'signingConfig = signingConfigs.getByName("debug")'
    if types not in text or debug not in text:
        print("Android: не нашёл место для подписи в build.gradle.kts")
        if os.environ.get("WAVE_KEYSTORE"):
            sys.exit(1)  # ключ задан, а подписать им нельзя
        return
    text = text.replace(types, ANDROID_SIGNING.lstrip("\n") + types, 1)
    text = text.replace(
        debug,
        "signingConfig = signingConfigs.getByName(\n"
        '                if (waveKeystore.isNotEmpty()) "wave" else "debug"\n'
        "            )",
        1,
    )
    write(gradle, text)
    print("Android: build.gradle.kts — подпись постоянным ключом")


# Спрашивает у системы, телевизор ли это (см. lib/services/device_kind.dart).
MAIN_ACTIVITY = """
import android.content.Context
import android.app.UiModeManager
import android.content.res.Configuration
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "wave_radio/device")
            .setMethodCallHandler { call, result ->
                if (call.method == "isTv") result.success(isTv()) else result.notImplemented()
            }
    }

    private fun isTv(): Boolean {
        val mode = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
        return mode.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature("android.software.leanback")
    }
}
"""


def patch_android_tv() -> None:
    """Android TV: значок в меню телевизора и установка без сенсорного экрана."""
    manifest = ROOT / "android/app/src/main/AndroidManifest.xml"
    if not manifest.exists():
        return
    text = original = read(manifest)
    for feature in ("android.software.leanback", "android.hardware.touchscreen"):
        if feature not in text:
            text = text.replace(
                "<application",
                f'<uses-feature android:name="{feature}" android:required="false" />\n    <application',
                1,
            )
    if "LEANBACK_LAUNCHER" not in text:
        text, n = re.subn(
            r'(\s*)<category android:name="android.intent.category.LAUNCHER"\s*/>',
            r'\g<0>\1<category android:name="android.intent.category.LEANBACK_LAUNCHER"/>',
            text,
            count=1,
        )
        if not n:
            sys.exit("Android: не нашёл LAUNCHER в AndroidManifest.xml")
    if "android:banner" not in text:
        text = text.replace("<application", '<application android:banner="@drawable/tv_banner"', 1)
    if text != original:
        write(manifest, text)
        print("Android: поддержка Android TV")

    banner = ROOT / "android/app/src/main/res/drawable-xxxhdpi/tv_banner.png"
    banner.parent.mkdir(parents=True, exist_ok=True)
    banner.write_bytes((ROOT / "assets/icon/tv_banner.png").read_bytes())


def patch_android() -> None:
    manifest = ROOT / "android/app/src/main/AndroidManifest.xml"
    if not manifest.exists():
        return
    text = read(manifest)
    original = text

    if "xmlns:tools" not in text:
        text = text.replace(
            "<manifest ",
            '<manifest xmlns:tools="http://schemas.android.com/tools" ',
            1,
        )

    for perm in ANDROID_PERMISSIONS:
        if perm not in text:
            text = text.replace(
                "<application",
                f'<uses-permission android:name="{perm}" />\n    <application',
                1,
            )

    if "usesCleartextTraffic" not in text:
        text = text.replace(
            "<application",
            '<application android:usesCleartextTraffic="true"',
            1,
        )

    if "com.ryanheise.audioservice.AudioService" not in text:
        text = text.replace("</application>", ANDROID_SERVICES + "    </application>", 1)

    text = re.sub(r'android:label="[^"]*"', 'android:label="Волна"', text, count=1)

    if text != original:
        write(manifest, text)
        print("Android: AndroidManifest.xml обновлён")

    # монохромная иконка для строки состояния и уведомления плеера
    icon = ROOT / "android/app/src/main/res/drawable/ic_stat_wave.xml"
    icon.parent.mkdir(parents=True, exist_ok=True)
    write(icon, STAT_ICON)
    for name, path in MEDIA_ICONS.items():
        write(
            icon.parent / f"{name}.xml",
            re.sub(r'pathData="[^"]+"', f'pathData="{path}"', STAT_ICON),
        )

    # Эти иконки упоминаются только строками в Dart. Без этого файла сжатие ресурсов
    # в релизной сборке выбрасывает кнопки audio_service, плагин падает, и радио
    # замолкает в фоне: нет ни уведомления, ни фонового сервиса.
    keep = ROOT / "android/app/src/main/res/raw/keep.xml"
    keep.parent.mkdir(parents=True, exist_ok=True)
    write(
        keep,
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<resources xmlns:tools="http://schemas.android.com/tools"\n'
        '    tools:keep="@drawable/ic_stat_wave,@drawable/ic_media_*,@drawable/audio_service_*" />\n',
    )

    # MainActivity должна наследоваться от AudioServiceActivity
    for activity in (ROOT / "android/app/src/main").rglob("MainActivity.kt"):
        code = read(activity)
        if "wave_radio/device" in code:
            continue
        package = re.search(r"^package .+$", code, re.M)
        if not package:
            sys.exit(f"Android: не понял {activity.name}")
        write(activity, package.group(0) + "\n" + MAIN_ACTIVITY)
        print(f"Android: {activity.name} обновлён")


# ----------------------------------------------------------------------
# Linux: цвет заголовка окна (GTK headerbar)
# ----------------------------------------------------------------------
LINUX_HANDLER = r"""
// --- Wave Radio: цвет заголовка окна, управляется из Dart ---------------
static GtkCssProvider* wave_css_provider = nullptr;

static gboolean wave_is_hex_color(const gchar* s) {
  if (s == nullptr || strlen(s) != 7 || s[0] != '#') return FALSE;
  for (int i = 1; i < 7; i++) {
    if (!g_ascii_isxdigit(s[i])) return FALSE;
  }
  return TRUE;
}

static void wave_apply_css(const gchar* css) {
  if (wave_css_provider == nullptr) {
    wave_css_provider = gtk_css_provider_new();
    gtk_style_context_add_provider_for_screen(
        gdk_screen_get_default(), GTK_STYLE_PROVIDER(wave_css_provider),
        GTK_STYLE_PROVIDER_PRIORITY_USER);
  }
  gtk_css_provider_load_from_data(wave_css_provider, css, -1, nullptr);
}

static void wave_window_method_call_cb(FlMethodChannel* channel,
                                       FlMethodCall* method_call,
                                       gpointer user_data) {
  g_autoptr(FlMethodResponse) response = nullptr;
  const gchar* name = fl_method_call_get_name(method_call);

  if (strcmp(name, "setColors") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    const gchar* bg = nullptr;
    const gchar* fg = nullptr;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* v_bg = fl_value_lookup_string(args, "background");
      FlValue* v_fg = fl_value_lookup_string(args, "foreground");
      if (v_bg != nullptr && fl_value_get_type(v_bg) == FL_VALUE_TYPE_STRING) {
        bg = fl_value_get_string(v_bg);
      }
      if (v_fg != nullptr && fl_value_get_type(v_fg) == FL_VALUE_TYPE_STRING) {
        fg = fl_value_get_string(v_fg);
      }
    }
    if (wave_is_hex_color(bg) && wave_is_hex_color(fg)) {
      g_autoptr(GString) css = g_string_new("");
      g_string_append_printf(css,
          "headerbar, headerbar.titlebar, .titlebar { background-image: none;"
          " background-color: %s; color: %s; border-color: %s;"
          " box-shadow: none; text-shadow: none; }\n", bg, fg, bg);
      g_string_append_printf(css,
          "headerbar:backdrop, .titlebar:backdrop {"
          " background-color: %s; color: %s; }\n", bg, fg);
      g_string_append_printf(css,
          "headerbar label, headerbar .title { color: %s; }\n", fg);
      g_string_append_printf(css,
          "headerbar button { color: %s; background-image: none;"
          " background-color: transparent; border-color: transparent;"
          " box-shadow: none; text-shadow: none; }\n", fg);
      g_string_append_printf(css,
          "headerbar button:hover { background-color: alpha(%s, 0.14); }\n", fg);
      g_string_append_printf(css,
          "headerbar button:active { background-color: alpha(%s, 0.24); }\n", fg);
      g_string_append_printf(css,
          "headerbar button image { color: %s; }\n", fg);
      wave_apply_css(css->str);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    } else {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "bad-args", "Expected #RRGGBB colours", nullptr));
    }
  } else if (strcmp(name, "reset") == 0) {
    wave_apply_css("");
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}
// ------------------------------------------------------------------------

"""

LINUX_CHANNEL_SETUP = r"""
  // Wave Radio: канал для смены цвета заголовка окна.
  {
    g_autoptr(FlStandardMethodCodec) wave_codec = fl_standard_method_codec_new();
    FlMethodChannel* wave_channel = fl_method_channel_new(
        fl_engine_get_binary_messenger(fl_view_get_engine(view)),
        "wave_radio/window", FL_METHOD_CODEC(wave_codec));
    fl_method_channel_set_method_call_handler(
        wave_channel, wave_window_method_call_cb, nullptr, nullptr);
    // канал живёт до конца работы приложения, поэтому его не освобождаем
  }
"""


def patch_linux_cmake() -> None:
    """Отключает статическую сборку mimalloc в media_kit_libs_linux: она
    скачивает исходники с GitHub и собирает их через make, а после любого
    сбоя оставляет недособранный каталог (ошибка «mimalloc.o missing»)."""
    cm = ROOT / "linux/CMakeLists.txt"
    if not cm.exists():
        return
    text = read(cm)
    marker = "MIMALLOC_USE_STATIC_LIBS"
    if marker in text:
        return
    new, n = re.subn(
        r"(project\([^)]*\)\n)",
        r"\1\n# Без скачивания и сборки mimalloc (см. scripts/patch_platforms.py)\n"
        r'set(MIMALLOC_USE_STATIC_LIBS OFF CACHE BOOL "" FORCE)\n',
        text,
        count=1,
    )
    if n:
        write(cm, new)
        print("Linux: CMakeLists.txt — mimalloc отключён")
    else:
        print("Linux: не нашёл project() в CMakeLists.txt, mimalloc не отключён")


def patch_linux() -> None:
    # patch_linux_cmake() отключён: ломал сборку у пользователя
    src = ROOT / "linux/runner/my_application.cc"
    if not src.exists():
        return
    text = read(src)
    if "wave_radio/window" in text:
        return

    activate = "static void my_application_activate(GApplication* application) {"
    register = "fl_register_plugins(FL_PLUGIN_REGISTRY(view));"
    if activate not in text or register not in text:
        print(
            "Linux: не удалось найти нужные места в my_application.cc — "
            "цвет заголовка окна работать не будет (остальное — да)."
        )
        return

    if "#include <string.h>" not in text:
        text = text.replace(
            '#include "my_application.h"',
            '#include "my_application.h"\n\n#include <string.h>',
            1,
        )
    text = text.replace(activate, LINUX_HANDLER + activate, 1)
    text = text.replace(register, register + "\n" + LINUX_CHANNEL_SETUP, 1)

    # название окна и размер по умолчанию
    text = re.sub(r'(set_title\([^;]*?)"wave_radio"', r'\1"Волна"', text)
    text = re.sub(
        r"gtk_window_set_default_size\(window, \d+, \d+\)",
        "gtk_window_set_default_size(window, 1000, 680)",
        text,
    )
    write(src, text)
    print("Linux: my_application.cc обновлён")

# ----------------------------------------------------------------------
# media_kit: отключить встроенные Lua-скрипты libmpv
# ----------------------------------------------------------------------
# Системный libmpv (Arch, Fedora, Debian…) собран с LuaJIT. Когда любой из
# встроенных скриптов (stats, console, osc, ytdl_hook…) выбрасывает ошибку Lua,
# LuaJIT разворачивает стек через _Unwind_RaiseException, который подменяет
# libflutter_linux_gtk.so — и процесс падает с SIGSEGV (поток «lua/stats»).
# Плееру скрипты не нужны, поэтому отключаем их до инициализации libmpv.
# Неизвестные опции libmpv молча игнорирует, так что список безопасен для
# любых версий mpv.
NO_LUA_MARKER = "WAVE_RADIO_NO_LUA_V2"
OLD_BLOCK = re.compile(r"\n        // WAVE_RADIO_NO_LUA.*?'ytdl': 'no',", re.S)
# Все встроенные Lua-скрипты mpv (player/scripting.c): osc, ytdl_hook, stats,
# console, auto_profiles, select, positioning, commands, context_menu.
NO_LUA_OPTIONS = """
        // WAVE_RADIO_NO_LUA_V2: без Lua-скриптов libmpv (иначе SIGSEGV на Linux)
        'load-scripts': 'no',
        'osc': 'no',
        'ytdl': 'no',
        'load-stats-overlay': 'no',
        'load-console': 'no',
        'load-osd-console': 'no',
        'load-auto-profiles': 'no',
        'load-select': 'no',
        'load-positioning': 'no',
        'load-commands': 'no',
        'load-context-menu': 'no',"""


def media_kit_root():
    cfg = ROOT / ".dart_tool" / "package_config.json"
    if not cfg.exists():
        return None
    data = json.loads(read(cfg))
    for pkg in data.get("packages", []):
        if pkg.get("name") != "media_kit":
            continue
        uri = pkg["rootUri"]
        if uri.startswith("file:"):
            path = unquote(urlparse(uri).path)
            if re.match(r"^/[A-Za-z]:", path):  # Windows: /C:/...
                path = path[1:]
            return Path(path)
        return (cfg.parent / uri).resolve()
    return None


def patch_windows() -> None:
    """audio_service_win использует /await; новые Visual Studio (STL1011)
    считают это ошибкой, пока не задан макрос подавления."""
    # название и размер окна; \x-коды — чтобы не зависеть от кодировки MSVC
    main_cpp = ROOT / "windows/runner/main.cpp"
    if main_cpp.exists():
        code = read(main_cpp)
        new = code.replace(
            'window.Create(L"wave_radio"',
            'window.Create(L"\\x0412\\x043E\\x043B\\x043D\\x0430"',
        ).replace("Win32Window::Size size(1280, 720);", "Win32Window::Size size(1000, 680);")
        if new != code:
            write(main_cpp, new)
            print("Windows: main.cpp обновлён")

    cm = ROOT / "windows/CMakeLists.txt"
    if not cm.exists():
        return
    text = read(cm)
    if "_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS" in text:
        return
    new, n = re.subn(
        r"(project\([^)]*\)\n)",
        r"\1\n# audio_service_win: /await (см. scripts/patch_platforms.py)\n"
        r"add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)\n",
        text,
        count=1,
    )
    if n:
        write(cm, new)
        print("Windows: CMakeLists.txt обновлён")
    else:
        print("Windows: не нашёл project() в CMakeLists.txt")


def patch_media_kit() -> None:
    root = media_kit_root()
    if root is None:
        print("media_kit: не найден (сначала выполните `flutter pub get`)")
        return
    target = root / "lib/src/player/native/player/real.dart"
    if not target.exists():
        print(f"media_kit: нет файла {target}")
        return
    text = read(target)
    if NO_LUA_MARKER in text:
        return
    text = OLD_BLOCK.sub("", text)  # обновление с первой версии патча
    anchor = "final options = <String, String>{"
    if anchor not in text:
        print(
            "media_kit: не удалось найти место для патча (другая версия пакета). "
            "Если программа падает с SIGSEGV в libluajit — напишите об этом."
        )
        return
    write(target, text.replace(anchor, anchor + NO_LUA_OPTIONS, 1))
    print(f"media_kit: Lua-скрипты libmpv отключены ({target})")


if __name__ == "__main__":
    patch_android()
    patch_android_tv()
    patch_android_app_id()
    patch_android_focus()
    patch_android_signing()
    patch_linux()
    patch_windows()
    patch_media_kit()
