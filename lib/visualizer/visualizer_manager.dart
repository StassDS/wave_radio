import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../services/crash_log.dart';
import 'visualizer_preset.dart';

/// Список визуализаторов: встроенные + JSON-файлы из папки `visualizers`.
class VisualizerManager extends ChangeNotifier {
  List<VisualizerPreset> presets = [];
  String dirPath = '';
  final Map<String, String> errors = {};

  Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}visualizers');
    if (!await d.exists()) await d.create(recursive: true);
    dirPath = d.path;
    return d;
  }

  Future<void> load() async {
    final list = <VisualizerPreset>[];
    errors.clear();
    VisualizerPreset.builtInJson.forEach((id, src) {
      list.add(VisualizerPreset.parse(id, src, builtIn: true));
    });
    try {
      final dir = await _dir();
      final files = await dir
          .list()
          .where((f) => f is File && f.path.toLowerCase().endsWith('.json'))
          .cast<File>()
          .toList();
      files.sort((a, b) => a.path.compareTo(b.path));
      for (final f in files) {
        final name = f.uri.pathSegments.last;
        final id = 'user:${name.substring(0, name.length - 5)}';
        try {
          list.add(VisualizerPreset.parse(id, await f.readAsString()));
        } catch (e) {
          errors[name] = e.toString();
        }
      }
    } catch (e, st) {
      CrashLog.error(e, st, where: 'visualizers load');
    }
    presets = list;
    notifyListeners();
  }

  VisualizerPreset byId(String id) =>
      presets.firstWhere((p) => p.id == id, orElse: () => presets.first);

  /// Исходный JSON (для редактора).
  Future<String> source(VisualizerPreset p) async {
    if (p.builtIn) return VisualizerPreset.builtInJson[p.id] ?? VisualizerPreset.template;
    final f = await _fileFor(p.id.substring(5));
    return await f.exists() ? f.readAsString() : VisualizerPreset.template;
  }

  Future<File> _fileFor(String name) async {
    final d = await _dir();
    return File('${d.path}${Platform.pathSeparator}$name.json');
  }

  static String safeName(String s) {
    final t = s.trim().replaceAll(RegExp(r'[^\p{L}\p{N} _-]', unicode: true), '');
    return t.isEmpty ? 'visualizer' : (t.length > 60 ? t.substring(0, 60) : t);
  }

  /// Проверяет и сохраняет JSON. Возвращает id сохранённого пресета.
  /// Бросает [FormatException], если JSON не подходит.
  Future<String> save(String source, {String? existingId}) async {
    final probe = VisualizerPreset.parse('probe', source);
    final name = existingId != null && existingId.startsWith('user:')
        ? existingId.substring(5)
        : safeName(probe.name);
    final f = await _fileFor(name);
    await f.writeAsString(source);
    await load();
    return 'user:$name';
  }

  Future<void> remove(VisualizerPreset p) async {
    if (p.builtIn) return;
    final f = await _fileFor(p.id.substring(5));
    if (await f.exists()) await f.delete();
    await load();
  }
}
