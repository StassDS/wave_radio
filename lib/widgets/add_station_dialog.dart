import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/station.dart';
import '../services/favorites_store.dart';

/// Диалог добавления своей станции по ссылке на поток.
Future<void> showAddStationDialog(BuildContext context) async {
  final name = TextEditingController();
  final url = TextEditingController();
  String? error;

  final station = await showDialog<Station>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('Своя станция'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: const InputDecoration(hintText: 'Название'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: url,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  hintText: 'https://…/stream.mp3 или .m3u8',
                  errorText: error,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              final u = url.text.trim();
              final n = name.text.trim();
              final okUrl = u.startsWith('http://') || u.startsWith('https://');
              if (n.isEmpty || !okUrl) {
                setState(() => error = 'Нужны название и ссылка http(s)://');
                return;
              }
              Navigator.pop(
                ctx,
                Station(
                  id: 'custom:${DateTime.now().millisecondsSinceEpoch}',
                  name: n,
                  url: u,
                ),
              );
            },
            child: const Text('Добавить'),
          ),
        ],
      ),
    ),
  );

  if (station != null && context.mounted) {
    context.read<FavoritesStore>().add(station);
  }
}
