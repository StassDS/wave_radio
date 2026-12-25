import 'dart:async';
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';

import '../crash_log.dart';

class CastDevice {
  CastDevice({
    required this.id,
    required this.name,
    required this.model,
    required this.host,
    required this.port,
  });

  final String id;
  final String name;
  final String model;
  final String host;
  final int port;
}

/// Поиск Chromecast и колонок Google Cast в сети по mDNS (`_googlecast._tcp`).
class CastDiscovery {
  static Future<List<CastDevice>> scan({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final client = MDnsClient();
    final out = <String, CastDevice>{};
    try {
      await client.start(
        interfacesFactory: usableInterfaces,
        onError: (Object e) => CrashLog.write('cast: сеть: $e'),
      );
      final names = <String>{};
      await for (final PtrResourceRecord ptr in client.lookup<PtrResourceRecord>(
        ResourceRecordQuery.serverPointer('_googlecast._tcp.local'),
        timeout: timeout,
      )) {
        names.add(ptr.domainName);
      }
      await Future.wait(names.map((n) async {
        try {
          final d = await _resolve(client, n);
          if (d != null) out[d.id] = d;
        } catch (e) {
          CrashLog.write('cast: не удалось разобрать $n: $e');
        }
      }));
    } catch (e) {
      CrashLog.write('cast: поиск устройств: $e');
    } finally {
      client.stop();
    }
    final list = out.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    return list;
  }

  /// Адаптеры, на которых работает групповая рассылка. На Windows отключённый
  /// адаптер (Bluetooth, выключенный Wi-Fi) отвечает ошибкой, и без этой
  /// проверки из-за него срывался бы весь поиск.
  static Future<Iterable<NetworkInterface>> usableInterfaces(
    InternetAddressType type,
  ) async {
    final all = await NetworkInterface.list(includeLinkLocal: true, type: type);
    if (all.isEmpty) return all;
    final probe = await RawDatagramSocket.bind(
      type == InternetAddressType.IPv6
          ? InternetAddress.anyIPv6
          : InternetAddress.anyIPv4,
      0,
    );
    final group = InternetAddress(
      type == InternetAddressType.IPv6 ? 'ff02::fb' : '224.0.0.251',
    );
    final ok = <NetworkInterface>[];
    try {
      for (final i in all) {
        try {
          probe.joinMulticast(group, i);
          ok.add(i);
        } catch (_) {}
      }
    } finally {
      probe.close();
    }
    return ok;
  }

  static Future<CastDevice?> _resolve(MDnsClient client, String domain) async {
    const t = Duration(seconds: 3);
    String? host;
    var port = 8009;
    await for (final SrvResourceRecord srv in client.lookup<SrvResourceRecord>(
      ResourceRecordQuery.service(domain),
      timeout: t,
    )) {
      port = srv.port;
      await for (final IPAddressResourceRecord ip
          in client.lookup<IPAddressResourceRecord>(
        ResourceRecordQuery.addressIPv4(srv.target),
        timeout: t,
      )) {
        host = ip.address.address;
        break;
      }
      break;
    }
    if (host == null) return null;

    var name = domain.split('._googlecast').first;
    var model = '';
    var id = host;
    await for (final TxtResourceRecord txt in client.lookup<TxtResourceRecord>(
      ResourceRecordQuery.text(domain),
      timeout: t,
    )) {
      for (final line in txt.text.split('\n')) {
        final i = line.indexOf('=');
        if (i < 0) continue;
        final k = line.substring(0, i);
        final v = line.substring(i + 1);
        if (k == 'fn' && v.isNotEmpty) name = v;
        if (k == 'md') model = v;
        if (k == 'id' && v.isNotEmpty) id = v;
      }
      break;
    }
    return CastDevice(id: id, name: name, model: model, host: host, port: port);
  }
}
