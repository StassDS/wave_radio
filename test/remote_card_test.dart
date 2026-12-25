import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wave_radio/services/favorites_store.dart';
import 'package:wave_radio/services/sync/device_manager.dart';
import 'package:wave_radio/services/sync/devices.dart';
import 'package:wave_radio/theme/theme_manager.dart';
import 'package:wave_radio/widgets/remote_now_playing.dart';

import 'support/harness.dart';

/// Карточка «играет на другом устройстве»: появление, пульт и перенос сюда.
/// Второе устройство изображает местный WebSocket-сервер.
void main() {
  testWidgets('карточка другого устройства', (tester) async {
    late Rig rig;
    late HttpServer server;
    late DeviceManager devices;
    late ThemeManager themes;
    final got = <Map<String, dynamic>>[];
    final link = RemoteLink('d');

    await tester.runAsync(() async {
      rig = await Rig.create();
      final prefs = await SharedPreferences.getInstance();
      themes = ThemeManager(prefs);
      devices = DeviceManager(
        registry: DeviceRegistry(prefs)
          ..upsert(PairedDevice(
              id: 'd', name: 'Телефон с очень длинным именем', platform: 'android', secret: 's')),
        settings: rig.settings,
        favorites: FavoritesStore(prefs),
        themes: themes,
        recordings: rig.recordings,
        player: rig.player,
      );
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        final ws = await WebSocketTransformer.upgrade(r);
        ws.listen((m) => got.add(jsonDecode(m as String) as Map<String, dynamic>));
      });
      link.ws = await WebSocket.connect('ws://127.0.0.1:${server.port}');
    });
    devices.links['d'] = link;

    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(360, 740);
    addTearDown(tester.view.reset);

    Future<void> status(Map<String, dynamic> s) async {
      link.status = s;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      devices.notifyListeners();
      await tester.pump();
    }

    final station = rig.station('/live');
    Map<String, dynamic> st(bool playing) => {
          'station': station.toJson(),
          'playing': playing,
          'title': 'Исполнитель с длинным именем - Очень длинное название трека',
          'volume': 40,
        };

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<DeviceManager>.value(value: devices),
        ChangeNotifierProvider<ThemeManager>.value(value: themes),
      ],
      child: MaterialApp(
        theme: themes.current.toThemeData(),
        home: const Scaffold(body: Column(children: [RemoteNowPlaying()])),
      ),
    ));
    expect(find.byType(Card), findsNothing);
    await status(st(false)); // станция выбрана, но не играет
    expect(find.byType(Card), findsNothing);

    await status(st(true));
    expect(find.text(station.name), findsOneWidget);
    expect(tester.widget<Slider>(find.byType(Slider)).value, 40);

    // пауза отсюда: карточка остаётся, чтобы можно было продолжить
    await tester.runAsync(() => tester.tap(find.byIcon(Icons.pause_rounded)));
    await status(st(false));
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    await tester.runAsync(() => tester.tap(find.byIcon(Icons.play_arrow_rounded)));
    await status(st(true));

    // запись с того устройства перенести нельзя, управлять можно
    await status({'local': 'Запись', 'playing': true, 'volume': 40});
    expect(find.text('Играть здесь'), findsNothing);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

    await status(st(true));
    await tester.runAsync(() async {
      await tester.tap(find.text('Играть здесь'));
      expect(await eventually(() => rig.player.current?.id == station.id), isTrue);
      expect(await eventually(() => got.length == 3), isTrue);
    });
    expect(got.map((e) => e['cmd']), ['toggle', 'toggle', 'stop']);

    await status({'station': null, 'playing': false});
    expect(find.byType(Card), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await rig.close();
      await link.ws!.close();
      await server.close(force: true);
    });
    await tester.pump(const Duration(seconds: 60));
  }, skip: findLibmpv() == null);
}
