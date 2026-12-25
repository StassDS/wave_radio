import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/favorites_store.dart';
import '../widgets/add_station_dialog.dart';
import '../widgets/remote_now_playing.dart';
import '../widgets/station_views.dart';

/// Главный экран: избранные и добавленные вручную станции.
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, required this.onDiscover});

  final VoidCallback onDiscover;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          const RemoteNowPlaying(),
          Expanded(child: _stations(context)),
        ],
      );

  Widget _stations(BuildContext context) {
    final items = context.watch<FavoritesStore>().items;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;

    if (items.isEmpty) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.favorite_border, size: 64, color: muted),
              const SizedBox(height: 16),
              Text(
                'В избранном пока пусто',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                'Найдите станции в каталоге\nили добавьте свою по ссылке на поток',
                textAlign: TextAlign.center,
                style: TextStyle(color: muted),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onDiscover,
                icon: const Icon(Icons.search),
                label: const Text('Найти станции'),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: () => showAddStationDialog(context),
                icon: const Icon(Icons.add),
                label: const Text('Своя станция'),
              ),
            ],
          ),
        ),
      );
    }

    return StationCollection(stations: items, library: true);
  }
}
