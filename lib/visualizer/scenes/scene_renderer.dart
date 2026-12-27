import 'dart:math' as math;
import 'dart:typed_data';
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

  /// Облегчённая сцена мелкая, и грани были бы «лесенкой». Поэтому соседние
  /// кадры сдвинуты на полпикселя, а на экран идёт их смесь.
  ui.Image? _previous;
  double _shift = 0;
  double _time = 0;
  double _travel = 0;
  double _spin = 0;
  double _spinSpeed = 0;
  double _lastBeat = 0;
  double _side = 1;

  /// Сколько секунд сцена на экране.
  double get age => _time;

  /// Звук, под который рисуется сцена: у [VisualScene.smooth] он плавнее.
  SoundFrame _calm = SoundFrame.silent;
  double _speed = 0.3;
  double _push = 0;

  /// Скорость полёта — её плавность проверяется тестом.
  double get travel => _travel;
  double get spin => _spin;

  void advance(SoundFrame s, double dt) {
    _time += dt;
    if (scene.smooth) return _advanceSmooth(s, dt);
    _calm = s;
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

  /// Скорость и поворот камеры меняются с разгоном, без рывков на ударах.
  void _advanceSmooth(SoundFrame s, double dt) {
    double k(double rate) => 1 - math.exp(-dt * rate);
    double go(double a, double b, double up, double down) =>
        a + (b - a) * k(b > a ? up : down);
    final c = _calm;
    _calm = SoundFrame(
      bands: Float32List.fromList([
        for (var i = 0; i < s.bands.length; i++) go(c.bands[i], s.bands[i], 9, 3),
      ]),
      level: go(c.level, s.level, 5, 2.5),
      bass: go(c.bass, s.bass, 7, 3),
      mid: go(c.mid, s.mid, 6, 3),
      treble: go(c.treble, s.treble, 7, 3),
      beat: go(c.beat, s.beat, 11, 3.2),
    );
    final speed = 0.35 + 1.5 * _calm.level + 0.9 * _calm.bass + 0.5 * _calm.beat;
    _speed += (speed - _speed) * k(1.6);
    _travel += dt * _speed;
    if (s.beat > _lastBeat + 0.3) {
      _push = _side * 0.7;
      _side = -_side;
    }
    _lastBeat = s.beat;
    _push *= math.exp(-dt * 1.2);
    _spinSpeed += (_push + 0.1 * _calm.mid - _spinSpeed) * k(2);
    _spin += dt * _spinSpeed;
  }

  void render(List<Color> colors, int width, int height,
      {bool lite = false}) {
    final s = _calm;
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
    f(lite ? 1 : 0);
    _shader.setImageSampler(0, bands, filterQuality: FilterQuality.low);
    ui.Image? black;
    if (scene.feedback) {
      _shader.setImageSampler(1, image ?? (black = _picture(4, 4, (_) {})),
          filterQuality: FilterQuality.low);
    }
    final shift = !lite ? 0.0 : (_shift > 0 ? -0.25 : 0.25);
    final next = _picture(width, height, (c) {
      c.translate(shift, shift);
      c.drawRect(
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()).inflate(shift.abs()),
        _paint..shader = _shader,
      );
    });
    _previous?.dispose();
    _previous = lite && _shift != 0 ? image : null;
    if (_previous == null) image?.dispose();
    image = next;
    _shift = shift;
    bands.dispose();
    black?.dispose();
  }

  /// Рисует готовый кадр на экран; [light] — яркость от 0 до 1.
  void paint(Canvas canvas, Rect screen, double light) {
    void draw(ui.Image? img, double shift, double alpha) {
      if (img == null) return;
      final m = shift.abs();
      canvas.drawImageRect(
        img,
        Rect.fromLTRB(m, m, img.width - m, img.height - m).translate(shift, shift),
        screen,
        Paint()
          ..filterQuality = FilterQuality.low
          ..color = Color.fromRGBO(0, 0, 0, alpha),
      );
    }

    draw(_previous, -_shift, light);
    draw(image, _shift, _previous == null ? light : light * 0.5);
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
    _previous?.dispose();
    image = _previous = null;
    _shader.dispose();
  }
}

/// Подбирает нагрузку под видеокарту: размер кадра, а если и маленький кадр не
/// успевает — экономный режим, где сцена проще и рисуется 30 раз в секунду.
/// У каждой сцены свой подбор: «Рой» вдвое тяжелее «Кристалла».
class SceneBudget {
  SceneBudget({
    required this.quality,
    required bool mobile,
    bool tv = false,
    bool canSave = true,
  })  : _canSave = canSave,
        _max = tv ? 0.3e6 : (mobile ? 1.0e6 : 2.1e6),
        saving = tv && canSave,
        pixels = switch (quality) {
          SceneQuality.low => tv ? 0.06e6 : 0.25e6,
          SceneQuality.high => tv ? 0.16e6 : 4.0e6,
          SceneQuality.auto => tv ? 0.09e6 : (mobile ? 0.45e6 : 0.9e6),
        };

  static const _min = 0.045e6;

  /// Меньше этого картинка заметно мылится: лучше упростить сцену.
  static const _saveBelow = 0.2e6;

  final SceneQuality quality;
  final bool _canSave;
  double _max;
  double pixels;

  /// Экономный режим: облегчённый шейдер через кадр.
  bool saving;
  bool _wasSlow = false;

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
    // в экономном режиме запаса нет: пропуск каждого десятого кадра уже заметен
    if (average > (saving ? 1 / 57 : 1 / 50)) {
      _good = 0;
      _wasSlow = true;
      if (!saving && _canSave && pixels * 0.7 < _saveBelow) {
        saving = true;
        _max = _saveBelow;
        pixels = 0.12e6;
        return;
      }
      // этот размер уже не по силам: выше него больше не поднимаемся
      _max = math.max(_min, pixels * 0.85);
      pixels = math.max(_min, pixels * 0.8);
    } else if (++_good >= 4) {
      _good = 0;
      if (pixels < _max) {
        pixels = math.min(_max, pixels * 1.2);
      } else if (saving && !_wasSlow) {
        // мощная приставка: экономия не нужна
        saving = false;
        _max = 2.1e6;
      }
    }
  }

  /// Размер кадра для экрана [w]×[h] физических пикселей.
  (int, int) fit(double w, double h) {
    final k = math.min(1.0, math.sqrt(pixels / math.max(1, w * h)));
    return (math.max(1, (w * k).round()), math.max(1, (h * k).round()));
  }
}
