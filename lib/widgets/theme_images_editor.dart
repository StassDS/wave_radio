import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../theme/theme_images.dart';
import '../theme/theme_manager.dart';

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

/// Раздел редактора «Картинка на фоне». Меняет `backgroundImage` в [draft].
class BackgroundImageEditor extends StatelessWidget {
  const BackgroundImageEditor({super.key, required this.draft, required this.change});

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

/// Раздел редактора «Картинки-объекты». Меняет список `objects` в [draft].
class ObjectsEditor extends StatelessWidget {
  const ObjectsEditor({super.key, required this.draft, required this.change});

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
              leading: const Icon(Icons.image_outlined),
              title: Text(o['src'] as String),
              subtitle: const Text('Нажмите, чтобы заменить'),
              trailing: IconButton(
                tooltip: 'Удалить объект',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => change(() {
                  (draft['objects'] as List).remove(o);
                  if ((draft['objects'] as List).isEmpty) draft.remove('objects');
                }),
              ),
              onTap: () async {
                final src = await _pickImage(context);
                if (src != null) change(() => o['src'] = src);
              },
            ),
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
          if (list.length < ThemeObject.maxCount)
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
              },
            ),
        ],
      ),
    );
  }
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
