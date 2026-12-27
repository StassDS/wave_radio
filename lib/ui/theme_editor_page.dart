import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/station.dart';
import '../theme/image_palette.dart';
import '../theme/radio_theme.dart';
import '../theme/theme_manager.dart';
import '../widgets/color_picker.dart';
import '../widgets/station_views.dart';
import '../widgets/theme_decor.dart';
import '../widgets/theme_images_editor.dart';

/// Редактор тем с живым просмотром: изменения сразу видны во всём приложении.
/// «Сохранить» записывает тему JSON-файлом в папку тем и выбирает её.
class ThemeEditorPage extends StatefulWidget {
  const ThemeEditorPage({
    super.key,
    required this.source,
    required this.onClose,
    this.replaceId,
  });

  /// Тема, с которой начинаем.
  final WaveTheme source;

  /// id пользовательской темы, которую нужно перезаписать. null — создать новую.
  final String? replaceId;

  final VoidCallback onClose;

  @override
  State<ThemeEditorPage> createState() => _ThemeEditorPageState();
}

class _ThemeEditorPageState extends State<ThemeEditorPage> {
  static const _demo = Station(
    id: 'demo',
    name: 'Пример станции',
    url: '',
    country: 'Страна',
    tags: ['pop'],
    codec: 'MP3',
    bitrate: 128,
  );

  static const _fonts = <String?, String>{
    null: 'По умолчанию',
    'monospace': 'monospace',
    'serif': 'serif',
    'sans-serif': 'sans-serif',
  };

  late final ThemeManager _manager;
  late Map<String, dynamic> _d;
  late final TextEditingController _name;
  late final TextEditingController _author;

  @override
  void initState() {
    super.initState();
    _manager = context.read<ThemeManager>();
    // глубокая копия, чтобы не трогать исходную тему
    _d = jsonDecode(jsonEncode(widget.source.toJson())) as Map<String, dynamic>;
    if (widget.replaceId == null) {
      _d['name'] = '${widget.source.name} (моя)';
    }
    _name = TextEditingController(text: _d['name'].toString());
    _author = TextEditingController(text: _d['author'].toString());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _manager.setPreview(_d);
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _author.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _colors => _d['colors'] as Map<String, dynamic>;
  Map<String, dynamic> get _shape => _d['shape'] as Map<String, dynamic>;
  Map<String, dynamic> get _typo => _d['typography'] as Map<String, dynamic>;
  Map<String, dynamic> get _layout => _d['layout'] as Map<String, dynamic>;

  void _change(VoidCallback f) {
    if (!mounted) return; // редактор закрыли, пока выбирали файл
    setState(f);
    _manager.setPreview(_d);
  }

  Color _color(String hex) => parseHexColor(hex) ?? Colors.grey;

  Future<void> _pick({
    required String title,
    required String hex,
    required void Function(String) apply,
    bool allowAlpha = false,
  }) async {
    final c = await showColorPickerDialog(
      context,
      title: title,
      initial: _color(hex),
      allowAlpha: allowAlpha,
    );
    if (c != null) _change(() => apply(WaveTheme.hex(c)));
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
        child: Text(
          title,
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w700,
            fontSize: 13,
          ),
        ),
      );

  Widget _colorTile(String label, String key, {bool alpha = false}) {
    final hex = _colors[key] as String;
    return ListTile(
      title: Text(label),
      subtitle: Text(hex),
      trailing: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: _color(hex),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white24),
        ),
      ),
      onTap: () => _pick(
        title: label,
        hex: hex,
        allowAlpha: alpha,
        apply: (v) => _colors[key] = v,
      ),
    );
  }

  Widget _gradientTile(String label, int index) {
    final list = (_d['gradient'] as List).cast<String>();
    final hex = list[index];
    return ListTile(
      title: Text(label),
      subtitle: Text(hex),
      trailing: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: _color(hex),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white24),
        ),
      ),
      onTap: () => _pick(
        title: label,
        hex: hex,
        apply: (v) => (_d['gradient'] as List)[index] = v,
      ),
    );
  }

  Widget _segmented(
    String label,
    String key,
    Map<String, String> options,
  ) {
    return ListTile(
      title: Text(label),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: SegmentedButton<String>(
          segments: [
            for (final e in options.entries)
              ButtonSegment<String>(value: e.key, label: Text(e.value)),
          ],
          selected: {_layout[key].toString()},
          showSelectedIcon: false,
          onSelectionChanged: (s) => _change(() => _layout[key] = s.first),
        ),
      ),
    );
  }

  static double _contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    final hi = la > lb ? la : lb;
    final lo = la > lb ? lb : la;
    return (hi + 0.05) / (lo + 0.05);
  }

  Widget _contrastRow(String label, double ratio) {
    final ok = ratio >= 4.5;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check_circle_outline : Icons.warning_amber_rounded,
            size: 16,
            color: ok ? Colors.greenAccent : Colors.orangeAccent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$label: ${ratio.toStringAsFixed(1)}:1'
              '${ok ? '' : ' (мало, нужно от 4.5)'}',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  /// Меняет цвета темы под картинку [src]. Под фон подстраивается и яркость
  /// темы, а картинка в углу окна её не меняет.
  Future<void> _colorsFrom(String src) async {
    final messenger = ScaffoldMessenger.of(context);
    final provider = _manager.image(WaveTheme.fromJson('preview', _d), src);
    final palette = provider == null ? null : await ImagePalette.of(provider);
    if (!mounted) return;
    if (palette == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Не удалось прочитать картинку')),
      );
      return;
    }
    final bg = _d['backgroundImage'];
    final behind = bg is Map && bg['src'] == src;
    _change(() {
      _d.remove('adaptive'); // иначе подобранные цвета закроет обложка
      palette.apply(
        _d,
        dark: behind ? !palette.isLight : _d['brightness'] != 'light',
      );
    });
  }

  void _offerColors(String src) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('Подобрать цвета темы под эту картинку?'),
        duration: const Duration(seconds: 8),
        persist: false,
        action: SnackBarAction(
          label: 'Подобрать',
          onPressed: () {
            if (mounted) unawaited(_colorsFrom(src));
          },
        ),
      ));
  }

  Widget _autoColors() {
    final theme = WaveTheme.fromJson('preview', _d);
    final behind = theme.backgroundImage?.src;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (final src in theme.images)
            if (_manager.image(theme, src) case final image?)
              ListTile(
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image(
                    image: image,
                    width: 40,
                    height: 40,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined),
                  ),
                ),
                title: Text(src == behind ? 'Под картинку на фоне' : 'Под картинку'),
                subtitle: Text(src, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.auto_fix_high),
                onTap: () => _colorsFrom(src),
              ),
          ListTile(
            leading: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: theme.background,
                gradient: theme.hasGradient ? LinearGradient(colors: theme.gradient) : null,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white24),
              ),
            ),
            title: Text(theme.hasGradient ? 'Под градиент' : 'Под цвет фона'),
            subtitle: const Text('Фон останется, изменятся карточки, кнопки и текст'),
            trailing: const Icon(Icons.auto_fix_high),
            onTap: () => _change(() {
              _d.remove('adaptive');
              ImagePalette.applyToBackground(_d);
            }),
          ),
          SwitchListTile(
            title: const Text('Всегда по обложке'),
            subtitle: const Text(
              'Цвета меняются вместе с обложкой трека. '
              'Записанные ниже видны, пока обложки нет',
            ),
            value: theme.adaptive,
            onChanged: (on) => _change(() {
              if (on) {
                _d['adaptive'] = true;
              } else {
                _d.remove('adaptive');
              }
            }),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    final err = await _manager.saveTheme(_d, replaceId: widget.replaceId);
    if (!mounted) return;
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Тема сохранена')),
    );
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final live = WaveTheme.fromJson('preview', _d);
    final hasGradient = _d['gradient'] is List;
    final grid = _layout['stationView'] == 'grid';

    return ListView(
      padding: themedListPadding(context, const EdgeInsets.fromLTRB(12, 0, 12, 24)),
      children: [
        _section('Просмотр'),
        IgnorePointer(
          child: grid
              ? const Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    width: 170,
                    height: 210,
                    child: StationCard(station: _demo),
                  ),
                )
              : const StationTile(station: _demo),
        ),
        _section('Основное'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'Название'),
                  onChanged: (v) => _d['name'] = v,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _author,
                  decoration: const InputDecoration(labelText: 'Автор'),
                  onChanged: (v) => _d['author'] = v,
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'dark',
                      icon: Icon(Icons.dark_mode_outlined),
                      label: Text('Тёмная'),
                    ),
                    ButtonSegment(
                      value: 'light',
                      icon: Icon(Icons.light_mode_outlined),
                      label: Text('Светлая'),
                    ),
                  ],
                  selected: {_d['brightness'].toString()},
                  onSelectionChanged: (s) =>
                      _change(() => _d['brightness'] = s.first),
                ),
              ],
            ),
          ),
        ),
        _section('Подобрать цвета'),
        _autoColors(),
        _section('Цвета'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _colorTile('Фон', 'background'),
              _colorTile('Карточки и панели', 'surface', alpha: true),
              _colorTile('Основной (кнопки, акценты)', 'primary'),
              _colorTile('Дополнительный (избранное)', 'secondary'),
              _colorTile('Текст', 'text'),
              _colorTile('Приглушённый текст', 'textMuted'),
              const SizedBox(height: 6),
              _contrastRow(
                'Текст на фоне',
                _contrast(live.text, live.background),
              ),
              _contrastRow(
                'Текст на карточках',
                _contrast(live.text, live.solidSurface),
              ),
              _contrastRow(
                'Основной цвет на карточках',
                _contrast(live.primary, live.solidSurface),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
        _section('Градиентный фон'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Градиент вместо однотонного фона'),
                value: hasGradient,
                onChanged: (on) => _change(() {
                  if (on) {
                    final bg = _color(_colors['background'] as String);
                    final pr = _color(_colors['primary'] as String);
                    _d['gradient'] = [
                      WaveTheme.hex(bg),
                      WaveTheme.hex(Color.lerp(bg, pr, 0.35) ?? bg),
                    ];
                  } else {
                    _d.remove('gradient');
                  }
                }),
              ),
              if (hasGradient) ...[
                _gradientTile('Начало (сверху слева)', 0),
                _gradientTile('Конец (снизу справа)', 1),
              ],
            ],
          ),
        ),
        _section('Картинка на фоне'),
        BackgroundImageEditor(draft: _d, change: _change, onAdded: _offerColors),
        _section('Картинки и рисунки'),
        ObjectsEditor(draft: _d, change: _change, onAdded: _offerColors),
        _section('Частицы'),
        ParticlesEditor(draft: _d, change: _change),
        _section('Форма и шрифт'),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Скругление: ${(_shape['radius'] as num).round()}'),
                Slider(
                  value: (_shape['radius'] as num).toDouble().clamp(0.0, 40.0),
                  max: 40,
                  divisions: 40,
                  onChanged: (v) => _change(() => _shape['radius'] = v.round()),
                ),
                Text(
                  'Размер шрифта: '
                  '${(_typo['fontScale'] as num).toStringAsFixed(2)}',
                ),
                Slider(
                  value: (_typo['fontScale'] as num).toDouble().clamp(0.8, 1.4),
                  min: 0.8,
                  max: 1.4,
                  divisions: 12,
                  onChanged: (v) => _change(
                    () => _typo['fontScale'] = double.parse(v.toStringAsFixed(2)),
                  ),
                ),
                Row(
                  children: [
                    const Expanded(child: Text('Шрифт')),
                    DropdownButton<String?>(
                      borderRadius: BorderRadius.circular(12),
                      value: _typo['fontFamily'] as String?,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (final e in _fonts.entries)
                          DropdownMenuItem<String?>(
                            value: e.key,
                            child: Text(e.value),
                          ),
                      ],
                      onChanged: (v) => _change(() => _typo['fontFamily'] = v),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        _section('Раскладка'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _segmented('Станции', 'stationView', const {
                'list': 'Список',
                'grid': 'Сетка',
              }),
              _segmented('Мини-плеер на телефоне', 'playerBar', const {
                'docked': 'Прижат',
                'floating': 'Плавающий',
              }),
              SwitchListTile(
                title: const Text('Показывать логотипы станций'),
                value: _layout['showArtwork'] as bool,
                onChanged: (v) => _change(() => _layout['showArtwork'] = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Сохранить'),
            ),
            OutlinedButton(
              onPressed: widget.onClose,
              child: const Text('Отмена'),
            ),
            TextButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(
                  text: const JsonEncoder.withIndent('  ').convert(_d),
                ));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('JSON темы скопирован')),
                );
              },
              icon: const Icon(Icons.copy_all_outlined),
              label: const Text('Копировать JSON'),
            ),
          ],
        ),
      ],
    );
  }
}
