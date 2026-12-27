import 'package:flutter/material.dart';

/// Сцена полноэкранного визуализатора: шейдер и собственные цвета.
class VisualScene {
  const VisualScene({
    required this.id,
    required this.name,
    required this.colors,
    this.feedback = false,
    this.smooth = false,
  });

  final String id;
  final String name;

  /// Три цвета сцены; вместо них можно взять цвета темы.
  final List<Color> colors;

  /// Шейдер рисует поверх своего прошлого кадра.
  final bool feedback;

  /// Полёт камеры: звук сглаживается сильнее, иначе вся картина дёргается.
  final bool smooth;

  String get asset => 'shaders/$id.frag';

  static const all = [
    VisualScene(
      id: 'tunnel',
      name: 'Тоннель',
      colors: [Color(0xFF00C8FF), Color(0xFF7A2BFF), Color(0xFFFF2E88)],
      smooth: true,
    ),
    VisualScene(
      id: 'crystal',
      name: 'Кристалл',
      colors: [Color(0xFF3D7BFF), Color(0xFFFF4FD8), Color(0xFFFFB347)],
    ),
    VisualScene(
      id: 'swarm',
      name: 'Рой',
      colors: [Color(0xFFFF7A1A), Color(0xFFFF2D55), Color(0xFF2DE2E6)],
      smooth: true,
    ),
    VisualScene(
      id: 'plasma',
      name: 'Плазма',
      colors: [Color(0xFF19E68C), Color(0xFF2D8CFF), Color(0xFFFF3DAE)],
      feedback: true,
    ),
  ];

  static VisualScene byId(String id) =>
      all.firstWhere((s) => s.id == id, orElse: () => all.first);

  VisualScene step(int by) => all[(all.indexOf(this) + by) % all.length];
}
