import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:wave_radio/audio/spectrum.dart';
import 'package:wave_radio/services/app_settings.dart';
import 'package:wave_radio/visualizer/scenes/scene.dart';
import 'package:wave_radio/visualizer/scenes/scene_renderer.dart';

/// Папка для просмотра кадров глазами; без неё кадры не сохраняются.
final _shots = Platform.environment['SCENE_SHOTS'];

SoundFrame _loud(double beat) => SoundFrame(
      bands: Float32List.fromList([
        for (var i = 0; i < SpectrumAnalyzer.bandCount; i++)
          i.isEven ? 0.95 - i * 0.02 : 0.35,
      ]),
      level: 0.8,
      bass: 0.8,
      mid: 0.6,
      treble: 0.5,
      beat: beat,
    );

Future<double> _light(SceneRenderer r, String name) async {
  final img = r.image!;
  final data = await img.toByteData();
  if (_shots != null) {
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$_shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  }
  final b = data!.buffer.asUint8List();
  var sum = 0;
  for (var i = 0; i < b.length; i += 4) {
    sum += b[i] + b[i + 1] + b[i + 2];
  }
  return sum / (b.length / 4 * 3);
}

void main() {
  final (w, h) = _shots == null ? (96, 54) : (640, 360);

  for (final scene in VisualScene.all) {
    testWidgets('сцена «${scene.name}» рисуется и слышит звук', (tester) async {
      await tester.runAsync(() async {
        Future<double> play(String name, SoundFrame Function(int) sound) async {
          final r = await SceneRenderer.load(scene);
          for (var i = 0; i < 100; i++) {
            r.advance(sound(i), 1 / 20);
            if (scene.feedback || i == 99) r.render(sound(i), scene.colors, w, h);
          }
          final v = await _light(r, '${scene.id}_$name');
          r.dispose();
          return v;
        }

        final quiet = await play('quiet', (_) => SoundFrame.silent);
        final loud = await play('loud', (i) => _loud(i % 10 == 9 ? 0.8 : 0));
        expect(quiet, greaterThan(0.5), reason: 'в тишине не чёрный экран');
        expect(loud, greaterThan(quiet * 1.2), reason: 'громко — ярче');
        expect(loud, lessThan(190), reason: 'не засвечено');
      });
    });
  }

  test('размер кадра подстраивается под видеокарту', () {
    final b = SceneBudget(quality: SceneQuality.auto, mobile: true);
    final start = b.pixels;
    for (var i = 0; i < 300; i++) {
      b.frame(1 / 30);
    }
    expect(b.pixels, lessThan(start * 0.5));
    final low = b.pixels;
    for (var i = 0; i < 3000; i++) {
      b.frame(1 / 60);
    }
    expect(b.pixels, greaterThanOrEqualTo(low));
    expect(b.pixels, lessThan(start), reason: 'не возвращается туда, где тормозило');

    final fast = SceneBudget(quality: SceneQuality.auto, mobile: true);
    for (var i = 0; i < 3000; i++) {
      fast.frame(1 / 60);
    }
    expect(fast.pixels, 1.0e6);
    final (w, h) = fast.fit(1080, 2400);
    expect(w * h, closeTo(1.0e6, 5000));
    expect(w / h, closeTo(1080 / 2400, 0.01));
    expect(fast.fit(300, 200), (300, 200), reason: 'крупнее экрана не рисуем');
  });
}
