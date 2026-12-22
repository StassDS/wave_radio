import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/player_service.dart';
import '../services/sync/device_manager.dart';
import '../theme/theme_manager.dart';

/// Кнопка «Воспроизвести на…» в панели «Сейчас играет».
class OutputChip extends StatelessWidget {
  const OutputChip({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerService>();
    final name = player.castDeviceName;
    return ActionChip(
      avatar: Icon(
        name == null ? Icons.cast : Icons.cast_connected,
        size: 18,
        color: name == null ? null : Theme.of(context).colorScheme.primary,
      ),
      label: Text(name ?? 'Играть на…'),
      onPressed: () => showOutputPicker(context),
    );
  }
}

/// Куда направить звук: это устройство, другое устройство «Волны» или Chromecast.
Future<void> showOutputPicker(BuildContext context) {
  final manager = context.read<DeviceManager>();
  final player = context.read<PlayerService>();
  player.cast.scan();

  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: context.read<ThemeManager>().current.solidSurface,
    builder: (ctx) => const _OutputSheet(),
  );
}

class _OutputSheet extends StatelessWidget {
  const _OutputSheet();

  @override
  Widget build(BuildContext context) {
    final manager = context.watch<DeviceManager>();
    final player = context.watch<PlayerService>();
    final cast = player.cast;
    final scheme = Theme.of(context).colorScheme;
    final canSend = player.current != null && !player.isLocal;

    final online = manager.registry.paired
        .where((d) => manager.links[d.id]?.online ?? false)
        .toList();

    Widget header(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
          child: Text(
            t,
            style: TextStyle(
              color: scheme.primary,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        );

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              leading: Icon(
                player.isCasting ? Icons.speaker_outlined : Icons.check_circle,
                color: player.isCasting ? null : scheme.primary,
              ),
              title: const Text('Это устройство'),
              subtitle: Text(manager.registry.myName),
              onTap: () async {
                Navigator.pop(context);
                if (player.isCasting) await player.stopCasting();
              },
            ),
            header('ДРУГИЕ УСТРОЙСТВА «ВОЛНЫ»'),
            if (online.isEmpty)
              const ListTile(
                dense: true,
                title: Text('Нет привязанных устройств в сети'),
                subtitle: Text('Привязать: меню → Устройства'),
              ),
            for (final d in online)
              ListTile(
                leading: Icon(d.platform == 'android'
                    ? Icons.smartphone
                    : Icons.computer),
                title: Text(d.name),
                subtitle: Text(canSend
                    ? 'Передать текущую станцию сюда'
                    : 'Сначала включите станцию'),
                enabled: canSend,
                onTap: () async {
                  Navigator.pop(context);
                  await manager.transferTo(d.id);
                },
              ),
            header('CHROMECAST И КОЛОНКИ GOOGLE CAST'),
            if (cast.scanning)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: LinearProgressIndicator(),
              ),
            if (!cast.scanning && cast.devices.isEmpty)
              ListTile(
                dense: true,
                title: const Text('Устройства не найдены'),
                subtitle: const Text('Должны быть в той же сети Wi-Fi'),
                trailing: IconButton(
                  icon: const Icon(Icons.refresh),
                  onPressed: cast.scan,
                ),
              ),
            for (final d in cast.devices)
              ListTile(
                leading: Icon(
                  player.castDeviceName == d.name
                      ? Icons.cast_connected
                      : Icons.cast,
                  color: player.castDeviceName == d.name ? scheme.primary : null,
                ),
                title: Text(d.name),
                subtitle: d.model.isEmpty ? null : Text(d.model),
                onTap: () async {
                  Navigator.pop(context);
                  await player.castTo(d);
                },
              ),
            if (cast.devices.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: cast.scanning ? null : cast.scan,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Обновить'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
