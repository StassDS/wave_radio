import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/station.dart';
import '../services/sync/device_manager.dart';
import '../services/sync/devices.dart';
import '../theme/theme_manager.dart';
import 'now_playing_art.dart';

/// Главный экран: что сейчас играет на привязанных устройствах, с пультом и
/// переносом сюда. Если нигде ничего не играет, места не занимает.
class RemoteNowPlaying extends StatefulWidget {
  const RemoteNowPlaying({super.key});

  @override
  State<RemoteNowPlaying> createState() => _RemoteNowPlayingState();
}

class _RemoteNowPlayingState extends State<RemoteNowPlaying> {
  /// Остановлены отсюда: карточка остаётся, чтобы можно было продолжить.
  final _paused = <String>{};

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<DeviceManager>();
    final cards = <Widget>[];
    for (final d in manager.registry.paired) {
      final link = manager.links[d.id];
      if (link == null || !link.online) continue;
      final st = link.status;
      final playing = st['playing'] == true;
      final hasSource = st['station'] is Map || st['local'] is String;
      if (!hasSource) _paused.remove(d.id);
      if (!hasSource || !(playing || _paused.contains(d.id))) continue;
      cards.add(Padding(
        key: ValueKey(d.id),
        padding: const EdgeInsets.only(bottom: 8),
        child: _RemoteCard(
          device: d,
          status: st,
          manager: manager,
          onToggle: () {
            setState(() => playing ? _paused.add(d.id) : _paused.remove(d.id));
            manager.sendCmd(d.id, {'cmd': 'toggle'});
          },
          onHide: playing ? null : () => setState(() => _paused.remove(d.id)),
        ),
      ));
    }
    if (cards.isEmpty) return const SizedBox.shrink();
    return ConstrainedBox(
      // несколько устройств не должны вытеснить список станций
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.4),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Column(mainAxisSize: MainAxisSize.min, children: cards),
      ),
    );
  }
}

class _RemoteCard extends StatelessWidget {
  const _RemoteCard({
    required this.device,
    required this.status,
    required this.manager,
    required this.onToggle,
    required this.onHide,
  });

  final PairedDevice device;
  final Map<String, dynamic> status;
  final DeviceManager manager;
  final VoidCallback onToggle;
  final VoidCallback? onHide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final showArt = context.watch<ThemeManager>().current.showArtwork;
    final raw = status['station'];
    final station = raw is Map ? Station.fromJson(Map<String, dynamic>.from(raw)) : null;
    final playing = status['playing'] == true;
    final name = station?.name ?? (status['local'] ?? '').toString();
    final title = (status['title'] ?? '').toString();
    final cast = (status['cast'] ?? '').toString();
    final cover = status['cover'];

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (showArt) ...[
                  NowPlayingArt(
                    station: station ?? const Station(id: 'remote', name: '', url: ''),
                    coverUrl: cover is String ? cover : null,
                    size: 52,
                    fallbackIcon: station == null ? Icons.music_note : Icons.radio,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            device.platform == 'android' ? Icons.smartphone : Icons.computer,
                            size: 14,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '${playing ? 'Играет' : 'Пауза'}: ${device.name}'
                              '${cast.isEmpty ? '' : ' → $cast'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (title.isNotEmpty && title != name)
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                if (onHide != null)
                  IconButton(
                    tooltip: 'Скрыть',
                    onPressed: onHide,
                    icon: const Icon(Icons.close, size: 20),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: playing ? 'Пауза на том устройстве' : 'Продолжить на том устройстве',
                  onPressed: onToggle,
                  icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                ),
                Expanded(child: RemoteVolume(deviceId: device.id, manager: manager)),
                // запись с того устройства здесь не откроется, только станция
                if (station != null)
                  FilledButton.tonal(
                    onPressed: () => manager.takeOver(device.id),
                    child: const Text('Играть здесь'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Громкость другого устройства. Пока ползунок тянут, показывается своё
/// значение: ответ приходит с задержкой, и ползунок бы дёргался назад.
class RemoteVolume extends StatefulWidget {
  const RemoteVolume({super.key, required this.deviceId, required this.manager});

  final String deviceId;
  final DeviceManager manager;

  @override
  State<RemoteVolume> createState() => _RemoteVolumeState();
}

class _RemoteVolumeState extends State<RemoteVolume> {
  double? _drag;
  Timer? _release;

  @override
  void dispose() {
    _release?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.manager.links[widget.deviceId]?.status['volume'];
    final value = _drag ?? (v is num ? v.toDouble() : 100.0);
    return Slider(
      value: value.clamp(0.0, 100.0).toDouble(),
      max: 100,
      onChanged: (v) {
        _release?.cancel();
        setState(() => _drag = v);
        widget.manager.sendCmd(widget.deviceId, {'cmd': 'volume', 'value': v});
      },
      onChangeEnd: (_) {
        _release?.cancel();
        _release = Timer(const Duration(seconds: 1), () {
          if (mounted) setState(() => _drag = null);
        });
      },
    );
  }
}
