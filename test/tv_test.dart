import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wave_radio/models/station.dart';
import 'package:wave_radio/services/app_settings.dart';
import 'package:wave_radio/services/device_kind.dart';
import 'package:wave_radio/services/discord_presence.dart';
import 'package:wave_radio/services/favorites_store.dart';
import 'package:wave_radio/services/mini_window.dart';
import 'package:wave_radio/services/player_service.dart';
import 'package:wave_radio/services/radio_browser_api.dart';
import 'package:wave_radio/services/recordings_store.dart';
import 'package:wave_radio/services/rollback_store.dart';
import 'package:wave_radio/services/sync/device_manager.dart';
import 'package:wave_radio/services/sync/devices.dart';
import 'package:wave_radio/theme/theme_manager.dart';
import 'package:wave_radio/ui/app.dart';
import 'package:wave_radio/visualizer/visualizer_manager.dart';
import 'package:wave_radio/widgets/now_playing_panel.dart';
import 'package:wave_radio/widgets/station_views.dart';
import 'package:wave_radio/widgets/tv.dart';

import 'support/harness.dart';

/// Телевизор: всё делается пультом, без касаний.
void main() {
  tearDown(() => DeviceKind.isTv = false);

  testWidgets('приложением можно пользоваться с пульта', (tester) async {
    DeviceKind.isTv = true;
    late Rig rig;
    late SharedPreferences prefs;
    late ThemeManager themes;
    late VisualizerManager vis;
    await tester.runAsync(() async {
      rig = await Rig.create(prefs: {'check_updates': false});
      prefs = await SharedPreferences.getInstance();
      themes = ThemeManager(prefs);
      vis = VisualizerManager();
      await vis.load();
    });
    final favorites = FavoritesStore(prefs);
    for (var i = 11; i >= 0; i--) {
      // новые встают в начало списка
      favorites.add(Station(id: 's$i', name: 'Станция $i', url: 'http://x/$i'));
    }
    final registry = DeviceRegistry(prefs);
    expect(platformName(), 'tv');
    expect(registry.myName, isNot(contains('Телефон')));
    final player = rig.player;
    final devices = DeviceManager(
      registry: registry, settings: rig.settings, favorites: favorites,
      themes: themes, recordings: rig.recordings, player: player,
    );

    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = const Size(1920, 1080);
    addTearDown(tester.view.reset);
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppSettings>.value(value: rig.settings),
        ChangeNotifierProvider<ThemeManager>.value(value: themes),
        ChangeNotifierProvider<FavoritesStore>.value(value: favorites),
        ChangeNotifierProvider<RecordingsStore>.value(value: rig.recordings),
        ChangeNotifierProvider<RollbackStore>.value(value: rig.rollback),
        ChangeNotifierProvider<MiniWindow>.value(value: MiniWindow()),
        Provider<DiscordPresence>.value(value: DiscordPresence(rig.settings, player)),
        ChangeNotifierProvider<VisualizerManager>.value(value: vis),
        ChangeNotifierProvider<PlayerService>.value(value: player),
        ChangeNotifierProvider<DeviceManager>.value(value: devices),
        Provider<RadioBrowserApi>.value(value: RadioBrowserApi()),
      ],
      child: const WaveRadioApp(),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    Future<void> press(LogicalKeyboardKey k, [int times = 1]) async {
      for (var i = 0; i < times; i++) {
        await tester.sendKeyEvent(k);
        await settle();
      }
    }

    String focusedCard() {
      final c = FocusManager.instance.primaryFocus!.context!;
      return c.findAncestorWidgetOfExactType<StationTile>()?.station.name ??
          c.findAncestorWidgetOfExactType<StationCard>()?.station.name ??
          '';
    }

    Finder title(String t) =>
        find.descendant(of: find.byType(AppBar), matching: find.text(t));

    await settle();
    expect(focusedCard(), 'Станция 0', reason: 'сразу выбрана первая станция');

    await press(LogicalKeyboardKey.arrowDown, 9);
    expect(tester.takeException(), isNull, reason: 'всё помещается');
    expect(focusedCard(), 'Станция 9', reason: 'вниз — по одной станции');
    expect(find.text('Станция 9').hitTestable(), findsOneWidget, reason: 'список прокрутился');

    // удержание «OK» — меню станции, и оно не нажимается само
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    for (var i = 0; i < 8; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    await settle();
    expect(find.text('Убрать из избранного'), findsOneWidget);
    expect(favorites.items.length, 12);
    await press(LogicalKeyboardKey.select);
    expect(favorites.items.length, 11, reason: 'первый пункт меню выбран сразу');

    // влево — меню на открытом разделе; дальше проходим все разделы
    await press(LogicalKeyboardKey.arrowUp);
    await press(LogicalKeyboardKey.arrowLeft);
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'rail Избранное');
    for (final (label, name) in [
      ('Каталог', 'Каталог'),
      ('Записи', 'Записи'),
      ('Откат', 'Откат'),
      ('Устройства', 'Устройства'),
      ('Темы', 'Темы'),
      ('Настройки', 'Настройки'),
    ]) {
      for (var i = 0; i < 9; i++) {
        if (FocusManager.instance.primaryFocus!.debugLabel == 'rail $label') break;
        await press(LogicalKeyboardKey.arrowDown);
      }
      await press(LogicalKeyboardKey.select);
      expect(title(name), findsOneWidget);
      // внутри раздела пульт не застревает; в пустом выбор остаётся в меню
      if (FocusManager.instance.primaryFocus!.debugLabel == 'rail $label') continue;
      await press(LogicalKeyboardKey.arrowDown, 3);
      for (var i = 0; i < 8; i++) {
        if ((FocusManager.instance.primaryFocus!.debugLabel ?? '').startsWith('rail')) break;
        await press(LogicalKeyboardKey.arrowLeft);
      }
      expect(FocusManager.instance.primaryFocus!.debugLabel, 'rail $label',
          reason: 'из раздела «$name» можно вернуться в меню');
    }

    await press(LogicalKeyboardKey.arrowDown, 2);
    expect(FocusManager.instance.primaryFocus!.debugLabel, 'rail Настройки',
        reason: 'с последнего пункта меню вниз не уйти');

    // бегунки: «вверх» и «вниз» всегда выводят из них и ничего не меняют
    bool onSlider() =>
        FocusManager.instance.primaryFocus!.context!.findAncestorWidgetOfExactType<Slider>() != null;
    Future<void> toSlider() async {
      for (var i = 0; i < 10 && !onSlider(); i++) {
        await press(LogicalKeyboardKey.arrowDown);
      }
      expect(onSlider(), isTrue, reason: 'до громкости можно дойти пультом');
    }

    player
      ..current = favorites.items.first
      ..volume = 50
      ..playing = true;
    unawaited(player.setVolume(50));
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    player.notifyListeners();
    await settle();
    bool inPanel() =>
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<NowPlayingPanel>() !=
        null;
    for (var i = 0; i < 6 && !inPanel(); i++) {
      await press(LogicalKeyboardKey.arrowRight);
    }
    expect(inPanel(), isTrue);
    await toSlider();
    await press(LogicalKeyboardKey.arrowUp);
    expect(onSlider(), isFalse, reason: 'вверх выводит из громкости');
    expect(rig.settings.volume, 50);
    await press(LogicalKeyboardKey.arrowDown);
    expect(onSlider(), isTrue, reason: 'и вниз возвращает на неё');
    await press(LogicalKeyboardKey.arrowRight);
    final louder = rig.settings.volume;
    expect(louder, greaterThan(50), reason: 'вправо — громче');
    await press(LogicalKeyboardKey.arrowDown);
    expect(rig.settings.volume, louder, reason: 'вниз громкость не меняет');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 60));
  }, skip: findLibmpv() == null);

  testWidgets('из поля ввода можно выйти стрелкой', (tester) async {
    DeviceKind.isTv = true;
    final field = FocusNode(), button = FocusNode();
    await tester.pumpWidget(MaterialApp(
      builder: (_, child) => TvScope(child: child!),
      home: Material(
        child: Column(children: [
          TextField(focusNode: field, autofocus: true),
          TextButton(focusNode: button, onPressed: () {}, child: const Text('Дальше')),
        ]),
      ),
    ));
    await tester.pump();
    expect(field.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(button.hasFocus, isTrue);
  });
}
