import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';

import '../services/app_settings.dart';
import '../services/player_service.dart';
import 'live_sound.dart';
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
  late final LiveSound _sound = LiveSound(context.read<PlayerService>());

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
    _sound.listen(on);
    if (on) {
      if (!_ticker.isActive) {
        _last = Duration.zero;
        _ticker.start();
      }
    } else {
      _ticker.stop();
    }
  }

  void _onTick(Duration d) {
    final dt = (d - _last).inMicroseconds.clamp(0, 100000) / 1e6;
    _last = d;
    _sound.tick(dt);
    _time.value += dt;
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
              sound: _sound.value,
              t: _time.value,
              scheme: scheme,
            ),
          ),
        ),
      ),
    );
  }
}
