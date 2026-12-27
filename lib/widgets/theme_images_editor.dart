import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/radio_theme.dart';
import '../theme/theme_drawing.dart';
import '../theme/theme_images.dart';
import '../theme/theme_manager.dart';
import 'color_picker.dart';

const _anchorNames = <String, String>{
  'topLeft': 'Слева сверху',
  'top': 'Сверху',
  'topRight': 'Справа сверху',
  'left': 'Слева',
  'center': 'По центру',
  'right': 'Справа',
  'bottomLeft': 'Слева снизу',
  'bottom': 'Снизу',
  'bottomRight': 'Справа снизу',
};

const _fitNames = <String, String>{
  'cover': 'Заполнить',
  'contain': 'Целиком',
  'fill': 'Растянуть',
  'tile': 'Плитка',
};

const _shapeNames = <String, String>{
  'circle': 'Круг',
  'ring': 'Кольцо',
  'square': 'Квадрат',
  'triangle': 'Треугольник',
  'diamond': 'Ромб',
  'star': 'Звезда',
  'sparkle': 'Искра',
  'heart': 'Сердце',
  'drop': 'Капля',
  'petal': 'Лепесток',
  'moon': 'Месяц',
  'cloud': 'Облако',
  'note': 'Нота',
  'snowflake': 'Снежинка',
  'line': 'Линия',
};

const _animationNames = <String, String>{
  '': 'Нет',
  'spin': 'Вращение',
  'swing': 'Покачивание',
  'pulse': 'Пульсация',
  'float': 'Парение',
  'blink': 'Мерцание',
};

const _directionNames = <String, String>{
  'down': 'Вниз',
  'downLeft': 'Вниз влево',
  'downRight': 'Вниз вправо',
  'up': 'Вверх',
  'upLeft': 'Вверх влево',
  'upRight': 'Вверх вправо',
  'left': 'Влево',
  'right': 'Вправо',
  'none': 'На месте',
};

/// Раздел редактора «Картинка на фоне». Меняет `backgroundImage` в [draft].
class BackgroundImageEditor extends StatelessWidget {
  const BackgroundImageEditor({
    super.key,
    required this.draft,
    required this.change,
    required this.onAdded,
  });

  /// Картинку выбрали: можно предложить цвета под неё.
  final void Function(String src) onAdded;

  final Map<String, dynamic> draft;
  final void Function(VoidCallback) change;

  @override
  Widget build(BuildContext context) {
    final bg = draft['backgroundImage'] as Map<String, dynamic>?;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.wallpaper_outlined),
            title: Text(bg == null ? 'Выбрать картинку' : bg['src'] as String),
            subtitle: Text(bg == null ? 'PNG, JPG, WebP или GIF' : 'Нажмите, чтобы заменить'),
            trailing: bg == null
                ? null
                : IconButton(
                    tooltip: 'Убрать картинку',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => change(() => draft.remove('backgroundImage')),
                  ),
            onTap: () async {
              final src = await _pickImage(context);
              if (src == null) return;
              change(() {
                if (bg != null) {
                  bg['src'] = src;
                } else {
                  // полупрозрачная: текст поверх картинки должен читаться
                  draft['backgroundImage'] =
                      ThemeBackgroundImage.parse({'src': src, 'opacity': 0.4})!.toJson();
                }
              });
              onAdded(src);
            },
          ),
          if (bg != null) ...[
            _Choice(
              label: 'Заполнение',
              value: bg['fit'] as String,
              options: _fitNames,
              onChanged: (v) => change(() => bg['fit'] = v),
            ),
            _Choice(
              label: 'Положение',
              value: bg['anchor'] as String,
              options: _anchorNames,
              onChanged: (v) => change(() => bg['anchor'] = v),
            ),
            _Percent(
              label: 'Непрозрачность',
              value: bg['opacity'] as num,
              onChanged: (v) => change(() => bg['opacity'] = v),
            ),
            _Percent(
              label: 'Размытие',
              value: bg['blur'] as num,
              max: 40,
              percent: false,
              onChanged: (v) => change(() => bg['blur'] = v),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

/// Раздел редактора «Картинки и рисунки». Меняет список `objects` в [draft].
class ObjectsEditor extends StatelessWidget {
  const ObjectsEditor({
    super.key,
    required this.draft,
    required this.change,
    required this.onAdded,
  });

  /// Картинку выбрали: можно предложить цвета под неё.
  final void Function(String src) onAdded;

  final Map<String, dynamic> draft;
  final void Function(VoidCallback) change;

  @override
  Widget build(BuildContext context) {
    final list = (draft['objects'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final o in list) ...[
            ListTile(
              leading: Icon(o['src'] == null ? Icons.category_outlined : Icons.image_outlined),
              title: Text(o['src'] as String? ?? _drawingTitle(o)),
              subtitle: Text(o['src'] != null
                  ? 'Нажмите, чтобы заменить'
                  : _single(o) == null
                      ? 'Детали меняются в JSON темы'
                      : 'Рисованная фигура'),
              trailing: IconButton(
                tooltip: 'Удалить объект',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => change(() {
                  (draft['objects'] as List).remove(o);
                  if ((draft['objects'] as List).isEmpty) draft.remove('objects');
                }),
              ),
              onTap: o['src'] == null
                  ? null
                  : () async {
                      final src = await _pickImage(context);
                      if (src == null) return;
                      change(() => o['src'] = src);
                      onAdded(src);
                    },
            ),
            if (_single(o) case final part?) ...[
              _Choice(
                label: 'Фигура',
                value: part['shape'] as String,
                options: _shapeNames,
                onChanged: (v) => change(() => part
                  ..['shape'] = v
                  ..['stroke'] = themeShapes[v]!.$2),
              ),
              _Colors(
                draft: draft,
                colors: [part['color'] as String],
                change: change,
                onChanged: (c) => part['color'] = c.first,
              ),
            ],
            _Choice(
              label: 'Движение',
              value: (o['animation'] as Map?)?['type'] as String? ?? '',
              options: _animationNames,
              onChanged: (v) => change(() {
                if (v == '') {
                  o.remove('animation');
                } else {
                  o['animation'] = ThemeAnimation.parse(
                      {...?o['animation'] as Map?, 'type': v})!.toJson();
                }
              }),
            ),
            if (o['animation'] case final Map<String, dynamic> a) ...[
              _Percent(
                label: 'Скорость движения',
                value: a['speed'] as num,
                min: a['type'] == 'spin' ? -2 : 0,
                max: 2,
                onChanged: (v) => change(() => a['speed'] = v),
              ),
              if (a['type'] != 'spin')
                _Percent(
                  label: 'Размах',
                  value: a['amount'] as num,
                  onChanged: (v) => change(() => a['amount'] = v),
                ),
            ],
            _Choice(
              label: 'Привязка к окну',
              value: o['anchor'] as String,
              options: _anchorNames,
              onChanged: (v) => change(() => o['anchor'] = v),
            ),
            _Percent(
              label: 'Высота от окна',
              value: o['size'] as num,
              min: 0.02,
              onChanged: (v) => change(() => o['size'] = v),
            ),
            _Percent(
              label: 'Не шире, от окна',
              value: o['maxWidth'] as num,
              min: 0.02,
              onChanged: (v) => change(() => o['maxWidth'] = v),
            ),
            _Percent(
              label: 'Отступ по горизонтали',
              value: o['x'] as num,
              min: -0.5,
              max: 0.5,
              onChanged: (v) => change(() => o['x'] = v),
            ),
            _Percent(
              label: 'Отступ по вертикали',
              value: o['y'] as num,
              min: -0.5,
              max: 0.5,
              onChanged: (v) => change(() => o['y'] = v),
            ),
            _Percent(
              label: 'Непрозрачность',
              value: o['opacity'] as num,
              onChanged: (v) => change(() => o['opacity'] = v),
            ),
            SwitchListTile(
              title: const Text('Отразить'),
              value: o['flip'] as bool,
              onChanged: (v) => change(() => o['flip'] = v),
            ),
            SwitchListTile(
              title: const Text('Поверх интерфейса'),
              subtitle: const Text('Нажатия проходят сквозь картинку'),
              value: o['layer'] == 'front',
              onChanged: (v) => change(() => o['layer'] = v ? 'front' : 'back'),
            ),
            const Divider(height: 1),
          ],
          if (list.length < ThemeObject.maxCount) ...[
            ListTile(
              leading: const Icon(Icons.add_photo_alternate_outlined),
              title: const Text('Добавить картинку'),
              subtitle: const Text('GIF и WebP показываются с анимацией'),
              onTap: () async {
                final src = await _pickImage(context);
                if (src == null) return;
                change(() => draft['objects'] = <dynamic>[
                      ...?draft['objects'] as List?,
                      ThemeObject.parse({'src': src})!.toJson(),
                    ]);
                onAdded(src);
              },
            ),
            ListTile(
              leading: const Icon(Icons.interests_outlined),
              title: const Text('Добавить фигуру'),
              subtitle: const Text('Свои рисунки из деталей задаются в JSON темы'),
              onTap: () => change(() => draft['objects'] = <dynamic>[
                    ...?draft['objects'] as List?,
                    ThemeObject.parse({
                      'draw': [
                        {'shape': 'star'},
                      ],
                      'size': 0.15,
                      'animation': {'type': 'spin', 'speed': 0.1},
                    })!.toJson(),
                  ]),
            ),
          ],
        ],
      ),
    );
  }

  /// Единственная готовая фигура рисунка — её можно менять прямо здесь.
  static Map<String, dynamic>? _single(Map<String, dynamic> o) {
    final d = o['draw'];
    if (d is! List || d.length != 1) return null;
    final part = d.first as Map<String, dynamic>;
    return part['shape'] == null ? null : part;
  }

  static String _drawingTitle(Map<String, dynamic> o) {
    final one = _single(o);
    return one == null
        ? 'Рисунок, деталей: ${(o['draw'] as List).length}'
        : _shapeNames[one['shape']]!;
  }
}

/// Раздел редактора «Частицы». Меняет список `particles` в [draft].
class ParticlesEditor extends StatelessWidget {
  const ParticlesEditor({super.key, required this.draft, required this.change});

  final Map<String, dynamic> draft;
  final void Function(VoidCallback) change;

  @override
  Widget build(BuildContext context) {
    final list = (draft['particles'] as List?)?.cast<Map<String, dynamic>>() ?? const [];

    Future<void> image(Map<String, dynamic> p) async {
      final src = await _pickImage(context);
      if (src == null) return;
      change(() => p
        ..remove('shape')
        ..remove('path')
        ..remove('stroke')
        ..['src'] = src);
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final p in list) ...[
            ListTile(
              leading: const Icon(Icons.grain),
              title: Text(p['src'] as String? ?? _shapeNames[p['shape']] ?? 'Свой рисунок'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Взять картинку',
                    icon: const Icon(Icons.image_outlined),
                    onPressed: () => image(p),
                  ),
                  IconButton(
                    tooltip: 'Удалить частицы',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => change(() {
                      (draft['particles'] as List).remove(p);
                      if ((draft['particles'] as List).isEmpty) draft.remove('particles');
                    }),
                  ),
                ],
              ),
            ),
            _Choice(
              label: 'Фигура',
              value: p['shape'] as String? ?? '',
              options: {
                if (p['shape'] == null) '': p['src'] == null ? 'Свой рисунок' : 'Картинка',
                ..._shapeNames,
              },
              onChanged: (v) => change(() {
                if (v == '') return;
                p
                  ..remove('src')
                  ..remove('path')
                  ..['shape'] = v
                  ..['stroke'] = themeShapes[v]!.$2;
              }),
            ),
            if (p['src'] == null)
              _Colors(
                draft: draft,
                colors: (p['colors'] as List).cast<String>(),
                max: 8,
                change: change,
                onChanged: (c) => p['colors'] = c,
              ),
            _Choice(
              label: 'Летят',
              value: p['direction'] as String,
              options: _directionNames,
              onChanged: (v) => change(() => p['direction'] = v),
            ),
            _Percent(
              label: 'Количество',
              value: p['count'] as num,
              min: 1,
              max: ThemeParticles.maxParticles.toDouble(),
              percent: false,
              onChanged: (v) => change(() => p['count'] = v.round()),
            ),
            _SizeRange(
              size: (p['size'] as List).cast<num>(),
              onChanged: (v) => change(() => p['size'] = v),
            ),
            _Percent(
              label: 'Скорость, окон в секунду',
              value: p['speed'] as num,
              onChanged: (v) => change(() => p['speed'] = v),
            ),
            _Percent(
              label: 'Покачивание',
              value: p['sway'] as num,
              onChanged: (v) => change(() => p['sway'] = v),
            ),
            _Percent(
              label: 'Вращение, оборотов в секунду',
              value: p['spin'] as num,
              min: -1,
              onChanged: (v) => change(() => p['spin'] = v),
            ),
            _Percent(
              label: 'Мерцание',
              value: p['twinkle'] as num,
              onChanged: (v) => change(() => p['twinkle'] = v),
            ),
            _Percent(
              label: 'Непрозрачность',
              value: p['opacity'] as num,
              onChanged: (v) => change(() => p['opacity'] = v),
            ),
            SwitchListTile(
              title: const Text('Поверх интерфейса'),
              value: p['layer'] == 'front',
              onChanged: (v) => change(() => p['layer'] = v ? 'front' : 'back'),
            ),
            const Divider(height: 1),
          ],
          if (list.length < ThemeParticles.maxLayers)
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: const Text('Добавить частицы'),
              subtitle: const Text('Снег, искры, лепестки, дождь…'),
              onTap: () => change(() => draft['particles'] = <dynamic>[
                    ...?draft['particles'] as List?,
                    ThemeParticles.parse({
                      'shape': 'sparkle',
                      'colors': ['primary', 'secondary'],
                      'twinkle': 0.6,
                      'direction': 'up',
                    })!.toJson(),
                  ]),
            ),
        ],
      ),
    );
  }
}

/// Цвета фигуры: нажатие меняет цвет, крестик убирает.
class _Colors extends StatelessWidget {
  const _Colors({
    required this.draft,
    required this.colors,
    required this.change,
    required this.onChanged,
    this.max = 1,
  });

  final Map<String, dynamic> draft;
  final List<String> colors;
  final int max;
  final void Function(VoidCallback) change;
  final void Function(List<String>) onChanged;

  /// Имя цвета темы заменяется его значением.
  Color _value(String c) =>
      parseHexColor(c) ?? parseHexColor('${(draft['colors'] as Map)[c]}') ?? Colors.grey;

  Future<void> _pick(BuildContext context, int i) async {
    final c = await showColorPickerDialog(
      context,
      title: 'Цвет фигуры',
      initial: _value(i < colors.length ? colors[i] : colors.last),
      allowAlpha: true,
    );
    if (c == null) return;
    final hex = WaveTheme.hex(c);
    change(() => onChanged([...colors.take(i), hex, ...colors.skip(i + 1)]));
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (i, c) in colors.indexed)
                InputChip(
                  avatar: CircleAvatar(backgroundColor: _value(c)),
                  label: Text(_colorNames[c] ?? c),
                  onPressed: () => _pick(context, i),
                  onDeleted: colors.length == 1
                      ? null
                      : () => change(() => onChanged([...colors]..removeAt(i))),
                ),
              if (colors.length < max)
                ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: const Text('Цвет'),
                  onPressed: () => _pick(context, colors.length),
                ),
            ],
          ),
        ),
      );
}

const _colorNames = <String, String>{
  'background': 'Фон',
  'surface': 'Карточки',
  'primary': 'Основной',
  'secondary': 'Дополнительный',
  'text': 'Текст',
  'textMuted': 'Приглушённый',
};

class _SizeRange extends StatelessWidget {
  const _SizeRange({required this.size, required this.onChanged});

  final List<num> size;
  final ValueChanged<List<num>> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Размер: от ${size[0].round()} до ${size[1].round()}'),
            RangeSlider(
              values: RangeValues(size[0].toDouble(), size[1].toDouble()),
              min: 1,
              max: 200,
              onChanged: (v) => onChanged([v.start.round(), v.end.round()]),
            ),
          ],
        ),
      );
}

/// Выбор файла и копирование его в папку тем. Возвращает имя файла.
Future<String?> _pickImage(BuildContext context) async {
  final manager = context.read<ThemeManager>();
  final messenger = ScaffoldMessenger.of(context);
  try {
    final file = await openFile(acceptedTypeGroups: [
      XTypeGroup(
        label: 'Картинки',
        extensions: themeImageExtensions,
        mimeTypes: const ['image/png', 'image/jpeg', 'image/gif', 'image/webp', 'image/bmp'],
      ),
    ]);
    if (file == null) return null;
    if (await file.length() > ThemeManager.maxImageBytes) {
      throw const FormatException('файл больше 20 МБ');
    }
    return await manager.addImage(file.name, await file.readAsBytes());
  } catch (e) {
    final why = e is FormatException ? e.message : '$e';
    messenger.showSnackBar(SnackBar(content: Text('Не удалось добавить картинку: $why')));
    return null;
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final String label;
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            DropdownButton<String>(
              borderRadius: BorderRadius.circular(12),
              value: value,
              underline: const SizedBox.shrink(),
              items: [
                for (final e in options.entries)
                  DropdownMenuItem(value: e.key, child: Text(e.value)),
              ],
              onChanged: (v) {
                if (v != null) onChanged(v);
              },
            ),
          ],
        ),
      );
}

class _Percent extends StatelessWidget {
  const _Percent({
    required this.label,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.percent = true,
  });

  final String label;
  final num value;
  final double min;
  final double max;
  final bool percent;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$label: ${percent ? '${(value * 100).round()}%' : value.round()}'),
            Slider(
              value: value.toDouble().clamp(min, max),
              min: min,
              max: max,
              onChanged: (v) =>
                  onChanged(percent ? (v * 100).round() / 100 : v.roundToDouble()),
            ),
          ],
        ),
      );
}
