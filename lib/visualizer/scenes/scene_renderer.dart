import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../audio/spectrum.dart';
import '../../services/app_settings.dart';
import 'scene.dart';

/// Рисует сцену шейдером в картинку. Размер картинки меньше экрана, если
/// видеокарта не успевает (см. [SceneBudget]).
class SceneRenderer {
  SceneRenderer._(this.scene, this._shader);

  static final Map<String, ui.FragmentProgram> _programs = {};

  static Future<SceneRenderer> load(VisualScene scene) async {
    final p = _programs[scene.id] ??= await ui.FragmentProgram.fromAsset(scene.asset);
    return SceneRenderer._(scene, p.fragmentShader());
  }

  static const _bandPixels = 96;

  final VisualScene scene;
  final ui.FragmentShader _shader;
  final Paint _paint = Paint();

  ui.Image? image;
  double _time = 0;
  double _travel = 0;
  double _spin = 0;
  double _spinSpeed = 0;
  double _lastBeat = 0;
  double _side = 1;

  /// Сколько секунд сцена на экране.
  double get age => _time;

  void advance(SoundFrame s, double dt) {
    _time += dt;
    _travel += dt * (0.3 + 1.5 * s.level + 1.1 * s.bass + 1.3 * s.beat);
    // каждый удар подталкивает вращение, направление меняется
    if (s.beat > _lastBeat + 0.3) {
      _spinSpeed += _side * 1.6;
      _side = -_side;
    }
    _lastBeat = s.beat;
    _spinSpeed *= math.exp(-dt * 2.2);
    _spin += dt * (_spinSpeed + 0.12 * s.mid);
  }

  void render(SoundFrame s, List<Color> colors, int width, int height) {
    final bands = _bandImage(s);
    var i = 0;
    void f(double v) => _shader.setFloat(i++, v);
    f(width.toDouble());
    f(height.toDouble());
    f(_time);
    f(_travel);
    f(_spin);
    f(s.bass);
    f(s.mid);
    f(s.treble);
    f(s.beat);
    f(s.level);
    for (final c in colors.take(3)) {
      f(c.r);
      f(c.g);
      f(c.b);
    }
    _shader.setImageSampler(0, bands, filterQuality: FilterQuality.low);
    ui.Image? black;
    if (scene.feedback) {
      _shader.setImageSampler(1, image ?? (black = _picture(4, 4, (_) {})),
          filterQuality: FilterQuality.low);
    }
    final next = _picture(width, height, (c) {
      c.drawRect(
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        _paint..shader = _shader,
      );
    });
    image?.dispose();
    image = next;
    bands.dispose();
    black?.dispose();
  }

  /// Спектр полоской пикселей: шейдер берёт из неё громкость любой частоты.
  static ui.Image _bandImage(SoundFrame s) => _picture(_bandPixels, 1, (c) {
        final p = Paint()..isAntiAlias = false;
        for (var x = 0; x < _bandPixels; x++) {
          final v = (s.at(x / (_bandPixels - 1)).clamp(0.0, 1.0) * 255).round();
          p.color = Color.fromARGB(255, v, v, v);
          c.drawRect(Rect.fromLTWH(x.toDouble(), 0, 1, 1), p);
        }
      });

  static ui.Image _picture(int w, int h, void Function(Canvas) draw) {
    final rec = ui.PictureRecorder();
    draw(Canvas(rec));
    final pic = rec.endRecording();
    final img = pic.toImageSync(w, h);
    pic.dispose();
    return img;
  }

  void dispose() {
    image?.dispose();
    image = null;
    _shader.dispose();
  }
}

/// Подбирает размер кадра. В режиме «авто» уменьшает его, когда кадры
/// опаздывают, и понемногу возвращает, пока запас есть.
class SceneBudget {
  SceneBudget({required this.quality, required bool mobile})
      : _max = mobile ? 1.0e6 : 2.1e6,
        pixels = switch (quality) {
          SceneQuality.low => 0.25e6,
          SceneQuality.high => 4.0e6,
          SceneQuality.auto => mobile ? 0.45e6 : 0.9e6,
        };

  static const _min = 0.12e6;

  final SceneQuality quality;
  double _max;
  double pixels;

  double _sum = 0;
  int _frames = 0;
  int _good = 0;

  /// [dt] — время между кадрами в секундах.
  void frame(double dt) {
    if (quality != SceneQuality.auto || dt <= 0) return;
    _sum += dt;
    _frames++;
    if (_sum < 0.8) return;
    final average = _sum / _frames;
    _sum = 0;
    _frames = 0;
    if (average > 1 / 50) {
      // этот размер уже не по силам: выше него больше не поднимаемся
      _max = math.max(_min, pixels * 0.85);
      pixels = math.max(_min, pixels * 0.7);
      _good = 0;
    } else if (++_good >= 4 && pixels < _max) {
      pixels = math.min(_max, pixels * 1.2);
      _good = 0;
    }
  }

  /// Размер кадра для экрана [w]×[h] физических пикселей.
  (int, int) fit(double w, double h) {
    final k = math.min(1.0, math.sqrt(pixels / math.max(1, w * h)));
    return (math.max(1, (w * k).round()), math.max(1, (h * k).round()));
  }
}
