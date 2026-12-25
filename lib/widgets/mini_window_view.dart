import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/station.dart';
import '../services/mini_window.dart';
import '../services/player_service.dart';
import 'now_playing_art.dart';

/// Содержимое окна в режиме мини-плеера.
class MiniWindowView extends StatelessWidget {
  const MiniWindowView({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.watch<PlayerService>();
    final scheme = Theme.of(context).colorScheme;
    final station = p.current ?? const Station(id: '', name: '', url: '');
    final title = p.nowPlaying ?? (p.current?.name ?? 'Ничего не играет');
    final sub = p.nowPlaying != null ? station.name : p.statusText;

    // Заголовок окна съедает часть высоты (на Windows остаётся около 85 точек),
    // поэтому кнопки стоят сбоку, а обложка подстраивается под высоту.
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) => Row(
          children: [
            NowPlayingArt(
              station: station,
              coverUrl: p.coverUrl,
              size: box.maxHeight,
              flush: true,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: box.maxHeight < 75 ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: scheme.onSurfaceVariant, fontSize: 12)),
                ],
              ),
            ),
            const SizedBox(width: 4),
            IconButton.filled(
              tooltip: p.isActive ? 'Пауза' : 'Играть',
              icon: Icon(p.isActive ? Icons.pause : Icons.play_arrow),
              onPressed: p.current == null ? null : p.toggle,
            ),
            IconButton(
              tooltip: 'Развернуть',
              icon: const Icon(Icons.open_in_full),
              onPressed: () => context.read<MiniWindow>().leave(),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
