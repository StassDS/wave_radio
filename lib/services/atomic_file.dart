import 'dart:io';

/// Запись файла целиком: сначала рядом, потом замена. Если программу закроют
/// посреди записи, прежний файл останется цел. Записи в один и тот же файл
/// идут строго по очереди, поэтому два сохранения подряд не портят друг друга.
class AtomicFile {
  static final Map<String, Future<void>> _queues = {};

  static Future<void> write(File file, String text) {
    final prev = _queues[file.path] ?? Future<void>.value();
    final next = prev.catchError((Object _) {}).then((_) => _write(file, text));
    _queues[file.path] = next;
    return next;
  }

  static Future<void> _write(File file, String text) async {
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(text, flush: true);
    for (var attempt = 0; ; attempt++) {
      try {
        await tmp.rename(file.path);
        return;
      } on FileSystemException {
        // на Windows файл может быть на мгновение занят (антивирус, индексация)
        if (attempt >= 4) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }
}
