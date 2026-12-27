import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/station.dart';
import '../services/favorites_store.dart';
import '../services/player_service.dart';
import '../services/radio_browser_api.dart';
import '../theme/radio_theme.dart';
import '../theme/theme_manager.dart';
import 'station_info.dart';
import 'station_logo.dart';
import 'theme_decor.dart';
import 'tv.dart';

void playStation(BuildContext context, Station s) {
  context.read<PlayerService>().play(s);
  context.read<RadioBrowserApi>().registerClick(s.id);
}

/// Нажатие на станцию: если она уже играет — остановить, иначе включить.
void tapStation(BuildContext context, Station s) {
  final p = context.read<PlayerService>();
  // сохранённую запись нельзя «подключать заново» как радиопоток
  if (p.isLocal && p.current?.id == s.id) {
    p.toggle();
  } else if (p.current?.id == s.id && p.isActive) {
    p.toggle();
  } else {
    playStation(context, s);
  }
}

Future<void> showStationMenu(BuildContext context, Station s) {
  final favorites = context.read<FavoritesStore>();
  final isFav = favorites.isFavorite(s.id);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    backgroundColor: context.read<ThemeManager>().current.solidSurface,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: Icon(isFav ? Icons.heart_broken_outlined : Icons.favorite_border),
            title: Text(isFav ? 'Убрать из избранного' : 'В избранное'),
            onTap: () {
              favorites.toggle(s);
              Navigator.pop(ctx);
            },
          ),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('О станции'),
            onTap: () {
              Navigator.pop(ctx);
              showStationInfo(context, s);
            },
          ),
        ],
      ),
    ),
  );
}

/// Набор станций; вид (список/сетка) задаёт активная тема.
/// [library] = true для главного экрана (избранное): без кнопки ♡ в строках.
class StationCollection extends StatelessWidget {
  const StationCollection({
    super.key,
    required this.stations,
    this.library = false,
  });

  final List<Station> stations;
  final bool library;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeManager>().current;

    if (theme.stationView == StationView.grid) {
      return GridView.builder(
        padding: themedListPadding(context, const EdgeInsets.all(12)),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 190,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.82,
        ),
        itemCount: stations.length,
        itemBuilder: (_, i) =>
            StationCard(station: stations[i], library: library),
      );
    }

    return ListView.separated(
      padding: themedListPadding(context, const EdgeInsets.fromLTRB(12, 8, 12, 16)),
      itemCount: stations.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) =>
          StationTile(station: stations[i], library: library),
    );
  }
}

/// Строка списка: квадратный логотип вплотную к краю, название, жанр и круглая
/// кнопка play справа.
class StationTile extends StatelessWidget {
  const StationTile({super.key, required this.station, this.library = false});

  final Station station;
  final bool library;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeManager>().current;
    final scheme = Theme.of(context).colorScheme;
    final isCurrent = context.select<PlayerService, bool>(
      (p) => p.current?.id == station.id,
    );

    return TvCard(
      radius: theme.radius,
      onPress: () => tapStation(context, station),
      onMenu: () => showStationMenu(context, station),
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
          onTap: () => tapStation(context, station),
          onLongPress: () => showStationMenu(context, station),
          onSecondaryTap: () => showStationMenu(context, station),
          child: SizedBox(
            height: 68,
            child: Row(
              children: [
                if (theme.showArtwork)
                  StationLogo(station: station, size: 68, flush: true)
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        station.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        station.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!library) FavoriteButton(station: station),
                StationPlayButton(station: station),
                const SizedBox(width: 12),
              ],
            ),
          ),
      ),
      ),
    );
  }
}

/// Карточка для сетки.
class StationCard extends StatelessWidget {
  const StationCard({super.key, required this.station, this.library = false});

  final Station station;
  final bool library;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = context.watch<ThemeManager>().current;
    final isCurrent = context.select<PlayerService, bool>(
      (p) => p.current?.id == station.id,
    );
    final isPlaying = context.select<PlayerService, bool>(
      (p) => p.current?.id == station.id && p.playing,
    );

    return TvCard(
      radius: theme.radius,
      onPress: () => tapStation(context, station),
      onMenu: () => showStationMenu(context, station),
      child: Card(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(theme.radius),
          side: BorderSide(
            color: isCurrent ? scheme.primary : Colors.transparent,
            width: 2,
          ),
        ),
        child: InkWell(
          onTap: () => tapStation(context, station),
          onLongPress: () => showStationMenu(context, station),
          onSecondaryTap: () => showStationMenu(context, station),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Center(child: StationLogo(station: station, size: 84)),
                      if (!library)
                        Positioned(
                          top: 0,
                          right: 0,
                          child: FavoriteButton(station: station),
                        ),
                      if (isPlaying)
                        Positioned(
                          top: 8,
                          left: 8,
                          child: Icon(Icons.graphic_eq, color: scheme.primary),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  station.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  station.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
      ),
      ),
    );
  }
}

/// Кнопка play/stop конкретной станции.
class StationPlayButton extends StatelessWidget {
  const StationPlayButton({
    super.key,
    required this.station,
    this.size = 44,
    this.round = false,
  });

  /// Круглая кнопка в цвет темы, одинаковая в эфире и на паузе (мини-плеер).
  final bool round;

  final Station station;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = context.watch<ThemeManager>().current;
    final active = context.select<PlayerService, bool>(
      (p) => p.current?.id == station.id && p.isActive,
    );
    final loading = context.select<PlayerService, bool>(
      (p) =>
          p.current?.id == station.id &&
          ((p.buffering && !p.playing) || p.reconnecting),
    );

    final filled = active || round;
    return IconButton(
      tooltip: active ? 'Остановить' : 'Играть',
      style: IconButton.styleFrom(
        fixedSize: Size.square(size),
        backgroundColor:
            filled ? scheme.primary : scheme.onSurface.withValues(alpha: 0.08),
        foregroundColor: filled ? scheme.onPrimary : scheme.onSurface,
        shape: round ? const CircleBorder() : RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            (theme.radius * 0.6).clamp(0.0, 16.0).toDouble(),
          ),
        ),
      ),
      onPressed: () => tapStation(context, station),
      icon: loading
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: scheme.onPrimary,
              ),
            )
          : Icon(active ? Icons.stop_rounded : Icons.play_arrow_rounded),
    );
  }
}

class FavoriteButton extends StatelessWidget {
  const FavoriteButton({super.key, required this.station});

  final Station station;

  @override
  Widget build(BuildContext context) {
    final fav = context.select<FavoritesStore, bool>(
      (f) => f.isFavorite(station.id),
    );
    return IconButton(
      tooltip: fav ? 'Убрать из избранного' : 'В избранное',
      icon: Icon(
        fav ? Icons.favorite : Icons.favorite_border,
        color: fav ? Theme.of(context).colorScheme.secondary : null,
      ),
      onPressed: () => context.read<FavoritesStore>().toggle(station),
    );
  }
}
