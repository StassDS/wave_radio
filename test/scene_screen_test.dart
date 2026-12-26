import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wave_radio/models/station.dart';
import 'package:wave_radio/services/app_settings.dart';
import 'package:wave_radio/services/favorites_store.dart';
import 'package:wave_radio/services/player_service.dart';
import 'package:wave_radio/theme/theme_manager.dart';
import 'package:wave_radio/ui/scene_screen.dart';
import 'package:wave_radio/visualizer/scenes/scene.dart';

import 'support/harness.dart';

/// Полноэкранный визуализатор: плеер поверх, управление кнопками, выход.
void main() {
  testWidgets('плеер прячется, сцены листаются, Esc закрывает', (tester) async {
    // кадры здесь считает процессор: окно поменьше и низкая чёткость
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(640, 360);
    addTearDown(tester.view.reset);
    // настоящего окна в тестах нет
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'), (c) async {
      if (c.method == 'setFullScreen') calls.add('${(c.arguments as Map)['isFullScreen']}');
      return null;
    });
    late Rig rig;
    late SharedPreferences prefs;
    await tester.runAsync(() async {
      rig = await Rig.create(prefs: {'scene_quality': 'low'});
      prefs = await SharedPreferences.getInstance();
    });
    rig.player.current =
        const Station(id: 's', name: 'Моя станция', url: 'http://x/y', tags: []);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AppSettings>.value(value: rig.settings),
        ChangeNotifierProvider<ThemeManager>.value(value: ThemeManager(prefs)),
        ChangeNotifierProvider<FavoritesStore>.value(value: FavoritesStore(prefs)),
        ChangeNotifierProvider<PlayerService>.value(value: rig.player),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => SceneScreen.open(c),
            child: const Text('открыть'),
          ),
        ),
      ),
    ));

    Future<void> run(int ms) async {
      for (var i = 0; i < ms; i += 100) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    double shown() =>
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first).opacity;

    await tester.tap(find.text('открыть'));
    await run(600);
    expect(find.byType(SceneScreen), findsOneWidget);
    expect(SceneScreen.visible.value, isTrue);
    expect(find.text('Моя станция'), findsOneWidget);
    expect(rig.settings.soundAnalysis, isTrue);
    expect(shown(), 1);

    await run(4500);
    expect(shown(), 0, reason: 'плеер спрятался сам');

    final first = rig.settings.sceneId;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await run(200);
    expect(rig.settings.sceneId, VisualScene.byId(first).step(1).id);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await run(200);
    expect(rig.settings.sceneId, first);
    expect(shown(), 0, reason: 'листание плеер не вызывает');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await run(400);
    expect(shown(), 1, reason: 'ОК на пульте вызывает плеер');
    await tester.tapAt(const Offset(320, 180));
    await run(400);
    expect(shown(), 0, reason: 'нажатие мимо кнопок прячет плеер');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await run(800);
    expect(find.byType(SceneScreen), findsNothing);
    expect(SceneScreen.visible.value, isFalse);
    if (!Platform.isAndroid) expect(calls, ['true', 'false']);

    await tester.pumpWidget(const SizedBox());
    await run(500);
    // разбор звука закрывается через две минуты простоя, других таймеров нет
    await tester.pump(const Duration(seconds: 130));
  }, skip: findLibmpv() == null);

  test('сцены листаются по кругу', () {
    expect(VisualScene.all.last.step(1), VisualScene.all.first);
    expect(VisualScene.all.first.step(-1), VisualScene.all.last);
    expect(VisualScene.byId('нет такой'), VisualScene.all.first);
  });
}
