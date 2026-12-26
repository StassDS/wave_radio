import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../audio/sound_tap.dart';
import '../audio/spectrum.dart';
import '../services/app_settings.dart';
import '../services/player_service.dart';
import 'visualizer_manager.dart';
import 'visualizer_painter.dart';

/// Анимированный фон за интерфейсом. Включается в настройках.
class VisualizerBackground extends StatefulWidget {
  const VisualizerBackground({super.key});

  @override
  State<VisualizerBackground> createState() => _VisualizerBackgroundState();
}

class _VisualizerBackgroundState extends State<VisualizerBackground>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker = createTicker(_onTick);
  final ValueNotifier<double> _time = ValueNotifier(0);
  final SoundSmoother _smooth = SoundSmoother();
  late final PlayerService _player = context.read<PlayerService>();
  late final SoundTap _sound = _player.sound;
  bool _attached = false;
  double _lastReal = -10;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _show(true);
  }

  /// Пока окно свёрнуто или экран погашен, звук не разбирается.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed || state == AppLifecycleState.inactive) {
      _show(true);
    } else {
      _show(false);
    }
  }

  void _show(bool on) {
    if (on == _attached) return;
    _attached = on;
    if (on) {
      _sound.attach();
      if (!_ticker.isActive) _ticker.start();
    } else {
      _sound.detach();
      _ticker.stop();
    }
  }

  void _onTick(Duration d) {
    final t = _time.value + (d - _last).inMicroseconds.clamp(0, 100000) / 1e6;
    _last = d;
    final real = _player.playing ? _sound.frame : null;
    if (real != null) _lastReal = t;
    // на Chromecast и в первые секунды звука здесь нет: движение условное
    final target = !_player.playing
        ? SoundFrame.silent
        : real ?? (t - _lastReal < 3 && _lastReal >= 0 ? SoundFrame.silent : SoundFrame.pretend(t));
    _smooth.follow(target, t - _time.value);
    _time.value = t;
  }

  Duration _last = Duration.zero;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _show(false);
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final mgr = context.watch<VisualizerManager>();
    if (mgr.presets.isEmpty) return const SizedBox.shrink();
    final preset = mgr.byId(settings.visualizerId);
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _time,
          builder: (_, __) => CustomPaint(
            size: Size.infinite,
            painter: VisualizerPainter(
              preset: preset,
              sound: _smooth.value,
              t: _time.value,
              scheme: scheme,
            ),
          ),
        ),
      ),
    );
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
