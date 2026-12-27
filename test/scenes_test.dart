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

  for (final (scene, lite) in [
    for (final s in VisualScene.all) ...[(s, false), (s, true)],
  ]) {
    testWidgets('сцена «${scene.name}»${lite ? ' облегчённо' : ''} рисуется и слышит звук', (tester) async {
      await tester.runAsync(() async {
        Future<double> play(String name, SoundFrame Function(int) sound) async {
          final r = await SceneRenderer.load(scene);
          for (var i = 0; i < 100; i++) {
            r.advance(sound(i), 1 / 20);
            if (scene.feedback || i == 99) r.render(scene.colors, w, h, lite: lite);
          }
          final v = await _light(r, '${scene.id}_$name${lite ? '_lite' : ''}');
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

  // «Тоннель» и «Рой» — полёт камеры: удары не должны его дёргать
  for (final scene in VisualScene.all.where((s) => s.smooth)) {
    test('«${scene.name}» летит без рывков', () async {
      final r = await SceneRenderer.load(scene);
      const dt = 1 / 60;
      var travel = 0.0, spin = 0.0, speed = 0.0, turn = 0.0;
      var jolt = 0.0, twist = 0.0, slow = 99.0, fast = 0.0;
      for (var i = 0; i < 900; i++) {
        // удар два раза в секунду, между ударами тише
        final beat = i % 30 < 12 ? 1 - (i % 30) / 12 : 0.0;
        r.advance(_loud(beat), dt);
        final v = (r.travel - travel) / dt, w = (r.spin - spin) / dt;
        if (i > 300) {
          jolt = jolt > (v - speed).abs() ? jolt : (v - speed).abs();
          twist = twist > (w - turn).abs() ? twist : (w - turn).abs();
          slow = slow < v ? slow : v;
          fast = fast > v ? fast : v;
        }
        (travel, spin, speed, turn) = (r.travel, r.spin, v, w);
      }
      // раньше удар менял скорость полёта на 1,3 и поворота на 1,6 за один кадр
      expect(jolt, lessThan(0.02));
      expect(twist, lessThan(0.06));
      expect(fast - slow, greaterThan(0.01), reason: 'ритм всё ещё слышен');
      r.dispose();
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

  test('на слабой видеокарте включается экономный режим', () {
    // время кадра растёт с размером картинки, облегчённая сцена втрое быстрее
    void run(SceneBudget b, double msPerMegapixel, int frames) {
      for (var i = 0; i < frames; i++) {
        final ms = b.pixels / 1e6 * msPerMegapixel / (b.saving ? 6 : 1);
        b.frame((ms < 16.7 ? 16.7 : ms) / 1000);
      }
    }

    final weak = SceneBudget(quality: SceneQuality.auto, mobile: true);
    run(weak, 600, 3000);
    expect(weak.saving, isTrue);
    expect(weak.pixels, greaterThan(0.08e6));

    final box = SceneBudget(quality: SceneQuality.auto, mobile: true, tv: true);
    expect(box.saving, isTrue, reason: 'на ТВ начинаем осторожно');
    run(box, 1500, 3000);
    expect(box.saving, isTrue);

    final strong = SceneBudget(quality: SceneQuality.auto, mobile: true, tv: true);
    run(strong, 5, 6000);
    expect(strong.saving, isFalse, reason: 'мощной приставке экономия не нужна');
    expect(strong.pixels, greaterThan(1e6));
  });
}
