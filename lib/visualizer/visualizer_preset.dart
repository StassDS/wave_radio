import 'dart:convert';

/// Один визуализатор — это JSON-файл. Поля (все необязательные):
///
/// ```json
/// {
///   "name": "Мои столбики",
///   "type": "bars",          // bars | wave | circle | particles | dots
///   "count": 48,             // сколько элементов (4…200)
///   "speed": 1.0,            // скорость движения (0.1…4)
///   "sensitivity": 1.0,      // реакция на громкость (0.1…4)
///   "opacity": 0.35,         // прозрачность (0.02…1)
///   "mirror": false,         // зеркально вверх и вниз (для bars/wave)
///   "colors": ["primary", "#FF8A00"]   // primary, secondary, tertiary или #RRGGBB
/// }
/// ```
class VisualizerPreset {
  VisualizerPreset({
    required this.id,
    required this.name,
    required this.type,
    required this.count,
    required this.speed,
    required this.sensitivity,
    required this.opacity,
    required this.mirror,
    required this.colors,
    this.builtIn = false,
  });

  static const types = ['bars', 'wave', 'circle', 'particles', 'dots'];

  final String id;
  final String name;
  final String type;
  final int count;
  final double speed;
  final double sensitivity;
  final double opacity;
  final bool mirror;
  final List<String> colors;
  final bool builtIn;

  /// Бросает [FormatException] с понятным сообщением, если JSON не подходит.
  static VisualizerPreset parse(String id, String source,
      {bool builtIn = false}) {
    final Object? data;
    try {
      data = jsonDecode(source);
    } catch (e) {
      throw FormatException('Некорректный JSON: $e');
    }
    if (data is! Map) throw const FormatException('Ожидался JSON-объект');
    return fromJson(id, Map<String, dynamic>.from(data), builtIn: builtIn);
  }

  static VisualizerPreset fromJson(String id, Map<String, dynamic> j,
      {bool builtIn = false}) {
    final type = (j['type'] ?? 'bars').toString();
    if (!types.contains(type)) {
      throw FormatException(
          'Неизвестный type «$type». Допустимо: ${types.join(', ')}');
    }
    double num_(String k, double d, double lo, double hi) {
      final v = j[k];
      if (v == null) return d;
      if (v is! num) throw FormatException('«$k» должно быть числом');
      return v.toDouble().clamp(lo, hi);
    }

    final colors = <String>[];
    final raw = j['colors'];
    if (raw != null) {
      if (raw is! List) throw const FormatException('«colors» должен быть списком');
      for (final c in raw) {
        final s = c.toString();
        final ok = const ['primary', 'secondary', 'tertiary'].contains(s) ||
            RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(s);
        if (!ok) throw FormatException('Цвет «$s»: нужен primary, secondary, tertiary или #RRGGBB');
        colors.add(s);
      }
    }
    return VisualizerPreset(
      id: id,
      name: (j['name'] ?? id).toString(),
      type: type,
      count: num_('count', 48, 4, 200).round(),
      speed: num_('speed', 1, 0.1, 4),
      sensitivity: num_('sensitivity', 1, 0.1, 4),
      opacity: num_('opacity', 0.35, 0.02, 1),
      mirror: j['mirror'] == true,
      colors: colors.isEmpty ? ['primary', 'secondary'] : colors,
      builtIn: builtIn,
    );
  }

  static const builtInJson = <String, String>{
    'bars': '{"name":"Столбики","type":"bars","count":48,"opacity":0.30,"colors":["primary","secondary"]}',
    'mirror': '{"name":"Эквалайзер","type":"bars","count":64,"mirror":true,"opacity":0.28,"colors":["primary","tertiary"]}',
    'wave': '{"name":"Волна","type":"wave","count":80,"speed":0.8,"opacity":0.35,"colors":["primary"]}',
    'circle': '{"name":"Круг","type":"circle","count":72,"opacity":0.35,"colors":["secondary","primary"]}',
    'particles': '{"name":"Частицы","type":"particles","count":70,"speed":0.7,"opacity":0.5,"colors":["primary","secondary","tertiary"]}',
  };

  static const template = '''{
  "name": "Мой визуализатор",
  "type": "bars",
  "count": 48,
  "speed": 1.0,
  "sensitivity": 1.0,
  "opacity": 0.35,
  "mirror": false,
  "colors": ["primary", "#FF8A00"]
}''';
}
