import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_settings.dart';
import '../services/player_service.dart';
import '../services/sync/device_manager.dart';
import '../services/sync/devices.dart';
import '../services/sync/protocol.dart';
import '../widgets/remote_now_playing.dart';
import '../widgets/theme_decor.dart';

/// Устройства: привязка, пульт и синхронизация, Chromecast.
class DevicesPage extends StatefulWidget {
  const DevicesPage({super.key});

  @override
  State<DevicesPage> createState() => _DevicesPageState();
}

class _DevicesPageState extends State<DevicesPage> {
  @override
  Widget build(BuildContext context) {
    final manager = context.watch<DeviceManager>();
    final player = context.watch<PlayerService>();
    final settings = context.watch<AppSettings>();
    final registry = manager.registry;
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;

    final pairedIds = registry.paired.map((d) => d.id).toSet();
    final nearby =
        manager.discovery.devices.where((d) => !pairedIds.contains(d.id)).toList();

    Widget section(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(8, 18, 8, 8),
          child: Text(
            t,
            style: TextStyle(
              color: scheme.primary,
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        );

    return ListView(
      padding: themedListPadding(context, const EdgeInsets.fromLTRB(12, 0, 12, 24)),
      children: [
        section('Это устройство'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                leading: Icon(
                    _isMobile ? Icons.smartphone : Icons.computer),
                title: Text(registry.myName),
                subtitle: Text(manager.started
                    ? 'Порт ${manager.port} · другие устройства видят его в сети'
                    : 'Сервер не запущен (смотрите журнал ошибок)'),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => _rename(context, registry),
              ),
              ListTile(
                leading: const Icon(Icons.add_link),
                title: const Text('Привязать новое устройство'),
                subtitle: const Text('Покажет код, который нужно ввести на другом'),
                onTap: () => _showPairingCode(context, manager),
              ),
            ],
          ),
        ),
        if (nearby.isNotEmpty) ...[
          section('Рядом'),
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final f in nearby)
                  ListTile(
                    leading: Icon(
                        f.platform == 'android' ? Icons.smartphone : Icons.computer),
                    title: Text(f.name),
                    subtitle: Text('${f.host} · нажмите, чтобы привязать'),
                    onTap: () => _enterCode(context, manager, f.host, f.port, f.name),
                  ),
              ],
            ),
          ),
        ],
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => _addByAddress(context, manager),
            icon: const Icon(Icons.dns_outlined),
            label: const Text('Добавить по адресу'),
          ),
        ),
        section('Привязанные устройства'),
        if (registry.paired.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Пока нет. Откройте этот экран на втором устройстве в той же '
              'сети Wi-Fi: оно появится в разделе «Рядом».',
              style: TextStyle(color: muted),
            ),
          ),
        for (final d in registry.paired)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _PairedCard(device: d, manager: manager, player: player),
          ),
        section('Что синхронизировать'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              SwitchListTile(
                title: const Text('Автоматически'),
                subtitle: const Text('Сразу после изменений и при появлении устройства'),
                value: settings.syncAuto,
                onChanged: settings.setSyncAuto,
              ),
              SwitchListTile(
                title: const Text('Избранное'),
                value: settings.syncFavorites,
                onChanged: settings.setSyncFavorites,
              ),
              SwitchListTile(
                title: const Text('Свои темы'),
                value: settings.syncThemes,
                onChanged: settings.setSyncThemes,
              ),
              SwitchListTile(
                title: const Text('Сохранённая музыка (записи)'),
                subtitle: const Text('Файлы копируются целиком, места нужно много'),
                value: settings.syncRecordings,
                onChanged: settings.setSyncRecordings,
              ),
            ],
          ),
        ),
        section('Chromecast и колонки Google Cast'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              if (player.cast.scanning) const LinearProgressIndicator(),
              if (!player.cast.scanning && player.cast.devices.isEmpty)
                const ListTile(
                  title: Text('Устройства не найдены'),
                  subtitle: Text('Они должны быть в той же сети Wi-Fi'),
                ),
              for (final c in player.cast.devices)
                ListTile(
                  leading: Icon(
                    player.castDeviceName == c.name
                        ? Icons.cast_connected
                        : Icons.cast,
                    color: player.castDeviceName == c.name ? scheme.primary : null,
                  ),
                  title: Text(c.name),
                  subtitle: Text(
                    player.castDeviceName == c.name
                        ? 'Подключено · нажмите, чтобы отключить'
                        : c.model,
                  ),
                  onTap: () => player.castDeviceName == c.name
                      ? player.stopCasting()
                      : player.castTo(c),
                ),
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('Найти заново'),
                onTap: player.cast.scanning ? null : player.cast.scan,
              ),
            ],
          ),
        ),
      ],
    );
  }

  bool get _isMobile => defaultTargetPlatform == TargetPlatform.android;

  Future<void> _rename(BuildContext context, DeviceRegistry registry) async {
    final c = TextEditingController(text: registry.myName);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Имя устройства'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Сохранить')),
        ],
      ),
    );
    if (ok == true) registry.rename(c.text);
    c.dispose();
  }

  Future<void> _showPairingCode(BuildContext context, DeviceManager manager) async {
    final code = manager.startPairing();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Код привязки'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(
              '${code.substring(0, 4)} ${code.substring(4)}',
              style: const TextStyle(
                fontSize: 36,
                fontWeight: FontWeight.w800,
                letterSpacing: 4,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'На другом устройстве откройте «Устройства», выберите это '
              'устройство в разделе «Рядом» и введите код. Код действует '
              '5 минут. Привязывайте устройства только в доверенной сети.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Готово')),
        ],
      ),
    );
    manager.stopPairing();
  }

  Future<void> _enterCode(
    BuildContext context,
    DeviceManager manager,
    String host,
    int port,
    String name,
  ) async {
    final c = TextEditingController();
    String? error;
    var busy = false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text('Привязать «$name»'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Введите код, показанный на этом устройстве '
                  '(«Привязать новое устройство»).'),
              const SizedBox(height: 12),
              TextField(
                controller: c,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: 'Код', errorText: error),
              ),
              if (busy) const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      setState(() {
                        busy = true;
                        error = null;
                      });
                      final code = c.text.replaceAll(RegExp(r'\s'), '');
                      final err = await manager.pairWith(host, port, code);
                      if (err == null) {
                        if (ctx.mounted) Navigator.pop(ctx);
                      } else {
                        setState(() {
                          busy = false;
                          error = err;
                        });
                      }
                    },
              child: const Text('Привязать'),
            ),
          ],
        ),
      ),
    );
    c.dispose();
  }

  Future<void> _addByAddress(BuildContext context, DeviceManager manager) async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Добавить по адресу'),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: InputDecoration(
            labelText: 'Адрес устройства',
            hintText: '192.168.1.20 или 192.168.1.20:$kSyncPort',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Далее')),
        ],
      ),
    );
    final text = c.text.trim();
    c.dispose();
    if (ok != true || text.isEmpty || !context.mounted) return;
    final parts = text.split(':');
    final host = parts.first;
    final port = parts.length > 1 ? int.tryParse(parts[1]) ?? kSyncPort : kSyncPort;
    await _enterCode(context, manager, host, port, text);
  }
}

class _PairedCard extends StatelessWidget {
  const _PairedCard({
    required this.device,
    required this.manager,
    required this.player,
  });

  final PairedDevice device;
  final DeviceManager manager;
  final PlayerService player;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    final link = manager.links[device.id];
    final online = link?.online ?? false;
    final st = link?.status ?? const <String, dynamic>{};
    final station = st['station'];
    final remotePlaying = st['playing'] == true;
    final syncing = manager.syncing[device.id] == true;
    final msg = manager.lastSyncMessage[device.id];
    final canSend = player.current != null && !player.isLocal;

    String subtitle;
    if (!online) {
      subtitle = link?.error ?? (link?.connecting == true ? 'Подключение…' : 'Не в сети');
    } else if (station is Map) {
      final title = (st['title'] ?? '').toString();
      subtitle = '${station['name']}${title.isEmpty ? '' : ' · $title'}';
    } else {
      subtitle = (st['text'] ?? 'На связи').toString();
    }

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              leading: Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(device.platform == 'android' ? Icons.smartphone : Icons.computer),
                  Positioned(
                    right: -3,
                    bottom: -3,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: online ? Colors.greenAccent : Colors.grey,
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.surface, width: 1.5),
                      ),
                    ),
                  ),
                ],
              ),
              title: Text(device.name),
              subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: PopupMenuButton<String>(
                clipBehavior: Clip.antiAlias,
                onSelected: (v) async {
                  if (v == 'unpair') {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text('Отвязать «${device.name}»?'),
                        content: const Text('Синхронизация и управление между устройствами прекратятся.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Отмена')),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Отвязать')),
                        ],
                      ),
                    );
                    if (ok == true) await manager.unpair(device.id);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'unpair', child: Text('Отвязать')),
                ],
              ),
            ),
            if (online) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    IconButton.filledTonal(
                      tooltip: remotePlaying ? 'Пауза' : 'Играть',
                      onPressed: station is Map
                          ? () => manager.sendCmd(device.id, {'cmd': 'toggle'})
                          : null,
                      icon: Icon(remotePlaying ? Icons.pause : Icons.play_arrow),
                    ),
                    IconButton(
                      tooltip: 'Стоп',
                      onPressed: station is Map
                          ? () => manager.sendCmd(device.id, {'cmd': 'stop'})
                          : null,
                      icon: const Icon(Icons.stop),
                    ),
                    Icon(Icons.volume_down, size: 20, color: muted),
                    Expanded(
                      child: RemoteVolume(deviceId: device.id, manager: manager),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    OutlinedButton.icon(
                      onPressed: station is Map ? () => manager.takeOver(device.id) : null,
                      icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                      label: const Text('Играть здесь'),
                    ),
                    OutlinedButton.icon(
                      onPressed: canSend ? () => manager.transferTo(device.id) : null,
                      icon: const Icon(Icons.send_to_mobile_outlined, size: 18),
                      label: const Text('Отправить сюда'),
                    ),
                    OutlinedButton.icon(
                      onPressed: syncing ? null : () => manager.syncWith(device.id),
                      icon: syncing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.sync, size: 18),
                      label: const Text('Синхронизировать'),
                    ),
                  ],
                ),
              ),
              if (msg != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(msg, style: TextStyle(fontSize: 12, color: muted)),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
