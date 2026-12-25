import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme_drawing.dart';

/// Углы и стороны, к которым можно привязать картинку темы.
const themeAnchors = <String, Alignment>{
  'topLeft': Alignment.topLeft,
  'top': Alignment.topCenter,
  'topRight': Alignment.topRight,
  'left': Alignment.centerLeft,
  'center': Alignment.center,
  'right': Alignment.centerRight,
  'bottomLeft': Alignment.bottomLeft,
  'bottom': Alignment.bottomCenter,
  'bottomRight': Alignment.bottomRight,
};

const themeImageFits = <String>['cover', 'contain', 'fill', 'tile'];

const _extensions = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'];

/// Расширения, которые умеет показывать программа (gif и webp — с анимацией).
List<String> get themeImageExtensions => _extensions;

/// Имя файла картинки без путей, иначе null: тема может прийти от другого
/// человека и не должна указывать на файлы за пределами папки тем.
String? safeImageName(Object? v) {
  if (v is! String || v.isEmpty || v.length > 120 || v.startsWith('.')) return null;
  if (v.contains('..') || RegExp(r'[\\/:*?"<>|\x00-\x1f]').hasMatch(v)) return null;
  final dot = v.lastIndexOf('.');
  if (dot < 0 || !_extensions.contains(v.substring(dot + 1).toLowerCase())) return null;
  return v;
}

/// Число из JSON, загнанное в границы; не число — [fallback].
double themeRange(Object? v, double fallback, double min, double max) =>
    (v is num && v.isFinite ? v.toDouble() : fallback).clamp(min, max).toDouble();

String _anchor(Object? v, String fallback) =>
    v is String && themeAnchors.containsKey(v) ? v : fallback;

/// Картинка на весь фон окна (`backgroundImage` в JSON темы).
class ThemeBackgroundImage {
  const ThemeBackgroundImage({
    required this.src,
    required this.fit,
    required this.anchor,
    required this.opacity,
    required this.blur,
  });

  final String src;
  final String fit;
  final String anchor;
  final double opacity;
  final double blur;

  static ThemeBackgroundImage? parse(Object? v) {
    if (v is! Map) return null;
    final src = safeImageName(v['src']);
    if (src == null) return null;
    return ThemeBackgroundImage(
      src: src,
      fit: themeImageFits.contains(v['fit']) ? v['fit'] as String : 'cover',
      anchor: _anchor(v['anchor'], 'center'),
      opacity: themeRange(v['opacity'], 1, 0, 1),
      blur: themeRange(v['blur'], 0, 0, 40),
    );
  }

  Map<String, dynamic> toJson() => {
        'src': src,
        'fit': fit,
        'anchor': anchor,
        'opacity': opacity,
        'blur': blur,
      };
}

/// Картинка или рисунок у края окна (`objects` в JSON темы).
/// Все размеры заданы долями окна, поэтому объект растёт вместе с ним.
class ThemeObject {
  const ThemeObject({
    required this.src,
    required this.draw,
    required this.animation,
    required this.anchor,
    required this.size,
    required this.maxWidth,
    required this.x,
    required this.y,
    required this.opacity,
    required this.flip,
    required this.front,
  });

  /// Больше объектов тема не показывает: каждый может быть анимацией.
  static const maxCount = 8;

  /// Файл картинки; null — вместо неё рисунок [draw].
  final String? src;
  final List<ThemePart> draw;
  final ThemeAnimation? animation;
  final String anchor;

  /// Высота в долях высоты окна.
  final double size;

  /// Предел ширины в долях ширины окна.
  final double maxWidth;

  /// Отступ от края внутрь окна (для середины — вправо и вниз).
  final double x;
  final double y;
  final double opacity;
  final bool flip;

  /// Поверх интерфейса, а не под ним. Нажатия объект всё равно пропускает.
  final bool front;

  static ThemeObject? parse(Object? v) {
    if (v is! Map) return null;
    final src = safeImageName(v['src']);
    final draw = src == null ? ThemePart.parseList(v['draw']) : const <ThemePart>[];
    if (src == null && draw.isEmpty) return null;
    return ThemeObject(
      src: src,
      draw: draw,
      animation: ThemeAnimation.parse(v['animation']),
      anchor: _anchor(v['anchor'], 'bottomLeft'),
      size: themeRange(v['size'], 0.3, 0.02, 1),
      maxWidth: themeRange(v['maxWidth'], 0.5, 0.02, 1),
      x: themeRange(v['x'], 0, -0.5, 0.5),
      y: themeRange(v['y'], 0, -0.5, 0.5),
      opacity: themeRange(v['opacity'], 1, 0, 1),
      flip: v['flip'] == true,
      front: v['layer'] == 'front',
    );
  }

  static List<ThemeObject> parseList(Object? v) => [
        if (v is List)
          for (final e in v)
            if (parse(e) case final o?) o,
      ].take(maxCount).toList();

  bool get isAnimated => animation != null || draw.any((p) => p.animation != null);

  Map<String, dynamic> toJson() => {
        if (src != null) 'src': src,
        if (draw.isNotEmpty) 'draw': [for (final p in draw) p.toJson()],
        if (animation != null) 'animation': animation!.toJson(),
        'anchor': anchor,
        'size': size,
        'maxWidth': maxWidth,
        'x': x,
        'y': y,
        'opacity': opacity,
        'flip': flip,
        'layer': front ? 'front' : 'back',
      };

  /// Сколько места снизу занимает объект, стоящий у нижнего края. Пропорции
  /// картинки заранее неизвестны, поэтому считаем её не выше своей ширины.
  double reservedHeight(Size window) => math.max(
        0,
        math.min(window.height * size, window.width * maxWidth) + window.height * y,
      );

  /// Место объекта в области [area] при размерах окна [window].
  Rect rect(Size area, Size window) {
    final a = themeAnchors[anchor]!;
    final w = window.width * maxWidth;
    final h = window.height * size;
    final dx = window.width * x * (a.x > 0 ? -1 : 1);
    final dy = window.height * y * (a.y > 0 ? -1 : 1);
    return Rect.fromLTWH(
      (area.width - w) * (a.x + 1) / 2 + dx,
      (area.height - h) * (a.y + 1) / 2 + dy,
      w,
      h,
    );
  }
}
