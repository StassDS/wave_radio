import 'dart:math' as math;
import 'dart:typed_data';

import '../audio/spectrum.dart';
import '../services/player_service.dart';

/// Звук для рисования: то, что слышно сейчас, сглаженное по времени.
/// Общий источник для фонового визуализатора и полноэкранных сцен.
class LiveSound {
  LiveSound(this._player);

  final PlayerService _player;
  final SoundSmoother _smooth = SoundSmoother();
  bool _attached = false;
  double _t = 0;
  double _lastReal = -10;

  SoundFrame get value => _smooth.value;

  /// Пока никто не смотрит (окно свёрнуто, экран погашен), звук не разбирается.
  void listen(bool on) {
    if (on == _attached) return;
    _attached = on;
    on ? _player.sound.attach() : _player.sound.detach();
  }

  void tick(double dt) {
    _t += dt;
    final real = _player.playing ? _player.sound.frame : null;
    if (real != null) _lastReal = _t;
    // на Chromecast и в первые секунды звука здесь нет: движение условное
    final target = !_player.playing
        ? SoundFrame.silent
        : real ??
            (_t - _lastReal < 3 && _lastReal >= 0
                ? SoundFrame.silent
                : SoundFrame.pretend(_t));
    _smooth.follow(target, dt);
  }
}

/// Быстрый подъём и плавный спад: без этого столбики дрожат.
class SoundSmoother {
  SoundFrame value = SoundFrame.silent;

  void follow(SoundFrame to, double dt) {
    final up = 1 - math.exp(-dt * 45);
    final down = 1 - math.exp(-dt * 9);
    double go(double a, double b) => a + (b - a) * (b > a ? up : down);
    final from = value;
    value = SoundFrame(
      bands: Float32List.fromList(
          [for (var i = 0; i < to.bands.length; i++) go(from.bands[i], to.bands[i])]),
      level: go(from.level, to.level),
      bass: go(from.bass, to.bass),
      mid: go(from.mid, to.mid),
      treble: go(from.treble, to.treble),
      beat: math.max(to.beat, from.beat * math.exp(-dt * 6)),
    );
  }
}
