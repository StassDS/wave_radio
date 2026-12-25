import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../crash_log.dart';
import 'devices.dart';
import 'protocol.dart';

/// Поиск устройств «Волны» в локальной сети: каждое устройство раз в несколько
/// секунд рассылает UDP-маячок с id, именем и портом, и слушает чужие.
class LanDiscovery extends ChangeNotifier {
  LanDiscovery({
    required this.selfId,
    required this.selfName,
    required this.selfPort,
  });

  final String selfId;
  final String Function() selfName;
  final int Function() selfPort;

  final Map<String, FoundDevice> found = {};
  RawDatagramSocket? _sock;
  Timer? _beat;
  Timer? _gc;

  /// Устройства, замеченные за последние 15 секунд.
  List<FoundDevice> get devices {
    final now = DateTime.now();
    return found.values
        .where((d) => now.difference(d.seen) < const Duration(seconds: 15))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<void> start() async {
    try {
      _sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        kBeaconPort,
        reuseAddress: true,
        reusePort: !Platform.isWindows,
      );
      _sock!.broadcastEnabled = true;
      // Нет сети или Android закрыл её в фоне: ошибка отправки приходит сюда
      // каждые несколько секунд, это не сбой программы.
      _sock!.listen(_onEvent, onError: (_) {});
    } catch (e) {
      CrashLog.write('обнаружение устройств: не открыт UDP $kBeaconPort: $e');
      return;
    }
    _beat = Timer.periodic(const Duration(seconds: 4), (_) => _send());
    _gc = Timer.periodic(const Duration(seconds: 5), (_) => notifyListeners());
    _send();
  }

  void _onEvent(RawSocketEvent e) {
    if (e != RawSocketEvent.read) return;
    final d = _sock?.receive();
    if (d == null) return;
    try {
      final j = jsonDecode(utf8.decode(d.data));
      if (j is! Map || j['wave'] != 1) return;
      final id = (j['id'] ?? '').toString();
      if (id.isEmpty || id == selfId) return;
      final port = j['port'] is num ? (j['port'] as num).toInt() : kSyncPort;
      final old = found[id];
      found[id] = FoundDevice(
        id: id,
        name: (j['name'] ?? '').toString(),
        platform: (j['platform'] ?? '').toString(),
        host: d.address.address,
        port: port,
        seen: DateTime.now(),
      );
      if (old == null || old.host != d.address.address) notifyListeners();
    } catch (_) {}
  }

  Future<void> _send() async {
    final s = _sock;
    if (s == null) return;
    final data = utf8.encode(jsonEncode({
      'wave': 1,
      'id': selfId,
      'name': selfName(),
      'platform': platformName(),
      'port': selfPort(),
    }));
    final targets = <InternetAddress>{InternetAddress('255.255.255.255')};
    try {
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        for (final a in i.addresses) {
          final p = a.address.split('.');
          if (p.length == 4) targets.add(InternetAddress('${p[0]}.${p[1]}.${p[2]}.255'));
        }
      }
    } catch (_) {}
    for (final t in targets) {
      try {
        s.send(data, t, kBeaconPort);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _beat?.cancel();
    _gc?.cancel();
    _sock?.close();
    super.dispose();
  }
}
