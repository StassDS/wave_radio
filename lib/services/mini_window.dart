import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

import 'crash_log.dart';

/// Даёт программе закончить дела (дописать запись эфира) перед закрытием окна.
class _CloseGuard with WindowListener {
  _CloseGuard(this.action);

  final Future<void> Function() action;
  bool _closing = false;

  @override
  void onWindowClose() async {
    if (_closing) return;
    _closing = true;
    try {
      await windowManager.hide();
      await action().timeout(const Duration(seconds: 15));
    } catch (e, st) {
      CrashLog.error(e, st, where: 'window close');
    }
    // На Windows разбор окна вместе с движком Flutter и плагинами падает внутри
    // flutter_windows.dll (Windows записывает сбой при каждом закрытии). Всё
    // уже сохранено, поэтому просто завершаем процесс.
    if (Platform.isWindows) exit(0);
    await windowManager.destroy();
  }
}

/// Переключение окна в компактный мини-плеер (Linux и Windows):
/// маленькое окно поверх остальных с обложкой, названием и кнопками.
class MiniWindow extends ChangeNotifier {
  static bool get supported => Platform.isLinux || Platform.isWindows;

  static const miniSize = Size(380, 124);

  bool active = false;
  Size? _saved;
  bool _wasMaximized = false;

  static Future<void> init() async {
    if (!supported) return;
    try {
      await windowManager.ensureInitialized();
    } catch (e, st) {
      CrashLog.error(e, st, where: 'windowManager.init');
    }
  }

  static Future<void> onClose(Future<void> Function() action) async {
    if (!supported) return;
    try {
      windowManager.addListener(_CloseGuard(action));
      await windowManager.setPreventClose(true);
    } catch (e, st) {
      CrashLog.error(e, st, where: 'windowManager.onClose');
    }
  }

  static Future<void> setFullScreen(bool on) async {
    if (supported) await windowManager.setFullScreen(on);
  }

  Future<void> toggle() => active ? leave() : enter();

  Future<void> enter() async {
    if (!supported || active) return;
    try {
      _saved = await windowManager.getSize();
      _wasMaximized = await windowManager.isMaximized();
      if (_wasMaximized) {
        await windowManager.unmaximize();
        _saved = null; // размер развёрнутого окна для обычного не годится
      }
      await windowManager.setMinimumSize(const Size(300, 100));
      await windowManager.setSize(miniSize);
      await windowManager.setAlwaysOnTop(true);
      active = true;
      notifyListeners();
    } catch (e, st) {
      CrashLog.error(e, st, where: 'mini enter');
    }
  }

  Future<void> leave() async {
    if (!supported || !active) return;
    try {
      await windowManager.setAlwaysOnTop(false);
      await windowManager.setMinimumSize(const Size(360, 480));
      await windowManager.setSize(_saved ?? const Size(1000, 680));
      if (_wasMaximized) await windowManager.maximize();
    } catch (e, st) {
      CrashLog.error(e, st, where: 'mini leave');
    }
    active = false;
    notifyListeners();
  }
}
