import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'image_palette.dart';
import 'radio_theme.dart';
import 'theme_images.dart';

/// Загружает темы из assets (встроенные) и из папки пользователя,
/// хранит выбранную тему и следит за изменениями файлов.
class ThemeManager extends ChangeNotifier {
  ThemeManager(this._prefs);

  final SharedPreferences _prefs;
  bool _disposed = false;
  static const _prefKey = 'theme_id';

  List<WaveTheme> themes = [];
  String _currentId = '';
  String userDirPath = '';
  StreamSubscription<FileSystemEvent>? _watch;
  Timer? _debounce;

  /// Картинки рядом с темами пользователя: имя файла -> время изменения.
  Map<String, int> _userImages = {};

  /// Картинки, вложенные в программу.
  Set<String> _bundledImages = {};

  static const _bundledDir = 'assets/themes/images/';
  static const maxImageBytes = 20 * 1024 * 1024;

  /// Картинка темы по имени файла или null, если такого файла нет.
  /// Своей теме доступны и файлы из папки тем, и вложенные в программу.
  ImageProvider? image(WaveTheme theme, String src) {
    final stamp = theme.builtIn ? null : _userImages[src];
    final ImageProvider base;
    if (stamp != null) {
      base = _StampedFileImage(File('$userDirPath/$src'), stamp);
    } else if (_bundledImages.contains(src)) {
      base = AssetImage('$_bundledDir$src');
    } else {
      return null;
    }
    // Фотографии с телефона бывают по 50 мегапикселей: в памяти столько не нужно.
    return ResizeImage(base, width: 2560, height: 2560, policy: ResizeImagePolicy.fit);
  }

  List<String> missingImages(WaveTheme theme) =>
      [for (final s in theme.images) if (image(theme, s) == null) s];

  /// Копирует картинку в папку тем и возвращает имя файла для поля `src`.
  Future<String> addImage(String originalName, Uint8List bytes) async {
    final dot = originalName.lastIndexOf('.');
    final ext = dot < 0 ? '' : originalName.substring(dot + 1).toLowerCase();
    if (!themeImageExtensions.contains(ext)) {
      throw const FormatException('подходят PNG, JPG, GIF, WebP и BMP');
    }
    if (bytes.length > maxImageBytes) throw const FormatException('файл больше 20 МБ');
    var base = _slug(originalName.substring(0, dot));
    if (base.length > 80) base = base.substring(0, 80);

    final dir = await _themesDirectory();
    for (var n = 1;; n++) {
      final name = '$base${n == 1 ? '' : '_$n'}.$ext';
      final f = File('${dir.path}/$name');
      if (await f.exists()) {
        // тот же файл второй раз не копируем, а чужой не затираем
        if (!listEquals(await f.readAsBytes(), bytes)) continue;
      } else if (_bundledImages.contains(name)) {
        continue;
      } else {
        await f.writeAsBytes(bytes, flush: true);
      }
      await reload();
      return name;
    }
  }

  /// Тема-черновик из редактора: пока она задана, показывается вместо выбранной.
  WaveTheme? _preview;

  /// Тема, которая показана сейчас. У адаптивной цвета взяты с обложки.
  WaveTheme get current {
    final base = _preview ?? selected;
    final palette = _coverPalette;
    if (!base.adaptive || palette == null) return base;
    if (identical(base, _adaptedFrom) && _adapted != null) return _adapted!;
    final j = base.toJson();
    palette.apply(j, dark: base.brightness == Brightness.dark);
    _adaptedFrom = base;
    return _adapted = WaveTheme.fromJson(base.id, j, builtIn: base.builtIn);
  }

  ImagePalette? _coverPalette;
  WaveTheme? _adaptedFrom;
  WaveTheme? _adapted;
  String? _cover;
  bool _coverIsLogo = false;
  String? _coverStation;

  /// Картинка, с которой взяты цвета сейчас, и та, что читается.
  String? _coverDone;
  String? _coverPlan;
  Timer? _coverWait;

  /// Сколько ждать обложку следующего трека, прежде чем перейти к логотипу.
  static const coverGap = Duration(seconds: 5);

  /// Что показано в плеере: обложка трека (ссылка или файл), а без неё логотип
  /// станции. Картинка разбирается, только если выбрана адаптивная тема.
  void followCover({String? cover, String? logo, String? station}) {
    final has = cover != null && cover.isNotEmpty;
    final next = has ? cover : (logo ?? '');
    if (next == _cover && station == _coverStation) return;
    // между треками обложка на секунды пропадает: цвета не должны мигать
    final gap = !has && !_coverIsLogo && station == _coverStation && _coverPalette != null;
    _cover = next;
    _coverIsLogo = !has;
    _coverStation = station;
    _updateCover(gap ? coverGap : Duration.zero);
  }

  void _updateCover([Duration wait = Duration.zero]) {
    final cover = _cover;
    if (cover == null || !(_preview ?? selected).adaptive) return;
    if (cover == _coverPlan) return;
    _coverWait?.cancel();
    _coverPlan = cover;
    if (cover == _coverDone) return;
    if (wait == Duration.zero) {
      unawaited(_readCover(cover));
    } else {
      _coverWait = Timer(wait, () => unawaited(_readCover(cover)));
    }
  }

  Future<void> _readCover(String cover) async {
    ImagePalette? palette;
    if (cover.isNotEmpty) {
      final ImageProvider image =
          cover.startsWith('http') ? NetworkImage(cover) : FileImage(File(cover));
      // логотипы станций бывают огромными, целиком они не нужны
      palette = await ImagePalette.of(_coverIsLogo
          ? ResizeImage(image, width: 256, height: 256, policy: ResizeImagePolicy.fit)
          : image);
    }
    if (_disposed || cover != _coverPlan) return; // пока читали, сменился трек
    _coverDone = cover;
    _coverPalette = palette;
    _adapted = _adaptedFrom = null;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    super.notifyListeners();
    // выбрали адаптивную тему, когда музыка уже играет
    _updateCover();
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
      _bundledImages = {
        for (final p in manifest.listAssets())
          if (p.startsWith(_bundledDir)) p.substring(_bundledDir.length),
      };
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
      final all = dir.listSync().whereType<File>().toList();
      _userImages = {
        for (final f in all)
          if (safeImageName(f.uri.pathSegments.last) case final name?)
            name: f.statSync().modified.millisecondsSinceEpoch,
      };
      final files = all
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

  /// Пользовательские темы и их картинки для синхронизации:
  /// имя файла, время изменения, размер.
  Future<List<Map<String, dynamic>>> exportUserThemes() async {
    final out = <Map<String, dynamic>>[];
    try {
      final dir = await _themesDirectory();
      final used = {
        for (final t in themes)
          if (!t.builtIn) ...t.images,
      };
      for (final f in dir.listSync().whereType<File>()) {
        if (!f.path.endsWith('.json') && !used.contains(f.uri.pathSegments.last)) continue;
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

  /// Безопасное имя файла темы или её картинки (без путей), иначе null.
  static String? safeThemeName(String name) {
    if (name.isEmpty || name.length > 120) return null;
    if (name.contains('/') || name.contains('\\') || name.contains('..')) return null;
    return name.endsWith('.json') ? name : safeImageName(name);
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
    if (safe.endsWith('.json')) {
      try {
        jsonDecode(utf8.decode(bytes)); // принимаем только корректный JSON
      } catch (_) {
        return;
      }
    } else if (bytes.length > maxImageBytes) {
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
    _coverWait?.cancel();
    _disposed = true;
    super.dispose();
  }
}

/// Файл с отметкой времени: после замены картинки на диске под тем же именем
/// показывается новая, а не сохранённая в памяти.
@immutable
class _StampedFileImage extends FileImage {
  const _StampedFileImage(super.file, this.stamp);

  final int stamp;

  @override
  bool operator ==(Object other) =>
      other is _StampedFileImage && other.file.path == file.path && other.stamp == stamp;

  @override
  int get hashCode => Object.hash(file.path, stamp);
}
