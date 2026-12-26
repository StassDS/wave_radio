import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:media_kit/media_kit.dart';

import '../services/crash_log.dart';

/// Закрывает экземпляры libmpv, оставшиеся от прошлого запуска.
///
/// На Android кнопка «Назад» уничтожает код программы на Dart, но процесс и
/// libmpv в нём продолжают жить. При следующем открытии такой экземпляр получал
/// сообщения FFmpeg (они общие на процесс) и вызывал уже удалённую функцию:
/// программа падала при смене станции. Адреса хранятся в переменной окружения:
/// она живёт ровно столько, сколько процесс.
abstract final class MpvOrphans {
  static const _key = 'WAVE_RADIO_MPV';

  /// Адрес libmpv → дескриптор его канала со звуком (-1 — канала нет).
  static final Map<int, int> _mine = {};

  static final _c = DynamicLibrary.process();
  static final _getenv = _c.lookupFunction<Pointer<Utf8> Function(Pointer<Utf8>),
      Pointer<Utf8> Function(Pointer<Utf8>)>('getenv');
  static final _setenv = _c.lookupFunction<
      Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Int32),
      int Function(Pointer<Utf8>, Pointer<Utf8>, int)>('setenv');

  static final _close =
      _c.lookupFunction<Int32 Function(Int32), int Function(int)>('close');

  /// Вызывается один раз при запуске, до создания плееров.
  static void closeOld() {
    if (!Platform.isAndroid) return;
    final key = _key.toNativeUtf8();
    try {
      final v = _getenv(key);
      final old = v == nullptr ? '' : v.toDartString();
      if (old.isEmpty) return;
      final mpv = DynamicLibrary.open('libmpv.so');
      final silence = mpv.lookupFunction<
          Void Function(Pointer<Void>, Pointer<Void>, Pointer<Void>),
          void Function(
              Pointer<Void>, Pointer<Void>, Pointer<Void>)>('mpv_set_wakeup_callback');
      final handles = <int>[];
      for (final e in old.split(',')) {
        final parts = e.split(':').map(int.parse).toList();
        // сначала отключаем все вызовы и только потом закрываем
        silence(Pointer.fromAddress(parts[0]), nullptr, nullptr);
        // анализатор мог замереть на записи в канал, который никто не читает
        if (parts[1] >= 0) _close(parts[1]);
        handles.add(parts[0]);
      }
      _save();
      CrashLog.write('плееры от прошлого запуска: ${handles.length}, закрываем');
      // закрытие ждёт потоки libmpv, поэтому не на основном изоляте
      unawaited(Isolate.run(() => _destroy(handles)));
    } catch (e, st) {
      CrashLog.error(e, st, where: 'плееры прошлого запуска');
    } finally {
      malloc.free(key);
    }
  }

  static void _destroy(List<int> handles) {
    final destroy = DynamicLibrary.open('libmpv.so')
        .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
            'mpv_terminate_destroy');
    for (final h in handles) {
      destroy(Pointer.fromAddress(h));
    }
  }

  static Future<void> add(Player player, {int pipe = -1}) async {
    final p = player.platform;
    if (!Platform.isAndroid || p is! NativePlayer) return;
    _mine[await p.handle] = pipe;
    _save();
  }

  /// Перед [Player.dispose]: дальше этот экземпляр закроет media_kit.
  static Future<void> remove(Player player) async {
    final p = player.platform;
    if (!Platform.isAndroid || p is! NativePlayer) return;
    _mine.remove(await p.handle);
    _save();
  }

  static void _save() {
    final key = _key.toNativeUtf8();
    final v = _mine.entries.map((e) => '${e.key}:${e.value}').join(',').toNativeUtf8();
    _setenv(key, v, 1);
    malloc
      ..free(key)
      ..free(v);
  }
}
