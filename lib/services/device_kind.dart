import 'dart:io';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'crash_log.dart';

/// На чём запущена программа. Телевизор отличается от телефона сильнее, чем
/// кажется: нет касаний, всё делается пультом, а экран далеко.
class DeviceKind {
  static const _channel = MethodChannel('wave_radio/device');

  /// Сборка с `--dart-define=WAVE_TV=true` показывает ТВ-режим на компьютере.
  static bool isTv = const bool.fromEnvironment('WAVE_TV');

  static Future<void> init(SharedPreferences prefs) async {
    if (!Platform.isAndroid) return;
    try {
      isTv = await _channel.invokeMethod<bool>('isTv') ?? false;
      await prefs.setBool('is_tv', isTv);
    } catch (e) {
      // программу запустила система без экрана (кнопка на гарнитуре)
      isTv = prefs.getBool('is_tv') ?? false;
      CrashLog.write('device kind: $e');
    }
  }
}
