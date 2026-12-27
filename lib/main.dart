import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio/orphans.dart';
import 'services/app_settings.dart';
import 'services/audio_focus.dart';
import 'services/audio_handler.dart';
import 'services/cover_service.dart';
import 'services/device_kind.dart';
import 'services/crash_log.dart';
import 'services/favorites_store.dart';
import 'services/player_service.dart';
import 'services/radio_browser_api.dart';
import 'services/recordings_store.dart';
import 'services/discord_presence.dart';
import 'services/mini_window.dart';
import 'visualizer/visualizer_manager.dart';
import 'services/rollback_store.dart';
import 'services/sync/device_manager.dart';
import 'services/sync/devices.dart';
import 'services/window_chrome.dart';
import 'theme/theme_manager.dart';
import 'ui/app.dart';

Future<void> main() async {
  // Любая необработанная ошибка (в том числе из асинхронных колбэков плеера)
  // попадает в журнал и не роняет программу.
  await runZonedGuarded<Future<void>>(
    () async {
      try {
        await _bootstrap();
      } catch (e, st) {
        // например, в Linux нет libmpv: лучше объяснить, чем показать пустое окно
        CrashLog.error(e, st, where: 'запуск');
        runApp(_StartupError(error: '$e'));
      }
    },
    (e, s) => CrashLog.error(e, s, where: 'zone'),
  );
}

class _StartupError extends StatelessWidget {
  const _StartupError({required this.error});

  final String error;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: SelectableText(
                'Не удалось запустить «Волну».\n\n'
                '${error.contains('libmpv') && Platform.isLinux ? 'Не загрузилась библиотека звука libmpv. '
                    'Установите пакет mpv и запустите программу снова.\n\n' : ''}'
                '$error',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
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
  MpvOrphans.closeOld();
  await MiniWindow.init();

  final prefs = await SharedPreferences.getInstance();
  final settings = AppSettings(prefs);
  final themeManager = ThemeManager(prefs);
  await themeManager.init();
  await DeviceKind.init(prefs);
  if (DeviceKind.isTv) {
    // рамка выбранной кнопки видна сразу, а не после первого нажатия
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
  }
  final favorites = FavoritesStore(prefs)..load();
  final recordings = RecordingsStore();
  await recordings.load();
  final miniWindow = MiniWindow();
  final visualizers = VisualizerManager();
  await visualizers.load();
  final rollback = RollbackStore(settings);
  await rollback.load();
  final player = PlayerService(settings, CoverService(), recordings, rollback);

  await AudioFocus(player).init();
  await MiniWindow.onClose(player.shutdown);

  final discord = DiscordPresence(settings, player);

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
        builder: () => WaveAudioHandler(player, favorites),
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'io.github.stassds.wave_radio.playback',
          androidNotificationChannelName: 'Воспроизведение',
          androidNotificationIcon: 'drawable/ic_stat_wave',
          // уведомление остаётся на паузе, чтобы им можно было управлять
          androidNotificationOngoing: false,
          androidStopForegroundOnPause: false,
        ),
      );
    } catch (e, st) {
      debugPrint('AudioService не запущен: $e');
      CrashLog.error(e, st, where: 'AudioService.init');
    }
  }

  // Цвет заголовка окна (Linux) и системных панелей (Android) следует за темой.
  void syncChrome() => WindowChrome.apply(
        themeManager.current,
        enabled: settings.syncWindowChrome,
      );
  themeManager.addListener(syncChrome);
  settings.addListener(syncChrome);

  // Адаптивная тема берёт цвета с того же, что показано в плеере:
  // с обложки трека, а без неё — с логотипа станции.
  void followCover() => themeManager.followCover(
        cover: player.coverUrl,
        logo: player.current?.favicon,
        station: player.current?.id,
      );
  player.addListener(followCover);
  followCover();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppSettings>.value(value: settings),
        ChangeNotifierProvider<ThemeManager>.value(value: themeManager),
        ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
        ChangeNotifierProvider<RecordingsStore>.value(value: recordings),
        ChangeNotifierProvider<RollbackStore>.value(value: rollback),
        ChangeNotifierProvider<MiniWindow>.value(value: miniWindow),
        Provider<DiscordPresence>.value(value: discord),
        ChangeNotifierProvider<VisualizerManager>.value(value: visualizers),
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
