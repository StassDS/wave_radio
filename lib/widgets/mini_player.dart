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
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeManager>().current;
    final player = context.watch<PlayerService>();
    final station = player.current;
    if (station == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;
    final floating = theme.playerBar == PlayerBarStyle.floating;

    final content = InkWell(
      onTap: () => showNowPlayingSheet(context),
      child: SizedBox(
        height: 64,
        child: Row(
          children: [
            if (theme.showArtwork)
              NowPlayingArt(
                station: station,
                coverUrl: player.coverUrl,
                size: 64,
                flush: true,
                fallbackIcon:
                    player.isLocal ? Icons.music_note : Icons.radio,
              )
            else
              const SizedBox(width: 16),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      // значок станции — рядом с названием, а не поверх обложки
                      if (player.coverUrl != null &&
                          !player.isLocal &&
                          theme.showArtwork) ...[
                        StationLogo(station: station, size: 18, radius: 4),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          station.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    player.statusText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: player.error != null && !player.reconnecting
                          ? scheme.error
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            StationPlayButton(station: station),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );

    if (floating) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(theme.radius),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Material(
              color: theme.solidSurface,
              clipBehavior: Clip.antiAlias,
              borderRadius: BorderRadius.circular(theme.radius),
              child: content,
            ),
          ),
        ),
      );
    }

    return Material(
      color: theme.solidSurface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(theme.radius),
        ),
      ),
      child: SafeArea(top: false, child: content),
    );
  }
}
