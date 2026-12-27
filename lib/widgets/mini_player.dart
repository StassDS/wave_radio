import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/player_service.dart';
import '../theme/radio_theme.dart';
import '../theme/theme_manager.dart';
import 'now_playing_art.dart';
import 'now_playing_panel.dart';
import 'station_logo.dart';
import 'station_views.dart';

/// Мини-плеер внизу экрана (телефон). Нажатие раскрывает «Сейчас играет».
/// Стиль зависит от темы: `docked` — прижат к низу, `floating` — плавающая карточка.
///
/// Первая строка — то, что звучит: название трека, под ним исполнитель и
/// станция. Пока трек неизвестен, вместо него название станции.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  static const _art = 52.0;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeManager>().current;
    final player = context.watch<PlayerService>();
    final station = player.current;
    if (station == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final floating = theme.playerBar == PlayerBarStyle.floating;
    final radius = theme.radius.clamp(0.0, 28.0).toDouble();

    final failed = player.error != null && !player.reconnecting;
    // название трека показываем, только пока он действительно звучит
    final track = !player.isLocal && !failed && !player.reconnecting && player.playing
        ? player.nowPlaying
        : null;
    final parts = track == null ? null : PlayerService.splitTrack(track);
    final showLogo = track != null && player.coverUrl != null && theme.showArtwork;

    final content = InkWell(
      onTap: () => showNowPlayingSheet(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
            child: Row(
              children: [
                if (theme.showArtwork)
                  NowPlayingArt(
                    station: station,
                    coverUrl: player.coverUrl,
                    size: _art,
                    // отступ обложки от края одинаков и на скруглённом углу
                    radius: (radius - 8).clamp(4.0, 16.0).toDouble(),
                    fallbackIcon: player.isLocal ? Icons.music_note : Icons.radio,
                  )
                else
                  const SizedBox(width: 6, height: _art),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        parts?.title ?? station.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          // значок станции — рядом с названием, а не поверх обложки
                          if (showLogo) ...[
                            StationLogo(station: station, size: 16, radius: 4),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              parts == null
                                  ? player.statusText
                                  : [if (parts.artist case final a?) a, station.name]
                                      .join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.25,
                                color: failed ? scheme.error : scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                if (!player.isLocal) FavoriteButton(station: station),
                StationPlayButton(station: station, size: 46, round: true),
              ],
            ),
          ),
          if (player.isLocal) _Progress(player: player),
        ],
      ),
    );

    // лёгкий оттенок основного цвета отделяет плашку от карточек станций
    final color = Color.alphaBlend(
      theme.primary.withValues(alpha: 0.07),
      theme.solidSurface,
    );
    final corners = floating
        ? BorderRadius.circular(radius)
        : BorderRadius.vertical(top: Radius.circular(radius));

    final bar = AnimatedContainer(
      duration: const Duration(milliseconds: 400),
      decoration: BoxDecoration(
        color: color,
        borderRadius: corners,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: floating ? 0.32 : 0.22),
            blurRadius: floating ? 20 : 14,
            offset: Offset(0, floating ? 6 : -2),
          ),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: corners,
        border: Border.all(color: theme.text.withValues(alpha: 0.07)),
      ),
      child: Material(
        type: MaterialType.transparency,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: corners),
        child: floating ? content : SafeArea(top: false, child: content),
      ),
    );

    if (!floating) return bar;
    return SafeArea(
      top: false,
      child: Padding(padding: const EdgeInsets.fromLTRB(10, 4, 10, 10), child: bar),
    );
  }
}

/// Сколько записи уже прослушано — тонкая полоска по нижнему краю.
class _Progress extends StatelessWidget {
  const _Progress({required this.player});

  final PlayerService player;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([player.position, player.duration]),
      builder: (_, __) {
        final all = player.duration.value.inMilliseconds;
        return LinearProgressIndicator(
          minHeight: 2.5,
          value: all <= 0 ? 0 : (player.position.value.inMilliseconds / all).clamp(0.0, 1.0),
          color: scheme.primary,
          backgroundColor: scheme.onSurface.withValues(alpha: 0.08),
        );
      },
    );
  }
}
