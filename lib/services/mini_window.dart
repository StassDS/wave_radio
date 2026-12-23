import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

import 'crash_log.dart';

/// Переключение окна в компактный мини-плеер (Linux и Windows):
/// маленькое окно поверх остальных с обложкой, названием и кнопками.
class MiniWindow extends ChangeNotifier {
  static bool get supported => Platform.isLinux || Platform.isWindows;

  static const miniSize = Size(380, 124);

  bool active = false;
  Size? _saved;

  static Future<void> init() async {
    if (!supported) return;
    try {
      await windowManager.ensureInitialized();
    } catch (e, st) {
      CrashLog.error(e, st, where: 'windowManager.init');
    }
  }

  Future<void> toggle() => active ? leave() : enter();

  Future<void> enter() async {
    if (!supported || active) return;
    try {
      _saved = await windowManager.getSize();
      if (await windowManager.isMaximized()) await windowManager.unmaximize();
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
    } catch (e, st) {
      CrashLog.error(e, st, where: 'mini leave');
    }
    active = false;
    notifyListeners();
  }
}
