import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/recording.dart';
import '../models/station.dart';
import '../services/device_kind.dart';
import '../services/favorites_store.dart';
import '../services/player_service.dart';
import '../theme/theme_manager.dart';
import '../ui/scene_screen.dart';
import 'now_playing_art.dart';
import 'output_picker.dart';
import 'recording_info.dart';
import 'station_info.dart';
import 'station_logo.dart';
import 'tv.dart';

/// Открывает панель «Сейчас играет» шторкой (для телефона).
Future<void> showNowPlayingSheet(BuildContext context) {
  final theme = context.read<ThemeManager>().current;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: theme.solidSurface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular((theme.radius * 1.4).clamp(0.0, 40.0).toDouble()),
      ),
    ),
    builder: (_) => const FractionallySizedBox(
      heightFactor: 0.92,
      child: NowPlayingPanel(),
    ),
  );
}

/// Большая карточка текущего воспроизведения. Используется как боковая панель
/// (широкий экран) и как содержимое шторки (телефон).
///
/// Для радиостанции: обложка, название, трек, управление, запись по трекам,
/// таймер сна, громкость, история треков.
/// Для сохранённой записи: обложка, трек, откуда записан, перемотка.
class NowPlayingPanel extends StatelessWidget {
  const NowPlayingPanel({super.key});

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final scheme = Theme.of(context).colorScheme;
    final station = player.current;

    if (station == null) {
      final muted = scheme.onSurfaceVariant;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.radio,
                size: 72,
                color: scheme.primary.withValues(alpha: 0.4),
              ),
              const SizedBox(height: 16),
              Text(
                'Выберите станцию',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                DeviceKind.isTv
                    ? 'Наведите на неё и нажмите «OK».\nУдержание «OK» откроет меню.'
                    : 'Нажмите ▶ у любой станции',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            ],
          ),
        ),
      );
    }

    final rec = player.currentRecording;
    return LayoutBuilder(
      builder: (context, c) {
        // на телевизоре кнопки должны быть видны без прокрутки
        final art = DeviceKind.isTv
            ? 132.0
            : (c.maxWidth - 96).clamp(120.0, 240.0).toDouble();
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          children: player.isLocal && rec != null
              ? _recordingChildren(context, player, rec, art)
              : _liveChildren(context, player, station, art),
        );
      },
    );
  }

  // ------------------------------------------------------------------
  // Радиостанция
  // ------------------------------------------------------------------

  List<Widget> _liveChildren(
    BuildContext context,
    PlayerService player,
    Station station,
    double art,
  ) {
    final theme = context.watch<ThemeManager>().current;
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final fav = context.select<FavoritesStore, bool>(
      (f) => f.isFavorite(station.id),
    );
    final busy = player.isActive;
    final status = player.statusText;
    final artRadius = theme.radius.clamp(8.0, 32.0).toDouble();
    final sleeping = player.sleepEndsAt != null;
    final hasCover = player.coverUrl != null;

    return [
      Center(child: _artShadow(NowPlayingArt(
        station: station,
        coverUrl: player.coverUrl,
        size: art,
        radius: artRadius,
      ), artRadius)),
      const SizedBox(height: 22),
      // Значок станции — рядом с названием, а не поверх обложки трека.
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (hasCover && theme.showArtwork) ...[
            StationLogo(station: station, size: 26, radius: 6),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              station.name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        status,
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: player.error != null && !player.reconnecting
              ? scheme.error
              : muted,
        ),
      ),
      const SizedBox(height: 20),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton.filledTonal(
            tooltip: fav ? 'Убрать из избранного' : 'В избранное',
            onPressed: () => context.read<FavoritesStore>().toggle(station),
            icon: Icon(fav ? Icons.favorite : Icons.favorite_border),
          ),
          const SizedBox(width: 12),
          _bigPlayButton(context, player, busy),
          const SizedBox(width: 12),
          IconButton.filledTonal(
            tooltip: 'О станции',
            onPressed: () => showStationInfo(context, station),
            icon: const Icon(Icons.info_outline),
          ),
        ],
      ),
      const SizedBox(height: 14),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          ActionChip(
            avatar: Icon(
              player.recording
                  ? Icons.stop_circle_outlined
                  : Icons.fiber_manual_record,
              size: 18,
              color: Colors.redAccent,
            ),
            label: Text(
              player.recording
                  ? '${formatDuration(player.recordElapsed)}'
                      '${player.recordedCount > 0 ? ' · треков: ${player.recordedCount}' : ''}'
                  : 'Запись',
            ),
            onPressed: player.recording
                ? player.stopRecording
                : (busy ? player.startRecording : null),
          ),
          _sleepChip(player, sleeping, scheme),
          const OutputChip(),
          if (!SceneScreen.visible.value)
            ActionChip(
              avatar: const Icon(Icons.auto_awesome, size: 18),
              label: const Text('На весь экран'),
              onPressed: () => SceneScreen.open(context),
            ),
        ],
      ),
      if (player.recording)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'Треки сохраняются отдельными файлами. Включённый на середине '
            'трека и последний помечаются «неполный».',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: muted),
          ),
        ),
      if (player.recordMessage != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SelectableText(
            player.recordMessage!,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: muted),
          ),
        ),
      const SizedBox(height: 14),
      _volumeRow(player, muted),
      const Divider(height: 32),
      if (player.history.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            children: [
              Text(
                'Нет треков',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: muted,
                      fontWeight: FontWeight.w700,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                'Воспроизведённые треки будут отображаться здесь',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
            ],
          ),
        )
      else ...[
        Text('История', style: TextStyle(color: muted, fontSize: 13)),
        const SizedBox(height: 10),
        for (final e in player.history.take(30))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            // пульт проходит по трекам, иначе историю не прокрутить
            child: TvCard(
              radius: (theme.radius * 0.6).clamp(0.0, 20.0).toDouble(),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.onSurface.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(
                    (theme.radius * 0.6).clamp(0.0, 20.0).toDouble(),
                  ),
                ),
                child: Row(
                  children: [
                    if (e.coverUrl != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.network(
                          e.coverUrl!,
                          width: 44,
                          height: 44,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              const SizedBox(width: 44, height: 44),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                          const SizedBox(height: 2),
                          Text(
                            '${e.station} · ${_hm(e.time)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    ];
  }

  // ------------------------------------------------------------------
  // Сохранённая запись
  // ------------------------------------------------------------------

  List<Widget> _recordingChildren(
    BuildContext context,
    PlayerService player,
    Recording rec,
    double art,
  ) {
    final theme = context.watch<ThemeManager>().current;
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final artRadius = theme.radius.clamp(8.0, 32.0).toDouble();
    final sleeping = player.sleepEndsAt != null;
    final sourceStation = Station(
      id: rec.stationId,
      name: rec.station,
      url: rec.stationUrl,
      favicon: rec.stationFavicon,
    );
    final statusColor = switch (rec.status) {
      RecStatus.full => scheme.primary,
      RecStatus.partial => Colors.orangeAccent,
      RecStatus.unsplit => muted,
    };

    return [
      Center(child: _artShadow(NowPlayingArt(
        station: player.current!,
        coverUrl: player.coverUrl,
        size: art,
        radius: artRadius,
        fallbackIcon: Icons.music_note,
      ), artRadius)),
      const SizedBox(height: 22),
      Text(
        rec.displayTitle,
        textAlign: TextAlign.center,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context)
            .textTheme
            .titleLarge
            ?.copyWith(fontWeight: FontWeight.w700),
      ),
      if (rec.artist.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(
          rec.artist,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: muted),
        ),
      ],
      const SizedBox(height: 10),
      // откуда записан трек
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (rec.stationFavicon.isNotEmpty && theme.showArtwork) ...[
            StationLogo(station: sourceStation, size: 22, radius: 5),
            const SizedBox(width: 8),
          ] else ...[
            Icon(Icons.radio, size: 18, color: muted),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              'Записано с «${rec.station}»',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: muted, fontSize: 13),
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Center(
        child: Chip(
          visualDensity: VisualDensity.compact,
          label: Text(rec.statusLabel, style: TextStyle(color: statusColor)),
        ),
      ),
      const SizedBox(height: 8),
      _SeekBar(player: player),
      const SizedBox(height: 4),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: 'Назад на 10 секунд',
            onPressed: () => player.seekBy(const Duration(seconds: -10)),
            icon: const Icon(Icons.replay_10),
          ),
          const SizedBox(width: 6),
          _bigPlayButton(context, player, player.isActive),
          const SizedBox(width: 6),
          IconButton(
            tooltip: 'Вперёд на 10 секунд',
            onPressed: () => player.seekBy(const Duration(seconds: 10)),
            icon: const Icon(Icons.forward_10),
          ),
        ],
      ),
      const SizedBox(height: 10),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          ActionChip(
            avatar: const Icon(Icons.info_outline, size: 18),
            label: const Text('О записи'),
            onPressed: () => showRecordingInfo(context, rec),
          ),
          _sleepChip(player, sleeping, scheme),
        ],
      ),
      const SizedBox(height: 14),
      _volumeRow(player, muted),
    ];
  }

  // ------------------------------------------------------------------
  // Общие элементы
  // ------------------------------------------------------------------

  Widget _artShadow(Widget art, double radius) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: art,
      );

  Widget _bigPlayButton(BuildContext context, PlayerService player, bool busy) {
    final scheme = Theme.of(context).colorScheme;
    final loading =
        (player.buffering && !player.playing) || player.reconnecting;
    return FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size(110, 52),
        shape: const StadiumBorder(),
      ),
      onPressed: player.toggle,
      child: loading
          ? SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: scheme.onPrimary,
              ),
            )
          : Icon(
              // радио: «стоп» (поток не ставится на паузу), запись: «пауза»
              player.isLocal
                  ? (player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded)
                  : (busy ? Icons.stop_rounded : Icons.play_arrow_rounded),
              size: 30,
            ),
    );
  }

  Widget _sleepChip(PlayerService player, bool sleeping, ColorScheme scheme) {
    // ActionChip, а не PopupMenuButton с Chip внутри: у того подсветка
    // прямоугольная и вылезает за скругление.
    return Builder(
      builder: (context) => ActionChip(
        tooltip: 'Таймер сна',
        onPressed: () async {
          final box = context.findRenderObject()! as RenderBox;
          final overlay =
              Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
          final m = await showMenu<int>(
            context: context,
            clipBehavior: Clip.antiAlias,
            position: RelativeRect.fromRect(
              box.localToGlobal(Offset.zero, ancestor: overlay) & box.size,
              Offset.zero & overlay.size,
            ),
            items: [
              if (sleeping)
                const PopupMenuItem(value: 0, child: Text('Выключить таймер')),
              for (final m in const [15, 30, 45, 60, 90])
                PopupMenuItem(value: m, child: Text('$m мин')),
            ],
          );
          if (m != null) player.setSleepTimer(m == 0 ? null : Duration(minutes: m));
        },
        avatar: Icon(
          Icons.bedtime_outlined,
          size: 18,
          color: sleeping ? scheme.primary : null,
        ),
        label: Text(
          sleeping ? formatDuration(player.sleepRemaining) : 'Таймер сна',
        ),
      ),
    );
  }

  Widget _volumeRow(PlayerService player, Color muted) => Row(
        children: [
          Icon(Icons.volume_down, size: 20, color: muted),
          Expanded(
            child: Slider(
              value: player.volume.clamp(0.0, 100.0).toDouble(),
              max: 100,
              onChanged: player.setVolume,
            ),
          ),
          Icon(Icons.volume_up, size: 20, color: muted),
        ],
      );
}

/// Полоса перемотки сохранённой записи. Положение берётся из ValueNotifier,
/// поэтому перерисовывается только она, а не вся панель.
class _SeekBar extends StatefulWidget {
  const _SeekBar({required this.player});

  final PlayerService player;

  @override
  State<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends State<_SeekBar> {
  double? _drag; // положение при перетаскивании, мс

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ValueListenableBuilder<Duration>(
      valueListenable: widget.player.duration,
      builder: (context, total, _) => ValueListenableBuilder<Duration>(
        valueListenable: widget.player.position,
        builder: (context, pos, _) {
          final max = total.inMilliseconds.toDouble();
          final value =
              (_drag ?? pos.inMilliseconds.toDouble()).clamp(0.0, max > 0 ? max : 1.0);
          return Column(
            children: [
              Slider(
                value: value.toDouble(),
                max: max > 0 ? max : 1.0,
                onChanged: max > 0 ? (v) => setState(() => _drag = v) : null,
                onChangeEnd: (v) {
                  widget.player.seek(Duration(milliseconds: v.round()));
                  setState(() => _drag = null);
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      formatDuration(Duration(milliseconds: value.round())),
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                    Text(
                      formatDuration(total),
                      style: TextStyle(fontSize: 12, color: muted),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
