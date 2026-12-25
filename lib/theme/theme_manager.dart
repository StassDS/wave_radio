import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'radio_theme.dart';

/// Загружает темы из assets (встроенные) и из папки пользователя,
/// хранит выбранную тему и следит за изменениями файлов.
class ThemeManager extends ChangeNotifier {
  ThemeManager(this._prefs);

  final SharedPreferences _prefs;
  static const _prefKey = 'theme_id';

  List<WaveTheme> themes = [];
  String _currentId = '';
  String userDirPath = '';
  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _debounce;

  /// Тема-черновик из редактора: пока она задана, показывается вместо выбранной.
  WaveTheme? _preview;

  WaveTheme get current {
    final p = _preview;
    if (p != null) return p;
    if (themes.isEmpty) return WaveTheme.fallback();
    return themes.firstWhere(
      (t) => t.id == _currentId,
      orElse: () => themes.first,
    );
  }

  /// Выбранная пользователем тема (без учёта черновика редактора).
  WaveTheme get selected {
    if (themes.isEmpty) return WaveTheme.fallback();
    return themes.firstWhere(
      (t) => t.id == _currentId,
      orElse: () => themes.first,
    );
  }

  /// Применяет черновик на лету (живой просмотр). null — вернуть выбранную тему.
  void setPreview(Map<String, dynamic>? draft) {
    _preview = draft == null ? null : WaveTheme.fromJson('preview', draft);
    notifyListeners();
  }

  Future<void> init() async {
    _currentId = _prefs.getString(_prefKey) ?? '';
    final dir = await _themesDirectory();
    userDirPath = dir.path;
    await reload();
    // Живая перезагрузка: правите JSON в редакторе — тема меняется на лету.
    try {
      _watch = dir.watch().listen((_) {
        _debounce?.cancel();
        _debounce = Timer(const Duration(milliseconds: 300), reload);
      });
    } catch (_) {
      // на некоторых платформах слежение недоступно — есть кнопка «Обновить»
    }
  }

  Future<Directory> _themesDirectory() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/themes');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> reload() async {
    final loaded = <WaveTheme>[];

    // 1. Встроенные темы из assets/themes/*.json
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final paths = manifest
          .listAssets()
          .where((p) => p.startsWith('assets/themes/') && p.endsWith('.json'))
          .toList()
        ..sort();
      for (final p in paths) {
        try {
          final data = jsonDecode(await rootBundle.loadString(p));
          if (data is Map) {
            loaded.add(WaveTheme.fromJson(
              'builtin:${p.split('/').last}',
              Map<String, dynamic>.from(data),
              builtIn: true,
            ));
          }
        } catch (e) {
          debugPrint('Не удалось прочитать тему $p: $e');
        }
      }
    } catch (e) {
      debugPrint('Не удалось получить список встроенных тем: $e');
    }

    // 2. Темы пользователя из папки
    try {
      final dir = await _themesDirectory();
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final f in files) {
        final fileName = f.uri.pathSegments.last;
        try {
          final data = jsonDecode(await f.readAsString());
          if (data is Map) {
            loaded.add(WaveTheme.fromJson(
              'user:$fileName',
              Map<String, dynamic>.from(data),
            ));
          }
        } catch (e) {
          debugPrint('Ошибка в теме $fileName: $e');
        }
      }
    } catch (e) {
      debugPrint('Не удалось прочитать папку тем: $e');
    }

    themes = loaded;
    notifyListeners();
  }

  void select(String id) {
    _currentId = id;
    _prefs.setString(_prefKey, id);
    notifyListeners();
  }

  /// Принимает JSON текстом, сохраняет в папку пользователя и применяет.
  /// Возвращает текст ошибки или null при успехе.
  Future<String?> importJson(String text) async {
    try {
      final data = jsonDecode(text);
      if (data is! Map) return 'Ожидался JSON-объект { ... }';
      return await saveTheme(Map<String, dynamic>.from(data));
    } on FormatException catch (e) {
      return 'Некорректный JSON: ${e.message}';
    } catch (e) {
      return e.toString();
    }
  }

  /// Сохраняет тему (из импорта или редактора) файлом в папке пользователя
  /// и выбирает её. [replaceId] — id пользовательской темы (`user:файл.json`),
  /// которую нужно перезаписать, а не создавать рядом новую.
  Future<String?> saveTheme(Map<String, dynamic> map, {String? replaceId}) async {
    try {
      final name = (map['name'] ?? '').toString().trim();
      if (name.isEmpty) return 'В теме должно быть поле "name"';
      map['name'] = name;

      final dir = await _themesDirectory();
      String fileName;
      if (replaceId != null && replaceId.startsWith('user:')) {
        fileName = replaceId.substring(5);
      } else {
        fileName = '${_slug(name)}.json';
      }
      await File('${dir.path}/$fileName').writeAsString(
        const JsonEncoder.withIndent('  ').convert(map),
      );
      _preview = null;
      await reload();
      select('user:$fileName');
      onLocalChange?.call();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Вызывается при изменении тем пользователем (не при синхронизации).
  VoidCallback? onLocalChange;

  /// Пользовательские темы для синхронизации: имя файла, время изменения, размер.
  Future<List<Map<String, dynamic>>> exportUserThemes() async {
    final out = <Map<String, dynamic>>[];
    try {
      final dir = await _themesDirectory();
      for (final f in dir.listSync().whereType<File>()) {
        if (!f.path.endsWith('.json')) continue;
        final st = f.statSync();
        out.add({
          'file': f.uri.pathSegments.last,
          'mtime': st.modified.millisecondsSinceEpoch,
          'size': st.size,
        });
      }
    } catch (e) {
      debugPrint('exportUserThemes: $e');
    }
    return out;
  }

  /// Безопасное имя файла темы (без путей), иначе null.
  static String? safeThemeName(String name) {
    if (name.isEmpty || name.length > 120) return null;
    if (name.contains('/') || name.contains('\\') || name.contains('..')) return null;
    if (!name.endsWith('.json')) return null;
    return name;
  }

  Future<List<int>?> readThemeFile(String name) async {
    final safe = safeThemeName(name);
    if (safe == null) return null;
    final f = File('${(await _themesDirectory()).path}/$safe');
    return await f.exists() ? f.readAsBytes() : null;
  }

  /// Записывает тему, пришедшую с другого устройства, сохраняя время изменения.
  Future<void> writeSyncedTheme(String name, List<int> bytes, int mtimeMs) async {
    final safe = safeThemeName(name);
    if (safe == null) return;
    try {
      jsonDecode(utf8.decode(bytes)); // принимаем только корректный JSON
    } catch (_) {
      return;
    }
    final f = File('${(await _themesDirectory()).path}/$safe');
    await f.writeAsBytes(bytes);
    await f.setLastModified(DateTime.fromMillisecondsSinceEpoch(mtimeMs));
    await reload();
  }

  Future<void> delete(WaveTheme theme) async {
    if (theme.builtIn || !theme.id.startsWith('user:')) return;
    final dir = await _themesDirectory();
    final file = File('${dir.path}/${theme.id.substring(5)}');
    if (await file.exists()) await file.delete();
    final removed = _removedThemes();
    removed[theme.id.substring(5)] = DateTime.now().millisecondsSinceEpoch;
    await _prefs.setString(_removedKey, jsonEncode(removed));
    await reload();
  }

  static const _removedKey = 'themes_removed';

  Map<String, dynamic> _removedThemes() {
    try {
      final d = jsonDecode(_prefs.getString(_removedKey) ?? '{}');
      if (d is Map) return Map<String, dynamic>.from(d);
    } catch (_) {}
    return {};
  }

  /// Тему удалили здесь позже, чем её изменили на другом устройстве:
  /// синхронизация не должна её возвращать.
  bool removedAfter(String fileName, int mtimeMs) {
    final t = _removedThemes()[fileName];
    return t is num && t >= mtimeMs;
  }

  Future<void> copyToClipboard(WaveTheme theme) => Clipboard.setData(
        ClipboardData(
          text: const JsonEncoder.withIndent('  ').convert(theme.raw),
        ),
      );

  String _slug(String name) {
    final s = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9а-яё]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    return s.isEmpty ? 'theme' : s;
  }

  @override
  void dispose() {
    _watch?.cancel();
    _debounce?.cancel();
    super.dispose();
  }
}
