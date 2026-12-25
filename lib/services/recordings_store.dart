import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/recording.dart';
import 'atomic_file.dart';
import 'crash_log.dart';

/// Список сохранённых записей (recordings.json в папке данных приложения).
/// Записи, чьи файлы пропали с диска, при загрузке отбрасываются.
class RecordingsStore extends ChangeNotifier {
  final List<Recording> _items = [];
  File? _file;
  String? _coverDirPath;

  List<Recording> get items => List.unmodifiable(_items);

  /// Вызывается, когда появилась новая запись у пользователя (не при синхронизации).
  VoidCallback? onLocalChange;

  /// Записи, удалённые здесь: синхронизация не должна скачивать их снова.
  final Set<String> _removed = {};
  File? _removedFile;
  bool wasRemoved(String id) => _removed.contains(id);

  Recording? byId(String id) {
    for (final r in _items) {
      if (r.id == id) return r;
    }
    return null;
  }

  /// Добавляет запись, полученную с другого устройства (без запуска синхронизации).
  Future<void> addSynced(Recording r) async {
    if (byId(r.id) != null) return;
    _items.add(r);
    _items.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    await _save();
    notifyListeners();
  }

  /// Папка для скачанных обложек.
  String? get coverDirPath => _coverDirPath;

  Future<void> load() async {
    try {
      final base = await getApplicationSupportDirectory();
      final sep = Platform.pathSeparator;
      _file = File('${base.path}${sep}recordings.json');
      final covers = Directory('${base.path}${sep}rec_covers');
      if (!await covers.exists()) await covers.create(recursive: true);
      _coverDirPath = covers.path;

      _removedFile = File('${base.path}${sep}recordings_removed.json');
      if (await _removedFile!.exists()) {
        try {
          final ids = jsonDecode(await _removedFile!.readAsString());
          if (ids is List) _removed.addAll(ids.map((e) => e.toString()));
        } catch (e) {
          CrashLog.write('recordings_removed.json не прочитан: $e');
        }
      }

      if (await _file!.exists()) {
        final data = jsonDecode(await _file!.readAsString());
        if (data is List) {
          for (final e in data) {
            if (e is! Map) continue;
            final r = Recording.fromJson(Map<String, dynamic>.from(e));
            if (r.path.isNotEmpty && await File(r.path).exists()) _items.add(r);
          }
        }
      }
      _items.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    } catch (e, st) {
      CrashLog.error(e, st, where: 'RecordingsStore.load');
    }
    notifyListeners();
  }

  Future<void> add(Recording r) async {
    _items.insert(0, r);
    await _save();
    notifyListeners();
    onLocalChange?.call();
  }

  /// Удаляет запись из списка и файл (и обложку) с диска.
  Future<void> remove(Recording r) async {
    _items.removeWhere((e) => e.id == r.id);
    _removed.add(r.id);
    notifyListeners();
    for (final p in [r.path, r.coverPath]) {
      if (p == null || p.isEmpty) continue;
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } catch (e) {
        CrashLog.write('не удалось удалить $p: $e');
      }
    }
    await _save();
    try {
      final rf = _removedFile;
      if (rf != null) await AtomicFile.write(rf, jsonEncode(_removed.toList()));
    } catch (e, st) {
      CrashLog.error(e, st, where: 'RecordingsStore.removed');
    }
  }

  Future<void> _save() async {
    final f = _file;
    if (f == null) return;
    try {
      await AtomicFile.write(
        f,
        const JsonEncoder.withIndent('  ').convert(
          _items.map((r) => r.toJson()).toList(),
        ),
      );
    } catch (e, st) {
      CrashLog.error(e, st, where: 'RecordingsStore.save');
    }
  }
}
