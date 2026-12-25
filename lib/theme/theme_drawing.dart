import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme_images.dart';

/// Готовые фигуры: контур на холсте 100×100 и толщина линии (0 — заливка).
const themeShapes = <String, (String, double)>{
  'circle': ('M0 50A50 50 0 1 1 100 50A50 50 0 1 1 0 50Z', 0),
  'ring': ('M8 50A42 42 0 1 1 92 50A42 42 0 1 1 8 50Z', 10),
  'square': ('M0 0H100V100H0Z', 0),
  'triangle': ('M50 4L98 92H2Z', 0),
  'diamond': ('M50 0L88 50L50 100L12 50Z', 0),
  'star': (
    'M50 2L61.8 36.3L98 37L69.1 58.7L79.6 93.3L50 72.5L20.4 93.3L30.9 58.7L2 37L38.2 36.3Z',
    0
  ),
  'sparkle': ('M50 0Q56 44 100 50Q56 56 50 100Q44 56 0 50Q44 44 50 0Z', 0),
  'heart': (
    'M50 92C15 64 2 46 2 29C2 13 14 5 26 5C37 5 46 11 50 21C54 11 63 5 74 5C86 5 98 13 98 29C98 46 85 64 50 92Z',
    0
  ),
  'drop': ('M50 0C70 35 84 50 84 66A34 34 0 0 1 16 66C16 50 30 35 50 0Z', 0),
  'petal': ('M50 0C85 25 85 70 50 100C15 70 15 25 50 0Z', 0),
  'moon': ('M62 4A48 48 0 1 0 96 62A40 40 0 0 1 62 4Z', 0),
  'cloud': ('M24 80A20 20 0 0 1 22 40A27 27 0 0 1 73 35A23 23 0 0 1 77 80Z', 0),
  'note': ('M42 12L82 2V22L52 30V80A18 15 0 1 1 42 67Z', 0),
  'snowflake': (
    'M50 50L50.0 3.0M50.0 22.0L37.8 10.2M50.0 22.0L62.2 10.2M50 50L90.7 26.5M74.2 36.0L78.4 19.5M74.2 36.0L90.6 40.6M50 50L90.7 73.5M74.2 64.0L90.6 59.4M74.2 64.0L78.4 80.5M50 50L50.0 97.0M50.0 78.0L62.2 89.8M50.0 78.0L37.8 89.8M50 50L9.3 73.5M25.8 64.0L21.6 80.5M25.8 64.0L9.4 59.4M50 50L9.3 26.5M25.8 36.0L9.4 40.6M25.8 36.0L21.6 19.5',
    6
  ),
  'line': ('M50 0V100', 6),
};

/// Имена, которыми в рисунке можно сослаться на цвета самой темы.
const themeColorNames = ['background', 'surface', 'primary', 'secondary', 'text', 'textMuted'];

const themeAnimations = ['spin', 'swing', 'pulse', 'float', 'blink'];

/// Куда летят частицы. `none` — плавают на месте.
const themeDirections = <String, Offset>{
  'down': Offset(0, 1),
  'downLeft': Offset(-0.5, 0.866),
  'left': Offset(-1, 0),
  'upLeft': Offset(-0.5, -0.866),
  'up': Offset(0, -1),
  'upRight': Offset(0.5, -0.866),
  'right': Offset(1, 0),
  'downRight': Offset(0.5, 0.866),
  'none': Offset.zero,
};

/// Цвет рисунка: `#RRGGBB`, `#AARRGGBB` или имя цвета темы; иначе null.
String? themeDrawColor(Object? v) => v is String &&
        (themeColorNames.contains(v) ||
            RegExp(r'^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$').hasMatch(v))
    ? v
    : null;

/// Разбирает контур в формате SVG (атрибут `d`). null — ошибка в записи.
Path? parseThemePath(Object? v) {
  if (v is! String || v.length > 4000) return null;
  try {
    return _PathReader(v).read();
  } on FormatException {
    return null;
  }
}

class _PathReader {
  _PathReader(this.s);

  final String s;
  int i = 0;

  static final _skip = RegExp(r'[\s,]*');
  static final _number = RegExp(r'[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?');

  void _space() => i = _skip.matchAsPrefix(s, i)!.end;

  double _num() {
    _space();
    final m = _number.matchAsPrefix(s, i);
    if (m == null) throw const FormatException();
    i = m.end;
    final n = double.parse(m[0]!);
    if (n.abs() > 10000) throw const FormatException();
    return n;
  }

  /// Флаги дуги бывают записаны слитно: `a5 5 0 0110 10`.
  bool _flag() {
    _space();
    if (i >= s.length || (s[i] != '0' && s[i] != '1')) throw const FormatException();
    return s[i++] == '1';
  }

  Path read() {
    final p = Path();
    var at = Offset.zero, start = Offset.zero, ctrl = Offset.zero;
    var cmd = '', prev = '';
    for (_space(); i < s.length; _space()) {
      if (RegExp('[A-Za-z]').hasMatch(s[i])) {
        cmd = s[i++];
      } else if (cmd == 'M') {
        cmd = 'L'; // лишние точки после M — это линии
      } else if (cmd == 'm') {
        cmd = 'l';
      } else if (cmd == '' || cmd == 'Z' || cmd == 'z') {
        throw const FormatException();
      }
      if (prev == '' && cmd.toUpperCase() != 'M') throw const FormatException();
      final base = cmd == cmd.toLowerCase() ? at : Offset.zero;
      Offset point() => base + Offset(_num(), _num());
      final up = cmd.toUpperCase();
      switch (up) {
        case 'M':
          at = start = point();
          p.moveTo(at.dx, at.dy);
        case 'L':
          at = point();
          p.lineTo(at.dx, at.dy);
        case 'H':
          at = Offset(base.dx + _num(), at.dy);
          p.lineTo(at.dx, at.dy);
        case 'V':
          at = Offset(at.dx, base.dy + _num());
          p.lineTo(at.dx, at.dy);
        case 'C' || 'S':
          final a = up == 'C' ? point() : ('CS'.contains(prev) ? at * 2 - ctrl : at);
          ctrl = point();
          at = point();
          p.cubicTo(a.dx, a.dy, ctrl.dx, ctrl.dy, at.dx, at.dy);
        case 'Q' || 'T':
          ctrl = up == 'Q' ? point() : ('QT'.contains(prev) ? at * 2 - ctrl : at);
          at = point();
          p.quadraticBezierTo(ctrl.dx, ctrl.dy, at.dx, at.dy);
        case 'A':
          final r = Radius.elliptical(_num().abs(), _num().abs());
          final rotation = _num();
          final large = _flag(), clockwise = _flag();
          at = point();
          p.arcToPoint(at, radius: r, rotation: rotation, largeArc: large, clockwise: clockwise);
        case 'Z':
          p.close();
          at = start;
        default:
          throw const FormatException();
      }
      prev = up;
    }
    if (prev == '') throw const FormatException();
    return p;
  }
}

/// Смещение, поворот, масштаб и прозрачность в какой-то момент времени.
typedef Pose = ({double dy, double angle, double scale, double alpha});

/// Простое бесконечное движение (`animation` в JSON темы).
class ThemeAnimation {
  const ThemeAnimation(this.type, this.speed, this.amount, this.phase);

  final String type;

  /// Повторов в секунду; у вращения минус — против часовой стрелки.
  final double speed;
  final double amount;
  final double phase;

  static const still = (dy: 0.0, angle: 0.0, scale: 1.0, alpha: 1.0);

  static ThemeAnimation? parse(Object? v) {
    if (v is! Map || !themeAnimations.contains(v['type'])) return null;
    return ThemeAnimation(
      v['type'] as String,
      themeRange(v['speed'], 0.5, -5, 5),
      themeRange(v['amount'], 0.3, 0, 1),
      themeRange(v['phase'], 0, 0, 1),
    );
  }

  /// [dy] в долях высоты фигуры.
  Pose at(double t) {
    final turns = t * speed + phase;
    final w = math.sin(turns * 2 * math.pi);
    return switch (type) {
      'spin' => (dy: 0, angle: turns % 1 * 2 * math.pi, scale: 1, alpha: 1),
      'swing' => (dy: 0, angle: w * amount * math.pi / 4, scale: 1, alpha: 1),
      'pulse' => (dy: 0, angle: 0, scale: 1 + w * amount * 0.5, alpha: 1),
      'float' => (dy: w * amount * 0.25, angle: 0, scale: 1, alpha: 1),
      _ => (dy: 0, angle: 0, scale: 1, alpha: 1 - amount * (0.5 + 0.5 * w)),
    };
  }

  Map<String, dynamic> toJson() =>
      {'type': type, 'speed': speed, 'amount': amount, 'phase': phase};
}

/// Контур: готовая фигура `shape` либо свой `path`.
class ThemeFigure {
  const ThemeFigure._(this.key, this.source, this.path, this.stroke);

  /// `shape` или `path` — как задано в JSON.
  final String key;
  final String source;
  final Path path;
  final double stroke;

  static ThemeFigure? parse(Map<dynamic, dynamic> v) {
    final own = v['path'];
    if (own != null) {
      final p = parseThemePath(own);
      return p == null
          ? null
          : ThemeFigure._('path', own as String, p, themeRange(v['stroke'], 0, 0, 50));
    }
    final s = themeShapes[v['shape']];
    if (s == null) return null;
    return ThemeFigure._(
        'shape', v['shape'] as String, parseThemePath(s.$1)!, themeRange(v['stroke'], s.$2, 0, 50));
  }

  Map<String, dynamic> toJson() => {key: source, 'stroke': stroke};

  void setUp(Paint paint) {
    paint
      ..style = stroke > 0 ? PaintingStyle.stroke : PaintingStyle.fill
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
  }
}

/// Одна деталь рисунка на холсте 100×100.
class ThemePart {
  const ThemePart(
      this.figure, this.color, this.x, this.y, this.size, this.pivot, this.animation);

  /// Больше деталей в одном рисунке не показывается.
  static const maxCount = 40;

  final ThemeFigure figure;
  final String color;

  /// Куда на холсте попадает середина фигуры и сколько места она занимает.
  final double x;
  final double y;
  final double size;

  /// Точка холста, вокруг которой деталь вращается; null — своя середина.
  final Offset? pivot;
  final ThemeAnimation? animation;

  static ThemePart? parse(Object? v) {
    if (v is! Map) return null;
    final figure = ThemeFigure.parse(v);
    if (figure == null) return null;
    final p = v['pivot'];
    return ThemePart(
      figure,
      themeDrawColor(v['color']) ?? 'primary',
      themeRange(v['x'], 50, -100, 200),
      themeRange(v['y'], 50, -100, 200),
      themeRange(v['size'], 100, 1, 300),
      p is List && p.length == 2
          ? Offset(themeRange(p[0], 50, -100, 200), themeRange(p[1], 50, -100, 200))
          : null,
      ThemeAnimation.parse(v['animation']),
    );
  }

  static List<ThemePart> parseList(Object? v) => [
        if (v is List)
          for (final e in v)
            if (parse(e) case final p?) p,
      ].take(maxCount).toList();

  Map<String, dynamic> toJson() => {
        ...figure.toJson(),
        'color': color,
        'x': x,
        'y': y,
        'size': size,
        if (pivot != null) 'pivot': [pivot!.dx, pivot!.dy],
        if (animation != null) 'animation': animation!.toJson(),
      };
}

/// Где и какой частица видна в какой-то момент.
typedef Particle = ({Offset center, double size, double angle, double alpha});

/// Летающие частицы (`particles` в JSON темы).
class ThemeParticles {
  const ThemeParticles({
    required this.src,
    required this.figure,
    required this.colors,
    required this.count,
    required this.minSize,
    required this.maxSize,
    required this.direction,
    required this.speed,
    required this.sway,
    required this.spin,
    required this.twinkle,
    required this.opacity,
    required this.front,
  });

  static const maxLayers = 4;
  static const maxParticles = 200;

  /// Картинка вместо фигуры.
  final String? src;
  final ThemeFigure? figure;
  final List<String> colors;
  final int count;

  /// Размер от и до, в точках экрана.
  final double minSize;
  final double maxSize;
  final String direction;

  /// Сколько высот окна частица пролетает за секунду.
  final double speed;
  final double sway;
  final double spin;
  final double twinkle;
  final double opacity;
  final bool front;

  static ThemeParticles? parse(Object? v) {
    if (v is! Map) return null;
    final src = safeImageName(v['src']);
    final figure = src == null ? ThemeFigure.parse(v) : null;
    if (src == null && figure == null) return null;
    final size = v['size'];
    final list = size is List && size.length == 2 ? size : [size, size];
    final a = themeRange(list[0], 6, 1, 200), b = themeRange(list[1], 14, 1, 200);
    final colors = [
      if (v['colors'] is List)
        for (final c in v['colors'] as List)
          if (themeDrawColor(c) case final c?) c,
    ].take(8).toList();
    return ThemeParticles(
      src: src,
      figure: figure,
      colors: colors.isEmpty ? ['primary'] : colors,
      count: themeRange(v['count'], 30, 1, maxParticles.toDouble()).round(),
      minSize: math.min(a, b),
      maxSize: math.max(a, b),
      direction: themeDirections.containsKey(v['direction']) ? v['direction'] as String : 'down',
      speed: themeRange(v['speed'], 0.06, 0, 2),
      sway: themeRange(v['sway'], 0.2, 0, 1),
      spin: themeRange(v['spin'], 0, -5, 5),
      twinkle: themeRange(v['twinkle'], 0, 0, 1),
      opacity: themeRange(v['opacity'], 0.8, 0, 1),
      front: v['layer'] == 'front',
    );
  }

  static List<ThemeParticles> parseList(Object? v) => [
        if (v is List)
          for (final e in v)
            if (parse(e) case final p?) p,
      ].take(maxLayers).toList();

  Map<String, dynamic> toJson() => {
        if (src != null) 'src': src,
        ...?figure?.toJson(),
        'colors': colors,
        'count': count,
        'size': [minSize, maxSize],
        'direction': direction,
        'speed': speed,
        'sway': sway,
        'spin': spin,
        'twinkle': twinkle,
        'opacity': opacity,
        'layer': front ? 'front' : 'back',
      };

  static final List<double> _random = () {
    final r = math.Random(20);
    return List.generate(maxParticles * 5, (_) => r.nextDouble());
  }();

  /// Положение зависит только от времени и окна, поэтому ничего не хранится,
  /// а при изменении окна частицы остаются на местах.
  Particle at(int i, double t, Size window) {
    double rnd(int k) => _random[i * 5 + k];
    final px = minSize + (maxSize - minSize) * rnd(2);
    // крупные кажутся ближе и летят быстрее
    final near = maxSize > minSize ? rnd(2) : rnd(3);
    final phase = rnd(4) * 2 * math.pi;
    final way = themeDirections[direction]!;
    final path = speed * (0.6 + 0.8 * near) * window.height * t;

    // поле чуть больше окна: частица появляется и исчезает за краем
    final edge = maxSize * 1.5 + sway * window.height * 0.06;
    final w = window.width + 2 * edge, h = window.height + 2 * edge;
    var x = (rnd(0) * w + way.dx * path) % w - edge;
    var y = (rnd(1) * h + way.dy * path) % h - edge;

    final swing = math.sin(t * (0.5 + rnd(3)) + phase) * sway * window.height * 0.06;
    if (way == Offset.zero) {
      final k = t * speed * 2 * math.pi;
      final r = window.height * 0.06;
      x += math.sin(k * (0.6 + rnd(3)) + phase) * r + swing;
      y += math.cos(k * (0.6 + near) + phase * 2) * r;
    } else {
      x += -way.dy * swing;
      y += way.dx * swing;
    }

    final double angle;
    if (spin != 0) {
      angle = phase + t * spin * (0.6 + 0.8 * rnd(3)) * 2 * math.pi;
    } else if (figure?.source == 'line' && way != Offset.zero) {
      angle = math.atan2(-way.dx, way.dy); // капли дождя вытянуты вдоль полёта
    } else {
      angle = 0;
    }
    final blink = twinkle * (0.5 + 0.5 * math.sin(t * (1 + 2 * rnd(3)) + phase));
    return (center: Offset(x, y), size: px, angle: angle, alpha: opacity * (1 - blink));
  }
}
