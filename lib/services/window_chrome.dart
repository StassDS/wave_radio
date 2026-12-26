import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/radio_theme.dart';

/// Окрашивает «рамку» приложения под тему:
///  * Linux/GNOME — заголовок окна (через канал в linux/runner, см. scripts/patch_platforms.py);
///  * Android — строка состояния и панель навигации.
class WindowChrome {
  static const _channel = MethodChannel('wave_radio/window');

  /// Открыт визуализатор на весь экран: системные панели Android скрыты.
  static bool _immersive = false;

  static Future<void> setImmersive(bool on) {
    _immersive = on;
    return _applyMode();
  }

  static Future<void> _applyMode() => SystemChrome.setEnabledSystemUIMode(
      _immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);

  static Future<void> apply(WaveTheme t, {required bool enabled}) async {
    if (Platform.isAndroid) {
      _applyAndroid(t);
    } else if (Platform.isLinux) {
      await _applyLinux(t, enabled);
    }
  }

  static Color _barColor(WaveTheme t) {
    final c = t.hasGradient ? t.gradient.first : t.background;
    return c.withValues(alpha: 1);
  }

  static void _applyAndroid(WaveTheme t) {
    final bg = _barColor(t);
    final darkBg = ThemeData.estimateBrightnessForColor(bg) == Brightness.dark;
    final icons = darkBg ? Brightness.light : Brightness.dark;
    _applyMode();
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: icons,
        statusBarBrightness: darkBg ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: t.solidSurface.withValues(alpha: 1),
        systemNavigationBarIconBrightness: icons,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
    );
  }

  static Future<void> _applyLinux(WaveTheme t, bool enabled) async {
    final args = enabled
        ? <String, String>{
            'background': _hex(_barColor(t)),
            'foreground': _hex(t.text),
          }
        : null;

    // Канал регистрируется нативной частью чуть позже старта Dart — повторяем.
    for (var attempt = 0; attempt < 6; attempt++) {
      try {
        if (args != null) {
          await _channel.invokeMethod<void>('setColors', args);
        } else {
          await _channel.invokeMethod<void>('reset');
        }
        return;
      } on MissingPluginException {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      } on PlatformException catch (e) {
        debugPrint('WindowChrome: ${e.message}');
        return;
      }
    }
  }

  static String _hex(Color c) {
    String ch(double v) =>
        (v * 255).round().clamp(0, 255).toInt().toRadixString(16).padLeft(2, '0');
    return '#${ch(c.r)}${ch(c.g)}${ch(c.b)}';
  }
}
