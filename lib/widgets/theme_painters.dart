import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/radio_theme.dart';
import '../theme/theme_drawing.dart';

/// Слой частиц темы. [image] — картинка вместо фигуры.
class ParticlesPainter extends CustomPainter {
  ParticlesPainter({
    required this.effect,
    required WaveTheme theme,
    required this.time,
    this.image,
  })  : colors = [for (final c in effect.colors) theme.drawColor(c)],
        super(repaint: time);

  final ThemeParticles effect;
  final List<Color> colors;
  final ValueListenable<double> time;
  final ui.Image? image;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final figure = effect.figure;
    final picture = image;
    if (figure == null && picture == null) return;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    figure?.setUp(paint);

    for (var i = 0; i < effect.count; i++) {
      final p = effect.at(i, time.value, size);
      if (p.alpha <= 0.01) continue;
      canvas
        ..save()
        ..translate(p.center.dx, p.center.dy)
        ..rotate(p.angle);
      if (picture != null) {
        final k = p.size / math.max(picture.width, picture.height);
        paint.color = Color.fromRGBO(0, 0, 0, p.alpha);
        canvas.drawImageRect(
          picture,
          Rect.fromLTWH(0, 0, picture.width.toDouble(), picture.height.toDouble()),
          Rect.fromCenter(
              center: Offset.zero, width: picture.width * k, height: picture.height * k),
          paint,
        );
      } else {
        final c = colors[i % colors.length];
        paint.color = c.withValues(alpha: c.a * p.alpha);
        canvas
          ..scale(p.size / 100)
          ..translate(-50, -50)
          ..drawPath(figure!.path, paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(ParticlesPainter old) =>
      old.effect != effect || old.image != image || !listEquals(old.colors, colors);
}

/// Рисунок из деталей на холсте 100×100, прижатый к своему углу.
class DrawingPainter extends CustomPainter {
  DrawingPainter({
    required this.parts,
    required this.theme,
    required this.alignment,
    required this.time,
  }) : super(repaint: time);

  final List<ThemePart> parts;
  final WaveTheme theme;
  final Alignment alignment;
  final ValueListenable<double> time;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final side = size.shortestSide;
    final at = alignment.inscribe(Size.square(side), Offset.zero & size);
    canvas
      ..save()
      ..translate(at.left, at.top)
      ..scale(side / 100);
    final paint = Paint();
    for (final p in parts) {
      final pose = p.animation?.at(time.value) ?? ThemeAnimation.still;
      final pivot = p.pivot ?? Offset(p.x, p.y);
      final c = theme.drawColor(p.color);
      p.figure.setUp(paint);
      paint.color = c.withValues(alpha: c.a * pose.alpha);
      canvas
        ..save()
        ..translate(pivot.dx, pivot.dy + pose.dy * p.size)
        ..rotate(pose.angle)
        ..scale(pose.scale)
        ..translate(p.x - pivot.dx, p.y - pivot.dy)
        ..scale(p.size / 100)
        ..translate(-50, -50)
        ..drawPath(p.figure.path, paint)
        ..restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(DrawingPainter old) =>
      old.parts != parts || old.theme != theme || old.alignment != alignment;
}
