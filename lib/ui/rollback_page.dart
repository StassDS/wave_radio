import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/recording.dart';
import '../models/station.dart';
import '../services/app_settings.dart';
import '../services/player_service.dart';
import '../services/rollback_store.dart';
import '../widgets/now_playing_art.dart';
import '../widgets/recording_info.dart';
import '../widgets/theme_decor.dart';

/// «Откат»: недавний эфир, который программа писала сама. Любой трек можно
/// послушать и сохранить в «Записи» — даже после перезапуска программы.
class RollbackPage extends StatelessWidget {
  const RollbackPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<RollbackStore>();
    final settings = context.watch<AppSettings>();
    final player = context.watch<PlayerService>();
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final items = store.items;
    final fill = store.budgetBytes == 0
        ? 0.0
        : (store.totalBytes / store.budgetBytes).clamp(0.0, 1.0);

    Widget header() => Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Занято ${formatSize(store.totalBytes)} из '
                      '${formatSize(store.budgetBytes)} · ${items.length} тр.',
                      style: TextStyle(color: muted),
                    ),
                  ),
                  if (items.isNotEmpty)
                    TextButton.icon(
                      onPressed: () => _confirmClear(context, store),
                      icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                      label: const Text('Очистить'),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              LinearProgressIndicator(value: fill, minHeight: 4),
              const SizedBox(height: 8),
              if (settings.rollbackEnabled)
                Text(
                  player.recorder.wanted
                      ? 'Сейчас идёт запись эфира в буфер'
                      : 'Запись начнётся, когда заиграет станция',
                  style: TextStyle(color: muted, fontSize: 12),
                )
              else
                Text(
                  'Откат выключен. Включите его в настройках, и программа '
                  'будет постоянно записывать эфир.',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
            ],
          ),
        );

    if (items.isEmpty) {
      return Column(
        children: [
          header(),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.history, size: 64, color: muted),
                    const SizedBox(height: 16),
                    Text('В буфере пока пусто',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 6),
                    Text(
                      'Завершённые треки появятся здесь.\n'
                      'Самые старые удаляются, когда буфер заполнен.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        header(),
        Expanded(
          child: ListView.separated(
            padding: themedListPadding(context, const EdgeInsets.fromLTRB(12, 8, 12, 16)),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (_, i) => _Tile(item: items[i]),
          ),
        ),
      ],
    );
  }

  Future<void> _confirmClear(BuildContext context, RollbackStore store) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Очистить откат?'),
        content: const Text('Все треки из буфера будут удалены.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Очистить')),
        ],
      ),
    );
    if (ok == true) await store.clear();
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.item});

  final Recording item;

  static const _blank = Station(id: 'rb', name: '', url: '');

  String _when(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    final today = t.year == now.year && t.month == now.month && t.day == now.day;
    final hm = '${two(t.hour)}:${two(t.minute)}';
    return today ? hm : '${two(t.day)}.${two(t.month)} $hm';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final player = context.read<PlayerService>();
    final store = context.read<RollbackStore>();
    final isCurrent = context.select<PlayerService, bool>(
      (p) => p.currentRecording?.id == item.id,
    );
    final isPlaying = context.select<PlayerService, bool>(
      (p) => p.currentRecording?.id == item.id && p.isActive,
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () =>
            isCurrent ? player.toggle() : player.playRecording(item),
        child: SizedBox(
          height: 72,
          child: Row(
            children: [
              NowPlayingArt(
                station: _blank,
                coverUrl: item.cover,
                size: 72,
                flush: true,
                fallbackIcon: Icons.music_note,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(
                      [if (item.artist.isNotEmpty) item.artist, item.station]
                          .join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                    Text(
                      '${_when(item.recordedAt)} · '
                      '${formatDuration(item.duration)} · ${item.statusLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: isPlaying ? 'Пауза' : 'Слушать',
                icon: Icon(isPlaying ? Icons.pause : Icons.play_arrow),
                onPressed: () =>
                    isCurrent ? player.toggle() : player.playRecording(item),
              ),
              IconButton(
                tooltip: 'Сохранить в «Записи»',
                icon: const Icon(Icons.save_alt),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  if (isCurrent) await player.stop();
                  final ok = await player.recorder.promote(item);
                  messenger.showSnackBar(SnackBar(
                    content: Text(ok
                        ? 'Сохранено: ${item.fullName}'
                        : 'Не удалось сохранить: файл не найден'),
                  ));
                },
              ),
              IconButton(
                tooltip: 'Удалить',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (isCurrent) await player.stop();
                  await store.remove(item);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
