import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../audio/spectrum.dart';
import 'visualizer_preset.dart';

/// Рисует визуализатор. [sound] — что сейчас слышно, [t] — время в секундах.
/// Элементы слева направо соответствуют частотам от низких к высоким.
class VisualizerPainter extends CustomPainter {
  VisualizerPainter({
    required this.preset,
    required this.sound,
    required this.t,
    required this.scheme,
  });

  final VisualizerPreset preset;
  final SoundFrame sound;
  final double t;
  final ColorScheme scheme;

  Color _color(int i, int n) {
    final list = preset.colors;
    Color one(String s) => switch (s) {
          'primary' => scheme.primary,
          'secondary' => scheme.secondary,
          'tertiary' => scheme.tertiary,
          _ => Color(0xFF000000 | int.parse(s.substring(1), radix: 16)),
        };
    if (list.length == 1) return one(list[0]);
    final pos = n <= 1 ? 0.0 : i / (n - 1) * (list.length - 1);
    final a = pos.floor().clamp(0, list.length - 1);
    final b = (a + 1).clamp(0, list.length - 1);
    return Color.lerp(one(list[a]), one(list[b]), pos - a)!;
  }

  double _amp(int i, double k) {
    final n = preset.count;
    // круг и зеркальный вид симметричны: басы в середине, верха по краям
    final p = n < 2 ? 0.0 : i / (n - 1);
    final x = preset.mirror || preset.type == 'circle' ? (p * 2 - 1).abs() : p;
    final v = sound.at(x);
    // квадрат подчёркивает пики: иначе громкая музыка выглядит сплошной стеной
    return (v * v * preset.sensitivity * k).clamp(0.02, 1.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final n = preset.count;
    final paint = Paint()..isAntiAlias = true;
    final alpha = preset.opacity;

    switch (preset.type) {
      case 'bars':
        final w = size.width / n;
        for (var i = 0; i < n; i++) {
          final h = _amp(i, 0.9) * size.height * 0.55;
          paint.color = _color(i, n).withValues(alpha: alpha);
          final x = i * w + w * 0.15;
          if (preset.mirror) {
            final mid = size.height / 2;
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                  Rect.fromLTWH(x, mid - h / 2, w * 0.7, h), Radius.circular(w * 0.3)),
              paint,
            );
          } else {
            canvas.drawRRect(
              RRect.fromRectAndRadius(
                  Rect.fromLTWH(x, size.height - h, w * 0.7, h), Radius.circular(w * 0.3)),
              paint,
            );
          }
        }
      case 'wave':
        final path = Path();
        final mid = size.height * (preset.mirror ? 0.5 : 0.75);
        for (var i = 0; i <= n; i++) {
          final x = size.width * i / n;
          final a = (0.03 + 0.5 * sound.bass + 0.35 * sound.beat) *
              preset.sensitivity.clamp(0.1, 2.0) *
              size.height *
              0.25;
          final y = mid +
              math.sin(i * 0.25 + t * preset.speed * 2) * a +
              math.sin(i * 0.09 - t * preset.speed) * a * 0.5 +
              math.sin(i * 1.1 + t * 7) * sound.treble * size.height * 0.02;
          i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
        }
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = _color(0, 2).withValues(alpha: alpha);
        canvas.drawPath(path, paint);
      case 'circle':
        final c = size.center(Offset.zero);
        final r0 = math.min(size.width, size.height) * 0.22;
        final r1 = math.min(size.width, size.height) * 0.28;
        paint
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = math.max(2, 2 * math.pi * r0 / n * 0.5);
        for (var i = 0; i < n; i++) {
          final ang = i / n * 2 * math.pi + t * preset.speed * 0.2;
          final len = _amp(i, 1) * r1;
          paint.color = _color(i, n).withValues(alpha: alpha);
          canvas.drawLine(
            c + Offset(math.cos(ang), math.sin(ang)) * r0,
            c + Offset(math.cos(ang), math.sin(ang)) * (r0 + len),
            paint,
          );
        }
      case 'particles':
      case 'dots':
        for (var i = 0; i < n; i++) {
          final seed = i * 12.9898;
          final fx = (math.sin(seed) * 43758.5453) % 1.0;
          final fy = (math.sin(seed * 1.7) * 24634.6345) % 1.0;
          final drift = preset.type == 'particles' ? t * preset.speed * 0.03 : 0.0;
          final x = ((fx.abs() + drift * (0.5 + fy.abs())) % 1.0) * size.width;
          final y = (preset.type == 'dots'
                  ? fy.abs() * size.height
                  : (fy.abs() - drift * 2) % 1.0 * size.height)
              .abs();
          final r = 2 + (_amp(i, 1) + sound.beat * 0.25) * 14;
          paint.color = _color(i, n).withValues(alpha: alpha);
          canvas.drawCircle(Offset(x, y), r, paint);
        }
    }
  }

  @override
  bool shouldRepaint(VisualizerPainter old) => true;
}
