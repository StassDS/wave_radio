import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/recording.dart';
import 'app_settings.dart';
import 'atomic_file.dart';
import 'crash_log.dart';

/// «Откат»: кольцевой буфер недавних треков на диске.
///
/// Пока включён откат, эфир пишется постоянно и нарезается по трекам. Завершённые
/// треки лежат здесь (список переживает перезапуск программы), пока не
/// понадобится место: тогда удаляются самые старые, чтобы уложиться в лимит.
/// Любой трек из буфера можно сохранить в «Записи».
class RollbackStore extends ChangeNotifier {
  RollbackStore(this.settings);

  final AppSettings settings;
  final List<Recording> _items = [];
  File? _index;
  String? _dirPath;

  List<Recording> get items => List.unmodifiable(_items);
  String? get dirPath => _dirPath;

  int get totalBytes => _items.fold(0, (a, r) => a + r.sizeBytes);
  int get budgetBytes => settings.rollbackMb * 1024 * 1024;

  Future<Directory> directory() async {
    if (_dirPath == null) await load();
    return Directory(_dirPath!);
  }

  Future<void> load() async {
    try {
      final base = await getApplicationSupportDirectory();
      final sep = Platform.pathSeparator;
      final dir = Directory('${base.path}${sep}rollback');
      if (!await dir.exists()) await dir.create(recursive: true);
      _dirPath = dir.path;
      _index = File('${dir.path}${sep}index.json');

      _items.clear();
      final known = <String>{};
      if (await _index!.exists()) {
        final data = jsonDecode(await _index!.readAsString());
        if (data is List) {
          for (final e in data) {
            if (e is! Map) continue;
            final r = Recording.fromJson(Map<String, dynamic>.from(e));
            if (r.path.isNotEmpty && await File(r.path).exists()) {
              _items.add(r);
              known.add(r.path);
            }
          }
        }
      }
      // недописанные фрагменты и файлы без записи в списке остались после сбоя
      await for (final f in dir.list()) {
        if (f is! File) continue;
        final name = f.uri.pathSegments.last;
        if (name == 'index.json' || known.contains(f.path)) continue;
        try {
          await f.delete();
        } catch (_) {}
      }
      _items.sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
      await trim(notify: false);
    } catch (e, st) {
      CrashLog.error(e, st, where: 'RollbackStore.load');
    }
    notifyListeners();
  }

  Future<void> add(Recording r) async {
    _items.insert(0, r);
    await trim(notify: false);
    await _save();
    notifyListeners();
  }

  /// Удаляет самые старые треки, пока буфер не уложится в лимит.
  Future<void> trim({bool notify = true}) async {
    final limit = budgetBytes;
    var changed = false;
    while (_items.isNotEmpty && totalBytes > limit) {
      final oldest = _items.last;
      _items.removeLast();
      await _deleteFiles(oldest);
      changed = true;
    }
    if (changed) {
      await _save();
      if (notify) notifyListeners();
    }
  }

  /// Убирает запись из буфера. [deleteFile] = false, если файл уже перенесён
  /// в «Записи».
  Future<void> remove(Recording r, {bool deleteFile = true}) async {
    _items.removeWhere((e) => e.id == r.id);
    if (deleteFile) await _deleteFiles(r);
    await _save();
    notifyListeners();
  }

  Future<void> clear() async {
    final all = List<Recording>.of(_items);
    _items.clear();
    for (final r in all) {
      await _deleteFiles(r);
    }
    await _save();
    notifyListeners();
  }

  Future<void> _deleteFiles(Recording r) async {
    for (final p in [r.path, r.coverPath]) {
      if (p == null || p.isEmpty) continue;
      try {
        final f = File(p);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<void> _save() async {
    final f = _index;
    if (f == null) return;
    try {
      await AtomicFile.write(
        f,
        jsonEncode(_items.map((r) => r.toJson()).toList()),
      );
    } catch (e, st) {
      CrashLog.error(e, st, where: 'RollbackStore.save');
    }
  }
}
