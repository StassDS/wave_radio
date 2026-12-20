import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Журнал ошибок. Строки пишутся синхронно, поэтому последняя запись
/// сохраняется даже если процесс упал целиком (например, из-за libmpv):
/// перед каждым подключением в журнал попадает название станции и ссылка.
class CrashLog {
  static File? _file;

  static String? get path => _file?.path;

  static Future<void> init() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final f = File('${dir.path}${Platform.pathSeparator}wave_radio.log');
      if (!f.existsSync()) f.createSync(recursive: true);
      // не даём файлу расти бесконечно
      if (f.lengthSync() > 512 * 1024) f.writeAsStringSync('');
      _file = f;
      write('--- запуск ---');
    } catch (e) {
      debugPrint('CrashLog: не удалось открыть журнал: $e');
    }
  }

  static void write(String message) {
    debugPrint(message);
    final f = _file;
    if (f == null) return;
    try {
      final t = DateTime.now().toIso8601String();
      f.writeAsStringSync('$t  $message\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // журнал не должен сам ронять программу
    }
  }

  static void error(Object error, StackTrace? stack, {String where = ''}) {
    final lines = (stack?.toString() ?? '').split('\n').take(8).join('\n');
    write('ОШИБКА${where.isEmpty ? '' : ' ($where)'}: $error\n$lines');
  }

  static void clear() {
    try {
      _file?.writeAsStringSync('');
    } catch (_) {}
  }
}
