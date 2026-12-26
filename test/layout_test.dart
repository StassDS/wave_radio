import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:wave_radio/models/recording.dart';
import 'package:wave_radio/models/station.dart';
import 'package:wave_radio/models/track_entry.dart';
import 'package:wave_radio/services/app_settings.dart';
import 'package:wave_radio/services/discord_presence.dart';
import 'package:wave_radio/services/favorites_store.dart';
import 'package:wave_radio/services/mini_window.dart';
import 'package:wave_radio/services/player_service.dart';
import 'package:wave_radio/services/radio_browser_api.dart';
import 'package:wave_radio/services/recordings_store.dart';
import 'package:wave_radio/services/rollback_store.dart';
import 'package:wave_radio/services/sync/device_manager.dart';
import 'package:wave_radio/services/sync/devices.dart';
import 'package:wave_radio/theme/radio_theme.dart';
import 'package:wave_radio/theme/theme_manager.dart';
import 'package:wave_radio/ui/catalog_page.dart';
import 'package:wave_radio/ui/devices_page.dart';
import 'package:wave_radio/ui/library_page.dart';
import 'package:wave_radio/ui/recordings_page.dart';
import 'package:wave_radio/ui/rollback_page.dart';
import 'package:wave_radio/ui/scene_screen.dart';
import 'package:wave_radio/ui/settings_page.dart';
import 'package:wave_radio/ui/theme_editor_page.dart';
import 'package:wave_radio/ui/themes_page.dart';
import 'package:wave_radio/ui/visualizers_page.dart';
import 'package:wave_radio/visualizer/visualizer_manager.dart';
import 'package:wave_radio/widgets/mini_player.dart';
import 'package:wave_radio/widgets/mini_window_view.dart';
import 'package:wave_radio/widgets/now_playing_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/harness.dart';

/// Каждый экран открывается на телефоне, в окне и в мини-окне: ничего не должно
/// вылезать за края (Flutter сообщает о переполнении как об ошибке).
void main() {
  final skip = findLibmpv() == null;

  testWidgets('экраны помещаются', (tester) async {
    late Rig rig;
    late SharedPreferences prefs;
    late ThemeManager themes;
    late VisualizerManager vis;
    await tester.runAsync(() async {
      rig = await Rig.create();
      prefs = await SharedPreferences.getInstance();
      themes = ThemeManager(prefs);
      vis = VisualizerManager();
      await vis.load();
    });
    const station = Station(
      id: 's',
      name: 'Очень длинное название радиостанции, которое не помещается в строку',
      url: 'http://x/y',
      country: 'Россия',
      tags: ['rock'],
      codec: 'MP3',
      bitrate: 320,
    );
    final favorites = FavoritesStore(prefs)..add(station);
    final player = rig.player
      ..current = station
      ..playing = true
      ..nowPlaying = 'Исполнитель с длинным именем - Очень длинное название трека (Extended Mix)';
    player.history.add(TrackEntry(title: player.nowPlaying!, station: station.name, time: DateTime(2026)));
    final rec = Recording(
      id: '1', path: 'x.mp3', title: 'Очень длинное название трека для проверки', artist: 'Исполнитель',
      station: station.name, stationUrl: 'http://x', stationId: 's', stationFavicon: '',
      recordedAt: DateTime(2026, 12, 25, 12), durationMs: 200000, sizeBytes: 5000000,
      status: RecStatus.unsplit,
    );
    await tester.runAsync(() async {
      await rig.recordings.add(rec);
      await rig.rollback.add(rec);
    });
    final registry = DeviceRegistry(prefs)
      ..upsert(PairedDevice(id: 'd', name: 'Телефон с длинным именем', platform: 'android', secret: 's'));
    final devices = DeviceManager(
      registry: registry, settings: rig.settings, favorites: favorites,
      themes: themes, recordings: rig.recordings, player: player,
    );

    // у темы с картинками в редакторе больше всего строк
    final themeWithImages = WaveTheme.fromJson('user:t.json', {
      'name': 'T',
      'backgroundImage': {'src': 'очень_длинное_имя_файла_с_картинкой_для_фона_темы.png'},
      'objects': [
        {'src': 'очень_длинное_имя_файла_с_картинкой_для_объекта_темы.gif', 'animation': {'type': 'swing'}},
        {'draw': [{'shape': 'star'}]},
      ],
      'particles': [
        {'src': 'очень_длинное_имя_файла_с_картинкой_для_частиц_темы.png'},
        {'shape': 'snowflake', 'colors': ['primary', 'secondary', 'text', '#80FFFFFF']},
      ],
    });

    const phone = Size(360, 740);
    const window = Size(640, 640);
    final pages = <String, (Widget, List<Size>)>{
      'library': (LibraryPage(onDiscover: () {}), [phone, window]),
      'catalog': (const CatalogPage(), [phone, window]),
      'recordings': (const RecordingsPage(), [phone, window]),
      'rollback': (const RollbackPage(), [phone, window]),
      'visualizers': (const VisualizersPage(), [phone, window]),
      'devices': (const DevicesPage(), [phone, window]),
      'themes': (ThemesPage(onEdit: (_, {replaceId}) {}), [phone, window]),
      'themeEditor': (ThemeEditorPage(source: themeWithImages, onClose: () {}), [phone, window]),
      'settings': (SettingsPage(onOpenThemes: () {}, onOpenDevices: () {}, onOpenVisualizers: () {}), [phone, window]),
      'nowPlaying': (const NowPlayingPanel(), [phone, const Size(360, 640)]),
      'sceneControls': (
        SceneControls(onStep: (_) {}, onStation: (_) {}, onOpenPlayer: () {}),
        [phone, window, const Size(740, 360), const Size(1920, 1080)],
      ),
      'miniPlayer': (const Align(alignment: Alignment.bottomCenter, child: MiniPlayer()), [phone]),
      'miniWindow': (const MiniWindowView(), [const Size(284, 61), const Size(364, 85), const Size(380, 124)]),
    };

    final problems = <String>[];
    final old = FlutterError.onError;
    for (final e in pages.entries) {
      for (final size in e.value.$2) {
        FlutterError.onError = (d) =>
            problems.add('${e.key} ${size.width}x${size.height}: ${d.exceptionAsString().split('\n').first}');
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        await tester.pumpWidget(MultiProvider(
          key: UniqueKey(),
          providers: [
            ChangeNotifierProvider<AppSettings>.value(value: rig.settings),
            ChangeNotifierProvider<ThemeManager>.value(value: themes),
            ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
            ChangeNotifierProvider<RecordingsStore>.value(value: rig.recordings),
            ChangeNotifierProvider<RollbackStore>.value(value: rig.rollback),
            ChangeNotifierProvider<MiniWindow>.value(value: MiniWindow()),
            Provider<DiscordPresence>.value(value: _discord ??= DiscordPresence(rig.settings, player)),
            ChangeNotifierProvider<VisualizerManager>.value(value: vis),
            ChangeNotifierProvider<PlayerService>.value(value: player),
            ChangeNotifierProvider<DeviceManager>.value(value: devices),
            Provider<RadioBrowserApi>.value(value: RadioBrowserApi()),
          ],
          child: MaterialApp(theme: themes.current.toThemeData(), home: Scaffold(body: e.value.$1)),
        ));
        await tester.pump(const Duration(seconds: 2));
        // длинные списки: докручиваем до конца
        final list = find.byType(Scrollable);
        if (e.key != 'miniWindow' && list.evaluate().isNotEmpty) {
          for (var i = 0; i < 14; i++) {
            await tester.drag(list.first, const Offset(0, -500), warnIfMissed: false);
            await tester.pump(const Duration(milliseconds: 100));
          }
        }
      }
    }
    FlutterError.onError = old;
    tester.view.reset();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 60));
    expect(problems.toSet().join('\n'), isEmpty);
  }, skip: skip);
}

DiscordPresence? _discord;
