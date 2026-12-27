import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/device_kind.dart';
import '../theme/radio_theme.dart';
import '../theme/theme_manager.dart';
import '../widgets/theme_decor.dart';

class ThemesPage extends StatelessWidget {
  const ThemesPage({super.key, required this.onEdit});

  /// Открыть редактор. [replaceId] задан при правке своей темы.
  final void Function(WaveTheme source, {String? replaceId}) onEdit;

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<ThemeManager>();
    final current = manager.selected;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    return ListView(
      padding: themedListPadding(context, const EdgeInsets.all(12)),
      children: [
        // на узком экране кнопки переносятся на вторую строку
        if (!DeviceKind.isTv) ...[
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 4,
            children: [
              IconButton(
                  tooltip: 'Обновить список',
                  icon: const Icon(Icons.refresh),
                  onPressed: manager.reload,
                ),
                IconButton(
                  tooltip: 'Копировать JSON текущей темы',
                  icon: const Icon(Icons.copy_all_outlined),
                  onPressed: () async {
                    await manager.copyToClipboard(current);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('JSON темы скопирован')),
                      );
                    }
                  },
                ),
                FilledButton.tonalIcon(
                  onPressed: () => onEdit(current),
                  icon: const Icon(Icons.palette_outlined),
                  label: const Text('Редактор'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _import(context),
                  icon: const Icon(Icons.download),
                  label: const Text('Импорт JSON'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Папка своих тем:', style: TextStyle(color: muted)),
                    const SizedBox(height: 4),
                    SelectableText(manager.userDirPath),
                    const SizedBox(height: 6),
                    Text(
                      'Положите туда .json (и картинки темы) — тема появится в списке. '
                      'Изменения файлов подхватываются на лету.',
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
          ),
          const SizedBox(height: 12),
        ],
        for (final t in manager.themes) ...[
          _ThemeTile(
            theme: t,
            selected: t.id == current.id,
            onEdit: onEdit,
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Future<void> _import(BuildContext context) async {
    final manager = context.read<ThemeManager>();
    final controller = TextEditingController();
    String? error;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Импорт темы'),
          content: SizedBox(
            width: 480,
            child: TextField(
              controller: controller,
              minLines: 8,
              maxLines: 14,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: InputDecoration(
                hintText: 'Вставьте JSON темы…',
                errorText: error,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: () async {
                final err = await manager.importJson(controller.text);
                if (err == null) {
                  if (ctx.mounted) Navigator.pop(ctx);
                } else {
                  setState(() => error = err);
                }
              },
              child: const Text('Импортировать'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeTile extends StatelessWidget {
  const _ThemeTile({
    required this.theme,
    required this.selected,
    required this.onEdit,
  });

  final WaveTheme theme;
  final bool selected;
  final void Function(WaveTheme source, {String? replaceId}) onEdit;

  @override
  Widget build(BuildContext context) {
    final manager = context.read<ThemeManager>();
    final scheme = Theme.of(context).colorScheme;
    final missing = manager.missingImages(theme);

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          manager.selected.radius,
        ),
        side: BorderSide(
          color: selected ? scheme.primary : Colors.transparent,
          width: 2,
        ),
      ),
      child: ListTile(
        onTap: () => manager.select(theme.id),
        leading: _Swatches(theme: theme),
        title: Text(theme.name),
        subtitle: Text(
          [
            if (theme.author.isNotEmpty) theme.author,
            theme.builtIn ? 'встроенная' : 'пользовательская',
            theme.stationView == StationView.grid ? 'сетка' : 'список',
            if (missing.isNotEmpty) 'нет картинки: ${missing.join(', ')}',
          ].join(' · '),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected) Icon(Icons.check_circle, color: scheme.primary),
            if (!DeviceKind.isTv)
              IconButton(
              tooltip: theme.builtIn ? 'Создать копию и изменить' : 'Изменить',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () =>
                  onEdit(theme, replaceId: theme.builtIn ? null : theme.id),
            ),
            if (!theme.builtIn)
              IconButton(
                tooltip: 'Удалить',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => manager.delete(theme),
              ),
          ],
        ),
      ),
    );
  }
}

/// Мини-превью палитры темы.
class _Swatches extends StatelessWidget {
  const _Swatches({required this.theme});

  final WaveTheme theme;

  @override
  Widget build(BuildContext context) {
    Widget dot(Color c) => Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: c,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white24),
          ),
        );

    return Container(
      width: 56,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: theme.background,
        gradient: theme.hasGradient ? LinearGradient(colors: theme.gradient) : null,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          dot(theme.surface),
          dot(theme.primary),
          dot(theme.secondary),
          dot(theme.text),
        ],
      ),
    );
  }
}
