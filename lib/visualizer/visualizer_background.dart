import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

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
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(seconds: 1000))
        ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final mgr = context.watch<VisualizerManager>();
    final player = context.read<PlayerService>();
    if (mgr.presets.isEmpty) return const SizedBox.shrink();
    final preset = mgr.byId(settings.visualizerId);
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([_c, player.level]),
          builder: (_, __) => CustomPaint(
            size: Size.infinite,
            painter: VisualizerPainter(
              preset: preset,
              level: player.level.value,
              t: _c.value * 1000,
              scheme: scheme,
            ),
          ),
        ),
      ),
    );
  }
}
