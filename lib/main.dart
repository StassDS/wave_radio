import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'services/app_settings.dart';
import 'services/audio_handler.dart';
import 'services/cover_service.dart';
import 'services/crash_log.dart';
import 'services/favorites_store.dart';
import 'services/player_service.dart';
import 'services/radio_browser_api.dart';
import 'services/recordings_store.dart';
import 'services/sync/device_manager.dart';
import 'services/sync/devices.dart';
import 'services/window_chrome.dart';
import 'theme/theme_manager.dart';
import 'ui/app.dart';

Future<void> main() async {
  // Любая необработанная ошибка (в том числе из асинхронных колбэков плеера)
  // попадает в журнал и не роняет программу.
  await runZonedGuarded<Future<void>>(
    _bootstrap,
    (e, s) => CrashLog.error(e, s, where: 'zone'),
  );
}

Future<void> _bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CrashLog.init();
  FlutterError.onError = (d) {
    CrashLog.error(d.exception, d.stack, where: d.library ?? 'flutter');
    FlutterError.dumpErrorToConsole(d);
  };
  PlatformDispatcher.instance.onError = (e, s) {
    CrashLog.error(e, s, where: 'platform');
    return true;
  };
  MediaKit.ensureInitialized();

  final prefs = await SharedPreferences.getInstance();
  final settings = AppSettings(prefs);
  final themeManager = ThemeManager(prefs);
  await themeManager.init();
  final favorites = FavoritesStore(prefs)..load();
  final recordings = RecordingsStore();
  await recordings.load();
  final player = PlayerService(settings, CoverService(), recordings);

  // Синхронизация и пульт между устройствами в одной сети.
  final registry = DeviceRegistry(prefs);
  final devices = DeviceManager(
    registry: registry,
    settings: settings,
    favorites: favorites,
    themes: themeManager,
    recordings: recordings,
    player: player,
  );
  unawaited(devices.start());

  // Android: фоновое воспроизведение и уведомление. Linux: MPRIS (виджет
  // GNOME/KDE, медиаклавиши). Windows: системные медиа-элементы.
  if (Platform.isAndroid || Platform.isLinux || Platform.isWindows) {
    try {
      await AudioService.init(
        builder: () => WaveAudioHandler(player),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'com.example.wave_radio.playback',
          androidNotificationChannelName: 'Воспроизведение',
          androidNotificationOngoing: true,
        ),
      );
      if (Platform.isAndroid) {
        Permission.notification.request(); // Android 13+: показ уведомления
      }
    } catch (e) {
      debugPrint('AudioService не запущен: $e');
    }
  }

  // Цвет заголовка окна (Linux) и системных панелей (Android) следует за темой.
  void syncChrome() => WindowChrome.apply(
        themeManager.current,
        enabled: settings.syncWindowChrome,
      );
  themeManager.addListener(syncChrome);
  settings.addListener(syncChrome);

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppSettings>.value(value: settings),
        ChangeNotifierProvider<ThemeManager>.value(value: themeManager),
        ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
        ChangeNotifierProvider<RecordingsStore>.value(value: recordings),
        ChangeNotifierProvider<PlayerService>.value(value: player),
        ChangeNotifierProvider<DeviceRegistry>.value(value: registry),
        ChangeNotifierProvider<DeviceManager>.value(value: devices),
        Provider<RadioBrowserApi>(create: (_) => RadioBrowserApi()),
      ],
      child: const WaveRadioApp(),
    ),
  );

  WidgetsBinding.instance.addPostFrameCallback((_) {
    syncChrome();
    player.resumeIfNeeded();
  });
}
