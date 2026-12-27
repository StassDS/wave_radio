import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/recording.dart';
import '../models/station.dart';
import '../services/player_service.dart';
import '../services/recordings_store.dart';
import '../theme/theme_manager.dart';
import '../widgets/now_playing_art.dart';
import '../widgets/recording_info.dart';
import '../widgets/theme_decor.dart';
import '../widgets/tv.dart';

/// Вкладка «Записи»: сохранённые треки для повторного прослушивания.
class RecordingsPage extends StatefulWidget {
  const RecordingsPage({super.key});

  @override
  State<RecordingsPage> createState() => _RecordingsPageState();
}

class _RecordingsPageState extends State<RecordingsPage> {
  bool _onlyFull = false;

  @override
  Widget build(BuildContext context) {
    final all = context.watch<RecordingsStore>().items;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    if (all.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.library_music_outlined, size: 64, color: muted),
              const SizedBox(height: 16),
              Text(
                'Записей пока нет',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                'Включите станцию и нажмите «Запись» в панели «Сейчас играет».\n'
                'Каждый трек сохранится отдельным файлом.',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            ],
          ),
        ),
      );
    }

    final items = _onlyFull
        ? all.where((r) => r.status == RecStatus.full).toList()
        : all;
    final bytes = all.fold<int>(0, (sum, r) => sum + r.sizeBytes);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '${all.length} · ${formatSize(bytes)}',
                  style: TextStyle(color: muted),
                ),
              ),
              FilterChip(
                label: const Text('Только полные'),
                selected: _onlyFull,
                onSelected: (v) => setState(() => _onlyFull = v),
              ),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text('Полных записей пока нет',
                      style: TextStyle(color: muted)),
                )
              : ListView.separated(
                  padding: themedListPadding(context, const EdgeInsets.fromLTRB(12, 8, 12, 16)),
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _RecordingTile(recording: items[i]),
                ),
        ),
      ],
    );
  }
}

class _RecordingTile extends StatelessWidget {
  const _RecordingTile({required this.recording});

  final Recording recording;

  static const _blank = Station(id: 'rec', name: '', url: '');

  void _play(BuildContext context) {
    final p = context.read<PlayerService>();
    if (p.currentRecording?.id == recording.id) {
      p.toggle();
    } else {
      p.playRecording(recording);
    }
  }

  Future<void> _delete(BuildContext context) async {
    final player = context.read<PlayerService>();
    final store = context.read<RecordingsStore>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить запись?'),
        content: Text('«${recording.fullName}» будет удалена вместе с файлом.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    if (player.currentRecording?.id == recording.id) await player.stop();
    await store.remove(recording);
  }

  /// Меню записи на телевизоре: открывается удержанием «OK».
  Future<void> _menu(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        backgroundColor: context.read<ThemeManager>().current.solidSurface,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('О записи'),
                onTap: () {
                  Navigator.pop(ctx);
                  showRecordingInfo(context, recording);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Удалить'),
                onTap: () {
                  Navigator.pop(ctx);
                  _delete(context);
                },
              ),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeManager>().current;
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final r = recording;
    final isCurrent = context.select<PlayerService, bool>(
      (p) => p.currentRecording?.id == r.id,
    );
    final isPlaying = context.select<PlayerService, bool>(
      (p) => p.currentRecording?.id == r.id && p.isActive,
    );
    final statusColor = switch (r.status) {
      RecStatus.full => scheme.primary,
      RecStatus.partial => Colors.orangeAccent,
      RecStatus.unsplit => muted,
    };
    final source = [
      if (r.artist.isNotEmpty) r.artist,
      r.station,
    ].join(' · ');

    return TvCard(
      radius: theme.radius,
      onPress: () => _play(context),
      onMenu: () => _menu(context),
      child: Card(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(theme.radius),
          side: BorderSide(
            color: isCurrent
                ? scheme.primary.withValues(alpha: 0.6)
                : Colors.transparent,
            width: 1.5,
          ),
        ),
        child: InkWell(
          onTap: () => _play(context),
          child: SizedBox(
            height: 76,
            child: Row(
              children: [
                if (theme.showArtwork)
                  NowPlayingArt(
                    station: _blank,
                    coverUrl: r.cover,
                    size: 76,
                    flush: true,
                    fallbackIcon: Icons.music_note,
                  )
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        r.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        source,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: muted),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: statusColor.withValues(alpha: 0.7),
                                ),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                r.statusLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style:
                                    TextStyle(fontSize: 11, color: statusColor),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '${formatDuration(r.duration)} · '
                              '${formatDateTime(r.recordedAt)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: muted),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: isPlaying ? 'Пауза' : 'Играть',
                  style: IconButton.styleFrom(
                    backgroundColor: isPlaying
                        ? scheme.primary
                        : scheme.onSurface.withValues(alpha: 0.08),
                    foregroundColor:
                        isPlaying ? scheme.onPrimary : scheme.onSurface,
                  ),
                  onPressed: () => _play(context),
                  icon: Icon(
                    isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                ),
                PopupMenuButton<String>(
                  clipBehavior: Clip.antiAlias,
                  onSelected: (v) {
                    if (v == 'info') showRecordingInfo(context, r);
                    if (v == 'delete') _delete(context);
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'info', child: Text('О записи')),
                    PopupMenuItem(value: 'delete', child: Text('Удалить')),
                  ],
                ),
              ],
            ),
          ),
      ),
      ),
    );
  }
}
