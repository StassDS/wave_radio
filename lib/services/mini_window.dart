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
      await WindowManager.instance.ensureInitialized();
    } catch (e, st) {
      CrashLog.error(e, st, where: 'WindowManager.instance.init');
    }
  }

  Future<void> toggle() => active ? leave() : enter();

  Future<void> enter() async {
    if (!supported || active) return;
    try {
      _saved = await WindowManager.instance.getSize();
      if (await WindowManager.instance.isMaximized()) await WindowManager.instance.unmaximize();
      await WindowManager.instance.setMinimumSize(const Size(300, 100));
      await WindowManager.instance.setSize(miniSize);
      await WindowManager.instance.setAlwaysOnTop(true);
      active = true;
      notifyListeners();
    } catch (e, st) {
      CrashLog.error(e, st, where: 'mini enter');
    }
  }

  Future<void> leave() async {
    if (!supported || !active) return;
    try {
      await WindowManager.instance.setAlwaysOnTop(false);
      await WindowManager.instance.setMinimumSize(const Size(360, 480));
      await WindowManager.instance.setSize(_saved ?? const Size(1000, 680));
    } catch (e, st) {
      CrashLog.error(e, st, where: 'mini leave');
    }
    active = false;
    notifyListeners();
  }
}
