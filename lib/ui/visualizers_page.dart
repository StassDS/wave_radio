import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_settings.dart';
import '../audio/spectrum.dart';
import '../visualizer/visualizer_manager.dart';
import '../visualizer/visualizer_painter.dart';
import '../visualizer/visualizer_preset.dart';
import '../widgets/theme_decor.dart';

/// Выбор, правка и добавление визуализаторов фона.
class VisualizersPage extends StatelessWidget {
  const VisualizersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppSettings>();
    final m = context.watch<VisualizerManager>();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return ListView(
      padding: themedListPadding(context, const EdgeInsets.fromLTRB(12, 8, 12, 24)),
      children: [
        Card(
          clipBehavior: Clip.antiAlias,
          child: SwitchListTile(
            title: const Text('Визуализатор на фоне'),
            subtitle: const Text(
              'Анимация за интерфейсом, пока играет музыка. '
              'Двигается под звук станции: столбики показывают её спектр.',
            ),
            value: s.visualizerEnabled,
            onChanged: s.setVisualizerEnabled,
          ),
        ),
        const SizedBox(height: 8),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final p in m.presets)
                ListTile(
                  leading: Radio<String>(
                    value: p.id,
                    groupValue: s.visualizerId,
                    onChanged: (v) => s.setVisualizerId(p.id),
                  ),
                  title: Text(p.name),
                  subtitle: Text(p.builtIn ? 'встроенный · ${p.type}' : 'свой · ${p.type}',
                      style: TextStyle(color: muted)),
                  onTap: () => s.setVisualizerId(p.id),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: p.builtIn ? 'Копия для правки' : 'Править',
                        icon: Icon(p.builtIn ? Icons.copy_outlined : Icons.edit_outlined),
                        onPressed: () => _edit(context, m, s, p),
                      ),
                      if (!p.builtIn)
                        IconButton(
                          tooltip: 'Удалить',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () async {
                            if (s.visualizerId == p.id) s.setVisualizerId('bars');
                            await m.remove(p);
                          },
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (m.errors.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final e in m.errors.entries)
            Text('${e.key}: ${e.value}',
                style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
        ],
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: () => _edit(context, m, s, null),
          icon: const Icon(Icons.add),
          label: const Text('Добавить визуализатор'),
        ),
        const SizedBox(height: 8),
        Text('Файлы лежат в папке: ${m.dirPath}',
            style: TextStyle(color: muted, fontSize: 12)),
      ],
    );
  }

  Future<void> _edit(BuildContext context, VisualizerManager m, AppSettings s,
      VisualizerPreset? base) async {
    final src = base == null
        ? VisualizerPreset.template
        : await m.source(base);
    if (!context.mounted) return;
    final newId = await showDialog<String>(
      context: context,
      builder: (_) => _EditorDialog(
        manager: m,
        initial: src,
        existingId: base != null && !base.builtIn ? base.id : null,
      ),
    );
    if (newId != null) s.setVisualizerId(newId);
  }
}

class _EditorDialog extends StatefulWidget {
  const _EditorDialog({
    required this.manager,
    required this.initial,
    required this.existingId,
  });

  final VisualizerManager manager;
  final String initial;
  final String? existingId;

  @override
  State<_EditorDialog> createState() => _EditorDialogState();
}

class _EditorDialogState extends State<_EditorDialog>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _ctl =
      TextEditingController(text: widget.initial);
  late final AnimationController _anim =
      AnimationController(vsync: this, duration: const Duration(seconds: 1000))
        ..repeat();
  VisualizerPreset? _preset;
  String? _error;

  @override
  void initState() {
    super.initState();
    _check();
    _ctl.addListener(_check);
  }

  void _check() {
    try {
      final p = VisualizerPreset.parse('preview', _ctl.text);
      setState(() {
        _preset = p;
        _error = null;
      });
    } on FormatException catch (e) {
      setState(() => _error = e.message);
    }
  }

  @override
  void dispose() {
    _ctl.dispose();
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Визуализатор'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              height: 110,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              clipBehavior: Clip.antiAlias,
              child: _preset == null
                  ? null
                  : AnimatedBuilder(
                      animation: _anim,
                      builder: (_, __) => CustomPaint(
                        size: Size.infinite,
                        painter: VisualizerPainter(
                          preset: _preset!,
                          sound: SoundFrame.pretend(_anim.value * 1000),
                          t: _anim.value * 1000,
                          scheme: scheme,
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _ctl,
              minLines: 8,
              maxLines: 12,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                errorText: _error,
                errorMaxLines: 3,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена')),
        FilledButton(
          onPressed: _error != null
              ? null
              : () async {
                  final nav = Navigator.of(context);
                  final id = await widget.manager
                      .save(_ctl.text, existingId: widget.existingId);
                  nav.pop(id);
                },
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}
